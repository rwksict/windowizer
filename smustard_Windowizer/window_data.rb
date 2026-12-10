# Copyright 2004-2026 Rick Wilson
#
# What a window remembers about itself, so it can be edited, sampled by the
# paint tool, and (in 4.6) removed with its face restored.
#
# Grouped windows keep the data on the group. Ungrouped windows ("Make group"
# off) keep it on the frame face, and every face the window made carries the
# window's ID so the pieces can be found again. Windows from Windowizer 3
# (settings on the frame face in "WindowizerFrame") are read too.

require 'sketchup.rb'
require 'json'
require 'securerandom'

module Smustard
module Windowizer
module WindowData

	DICT   = "Smustard_Windowizer"
	SCHEMA = 1

	# Dialog fields that are lengths. Stored as inches (floats) so a window
	# or style means the same thing in metric and imperial models.
	LENGTH_KEYS = %w(framewidth framethickness frameinset mullwidth mullheight
		glassinset glassthickness maxwallthickness)

	# Fields Edit can't change: the first two until 4.6 can re-cut the wall
	# opening, and joincorners because it decided which faces the window
	# spans.
	CUT_KEYS = %w(frameinset frontonly joincorners)

	# A window found in the model.
	#   kind     - :group, :ungrouped or :v3
	#   holder   - the group, or the frame face, that holds the data
	#   entities - the Entities the window lives in
	Window = Struct.new(:kind, :holder, :entities) do
		def id
			holder.get_attribute(DICT, "id")
		end

		def valid?
			holder && holder.valid?
		end

		# Dialog values (strings, model units).
		def values
			WindowData.values_for(self)
		end

		# The model style this window follows (StyleStore::Style), or nil.
		# Windows from 4.4 recorded only a name, so fall back to that.
		def style(model = Sketchup.active_model)
			return nil if kind == :v3
			id = holder.get_attribute(DICT, "style_id")
			return StyleStore.find(id, model) if id && !id.to_s.empty?
			name = holder.get_attribute(DICT, "style_name").to_s
			name.empty? ? nil : StyleStore.find_by_name(name, model)
		end

		def style_name
			return "" if kind == :v3
			s = style
			s ? s.name : ""
		end

		def editable?
			kind != :v3
		end
	end

	# ---- settings <-> dialog values -------------------------------------

	# Dialog values (strings as typed / shown) -> stored settings.
	def self.settings_from_values(values)
		settings = {}
		values.each do |key, value|
			if LENGTH_KEYS.include?(key)
				length = parse_length(value)
				settings[key] = length ? length.to_f : value.to_s
			else
				settings[key] = value.to_s
			end
		end
		settings
	end

	# Stored settings -> dialog values, lengths shown in the model's units.
	def self.values_from_settings(settings)
		values = {}
		settings.each do |key, value|
			values[key] = (LENGTH_KEYS.include?(key) && value.is_a?(Numeric)) ? value.to_l.to_s : value.to_s
		end
		values
	end

	def self.parse_length(text)
		text = text.to_s.strip
		return nil if text.empty?
		text.to_l
	rescue ArgumentError
		Float(text).to_l rescue nil
	end

	# ---- finding windows --------------------------------------------------

	def self.window_group?(entity)
		entity.is_a?(Sketchup::Group) && entity.valid? &&
			entity.get_attribute(DICT, "role") == "window"
	end

	# The window an entity belongs to (a window group, any face or edge of an
	# ungrouped window, or a Windowizer 3 window), or nil.
	def self.find(entity)
		return nil unless entity && entity.valid?
		return Window.new(:group, entity, entity.parent.entities) if window_group?(entity)

		faces = case entity
			when Sketchup::Face then [entity]
			when Sketchup::Edge then entity.faces
			else []
		end
		faces.each do |face|
			id = face.get_attribute(DICT, "window_id")
			if id
				frame = (face.get_attribute(DICT, "role") == "frame") ? face :
					face.parent.entities.grep(Sketchup::Face).find { |f|
						f.get_attribute(DICT, "window_id") == id && f.get_attribute(DICT, "role") == "frame" }
				return Window.new(:ungrouped, frame, frame.parent.entities) if frame
			end
			v3 = v3_frame(face)
			return Window.new(:v3, v3, v3.parent.entities) if v3
		end
		nil
	end

	# Every Windowizer 4.4+ window in the model: at the top level and inside
	# groups and components (each definition once).
	def self.all_windows(model = Sketchup.active_model)
		lists = [model.entities] + model.definitions.reject(&:image?).map(&:entities)
		lists.flat_map do |ents|
			ents.grep(Sketchup::Group).select { |g| window_group?(g) }.map { |g| Window.new(:group, g, ents) } +
				ents.grep(Sketchup::Face).select { |f| f.get_attribute(DICT, "role") == "frame" }.map { |f| Window.new(:ungrouped, f, ents) }
		end
	end

	# The windows that follow a style.
	def self.windows_with_style(style, model = Sketchup.active_model)
		all_windows(model).select { |w| (s = w.style(model)) && s.id == style.id }
	end

	# All windows among the given entities (each window once).
	def self.find_all(entities)
		seen = {}
		entities.map { |e| find(e) }.compact.select { |w| seen[w.holder] ? false : (seen[w.holder] = true) }
	end

	# ---- writing ----------------------------------------------------------

	def self.new_id
		SecureRandom.uuid
	end

	# Stores everything Edit needs. holder is the window group (coordinates
	# are its own) or the frame face of an ungrouped window (coordinates are
	# those of the entities it is in).
	#   data: :id, :values, :style_id, :style_name, :outline, :normal, :center,
	#         :bounded, :cut, and for curved and corner windows :facets
	#         (see facet_window.rb)
	def self.store(holder, data, role)
		holder.set_attribute(DICT, "schema", SCHEMA)
		holder.set_attribute(DICT, "role", role)
		holder.set_attribute(DICT, "id", data[:id])
		holder.set_attribute(DICT, "window_id", data[:id]) if role == "frame"
		holder.set_attribute(DICT, "built_with", VERSION)
		holder.set_attribute(DICT, "settings", settings_from_values(data[:values]).to_json)
		holder.set_attribute(DICT, "style_id", data[:style_id].to_s)
		holder.set_attribute(DICT, "style_name", data[:style_name].to_s)
		holder.set_attribute(DICT, "outline", data[:outline].map(&:to_a))
		holder.set_attribute(DICT, "normal", data[:normal].to_a)
		holder.set_attribute(DICT, "center", data[:center].to_a)
		holder.set_attribute(DICT, "bounded", data[:bounded] ? true : false)
		holder.set_attribute(DICT, "cut", data[:cut].to_json)
		if data[:facets]
			facets = data[:facets].map { |f|
				{ "outline" => f[:outline].map(&:to_a), "normal" => f[:normal].to_a,
				  "center" => f[:center].to_a, "shared" => f[:shared], "soft" => f[:soft] } }
			holder.set_attribute(DICT, "facets", facets.to_json)
		else
			holder.delete_attribute(DICT, "facets")
		end
		# Keep the window's record up to date for Find Missing Windows (4.6).
		begin
			Registry.record(find(holder)) if defined?(Registry)
		rescue StandardError
			nil
		end
	end

	# Points a window at a style (StyleStore::Style, or nil for none)
	# without rebuilding it.
	def self.set_style(window, style)
		window.holder.set_attribute(DICT, "style_id", style ? style.id : "")
		window.holder.set_attribute(DICT, "style_name", style ? style.name : "")
	end

	# Gives a window a new ID (a pasted copy shares its original's).
	def self.set_id(window, id)
		old = window.id
		if window.kind == :ungrouped
			window.entities.grep(Sketchup::Face).each { |f| f.set_attribute(DICT, "window_id", id) if f.get_attribute(DICT, "window_id") == old }
		end
		window.holder.set_attribute(DICT, "id", id)
	end

	# Tags a face as a piece of an ungrouped window.
	def self.tag(face, id)
		face.set_attribute(DICT, "window_id", id)
	end

	# ---- reading ----------------------------------------------------------

	def self.values_for(window)
		return v3_values(window.holder) if window.kind == :v3
		settings = JSON.parse(window.holder.get_attribute(DICT, "settings").to_s) rescue {}
		values_from_settings(settings)
	end

	# Geometry needed to rebuild, in the coordinates of window.entities.
	def self.geometry_for(window)
		h = window.holder
		t = (window.kind == :group) ? h.transformation : Geom::Transformation.new
		{
			outline: h.get_attribute(DICT, "outline").map { |a| Geom::Point3d.new(*a).transform(t) },
			normal:  Geom::Vector3d.new(*h.get_attribute(DICT, "normal")).transform(t).normalize,
			center:  Geom::Point3d.new(*h.get_attribute(DICT, "center")).transform(t),
			bounded: h.get_attribute(DICT, "bounded") ? true : false,
			cut:     (JSON.parse(h.get_attribute(DICT, "cut").to_s) rescue {}),
			facets:  facets_for(h, t)
		}
	end

	# The facets of a curved or corner window, or nil for a flat one.
	def self.facets_for(holder, t)
		json = holder.get_attribute(DICT, "facets")
		return nil unless json
		JSON.parse(json).map do |f|
			{
				outline: f["outline"].map { |a| Geom::Point3d.new(*a).transform(t) },
				normal:  Geom::Vector3d.new(*f["normal"]).transform(t).normalize,
				center:  Geom::Point3d.new(*f["center"]).transform(t),
				shared:  f["shared"].map { |v| v ? true : false },
				soft:    f["soft"] ? f["soft"].map { |v| v ? true : false } : nil
			}
		end
	rescue JSON::ParserError
		nil
	end

	# Removes a window's frame, mullions and glass (not the wall opening).
	def self.remove(window)
		case window.kind
		when :group
			window.holder.erase!
		when :ungrouped
			id = window.id
			faces = window.entities.grep(Sketchup::Face).select { |f| f.get_attribute(DICT, "window_id") == id }
			edges = faces.flat_map(&:edges).uniq
			window.entities.erase_entities(faces)
			# Edges left with no faces were the window's own; edges still
			# used by the wall stay.
			loose = edges.select { |e| e.valid? && e.faces.empty? }
			window.entities.erase_entities(loose) unless loose.empty?
		end
	end

	# ---- Windowizer 3 -----------------------------------------------------

	V3_DICT = "WindowizerFrame"

	def self.v3_frame(face)
		return face if face.attribute_dictionary(V3_DICT)
		name = face.get_attribute("WindowizerPane", "Frame")
		return nil unless name
		face.parent.entities.grep(Sketchup::Face).find { |f| f.get_attribute(V3_DICT, "Name") == name }
	end

	# v3 stored panes, frame width, mullions, insets and colours; the rest
	# comes from the current defaults.
	def self.v3_values(face)
		a = face.attribute_dictionary(V3_DICT).to_h
		len = lambda { |v| v.nil? ? nil : v.to_f.to_l.to_s }
		values = {
			"vpanes"        => a["vPanes"],
			"hpanes"        => a["hPanes"],
			"framewidth"    => len.call(a["fWidth"]),
			"mullwidth"     => len.call(a["mWidth"]),
			"mullheight"    => len.call(a["mHeight"]),
			"frameinset"    => len.call(a["fInset"]),
			"glassinset"    => len.call(a["gInset"]),
			"framematerial" => a["fColor"],
			"glassmaterial" => a["gColor"]
		}
		values.reject { |_k, v| v.nil? }.transform_values(&:to_s)
	end

	# Pane faces of a v3 window (for converting it).
	def self.v3_panes(frame)
		name = frame.get_attribute(V3_DICT, "Name")
		frame.parent.entities.grep(Sketchup::Face).select { |f| f.get_attribute("WindowizerPane", "Frame") == name }
	end

end # module WindowData
end # module Windowizer
end # module Smustard
