# W4.8 Test: outline-change detection spike for Windowizer 4.8
#
# A standalone proof of concept, not part of the Windowizer extension.
# Drop this one file into SketchUp's Plugins folder (or load it from the
# Ruby Console with `load "C:/path/to/w48_outline_test.rb"`). Needs
# SketchUp 2020 or newer (persistent ids are looked up by
# Model#find_entity_by_persistent_id).
#
# What it does
#   Right-click one or more faces > "W4.8 Test". Like Windowizer 3.x and
#   4.003, each face is replaced by a group holding an inset (a recessed
#   back face plus the reveal sides, INSET deep, default 4"). The face's
#   perimeter edges stay outside the group, in the wall.
#
#   When those perimeter edges are moved, split or redrawn, the script
#   finds the opening's new outline and rebuilds the group to match. It
#   prints what fired, which edges were replaced, what was rebuilt, and
#   anything that failed to the Ruby Console.
#
# Two ways of noticing a change, run side by side (Extensions > W4.8 Test):
#   edges - an EntityObserver on each perimeter edge, its vertices and the
#           group (onChangeEntity / onEraseEntity)
#   model - one ModelObserver#onTransactionCommit after each operation,
#           comparing the stored outline to the current geometry
#   both  - (default) either one triggers the check; the log says which
#           fired and how often
#
# Model changes never happen inside an observer callback: the check runs
# from UI.start_timer(0) after SketchUp finishes the operation. The refit
# is a transparent operation by default, so one Undo takes back the move
# and the refit together. Undo and redo never rebuild; they only reload
# the stored state from the group and report whether it matches.
#
# Ruby Console commands
#   W48Test.mode = :edges | :model | :both
#   W48Test.inset = 6            # inches, for the next W4.8 Test setup
#   W48Test.merge_undo = false   # refit as its own undo step
#   W48Test.defer = false        # check inside the observer (risky!)
#   W48Test.auto_erase_fill = false
#   W48Test.verbose = false      # hide the per-vertex observer lines
#   W48Test.check_now
#   W48Test.report
#   W48Test.stop / W48Test.start

require 'sketchup.rb'

# Reloading the file: take the old observers off first.
W48Test.stop if defined?(W48Test) && W48Test.respond_to?(:stop)

