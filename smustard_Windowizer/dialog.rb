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
			"Save as style", "Style", "[custom]", "Styles", "Style name",
			"Select one or more faces first.",
			"A style with this name will be replaced.",
			"(new)",
			"New", "Edit",
			"Select a window to edit it.",
			"Editing one window. Apply rebuilds it.",
			"Editing several windows at once is coming in Windowizer 5. Select one window.",
			"Windowizer 3 window. Right-click it and choose Convert Windowizer 3 Window to rebuild it.",
			"Frame inset, Front side only and Join corners can't change while editing; they set the wall opening.",
			"Style:",
			"Select a window, or pick a style to edit it.",
			"Editing a style.", "Cancel", "Save and Apply", "Save as...",
			"1 window uses it.", "%{count} windows use it.", "No windows use it yet.",
			"These settings match the style %{name}.", "Use it",
			"1 face", "%{count} faces, run %{run}", "Width %{width}",
			"Widest face %{width}", "Height %{height}"
		]

		HELP_TEXT = <<~TEXT
			Windowizer makes storefront windows from the selected faces.

			Vertical panes (rows, from the bottom) and horizontal panes
			(columns, from the left) take:
			  3          three equal panes
			  1,2,1      proportions
			  <60"       equal panes, as few as possible, none over 60"
			  24",60",*  sizes from the outer edge to mullion centerlines;
			             * takes what's left (24",1,2 splits it 1:2)
			On a curved wall, a size rule in Horizontal panes (<60" or
			24",*) re-divides the whole run along its profile into new
			flat segments, one column of panes each. Counts and
			proportions are worked out for each face.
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

			Styles: a style is a named set of values kept in the model. Pick
			one in the Style list to fill in its values; windows built with
			it follow it. Changing a value switches the list back to
			[custom], and picking [custom] brings back your own values. Change a styled window and
			Apply asks whether to change the style for all its windows, or
			just this one (it gets its own copy of the style, like
			"Storefront A#01"). With no window selected, pick a style on the
			Edit tab to change it: Save and Apply rebuilds its windows, and
			Save as... makes a new style. Right-click a window for Make
			Unique and Select Same Style.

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
				style = w.style(model)
				match = style ? nil : matching_style(w)
				{ tab: "edit", kind: w.kind.to_s, values: last_values.merge(w.values),
				  style: style && style_info(style), match: match && style_info(match) }
			elsif first == :window && windows.length > 1
				{ tab: "edit", kind: "several", count: windows.length }
			else
				{ tab: "new", faces: face_sizes(sel.grep(Sketchup::Face).reject { |f| WindowData.find(f) }) }
			end
		end

		# Sizes of the selected faces, to help pick pane sizes: the run
		# (widths added up, as along a curved wall), the widest face and the
		# tallest. Width is across the face, height up it. nil for no faces.
		def face_sizes(faces)
			return nil if faces.empty?
			widths = []
			heights = []
			faces.each do |face|
				axes = face.normal.axes
				to_face = Geom::Transformation.axes(ORIGIN, axes[0], axes[1], axes[2]).inverse
				pts = face.outer_loop.vertices.map { |v| v.position.transform(to_face) }
				widths << pts.map(&:x).max - pts.map(&:x).min
				heights << pts.map(&:y).max - pts.map(&:y).min
			rescue StandardError
				next   # only a hint; never let it break the dialog
			end
			return nil if widths.empty?
			{ count: faces.length, run: widths.sum.to_l.to_s, widest: widths.max.to_l.to_s, height: heights.max.to_l.to_s }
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
				height:          830,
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

			dialog.add_action_callback("apply") do |_ctx, values, tab, style_id|
				bind_model
				style_id = style_id.to_s
				if tab == "edit"
					if @@edit_window && @@edit_window.valid? && @@edit_window.editable?
						rebuilt = edit_window_apply(@@edit_window, values, style_id)
						if rebuilt
							@@edit_window = rebuilt
							# Keep the rebuilt window selected, so the tab stays on Edit.
							@model.selection.clear
							@model.selection.add(window_pieces(rebuilt))
							refresh_styles(dialog)
							dialog.execute_script("Windowizer.setContext(#{selection_context.to_json})")
						end
					else
						UI.messagebox(Strings["Select a window to edit it."])
					end
				elsif Sketchup.active_model.selection.grep(Sketchup::Face).empty?
					UI.messagebox(Strings["Select one or more faces first."])
				else
					apply(values, style_id)
				end
			end

			# New tab: Save as style. Replacing a style that windows use
			# rebuilds them, so a style never disagrees with its windows.
			dialog.add_action_callback("saveStyle") do |_ctx, name, values|
				bind_model
				name = name.to_s.strip
				next if name.empty?
				existing = StyleStore.find_by_name(name, @model)
				if existing
					count = WindowData.windows_with_style(existing, @model).length
					question = count > 0 ?
						format(Strings["The style %{name} is used by %{count} windows. Replace it and rebuild them?"], name: name, count: count) :
						format(Strings["Replace the style %{name}?"], name: name)
					next unless UI.messagebox(question, MB_YESNO) == IDYES
					next unless update_style(existing, values)
					style = existing
				else
					style = new_style(name, values)
					next unless style
				end
				style_loaded(dialog, StyleStore.find(style.id, @model))
			end

			dialog.add_action_callback("loadStyle") do |_ctx, id|
				bind_model
				style = StyleStore.find(id, @model)
				style_loaded(dialog, style) if style
			end

			# Edit tab with no window: Save and Apply.
			dialog.add_action_callback("styleSaveApply") do |_ctx, id, values|
				bind_model
				style = StyleStore.find(id, @model)
				next unless style
				count = WindowData.windows_with_style(style, @model).length
				if count > 0
					question = format(Strings["Update the style %{name} and rebuild its %{count} windows?"], name: style.name, count: count)
					next unless UI.messagebox(question, MB_YESNO) == IDYES
				end
				next unless update_style(style, values)
				style_loaded(dialog, StyleStore.find(style.id, @model))
			end

			# Edit tab with no window: Save as... always asks for a new name.
			dialog.add_action_callback("styleSaveAs") do |_ctx, id, values|
				bind_model
				old = StyleStore.find(id, @model)
				suggestion = old ? StyleStore.unique_name(@model, old.name) : ""
				name = nil
				loop do
					answer = UI.inputbox([Strings["Style name"]], [suggestion], Strings["Save as..."])
					break unless answer
					candidate = answer[0].to_s.strip
					if candidate.empty?
						next
					elsif StyleStore.find_by_name(candidate, @model)
						UI.messagebox(format(Strings["A style named %{name} already exists. Choose another name."], name: candidate))
						suggestion = candidate
					else
						name = candidate
						break
					end
				end
				next unless name
				style = new_style(name, values)
				style_loaded(dialog, style) if style
			end

			# Edit tab: an unstyled window whose values match a style.
			dialog.add_action_callback("useStyle") do |_ctx, id|
				bind_model
				style = StyleStore.find(id, @model)
				window = @@edit_window
				next unless style && window && window.valid?
				@model.start_operation("Use Windowizer Style", true)
				WindowData.set_style(window, style)
				@model.commit_operation
				dialog.execute_script("Windowizer.setContext(#{selection_context.to_json})")
			end

			dialog.add_action_callback("help") do |_ctx|
				UI.messagebox(HELP_TEXT, MB_MULTILINE, "Windowizer")
			end

			dialog.add_action_callback("done") do |_ctx|
				dialog.close
			end
		end



		# Brings an open dialog up to date after a change made outside it
		# (Make Unique, Select Same Style).
		def self.refresh_dialog
			dialog = @@dialog
			return unless dialog && dialog.visible?
			maker = new_for_tool
			maker.refresh_styles(dialog)
			dialog.execute_script("Windowizer.setContext(#{maker.selection_context.to_json})")
		end



		# Everything the page needs to draw itself.
		def dialog_state
			values = last_values
			materials = Helpers.material_names(@model)
			{
				text:      Hash[UI_TEXT.map { |t| [t, Strings[t]] }],
				materials: materials,
				values:    values,
				styles:    style_list,
				context:   selection_context
			}
		end



		# Edit tab, Apply on one window. A window that follows a style and
		# now has different values asks whether to change the style for all
		# its windows or make this one unique. style_id is the style the page
		# says the values still match ("" when they were changed).
		def edit_window_apply(window, values, style_id)
			style = window.style(@model)
			return rebuild_window(window, values, style_id) unless style && style_id.empty?

			count = WindowData.windows_with_style(style, @model).length
			question = format(Strings["Change the style %{name}?\n\nYes: change the style and rebuild all %{count} windows that use it.\nNo: change just this window. It gets its own copy of the style, %{copy}."],
				name: style.name, count: count, copy: StyleStore.unique_name(@model, style.name))
			case UI.messagebox(question, MB_YESNOCANCEL)
			when IDYES
				return nil unless update_style(style, values)
				WindowData.find_all([window.holder]).first || WindowData.all_windows(@model).find { |w| w.id == window.id }
			when IDNO
				rebuild_as_unique(window, values)
			end
		end



		def style_info(style)
			{ id: style.id, name: style.name, count: WindowData.windows_with_style(style, @model).length }
		end

		def style_list
			StyleStore.all(@model).map { |s| { id: s.id, name: s.name } }
		end

		def refresh_styles(dialog, selected = nil)
			dialog.execute_script("Windowizer.setStyles(#{style_list.to_json}, #{selected.to_json})")
		end

		# Shows a style's values in the page, as the style now being used.
		def style_loaded(dialog, style)
			refresh_styles(dialog, style.id)
			dialog.execute_script("Windowizer.styleLoaded(#{style_info(style).to_json}, #{style.values.to_json})")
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
