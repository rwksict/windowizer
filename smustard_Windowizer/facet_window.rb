# Copyright 2004-2026 Rick Wilson
#
# Curved and corner windows (4.4.1).
#
# A curved wall is made of flat faces joined by soft or smooth edges, and a
# corner window spans faces that meet at a corner. Selected faces joined
# like that become one window: the wall opening is cut once for all of
# them, and each face (a "facet") gets its own frame, mullions and glass,
# in one window group. Where two facets meet, each gets half a mullion,
# square to its own glass, so at a corner the two halves make an L.
#
# A facet is a Hash:
#   :outline - the face's corners (Geom::Point3d), as cut from the wall
#   :normal  - the face normal (out of the wall)
#   :center  - a point inside the face
#   :shared  - for each outline edge (outline[i] to outline[i + 1]), true
#              when it joins another facet of the same window
#   :face    - the selected face (only while the window is being made)

module Smustard
module Windowizer

class WindowMaker

	# Points closer than this are the same corner (inches).
	SAME_POINT = 0.001

	# Splits faces into groups that make one window each: faces joined by a
	# soft or smooth edge, and, with corners on, faces that share any edge
	# at an angle. Each group keeps the order the faces were given in.
	def group_faces(faces, corners)
		chosen = {}
		faces.each { |f| chosen[f] = true }
		seen = {}
		groups = []
		faces.each do |start|
			next if seen[start]
			seen[start] = true
			group = []
			queue = [start]
			until queue.empty?
				face = queue.shift
				group << face
				face.edges.each do |edge|
					curved = edge.soft? || edge.smooth?
					edge.faces.each do |other|
						next if other == face || !chosen[other] || seen[other]
						next unless curved || (corners && !other.normal.parallel?(face.normal))
						seen[other] = true
						queue << other
					end
				end
			end
			groups << group.sort_by { |f| faces.index(f) }
		end
		groups
	end



	# Makes one window from faces joined by soft edges or corners.
	def create_facet_window(faces)
		@model = Sketchup.active_model
		@entities = @model.active_entities

		chosen = {}
		faces.each { |f| chosen[f] = true }
		joins = faces.flat_map(&:edges).uniq.select { |e| e.faces.count { |f| chosen[f] } > 1 }

		facets = faces.map do |face|
			outline = face_outline(face)
			mine = joins & face.edges
			mids = outline.each_index.map do |i|
				a = outline[i]
				b = outline[(i + 1) % outline.length]
				Geom::Point3d.new((a.x + b.x) / 2.0, (a.y + b.y) / 2.0, (a.z + b.z) / 2.0)
			end
			shared = mids.map { |mid| mine.any? { |e| on_edge?(mid, e) } }
			# Soft or smooth seams join a surface (a curved wall); hard ones
			# are corners.
			soft = mids.map { |mid| mine.any? { |e| (e.soft? || e.smooth?) && on_edge?(mid, e) } }
			{ outline: outline, normal: face.normal, center: face_center(face, outline), shared: shared, soft: soft, face: face }
		end

		# Bounded: the faces sit inside a wall face (two or more edges of the
		# group border faces parallel to the facet they belong to).
		borders = 0
		faces.each do |face|
			face.edges.each do |edge|
				next if joins.include?(edge)
				borders += 1 if edge.faces.any? { |o| !chosen[o] && o.normal.parallel?(face.normal) }
			end
		end
		bounded = borders >= 2

		# How deep to open the wall behind each facet (see create_window).
		cut = { "mode" => "none" }
		depths = nil
		if bounded
			if @frontonly == "Yes"
				depths = facets.map { @frameinset.to_f }
				cut = { "mode" => "open", "depths" => depths }
			else
				walls = facets.map do |f|
					rpt, _path = raytest_local(f[:center], f[:normal].reverse)
					rpt ? f[:center].distance(rpt).to_f : nil
				end
				if walls.all? { |d| d && d < @maxwallthickness }
					depths = walls
					cut = { "mode" => "through", "depths" => depths }
				else
					depths = facets.map { (@framethickness + @frameinset).to_f }
					cut = { "mode" => "open", "depths" => depths }
				end
			end
		end

		open_wall(facets, joins, depths, cut["mode"] == "through")

		data = {
			id: WindowData.new_id, values: @values, style_id: @style_id, style_name: @style_name,
			outline: facets[0][:outline], normal: facets[0][:normal], center: facets[0][:center],
			bounded: bounded, cut: cut,
			facets: facets.map { |f| f.reject { |k, _| k == :face } }
		}
		build_facet_window(data[:facets], bounded, data)
	end



	# Cuts the opening for a facet window: reveal faces from the outline of
	# the group back into the wall (depths[i] behind facet i), then erases
	# the selected faces. through: also erases the back of the wall inside
	# the opening. With no depths (not inside a wall), just erases the faces.
	def open_wall(facets, joins, depths, through)
		faces = facets.map { |f| f[:face] }
		areas = faces.map(&:area)
		if depths && depths.any? { |d| d > SAME_POINT }
			back = into_wall(facets, depths)
			facets.each_with_index do |f, i|
				pts = f[:outline]
				count = pts.length
				pts.each_index do |k|
					next if f[:shared][k]
					j = (k + 1) % count
					inward = edge_inward(pts, k, f[:normal])
					add_reveal([pts[k], pts[j], back[i][j], back[i][k]], inward)
				end
			end
		end

		@entities.erase_entities(faces.select(&:valid?))
		loose = joins.select { |e| e.valid? && e.faces.empty? }
		@entities.erase_entities(loose) unless loose.empty?

		return unless through
		# The reveals drew the opening's outline on the back of the wall,
		# which splits the faces there. Erase the pieces inside it.
		backs = []
		facets.each_with_index do |f, i|
			rpt, path = raytest_local(f[:center], f[:normal].reverse)
			next unless rpt && path && f[:center].distance(rpt) <= depths[i] + 0.01
			face = path.find { |e| e.is_a?(Sketchup::Face) }
			# A piece much bigger than the facet wasn't split off by the
			# outline: leave the wall alone rather than erase all of it.
			next unless face && face.valid? && face.area < areas[i] * 1.5
			backs << face unless backs.include?(face)
		end
		seams = backs.flat_map(&:edges).uniq
		@entities.erase_entities(backs)
		loose = seams.select { |e| e.valid? && e.faces.empty? }
		@entities.erase_entities(loose) unless loose.empty?
	end



	# Builds the frames of a facet window (one group per facet, inside one
	# window group) and stores data on it. Also used by Edit. Leaves @frame
	# set to the window group (or the first facet's frame when ungrouped).
	def build_facet_window(facets, bounded, data)
		# Each surface (facets joined by soft seams, like a curved wall) is
		# divided along its profile by Horizontal panes, one column of panes
		# per new chord. Facets on their own (corners) keep their own layout.
		hrule = @hrule
		one = PaneLayout::Rule.new(:count, 1)
		facets = surfaces(facets).flat_map do |group|
			chords = group.length > 1 ? resample_run(group) : nil
			chords ? chords.map { |c| c.merge(chord: true) } : group
		end
		inset = @frameinset.to_f
		outlines = (bounded && inset != 0) ? into_wall(facets, facets.map { inset }) :
			facets.map { |f| f[:outline] }

		# Rows are the same on every facet (worked out for the tallest), so
		# they line up across the seams and slope with a raked head.
		tallest = outlines.each_with_index.map do |o, i|
			up = f_up(facets[i])
			ys = o.map { |pt| Geom::Vector3d.new(pt.x, pt.y, pt.z).dot(up) }
			ys.max - ys.min
		end.max
		@row_rule = PaneLayout.fixed(@vrule, tallest, tallest - 2 * @framewidth.to_f, @mullheight.to_f) if @vrule
		# =* and <max are worked out for the whole run's short and tall ends.
		@row_heights = run_heights(outlines, facets) if @vrule && PaneLayout.leveled?(@vrule)

		outer = @entities
		holder = (@makegroup == "Yes") ? outer.add_group : nil
		built = []
		begin
			facets.each_with_index do |f, i|
				@entities = holder ? holder.entities : outer
				@points = outlines[i].map { |pt| Geom::Point3d.new(pt.x, pt.y, pt.z) }
				@axes = f[:normal].axes
				@hrule = f[:chord] ? one : hrule
				built << build_window(f[:normal].reverse, bounded, f[:center], nil, f[:shared])
			end
		ensure
			@entities = outer
			@hrule = hrule
			@row_rule = nil
			@row_heights = nil
		end

		if holder
			WindowData.store(holder, data, "window")
			@frame = holder
		else
			built.each do |frame, _face|
				frame.entities.grep(Sketchup::Face).each { |f| WindowData.tag(f, data[:id]) }
			end
			WindowData.store(built[0][1], data, "frame")
			built.each { |frame, _face| frame.explode }
			@frame = nil
		end
	end



	# [shortest, tallest] outer height over a run, measured at each
	# facet's two ends in its own plane.
	def run_heights(outlines, facets)
		hs = outlines.each_with_index.flat_map do |o, i|
			ax = facets[i][:normal].axes
			flat = o.map { |pt| v = Geom::Vector3d.new(pt.x, pt.y, pt.z); Geom::Point3d.new(v.dot(ax[0]), v.dot(ax[1]), 0) }
			flat.map(&:x).minmax.map { |x| e = extent_at(flat, x); e ? e[1] - e[0] : nil }.compact
		end
		hs.empty? ? nil : hs.minmax
	end

	# A facet's "up" in its own plane: the y axis build_window lays rows on.
	def f_up(facet)
		facet[:normal].axes[1]
	end

	# Re-divides a curved run of facets along the wall (Rick's PathCopy
	# idea): the run's bottom and top edges are walked as one profile, the
	# Horizontal panes rule (any kind: 8 makes 8 segments) is applied to
	# its whole length, and each division becomes a new flat facet (a
	# chord) with one pane column. The run's two ends stay where they are.
	# Returns the new facets, or nil (per-facet layout) when the facets
	# aren't a single row of four-sided faces side by side, or the run
	# turns a corner (a chord would cut across it).
	def resample_run(facets)
		return nil unless @hrule
		sides = run_sides(facets)
		return nil unless sides

		# Arc length along the bottom of the run.
		dist = [0.0]
		sides.each_cons(2) { |a, b| dist << dist.last + a[0].distance(b[0]).to_f }
		length = dist.last
		return nil unless length > SAME_POINT

		# Glass spans along the run, then the mullion centerlines between.
		fw = @framewidth.to_f
		spans = PaneLayout.spans(@hrule, fw, length - fw, 0.0, length, @mullwidth.to_f)
		lines = spans.each_cons(2).map { |a, b| (a[1] + b[0]) / 2.0 }
		lines.select! { |s| s > SAME_POINT && s < length - SAME_POINT }

		at = lambda do |s|
			i = (0...dist.length - 1).find { |k| s <= dist[k + 1] } || dist.length - 2
			f = (dist[i + 1] - dist[i]) > 0 ? (s - dist[i]) / (dist[i + 1] - dist[i]) : 0.0
			bottom = lerp(sides[i][0], sides[i + 1][0], f)
			top = lerp(sides[i][1], sides[i + 1][1], f)
			[bottom, top, sides[i][2] || sides[i + 1][2]]
		end
		cuts = [sides.first] + lines.map { |s| at.call(s) } + [sides.last]
		last = cuts.length - 2
		# A run end that meets a corner gets half a mullion, like any seam.
		start_shared = sides.first[3]
		end_shared = sides.last[3]

		(0..last).map do |k|
			b0, t0 = cuts[k]
			b1, t1 = cuts[k + 1]
			ref = at.call((k == 0 ? 0.0 : lines[k - 1]) / 2.0 + (k == last ? length : lines[k]) / 2.0)[2]
			outline = [b0, b1, t1, t0]
			# sides of [b0, b1, t1, t0]: bottom, right, top, left
			shared = [false, k != last || end_shared, false, k != 0 || start_shared]
			normal = (b1 - b0).cross(t0 - b0).normalize
			if normal.dot(ref) < 0
				outline = [b1, b0, t0, t1]
				shared = [false, k != 0 || start_shared, false, k != last || end_shared]
				normal = normal.reverse
			end
			center = Geom::Point3d.new(outline.sum(&:x) / 4.0, outline.sum(&:y) / 4.0, outline.sum(&:z) / 4.0)
			{ outline: outline, normal: normal, center: center, shared: shared }
		end
	end



	# The sides of a run of facets in order along the wall: the two ends and
	# the seams between, each [bottom, top, normal of the facet after it].
	# nil when the facets aren't four-sided, don't form one chain, or a
	# seam isn't upright.
	def run_sides(facets)
		count = facets.length
		return nil unless count >= 2 && facets.all? { |f| f[:outline].length == 4 }
		same = ->(a, b) { a.distance(b) < SAME_POINT }
		seams = {}
		links = Array.new(count) { [] }
		count.times do |i|
			(i + 1...count).each do |j|
				common = facets[i][:outline].select { |p| facets[j][:outline].any? { |q| same.(p, q) } }
				return nil if common.length > 2
				next unless common.length == 2
				links[i] << j
				links[j] << i
				seams[[i, j]] = seams[[j, i]] = common
			end
		end
		ends = (0...count).select { |i| links[i].length == 1 }
		return nil unless ends.length == 2 && links.all? { |l| l.length.between?(1, 2) }

		order = [ends[0]]
		until order.length == count
			nxt = links[order.last].find { |j| !order.include?(j) }
			return nil unless nxt
			order << nxt
		end

		upright = ->(pair) { pair.sort_by(&:z) }
		# An end side: the facet's corners off the seam, and whether that
		# edge is shared (with a corner facet next to the run).
		end_side = lambda do |i, seam|
			outline = facets[i][:outline]
			pts = outline.reject { |p| seam.any? { |q| same.(p, q) } }
			k = outline.each_index.find { |j| pts.any? { |p| same.(p, outline[j]) } && pts.any? { |p| same.(p, outline[(j + 1) % 4]) } }
			upright.(pts) + [facets[i][:normal], k ? facets[i][:shared][k] : false]
		end
		sides = [end_side.(order[0], seams[[order[0], order[1]]])]
		order.each_cons(2) { |a, b| sides << upright.(seams[[a, b]]) + [facets[b][:normal]] }
		sides << end_side.(order[-1], seams[[order[-2], order[-1]]])
		return nil unless sides.all? { |b, t, _| b && t && (t.z - b.z) > SAME_POINT }
		sides
	end

	# Splits facets into surfaces: groups joined by soft seams. Windows
	# from before 4.5.1 didn't record which seams were soft; for them a
	# seam turning less than 45 degrees counts as soft.
	CORNER = 45.0 * Math::PI / 180

	def surfaces(facets)
		count = facets.length
		same = ->(a, b) { a.distance(b) < SAME_POINT }
		soft_seam = lambda do |i, j|
			f = facets[i]
			common = f[:outline].select { |p| facets[j][:outline].any? { |q| same.(p, q) } }
			return false unless common.length == 2
			if f[:soft]
				n = f[:outline].length
				k = (0...n).find { |e| [f[:outline][e], f[:outline][(e + 1) % n]].all? { |p| common.any? { |q| same.(p, q) } } }
				k ? f[:soft][k] : false
			else
				f[:normal].angle_between(facets[j][:normal]) < CORNER
			end
		end
		group_of = Array.new(count)
		groups = []
		count.times do |start|
			next if group_of[start]
			group = []
			queue = [start]
			group_of[start] = groups.length
			until queue.empty?
				i = queue.shift
				group << i
				count.times do |j|
					next if group_of[j] || !soft_seam.(i, j)
					group_of[j] = groups.length
					queue << j
				end
			end
			groups << group.sort
		end
		groups.map { |g| g.map { |i| facets[i] } }
	end

	def lerp(a, b, f)
		Geom::Point3d.new(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f, a.z + (b.z - a.z) * f)
	end



	# Moves every facet's outline into the wall, facet i by amounts[i]
	# (negative moves out). A corner shared by several facets moves along
	# the average of their directions, far enough to reach each facet's
	# depth, so the facets stay joined. Returns new outlines.
	def into_wall(facets, amounts)
		corners = []   # [point, [facet indexes]]
		facets.each_with_index do |f, i|
			f[:outline].each do |pt|
				corner = corners.find { |c| c[0].distance(pt) < SAME_POINT }
				corner ? (corner[1] << i unless corner[1].include?(i)) : corners << [pt, [i]]
			end
		end
		facets.map do |f|
			f[:outline].map do |pt|
				ids = corners.find { |c| c[0].distance(pt) < SAME_POINT }[1]
				dirs = ids.map { |i| facets[i][:normal].reverse.normalize }
				dir = dirs.inject { |a, b| a + b }
				dir = dirs[0] unless dir.valid?
				dir = dir.normalize
				# How far along dir reaches each facet's depth, averaged.
				dist = ids.each_with_index.map { |i, n|
					amounts[i].to_f / [dir.dot(dirs[n]), 0.2].max }.sum / ids.length
				pt + Geom::Vector3d.new(dir.x * dist, dir.y * dist, dir.z * dist)
			end
		end
	end



	# The direction from outline edge k into the face, in the face's plane.
	def edge_inward(points, k, normal)
		count = points.length
		turn = 0.0
		(1...count - 1).each do |i|
			turn += (points[i] - points[0]).cross(points[i + 1] - points[0]).dot(normal)
		end
		inward = normal.cross(points[(k + 1) % count] - points[k]).normalize
		turn < 0 ? inward.reverse : inward
	end



	# Adds one side of the opening (front edge a-b, back edge c-d), facing
	# into the opening. Not flat (a twisted corner): two triangles with a
	# soft edge between them.
	def add_reveal(pts, inward)
		a, b, c, d = pts
		return if a.distance(d) < SAME_POINT && b.distance(c) < SAME_POINT
		across = (b - a).cross(d - a)
		flat = across.valid? && (c - a).dot(across.normalize).abs < SAME_POINT
		pieces = flat ? [pts] : [[a, b, c], [a, c, d]]
		made = pieces.map do |piece|
			piece = piece.each_with_object([]) { |p, out| out << p unless out.any? { |q| q.distance(p) < SAME_POINT } }
			next nil if piece.length < 3
			face = (@entities.add_face(piece) rescue nil)
			face.reverse! if face && face.normal.dot(inward) < 0
			face
		end.compact
		return if flat || made.empty?
		# Soften the diagonal between the two triangles.
		made[0].edges.each do |edge|
			ends = [edge.start.position, edge.end.position]
			if ends.any? { |p| p.distance(a) < SAME_POINT } && ends.any? { |p| p.distance(c) < SAME_POINT }
				edge.soft = true
				edge.smooth = true
			end
		end
	end



	# True when pt lies on the edge (between its ends).
	def on_edge?(pt, edge)
		a = edge.start.position
		b = edge.end.position
		ab = b - a
		len2 = ab.dot(ab)
		return a.distance(pt) < SAME_POINT if len2 == 0
		t = (pt - a).dot(ab) / len2
		return false if t < -0.001 || t > 1.001
		foot = Geom::Point3d.new(a.x + ab.x * t, a.y + ab.y * t, a.z + ab.z * t)
		foot.distance(pt) < 0.01
	end

end # class WindowMaker

end # module Windowizer
end # module Smustard
