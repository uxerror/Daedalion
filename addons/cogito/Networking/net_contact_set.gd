extends RefCounted
## Membership and private posts for one actor. Handles are scoped by the room binding.

const Body := preload("net_contact_body.gd")
const Space := preload("net_contact_space.gd")
const Push := preload("net_contact_push.gd")
const Profile := preload("net_sim_profile.gd")
const WIRE := Profile.CONTACT
const LIMIT := Profile.CONTACT_LIMIT
const RETAIN := Profile.CONTACT_RETAIN
const BUDGET := 24

var space: Space
var members: Dictionary[int, Body] = {}
var confirmed := {}
var last_touch := {}
var generation := 0
var overflow := 0
var missing_seeds := 0
var proxy_age := 0
var history_loss := 0
var replays := 0
var seed_requests := {}
var _posts := {}
var _encoded: Dictionary[int, PackedByteArray] = {}
var _overlap := PhysicsShapeQueryParameters3D.new()
var _ground := PhysicsTestMotionParameters3D.new()
var _hit := PhysicsTestMotionResult3D.new()


func _init(room_space: Space) -> void:
	space = room_space
	_overlap.margin = 0.005
	_ground.motion = Vector3.DOWN * 0.012
	_ground.margin = 0.001


func clear() -> void:
	for key in members:
		if space.handles.has(key):
			space.handles[key].footing.predicted_tick = -2
	members.clear()
	confirmed.clear()
	last_touch.clear()
	_posts.clear()
	_encoded.clear()
	seed_requests.clear()


func _neighbours(proxy: Space.Proxy, ranks: Dictionary) -> void:
	_overlap.collision_mask = proxy.mask
	_overlap.exclude = [proxy.rid]
	for index in proxy.shapes.size():
		_overlap.shape = proxy.shapes[index]
		_overlap.transform = proxy.pose * PhysicsServer3D.body_get_shape_transform(proxy.rid, index)
		for hit in space.world.direct_space_state.intersect_shape(_overlap, 64):
			var other := space.by_rid.get(hit.rid) as Space.Proxy
			if other and other.handle:
				ranks.get_or_add(other.handle, 2)


func select(support: int, direct: Dictionary, tick: int, authoritative: bool) -> void:
	if not support and direct.is_empty() and last_touch.is_empty():
		return
	var ranks := {}
	if space.handles.has(support):
		ranks[support] = 0
	for node in direct:
		var proxy := space.proxies.get(node) as Space.Proxy
		if proxy and proxy.handle:
			ranks.get_or_add(proxy.handle, 1)
	for key: int in ranks.keys():
		_neighbours(space.handles[key], ranks)
	for key: int in ranks:
		last_touch[key] = tick
	for key in members:
		if space.handles.has(key) and tick - int(last_touch[key]) <= RETAIN:
			ranks.get_or_add(key, 3)
	var order := ranks.keys()
	order.sort_custom(
		func(a: int, b: int) -> bool: return Vector2i(ranks[a], a) < Vector2i(ranks[b], b)
	)
	overflow += maxi(0, order.size() - LIMIT)
	order.resize(mini(order.size(), LIMIT))
	for key: int in last_touch.keys():
		if key not in order:
			last_touch.erase(key)
			confirmed.erase(key)
			_encoded.erase(key)
			if members.erase(key):
				generation += 1
				if space.handles.has(key):
					space.handles[key].footing.predicted_tick = -2
	for key: int in order:
		var proxy := space.handles[key]
		if not members.has(key):
			var added := _enter(proxy, tick, authoritative)
			if not added:
				continue
			members[key] = added
			confirmed[key] = authoritative
			generation += 1
		if authoritative:
			if proxy.impulses and proxy.impulses.at(tick) != Vector3.ZERO:
				generation += 1
			_encoded.erase(key)
			members[key].capture(proxy.source)
			_ground_contact(members[key], proxy, tick)


func _enter(proxy: Space.Proxy, tick: int, authoritative: bool) -> Body:
	var state := Body.new()
	if authoritative:
		return state
	var row := proxy.sample_at(tick)
	if row.is_empty():
		missing_seeds += 1
		seed_requests[proxy.handle] = true
		return null
	var age := tick - int(row.tick)
	proxy_age = maxi(proxy_age, age)
	if age > BUDGET and not row.rest:
		history_loss += 1
		seed_requests[proxy.handle] = true
		return null
	state.pose = row.pose
	state.linear = row.linear
	state.angular = row.angular
	state.frozen = row.get("frozen", false)
	state.sleeping = row.rest and not state.frozen
	if not state.sleeping and not state.frozen:
		for stamp in range(int(row.tick) + 1, tick + 1):
			space.prepare(stamp)
			state.advance(space, proxy, 1.0 / Engine.physics_ticks_per_second)
		space.prepare(tick)
		# Reinstall this owner's posts after sampling a provisional body's history.
		for key in members:
			space.place(space.handles[key], members[key].pose)
	space.place(proxy, state.pose)
	_ground_contact(state, proxy, tick)
	return state


func _ground_contact(state: Body, proxy: Space.Proxy, tick: int) -> void:
	_ground.from = state.pose
	state.ground = 0
	state.attachment = Vector3.ZERO
	if (
		PhysicsServer3D.body_test_motion(proxy.rid, _ground, _hit)
		and _hit.get_collision_normal().y > 0.5
	):
		state.normal = _hit.get_collision_normal()
		var floor_proxy := space.by_rid.get(_hit.get_collider_rid()) as Space.Proxy
		if floor_proxy:
			var floor_motion := floor_proxy.footing if floor_proxy.footing else floor_proxy.provider
			if floor_motion:
				state.ground = floor_motion.key
				state.attachment = (
					floor_motion.world_pose(tick).affine_inverse() * _hit.get_collision_point()
				)


