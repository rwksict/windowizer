# Copyright 2004-2026 Rick Wilson
#
# The Windowizer paint tool (Inherit). Works like SketchUp's Paint Bucket:
#   Alt-click (Command-click on Mac) a window to pick up its settings
#   and style, then click a face to build a window with them, or click a
#   window to give it those settings and that style.

require 'sketchup.rb'

module Smustard
module Windowizer

	class PaintTool

		# The last settings picked up, kept while SketchUp is running.
		@@sample = nil   # { values: {...}, style: "Name", from: "description" }

		def self.sample
			@@sample
		end

		def self.sample=(sample)
			@@sample = sample
		end


		def activate
			@hover = nil
			update_status
		end

		def deactivate(view)
			view.invalidate
		end

		def resume(_view)
			update_status
		end

		def onMouseMove(_flags, x, y, view)
			ph = view.pick_helper
			ph.do_pick(x, y)
			picked = ph.best_picked
			@hover = picked
			view.tooltip = tooltip_for(picked)
		end

		def onLButtonDown(flags, x, y, view)
			ph = view.pick_helper
			ph.do_pick(x, y)
			picked = ph.best_picked
			return unless picked

			if (flags & ALT_MODIFIER_MASK) != 0
				pick_up(picked)
			else
				put_down(picked)
			end
			update_status
		end

		def getExtents
			Sketchup.active_model.bounds
		end

		private

		def pick_up(entity)
			window = WindowData.find(entity)
			unless window
				UI.beep
				return
			end
			Windowizer.pick_up(window)
		end

		def put_down(entity)
			unless PaintTool.sample
				UI.messagebox(Strings["Alt-click (Command-click on Mac) a window first to pick up its settings."])
				return
			end
			maker = WindowMaker.new_for_tool
			window = WindowData.find(entity)
			if window
				if window.editable?
					maker.rebuild_window(window, PaintTool.sample[:values], PaintTool.sample[:style])
				else
					UI.beep
				end
			elsif entity.is_a?(Sketchup::Face)
				maker.apply_to_faces([entity], PaintTool.sample[:values], PaintTool.sample[:style])
			else
				UI.beep
			end
		end

		def tooltip_for(entity)
			window = entity && WindowData.find(entity)
			return "" unless window
			style = window.style_name
			style.empty? ? Strings["Windowizer window"] : "#{Strings["Windowizer window"]}: #{style}"
		end

		def update_status
			text = if PaintTool.sample
				style = StyleStore.find(PaintTool.sample[:style])
				picked = style ? "#{Strings["Style:"]} #{style.name}" : Strings["settings picked up"]
				"#{Strings["Click a face or window to apply."]} (#{picked})  #{Strings["Alt-click a window to pick up its settings."]}"
			else
				Strings["Alt-click (Command-click on Mac) a window to pick up its settings."]
			end
			Sketchup.status_text = text
		end

	end # class PaintTool

end # module Windowizer
end # module Smustard
