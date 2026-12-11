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
			"Windowizer 3 window. Right-click it and choose Convert Windowizer 3 Window to rebuild it.",
			"Frame inset, Front side only and Join corners can't change while editing; they set the wall opening.",
			"Style:",
			"Select a window, or pick a style to edit it.",
			"Editing a style.", "Cancel", "Save and Apply", "Save as...",
			"1 window uses it.", "%{count} windows use it.", "No windows use it yet.",
			"These settings match the style %{name}.", "Use it",
			"1 face", "%{count} faces, run %{run}", "Width %{width}",
			"Widest face %{width}", "Height %{height}",
			"Settings", "In this model", "Library", "Add to library", "Delete style",
			"Library folder", "Change...", "Use default", "Open folder", "(default)",
			"Same name in model and library", "Show both", "Show the model's", "Show the library's",
			"Import and export", "Export model styles...", "Import into library...",
			"Editing a library style.", "Changes go to", "Run lines to the head", "Spandrel material", "Butt glazed", "Silicone joints", "Missing windows", "Restore", "Forget", "Restore all", "Forget all", "These windows were erased by hand. Restore puts their faces back.", "%{count} faces", "Window", "in %{name}", "Settings from the window that was here.", "Selected windows only", "Style %{name} (%{count} windows)", "Their styles (%{count} windows)", "mixed", "(mixed)", "Editing %{count} windows. Apply changes only the fields you change; fields marked mixed stay as they are.", "%{count} Windowizer 3 windows are left out.", "Saving changes your library file, which every model can use. Models that already use this style keep their own copy.", "It came from your library. Saving changes this model only; Update library shares the change.", "Update library", "Save to library", "%{count} styles in the library.",
			"No library file yet. It's made when you add a style."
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
			  24",<60",24"  sizes, with what's left split into as few
			             equal panes as possible, none over 60"
			  24",=*,*,24"  =* is a * sized where the opening is
			             shortest, then kept at that size; * takes the rest
			  24",72",[36",72"],24"  [ ] repeats a pattern between the
			             sizes, ending where it ends (a last pane under
			             6" joins the one before); one [ ] per field
			  24",<72",[24",<72"],24"  <72" in [ ]: the fewest repeats
			             that keep those panes under 72", all equal
			  [24",72"],*  as many whole repeats as fit; * takes the rest
			  24",3[*,24"]  a count writes the brackets out that many
			             times (24",*,24",*,24",*,24"); anything goes inside
			On a curved wall, Horizontal panes divides the whole run along
			its profile into new flat segments, one column of panes each
			(8 makes 8 segments). Flat faces and corners are worked out
			face by face.
			Under a sloping head (or over a sloping sill), rows follow it:
			sizes from the sill run parallel to the sill, sizes from the
			head parallel to the head, and * or proportions slope evenly
			between. =* and <60" rows stay level instead: <60" mullions are
			spaced equally where the opening is tallest, and one that would
			come within 6" of the head stops at the vertical mullion. A [ ]
			pattern stays level too, repeating up to the head; with a *, its
			whole repeats are counted where the opening is shortest. Across
			a curved run the rows line up at every seam.
			Run lines to the head (a style setting, off by default): level
			mullions run on into a sloping head instead of stopping at the
			vertical mullion, and the slivers they cut off get the Spandrel
			material instead of glass.
			A pane field that can't be read turns red and says why.
			Frame width: the frame's face width. Frame thickness: its depth.
			Frame inset: how far the frame sits back from the wall face.
			Mullion width / height: the bars between panes. A size of 0
			draws no mullion there; the panes meet edge to edge (with Butt
			glazed and Silicone joints, at a silicone joint).
			Glass inset: how far the glass sits back from the frame face.
			Butt glazed makes a structural silicone glazed window: the
			glass sits at the front and the frame and mullions sit behind
			it (the window is glass plus frame thickness deep), so Glass
			inset is turned off. Silicone joints (shown only then, on by
			default) leaves a 1/4" (6 mm) silicone joint between the panes,
			over the mullions; off, the panes meet edge to edge. The frame
			width and glass thickness can't be 0 there, and every pane is
			glass (no spandrel panels). Preview (work in progress, use at
			your own risk): Butt glazed with a mullion height of 0 makes a
			glass fin wall, with no head, sill or horizontal framing, only
			jambs and vertical mullions.
			Max wall thickness: walls thinner than this are cut through.
			Front side only: build only the outer half (no cut through).
			Join corners: selected faces that meet at a corner make one
			corner window. Faces joined by soft or smooth edges (a curved
			wall) always make one window. Where faces meet, each gets half a
			mullion.

			Lengths use the model's units unless you type a unit (2", 50mm).
			Styles are saved in the model.

			Edit tab: select a window (made with Windowizer 4.4 or later) and
			the dialog shows its settings; Apply rebuilds it. Select several
			windows to edit them together: fields that differ say mixed, and
			Apply changes only the fields you change. Frame inset,
			Front side only and Join corners are locked there, because they
			set the wall opening. Select faces (or switch to New) to get your own values
			back. After Apply on the New tab, the new windows are selected
			and the dialog switches to Edit, so you can adjust them.

			Styles: a style is a named set of values kept in the model. Pick
			one in the Style list to fill in its values; windows built with
			it follow it. Changing a value switches the list back to
			[custom], and picking [custom] brings back your own values. When
			you edit styled windows, "Changes go to" picks where Apply's
			changes go: the selected windows only (they get their own copy
			of the style, like "Storefront A#01"), or the style, which
			rebuilds all its windows. If the selection is every window of
			the style, Apply just updates it. With no window selected, pick a style on the
			Edit tab to change it: Save and Apply rebuilds its windows, and
			Save as... makes a new style. Right-click a window for Make
			Unique and Select Same Style.

			Library: Add to library keeps a style for every model. The
			Style list shows the model's styles, then the library's; using
			a library style copies it into the model, and the model keeps
			its own copy: Save and Apply changes only the model, and Update
			library shares a change. A library style being edited shows in
			purple, with Save to library. Delete style removes
			the selected style (its windows keep their shape). The Settings
			tab picks the library folder (a shared folder works), chooses
			what to show when a model and the library both have a style of
			the same name, and exports or imports style files.

			Paint tool: Alt-click (Command on Mac) a window to pick up its
			settings, then click faces or windows to apply them.

			Right-click windows for Delete Window (Restore Face), which puts
			the wall face back, and Group Window Parts, which gathers an
			ungrouped window into a group. A window erased by hand can come
			back: Find Missing Windows (Extensions > Windowizer) lists
			them, and the dialog shows the list too. Restore puts the face
			back and selects it, with the window's settings ready on the
			New tab; Forget drops it from the list.
		TEXT

		@@dialog = nil
		@@watcher = nil
		@@edit_window = nil   # WindowData::Window shown in the Edit tab (one)
		@@edit_windows = []   # every window being edited (4.6)

		# What the selection means for the dialog: edit one window, several
		# windows, or new windows on faces.
		def selection_context
			model = Sketchup.active_model
			sel = model.selection
			windows = WindowData.find_all(sel.to_a)
			first = @@watcher ? @@watcher.first_kind : nil
			first ||= windows.empty? ? :face : :window
			@@edit_window = nil
			@@edit_windows = []
			if first == :window && windows.length == 1
				w = windows.first
				@@edit_window = w
				@@edit_windows = [w]
				style = w.style(model)
				match = style ? nil : matching_style(w)
				{ tab: "edit", kind: w.kind.to_s, values: last_values.merge(w.values),
				  style: style && style_info(style), match: match && style_info(match),
				  scope: w.editable? ? edit_scope([w]) : nil }
			elsif first == :window && windows.length > 1
				editable = windows.select(&:editable?)
				return { tab: "edit", kind: "v3", count: windows.length } if editable.empty?
				@@edit_windows = editable
				all = editable.map { |w| last_values.merge(w.values) }
				keys = all.map(&:keys).flatten.uniq
				mixed = keys.reject { |k| all.map { |v| v[k].to_s }.uniq.length == 1 }
				merged = Hash[keys.map { |k| [k, mixed.include?(k) ? "" : all[0][k]] }]
				styles = editable.map { |w| w.style(model) }
				style = styles.all? && styles.map(&:id).uniq.length == 1 ? styles[0] : nil
				{ tab: "edit", kind: "multi", count: editable.length, skipped: windows.length - editable.length,
				  values: merged, mixed: mixed, style: style && style_info(style), scope: edit_scope(editable) }
			else
				faces = sel.grep(Sketchup::Face).reject { |f| WindowData.find(f) }
				{ tab: "new", faces: face_sizes(faces), restored: restored_info(faces) }
			end
		end

		# Faces put back by Delete Window carry the window's settings; when
		# every selected face carries the same, the New tab offers them.
		def restored_info(faces)
			return nil if faces.empty?
			found = faces.map { |f| [f.get_attribute(WindowData::DICT, "restored"), f.get_attribute(WindowData::DICT, "restored_style").to_s] }
			return nil if found.any? { |json, _| json.nil? } || found.uniq.length != 1
			settings = JSON.parse(found[0][0]) rescue nil
			return nil unless settings
			style = StyleStore.find(found[0][1], @model)
			{ values: last_values.merge(WindowData.values_from_settings(settings)), style: style && style_info(style) }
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

			dialog.add_action_callback("apply") do |_ctx, values, tab, style_id, extra|
				bind_model
				style_id = style_id.to_s
				extra ||= {}
				if tab == "edit"
					windows = @@edit_windows.select { |w| w.valid? && w.editable? }
					if windows.empty?
						UI.messagebox(Strings["Select a window to edit it."])
						next
					end
					changed = extra["changed"] || values.keys
					rebuilt = edit_windows(windows, values, style_id, changed, extra["scope"].to_s)
					if rebuilt
						# Keep the rebuilt windows selected, so the tab stays on Edit.
						@model.selection.clear
						rebuilt.each { |w| @model.selection.add(window_pieces(w)) }
						refresh_styles(dialog)
						dialog.execute_script("Windowizer.setContext(#{selection_context.to_json})")
					end
				elsif Sketchup.active_model.selection.grep(Sketchup::Face).empty?
					UI.messagebox(Strings["Select one or more faces first."])
				else
					made = apply(values, style_id)
					# Select what was built, so the dialog goes to Edit and the
					# next Apply tunes it (4.6).
					if made && !made.empty?
						@model.selection.clear
						made.each { |w| @model.selection.add(window_pieces(w)) }
					end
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
				style = StyleStore.find(id, @model) || Library.find(id)
				style_loaded(dialog, style) if style
			end

			# Edit tab with no window: Save and Apply.
			dialog.add_action_callback("styleSaveApply") do |_ctx, id, values|
				bind_model
				style = StyleStore.find(id, @model)
				# A model style (even one that came from the library) changes
				# only this model; Update library shares it. A style that's
				# only in the library is saved there.
				unless style
					lib = Library.find(id)
					next unless lib && load_values(values)
					next unless library_action { Library.save(StyleStore::Style.new(id, lib.name, WindowData.settings_from_values(values))) }
					style_loaded(dialog, Library.find(id))
					next
				end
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

			# Styles area: copy a model style into the library.
			dialog.add_action_callback("addToLibrary") do |_ctx, id|
				bind_model
				style = StyleStore.find(id, @model)
				next unless style
				if (old = Library.find(style.id))
					next if Library.same?(old, style)
					next unless UI.messagebox(format(Strings["Replace the library's %{name} with this model's version? Other models that use it keep their own copy."], name: old.name), MB_YESNO) == IDYES
				elsif Library.all.any? { |s| s.name == style.name && s.id != style.id }
					next unless UI.messagebox(format(Strings["Your library already has a different style named %{name}. Add this one too?"], name: style.name), MB_YESNO) == IDYES
				end
				next unless library_action { Library.save(style) }
				refresh_styles(dialog, style.id)
				dialog.execute_script("Windowizer.setSettings(#{settings_state.to_json})")
			end

			# Styles area: delete the selected style (from the model if it's
			# there, otherwise from the library).
			dialog.add_action_callback("deleteStyle") do |_ctx, id|
				bind_model
				style = StyleStore.find(id, @model)
				if style
					count = WindowData.windows_with_style(style, @model).length
					question = count > 0 ?
						format(Strings["Delete the style %{name}? %{count} windows use it. They keep their shape but no longer follow a style."], name: style.name, count: count) :
						format(Strings["Delete the style %{name} from this model?"], name: style.name)
					next unless UI.messagebox(question, MB_YESNO) == IDYES
					delete_style(style)
				elsif (style = Library.find(id))
					next unless UI.messagebox(format(Strings["Delete the style %{name} from your library?"], name: style.name), MB_YESNO) == IDYES
					next unless library_action { Library.delete(id) }
				end
				refresh_styles(dialog, "")
				dialog.execute_script("Windowizer.styleDeleted(#{id.to_s.to_json})")
				dialog.execute_script("Windowizer.setContext(#{selection_context.to_json})") if @@edit_window
			end

			# ---- Settings tab ----

			dialog.add_action_callback("chooseLibrary") do |_ctx|
				folder = UI.select_directory(title: Strings["Library folder"], directory: Library.dir)
				next unless folder
				Library.dir = folder
				refresh_styles(dialog)
				dialog.execute_script("Windowizer.setSettings(#{settings_state.to_json})")
			end

			dialog.add_action_callback("defaultLibrary") do |_ctx|
				Library.dir = ""
				refresh_styles(dialog)
				dialog.execute_script("Windowizer.setSettings(#{settings_state.to_json})")
			end

			dialog.add_action_callback("openLibrary") do |_ctx|
				library_action { FileUtils.mkdir_p(Library.dir) }
				UI.openURL("file:///" + Library.dir.tr("\\", "/").sub(%r{\A/+}, ""))
			end

			dialog.add_action_callback("setSameName") do |_ctx, choice|
				Sketchup.write_default(PREF_SECTION, "same_name", %w(both model library).include?(choice) ? choice : "both")
				refresh_styles(dialog)
			end

			dialog.add_action_callback("exportStyles") do |_ctx|
				bind_model
				styles = StyleStore.all(@model)
				if styles.empty?
					UI.messagebox(Strings["This model has no styles to export."])
					next
				end
				file = UI.savepanel(Strings["Export model styles"], Library.dir, "windowizer-styles.json")
				next unless file
				file += ".json" unless file.downcase.end_with?(".json")
				next unless library_action { Library.write_file(file, styles) }
				UI.messagebox(format(Strings["Exported %{count} styles."], count: styles.length))
			end

			dialog.add_action_callback("importStyles") do |_ctx|
				file = UI.openpanel(Strings["Import into library"], Library.dir, "Windowizer styles|*.json||")
				next unless file
				result = nil
				next unless library_action { result = Library.import(file) }
				UI.messagebox(format(Strings["Added %{added} styles to your library and updated %{replaced}."], added: result[0], replaced: result[1]))
				refresh_styles(dialog)
				dialog.execute_script("Windowizer.setSettings(#{settings_state.to_json})")
			end

			# Find Missing Windows (4.6).
			dialog.add_action_callback("restoreMissing") do |_ctx, ids|
				bind_model
				records = Registry.all(@model).select { |r| ids.include?(r["id"]) }
				_faces, skipped = restore_missing(records)
				unless skipped.empty?
					UI.messagebox(format(Strings["%{count} windows weren't restored because their wall is gone. They stay on the list until you Forget them."], count: skipped.length))
				end
				dialog.execute_script("Windowizer.setMissing(#{missing_list.to_json})")
			end

			dialog.add_action_callback("forgetMissing") do |_ctx, ids|
				bind_model
				@model.start_operation("Forget Windowizer Windows", true)
				ids.each { |id| Registry.forget(id, @model) }
				@model.commit_operation
				dialog.execute_script("Windowizer.setMissing(#{missing_list.to_json})")
			end

			# Checks a pane field as it's typed (4.5.5).
			dialog.add_action_callback("checkPanes") do |_ctx, id, text|
				_rule, problem = PaneLayout.parse(text)
				dialog.execute_script("Windowizer.paneChecked(#{id.to_s.to_json}, #{text.to_s.to_json}, #{problem.to_s.to_json})")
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
			dialog.execute_script("Windowizer.setMissing(#{maker.missing_list.to_json})")
		end

		# Windows erased by hand (Find Missing Windows), for the page.
		def missing_list
			Registry.check(@model).map { |r| missing_info(r) }
		rescue StandardError
			[]
		end

		def missing_info(rec)
			size = begin
				pts = rec["outline"].map { |a| Geom::Point3d.new(*a) }
				axes = Geom::Vector3d.new(*rec["normal"]).axes
				flat = pts.map { |p| [Geom::Vector3d.new(p.x, p.y, p.z).dot(axes[0]), Geom::Vector3d.new(p.x, p.y, p.z).dot(axes[1])] }
				w = flat.map(&:first).minmax.reverse.inject(:-)
				h = flat.map(&:last).minmax.reverse.inject(:-)
				"#{w.to_l} x #{h.to_l}"
			rescue StandardError
				""
			end
			place = rec["place"] == "model" ? nil : @model.definitions.find { |d| d.persistent_id.to_s == rec["place"].to_s }
			name = rec["style_name"].to_s.empty? ? Strings["Window"] : rec["style_name"]
			size = format(Strings["%{count} faces"], count: rec["facets"].length) if rec["facets"]
			{ id: rec["id"], name: name, size: size, place: place ? place.name : "" }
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
				settings:  settings_state,
				context:   selection_context,
				missing:   missing_list
			}
		end



		def style_info(style)
			in_model = StyleStore.find(style.id, @model)
			lib = in_model ? Library.find(style.id) : nil
			{ id: style.id, name: style.name, scope: in_model ? "model" : "library",
			  in_library: !!lib, library_differs: !!lib && !Library.same?(lib, in_model),
			  count: in_model ? WindowData.windows_with_style(style, @model).length : 0 }
		end

		# The Style list: model styles, then library styles the model doesn't
		# have. When both have a style with the same name (but different
		# styles), the Settings choice says whether to show both or which.
		def style_list
			model = StyleStore.all(@model)
			library = begin
				Library.all
			rescue Library::Problem
				[]
			end
			ids = model.map(&:id)
			lib_ids = library.map(&:id)
			library = library.reject { |s| ids.include?(s.id) }
			same = model.map(&:name) & library.map(&:name)
			unless same.empty?
				case Sketchup.read_default(PREF_SECTION, "same_name", "both")
				when "model"   then library = library.reject { |s| same.include?(s.name) }
				when "library" then model = model.reject { |s| same.include?(s.name) }
				end
				unless Sketchup.read_default(PREF_SECTION, "same_name_noted", false)
					Sketchup.write_default(PREF_SECTION, "same_name_noted", true)
					UI.messagebox(format(Strings["This model has a style with the same name as one in your library (%{name}). They can be different, like \"Main Entrance\" on two projects, so both are listed, under In this model and Library. The Settings tab can show just one of them."], name: same.first))
				end
			end
			lib_by_id = Hash[Library.all.map { |s| [s.id, s] }] rescue {}
			model.map do |s|
				lib = lib_by_id[s.id]
				{ id: s.id, name: s.name, scope: "model", in_library: !!lib,
				  library_differs: !!lib && !Library.same?(lib, s) }
			end +
				library.map { |s| { id: s.id, name: s.name, scope: "library" } }
		end

		# For the Settings tab.
		def settings_state
			error = nil
			count = begin
				Library.all.length
			rescue Library::Problem => e
				error = e.message
				0
			end
			{ folder: Library.dir, default: Library.dir == Library.default_dir, file: Library.path,
			  exists: File.exist?(Library.path), count: count, error: error,
			  same_name: Sketchup.read_default(PREF_SECTION, "same_name", "both") }
		end

		# Runs a library read or write, showing the problem if there is one.
		# Returns true when it worked.
		def library_action
			yield
			true
		rescue Library::Problem => e
			UI.messagebox(e.message)
			false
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
				@@glassmaterial, @@maxwallthickness, @@makegroup, @@frontonly, @@joincorners]).merge(
				"tohead" => "No", "spandrelmaterial" => "", "siliconejoints" => "Yes", "buttglazed" => "No")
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
