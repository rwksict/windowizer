# Copyright 2004-2026 Rick Wilson
#
# Pane layout rules (4.5.1): what the Vertical panes and Horizontal panes
# fields can say, and where the glass goes. Worked out for each face on
# its own, so on a curved wall with a long flat face, "<60"" gives the
# narrow facets one pane each and the flat face as many as it needs.
#
#   3            three equal panes
#   1,2,1        proportions (the glass is split 1:2:1)
#   <60"         equal panes, as few as possible, none wider than 60"
#   24",60",*    sizes measured from the outer edge of the opening to the
#                centerlines of the mullions; * takes what's left
#   24",1,2      a size, then what's left split 1:2 (plain numbers mixed
#                with sizes are shares of what's left; * is a share of 1)
#   24",<60",24" (4.5.3) sizes, with what's left split into as few equal
#                panes as possible, none wider than 60" (one <max per
#                field, and not with * or shares)
#   24",=*,*,24" (4.5.5) =* is a * sized where the opening is shortest,
#                then kept at that size, so under a sloping head its
#                mullion stays level and * takes the extra height. It
#                needs a * (or a <size) to take what's left.
#
# Under a sloping head (4.5.4), rows follow it: sizes below the * part
# are measured up from the sill, sizes above it down from the head, and
# * or proportions slope evenly between. <max rows don't slope (4.5.5):
# level mullions, equally spaced where the opening is tallest, each
# stopping at the vertical mullion where it would meet the head.
#
# Counts, proportions and <max keep the panes equal (glass to glass), as
# before. Rows go from the bottom up and columns from left to right.

