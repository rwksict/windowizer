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



	# Keeps the dialog in step with the model while it is open:
	#  - material lists when materials are added, removed or renamed
	#  - the New/Edit tab when the selection changes
	# Observers only schedule a dialog update; they never change the model,
	# which is what made observers crash-prone in old SketchUp. An app
	# observer moves them when the user switches, opens or creates a model
	# (Mac can have several open).
	class ModelWatcher

		# What was selected first since the selection was last empty:
		# :window, :face, or nil. A single click gives an order; a box
		# selection doesn't, so then any window counts as first.
		attr_reader :first_kind

		def initialize(on_materials, on_selection)
			@on_materials = on_materials
			@on_selection = on_selection
			@model = nil
			@pending = {}
			@first_kind = nil
			@was_empty = true
			@materials_observer = MaterialsObserver.new(self)
			@selection_observer = SelectionObserver.new(self)
			@app_observer = AppObserver.new(self)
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
			return unless @model
			@model.materials.add_observer(@materials_observer)
			@model.selection.add_observer(@selection_observer)
			@was_empty = true
			@first_kind = nil
			selection_changed(@model.selection)
			later(:materials)
		end

		def unwatch
			if @model && @model.valid?
				@model.materials.remove_observer(@materials_observer)
				@model.selection.remove_observer(@selection_observer)
			end
			@model = nil
		end

		def selection_changed(selection)
			if selection.empty?
				@first_kind = nil
			elsif @was_empty || @first_kind.nil?
				@first_kind =
					if selection.length == 1
						WindowData.find(selection.first) ? :window : :face
					else
						WindowData.find_all(selection.to_a).empty? ? :face : :window
					end
			end
			@was_empty = selection.empty?
			later(:selection)
		end

		# Many events can arrive together (a box selection, importing 200
		# materials); update the dialog once, after they settle.
		def later(what)
			return if @pending[what]
			@pending[what] = true
			UI.start_timer(0.1, false) do
				@pending[what] = false
				(what == :materials ? @on_materials : @on_selection).call
			end
		end

		class MaterialsObserver < Sketchup::MaterialsObserver
			def initialize(watcher); @watcher = watcher; end
			def onMaterialAdd(_m, _mat);    @watcher.later(:materials); end
			def onMaterialRemove(_m, _mat); @watcher.later(:materials); end
			def onMaterialChange(_m, _mat); @watcher.later(:materials); end   # renames
		end

		class SelectionObserver < Sketchup::SelectionObserver
			def initialize(watcher); @watcher = watcher; end
			def onSelectionAdded(sel, _e);   @watcher.selection_changed(sel); end
			def onSelectionRemoved(sel, _e); @watcher.selection_changed(sel); end
			def onSelectionBulkChange(sel);  @watcher.selection_changed(sel); end
			def onSelectionCleared(sel);     @watcher.selection_changed(sel); end
		end

		class AppObserver < Sketchup::AppObserver
			def initialize(watcher); @watcher = watcher; end
			def onActivateModel(model); @watcher.watch(model); end
			def onNewModel(model);      @watcher.watch(model); end
			def onOpenModel(model);     @watcher.watch(model); end
		end

	end # class ModelWatcher



	class WindowMaker

		# Text the page shows. Keys are the English text; the page looks
		# labels up by these keys.
		UI_TEXT = [
			"Vertical panes", "Horizontal panes", "Frame width", "Frame thickness",
			"Frame inset", "Frame material", "Mullion width", "Mullion height",
			"Glass inset", "Glass thickness", "Glass material", "Max wall thickness",
			"Make group", "Front side only", "Join corners", "Apply", "Done", "Help",
			"Save as style", "Load from style", "Styles", "Style name",
			"Select one or more faces first.",
			"A style with this name will be replaced.",
			"(new)",
			"New", "Edit",
			"Select a window to edit it.",
			"Editing one window. Apply rebuilds it.",
			"Editing several windows at once is coming in Windowizer 5. Select one window.",
			"Windowizer 3 window. Right-click it and choose Convert Windowizer 3 Window to rebuild it.",
			"Frame inset, Front side only and Join corners can't change while editing; they set the wall opening.",
			"Style:"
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
			Join corners: selected faces that meet at a corner make one
			corner window. Faces joined by soft or smooth edges (a curved
			wall) always make one window. Where faces meet, each gets half a
			mullion.

			Lengths use the model's units unless you type a unit (2", 50mm).
			Styles are saved in the model.

			Edit tab: select a window (made with Windowizer 4.4 or later) and
			the dialog shows its settings; Apply rebuilds it. Frame inset,
			Front side only and Join corners are locked there, because they
			set the wall opening. Select faces (or switch to New) to get your own values
			back.

			Paint tool: Alt-click (Command on Mac) a window to pick up its
			settings, then click faces or windows to apply them.
		TEXT

		@@dialog = nil
		@@watcher = nil
		@@edit_window = nil   # WindowData::Window shown in the Edit tab

		# What the selection means for the dialog: edit one window, several
		# windows (not yet), or new windows on faces.
		def selection_context
			model = Sketchup.active_model
			sel = model.selection
			windows = WindowData.find_all(sel.to_a)
			first = @@watcher ? @@watcher.first_kind : nil
			first ||= windows.empty? ? :face : :window
			@@edit_window = nil
			if first == :window && windows.length == 1
				w = windows.first
				@@edit_window = w
				{ tab: "edit", kind: w.kind.to_s, values: last_values.merge(w.values), style: w.style_name }
			elsif first == :window && windows.length > 1
				{ tab: "edit", kind: "several", count: windows.length }
			else
				{ tab: "new" }
			end
		end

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
				height:          780,
				min_width:       300,
				min_height:      400,
				style:           UI::HtmlDialog::STYLE_DIALOG
			)
			@@dialog.set_file(File.join(__dir__, 'html', 'dialog.html'))
			add_callbacks(@@dialog)

			dialog = @@dialog
			@@watcher = ModelWatcher.new(
				lambda {
					next unless dialog.visible?
					names = Helpers.material_names(Sketchup.active_model)
					dialog.execute_script("Windowizer.setMaterials(#{names.to_json})")
				},
				lambda {
					next unless dialog.visible?
					dialog.execute_script("Windowizer.setContext(#{selection_context.to_json})")
				}
			)
			watcher = @@watcher
			@@dialog.set_on_closed do
				watcher.stop
				@@watcher = nil
				@@edit_window = nil
			end
			@@dialog.show
			watcher.start
		end



		def add_callbacks(dialog)
			dialog.add_action_callback("ready") do |_ctx|
				bind_model
				dialog.execute_script("Windowizer.init(#{dialog_state.to_json})")
			end

			dialog.add_action_callback("apply") do |_ctx, values, tab, style_name|
				if tab == "edit"
					if @@edit_window && @@edit_window.valid? && @@edit_window.editable?
						rebuilt = rebuild_window(@@edit_window, values, style_name)
						if rebuilt
							@@edit_window = rebuilt
							# Keep the rebuilt window selected, so the tab stays on Edit.
							@model.selection.clear
							@model.selection.add(rebuilt.holder)
						end
					else
						UI.messagebox(Strings["Select a window to edit it."])
					end
				elsif Sketchup.active_model.selection.grep(Sketchup::Face).empty?
					UI.messagebox(Strings["Select one or more faces first."])
				else
					apply(values, style_name)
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
				dialog.execute_script("Windowizer.styleLoaded(#{name.to_json}, #{values_hash(data).to_json})") if data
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
				styles:    styles.sort,
				context:   selection_context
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
				@@glassmaterial, @@maxwallthickness, @@makegroup, @@frontonly, @@joincorners])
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
