# Copyright 2004-2026 Rick Wilson
#
# The Windowizer dialog (UI::HtmlDialog).
#
# Data goes each way in one call:
#   Ruby -> page:  Windowizer.init({...}) / Windowizer.setValues({...})
#   page -> Ruby:  sketchup.apply(values), sketchup.saveStyle(name, values), ...
# so names with quotes or apostrophes need no escaping, and a model with
# hundreds of materials fills the lists in one step.

require 'sketchup.rb'
require 'json'
require 'base64'

module Smustard
module Windowizer

	# Dialog text in the user's language. Files are strings/<locale>.strings
	# with lines like:  "Frame width" = "Rahmenbreite";
	# Text without a translation is shown in English.
	module Strings

		def self.table
			@table ||= load_table(Sketchup.get_locale.to_s)
		end

		def self.[](text)
			table[text] || text
		end

		def self.load_table(locale)
			dir = File.join(__dir__, 'strings')
			# Try "pt-BR", then "pt".
			candidates = [locale, locale.split('-').first].uniq
			path = candidates.map { |c| File.join(dir, "#{c}.strings") }.find { |f| File.exist?(f) }
			return {} unless path
			table = {}
			File.read(path, encoding: 'UTF-8').each_line do |line|
				m = line.match(/\A\s*"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;/)
				next unless m
				table[m[1].gsub('\\"', '"')] = m[2].gsub('\\"', '"')
			end
			table
		end

	end # module Strings



	# Keeps the dialog's material lists current while it is open. One
	# observer watches the active model's materials; an app observer moves
	# it when the user switches, opens or creates a model (Mac can have
	# several open). The observer only schedules a refresh: it never changes
	# the model, which is what made observers crash-prone in old SketchUp.
	class MaterialWatcher < Sketchup::MaterialsObserver

		def initialize(on_change)
			@on_change = on_change
			@model = nil
			@pending = false
			@app_observer = AppWatcher.new(self)
		end

		def start
			Sketchup.add_observer(@app_observer)
			watch(Sketchup.active_model)
		end

		def stop
			Sketchup.remove_observer(@app_observer)
			unwatch
		end

		def watch(model)
			unwatch
			@model = model
			@model.materials.add_observer(self) if @model
			changed
		end

		def unwatch
			@model.materials.remove_observer(self) if @model && @model.valid?
			@model = nil
		end

		def onMaterialAdd(_materials, _material);    changed; end
		def onMaterialRemove(_materials, _material); changed; end
		def onMaterialChange(_materials, _material); changed; end   # renames

		# Many events can arrive together (importing a model with 200
		# materials); refresh once, after they settle.
		def changed
			return if @pending
			@pending = true
			UI.start_timer(0.1, false) do
				@pending = false
				@on_change.call
			end
		end

		class AppWatcher < Sketchup::AppObserver
			def initialize(watcher); @watcher = watcher; end
			def onActivateModel(model); @watcher.watch(model); end
			def onNewModel(model);      @watcher.watch(model); end
			def onOpenModel(model);     @watcher.watch(model); end
		end

	end # class MaterialWatcher



	class WindowMaker

		# Text the page shows. Keys are the English text; the page looks
		# labels up by these keys.
		UI_TEXT = [
			"Vertical panes", "Horizontal panes", "Frame width", "Frame thickness",
			"Frame inset", "Frame material", "Mullion width", "Mullion height",
			"Glass inset", "Glass thickness", "Glass material", "Max wall thickness",
			"Make group", "Front side only", "Apply", "Done", "Help",
			"Save as style", "Load from style", "Styles", "Style name",
			"Select one or more faces first.",
			"A style with this name will be replaced.",
			"(new)"
		]

		HELP_TEXT = <<~TEXT
			Windowizer makes storefront windows from the selected faces.

			Vertical / horizontal panes: a count (3), or proportions (1,2,1).
			Frame width: the frame's face width. Frame thickness: its depth.
			Frame inset: how far the frame sits back from the wall face.
			Mullion width / height: the bars between panes.
			Glass inset: how far the glass sits back from the frame face.
			Max wall thickness: walls thinner than this are cut through.
			Front side only: build only the outer half (no cut through).

			Lengths use the model's units unless you type a unit (2", 50mm).
			Styles are saved in the model.
		TEXT

		@@dialog = nil

		def show_dialog
			if @@dialog && @@dialog.visible?
				@@dialog.bring_to_front
				return
			end

			@@dialog = UI::HtmlDialog.new(
				dialog_title:    "Windowizer",
				preferences_key: "Smustard_Windowizer",
				scrollable:      true,
				resizable:       true,
				width:           360,
				height:          700,
				min_width:       300,
				min_height:      400,
				style:           UI::HtmlDialog::STYLE_DIALOG
			)
			@@dialog.set_file(File.join(__dir__, 'html', 'dialog.html'))
			add_callbacks(@@dialog)

			dialog = @@dialog
			watcher = MaterialWatcher.new(lambda {
				next unless dialog.visible?
				names = Helpers.material_names(Sketchup.active_model)
				dialog.execute_script("Windowizer.setMaterials(#{names.to_json})")
			})
			@@dialog.set_on_closed { watcher.stop }
			@@dialog.show
			watcher.start
		end



		def add_callbacks(dialog)
			dialog.add_action_callback("ready") do |_ctx|
				bind_model
				dialog.execute_script("Windowizer.init(#{dialog_state.to_json})")
			end

			dialog.add_action_callback("apply") do |_ctx, values|
				if Sketchup.active_model.selection.grep(Sketchup::Face).empty?
					UI.messagebox(Strings["Select one or more faces first."])
				else
					apply(values)
				end
			end

			dialog.add_action_callback("saveStyle") do |_ctx, name, values|
				bind_model
				name = name.to_s.strip
				next if name.empty?
				@model.start_operation("Save Windowizer Style", true)
				saved = add_style(name, @@idset.map { |id| values[id].to_s })
				@model.commit_operation
				dialog.execute_script("Windowizer.setStyles(#{styles.sort.to_json}, #{name.to_json})") if saved
			end

			dialog.add_action_callback("loadStyle") do |_ctx, name|
				bind_model
				data = styledata(name)
				dialog.execute_script("Windowizer.setValues(#{values_hash(data).to_json})") if data
			end

			dialog.add_action_callback("help") do |_ctx|
				UI.messagebox(HELP_TEXT, MB_MULTILINE, "Windowizer")
			end

			dialog.add_action_callback("done") do |_ctx|
				dialog.close
			end
		end



		# Everything the page needs to draw itself.
		def dialog_state
			values = last_values
			materials = Helpers.material_names(@model)
			{
				text:      Hash[UI_TEXT.map { |t| [t, Strings[t]] }],
				materials: materials,
				values:    values,
				styles:    styles.sort
			}
		end



		# Turns a saved style (array in @@idset order) into id => value.
		def values_hash(array)
			Hash[@@idset.zip(array.map(&:to_s))]
		end



		# Built-in defaults, as strings in the model's units.
		def default_values
			values_hash([@@vpanes, @@hpanes, @@framewidth, @@framethickness, @@frameinset,
				@@framematerial, @@mullwidth, @@mullheight, @@glassinset, @@glassthickness,
				@@glassmaterial, @@maxwallthickness, @@makegroup, @@frontonly])
		end



		PREF_SECTION = "Smustard_Windowizer"
		# Sketchup.read_default evaluates stored strings as Ruby, so a value with
		# a quote in it (like 4") breaks it. The JSON is stored Base64-encoded,
		# which has no quotes. (4.2.0 and 4.3.0 used "last_values", raw JSON;
		# that key is no longer read.)
		PREF_KEY     = "last_values_b64"

		# The values used last time (kept between SketchUp sessions), falling
		# back to the defaults for anything missing.
		def last_values
			values = default_values
			begin
				saved = Sketchup.read_default(PREF_SECTION, PREF_KEY)
				if saved.is_a?(String) && !saved.empty?
					stored = JSON.parse(Base64.strict_decode64(saved).force_encoding('UTF-8'))
					values.merge!(stored.select { |k, v| values.key?(k) && v.is_a?(String) }) if stored.is_a?(Hash)
				end
			rescue StandardError, ScriptError
				# A damaged preference: use the defaults.
			end
			values
		end



		def save_last_values(values)
			Sketchup.write_default(PREF_SECTION, PREF_KEY, Base64.strict_encode64(values.to_json))
		end

	end # class WindowMaker

end # module Windowizer
end # module Smustard