module W48Test

	DICT = 'W48Test'.freeze
	TOL  = 0.005    # inches; distance for "on the plane" / same point
	MAX_STEPS = 2000

	Window = Struct.new(:id, :group, :edges, :watched)

	@inset = 4.0
	@mode = :both
	@merge_undo = true
	@defer = true
	@auto_erase_fill = true
	@verbose = true
	@windows = {}
	@pending = nil
	@busy = false
	@undo_seen = false
	@model = nil
	@model_watcher = nil
	@app_watcher = nil

	class << self
		attr_reader :inset, :mode, :merge_undo, :defer, :auto_erase_fill, :verbose, :windows
	end

	# ------------------------------------------------------------------
	# Settings
	# ------------------------------------------------------------------

	def self.inset=(inches)
		@inset = inches.to_f
		log('config', "inset for new setups: #{@inset}\"")
	end

	def self.mode=(m)
		m = m.to_sym
		unless [:edges, :model, :both].include?(m)
			log('config', "unknown mode #{m.inspect}; use :edges, :model or :both")
			return
		end
		@mode = m
		@windows.each_value { |w| detach_watchers(w); attach_watchers(w) }
		log('config', "mode = #{@mode} (edge observers #{edges_mode? ? 'on' : 'off'}, commit check #{model_mode? ? 'on' : 'off'})")
	end

	def self.merge_undo=(v)
		@merge_undo = v ? true : false
		log('config', "merge_undo = #{@merge_undo} (#{@merge_undo ? 'refit joins the user operation' : 'refit is its own undo step'})")
	end

	def self.defer=(v)
		@defer = v ? true : false
		log('config', "defer = #{@defer}#{@defer ? '' : '  WARNING: changes the model inside observer callbacks; SketchUp may misbehave or crash'}")
	end

	def self.auto_erase_fill=(v)
		@auto_erase_fill = v ? true : false
		log('config', "auto_erase_fill = #{@auto_erase_fill}")
	end

	def self.verbose=(v)
		@verbose = v ? true : false
		log('config', "verbose = #{@verbose}")
	end

	def self.edges_mode?; @mode == :edges || @mode == :both; end
	def self.model_mode?; @mode == :model || @mode == :both; end

	# ------------------------------------------------------------------
	# Logging
	# ------------------------------------------------------------------

	def self.log(tag, msg)
		puts "[W4.8 #{Time.now.strftime('%H:%M:%S.%L')}] [#{tag}] #{msg}"
	end

	def self.vlog(tag, msg)
		log(tag, msg) if @verbose
	end

	def self.log_error(tag, e)
		log(tag, "FAILED: #{e.class}: #{e.message}")
		(e.backtrace || [])[0, 6].each { |l| puts "        #{l}" }
	end

	def self.fp(p)
		"(#{p.x.to_l}, #{p.y.to_l}, #{p.z.to_l})"
	end

	def self.desc(e)
		return "#{e.class.name.split('::').last} (erased)" unless e.valid?
		case e
		when Sketchup::Edge
			"Edge##{e.entityID} pid=#{e.persistent_id} #{fp(e.start.position)}-#{fp(e.end.position)}"
		when Sketchup::Vertex
			"Vertex##{e.entityID} #{fp(e.position)}"
		when Sketchup::Face
			"Face##{e.entityID} pid=#{e.persistent_id}"
		when Sketchup::Group
			"Group##{e.entityID} '#{e.name}'"
		else
			"#{e.class.name.split('::').last}##{e.entityID}"
		end
	rescue => ex
		"#{e.class} (#{ex.message})"
	end

	# ------------------------------------------------------------------
	# Geometry helpers
	# ------------------------------------------------------------------

	# The corners of a closed outline, leaving out points in the middle of
	# straight runs and repeated points.
	def self.corner_points(pts)
		out = []
		n = pts.length
		pts.each_index do |i|
			a = pts[i - 1]
			b = pts[i]
			c = pts[(i + 1) % n]
			v1 = b - a
			v2 = c - b
			next unless v1.valid? && v2.valid?
			out << b unless v1.parallel?(v2) && v1.samedirection?(v2)
		end
		out
	end

	# Area of a closed outline, positive when it runs counterclockwise
	# looking against normal (from the front).
	def self.signed_area(pts, normal)
		sx = sy = sz = 0.0
		pts.each_index do |i|
			a = pts[i]
			b = pts[(i + 1) % pts.length]
			sx += (a.y - b.y) * (a.z + b.z)
			sy += (a.z - b.z) * (a.x + b.x)
			sz += (a.x - b.x) * (a.y + b.y)
		end
		0.5 * (sx * normal.x + sy * normal.y + sz * normal.z)
	end

	def self.ccw(pts, normal)
		signed_area(pts, normal) < 0 ? pts.reverse : pts
	end

	def self.on_plane?(pt, plane)
		pt.distance_to_plane(plane) <= TOL
	end

	def self.edge_on_plane?(e, plane)
		on_plane?(e.start.position, plane) && on_plane?(e.end.position, plane)
	end

	# Clockwise angle (0..2pi) from u to w, looking against n.
	def self.cw_angle(u, w, n)
		ccw = Math.atan2((u * w).dot(n), u.dot(w))
		ccw += 2 * Math::PI if ccw < 0
		cw = 2 * Math::PI - ccw
		cw = 2 * Math::PI if cw < 1e-9
		cw
	end

	def self.coplanar_faces?(f, face)
		f.normal.parallel?(face.normal) &&
			face.vertices[0].position.distance_to_plane(f.plane) <= TOL
	end

	def self.same_outline?(a, b)
		a.length == b.length && a.all? { |p| b.any? { |q| p == q } }
	end

	def self.collinear_all?(pts)
		return true if pts.length < 3
		a = pts[0]
		b = pts.find { |p| p != a }
		return true unless b
		line = [a, b - a]
		pts.all? { |p| p.distance_to_line(line) <= TOL }
	end

	# ------------------------------------------------------------------
	# Group contents and stored state
	# ------------------------------------------------------------------

	# Builds the inset in group: a back face `inset` behind the outline and
	# one reveal face per side. corners and normal are in the group's own
	# coordinates; corners run counterclockwise about normal.
	def self.build_contents(group, corners, normal, inset)
		ents = group.entities
		ents.clear!
		n = normal.clone.normalize
		off = n.reverse
		off.length = inset
		back = corners.map { |p| p.offset(off) }
		bf = ents.add_face(back)
		bf.reverse! if bf && bf.normal.dot(n) < 0
		count = corners.length
		corners.each_index do |i|
			j = (i + 1) % count
			a = corners[i]
			b = corners[j]
			begin
				f = ents.add_face(a, b, back[j], back[i])
				inward = n * (b - a)
				f.reverse! if f && f.normal.dot(inward) < 0
			rescue => e
				log('build', "reveal face #{i + 1} of #{count} failed: #{e.message}")
			end
		end
		ents.grep(Sketchup::Face).length
	end

	def self.flat(pts)
		pts.flat_map { |p| [p.x.to_f, p.y.to_f, p.z.to_f] }
	end

	def self.unflat(arr)
		(arr || []).each_slice(3).map { |x, y, z| Geom::Point3d.new(x, y, z) }
	end

	def self.write_state(group, corners, normal, edges, extra = {})
		group.set_attribute(DICT, 'outline', flat(corners))
		group.set_attribute(DICT, 'normal', [normal.x.to_f, normal.y.to_f, normal.z.to_f])
		group.set_attribute(DICT, 'edge_pids', edges.map(&:persistent_id))
		extra.each { |k, v| group.set_attribute(DICT, k.to_s, v) }
	end

	def self.read_state(group)
		n = group.get_attribute(DICT, 'normal') || [0, 0, 1]
		{
			id: group.get_attribute(DICT, 'id'),
			outline: unflat(group.get_attribute(DICT, 'outline')),
			normal: Geom::Vector3d.new(*n),
			edge_pids: group.get_attribute(DICT, 'edge_pids') || [],
			inset: (group.get_attribute(DICT, 'inset') || @inset).to_f,
			kind: group.get_attribute(DICT, 'kind'),
			rebuilds: group.get_attribute(DICT, 'rebuilds') || 0
		}
	end

	# ------------------------------------------------------------------
	# Setup: "W4.8 Test" on the selected faces
	# ------------------------------------------------------------------

	def self.setup_selected
		model = Sketchup.active_model
		faces = model.selection.grep(Sketchup::Face)
		if faces.empty?
			log('setup', 'select one or more faces first')
			return
		end
		start(model) unless @model == model
		log('setup', "=== W4.8 Test on #{faces.length} face(s), inset #{@inset}\", mode #{@mode} ===")
		if model.active_path
			log('setup', "WARNING: editing inside #{model.active_path.map { |i| i.name.empty? ? i.definition.name : i.name }.join(' > ')}; this test is meant for the model root")
		end
		made = []
		@busy = true
		model.start_operation('W4.8 Test setup', true)
		begin
			next_id = model.get_attribute(DICT, 'next_id', 1)
			faces.each do |face|
				unless face.valid?
					log('setup', 'a selected face is no longer valid (changed by an earlier face); skipped')
					next
				end
				w = setup_face(face, next_id)
				if w
					made << w
					next_id += 1
				end
			end
			model.set_attribute(DICT, 'next_id', next_id)
			model.commit_operation
		rescue => e
			model.abort_operation
			log_error('setup', e)
			made = []
		ensure
			@busy = false
		end
		made.each { |w| register(w) }
		unless made.empty?
			model.selection.clear
			model.selection.add(made.map(&:group))
		end
		log('setup', "=== set up #{made.length} window(s): #{made.map { |w| "W#{w.id}" }.join(', ')} ===")
	end

	def self.setup_face(face, id)
		normal = face.normal
		loop_edges = face.outer_loop.edges
		verts = face.outer_loop.vertices
		corners = ccw(corner_points(verts.map(&:position)), normal)

		log('setup', "W#{id}: #{desc(face)}, #{loop_edges.length} edges, #{corners.length} corners, normal #{normal.to_a.map { |v| v.round(3) }.inspect}")
		if face.loops.length > 1
			log('setup', "W#{id}: face has #{face.loops.length - 1} inner loop(s); they are ignored")
		end

		shared = 0
		loop_edges.each_with_index do |e, i|
			others = e.faces - [face]
			cop = others.select { |f| coplanar_faces?(f, face) }
			ang = others - cop
			shared += 1 unless cop.empty?
			what = []
			what << "#{cop.length} coplanar face(s)" unless cop.empty?
			what << "#{ang.length} face(s) at an angle" unless ang.empty?
			what << 'no other face' if others.empty?
			log('setup', "W#{id}:   edge #{i + 1}: #{desc(e)}  [#{what.join(', ')}]")
		end
		kind =
			if shared == loop_edges.length then 'fully bounded'
			elsif shared == 0 then 'unbounded'
			else 'partially bounded'
			end
		log('setup', "W#{id}: #{kind} (#{shared} of #{loop_edges.length} edges shared with a coplanar face)")

		ents = face.parent.entities
		face.erase!
		lost = loop_edges.reject(&:valid?)
		log('setup', "W#{id}: face erased; #{loop_edges.length - lost.length} of #{loop_edges.length} perimeter edges remain in the wall")

		group = ents.add_group
		group.name = "W4.8 Test #{id}"
		nfaces = build_contents(group, corners, normal, @inset)
		group.set_attribute(DICT, 'id', id)
		write_state(group, corners, normal, loop_edges.select(&:valid?),
			inset: @inset, kind: kind, rebuilds: 0)
		log('setup', "W#{id}: built #{desc(group)} with #{nfaces} faces (inset #{@inset}\")")
		Window.new(id, group, loop_edges.select(&:valid?), [])
	rescue => e
		log_error("setup W#{id}", e)
		nil
	end

	# ------------------------------------------------------------------
	# Registry and observers
	# ------------------------------------------------------------------

	class EdgeWatcher < Sketchup::EntityObserver
		def initialize(wid, role)
			@wid = wid
			@role = role
		end
		def onChangeEntity(entity)
			W48Test.edge_event(@wid, @role, 'onChangeEntity', entity)
		end
		def onEraseEntity(entity)
			W48Test.edge_event(@wid, @role, 'onEraseEntity', entity)
		end
	end

	class ModelWatcher < Sketchup::ModelObserver
		def onTransactionCommit(model)
			W48Test.commit_event(model)
		end
		def onTransactionUndo(model)
			W48Test.undo_event('onTransactionUndo')
		end
		def onTransactionRedo(model)
			W48Test.undo_event('onTransactionRedo')
		end
		def onTransactionAbort(model)
			W48Test.log('model', 'onTransactionAbort')
		end
	end

	class AppWatcher < Sketchup::AppObserver
		def onNewModel(model)
			W48Test.start(model)
		end
		def onOpenModel(model)
			W48Test.start(model)
		end
	end

	def self.register(w)
		@windows[w.id] = w
		attach_watchers(w)
	end

	def self.unregister(w, why)
		detach_watchers(w)
		@windows.delete(w.id)
		log('track', "W#{w.id}: no longer tracked (#{why})")
	end

	def self.attach_watchers(w)
		return unless edges_mode?
		targets = []
		targets << [w.group, 'group'] if w.group && w.group.valid?
		w.edges.each do |e|
			next unless e.valid?
			targets << [e, 'edge']
			e.vertices.each { |v| targets << [v, 'vertex'] }
		end
		seen = {}
		targets.each do |ent, role|
			next if seen[ent.entityID]
			seen[ent.entityID] = true
			obs = EdgeWatcher.new(w.id, role)
			ent.add_observer(obs)
			w.watched << [ent, obs]
		end
		vlog('track', "W#{w.id}: watching #{w.watched.length} entities (#{w.edges.length} edges, their vertices, the group)")
	end

	def self.detach_watchers(w)
		(w.watched || []).each do |ent, obs|
			begin
				ent.remove_observer(obs) if ent.valid?
			rescue
			end
		end
		w.watched = []
	end

	def self.edge_event(wid, role, name, entity)
		what = entity.valid? ? desc(entity) : "#{role} (erased)"
		if @busy
			vlog('edges', "W#{wid} #{name} #{what}  (during our own operation, ignored)")
			return
		end
		if role == 'vertex'
			vlog('edges', "W#{wid} #{name} #{what}")
		else
			log('edges', "W#{wid} #{name} #{what}")
		end
		schedule("edges:#{role}.#{name}")
	end

	def self.commit_event(model)
		if @busy
			vlog('model', 'onTransactionCommit (our own operation, ignored)')
			return
		end
		if model_mode?
			log('model', 'onTransactionCommit')
			schedule('model:onTransactionCommit')
		else
			vlog('model', 'onTransactionCommit (mode is edges; not checking)')
		end
	end

	def self.undo_event(name)
		log('undo', "#{name}: will reload state from the groups, no rebuild")
		@undo_seen = true
		schedule("undo:#{name}")
	end

	# Several events from one operation share one check.
	def self.schedule(source)
		first = @pending.nil?
		@pending ||= Hash.new(0)
		@pending[source] += 1
		return unless first
		if @defer
			UI.start_timer(0, false) { run_pending }
		else
			run_pending
		end
	end

	def self.run_pending
		sources = @pending
		@pending = nil
		return unless sources
		summary = sources.map { |k, v| v > 1 ? "#{k} x#{v}" : k }.join(', ')
		if @undo_seen
			@undo_seen = false
			log('check', "--- after undo/redo (events: #{summary}) ---")
			resync
		else
			log('check', "--- checking #{@windows.length} window(s) (triggered by: #{summary}) ---")
			check_all(false)
		end
	rescue => e
		log_error('check', e)
	end

	def self.start(model = Sketchup.active_model)
		stop_model_watch
		@model = model
		@model_watcher = ModelWatcher.new
		model.add_observer(@model_watcher)
		unless @app_watcher
			@app_watcher = AppWatcher.new
			Sketchup.add_observer(@app_watcher)
		end
		@windows.each_value { |w| detach_watchers(w) }
		@windows = {}
		scan_model(model)
		log('start', "watching '#{model.title.empty? ? '(untitled)' : model.title}': #{@windows.length} test window(s), mode #{@mode}, inset #{@inset}\", merge_undo #{@merge_undo}, defer #{@defer}")
	end

	def self.stop_model_watch
		@model.remove_observer(@model_watcher) if @model && @model_watcher && @model.valid?
	rescue
	ensure
		@model_watcher = nil
	end

	def self.stop
		stop_model_watch
		Sketchup.remove_observer(@app_watcher) if @app_watcher
		@app_watcher = nil
		@windows.each_value { |w| detach_watchers(w) }
		@windows = {}
		@model = nil
		log('stop', 'all observers removed')
	end

	# Finds test groups in the model (after opening a file, reloading this
	# script, or undo/redo of a setup or delete).
	def self.scan_model(model)
		found = 0
		model.definitions.each do |d|
			next unless d.group?
			d.instances.each do |g|
				id = g.get_attribute(DICT, 'id')
				next unless id
				found += 1
				w = @windows[id]
				if w && w.group && w.group.valid? && w.group != g
					log('track', "W#{id}: another group has the same id (a copy?); only #{desc(w.group)} is tracked")
					next
				end
				if w
					detach_watchers(w)
					w.group = g
				else
					w = Window.new(id, g, [], [])
					@windows[id] = w
				end
				w.edges = resolve_pids(model, read_state(g)[:edge_pids])
				attach_watchers(w)
			end
		end
		found
	end

	def self.resolve_pids(model, pids)
		pids.map { |pid| model.find_entity_by_persistent_id(pid) }
			.select { |e| e.is_a?(Sketchup::Edge) && e.valid? }
	rescue => e
		log('track', "persistent id lookup failed: #{e.message}")
		[]
	end

	# ------------------------------------------------------------------
	# The check
	# ------------------------------------------------------------------

	def self.check_now
		log('check', '--- check now (manual) ---')
		check_all(false)
	end

	def self.check_all(dry_run)
		model = Sketchup.active_model
		@windows.values.each do |w|
			begin
				check_window(model, w, dry_run)
			rescue => e
				log_error("check W#{w.id}", e)
			end
		end
	end

	def self.resync
		model = Sketchup.active_model
		@windows.values.each do |w|
			unregister(w, 'its group was erased or undone') unless w.group && w.group.valid?
		end
		scan_model(model)
		log('undo', "#{@windows.length} window(s) after reload; comparing (no changes will be made)")
		check_all(true)
	end

	def self.check_window(model, w, dry_run)
		g = w.group
		unless g && g.valid?
			unregister(w, 'its group was erased')
			return
		end
		st = read_state(g)
		if st[:outline].length < 3
			log("W#{w.id}", 'FAILED: the group has no stored outline')
			return
		end
		t = g.transformation
		stored = st[:outline].map { |p| p.transform(t) }
		normal = st[:normal].transform(t).normalize
		tag = "W#{w.id}"

		# Which tracked edges are still here?
		by_pid = resolve_pids(model, st[:edge_pids])
		mem = w.edges.select(&:valid?)
		seeds = (mem + by_pid).uniq { |e| e.entityID }
		gone = st[:edge_pids] - seeds.map(&:persistent_id)
		if gone.empty?
			vlog(tag, "all #{st[:edge_pids].length} tracked edges still exist")
		else
			log(tag, "#{gone.length} of #{st[:edge_pids].length} tracked edges are gone (erased, merged or replaced): pid #{gone.join(', ')}")
		end

		if seeds.empty?
			seeds = fallback_edges(g, stored, normal)
			if seeds.empty?
				log(tag, 'FAILED: none of the outline edges are left and none were found along the old outline; keeping the group as it is')
				return
			end
			log(tag, "fallback: found #{seeds.length} edge(s) lying along the old outline: #{seeds.map(&:persistent_id).join(', ')}")
		end

		# The plane the outline lies in now.
		plane, why = current_plane(seeds, stored, normal, tag)
		unless plane
			log(tag, "FAILED: #{why}; keeping the group as it is")
			return
		end
		pn = Geom::Vector3d.new(plane[1])
		ang = pn.angle_between(normal).radians
		log(tag, "outline plane turned by #{ang.round(2)} degrees") if ang > 0.05
		moved = stored[0].distance_to_plane(plane)
		log(tag, "outline plane moved #{moved.to_l} along its normal") if moved > TOL

		result = nil
		seeds.each do |seed|
			result = trace_outline(seed, plane, tag, st[:edge_pids])
			break if result
		end
		unless result
			log(tag, 'FAILED: could not trace a closed outline from any surviving edge; keeping the group as it is')
			return
		end
		loop_edges, loop_pts = result
		corners = ccw(corner_points(loop_pts), pn)
		if corners.length < 3
			log(tag, "FAILED: traced outline has only #{corners.length} corners")
			return
		end

		old_pids = st[:edge_pids]
		new_pids = loop_edges.map(&:persistent_id)
		dropped = old_pids - new_pids
		added = loop_edges.reject { |e| old_pids.include?(e.persistent_id) }
		same_shape = same_outline?(corners, stored)
		same_edges = dropped.empty? && added.empty?
		fills = find_fills(loop_edges, corners, plane)

		if same_shape && same_edges && fills.empty?
			log(tag, "unchanged (#{corners.length} corners, #{loop_edges.length} edges)")
			w.edges = loop_edges
			return
		end

		log(tag, "edges dropped from the outline: pid #{dropped.join(', ')}") unless dropped.empty?
		added.each { |e| log(tag, "edge picked up: #{desc(e)}") }
		unless same_shape
			old_only = stored.reject { |p| corners.any? { |q| q == p } }
			new_only = corners.reject { |p| stored.any? { |q| q == p } }
			log(tag, "outline changed: #{stored.length} -> #{corners.length} corners")
			old_only.each { |p| log(tag, "  corner gone:  #{fp(p)}") }
			new_only.each { |p| log(tag, "  corner new:   #{fp(p)}") }
		end
		fills.each { |f| log(tag, "SketchUp filled the opening with #{desc(f)}#{@auto_erase_fill && !dry_run ? '; erasing it' : ''}") }

		if dry_run
			log(tag, "MISMATCH after undo/redo: geometry and stored outline differ#{same_shape ? ' (edges only)' : ''}; not rebuilding (that would wipe the redo stack). Use W48Test.check_now to refit.")
			return
		end

		apply_change(model, w, g, st, corners, pn, loop_edges, same_shape ? nil : 'refit', fills)
	end

	def self.apply_change(model, w, g, st, corners_world, normal_world, loop_edges, action, fills)
		tag = "W#{w.id}"
		name = action ? 'W4.8 Test refit' : 'W4.8 Test relink edges'
		t0 = Time.now
		@busy = true
		model.start_operation(name, true, false, @merge_undo)
		begin
			erased = 0
			if @auto_erase_fill
				fills.each { |f| if f.valid? then f.erase!; erased += 1 end }
			end
			inv = g.transformation.inverse
			local = corners_world.map { |p| p.transform(inv) }
			nl = normal_world.transform(inv).normalize
			nfaces = nil
			nfaces = build_contents(g, local, nl, st[:inset]) if action
			write_state(g, local, nl, loop_edges, rebuilds: st[:rebuilds] + (action ? 1 : 0))
			model.commit_operation
			# A change made from a timer isn't always drawn until the mouse
			# moves; ask for a redraw.
			model.active_view.invalidate
			ms = ((Time.now - t0) * 1000).round(1)
			if action
				log(tag, "REBUILT group: #{local.length} corners, #{nfaces} faces, #{ms} ms, rebuild ##{st[:rebuilds] + 1}, #{@merge_undo ? 'merged into the last undo step' : 'own undo step'}")
			else
				log(tag, "outline shape unchanged; relinked to #{loop_edges.length} edges#{erased > 0 ? ", erased #{erased} filler face(s)" : ''} (#{ms} ms)")
			end
		rescue => e
			model.abort_operation
			log_error("#{tag} #{name}", e)
		ensure
			@busy = false
		end
		detach_watchers(w)
		w.edges = loop_edges
		attach_watchers(w)
	end

	# The opening's plane from the surviving edges, or the stored plane when
	# they're all on one line. Returns [plane, nil] or [nil, why].
	def self.current_plane(seeds, stored, normal, tag)
		pts = seeds.flat_map { |e| [e.start.position, e.end.position] }.uniq { |p| p.to_a.map { |v| v.round(4) } }
		if collinear_all?(pts)
			vlog(tag, "surviving edges are on one line; using the stored plane")
			return [[stored[0], normal], nil]
		end
		abcd = Geom.fit_plane_to_points(pts)
		n = Geom::Vector3d.new(abcd[0], abcd[1], abcd[2]).normalize
		n.reverse! if n.dot(normal) < 0
		origin = pts[0].project_to_plane(abcd)
		plane = [origin, n]
		off = pts.map { |p| p.distance_to_plane(plane) }.max
		if off > TOL
			return [nil, "the surviving edges are no longer in one plane (up to #{off.to_l} off)"]
		end
		[plane, nil]
	end

	# Walks the edges in the plane, always taking the sharpest left turn, so
	# it goes round the smallest region on its left. Tries both directions
	# from seed. A clockwise loop is the outside of the opening. When both
	# are counterclockwise (an opening at a wall's edge or corner: one side
	# is the opening, the other is the rest of the wall), the one using more
	# of the tracked edges is the opening, then the smaller one.
	def self.trace_outline(seed, plane, tag, tracked = [])
		n = Geom::Vector3d.new(plane[1])
		unless edge_on_plane?(seed, plane)
			vlog(tag, "seed #{desc(seed)} is off the plane; trying another")
			return nil
		end
		best = nil
		[seed.start, seed.end].each do |sv|
			edges, pts, why = walk(seed, sv, plane, n)
			dir = sv == seed.start ? 'forward' : 'backward'
			if edges.nil?
				vlog(tag, "trace from pid #{seed.persistent_id} #{dir}: #{why}")
				next
			end
			area = signed_area(pts, n)
			hits = edges.count { |e| tracked.include?(e.persistent_id) }
			vlog(tag, "trace from pid #{seed.persistent_id} #{dir}: closed, #{edges.length} edges (#{hits} tracked), area #{(area / 144.0).round(3)} sq ft#{area > 0 ? '' : ' (clockwise: the outside, not the opening)'}")
			next unless area > 0
			if best.nil? || hits > best[3] || (hits == best[3] && area < best[2])
				best = [edges, pts, area, hits]
			end
		end
		best ? best[0, 2] : nil
	end

	def self.walk(seed, start_vertex, plane, n)
		edges = [seed]
		pts = [start_vertex.position]
		cur = seed
		v = seed.other_vertex(start_vertex)
		MAX_STEPS.times do
			return [edges, pts, nil] if v.entityID == start_vertex.entityID
			pts << v.position
			back = cur.other_vertex(v).position - v.position
			cands = v.edges.select { |e| e.entityID != cur.entityID && edge_on_plane?(e, plane) }
			return [nil, nil, "dead end at #{fp(v.position)} (no other edge in the plane)"] if cands.empty?
			nxt = cands.min_by { |e| cw_angle(back, e.other_vertex(v).position - v.position, n) }
			edges << nxt
			cur = nxt
			v = nxt.other_vertex(v)
		end
		[nil, nil, "no closed loop after #{MAX_STEPS} edges"]
	end

	# Faces in the plane that sit inside the opening: SketchUp fills a
	# closed loop when a new edge splits it.
	def self.find_fills(loop_edges, corners, plane)
		n = Geom::Vector3d.new(plane[1])
		xa = n.axes[0]
		ya = n.axes[1]
		tr = Geom::Transformation.axes(Geom::Point3d.new(plane[0]), xa, ya, n).inverse
		poly = corners.map { |p| p.transform(tr) }
		faces = loop_edges.flat_map(&:faces).uniq
		faces.select do |f|
			next false unless f.normal.parallel?(n) && on_plane?(f.vertices[0].position, plane)
			tri = f.mesh(0).polygon_points_at(1)
			c = Geom::Point3d.new(tri.map(&:x).sum / 3.0, tri.map(&:y).sum / 3.0, tri.map(&:z).sum / 3.0)
			Geom.point_in_polygon_2D(c.transform(tr), poly, false)
		end
	end

	# When every tracked edge is gone, look for edges in the group's
	# context that lie along the old outline (erased and redrawn).
	def self.fallback_edges(g, stored, normal)
		ents = g.parent.entities
		plane = [stored[0], normal]
		segs = stored.each_index.map { |i| [stored[i], stored[(i + 1) % stored.length]] }
		ents.grep(Sketchup::Edge).select do |e|
			next false unless edge_on_plane?(e, plane)
			mid = Geom.linear_combination(0.5, e.start.position, 0.5, e.end.position)
			segs.any? do |a, b|
				mid.distance_to_line([a, b - a]) <= TOL &&
					(mid - a).dot(b - a) >= 0 && (mid - b).dot(a - b) >= 0
			end
		end
	end

	# ------------------------------------------------------------------
	# Report
	# ------------------------------------------------------------------

	def self.report
		log('report', "mode #{@mode}, inset #{@inset}\", merge_undo #{@merge_undo}, defer #{@defer}, auto_erase_fill #{@auto_erase_fill}, verbose #{@verbose}")
		if @windows.empty?
			log('report', 'no test windows; right-click a face > W4.8 Test')
		end
		@windows.values.sort_by(&:id).each do |w|
			unless w.group && w.group.valid?
				log('report', "W#{w.id}: group gone")
				next
			end
			st = read_state(w.group)
			log('report', "W#{w.id}: #{desc(w.group)}, #{st[:kind]}, inset #{st[:inset]}\", #{st[:outline].length} corners, #{st[:edge_pids].length} edges, #{st[:rebuilds]} rebuild(s), watching #{w.watched.length} entities")
			t = w.group.transformation
			st[:outline].each_with_index { |p, i| log('report', "W#{w.id}:   corner #{i + 1} #{fp(p.transform(t))}") }
		end
		nil
	end

	# ------------------------------------------------------------------
	# Menus
	# ------------------------------------------------------------------

	unless file_loaded?(__FILE__)
		UI.add_context_menu_handler do |menu|
			if Sketchup.active_model.selection.grep(Sketchup::Face).any?
				menu.add_separator
				menu.add_item('W4.8 Test') { W48Test.setup_selected }
			end
		end

		sub = UI.menu('Extensions').add_submenu('W4.8 Test')
		sub.add_item('Check now') { W48Test.check_now }
		sub.add_item('Report') { W48Test.report }
		sub.add_separator
		[[:both, 'Watch: both'], [:edges, 'Watch: edge observers only'], [:model, 'Watch: commit check only']].each do |m, label|
			id = sub.add_item(label) { W48Test.mode = m }
			sub.set_validation_proc(id) { W48Test.mode == m ? MF_CHECKED : MF_UNCHECKED }
		end
		sub.add_separator
		[4.0, 6.0].each do |ins|
			id = sub.add_item("Inset #{ins.to_i}\" for new setups") { W48Test.inset = ins }
			sub.set_validation_proc(id) { W48Test.inset == ins ? MF_CHECKED : MF_UNCHECKED }
		end
		sub.add_separator
		id = sub.add_item('Refit joins the user\'s undo step') { W48Test.merge_undo = !W48Test.merge_undo }
		sub.set_validation_proc(id) { W48Test.merge_undo ? MF_CHECKED : MF_UNCHECKED }
		id = sub.add_item('Erase faces SketchUp puts in the opening') { W48Test.auto_erase_fill = !W48Test.auto_erase_fill }
		sub.set_validation_proc(id) { W48Test.auto_erase_fill ? MF_CHECKED : MF_UNCHECKED }
		id = sub.add_item('Verbose log') { W48Test.verbose = !W48Test.verbose }
		sub.set_validation_proc(id) { W48Test.verbose ? MF_CHECKED : MF_UNCHECKED }

		file_loaded(__FILE__)
	end

end # module W48Test

if Sketchup.version.to_i < 20
	W48Test.log('start', "WARNING: SketchUp #{Sketchup.version} is older than 2020; finding edges by persistent id won't work")
end
W48Test.start(Sketchup.active_model)
W48Test.log('start', 'loaded. Right-click face(s) > W4.8 Test. Extensions > W4.8 Test for options. W48Test.report lists the test windows.')
