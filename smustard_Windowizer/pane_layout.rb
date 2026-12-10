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
#   24",72",[36",72"],24"  (4.5.6) a [ ] pattern repeats between the
#                sizes outside it, at its sizes, and ends where it ends:
#                the last pane takes what's left (under 6" of glass, it
#                joins the pane before). One [ ] per field.
#   24",<72",[24",<72"],24"  a <size in the pattern: the fewest repeats
#                that keep those panes under 72", all of them equal.
#   [24",72"],*  with *, proportions or a <size outside: as many whole
#                repeats as fit, leaving at least 6" of glass for the rest.
#   24",3[*,24"]  a count before the brackets writes them out that many
#                times first (24",*,24",*,24",*,24"), so anything goes
#                inside, and there can be more than one.
#
# Under a sloping head (4.5.4), rows follow it: sizes below the * part
# are measured up from the sill, sizes above it down from the head, and
# * or proportions slope evenly between. <max rows don't slope (4.5.5):
# level mullions, equally spaced where the opening is tallest, each
# stopping at the vertical mullion where it would meet the head. A
# pattern of sizes is level too (4.5.6), repeating up from the sill until
# the head; with a <size it's worked out where the opening is tallest,
# and with * its whole repeats are counted where it's shortest, so * is
# the row that slopes.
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

	# Least glass (center to edge, less a mullion) a pattern or a level
	# <max line leaves before the head or the next size; less than this
	# and the sliver joins the pane before it.
	SLIVER = 6.0

	# The sliver limit in use: SLIVER, or almost nothing while building a
	# window with "Run lines to the head" on (4.6), so patterns and level
	# lines keep going and the slivers become spandrel panels.
	def self.sliver
		@sliver || SLIVER
	end

	def self.with_sliver(value)
		old = @sliver
		@sliver = value
		yield
	ensure
		@sliver = old
	end

	BRACKETS = "use one [ ] group, around whole sizes, like 24\",[36\",72\"],24\" (or a count, like 3[*,24\"])"

	# Parses a field. Returns [rule, nil], or [nil, "what's wrong"].
	def self.parse(text)
		text = text.to_s.strip
		return [nil, "use a whole number of 1 or more, proportions like 1,2,1, or sizes like 24\",*"] if text.empty?

		if text.start_with?("<") && !text.include?(",") && !text.include?("[") && !text.include?("]")
			max = length(text[1..-1])
			return [nil, "\"#{text}\": give a size after <, like <60\""] unless max && max > 0
			return [Rule.new(:max, nil, nil, nil, max), nil]
		end

		typed = text
		text, problem = expand_counts(text)
		return [nil, problem] if problem
		parts, problem = split_parts(text)
		return [nil, problem] if problem
		if parts.length == 1 && parts[0] !~ UNIT && parts[0] != "*" && parts[0] != "=*" && !parts[0].start_with?("[")
			n = Integer(parts[0], 10) rescue nil
			return [nil, "use a whole number of 1 or more, proportions like 1,2,1, or sizes like 24\",*"] unless n && n >= 1
			return [Rule.new(:count, n), nil]
		end

		terms = []
		parts.each do |part|
			if part.start_with?("[")
				inner = part[1..-2].split(",").map(&:strip)
				return [nil, "put sizes inside [ ], like [36\",72\"]"] if inner.empty? || inner.any?(&:empty?)
				cycle = []
				inner.each do |item|
					term, problem = term(item)
					return [nil, problem] if problem
					unless [:size, :max].include?(term[0])
						return [nil, "inside [ ] use sizes or <sizes, like [36\",<72\"], not \"#{item}\""]
					end
					cycle << term
				end
				terms << [:pattern, cycle]
			else
				return [nil, "\"#{typed}\" has an empty place between commas"] if part.empty?
				term, problem = term(part)
				return [nil, problem] if problem
				terms << term
			end
		end
		problem = check(terms)
		return [nil, problem] if problem
		if terms.all? { |kind, _| kind == :share } && !parts.include?("*")
			Rule.new(:shares, nil, terms.map(&:last))
		else
			Rule.new(:mixed, nil, nil, terms)
		end.then { |rule| [rule, nil] }
	end

	# Counted brackets (4.5.6): 3[*,24"] is written out 3 times before
	# anything is sized, so 24",3[*,24"] reads as 24",*,24",*,24",*,24"
	# and any rule works inside. Returns [text, nil] or [nil, "what's wrong"].
	def self.expand_counts(text)
		bare = text.split(",").map(&:strip).find { |p| p =~ /\A\d+\s*=?\*\z/ }
		if bare
			n = bare[/\d+/]
			return [nil, "\"#{bare}\": to repeat, use brackets, like #{n}[*]"]
		end
		problem = nil
		out = text.gsub(/(\A|,|\[)\s*(\d+)\s*\[([^\[\]]*)\]/) do
			lead, n, inner = $1, $2.to_i, $3.strip
			if n < 1
				problem ||= "\"#{$2}[ ]\": repeat 1 or more times"
			elsif inner.empty? || inner.split(",", -1).any? { |i| i.strip.empty? }
				problem ||= "put something inside #{n}[ ], like #{n}[*,24\"]"
			end
			lead + ([inner] * [n, 1].max).join(",")
		end
		problem ? [nil, problem] : [out, nil]
	end

	# Splits a field at the commas outside [ ]. Returns [parts, nil] or
	# [nil, "what's wrong"].
	def self.split_parts(text)
		parts = [+""]
		depth = 0
		groups = 0
		text.each_char do |c|
			case c
			when "["
				return [nil, "[ ] can't go inside [ ]; #{BRACKETS}"] if depth > 0
				depth += 1
				groups += 1
				return [nil, "only one [ ] without a count per field; #{BRACKETS}"] if groups > 1
			when "]"
				return [nil, "a ] has no [ before it; #{BRACKETS}"] if depth == 0
				depth -= 1
			when ","
				if depth == 0
					parts << +""
					next
				end
			end
			parts.last << c
		end
		return [nil, "a [ isn't closed with ]; #{BRACKETS}"] if depth > 0
		parts.map!(&:strip)
		bad = parts.find { |p| (p.include?("[") || p.include?("]")) && !(p.start_with?("[") && p.end_with?("]")) }
		return [nil, "\"#{bad}\": #{BRACKETS}"] if bad
		[parts, nil]
	end

	# One item of a list: [term, nil] or [nil, "what's wrong"].
	def self.term(part)
		if part.start_with?("<")
			max = length(part[1..-1])
			return [nil, "\"#{part}\": give a size after <, like <60\""] unless max && max > 0
			[[:max, max], nil]
		elsif part == "*"
			[[:share, 1.0], nil]
		elsif part == "=*"
			[[:level, 1.0], nil]
		elsif part =~ UNIT
			len = length(part)
			return [nil, "\"#{part}\" is not a size"] unless len && len > 0
			[[:size, len], nil]
		else
			share = Float(part) rescue nil
			return [nil, "\"#{part}\" is not a positive number"] unless share && share > 0
			[[:share, share], nil]
		end
	end

	# What a parsed list can't combine. Returns a message or nil.
	def self.check(terms)
		pattern = terms.find { |k, _| k == :pattern }
		cycle = pattern ? pattern[1] : []
		outside_max = terms.count { |k, _| k == :max }
		any_max = outside_max > 0 || cycle.any? { |k, _| k == :max }
		shares = terms.any? { |k, _| k == :share }
		if any_max && shares
			return pattern && cycle.any? { |k, _| k == :max } ?
				"a <size in [ ] works out how many times the pattern repeats, so it can't share what's left with * or proportions" :
				"a <size takes what's left, so it can't share it with * or proportions"
		end
		if terms.any? { |kind, _| kind == :level }
			flex = terms.each_index.select { |i| [:share, :max].include?(terms[i][0]) || (terms[i][0] == :pattern && any_max) }
			return "=* needs a * (or a <size) to take what's left, like 24\",=*,*,24\"" if flex.empty?
			if terms.each_index.any? { |i| terms[i][0] == :level && i > flex.min && i < flex.max }
				return "put =* before or after the * part, not inside it"
			end
		end
		nil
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
			centerlines(flat(rule.terms, outer_hi - outer_lo, mull), inner_lo, inner_hi, outer_lo, outer_hi, mull)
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
			return rule unless rule.terms.any? { |k, _| k == :max || k == :pattern }
			Rule.new(:mixed, nil, nil, flat(rule.terms, longest_outer, mull))
		else
			rule
		end
	end

	# Terms with the [ ] pattern repeated and <max split into equal
	# shares, for one length (4.5.6). Fixed sizes outside the brackets
	# come off first; then:
	#   sizes only, nothing else to take what's left: the pattern repeats
	#     at its sizes and ends where it ends, the last pane taking
	#     what's left (a sliver under SLIVER joins the pane before);
	#   a <size in the brackets: the fewest whole repeats that keep every
	#     <size pane under its size, all <size panes (and =*) equal;
	#   *, proportions, =* or a <size outside: as many whole repeats as
	#     fit, leaving at least SLIVER of glass for each of those.
	def self.flat(terms, outer, mull)
		at = terms.index { |k, _| k == :pattern }
		return expand_max(terms, outer, mull) unless at
		cycle = terms[at][1]
		rest = terms[0...at] + terms[(at + 1)..-1]
		region = outer - rest.select { |k, _| k == :size }.sum { |_, v| v }
		csize = cycle.select { |k, _| k == :size }.sum { |_, v| v }
		cmax = cycle.count { |k, _| k == :max }
		omax = rest.count { |k, _| k == :max }
		levels = rest.count { |k, _| k == :level }
		shares = rest.select { |k, _| k == :share || k == :level }.map(&:last)
		swap = lambda { |n, tail| terms[0...at] + cycle * n + tail + terms[(at + 1)..-1] }

		if cmax > 0
			max = (cycle + rest).select { |k, _| k == :max }.map(&:last).min
			n = omax > 0 ? 0 : 1
			loop do
				left = region - n * csize
				raise NoRoom, "The [ ] pattern doesn't fit in #{outer.to_f.to_l}. Use smaller sizes in it." if left <= mull
				break if left / (omax + levels + n * cmax) <= max + mull
				n += 1
			end
			swap.call(n, []).map { |k, v| k == :max ? [:share, 1.0] : [k, v] }
		elsif omax > 0 || !shares.empty?
			n = csize > 0 ? (region / csize).floor : 0
			n -= 1 while n > 0 && !leaves_room?(region - n * csize, shares, omax, mull)
			expand_max(swap.call(n, []), outer, mull)
		else
			steps = cycle.map(&:last)
			k = steps_fit(steps, region, mull)
			swap.call(0, repeat(steps, k).map { |v| [:size, v] } + [[:share, 1.0]])
		end
	end

	# True when left (center to center) gives each share, or a <max
	# pane, at least SLIVER of glass.
	def self.leaves_room?(left, shares, maxes, mull)
		parts = shares.sum + maxes
		smallest = maxes > 0 ? left / parts : left * shares.min / parts
		smallest - mull >= sliver
	end

	# The first k steps of a cycle repeated.
	def self.repeat(steps, k)
		(0...k).map { |i| steps[i % steps.length] }
	end

	# How many steps of a repeating cycle fit in room (measured from the
	# last line before them to the next one, or the outer edge), each
	# leaving at least SLIVER of glass after it.
	def self.steps_fit(steps, room, mull)
		return 0 if steps.empty? || steps.sum <= 0
		k = 0
		y = 0.0
		loop do
			y += steps[k % steps.length]
			break if y > room - mull - sliver + 1e-6
			k += 1
		end
		k
	end

	# A <max term among sizes: what the sizes leave becomes as few equal
	# panes as possible, mullion centerlines evenly spaced, with no
	# pane's glass wider than max.
	def self.expand_max(terms, outer, mull)
		return terms unless terms.any? { |k, _| k == :max }
		left = outer - terms.select { |k, _| k == :size }.sum { |_, v| v }
		levels = terms.count { |k, _| k == :level }
		maxes = terms.select { |k, _| k == :max }.map(&:last)
		# =* rows are panes like the rest here (a level opening). Several
		# <sizes (from a count like 2[<60",12"]) share the panes, all
		# equal and none over the smallest size, the first ones taking
		# any extra.
		n = [(left / (maxes.min + mull)).ceil, levels + maxes.length].max - levels
		i = -1
		terms.flat_map do |k, v|
			next [[k, v]] unless k == :max
			i += 1
			[[:share, 1.0]] * (n / maxes.length + (i < n % maxes.length ? 1 : 0))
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
		!!rule && (rule.kind == :max || (rule.kind == :mixed && rule.terms.any? { |k, _| k == :max || k == :level || k == :pattern }))
	end

	# Works a leveled rule out for an opening (or run) whose outer height
	# goes from short to tall. =* becomes the size it gets at the short
	# end (sharing evenly with * there, or with the <max panes). Then:
	#   <max (in or out of a pattern): the part between the sizes is
	#     worked out where the opening is tallest and becomes [:steps, s],
	#     level lines at those spacings, as many as fit at each place;
	#   a pattern of sizes alone: [:steps, cycle], repeating from the
	#     sizes below it up to the head, ending where it ends;
	#   a pattern with * or proportions: as many whole repeats as fit at
	#     the short end, kept as sizes, with * sloping above them.
	# Returns terms for plan_lines.
	def self.plan(rule, short, tall, mull)
		terms = rule.kind == :max ? [[:max, rule.max]] : rule.terms
		if terms.any? { |k, _| k == :level }
			at_short = flat(terms, short, mull)
			left = short - at_short.select { |k, _| k == :size }.sum { |_, v| v }
			s = [left / at_short.select { |k, _| k == :share || k == :level }.sum { |_, v| v }, 0.0].max
			terms = terms.map { |k, v| k == :level ? [:size, s] : [k, v] }
		end
		pattern = terms.find { |k, _| k == :pattern }
		any_max = terms.any? { |k, _| k == :max } || (pattern && pattern[1].any? { |k, _| k == :max })
		shares = terms.any? { |k, _| k == :share }
		return flat(terms, short, mull) if pattern && !any_max && shares
		return terms unless any_max || pattern

		first = terms.index { |k, _| k != :size }
		last = terms.rindex { |k, _| k != :size }
		before = terms[0...first]
		after = terms[(last + 1)..-1]
		steps = if any_max
			worked = flat(terms, tall, mull)
			left = tall - worked.select { |k, _| k == :size }.sum { |_, v| v }
			total = worked.select { |k, _| k == :share }.sum { |_, v| v }
			sizes = worked.map { |k, v| k == :size ? v : left * v / total }
			sizes[before.length...(sizes.length - after.length)]
		else
			pattern[1].map(&:last)
		end
		before + [[:steps, steps]] + after
	end

	# The bottom and top of the part between the sizes, at one place.
	def self.flex_bounds(terms, outer_lo, outer_hi)
		first = terms.index { |k, _| k == :share || k == :steps }
		last = terms.rindex { |k, _| k == :share || k == :steps }
		lo = outer_lo + terms[0...first].sum { |_, v| v }
		hi = outer_hi - terms[(last + 1)..-1].sum { |_, v| v }
		[lo, hi, first, last]
	end

	# How many level lines fit at one place, leaving at least SLIVER of
	# glass above the last one.
	def self.pitch_fits(terms, outer_lo, outer_hi, mull)
		steps = terms.find { |k, _| k == :steps }
		return 0 unless steps
		lo, hi, = flex_bounds(terms, outer_lo, outer_hi)
		steps_fit(steps[1], hi - lo, mull)
	end

	# Mullion centerlines at one place for planned terms, with k level
	# lines (from pitch_fits).
	def self.plan_lines(terms, outer_lo, outer_hi, k)
		lo, hi, first, last = flex_bounds(terms, outer_lo, outer_hi)
		lines = []
		y = outer_lo
		terms[0...first].each { |_, v| y += v; lines << y }
		mid = terms[first..last]
		if mid[0][0] == :steps
			y = lo
			repeat(mid[0][1], k).each { |v| y += v; lines << y }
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
