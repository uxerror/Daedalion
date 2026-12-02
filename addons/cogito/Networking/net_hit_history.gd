extends RefCounted
## Server-only geometry and shot timing for one room binding.

const Hull := preload("net_hit_shape.gd")
const Profile := preload("net_sim_profile.gd")
const Query := preload("net_hit_query.gd")
const Clock := preload("net_room_clock.gd")
const CAP_SECONDS := 0.2
const HISTORY := 32
const MAX_CAP_SECONDS := 1.0
const PARKED := Transform3D(Basis.IDENTITY, Vector3(0, -100000, 0))

## Server setting max_rewind_ms; the ring keeps bracket frames beyond the cap.
var cap_seconds := CAP_SECONDS
var newest := -1
var _size := HISTORY
var _first_tick := -1
var _root: Node
var _world := World3D.new()
var _frames: Array[Dictionary] = []
var _static_frames: Array[Dictionary] = []
var _ticks := PackedInt64Array()
var _bodies := {}
var _bound_hulls: Dictionary[Hull, bool] = {}
var _scenery: Array[Hull] = []
var _scenery_frame := {}
var _scenery_sealed := false
var _changing: Array[Hull] = []
var _live_only := {}
var _missing_intervals: Array[Vector2i] = []
var _retired: Array[Hull] = []
## One persistent static proxy per hull. Adding and removing Jolt bodies per query leaks
## broad-phase nodes in this never-stepped space until QuadTree::AllocateNode aborts.
var _proxies := {}


static func view_time(
	now: int,
	rate: int,
	hint: float,
	rtt: float,
	queued: int,
	jitter: float,
	automatic: bool,
	last_sent: int,
	cap := CAP_SECONDS
) -> Dictionary:
	var window_start := maxf(0.0, now - rate * cap)
	# A displayed tick is old by downstream transit plus interpolation when sampled,
	# then by upstream transit and queue age when consumed: a full round trip in total.
	var expected := now - (Clock.DELAY + rtt) * rate - queued
	var reason := "accepted"
	if automatic:
		reason = "automatic"
	elif not is_finite(hint) or hint < 0:
		reason = "unstamped"
	elif hint > now:
		reason = "future"
	elif hint < window_start:
		reason = "too_old"
	elif (
		absf(hint - expected) > 1.5 + jitter * rate
		or hint > last_sent + Clock.MAX_EXTRAPOLATION * rate
	):
		reason = "implausible"
	var stamp := hint if reason == "accepted" else expected
	if stamp < window_start and reason in ["accepted", "unstamped"]:
		reason = "window"
	return {
		"tick": clampf(stamp, window_start, now),
		"reason": reason,
		"hint": hint,
		"expected": expected
	}


## Subscribe at bind/spawn. Unknown bodies stay in the conservative live obstruction query.
func bind(node: Node, profiles: Array) -> void:
	var body := node as PhysicsBody3D
	if not body:
		_watch_obstruction(node)
		return
	if _bodies.has(body):
		return
	var slots: Array[Hull] = []
	for owner_id in body.get_shape_owners():
		var owner_node := body.shape_owner_get_owner(owner_id)
		var layer := 0
		var declared := false
		for rule: Profile in profiles:
			declared = declared or owner_node in rule.blocking or owner_node in rule.hittable
			if owner_node in rule.hittable:
				layer |= rule.hit_layer
		# An incomplete declaration cannot authorize excluding the live collider.
		if not declared:
			_watch_obstruction(body)
			return
		for slot in body.shape_owner_get_shape_count(owner_id):
			var hull := Hull.new()
			hull.born = newest + 1
			hull.body = body
			hull.shape_node = owner_node
			hull.layer = layer
			hull.owner_id = owner_id
			hull.slot = slot
			hull.label = str(body.name)
			slots.append(hull)
	if _live_only.erase(body):
		body.tree_exiting.disconnect(_obstruction_removed.bind(body))
	_bodies[body] = slots
	for hull in slots:
		_bound_hulls[hull] = true
	if body is StaticBody3D and not body is AnimatableBody3D and not body.owner is CogitoNPC:
		for hull in slots:
			hull.watch_scenery()
		_scenery.append_array(slots)
	else:
		_changing.append_array(slots)
	body.tree_exiting.connect(_remove.bind(body), CONNECT_ONE_SHOT)


