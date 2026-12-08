# Copyright 2004-2026 Rick Wilson
#
# Loads Windowizer and adds its menu items. Called by ../smustard_Windowizer.rb
# when the extension is enabled.

require 'sketchup.rb'

Sketchup.require File.join(__dir__, 'helpers')
Sketchup.require File.join(__dir__, 'window_maker')
Sketchup.require File.join(__dir__, 'style_manager')
Sketchup.require File.join(__dir__, 'dialog')

module Smustard
module Windowizer

	unless file_loaded?(__FILE__)
		UI.menu('Plugins').add_item('Windowizer') { WindowMaker.new }

		# Only offer Windowizer in the right-click menu when a face is selected.
		UI.add_context_menu_handler do |menu|
			next if Sketchup.active_model.selection.grep(Sketchup::Face).empty?
			menu.add_separator
			menu.add_item('Windowizer') { WindowMaker.new }
		end

		file_loaded(__FILE__)
	end

end # module Windowizer
end # module Smustard
