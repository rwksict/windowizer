# Copyright 2004-2026 Rick Wilson
#
# The style library (4.5.2): your own styles, kept in a file outside any
# model so every model can use them.
#
#   Windows: %APPDATA%\Smustard\Windowizer\library.json
#   Mac:     ~/Library/Application Support/Smustard/Windowizer/library.json
#
# The folder can be changed on the Settings tab (a shared folder for an
# office, say). The file, and files from Export, look like:
#   {"format": "windowizer-styles", "schema": 1, "units": "inches",
#    "styles": [{"id": ..., "name": ..., "settings": {...}}, ...]}
#
# Using a library style copies it into the model under the same ID, so the
# model still has it when it's shared.

require 'sketchup.rb'
require 'json'
require 'base64'
require 'fileutils'

module Smustard
module Windowizer
module Library

	FORMAT  = "windowizer-styles"
	SCHEMA  = 1
	FILE    = "library.json"
	PREFS   = "Smustard_Windowizer"
	DIR_KEY = "library_dir_b64"   # Base64: read_default evaluates strings

	# Raised when the library can't be read or written; the message says
	# what to do.
	class Problem < StandardError; end

	def self.default_dir
		if Sketchup.platform == :platform_win
			File.join(ENV["APPDATA"] || File.expand_path("~"), "Smustard", "Windowizer")
		else
			File.expand_path("~/Library/Application Support/Smustard/Windowizer")
		end
	end

	def self.dir
		saved = Sketchup.read_default(PREFS, DIR_KEY)
		path = (saved.is_a?(String) && !saved.empty?) ? Base64.strict_decode64(saved).force_encoding("UTF-8") : nil
		(path && !path.empty?) ? path : default_dir
	rescue StandardError
		default_dir
	end

	def self.dir=(path)
		Sketchup.write_default(PREFS, DIR_KEY, path.to_s.empty? ? "" : Base64.strict_encode64(path.to_s))
		@cache = nil
	end

	def self.path
		File.join(dir, FILE)
	end

	# ---- reading ----------------------------------------------------------

	# The library's styles (StyleStore::Style), sorted by name. A missing
	# file is an empty library; a damaged one raises Problem.
	def self.all
		file = path
		return [] unless File.exist?(file)
		stamp = [file, File.mtime(file), File.size(file)]
		return @cache[1] if @cache && @cache[0] == stamp
		styles = read_file(file)
		@cache = [stamp, styles]
		styles
	end

	def self.find(id)
		return nil if id.to_s.empty?
		all.find { |s| s.id == id.to_s }
	rescue Problem
		nil
	end

	# Styles from a library or export file.
	def self.read_file(file)
		data = JSON.parse(File.read(file, encoding: "UTF-8"))
		unless data.is_a?(Hash) && data["format"] == FORMAT && data["styles"].is_a?(Array)
			raise Problem, "#{file} isn't a Windowizer styles file."
		end
		data["styles"].map { |r| StyleStore.parse(r.to_json) }.compact.sort_by { |s| s.name.downcase }
	rescue JSON::ParserError, SystemCallError, IOError => e
		raise Problem, "Windowizer couldn't read #{file}:\n#{e.message}"
	end

	# Same name and every setting (cut settings included: a library style
	# carries them all).
	def self.same?(a, b)
		a.name == b.name && JSON.parse(a.settings.to_json) == JSON.parse(b.settings.to_json)
	end

	# ---- writing ----------------------------------------------------------

	# Writes styles to a file in the library format. Writes a temporary
	# file first, so a failed write never leaves half a library.
	def self.write_file(file, styles)
		FileUtils.mkdir_p(File.dirname(file))
		records = styles.map { |s| { "id" => s.id, "name" => s.name, "settings" => s.settings } }
		body = JSON.pretty_generate({ "format" => FORMAT, "schema" => SCHEMA, "units" => "inches", "styles" => records })
		temp = "#{file}.tmp"
		File.write(temp, body, encoding: "UTF-8")
		File.rename(temp, file)
		@cache = nil
	rescue SystemCallError, IOError => e
		raise Problem, "Windowizer couldn't write #{file}:\n#{e.message}\n\nChoose another library folder on the Settings tab."
	end

	# Adds a style, or replaces the one with its ID.
	def self.save(style)
		styles = all.reject { |s| s.id == style.id }
		write_file(path, styles + [StyleStore::Style.new(style.id, style.name, style.settings)])
	end

	def self.delete(id)
		styles = all
		kept = styles.reject { |s| s.id == id.to_s }
		write_file(path, kept) if kept.length != styles.length
	end

	# Merges a styles file into the library: a style with an ID already
	# there replaces it, the rest are added. Returns [added, replaced].
	def self.import(file)
		incoming = read_file(file)
		styles = all
		ids = styles.map(&:id)
		replaced = incoming.count { |s| ids.include?(s.id) }
		merged = styles.reject { |s| incoming.any? { |i| i.id == s.id } } + incoming
		write_file(path, merged)
		[incoming.length - replaced, replaced]
	end

end # module Library
end # module Windowizer
end # module Smustard