module Smustard
module Windowizer
module PaneLayout

	# A term is a size when it has a unit.
	UNIT = /["']|\d\s*(mm|cm|m|in|ft)\s*\z/

	Rule = Struct.new(:kind, :count, :shares, :terms, :max)

	# Raised while building when the panes don't fit a face (too many for
	# its width once the frame and mullions are taken out). The builder
	# undoes the operation and shows the message.
	class NoRoom < StandardError; end

	# Parses a field. Returns [rule, nil], or [nil, "what's wrong"].
	def self.parse(text)
		text = text.to_s.strip
		return [nil, "use a whole number of 1 or more, proportions like 1,2,1, or sizes like 24\",*"] if text.empty?

		if text.start_with?("<") && !text.include?(",")
			max = length(text[1..-1])
			return [nil, "\"#{text}\": give a size after <, like <60\""] unless max && max > 0
			return [Rule.new(:max, nil, nil, nil, max), nil]
		end

		parts = text.split(",").map(&:strip)
		if parts.length == 1 && parts[0] !~ UNIT && parts[0] != "*" && parts[0] != "=*"
			n = Integer(parts[0], 10) rescue nil
			return [nil, "use a whole number of 1 or more, proportions like 1,2,1, or sizes like 24\",*"] unless n && n >= 1
			return [Rule.new(:count, n), nil]
		end

		terms = []
		parts.each do |part|
			if part.start_with?("<")
				max = length(part[1..-1])
				return [nil, "\"#{part}\": give a size after <, like <60\""] unless max && max > 0
				terms << [:max, max]
			elsif part == "*"
				terms << [:share, 1.0]
			elsif part == "=*"
				terms << [:level, 1.0]
			elsif part =~ UNIT
				len = length(part)
				return [nil, "\"#{part}\" is not a size"] unless len && len > 0
				terms << [:size, len]
			else
				share = Float(part) rescue nil
				return [nil, "\"#{part}\" is not a positive number"] unless share && share > 0
				terms << [:share, share]
			end
		end
		if terms.any? { |kind, _| kind == :max }
			return [nil, "use one <size in a list, like 24\",<60\",24\""] if terms.count { |kind, _| kind == :max } > 1
			return [nil, "a <size takes what's left, so it can't share it with * or proportions"] if terms.any? { |kind, _| kind == :share }
		end
		if terms.any? { |kind, _| kind == :level }
			flex = terms.each_index.select { |i| [:share, :max].include?(terms[i][0]) }
			return [nil, "=* needs a * (or a <size) to take what's left, like 24\",=*,*,24\""] if flex.empty?
			if terms.each_index.any? { |i| terms[i][0] == :level && i > flex.min && i < flex.max }
				return [nil, "put =* before or after the * part, not inside it"]
			end
		end
		if terms.all? { |kind, _| kind == :share } && !parts.include?("*")
			Rule.new(:shares, nil, terms.map(&:last))
		else
			Rule.new(:mixed, nil, nil, terms)
		end.then { |rule| [rule, nil] }
	end

	# The glass spans [[lo, hi], ...] along one direction. inner_lo/hi is
	# the opening inside the frame, outer_lo/hi the opening's outer edge,
	# and mull the mullion width (or height) between panes.
	def self.spans(rule, inner_lo, inner_hi, outer_lo, outer_hi, mull)
		inner = inner_hi - inner_lo
		case rule.kind
		when :count
			equal(rule.count, inner_lo, inner, mull)
		when :max
			n = ((inner + mull) / (rule.max + mull)).ceil
			equal([n, 1].max, inner_lo, inner, mull)
		when :shares
			shared(rule.shares, inner_lo, inner, mull)
		else
			centerlines(expand_max(rule.terms, outer_hi - outer_lo, mull), inner_lo, inner_hi, outer_lo, outer_hi, mull)
		end
	end

	# The same rule with a pane count that doesn't depend on where it's
	# measured: a <max becomes the count the longest length needs. Used
	# for rows that follow a sloping head (4.5.4), so every column, and
	# every facet of a run, gets the same rows.
	def self.fixed(rule, longest_outer, longest_inner, mull)
		case rule.kind
		when :max
			Rule.new(:count, [((longest_inner + mull) / (rule.max + mull)).ceil, 1].max)
		when :mixed
			return rule unless rule.terms.any? { |k, _| k == :max }
			Rule.new(:mixed, nil, nil, expand_max(rule.terms, longest_outer, mull))
		else
			rule
		end
	end

	# A <max term among sizes: what the sizes leave becomes as few equal
	# panes as possible, mullion centerlines evenly spaced, with no
	# pane's glass wider than max.
	def self.expand_max(terms, outer, mull)
		return terms unless terms.any? { |k, _| k == :max }
		left = outer - terms.select { |k, _| k == :size }.sum { |_, v| v }
		levels = terms.count { |k, _| k == :level }
		terms.flat_map do |k, v|
			next [[k, v]] unless k == :max
			# =* rows are panes like the rest here (a level opening).
			n = [(left / (v + mull)).ceil, levels + 1].max - levels
			[[:share, 1.0]] * n
		end
	end

	def self.equal(n, lo, inner, mull)
		shared([1.0] * n, lo, inner, mull)
	end

	# Glass split by shares, mullions between.
	def self.shared(shares, lo, inner, mull)
		unit = (inner - (shares.length - 1) * mull) / shares.sum.to_f
		if unit * shares.min <= 0.01
			raise NoRoom, "#{shares.length} panes don't fit in a face #{inner.to_f.to_l} wide inside the frame. " \
				"Use fewer panes, or a size rule like <60\" that works out the count for each face."
		end
		spans = []
		shares.each do |s|
			hi = lo + unit * s
			spans << [lo, hi]
			lo = hi + mull
		end
		spans
	end

	# Divisions measured from the outer edge to mullion centerlines. What
	# the sizes leave goes to the shares; with no shares, it becomes one
	# more pane at the end.
	def self.centerlines(terms, inner_lo, inner_hi, outer_lo, outer_hi, mull)
		outer = outer_hi - outer_lo
		fixed = terms.select { |k, _| k == :size }.sum { |_, v| v }
		shares = terms.select { |k, _| k == :share || k == :level }.sum { |_, v| v }
		left = outer - fixed
		if shares == 0 && left > mull
			terms += [[:share, 1.0]]
			shares = 1.0
		end
		sizes = terms.map { |k, v| k == :size ? v : (shares > 0 ? [left, 0].max * v / shares : 0) }

		lines = [outer_lo]
		sizes.each { |s| lines << lines.last + s }
		count = sizes.length
		spans = []
		count.times do |i|
			lo = (i == 0) ? inner_lo : lines[i] + mull / 2.0
			hi = (i == count - 1) ? inner_hi : lines[i + 1] - mull / 2.0
			spans << [lo, [hi, inner_hi].min] if hi > lo && lo < inner_hi
		end
		spans
	end

	# ---- sloping heads (4.5.5) ----------------------------------------

	# True when the rule has rows that stay level under a sloping head.
	def self.leveled?(rule)
		!!rule && (rule.kind == :max || (rule.kind == :mixed && rule.terms.any? { |k, _| k == :max || k == :level }))
	end

	# Works a leveled rule out for an opening (or run) whose outer height
	# goes from short to tall: =* becomes the size it gets at the short
	# end (sharing evenly with * there, or with the <max panes), and <max
	# becomes [:pitch, p], level lines p apart, as few as fit the tall end
	# with no glass over max. Returns terms for plan_lines.
	def self.plan(rule, short, tall, mull)
		terms = rule.kind == :max ? [[:max, rule.max]] : rule.terms
		sizes = terms.select { |k, _| k == :size }.sum { |_, v| v }
		levels = terms.count { |k, _| k == :level }
		maxt = terms.find { |k, _| k == :max }
		left = short - sizes
		s = if maxt
			left / [(left / (maxt[1] + mull)).ceil, levels + 1].max
		else
			left / (levels + terms.select { |k, _| k == :share }.sum { |_, v| v })
		end
		s = [s, 0.0].max
		terms = terms.map { |k, v| k == :level ? [:size, s] : [k, v] }
		if maxt
			region = tall - sizes - levels * s
			n = [(region / (maxt[1] + mull)).ceil, 1].max
			terms = terms.map { |k, v| k == :max ? [:pitch, region / n] : [k, v] }
		end
		terms
	end

	# The bottom and top of the part between the sizes, at one place.
	def self.flex_bounds(terms, outer_lo, outer_hi)
		first = terms.index { |k, _| k == :share || k == :pitch }
		last = terms.rindex { |k, _| k == :share || k == :pitch }
		lo = outer_lo + terms[0...first].sum { |_, v| v }
		hi = outer_hi - terms[(last + 1)..-1].sum { |_, v| v }
		[lo, hi, first, last]
	end

	# How many level pitch lines fit at one place, leaving at least
	# sliver of glass above the last one.
	def self.pitch_fits(terms, outer_lo, outer_hi, mull, sliver)
		pitch = terms.find { |k, _| k == :pitch }
		return 0 unless pitch
		lo, hi, = flex_bounds(terms, outer_lo, outer_hi)
		k = 0
		k += 1 while lo + (k + 1) * pitch[1] <= hi - mull - sliver
		k
	end

	# Mullion centerlines at one place for planned terms, with k pitch
	# lines (from pitch_fits).
	def self.plan_lines(terms, outer_lo, outer_hi, k)
		lo, hi, first, last = flex_bounds(terms, outer_lo, outer_hi)
		lines = []
		y = outer_lo
		terms[0...first].each { |_, v| y += v; lines << y }
		mid = terms[first..last]
		if mid[0][0] == :pitch
			k.times { |i| lines << lo + (i + 1) * mid[0][1] }
		else
			total = mid.sum { |_, v| v }
			acc = 0.0
			mid[0..-2].each { |_, v| acc += v; lines << lo + (hi - lo) * acc / total }
		end
		lines << hi if last < terms.length - 1
		y = hi
		terms[(last + 1)..-1][0..-2].each { |_, v| y += v; lines << y }
		lines
	end

	# Glass spans between centerlines.
	def self.lines_spans(lines, inner_lo, inner_hi, mull)
		edges = [inner_lo] + lines.flat_map { |l| [l - mull / 2.0, l + mull / 2.0] } + [inner_hi]
		edges.each_slice(2).map { |a, b| [a, b] }.select { |a, b| b > a }
	end

	def self.length(text)
		text = text.to_s.strip
		return nil if text.empty?
		text.to_l.to_f
	rescue ArgumentError
		nil
	end

end # module PaneLayout
end # module Windowizer
end # module Smustard
