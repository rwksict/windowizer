# Copyright 2008-2026 Rick Wilson
#
# What WindowMaker does with styles (4.5): update a style and its windows,
# Make Unique, Select Same Style. The styles themselves are kept by
# StyleStore (styles.rb).

require 'sketchup.rb'

module Smustard
module Windowizer

class WindowMaker

	# Saves values to a style and rebuilds every window that follows it, as
	# one undo step. Returns the number of windows rebuilt, or nil when the
	# values aren't valid.
	def update_style(style, values)
		bind_model
		return nil unless load_values(values)
		windows = WindowData.windows_with_style(style, @model)
		@model.start_operation("Update Windowizer Style", true)
		begin
			StyleStore.save(@model, values, id: style.id)
			windows.each { |w| rebuild_in_place(w, values, style.id) if w.valid? }
			@model.commit_operation
		rescue PaneLayout::NoRoom => e
			@model.abort_operation
			UI.messagebox(e.message)
			return nil
		rescue Exception => e
			@model.abort_operation
			UI.messagebox("Windowizer could not update the style:\n#{e.message}")
			raise
		end
		windows.length
	end



	# Saves values as a new style. Returns it, or nil when the values aren't
	# valid.
	def new_style(name, values)
		bind_model
		return nil unless load_values(values)
		@model.start_operation("Save Windowizer Style", true)
		style = StyleStore.save(@model, values, name: name)
		@model.commit_operation
		style
	end



	# Deletes a model style. Its windows keep their shape but no longer
	# follow a style. Returns how many windows that was.
	def delete_style(style)
		bind_model
		windows = WindowData.windows_with_style(style, @model)
		@model.start_operation("Delete Windowizer Style", true)
		windows.each { |w| WindowData.set_style(w, nil) }
		StyleStore.delete(@model, style.id)
		@model.commit_operation
		windows.length
	end



	# Moves windows to copies of their styles, named "Style#01" and so on,
	# without rebuilding them. Windows that shared a style share its copy.
	# Unstyled windows are left alone. Returns the new styles.
	def make_unique(windows)
		bind_model
		by_style = {}
		windows.each do |w|
			s = w.style(@model)
			(by_style[s.id] ||= [s, []])[1] << w if s
		end
		return [] if by_style.empty?
		@model.start_operation("Make Windowizer Window Unique", true)
		copies = by_style.values.map do |style, list|
			copy = StyleStore.save(@model, style.values, name: StyleStore.unique_name(@model, style.name))
			list.each { |w| WindowData.set_style(w, copy) }
			copy
		end
		@model.commit_operation
		WindowMaker.refresh_dialog
		copies
	end



	# Edit asked to change a styled window ("just this one"): makes a copy
	# of its style with the new values, then rebuilds the window with it.
	def rebuild_as_unique(window, values)
		bind_model
		style = window.style(@model)
		return rebuild_window(window, values, "") unless style
		return nil unless load_values(values.merge(window.values.select { |k, _| WindowData::CUT_KEYS.include?(k) }))
		@model.start_operation("Edit Windowizer Window", true)
		begin
			copy = StyleStore.save(@model, values, name: StyleStore.unique_name(@model, style.name))
			rebuilt = rebuild_in_place(window, values, copy.id)
			@model.commit_operation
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



	# Selects every window in the current editing context that follows the
	# same style as window. Returns how many.
	def select_same_style(window)
		bind_model
		style = window.style(@model)
		return 0 unless style
		context = @model.active_entities.parent
		windows = WindowData.windows_with_style(style, @model).select { |w| w.holder.parent == context }
		@model.selection.clear
		windows.each { |w| @model.selection.add(window_pieces(w)) }
		WindowMaker.refresh_dialog
		windows.length
	end



	# The entities to select for a window: its group, or every piece of an
	# ungrouped window.
	def window_pieces(window)
		return [window.holder] unless window.kind == :ungrouped
		window.entities.grep(Sketchup::Face).select { |f| f.get_attribute(WindowData::DICT, "window_id") == window.id }
	end



	# A style whose values all match an unstyled window, or nil.
	def matching_style(window)
		return nil if !window.editable? || window.style(@model)
		values = window.values
		StyleStore.all(@model).find { |s| StyleStore.matches?(s, values) }
	end

end # class WindowMaker

end # module Windowizer
end # module Smustard
