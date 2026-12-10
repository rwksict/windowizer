# Copyright 2004-2026 Rick Wilson
#
# Windowizer styles (4.5): named settings records with IDs, kept in the
# model. A window follows a style by ID, so renaming a style doesn't lose
# its windows.
#
# Each style is one JSON record in the model's "Smustard_Windowizer_Styles"
# dictionary, keyed by its ID:
#   {"id": ..., "name": ..., "settings": {...}}  (lengths in inches)
#
# Styles saved by Windowizer 4.0-4.4 ("Windowizer4styles", one array per
# name) are copied in the first time a model is opened. The old entries are
# left in place, so older versions can still read them.

require 'sketchup.rb'
require 'json'

module Smustard
module Windowizer
module StyleStore

	DICT        = "Smustard_Windowizer_Styles"
	LEGACY_DICT = "Windowizer4styles"
	MIGRATED    = "_legacy_migrated"

	# The field order of the old array records.
	LEGACY_IDS = %w(vpanes hpanes framewidth framethickness frameinset framematerial
		mullwidth mullheight glassinset glassthickness glassmaterial maxwallthickness
		makegroup frontonly joincorners)

	Style = Struct.new(:id, :name, :settings) do
		# Dialog values, in the model's units.
		def values
			WindowData.values_from_settings(settings)
		end

		def to_h
			{ "id" => id, "name" => name }
		end
	end

	# All styles in the model, sorted by name.
	def self.all(model = Sketchup.active_model)
		dict = model.attribute_dictionary(DICT)
		return [] unless dict
		styles = []
		dict.each_pair do |key, json|
			next if key == MIGRATED
			style = parse(json)
			styles << style if style
		end
		styles.sort_by { |s| s.name.downcase }
	end

	def self.find(id, model = Sketchup.active_model)
		return nil if id.to_s.empty?
		json = model.get_attribute(DICT, id.to_s)
		json ? parse(json) : nil
	end

	def self.find_by_name(name, model = Sketchup.active_model)
		all(model).find { |s| s.name == name.to_s }
	end

	# Saves a style from dialog values and returns it. With an id, replaces
	# that style (keeping its name unless one is given); without, makes a
	# new one.
	def self.save(model, values, name: nil, id: nil)
		old = id ? find(id, model) : nil
		style = Style.new(id || WindowData.new_id, (name || (old && old.name)).to_s,
			WindowData.settings_from_values(values))
		write(model, style)
		style
	end

	def self.delete(model, id)
		dict = model.attribute_dictionary(DICT)
		dict.delete_key(id.to_s) if dict && dict[id.to_s]
	end

	def self.rename(model, id, name)
		style = find(id, model)
		return nil unless style
		style.name = name.to_s
		write(model, style)
		style
	end

	# The next free "Name#01", "Name#02"... for a copy of a style. A name
	# that already ends in #NN starts from its base name.
	def self.unique_name(model, name)
		base = name.to_s.sub(/#\d+\z/, "")
		taken = all(model).map(&:name)
		n = 1
		n += 1 while taken.include?(format("%s#%02d", base, n))
		format("%s#%02d", base, n)
	end

	# True when the values build the same window as the style. The fields
	# Edit keeps from the window itself (WindowData::CUT_KEYS) don't count.
	def self.matches?(style, values)
		same_settings?(style.settings, WindowData.settings_from_values(values))
	end

	# Settings added after a window or style was saved read as these.
	LATER_DEFAULTS = { "tohead" => "No", "spandrelmaterial" => "", "siliconejoints" => "Yes", "buttglazed" => "No" }

	def self.same_settings?(a, b)
		a = LATER_DEFAULTS.merge(a)
		b = LATER_DEFAULTS.merge(b)
		keys = (a.keys | b.keys) - WindowData::CUT_KEYS
		keys.all? do |k|
			x = a[k]
			y = b[k]
			(x.is_a?(Numeric) && y.is_a?(Numeric)) ? (x - y).abs < 1e-6 : x.to_s == y.to_s
		end
	end

	# ---- storage ----------------------------------------------------------

	def self.write(model, style)
		record = { "id" => style.id, "name" => style.name, "settings" => style.settings }
		model.set_attribute(DICT, style.id, record.to_json)
	end

	def self.parse(json)
		data = JSON.parse(json.to_s)
		return nil unless data.is_a?(Hash) && data["id"] && data["settings"].is_a?(Hash)
		Style.new(data["id"].to_s, data["name"].to_s, data["settings"])
	rescue JSON::ParserError
		nil
	end

	# Copies the old Windowizer 4.0-4.4 styles in, once per model. Call it
	# outside any other operation (WindowMaker#bind_model does).
	def self.migrate(model)
		legacy = model.attribute_dictionary(LEGACY_DICT)
		return unless legacy && legacy.length > 0
		return if model.get_attribute(DICT, MIGRATED)
		model.start_operation("Upgrade Windowizer Styles", true)
		taken = all(model).map(&:name)
		legacy.each_pair do |name, array|
			next unless array.is_a?(Array) && !taken.include?(name.to_s)
			values = {}
			LEGACY_IDS.each_with_index { |key, i| values[key] = array[i].to_s if i < array.length }
			write(model, Style.new(WindowData.new_id, name.to_s, WindowData.settings_from_values(values)))
		end
		model.set_attribute(DICT, MIGRATED, true)
		model.commit_operation
	end

end # module StyleStore
end # module Windowizer
end # module Smustard
