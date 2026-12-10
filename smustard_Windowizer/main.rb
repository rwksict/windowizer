# Copyright 2004-2026 Rick Wilson
#
# Loads Windowizer and adds its menu items, toolbar and right-click items.
# Called by ../smustard_Windowizer.rb when the extension is enabled.

require 'sketchup.rb'

Sketchup.require File.join(__dir__, 'helpers')
Sketchup.require File.join(__dir__, 'window_data')
Sketchup.require File.join(__dir__, 'styles')
Sketchup.require File.join(__dir__, 'library')
Sketchup.require File.join(__dir__, 'pane_layout')
Sketchup.require File.join(__dir__, 'window_maker')
Sketchup.require File.join(__dir__, 'facet_window')
Sketchup.require File.join(__dir__, 'style_manager')
Sketchup.require File.join(__dir__, 'restore')
Sketchup.require File.join(__dir__, 'dialog')
Sketchup.require File.join(__dir__, 'paint_tool')

module Smustard
module Windowizer

	# Icons: SVG on Windows, PNG on Mac.
	def self.icon(name, size)
		if Sketchup.platform == :platform_win
			File.join(__dir__, 'icons', "#{name}.svg")
		else
			File.join(__dir__, 'icons', "#{name}_#{size}.png")
		end
	end

	def self.command(name, tip, icon_name, &block)
		cmd = UI::Command.new(name, &block)
		cmd.tooltip = tip
		cmd.status_bar_text = tip
		if icon_name
			cmd.small_icon = icon(icon_name, 16)
			cmd.large_icon = icon(icon_name, 24)
		end
		cmd
	end

	# Picks up a window's settings for the paint tool and Apply Windowizer
	# Settings.
	def self.pick_up(window)
		PaintTool.sample = {
			values: WindowMaker.new_for_tool.last_values.merge(window.values),
			style: (style = window.style) ? style.id : ""
		}
	end

	# Applies the picked-up settings to the selected faces and windows.
	def self.apply_sample(selection)
		sample = PaintTool.sample
		return unless sample
		maker = WindowMaker.new_for_tool
		windows = WindowData.find_all(selection.to_a).select(&:editable?)
		faces = selection.grep(Sketchup::Face).reject { |f| WindowData.find(f) }
		maker.apply_to_faces(faces, sample[:values], sample[:style]) unless faces.empty?
		windows.each { |w| maker.rebuild_window(w, sample[:values], sample[:style]) if w.valid? }
	end

	# Windowizer 3 drew flat panes on the frame face. Converting removes the
	# panes and leaves the frame face selected, with the v3 settings in the
	# dialog (frame inset 0, because v3 already recessed the face).
	def self.convert_v3(window)
		model = Sketchup.active_model
		frame = window.holder
		values = window.values.merge("frameinset" => 0.to_l.to_s)
		model.start_operation("Convert Windowizer 3 Window", true)
		panes = WindowData.v3_panes(frame)
		frame.parent.entities.erase_entities(panes) unless panes.empty?
		frame.attribute_dictionaries.delete(WindowData::V3_DICT) if frame.attribute_dictionary(WindowData::V3_DICT)
		model.commit_operation
		model.selection.clear
		model.selection.add(frame) if frame.valid?
		maker = WindowMaker.new_for_tool
		maker.save_last_values(maker.last_values.merge(values))
		WindowMaker.new
	end

	unless file_loaded?(__FILE__)
		open_cmd = command('Windowizer', 'Make or edit storefront windows', 'windowizer') { WindowMaker.new }
		paint_cmd = command('Windowizer Paint Tool',
			'Alt-click (Command-click on Mac) a window to pick up its settings, then click faces or windows',
			'paint') { Sketchup.active_model.select_tool(PaintTool.new) }

		menu = UI.menu('Plugins').add_submenu('Windowizer')
		menu.add_item(open_cmd)
		menu.add_item(paint_cmd)
		menu.add_separator
		menu.add_item('Find Missing Windows') { WindowMaker.find_missing }

		toolbar = UI::Toolbar.new('Windowizer')
		toolbar.add_item(open_cmd)
		toolbar.add_item(paint_cmd)
		toolbar.restore

		UI.add_context_menu_handler do |context_menu|
			sel = Sketchup.active_model.selection
			windows = WindowData.find_all(sel.to_a)
			faces = sel.grep(Sketchup::Face).reject { |f| WindowData.find(f) }
			next if faces.empty? && windows.empty?

			sub = context_menu.add_submenu('Windowizer')
			sub.add_item('Windowizer') { WindowMaker.new } unless faces.empty?
			if windows.length == 1
				window = windows.first
				if window.editable?
					sub.add_item('Edit Windowizer Window') { WindowMaker.new }
				else
					sub.add_item('Convert Windowizer 3 Window') { convert_v3(window) }
				end
				sub.add_item('Pick Up Windowizer Settings') { pick_up(window) }
				if window.editable? && window.style
					sub.add_item('Select Same Style') { WindowMaker.new_for_tool.select_same_style(window) }
				end
			end
			editable = windows.select(&:editable?)
			unless editable.empty?
				sub.add_item(editable.length == 1 ? 'Delete Window (Restore Face)' : 'Delete Windows (Restore Faces)') {
					WindowMaker.new_for_tool.delete_windows(editable) }
			end
			loose = editable.select { |w| w.kind == :ungrouped }
			unless loose.empty?
				sub.add_item('Group Window Parts') { WindowMaker.new_for_tool.group_window_parts(loose) }
			end
			styled = windows.select { |w| w.editable? && w.style }
			unless styled.empty?
				sub.add_item('Make Unique') { WindowMaker.new_for_tool.make_unique(styled) }
			end
			if PaintTool.sample
				sub.add_item('Apply Windowizer Settings') { apply_sample(Sketchup.active_model.selection) }
			end
		end

		file_loaded(__FILE__)
	end

end # module Windowizer
end # module Smustard
