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
			shared = outline.each_index.map do |i|
				a = outline[i]
				b = outline[(i + 1) % outline.length]
				mid = Geom::Point3d.new((a.x + b.x) / 2.0, (a.y + b.y) / 2.0, (a.z + b.z) / 2.0)
				mine.any? { |e| on_edge?(mid, e) }
			end
			{ outline: outline, normal: face.normal, center: face_center(face, outline), shared: shared, face: face }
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
		inset = @frameinset.to_f
		outlines = (bounded && inset != 0) ? into_wall(facets, facets.map { inset }) :
			facets.map { |f| f[:outline] }

		outer = @entities
		holder = (@makegroup == "Yes") ? outer.add_group : nil
		built = []
		begin
			facets.each_with_index do |f, i|
				@entities = holder ? holder.entities : outer
				@points = outlines[i].map { |pt| Geom::Point3d.new(pt.x, pt.y, pt.z) }
				@axes = f[:normal].axes
				built << build_window(f[:normal].reverse, bounded, f[:center], nil, f[:shared])
			end
		ensure
			@entities = outer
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