func integrate(tick: int, rate: int, block: NetOwnerState = null) -> void:
	if members.is_empty():
		return
	var order := members.keys()
	order.sort_custom(
		func(a: int, b: int) -> bool:
			var ay := members[a].pose.origin.y
			var by := members[b].pose.origin.y
			return a < b if ay == by else ay < by
	)
	for key: int in order:
		if space.handles.has(key):
			space.place(space.handles[key], members[key].pose)
	for key: int in order:
		var proxy := space.handles.get(key) as Space.Proxy
		if not proxy:
			continue
		var state := members[key]
		var support: RefCounted = (
			Space.Support.resolve(proxy.footing.world, state.ground) if state.ground else null
		)
		var carry := Vector3.ZERO
		if support:
			carry = support.displacement(tick, state.attachment)
		var previous := state.pose
		var impulse := Vector3.ZERO
		if block and not block.records.is_empty():
			impulse = NetOwnerState.Impulses.replay(block.records, key, tick)
		if (
			not state.frozen
			and (not state.sleeping or carry != Vector3.ZERO or impulse != Vector3.ZERO)
		):
			_encoded.erase(key)
			state.advance(space, proxy, 1.0 / rate, impulse, carry)
		proxy.footing.previous = previous
		proxy.footing.predicted = state.pose
		proxy.footing.predicted_tick = tick
		if not state.frozen and not state.sleeping:
			_ground_contact(state, proxy, tick)


func push(walls: Dictionary, request: Vector3, actor: CogitoPlayerAdvanced) -> void:
	for prop: RigidBody3D in walls:
		var proxy := space.proxies.get(prop) as Space.Proxy
		if proxy and members.has(proxy.handle):
			var state := members[proxy.handle]
			var impulse := Push.impulse(
				walls[prop],
				request,
				state.linear,
				prop.mass,
				actor.WALKING_SPEED,
				actor.PLAYER_PUSH_FORCE
			)
			if not state.frozen and not impulse.is_zero_approx():
				_encoded.erase(proxy.handle)
				state.sleeping = false
				state.linear += impulse / prop.mass


func records(tick: int, with_impulses := false) -> Dictionary:
	var rows := {}
	for key in members:
		var age := clampi(tick - int(last_touch[key]), 0, RETAIN)
		var payload: PackedByteArray = _encoded.get(key, PackedByteArray())
		if payload.is_empty():
			payload = members[key].encode()
			payload.append(age)
			_encoded[key] = payload
		elif payload[101] != age:
			payload = payload.duplicate()
			payload[101] = age
			_encoded[key] = payload
		if with_impulses and space.handles[key].impulses:
			space.handles[key].impulses.record(rows, key, 1)
		rows[Vector2i(key, WIRE)] = {"life": 1, "payload": payload}
	return rows


func available(block: NetOwnerState) -> bool:
	var count := 0
	for key in block.records:
		if key.y == WIRE:
			count += 1
			var row := block.records[key]
			if row.life != 1 or not space.handles.has(key.x) or row.payload.size() != 102:
				return false
			if row.payload[101] > RETAIN or not Body.new().decode(row.payload.slice(0, 101)):
				return false
	return count <= LIMIT


func observe(block: NetOwnerState) -> void:
	for key in block.records:
		if key.y == WIRE:
			var body := Body.new()
			body.decode(block.records[key].payload.slice(0, 101))
			space.observe(
				space.handles[key.x].source,
				block.tick,
				body.pose,
				body.linear,
				body.angular,
				body.sleeping or body.frozen,
				false,
				body.frozen
			)


func restore(block: NetOwnerState) -> void:
	clear()
	for key in block.records:
		if key.y == WIRE:
			var data: PackedByteArray = block.records[key].payload
			var body := Body.new()
			body.decode(data.slice(0, 101))
			_encoded[key.x] = data
			members[key.x] = body
			confirmed[key.x] = true
			last_touch[key.x] = block.tick - data[101]
			var proxy := space.handles[key.x]
			proxy.footing.predicted = body.pose
			proxy.footing.previous = body.pose
			proxy.footing.predicted_tick = block.tick
			space.place(proxy, body.pose)
	store(block.ack, block.tick)


func confirm(block: NetOwnerState) -> void:
	for key in block.records:
		if key.y == WIRE and members.has(key.x):
			confirmed[key.x] = true


func store(sequence: int, tick: int) -> void:
	_posts[sequence] = records(tick)
	if _posts.size() > 128:
		_posts.erase(_posts.keys()[0])


func matches(block: NetOwnerState) -> bool:
	var posts: Dictionary = _posts.get(block.ack, {})
	var count := 0
	for key in block.records:
		if key.y != WIRE:
			continue
		count += 1
		if not posts.has(key):
			return false
		var predicted: PackedByteArray = posts[key].payload
		var actual: PackedByteArray = block.records[key].payload
		if predicted[101] != actual[101]:
			return false
		if predicted == actual:
			continue
		var a := Body.new()
		var b := Body.new()
		a.decode(predicted.slice(0, 101))
		b.decode(actual.slice(0, 101))
		if a.pose.origin.distance_to(b.pose.origin) > 0.02 or a.linear.distance_to(b.linear) > 0.1:
			return false
		var rotation := a.pose.basis.orthonormalized().get_rotation_quaternion()
		if (
			rotation.angle_to(b.pose.basis.orthonormalized().get_rotation_quaternion())
			> deg_to_rad(1)
		):
			return false
		if (
			a.ground != b.ground
			or a.attachment.distance_to(b.attachment) > 0.01
			or a.frozen != b.frozen
			or a.sleeping != b.sleeping
			or a.angular.distance_to(b.angular) > 0.1
		):
			return false
	return count == posts.size()