func _watch_obstruction(node: Node) -> void:
	if _live_only.has(node):
		return
	_live_only[node] = newest + 1
	node.tree_exiting.connect(_obstruction_removed.bind(node), CONNECT_ONE_SHOT)


func _node_added(node: Node) -> void:
	if node is PhysicsBody3D or node is CSGShape3D or node is GridMap:
		if _root.is_ancestor_of(node) and CogitoLevel.root_of(node) == _root:
			_watch_obstruction(node)


func _obstruction_removed(node: Node) -> void:
	_missing_intervals.append(Vector2i(_live_only[node], newest + 1))
	_live_only.erase(node)


func _remove(body: PhysicsBody3D) -> void:
	for hull: Hull in _bodies[body]:
		hull.removed = newest + 1
		_retired.append(hull)
		if _scenery_frame.has(hull):
			_edit_scenery()
			_scenery_frame.erase(hull)
		_scenery.erase(hull)
		_changing.erase(hull)
	_bodies.erase(body)


func _edit_scenery() -> void:
	if _scenery_sealed:
		_scenery_frame = _scenery_frame.duplicate()
		_scenery_sealed = false


func _seal_scenery() -> void:
	for i in range(_scenery.size() - 1, -1, -1):
		var hull := _scenery[i]
		if hull.scenery_unchanged():
			continue
		_edit_scenery()
		if not hull.cached:
			hull.cached = hull.capture(null)
			if hull.cached:
				_scenery_frame[hull] = hull.cached
				continue
		# Once game code changes an authored shell, keep its subsequent samples in
		# the moving table. A single animated shape must not copy the whole map.
		_scenery_frame.erase(hull)
		_scenery.remove_at(i)
		_changing.append(hull)
		hull.cached = null
	_scenery_sealed = true


func seal(tick: int, avatars: Dictionary) -> void:
	if tick <= newest:
		return
	while not _retired.is_empty() and _retired.front().removed <= tick - _size:
		var hull: Hull = _retired.pop_front()
		_bound_hulls.erase(hull)
		_free_proxy(hull)
	while not _missing_intervals.is_empty() and _missing_intervals.front().y <= tick - _size:
		_missing_intervals.pop_front()
	var frame := {}
	if not avatars.is_empty():
		_seal_scenery()
		_static_frames[tick % _size] = _scenery_frame
		for hull in _changing:
			var avatar: Variant = avatars.get(hull.body.get_meta(&"net_player_id", ""))
			var sample := hull.capture(avatar)
			if sample:
				frame[hull] = sample
	_frames[tick % _size] = frame
	_ticks[tick % _size] = tick
	newest = tick
	if avatars.is_empty():
		_static_frames[tick % _size] = {}
		_first_tick = -1
	elif _first_tick < 0:
		_first_tick = tick


func oldest() -> int:
	return maxi(_first_tick, newest - _size + 1) if _first_tick >= 0 else newest + 1


func _frame(tick: int) -> Dictionary:
	if tick < 0 or _ticks[tick % _size] != tick:
		return {}
	# Materialize the complete view only for a shot. Consecutive ticks normally
	# reference the very same map of immutable scenery samples.
	var frame := _static_frames[tick % _size].duplicate()
	frame.merge(_frames[tick % _size])
	return frame


func close() -> void:
	if is_instance_valid(_root):
		_root.get_tree().node_added.disconnect(_node_added)
	for body: PhysicsBody3D in _bodies:
		body.tree_exiting.disconnect(_remove.bind(body))
	for node: Node in _live_only:
		node.tree_exiting.disconnect(_obstruction_removed.bind(node))
	_live_only.clear()
	_missing_intervals.clear()
	_bodies.clear()
	_bound_hulls.clear()
	_scenery.clear()
	_changing.clear()
	_scenery_frame.clear()
	_root = null
	for hull: Hull in _proxies.keys():
		_free_proxy(hull)
	_frames.clear()
	_static_frames.clear()
	_ticks.fill(-1)
	_retired.clear()
	newest = -1


func _init(root: Node, cap := CAP_SECONDS) -> void:
	cap_seconds = clampf(cap, 0.0, MAX_CAP_SECONDS)
	_size = maxi(HISTORY, ceili(cap_seconds * Engine.physics_ticks_per_second) + 20)
	_root = root
	_root.get_tree().node_added.connect(_node_added)
	_frames.resize(_size)
	_static_frames.resize(_size)
	_ticks.resize(_size)
	_ticks.fill(-1)


