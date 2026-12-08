# Copyright 2004-2026 Rick Wilson
#
# Helper functions for Windowizer. These used to be added to Ruby's Array
# class and SketchUp's Face, Curve and ArcCurve classes (offset.rb,
# arraysum.rb, array_to.rb, getMaterials.rb). Changing shared classes can
# break other extensions, so they now live in this module instead.

module RickWilson
module Windowizer
module Helpers

	# Offsets a closed polygon of Geom::Point3d by dist and returns the new
	# points. Negative values offset inward for counter-clockwise loops.
	# Returns nil when dist is zero or not a number.
	#
	# Formerly Array#offset in offset.rb.
	def self.offset_points(points, dist)
		return nil unless (dist.is_a?(Numeric) || dist.is_a?(Length)) && dist != 0
		count = points.length
		result = []
		points.each_index do |a|
			pt = points[a]
			vec1 = (pt - points[a - (count - 1)]).normalize
			vec2 = (pt - points[a - 1]).normalize
			vec3 = (vec1 + vec2).normalize
			next unless vec3.valid?
			ang = vec1.parallel?(vec2) ? Math::PI / 2 : vec1.angle_between(vec2) / 2
			vec3.length = dist / Math.sin(ang)
			t = Geom::Transformation.new(vec3)
			if result.length > 0
				unless vec2.parallel?(result.last.vector_to(pt.transform(t)))
					t = Geom::Transformation.new(vec3.reverse)
				end
			end
			result << pt.transform(t)
		end
		result
	end

	# Sorted names of the materials in the model.
	#
	# Formerly getMaterials, which joined the names with "|" (and broke on
	# names containing "|").
	def self.material_names(model = Sketchup.active_model)
		model.materials.map(&:name).sort
	end

end # module Helpers
end # module Windowizer
end # module RickWilson
