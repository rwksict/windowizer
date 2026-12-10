# Copyright 2004-2026 Rick Wilson
#
# Delete Window (Restore Face) and Find Missing Windows (4.6).
#
# Every window has a record in the model (the registry): its ID, where it
# lives, its outline, how the wall was cut, and its settings. Delete Window
# uses the window itself; Find Missing Windows uses the records of windows
# that were erased by hand (with the Erase tool), so no observer is needed:
# the dialog compares the records with the windows when it opens.
#
# Restoring removes the window's reveals, puts the face back (and the back
# of the wall, when the opening went through), and leaves the face
# carrying the window's settings and style, so windowizing it again picks
# them up.

require 'sketchup.rb'
require 'json'

module Smustard
module Windowizer

module Registry

	DICT = "Smustard_Windowizer_Registry"

	# Where a window lives: "model", or the persistent ID of the group or
	# component definition whose entities hold it.
	def self.place_of(entities, model = Sketchup.active_model)
		owner = entities.respond_to?(:parent) ? entities.parent : nil
		return "model" if owner.nil? || owner.is_a?(Sketchup::Model)
		owner.respond_to?(:persistent_id) ? owner.persistent_id.to_s : "model"
	end

	def self.entities_at(place, model = Sketchup.active_model)
		return model.entities if place.to_s == "model"
		defn = model.definitions.find { |d| d.persistent_id.to_s == place.to_s }
		defn ? defn.entities : nil
	end

	# Records (or updates) a window. Coordinates are those of the entities
	# it lives in.
	def self.record(window, model = Sketchup.active_model)
		return unless window && window.valid? && window.editable?
		geo = WindowData.geometry_for(window)
		rec = {
			"id" => window.id, "place" => place_of(window.entities, model),
			"outline" => geo[:outline].map(&:to_a), "normal" => geo[:normal].to_a,
			"center" => geo[:center].to_a, "bounded" => geo[:bounded], "cut" => geo[:cut],
			"facets" => geo[:facets] && geo[:facets].map { |f|
				{ "outline" => f[:outline].map(&:to_a), "normal" => f[:normal].to_a, "center" => f[:center].to_a,
				  "shared" => f[:shared], "soft" => f[:soft] } },
			"settings" => WindowData.settings_from_values(window.values),
			"style_id" => window.holder.get_attribute(WindowData::DICT, "style_id").to_s,
			"style_name" => window.holder.get_attribute(WindowData::DICT, "style_name").to_s
		}
		model.set_attribute(DICT, window.id, rec.to_json)
	end

	def self.forget(id, model = Sketchup.active_model)
		dict = model.attribute_dictionary(DICT)
		dict.delete_key(id) if dict && dict[id]
	end

	def self.all(model = Sketchup.active_model)
		dict = model.attribute_dictionary(DICT)
		return [] unless dict
		dict.keys.map { |k| (JSON.parse(dict[k].to_s) rescue nil) }.compact
	end

	def self.find(id, model = Sketchup.active_model)
		json = model.get_attribute(DICT, id)
		json ? (JSON.parse(json) rescue nil) : nil
	end

	# Brings the records up to date with the windows: copies (pasted
	# windows share their original's ID) get new IDs, windows built before
	# 4.6 get records. Returns the records of windows that are gone.
	def self.check(model = Sketchup.active_model)
		windows = WindowData.all_windows(model).select(&:editable?)
		by_id = windows.group_by(&:id)
		needed = by_id.any? { |id, list| list.length > 1 || !find(id, model) }
		model.start_operation("Windowizer Records", true, false, true) if needed
		by_id.each do |id, list|
			if list.length > 1
				# Keep the ID on the one nearest the recorded spot; the copies
				# get their own.
				rec = find(id, model)
				keep = rec ? list.min_by { |w| WindowData.geometry_for(w)[:center].distance(Geom::Point3d.new(*rec["center"])) } : list.first
				(list - [keep]).each { |w| WindowData.set_id(w, WindowData.new_id); record(w, model) }
				record(keep, model) unless rec
			elsif !find(id, model)
				record(list.first, model)
			end
		end
		model.commit_operation if needed
		ids = WindowData.all_windows(model).map(&:id)
		all(model).reject { |r| ids.include?(r["id"]) }
	end

end # module Registry