## Query only private static RIDs. Retired objects still occlude until their last frame expires.
func trace(
	shooter: CollisionObject3D,
	start: Vector3,
	end: Vector3,
	tick: float,
	avatars: Dictionary,
	melee: bool
) -> Dictionary:
	if not _root or CogitoLevel.root_of(shooter) != _root:
		return {"outcome": "wrong_room"}
	var lower := floori(tick)
	var frame := _frame(lower)
	var upper := frame if lower == ceili(tick) else _frame(ceili(tick))
	if (
		frame.is_empty()
		or upper.is_empty()
		or newest - tick > Engine.physics_ticks_per_second * cap_seconds
	):
		return {"outcome": "missing_frame"}
	for interval in _missing_intervals:
		if lower >= interval.x and lower < interval.y:
			return {"outcome": "missing_cover"}
	for hull in _retired:
		var missing_lower := lower >= hull.born and lower < hull.removed and not frame.has(hull)
		var missing_upper := (
			ceili(tick) >= hull.born and ceili(tick) < hull.removed and not upper.has(hull)
		)
		if missing_lower or missing_upper:
			return {"outcome": "missing_cover"}
	var proxies := {}
	var exclude: Array[RID] = [shooter.get_rid()]
	var fraction := tick - lower
	for hull: Hull in _proxies:
		_park(_proxies[hull].rid)
	# Keep proxy insertion order for touching/overlapping hit shapes, including
	# geometry retired since the requested tick.
	for hull in _bound_hulls:
		var sample: Hull.Sample = frame.get(hull)
		if not sample or not sample.enabled or not hull.layer or is_same(hull.body, shooter):
			continue
		var rid := _proxy(hull, sample.shape)
		var pose := sample.at(upper.get(hull), fraction)
		PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM, pose)
		proxies[rid] = hull
	for body: PhysicsBody3D in _bodies:
		var complete: bool = not _bodies[body].is_empty()
		var count := 0
		for owner_id in body.get_shape_owners():
			count += body.shape_owner_get_shape_count(owner_id)
		for hull: Hull in _bodies[body]:
			complete = (
				complete
				and (lower < hull.born or (frame.has(hull) and upper.has(hull)))
				and is_instance_valid(hull.shape_node)
			)
		if complete and count == _bodies[body].size():
			exclude.append(body.get_rid())
	var historical := Query.first(_world.direct_space_state, start, end, [], melee)
	var live := Query.first(shooter.get_world_3d().direct_space_state, start, end, exclude, melee)
	var result := {"outcome": "miss"}
	if not live.is_empty() and (historical.is_empty() or live.distance <= historical.distance):
		result = live
		result.first_blocker = str(live.collider.name) if live.collider is Node else "world"
		# A missing history row is evidence of obstruction only.
		result.collider = null
		result.outcome = "cover"
	elif not historical.is_empty():
		var hull: Hull = proxies[historical.rid]
		var avatar: Variant
		if is_instance_valid(hull.body):
			avatar = avatars.get(hull.body.get_meta(&"net_player_id", ""))
		result = historical
		result.collider = hull.receiver(frame[hull], avatar, _root)
		result.first_blocker = hull.label
		result.outcome = "intersection" if result.collider else "retired"
	for rid: RID in proxies:
		_park(rid)
	return result


func _proxy(hull: Hull, shape: Shape3D) -> RID:
	var proxy: Dictionary = _proxies.get(hull, {})
	if proxy.is_empty():
		proxy = {"rid": PhysicsServer3D.body_create(), "shape": null}
		PhysicsServer3D.body_set_mode(proxy.rid, PhysicsServer3D.BODY_MODE_STATIC)
		_park(proxy.rid)
		PhysicsServer3D.body_set_space(proxy.rid, _world.space)
		_proxies[hull] = proxy
	if proxy.shape != shape:
		PhysicsServer3D.body_clear_shapes(proxy.rid)
		PhysicsServer3D.body_add_shape(proxy.rid, shape.get_rid())
		proxy.shape = shape
	return proxy.rid


static func _park(rid: RID) -> void:
	PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM, PARKED)


func _free_proxy(hull: Hull) -> void:
	var proxy: Dictionary = _proxies.get(hull, {})
	if not proxy.is_empty():
		PhysicsServer3D.free_rid(proxy.rid)
		_proxies.erase(hull)
