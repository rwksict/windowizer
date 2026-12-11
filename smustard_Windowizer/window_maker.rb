=begin
Copyright 2004,2008 Rick Wilson 

THIS SOFTWARE IS PROVIDED "AS IS" AND WITHOUT ANY EXPRESS OR
IMPLIED WARRANTIES, INCLUDING, WITHOUT LIMITATION, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE.

Name :          Windowizer 4.0
Description :   makes storefront windows from selected faces
Author :        Rick Wilson
Usage :         select faces, set preferences,
                and POOF! - windows!
Date :          2008-10-24
Type :		tool
History:
	4.4.0 (2026/12/08)	- Edit: right-click a window to change its settings and rebuild it
								- Inherit: right-click a window to load its settings into the dialog
	4.3.1 (2026/12/08)	- removed the 4.3.0 rectangle shortcut (wrong geometry)
								- fixed the dialog error when reading saved settings
	4.3.0 (2026/12/08)	- faster: rectangular openings skip the intersect step
								- material lists update while the dialog is open
	4.2.0 (2026/12/08)	- new dialog (HtmlDialog); remembers last-used values between sessions
								- translations moved to strings/*.strings; loader is smustard_Windowizer.rb
	4.1.1 (2026/12/08)	- checks all dialog values before building, with one message
								- creates FrameColor/GlassColor when missing
								- works on faces inside open groups; ignores hidden geometry
								- asks once about faces with holes
	4.1.0 (2026/12/08)	- packaged as a SketchupExtension (Extension Manager), code in one module
								- no longer changes Ruby's Array or SketchUp's Face/Curve classes
	4.004 (2026/12/08)	- runs on SketchUp 2024+ (Ruby 3.2): removed Fixnum checks
								- fixed faces skipped when several were selected
								- failed runs now undo cleanly
	4.003 (2009/05/12)	- fixed units bug for "Max Wall Thickness"
	4.002 (2008/10/24)	- assorted fixes
	4.001 (2008/06/23)	- added full 3D frames
								- added support for creating wall openings
								- added complex polygon support
								- added grouped results
								- added style library
								- improved speed in large models
	3.0b6 (2005/06/22)	- fixed "edit" bug
	3.0b5 (2005/05/12)	- added support for multiple erase
						 		- added drop-down material selection
	3.0b4 (2005/01/25)	- added "edit" function
	3.0b3 (2005/01/25)	- added "inherit" and "erase" functions
	3.0b2 (2005/01/24)	- added nonQuadrilateral simple windows
								- added attribute handling
	3.0b1	(2005/01/20)	- added proportional rows/columns
	2.3   (2004/12/15)	- fixed bounded face verification bug
	2.2   (2004/09/15)	- fixed group/component bug
	2.1   (2004/08/17)	- fixed floating point bug in dialog box
								- fixed context menu validation bug
								- fixed selection validation bug
	2.000 (2004/08/12)	- added features: corner selections, non-bounded face support, multiple face support
	1.1e  (2004/07/26)	- metric support
	1.1d  (2004/07/23)	- new selection filters; added flush corner & floor windows
	1.1c  (2004/07/23)	- revised the revision to correct 0 col/row glitch
	1.1   (2004/07/23)	- revised to correct vector bugs resulting in strange windows outside of frames
	1.0   (2004/07/16)	- first version


To Do List:

1. Handle zero-width mullions (for butt-glazing) (4.1?)
2. Create Style Manager to export/import/delete styles (4.1?)
3. Fix UI where imported style frame &/or glass material does not exist (?) (4.1?)
4. Add EDIT feature (4.1?)
5. Add Inherit feature (4.1?)
6. Add Delete feature (4.1?)
7. Investigate making components (4.2?)
8. Enhanced row/column description format (5.0?)

=end




require 'sketchup.rb'
require 'json'


module Smustard
module Windowizer

class WindowMaker

#	@@idset = %w(vpanes hpanes framewidth frameheight framethickness frameinset framematerial mullwidth mullheight mullthickness glassinset glassthickness glassmaterial)
	@@idset = %w(vpanes hpanes framewidth framethickness frameinset framematerial mullwidth mullheight glassinset glassthickness glassmaterial maxwallthickness makegroup frontonly joincorners)

	@@vpanes = 2
	@@hpanes = 2

	@@framewidth = 2.inch
#	@@frameheight = 2.inch
	@@framethickness = 4.inch
	@@frameinset = 4.inch
	@@framematerial = "FrameColor"

	@@mullwidth = 2.inch
	@@mullheight = 2.inch
#	@@mullthickness = 4.inch

	@@glassinset = 2.inch
	@@glassthickness = 1.inch
	@@glassmaterial = "GlassColor"

	@@maxwallthickness = 16.inch
	@@makegroup = "Yes"

	@@frontonly = "No"

	# Join selected faces that meet at a corner into one window. (Faces
	# joined by soft or smooth edges, like a curved wall, always join.)
	@@joincorners = "Yes"

	attr_accessor :mullwidth, :mullheight, :glassthickness, :framethickness, :framematerial, :glassmaterial, :values



#	protected	



	# WindowMaker.new opens the dialog. Tools and menu commands that only
	# build or rebuild windows use WindowMaker.new_for_tool.
	def initialize(mode = nil)
		bind_model
		show_dialog unless mode == :headless
	end

	def self.new_for_tool
		new(:headless)
	end



	# Points this object at the active model, and copies in styles saved by
	# older versions. Called again by each dialog action, because the user
	# may have switched models (Mac) while the dialog was open.
	def bind_model
		@model = Sketchup.active_model
		@sel = @model.selection
		StyleStore.migrate(@model)
	end



	# The style new or rebuilt windows will follow (an ID, or "" for none).
	# A library style is copied into the model (adopt_library_style) once
	# the operation has started, so the model carries it.
	def use_style(style_id)
		style = StyleStore.find(style_id, @model)
		@copy_style = nil
		unless style
			style = Library.find(style_id)
			@copy_style = style
		end
		@style_id = style ? style.id : ""
		@style_name = style ? style.name : ""
	end

	def adopt_library_style
		return unless @copy_style
		StyleStore.write(@model, @copy_style) unless StyleStore.find(@copy_style.id, @model)
		@copy_style = nil
	end



	# Checks the dialog values and copies them into instance variables.
	# Shows one message listing any problems and returns false.
	def load_values(values)
		@values = values

		# CHECK EVERY VALUE BEFORE CHANGING THE MODEL

		errors = []

		@vpanes = @values["vpanes"].to_s.strip
		@hpanes = @values["hpanes"].to_s.strip
		@vrule, problem = PaneLayout.parse(@vpanes)
		errors << "vertical panes: #{problem}" if problem
		@hrule, problem = PaneLayout.parse(@hpanes)
		errors << "horizontal panes: #{problem}" if problem

		lengths = {}
		%w(framewidth framethickness frameinset mullwidth mullheight glassinset glassthickness maxwallthickness).each do |id|
			lengths[id] = parse_length(@values[id])
			errors << "#{LABELS[id]}: \"#{@values[id]}\" is not a length" unless lengths[id]
		end
		%w(framewidth framethickness mullwidth mullheight glassthickness).each do |id|
			errors << "#{LABELS[id]} can't be negative" if lengths[id] && lengths[id] < 0
		end
		if lengths["maxwallthickness"] && lengths["maxwallthickness"] <= 0
			errors << "#{LABELS["maxwallthickness"]} must be more than zero"
		end
		# Butt glazing (4.7): the glass at the front with the whole frame
		# behind it. The glass inset is ignored.
		if @values["buttglazed"] == "Yes"
			if lengths["framewidth"] && lengths["framewidth"] <= 0
				errors << "#{LABELS["framewidth"]} must be more than zero for butt glazing"
			end
			if lengths["glassthickness"] && lengths["glassthickness"] <= 0
				errors << "#{LABELS["glassthickness"]} must be more than zero for butt glazing"
			end
		end

		unless errors.empty?
			UI.messagebox("Please fix these values:\n\n" + errors.join("\n"))
			return false
		end

		@framewidth = lengths["framewidth"]
		@framethickness = lengths["framethickness"]
		@frameinset = lengths["frameinset"]
		@framematerial = @values["framematerial"]

		@mullwidth = lengths["mullwidth"]
		@mullheight = lengths["mullheight"]

		@glassinset = lengths["glassinset"]
		@glassthickness = lengths["glassthickness"]
		@glassmaterial = @values["glassmaterial"]

		@maxwallthickness = lengths["maxwallthickness"]
		@@maxwallthickness = @maxwallthickness
		@makegroup = @values["makegroup"]
		@frontonly = @values["frontonly"]

		@makegroup = "Yes" unless @makegroup=="No"
		@frontonly = "No" unless @frontonly=="Yes"
		@joincorners = (@values["joincorners"] == "No") ? "No" : "Yes"
		# Run lines to the head (4.6): patterns and level lines go all the
		# way up, and panes under SLIVER of glass become spandrel panels.
		@tohead = @values["tohead"] == "Yes"
		@spandrelmaterial = @values["spandrelmaterial"]
		# Silicone joints (4.7, butt glazing only): 1/4" joints between the
		# panes, over the mullions.
		@siliconejoints = @values["siliconejoints"] != "No"
		@buttglazed = @values["buttglazed"] == "Yes"
		@glassinset = 0.to_l if @buttglazed

		true
	end



	# values: Hash of dialog field id => string, sent by the dialog.
	def apply(values, style_id = "")
		bind_model
		return unless load_values(values)
		save_last_values(values)
		use_style(style_id)
		@made = []
		create_windows(@sel.grep(Sketchup::Face))
		@made
	end

	# The windows create_windows made (4.6), found by comparing what's in
	# the active entities before and after.
	attr_reader :made



	# Builds windows on the given faces with these values (paint tool and
	# the Apply Windowizer Settings menu item).
	def apply_to_faces(faces, values, style_id = "")
		bind_model
		return unless load_values(values)
		use_style(style_id)
		create_windows(faces)
	end



	def create_windows(faces)
		faces = faces.select { |f| f.is_a?(Sketchup::Face) && f.valid? }
		return if faces.empty?

		# Ask once, up front, instead of once per face mid-operation.
		holed = faces.count { |f| f.loops.length > 1 }
		if holed > 0
			msg = (holed == 1 ? "1 face has holes" : "#{holed} faces have holes") +
				" (inner loops), which will be ignored. Continue?"
			return if UI.messagebox(msg, MB_OKCANCEL) == IDCANCEL
		end

		before = made_windows_scan&.map(&:holder)
		@made = []
		@model.start_operation("Windowizer", true)
		begin
			adopt_library_style
			# create_window erases and pushpulls geometry, so check each face
			# is still there.
			# Faces joined by soft edges (a curved wall) or at a corner make
			# one window.
			group_faces(faces, @joincorners == "Yes").each do |cluster|
				cluster = cluster.select(&:valid?)
				next if cluster.empty?
				cluster.length == 1 ? create_window(cluster[0]) : create_facet_window(cluster)
			end
			@model.commit_operation
			@made = before ? (made_windows_scan || []).reject { |w| before.include?(w.holder) } : []
		rescue PaneLayout::NoRoom => e
			@model.abort_operation
			UI.messagebox(e.message)
			return nil
		rescue Exception => e
			@model.abort_operation
			UI.messagebox("Windowizer could not create the window:\n#{e.message}")
			raise
		end
	end



	# The windows in the active entities, to find what create_windows made.
	# Only a convenience: nil if it can't be worked out.
	def made_windows_scan
		WindowData.find_all(@model.active_entities.to_a).map { |w| w }
	rescue StandardError
		nil
	end

	def facemanager
		# GET OPTIONS
	end



	def create_window(face)

		(@model == Sketchup.active_model) ? (nil) : (@model = Sketchup.active_model)

		# CHECK FOR MULTIPLE LOOPS

		# (Faces with inner loops are confirmed once in apply.)

		# COLLECT THE POINTS OF THE FACE, OMITTING COLLINEAR POINTS

		@entities = @model.active_entities

		@axes = face.normal.axes
		@points = face_outline(face)

		# Kept on the window group so Edit can rebuild it later.
		outline = @points.map { |pt| Geom::Point3d.new(pt.x, pt.y, pt.z) }
		normal = face.normal

		# FIND THE OPPOSITE FACE OF THE WALL

		v1 = face.normal.reverse
		vpt = face_center(face, @points)

		rpt,rv1 = raytest_local(vpt,v1)
#		puts "rpt: #{rpt}\trv1: #{rv1}"

		# CHECK FACE FOR A BOUNDING FACE ON AT LEAST TWO EDGES

		bounding_faces = []
		face.edges.each do |edge|
			tempfaces = edge.faces-[face]
			tempfaces.each do |tempface|
				bounding_faces << tempface if (tempface.normal.parallel?(face.normal) && tempface!=face)
			end
		end
		bounded = false
		bounded = true if bounding_faces.length >= 2
			

		# How the wall is opened, kept for restoring the face later (4.6):
		#   through - pushed through the wall (depth = wall thickness)
		#   open    - pushed in by depth, and the face found there erased
		#   none    - the face was just erased (not inside a wall face)
		cut = { "mode" => "none" }

		if bounded
			if @frontonly == "No"
				if rpt && rv1
					dist = vpt.distance(rpt)
					if dist < @maxwallthickness
						face.pushpull(-dist)
						cut = { "mode" => "through", "depth" => dist.to_f }
					else
						face.pushpull(-(window_depth+@frameinset))
						cut = { "mode" => "open", "depth" => (window_depth+@frameinset).to_f }
						rpt,rv1 = raytest_local(vpt,v1)
						if rpt && rv1
							rv1.each do |rventity|
								if (vpt.distance(rpt) <= (window_depth+@frameinset) && rventity.is_a?(Sketchup::Face))
									rventity.erase!
									break
								end
							end
						end
					end
				else
#					puts "no intersected geometry\nrpt: #{rpt}\trv1: #{rv1}"
					face.pushpull(-(window_depth+@frameinset))
					cut = { "mode" => "open", "depth" => (window_depth+@frameinset).to_f }
					rpt,rv1 = raytest_local(vpt,v1)
					if rpt && rv1
						rv1.each do |rventity|
							if (vpt.distance(rpt) <= @frameinset && rventity.is_a?(Sketchup::Face))
								rventity.erase!
								break
							end
						end
					end
				end
			else
#				puts "===== FRONT ONLY ====="
				face.pushpull(-@frameinset)
				cut = { "mode" => "open", "depth" => @frameinset.to_f }
				rpt,rv1 = raytest_local(vpt,v1)
#				puts "rpt: #{rpt}\trv1: #{rv1}"
				if rpt && rv1
					rv1.each do |rventity|
						if (vpt.distance(rpt) <= @frameinset && rventity.is_a?(Sketchup::Face))
							rventity.erase!
							break
						end
					end
				end
#				puts "rpt: #{rpt}\trv1: #{rv1}"
#				puts "active_model = #{Sketchup.active_model}"
#				puts "active_entities = #{Sketchup.active_model.active_entities}"
#				puts "stored variable @entities = #{@entities}"
			end
		else
			face.erase!
		end

#		puts "========================="
#		puts "active_model = #{Sketchup.active_model}"
#		puts "active_entities = #{Sketchup.active_model.active_entities}"
#		puts "stored variable @entities = #{@entities}"
		data = {
			id: WindowData.new_id, values: @values, style_id: @style_id, style_name: @style_name,
			outline: outline, normal: normal, center: vpt, bounded: bounded, cut: cut
		}
		build_window(v1, bounded, vpt, data)
	end



	# The corners of a face's outer loop, leaving out points in the middle of
	# straight runs.
	def face_outline(face)
		points = []
		verts = face.outer_loop.vertices
		verts.each_index do |i|
			ver1 = verts[i-2].position
			ver2 = verts[i-1].position
			ver3 = verts[i].position
			points << ver2 unless (ver1-ver2).parallel?(ver2-ver3)
		end
		points
	end



	# A point inside the face: the average of its corners, or, when that
	# falls outside (an L- or U-shaped face), the centre of one of the
	# face's triangles.
	def face_center(face, points)
		vpt = Geom::Point3d.new(
			points.map(&:x).sum / points.length,
			points.map(&:y).sum / points.length,
			points.map(&:z).sum / points.length)
		unless face.classify_point(vpt) == Sketchup::Face::PointInside
			mesh = face.mesh(0)
			tri = mesh.polygon_points_at(1)
			vpt = Geom::Point3d.new(
				tri.map(&:x).sum / 3.0, tri.map(&:y).sum / 3.0, tri.map(&:z).sum / 3.0)
		end
		vpt
	end



	# Builds the frame, mullions and glass in a new group (@frame), after the
	# wall opening has been made. Uses @points (the opening outline, which
	# this moves by the frame inset), @axes and @entities. v1 points into the
	# wall; bounded is true when the face sat inside a wall face. data is
	# stored on the window for Edit (see WindowData.store).
	#
	# For one facet of a curved or corner window (see facet_window.rb), data
	# is nil (the caller stores it), shared says which outline edges join
	# another facet (they get half a mullion instead of the frame width),
	# and @points has already been moved by the frame inset. Returns
	# [@frame, frameface].
	def build_window(v1, bounded, vpt, data, shared = nil)
		@frame = @entities.add_group
#		puts "@frame = #{@frame}"
#		puts "TRYING TO TRAP ERROR:  @frame = #{@frame}"

		# CREATE FRAME FACE

		@frameinset = @frameinset.to_l.to_f
		#puts @frameinset < 0

		if @frameinset > 0
			#puts ">0"
			v1.length = @frameinset
			#puts v1.length
			@points.collect{|p| p.transform!(v1)} if bounded && !shared
		elsif @frameinset < 0
			#puts "<0"
			v1.reverse! if @frameinset < 0
			v1.length = (@frameinset.abs)
			#puts v1.length
			@points.collect{|p| p.transform!(v1)} if bounded && !shared
			v1.reverse! if @frameinset < 0
		else
			#puts "=0"
			v2 = v1.reverse
			v2.length = 4
		end
		# Butt glazing (4.7): the glass face stays where the frame face
		# would be, and the whole frame (its full thickness) moves back
		# behind the glass.
		ssg = butt_glazed?
		depth = @framethickness
		if ssg
			front_points = @points.map { |p| Geom::Point3d.new(p.x, p.y, p.z) }
			to_back = Geom::Vector3d.new(v1.x, v1.y, v1.z)
			to_back.length = @glassthickness
			to_front = to_back.reverse
			@points = @points.map { |p| p.offset(to_back) }
		end

		frameface = @frame.entities.add_face(@points)

		# CREATE FRAME THICKNESS

		# Glass fins (4.7 preview): butt glazed with a mullion height of 0
		# has no head, sill or horizontal framing, only jambs and vertical
		# mullions. The frame is pushed piece by piece after the panes are
		# cut out (see below), not as one slab.
		fins = ssg && @mullheight.to_f.abs < 1e-6
		frame_normal = frameface.normal
		frame_plane = frameface.plane

		frameface.pushpull(-depth) if (@frontonly == "No" && !fins)# && bounded)

		# CREATE SUBFRAME FOR PANE TESTING

		towcs = (fromwcs = Geom::Transformation.axes(vpt,@axes[0],@axes[1],@axes[2])).inverse

		@subframe = @frame.entities.add_group
		edge_widths = nil
		if fins
			# Only edges that run straight up get a frame (or half a mullion
			# at a seam); head, sill and sloped edges get none.
			flat_points = @points.map { |p| p.transform(towcs) }
			widths = @points.each_index.map do |i|
				a = flat_points[i]
				b = flat_points[(i + 1) % @points.length]
				upright = (b.x - a.x).abs <= 1e-3 * [(b.y - a.y).abs, 1e-9].max
				if shared && shared[i]
					@mullwidth / 2.0
				else
					upright ? @framewidth.to_f : 0.0
				end
			end
			edge_widths = widths
			pts2 = Helpers.offset_edges(@points, widths, v1.reverse)
		elsif shared
			widths = shared.map { |s| s ? @mullwidth / 2.0 : @framewidth.to_f }
			edge_widths = widths
			pts2 = widths.any? { |w| w > 0 } ? Helpers.offset_edges(@points, widths, v1.reverse) : @points
		elsif @framewidth > 0
			pts2 = Helpers.offset_points(@points, -@framewidth)

			# CHECK THAT pts2 POINTS ARE WITHIN @points

			unless check_points(pts2,@points,towcs)
				pts2 = Helpers.offset_points(@points, @framewidth)
			end

		else
			pts2 = @points
		end
		subframeface = @subframe.entities.add_face(pts2)


		flatpts = pts2.collect{|p| p.transform(towcs)}
		minx = nil
		maxx = nil
		miny = nil
		maxy = nil

		flatpts.each do |pt|
			minx ? (minx = pt.x if pt.x < minx) : (minx = pt.x)
			miny ? (miny = pt.y if pt.y < miny) : (miny = pt.y)
			maxx ? (maxx = pt.x if pt.x > maxx) : (maxx = pt.x)
			maxy ? (maxy = pt.y if pt.y > maxy) : (maxy = pt.y)
		end

		# Where the glass goes (pane_layout.rb). Sizes in the pane fields are
		# measured from the opening's outer edge, the frame face outline.
		outer = @points.map { |p| p.transform(towcs) }
		quads = nil
		PaneLayout.with_sliver(@tohead ? TOHEAD_SLIVER : nil) do
			cols = PaneLayout.spans(@hrule, minx, maxx, outer.map(&:x).min, outer.map(&:x).max, @mullwidth.to_f)
			outer_h = outer.map(&:y).max - outer.map(&:y).min
			vrule = @row_rule || PaneLayout.fixed(@vrule, outer_h, maxy - miny, @mullheight.to_f)
			quads = sloped_panes(cols, vrule, flatpts, outer, minx, maxx)
			quads ||= leveled_panes(cols, flatpts, outer, minx, maxx) if PaneLayout.leveled?(@vrule)
			unless quads
				rows = PaneLayout.spans(vrule, miny, maxy, outer.map(&:y).min, outer.map(&:y).max, @mullheight.to_f)
				quads = []
				rows.each do |y0, y1|
					cols.each { |x0, x1| quads << [[x0, y0], [x1, y0], [x1, y1], [x0, y1]] }
				end
			end
		end
		quads = quads.map { |q| q.each_with_object([]) { |pt, out| out << pt unless out.any? { |o| (o[0] - pt[0]).abs < 1e-4 && (o[1] - pt[1]).abs < 1e-4 } } }.select { |q| q.length >= 3 }
		# Slivers become spandrel panels (Run lines to the head), except when
		# butt glazed, where every pane is glass whatever its shape or size.
		@spandrels = (@tohead && !butt_glazed?) ? quads.select { |q| sliver_pane?(q) } : []
		@igpoints = quads.map { |pane| pane.map { |px, py| Geom::Point3d.new(px, py, 0).transform(fromwcs) } }

		# Pane outlines flattened to the face plane, computed once (check_edge
		# used to recompute them for every edge).
		@flat_igpoints = @igpoints.map { |poly| poly.map { |pt| pt.transform(towcs) } }

		isolate_panes_by_intersection(subframeface, towcs, v2)

		@newpanes = []
		@pane_centers = nil

		if ssg
			edge_widths ||= Array.new(pts2.length, @framewidth.to_f)
			@newpanes, @pane_centers = butt_glass(pts2, edge_widths, shared, towcs, to_front, @points)
		elsif @glassinset != 0
			v1.length = @glassinset

			faces = @subframe.entities.grep(Sketchup::Face)
			faces.each{|pane| @newpanes << pane.vertices.collect{|v| v.position.transform(v1)} }
		end
			
		# Panes with a mullion of 0 between them (4.7) share an edge, which
		# split their opening in the frame into several faces, and only one
		# of them was pushed through. Erase those edges while the panes are
		# still in their own group (in the frame, nested in the frame face,
		# SketchUp can drop both faces instead of merging them). No mullion
		# is drawn there; the glass (worked out above) keeps its own panes.
		shared_edges = @subframe.entities.grep(Sketchup::Edge).select { |e| e.faces.length == 2 }
		@subframe.entities.erase_entities(shared_edges) unless shared_edges.empty?

		# Glass fins: the openings, flattened, to tell them from the frame
		# pieces once they are exploded into the frame.
		openings = fins ? @subframe.entities.grep(Sketchup::Face).map { |f| f.outer_loop.vertices.map { |v| v.position.transform(towcs) } } : nil

		@subframe.explode

		if fins
			# The openings reach the head and sill, so they cut the frame face
			# into separate jambs and mullions. Erase the openings and push
			# each piece back on its own.
			in_plane = @frame.entities.grep(Sketchup::Face).select do |f|
				f.normal.parallel?(frame_normal) && f.vertices.all? { |v| v.position.distance_to_plane(frame_plane) < 1e-3 }
			end
			opening_faces, pieces = in_plane.partition do |f|
				flat = f.vertices.map { |v| v.position.transform(towcs) }
				openings.any? { |poly| flat.all? { |pt| Geom.point_in_polygon_2D(pt, poly, true) } }
			end
			@frame.entities.erase_entities(opening_faces) unless opening_faces.empty?
			loose = @frame.entities.grep(Sketchup::Edge).select { |e| e.faces.empty? }
			@frame.entities.erase_entities(loose) unless loose.empty?
			if @frontonly == "No"
				# Back into the wall, whichever way each piece faces.
				pieces.each { |f| f.pushpull(f.normal.samedirection?(frame_normal) ? -depth : depth) if f.valid? }
			end
			frameface = pieces.find(&:valid?) || @frame.entities.grep(Sketchup::Face).first
		end

		(fins ? [] : frameface.loops).each do |loop|
			if loop == frameface.outer_loop
				loop.edges.each do |edge|
					edge.faces.each do |face|
						next if face == frameface
						if @frontonly == "No"
							face.pushpull(-depth) if face.normal.parallel?(frameface.normal)
						else
							if @glassinset > 0
								face.pushpull(-@glassinset) if face.normal.parallel?(frameface.normal)
							end
						end
					end
				end
			else
				loop.edges[0].faces.each do |face|
					next if face == frameface
					if @frontonly == "No"
						face.pushpull(-depth)
					elsif !ssg
						face.pushpull(-@glassinset)
					end
				end
			end
		end

		if @frontonly == "Yes" && !fins
			# Erasing while looping over the live collection can skip faces.
			@frame.entities.grep(Sketchup::Face).each do |ent|
				next unless ent.valid?
				ent.erase! if (ent.normal.parallel?(frameface.normal) && ent != frameface)
			end
		end

		@panes = @frame.entities.add_group
		v1.length = @glassthickness if @glassthickness != 0

		spandrel = @spandrels.empty? ? nil : ensure_material(@spandrelmaterial, :spandrel)
		# Butt glazing: the glass is one face at the front (both sides
		# glass), and with Silicone joints the gaps between the panes are
		# filled with a silicone face. The outline face goes in first so the
		# panes split it, leaving the joints.
		fronts = []
		joints = nil
		if ssg
			glass = ensure_material(@glassmaterial, :glass)
			joints = (@siliconejoints && !@newpanes.empty?) ? @panes.entities.add_face(front_points) : nil
		end
		@newpanes.each_with_index do |pane, i|
			front = @panes.entities.add_face(pane)
			back = nil
			if ssg
				next unless front
				fronts << front
				front.material = glass
				front.back_material = glass
			else
				(back = @panes.entities.add_face(pane.collect{|p| p.transform(v1)})).reverse! unless (@glassthickness == 0 || @frontonly == "Yes")
			end
			next unless spandrel && front
			# A pane inside a spandrel quad (Run lines to the head) is a panel.
			if @pane_centers
				cx, cy = @pane_centers[i]
			else
				flat = pane.map { |p| p.transform(towcs) }
				cx = flat.sum(&:x) / flat.length
				cy = flat.sum(&:y) / flat.length
			end
			if @spandrels.any? { |q| inside_quad?(q, cx, cy) }
				front.material = spandrel
				front.back_material = spandrel
				if back
					back.material = spandrel
					back.back_material = spandrel
				end
			end
		end

		if joints
			silicone = ensure_material(nil, :silicone)
			@panes.entities.grep(Sketchup::Face).each do |f|
				next if fronts.include?(f)
				f.material = silicone
				f.back_material = silicone
			end
		end

		@panes.material = ensure_material(@glassmaterial, :glass)
		@frame.material = ensure_material(@framematerial, :frame)
		@panes.explode

		if data.nil?
			# One facet of a curved or corner window: the caller stores it.
		elsif @makegroup=="No"
			# No group: the frame face keeps the data, and every face is tagged
			# with the window's ID so Edit can find all the pieces.
			@frame.entities.grep(Sketchup::Face).each { |f| WindowData.tag(f, data[:id]) }
			WindowData.store(frameface, data, "frame")
			@frame.explode
		else
			WindowData.store(@frame, data, "window")
		end
		[@frame, frameface]
	end


	# Rebuilds an existing window (WindowData::Window) with new dialog
	# values, in place, as one undo step. The wall opening is kept as it is,
	# so the cut-related values (frame inset, front side only, join corners)
	# keep the window's own. style_id is the style it will follow ("" for
	# none). Returns the rebuilt Window, or nil.
	def rebuild_window(window, values, style_id = "")
		bind_model
		return nil unless window && window.valid? && window.editable?
		@model.start_operation("Edit Windowizer Window", true)
		rebuilt = nil
		begin
			rebuilt = rebuild_in_place(window, values, style_id)
			rebuilt ? @model.commit_operation : @model.abort_operation
		rescue PaneLayout::NoRoom => e
			@model.abort_operation
			UI.messagebox(e.message)
			return nil
		rescue Exception => e
			@model.abort_operation
			UI.messagebox("Windowizer could not rebuild the window:\n#{e.message}")
			raise
		end
		rebuilt
	end



	# rebuild_window without its own operation, for rebuilding several
	# windows as one undo step. Returns the rebuilt Window, or nil when the
	# values aren't valid (after saying why).
	def rebuild_in_place(window, values, style_id = "")
		return nil unless window && window.valid? && window.editable?
		old = window.values
		values = values.merge(old.select { |k, _| WindowData::CUT_KEYS.include?(k) })
		return nil unless load_values(values)
		use_style(style_id)
		adopt_library_style

		geo = WindowData.geometry_for(window)
		@entities = window.entities
		data = {
			id: window.id, values: @values, style_id: @style_id, style_name: @style_name,
			outline: geo[:outline], normal: geo[:normal], center: geo[:center],
			bounded: geo[:bounded], cut: geo[:cut], facets: geo[:facets]
		}
		WindowData.remove(window)
		if geo[:facets]
			build_facet_window(geo[:facets], geo[:bounded], data)
		else
			@points = geo[:outline].map { |pt| Geom::Point3d.new(pt.x, pt.y, pt.z) }
			@axes = geo[:normal].axes
			build_window(geo[:normal].reverse, geo[:bounded], geo[:center], data)
		end
		if @makegroup == "Yes"
			WindowData.find(@frame)
		else
			frame = @entities.grep(Sketchup::Face).find { |f|
				f.get_attribute(WindowData::DICT, "role") == "frame" && f.get_attribute(WindowData::DICT, "id") == data[:id] }
			frame ? WindowData.find(frame) : nil
		end
	end



	# Raytest from a point in the active editing context. Since SketchUp 2020,
	# positions inside an open group are local, but Model#raytest works in
	# model coordinates, so convert there and back. Hidden geometry is ignored.
	# Returns [hit_point_local, path] or nil.
	def raytest_local(point, direction)
		t = @model.edit_transform
		hit = @model.raytest([point.transform(t), direction.transform(t)], true)
		return nil unless hit
		[hit[0].transform(t.inverse), hit[1]]
	end



	DEFAULT_MATERIALS = {
		:frame => { :name => "FrameColor", :color => [90, 90, 90], :alpha => 1.0 },
		:glass => { :name => "GlassColor", :color => [150, 195, 215], :alpha => 0.35 },
		:spandrel => { :name => "SpandrelColor", :color => [70, 72, 78], :alpha => 1.0 },
		:silicone => { :name => "SiliconeColor", :color => [30, 30, 32], :alpha => 1.0 }
	}

	# Returns the named material, creating it if the model doesn't have it.
	# A blank name (no material picked) uses FrameColor or GlassColor.
	def ensure_material(name, kind)
		defaults = DEFAULT_MATERIALS[kind]
		name = defaults[:name] if name.nil? || name.to_s.strip.empty?
		material = @model.materials[name]
		return material if material
		material = @model.materials.add(name)
		material.color = Sketchup::Color.new(*defaults[:color])
		material.alpha = defaults[:alpha]
		material
	end



	LABELS = {
		"framewidth" => "frame width", "framethickness" => "frame thickness",
		"frameinset" => "frame inset", "mullwidth" => "mullion width",
		"mullheight" => "mullion height", "glassinset" => "glass inset",
		"glassthickness" => "glass thickness", "maxwallthickness" => "max wall thickness"
	}

	# Parses a length typed in the dialog ("2", "2\"", "50mm", "1' 4\"").
	# A bare number uses the model's units. Returns a Length or nil.
	def parse_length(text)
		text = text.to_s.strip
		return nil if text.empty?
		text.to_l
	rescue ArgumentError
		Float(text).to_l rescue nil
	end



	# Pane counts are a whole number ("3") or proportions ("1,2,1").
	# Returns an error message, or nil if the value is fine.



	# Build a box per pane, intersect the boxes
	# with the opening face, then delete the edges that aren't pane edges.
	# Rows that follow a sloping head or sill (4.5.4). When the opening's
	# top and bottom are each one straight line (a facet under a raked
	# head, say), the rows are worked out at each column's two edges, so
	# sizes from the sill run parallel to the sill, sizes from the head
	# parallel to the head, and shares slope evenly between. Returns pane
	# quads in face coordinates, or nil for level rows (a level head, an
	# arch or gable, or a rule that gives different rows at each edge).
	def sloped_panes(cols, rule, inner, outer, minx, maxx)
		return nil if PaneLayout.leveled?(@vrule)
		return nil unless straight_top_bottom?(inner, minx, maxx) && straight_top_bottom?(outer, minx, maxx)
		a = extent_at(inner, minx)
		b = extent_at(inner, maxx)
		return nil unless a && b
		return nil if (a[0] - b[0]).abs < 1e-3 && (a[1] - b[1]).abs < 1e-3
		mull = @mullheight.to_f
		rows_at = lambda do |x|
			i = extent_at(inner, x)
			o = extent_at(outer, x)
			PaneLayout.spans(rule, i[0], i[1], o[0], o[1], mull)
		end
		quads = []
		cols.each do |x0, x1|
			r0 = rows_at.call(x0)
			r1 = rows_at.call(x1)
			return nil unless r0.length == r1.length
			r0.zip(r1).each { |(a0, a1), (b0, b1)| quads << [[x0, a0], [x1, b0], [x1, b1], [x0, a1]] }
		end
		quads
	end

	# Rows with =* or <max under a sloping head (4.5.5): =* mullions and
	# <max mullions stay level (parallel to the sill), the rest follow the
	# head as in sloped_panes. The rule is worked out for the opening's
	# short and tall ends (the whole run's, for a curved run: @row_heights)
	# so it's the same on every facet. Returns quads, or nil for the level
	# rows of a rectangle (spans gives the same thing).
	def leveled_panes(cols, inner, outer, minx, maxx)
		return nil unless straight_top_bottom?(inner, minx, maxx) && straight_top_bottom?(outer, minx, maxx)
		ox = outer.map(&:x).minmax
		heights = ox.map { |x| e = extent_at(outer, x); e[1] - e[0] }
		return nil if @row_heights.nil? && (heights[0] - heights[1]).abs < 1e-3
		short, tall = @row_heights || heights.minmax
		mull = @mullheight.to_f
		terms = PaneLayout.plan(@vrule, short, tall, mull)
		quads = []
		cols.each do |x0, x1|
			at = [x0, x1].map { |x| [extent_at(inner, x), extent_at(outer, x)] }
			ks = at.map { |_i, o| PaneLayout.pitch_fits(terms, o[0], o[1], mull) }
			if @tohead
				# Lines run on until they meet the head, inside the column too.
				k = ks.max
				e0, e1 = at.map { |i, o| clamped_edges(PaneLayout.plan_lines(terms, o[0], o[1], k), i[0], i[1], mull) }
				e0.zip(e1).each_slice(2) do |(a0, b0), (a1, b1)|
					next if a1 - a0 < 1e-4 && b1 - b0 < 1e-4
					quads << [[x0, a0], [x1, b0], [x1, b1], [x0, a1]]
				end
				next
			end
			k = ks.min
			r0, r1 = at.map { |i, o| PaneLayout.lines_spans(PaneLayout.plan_lines(terms, o[0], o[1], k), i[0], i[1], mull) }
			return nil unless r0.length == r1.length
			r0.zip(r1).each { |(a0, a1), (b0, b1)| quads << [[x0, a0], [x1, b0], [x1, b1], [x0, a1]] }
		end
		quads
	end

	# Least glass kept with Run lines to the head on: lines go right up,
	# short of making a pane too thin to draw.
	TOHEAD_SLIVER = 0.25

	# ---- Butt glazing (4.7) ------------------------------------------------

	# Width of the silicone joints between butt-glazed panes: 1/4" (6 mm).
	SSG_JOINT = 0.25
	# True when Butt glazed is on: 2-sided structural silicone glazing,
	# with the glass at the front and the head, sill, jambs and mullions
	# all behind it. (A glass inset of 0 without it still leaves the panes
	# open, as before 4.7.)
	def butt_glazed?
		@buttglazed ? true : false
	end

	# How deep the window goes into the wall from its front: the frame
	# thickness, plus the glass in front of it when butt glazed.
	def window_depth
		butt_glazed? ? @framethickness + @glassthickness : @framethickness
	end

	# The butt-glazed glass: each pane hole of the subframe grown out over
	# the frame and mullions, then moved forward to the front of the glass.
	# Edges on the subframe outline grow by that edge's frame width (to the
	# outer edge), or at a seam of a curved or corner window to half a
	# joint short of the seam. Edges along a mullion grow to half a joint
	# short of its centerline (to the centerline with Silicone joints off).
	# Each grown pane is clipped to the window's outline (outer): where
	# two of a pane's edges meet at a sharp angle (a level line running
	# into a sloping head), growing them can shoot a long spike past it.
	# Returns [pane point lists, [x, y] of each pane's center before
	# growing, flattened] (the centers are for spandrel checks).
	def butt_glass(outline, edge_widths, shared, towcs, to_front, outer)
		joint = @siliconejoints ? SSG_JOINT : 0.0
		flat_outline = outline.map { |p| p.transform(towcs) }
		fromwcs = towcs.inverse
		clip = outer.map { |p| p.transform(towcs) }.map { |p| [p.x.to_f, p.y.to_f] }
		clip = nil unless convex_2d?(clip)
		normal = @axes[2]
		panes = []
		centers = []
		@subframe.entities.grep(Sketchup::Face).each do |face|
			pts = face.outer_loop.vertices.map(&:position)
			flat = pts.map { |p| p.transform(towcs) }
			widths = pts.each_index.map do |i|
				a = flat[i]
				b = flat[(i + 1) % pts.length]
				k = outline_edge(flat_outline, a, b)
				if k
					seam = shared && shared[k]
					-(edge_widths[k].to_f - (seam ? joint / 2.0 : 0.0))
				else
					vertical = (b.x - a.x).abs < (b.y - a.y).abs
					-(((vertical ? @mullwidth : @mullheight).to_f - joint) / 2.0)
				end
			end
			grown = Helpers.offset_edges(pts, widths, normal)
			if clip
				z = flat[0].z
				poly = clip_convex_2d(grown.map { |p| q = p.transform(towcs); [q.x.to_f, q.y.to_f] }, clip)
				next if poly.length < 3
				grown = poly.map { |x, y| Geom::Point3d.new(x, y, z).transform(fromwcs) }
			end
			panes << grown.map { |p| p.offset(to_front) }
			centers << [flat.sum(&:x) / flat.length, flat.sum(&:y) / flat.length]
		end
		[panes, centers]
	end

	# True when a flat polygon ([x, y] pairs) is convex.
	def convex_2d?(poly)
		n = poly.length
		return false if n < 3
		sign = 0
		poly.each_index do |i|
			a, b, c = poly[i], poly[(i + 1) % n], poly[(i + 2) % n]
			cross = (b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0])
			next if cross.abs < 1e-9
			s = cross > 0 ? 1 : -1
			return false if sign != 0 && s != sign
			sign = s
		end
		sign != 0
	end

	# A flat polygon clipped to a convex one (Sutherland-Hodgman); both are
	# [x, y] pairs, either way around.
	def clip_convex_2d(subject, clip)
		area = 0.0
		clip.each_index { |i| a, b = clip[i], clip[(i + 1) % clip.length]; area += a[0] * b[1] - b[0] * a[1] }
		dir = area > 0 ? 1.0 : -1.0
		inside = lambda { |p, a, b| dir * ((b[0] - a[0]) * (p[1] - a[1]) - (b[1] - a[1]) * (p[0] - a[0])) >= -1e-6 }
		cross = lambda do |p, q, a, b|
			d1 = [q[0] - p[0], q[1] - p[1]]
			d2 = [b[0] - a[0], b[1] - a[1]]
			den = d1[0] * d2[1] - d1[1] * d2[0]
			return q if den.abs < 1e-12
			t = ((a[0] - p[0]) * d2[1] - (a[1] - p[1]) * d2[0]) / den
			[p[0] + t * d1[0], p[1] + t * d1[1]]
		end
		out = subject
		clip.each_index do |i|
			a, b = clip[i], clip[(i + 1) % clip.length]
			input = out
			out = []
			input.each_index do |j|
				cur = input[j]
				prev = input[j - 1]
				if inside.call(cur, a, b)
					out << cross.call(prev, cur, a, b) unless inside.call(prev, a, b)
					out << cur
				elsif inside.call(prev, a, b)
					out << cross.call(prev, cur, a, b)
				end
			end
			break if out.empty?
		end
		out.each_with_object([]) { |p, acc| acc << p unless acc.any? { |o| (o[0] - p[0]).abs < 1e-6 && (o[1] - p[1]).abs < 1e-6 } }
	end

	# Index of the outline edge (flattened points) that the segment a-b
	# lies along, or nil.
	def outline_edge(poly, a, b)
		poly.each_index do |k|
			p = poly[k]
			q = poly[(k + 1) % poly.length]
			return k if on_segment_2d?(a, p, q) && on_segment_2d?(b, p, q)
		end
		nil
	end

	def on_segment_2d?(pt, p, q, tol = 1e-3)
		dx = q.x - p.x
		dy = q.y - p.y
		len = Math.hypot(dx, dy)
		return false if len < 1e-9
		t = ((pt.x - p.x) * dx + (pt.y - p.y) * dy) / (len * len)
		return false if t < -tol / len || t > 1 + tol / len
		Math.hypot(pt.x - (p.x + t * dx), pt.y - (p.y + t * dy)) < tol
	end

	# Glass edges [bottom, top, bottom, top, ...] between centerlines, each
	# held inside the opening, so lines past the head make empty panes
	# (dropped) rather than a different count at each column edge.
	def clamped_edges(lines, inner_lo, inner_hi, mull)
		edges = [inner_lo] + lines.flat_map { |l| [l - mull / 2.0, l + mull / 2.0] } + [inner_hi]
		edges.map { |e| [[e, inner_lo].max, inner_hi].min }
	end

	def inside_quad?(quad, x, y)
		inside = false
		quad.each_with_index do |(x1, y1), i|
			x2, y2 = quad[(i + 1) % quad.length]
			if (y1 > y) != (y2 > y) && x < (x2 - x1) * (y - y1) / (y2 - y1) + x1
				inside = !inside
			end
		end
		inside
	end

	# A pane with less than SLIVER of glass across some of its width.
	def sliver_pane?(quad)
		xs = quad.map(&:first).minmax
		return false if xs[1] - xs[0] < 1e-6
		[0.02, 0.5, 0.98].any? do |t|
			x = xs[0] + (xs[1] - xs[0]) * t
			e = extent_at(quad.map { |px, py| Geom::Point3d.new(px, py, 0) }, x)
			e && e[1] - e[0] < PaneLayout::SLIVER
		end
	end

	# [bottom, top] of a flat polygon along the vertical line at x.
	def extent_at(poly, x)
		ys = []
		poly.each_with_index do |p, i|
			q = poly[(i + 1) % poly.length]
			lo, hi = [p.x, q.x].minmax
			next if x < lo - 1e-6 || x > hi + 1e-6
			if (q.x - p.x).abs < 1e-9
				ys << p.y << q.y
			else
				ys << p.y + (q.y - p.y) * (x - p.x) / (q.x - p.x)
			end
		end
		ys.empty? ? nil : ys.minmax
	end

	# True when the polygon's top and bottom, between lo and hi, are each
	# one straight line (checked at a few points inside).
	def straight_top_bottom?(poly, lo, hi)
		return false unless hi - lo > 1e-3
		xs = [0.05, 0.3, 0.5, 0.7, 0.95].map { |t| lo + (hi - lo) * t }
		es = xs.map { |x| extent_at(poly, x) }
		return false if es.any?(&:nil?)
		[0, 1].all? do |k|
			slope = (es[-1][k] - es[0][k]) / (xs[-1] - xs[0])
			es.each_with_index.all? { |e, j| (e[k] - (es[0][k] + slope * (xs[j] - xs[0]))).abs < 1e-3 }
		end
	end

	def isolate_panes_by_intersection(subframeface, towcs, v2)
	#	CREATE BOXES FOR INTERSECTING

		@intersectgroup = @frame.entities.add_group
		@igents = @intersectgroup.entities

		@igfaces = []
		@igpoints.each do |facepts|
			if @frameinset == 0
				facepts = facepts.collect{|pt| pt.transform(v2)}
			end
			@igfaces << @igents.add_face(facepts.uniq)
		end

		@igfaces.each{|face| face.pushpull(-(@maxwallthickness * 2)); face.pushpull(@maxwallthickness)}
		

		junktransformation = Geom::Transformation.new

	#	entities.intersect_with(recurse, transformation1, target entities, transformation2, hidden, entities2)
		@igents.intersect_with(nil, junktransformation, @subframe.entities, junktransformation, nil, @subframe)
		@intersectgroup.erase!

	#	ISOLATE PANE FACES

		@delete_edges = []

		# find_faces adds faces to this collection, so loop over a copy.
		@subframe.entities.grep(Sketchup::Edge).each do |ent|
			next unless ent.valid?
			ent.find_faces
			check_edge(ent,towcs)
		end

		@delete_edges.each do |edge|
			edge.erase! if edge.valid?
		end
	end



	def check_edge(edge,towcs)
		pt1 = edge.start.position
		pt2 = edge.end.position
		midpoint = (Geom::Point3d.new([(pt1.x+pt2.x)/2,(pt1.y+pt2.y)/2,(pt1.z+pt2.z)/2])).transform!(towcs)

		@flat_igpoints.each do |polygon|
			return if Geom.point_in_polygon_2D(midpoint,polygon,true)
		end

		@delete_edges << edge
	end



	def check_points(points,poly,towcs)
		polygon = poly.collect{|pt| pt.transform(towcs)}
		points.each do |point|
			pt1 = point.transform(towcs)
			return nil unless Geom.point_in_polygon_2D(pt1,polygon,false)
		end

		return true
	end



	def edit_window
		# ADD CODE
	end



	def erase_window
		# ADD CODE
	end



	def inherit_settings
		# ADD CODE
	end



	def apply_style
		# ADD CODE
	end



#	public



#	def Windowizer4.mainmenutest
#		@sel.each{|ent| return true if ent.typename=="Face"}
#	end



#	def Windowizer4.w4menutest
#		@sel.each{|ent| return true if ent.typename=="Face" && ent.get_attributes("Windowizer")}
#	end



	def self.show_dialog
		new
	end

		
#####
#
#	axes = face.normal.axes
#	
#####


end # class WindowMaker

end # module Windowizer
end # module Smustard