class WindowMaker

	# Delete Window (Restore Face): removes the windows, restores their
	# faces, as one undo step. Selects the restored faces. Returns them.
	def delete_windows(windows)
		bind_model
		windows = windows.select { |w| w.valid? && w.editable? }
		return [] if windows.empty?
		@model.start_operation(windows.length == 1 ? "Delete Windowizer Window" : "Delete Windowizer Windows", true)
		faces = []
		begin
			windows.each do |w|
				rec = record_hash(w)
				ents = w.entities
				WindowData.remove(w)
				faces.concat(restore_record(rec, ents))
				Registry.forget(rec["id"], @model)
			end
			@model.commit_operation
		rescue Exception => e
			@model.abort_operation
			UI.messagebox("Windowizer could not delete the window:\n#{e.message}")
			raise
		end
		select_faces(faces)
		faces
	end

	# Find Missing Windows: restores windows erased by hand from their
	# records. A window whose wall is gone is skipped. Returns
	# [faces, skipped records].
	def restore_missing(records)
		bind_model
		faces = []
		skipped = []
		@model.start_operation("Restore Windowizer Windows", true)
		begin
			records.each do |rec|
				ents = Registry.entities_at(rec["place"], @model)
				made = ents ? restore_record(rec, ents, true) : nil
				if made.nil? || made.empty?
					skipped << rec
				else
					faces.concat(made)
					Registry.forget(rec["id"], @model)
				end
			end
			@model.commit_operation
		rescue Exception => e
			@model.abort_operation
			UI.messagebox("Windowizer could not restore the windows:\n#{e.message}")
			raise
		end
		select_faces(faces)
		[faces, skipped]
	end

	# Group Window Parts: rebuilds ungrouped windows ("Make group" off) as
	# grouped ones, in place, as one undo step.
	def group_window_parts(windows)
		bind_model
		windows = windows.select { |w| w.valid? && w.kind == :ungrouped }
		return [] if windows.empty?
		@model.start_operation("Group Windowizer Window Parts", true)
		made = []
		begin
			windows.each do |w|
				r = rebuild_in_place(w, w.values.merge("makegroup" => "Yes"), w.holder.get_attribute(WindowData::DICT, "style_id").to_s)
				made << r if r
			end
			@model.commit_operation
		rescue Exception => e
			@model.abort_operation
			UI.messagebox("Windowizer could not group the window:\n#{e.message}")
			raise
		end
		@model.selection.clear
		made.each { |w| @model.selection.add(w.holder) }
		made
	end

	# The menu item: opens the dialog, which checks and lists them.
	def self.find_missing
		missing = Registry.check
		if missing.empty?
			UI.messagebox(Strings["No windows are missing. Windowizer keeps a record of each window, so one erased by hand can be restored here."])
		else
			WindowMaker.new
			refresh_dialog
		end
	end

	def select_faces(faces)
		faces = faces.select(&:valid?)
		return if faces.empty?
		@model.selection.clear
		@model.selection.add(faces)
	end

	# A window's record, from the window itself (Delete Window).
	def record_hash(window)
		Registry.record(window, @model)
		Registry.find(window.id, @model)
	end

	# Puts a window's face back from its record: removes the reveals, adds
	# the face (and the back of the wall for a through cut), and stores the
	# settings on the face. With check_wall, a bounded window whose wall
	# edges are all gone isn't restored (returns nil). Returns the faces.
	def restore_record(rec, ents, check_wall = false)
		facets = record_facets(rec)
		cut = rec["cut"] || {}
		mode = cut["mode"].to_s
		depths = if rec["facets"] then cut["depths"] else [cut["depth"]] end
		depths = nil unless depths.is_a?(Array) && depths.all? { |d| d.is_a?(Numeric) && d > SAME_POINT }

		if check_wall && rec["bounded"] && !wall_there?(ents, facets)
			return nil
		end

		backs = depths ? into_wall(facets, depths) : nil
		if backs && (mode == "through" || mode == "open")
			remove_opening(ents, facets, backs, mode)
		end

		made = []
		facets.each do |f|
			face = add_face_to(ents, f[:outline], f[:normal])
			made << face if face
		end
		soften_seams(ents, facets)
		if backs && mode == "through"
			facets.each_with_index { |f, i| add_face_to(ents, backs[i], f[:normal].reverse) }
		end

		made.each do |face|
			face.set_attribute(WindowData::DICT, "restored", rec["settings"].to_json)
			face.set_attribute(WindowData::DICT, "restored_style", rec["style_id"].to_s)
		end
		made
	end

	def record_facets(rec)
		list = rec["facets"] || [{ "outline" => rec["outline"], "normal" => rec["normal"], "center" => rec["center"],
		                           "shared" => [false] * rec["outline"].length }]
		list.map do |f|
			{ outline: f["outline"].map { |a| Geom::Point3d.new(*a) },
			  normal: Geom::Vector3d.new(*f["normal"]).normalize,
			  center: Geom::Point3d.new(*f["center"]),
			  shared: f["shared"] || [false] * f["outline"].length,
			  soft: f["soft"] }
		end
	end

	# Some edge of the wall still runs along the outline.
	def wall_there?(ents, facets)
		edges = ents.grep(Sketchup::Edge)
		facets.any? do |f|
			pts = f[:outline]
			pts.each_index.any? do |k|
				next false if f[:shared][k]
				a = pts[k]
				b = pts[(k + 1) % pts.length]
				edges.any? { |e| on_segment?(e.start.position, a, b) && on_segment?(e.end.position, a, b) }
			end
		end
	end

	# Erases the reveal faces (and, for an open cut, a face left at the
	# bottom of the recess), then edges left with no faces.
	def remove_opening(ents, facets, backs, mode)
		doomed = []
		facets.each_with_index do |f, i|
			pts = f[:outline]
			back = backs[i]
			pts.each_index do |k|
				next if f[:shared][k]
				j = (k + 1) % pts.length
				quad = [pts[k], pts[j], back[j], back[k]]
				ents.grep(Sketchup::Face).each do |face|
					next if doomed.include?(face)
					doomed << face if face_within?(face, quad)
				end
			end
			if mode == "open"
				ents.grep(Sketchup::Face).each do |face|
					next if doomed.include?(face)
					doomed << face if face.vertices.all? { |v| on_loop?(v.position, back) }
				end
			end
		end
		return if doomed.empty?
		edges = doomed.flat_map(&:edges).uniq
		ents.erase_entities(doomed)
		loose = edges.select { |e| e.valid? && e.faces.empty? }
		ents.erase_entities(loose) unless loose.empty?
	end

	# Every vertex of the face is on the front or back edge of the reveal,
	# or on its diagonal (a reveal made of two triangles).
	def face_within?(face, quad)
		a, b, c, d = quad
		verts = face.vertices.map(&:position)
		return false if verts.length < 3
		verts.all? { |p| on_segment?(p, a, b) || on_segment?(p, d, c) || on_segment?(p, a, c) || on_segment?(p, a, d) || on_segment?(p, b, c) } &&
			verts.any? { |p| on_segment?(p, a, b) } && verts.any? { |p| on_segment?(p, d, c) }
	end

	def on_loop?(p, pts)
		pts.each_index.any? { |k| on_segment?(p, pts[k], pts[(k + 1) % pts.length]) }
	end

	def on_segment?(p, a, b)
		ab = b - a
		len = ab.length
		return p.distance(a) < SAME_POINT if len < SAME_POINT
		t = (p - a).dot(ab) / (len * len)
		return false if t < -SAME_POINT / len || t > 1 + SAME_POINT / len
		closest = Geom::Point3d.new(a.x + ab.x * t, a.y + ab.y * t, a.z + ab.z * t)
		p.distance(closest) < SAME_POINT
	end

	# Adds the face on the outline. When the outline is a hole in a bigger
	# face (a window drawn as a face inside the wall face), add_face can
	# hand back the surrounding face instead of filling the hole, so the
	# result is checked, and if it's wrong, the hole is filled with
	# find_faces on the outline's edges, as redrawing an edge does.
	def add_face_to(ents, pts, normal)
		face = (ents.add_face(pts) rescue nil)
		face = nil unless face && face.valid? && outline_face?(face, pts)
		face ||= face_on_outline(ents, pts)
		unless face
			outline_edges(ents, pts).each do |e|
				e.find_faces if e.valid?
				face = face_on_outline(ents, pts)
				break if face
			end
		end
		return nil unless face
		face.reverse! if face.normal.dot(normal) < 0
		face
	end

	# The face's outer loop runs along the outline: every corner of the
	# outline is a vertex, and every vertex is on the outline.
	def outline_face?(face, pts)
		verts = face.outer_loop.vertices.map(&:position)
		pts.all? { |p| verts.any? { |v| v.distance(p) < SAME_POINT } } &&
			verts.all? { |v| on_loop?(v, pts) }
	end

	# Edges lying on the outline, each within one side.
	def outline_edges(ents, pts)
		ents.grep(Sketchup::Edge).select do |e|
			a = e.start.position
			b = e.end.position
			pts.each_index.any? { |k| q = pts[(k + 1) % pts.length]; on_segment?(a, pts[k], q) && on_segment?(b, pts[k], q) }
		end
	end

	def face_on_outline(ents, pts)
		outline_edges(ents, pts).flat_map(&:faces).uniq.find { |f| f.valid? && outline_face?(f, pts) }
	end

	# Seams of a curved run were soft; make them soft again.
	def soften_seams(ents, facets)
		facets.each do |f|
			next unless f[:soft]
			pts = f[:outline]
			pts.each_index do |k|
				next unless f[:soft][k]
				a = pts[k]
				b = pts[(k + 1) % pts.length]
				ents.grep(Sketchup::Edge).each do |e|
					next unless on_segment?(e.start.position, a, b) && on_segment?(e.end.position, a, b)
					e.soft = true
					e.smooth = true
				end
			end
		end
	end

end # class WindowMaker

end # module Windowizer
end # module Smustard
