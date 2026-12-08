# Copyright 2004-2026 Rick Wilson
#
# Windowizer: makes storefront windows from selected faces.
#
# This is the loader that SketchUp reads at startup. It only registers the
# extension; the code itself is in the windowizer folder and loads when
# the extension is enabled in Extension Manager.

require 'sketchup.rb'
require 'extensions.rb'

module RickWilson
module Windowizer

	PLUGIN_ID   = File.basename(__FILE__, '.rb')
	PLUGIN_DIR  = File.join(File.dirname(__FILE__), PLUGIN_ID)
	VERSION     = '4.1.0'

	unless file_loaded?(__FILE__)
		EXTENSION = SketchupExtension.new('Windowizer', File.join(PLUGIN_DIR, 'main'))
		EXTENSION.creator     = 'Rick Wilson'
		EXTENSION.version     = VERSION
		EXTENSION.copyright   = '2004-2026 Rick Wilson'
		EXTENSION.description = 'Makes storefront windows from selected faces.'
		Sketchup.register_extension(EXTENSION, true)
		file_loaded(__FILE__)
	end

end # module Windowizer
end # module RickWilson
