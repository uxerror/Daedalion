extends RefCounted
## Membership and private posts for one actor. Handles are scoped by the room binding.

const GripIntent := preload("net_grip_intent.gd")
const Grip := preload("net_contact_grip.gd")
const Body := preload("net_contact_body.gd")
const Space := preload("net_contact_space.gd")
const Push := preload("net_contact_push.gd")
const Profile := preload("net_sim_profile.gd")
const WIRE := Profile.CONTACT
const LIMIT := Profile.CONTACT_LIMIT
const RETAIN := Profile.CONTACT_RETAIN
const BUDGET := 24

var grip: Grip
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
	grip = null
	for key in members:
		if space.handles.has(key):
			space.handles[key].footing.predicted_tick = -2
	members.clear()
	confirmed.clear()
	last_touch.clear()
	_posts.clear()
	_encoded.clear()
	seed_requests.clear()


func start_grip(key: int, token: int, component: CogitoCarryableComponent, tick: int) -> void:
	var body := members.get(key) as Body
	if not body:
		body = _enter(space.handles[key], tick - 1, false)
		if not body:
			return
		members[key] = body
	grip = Grip.new(key, token, component)
	last_touch[key] = tick
	confirmed[key] = false
	_encoded.erase(key)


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
	if not grip and not support and direct.is_empty() and last_touch.is_empty():
		return
	var ranks := {}
	if grip and space.handles.has(grip.handle):
		ranks[grip.handle] = 1 if grip.flight else -1
	if space.handles.has(support):
		ranks.get_or_add(support, 0)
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
	if grip and not members.has(grip.handle):
		grip = null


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


func integrate(tick: int, rate: int, block: OwnerCheckpointSnapshot = null) -> void:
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
			impulse = ExternalImpulseHistory.replay(block.records, key, tick)
		if (
			not state.frozen
			and (not state.sleeping or carry != Vector3.ZERO or impulse != Vector3.ZERO)
		):
			_encoded.erase(key)
			state.grip_friction = grip and not grip.flight and grip.handle == key
			state.locked_ccd = state.grip_friction and grip.locked_contact and grip.native_ccd
			state.locked_discrete = (
				state.grip_friction and grip.locked_contact and not grip.native_ccd
			)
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
				actor.walking_speed,
				actor.player_push_force
			)
			if not state.frozen and not impulse.is_zero_approx():
				_encoded.erase(proxy.handle)
				state.sleeping = false
				state.linear += impulse / prop.mass


func sample_actor(actor: CogitoPlayerAdvanced, tick: int) -> void:
	var kernel := actor.authority_movement
	var component: Variant = actor.player_interaction_component.carrying.carried_object
	if component and component.has_meta(&"net_contact_grip"):
		grip = component.get_meta(&"net_contact_grip")
	elif grip and not grip.flight:
		grip = null
	if (
		grip
		or kernel.contacts.support_key
		or not kernel.contacts.touched.is_empty()
		or not members.is_empty()
	):
		space.prepare(tick)
		select(kernel.contacts.support_key, kernel.contacts.touched, tick, true)
		if grip and grip.release_tick != tick:
			drive_grip(
				actor,
				actor.current_command,
				kernel.grip_root,
				kernel.grip_head,
				kernel.grip_mode,
				true
			)


## Record the next Jolt drive after capturing this boundary's completed pose.
func drive_grip(
	actor: CogitoPlayerAdvanced,
	cmd: ActorCommand,
	root: Transform3D,
	head: Vector3,
	mode: int,
	authoritative: bool,
	stamina := 0.0
) -> void:
	if not grip or not is_instance_valid(grip.component) or not members.has(grip.handle):
		return
	var body := members[grip.handle]
	if grip.flight:
		grip.flight -= 1
		var prop := grip.component.get_parent() as RigidBody3D
		var impact := authoritative and prop and prop.get_contact_count() > 0
		if (
			not grip.flight
			or impact
			or body.pose.origin.distance_to(root.origin) > preload("net_bodies.gd").INTEREST
		):
			grip = null
		return
	var eye := grip.sample_eye(actor, root, head, cmd)
	if not authoritative and cmd.has_meta(GripIntent.META):
		var intent: GripIntent = cmd.get_meta(GripIntent.META)
		if intent.token == grip.token:
			if _predict_intent(actor, intent, body, eye.basis, stamina):
				grip.remember(cmd, intent)
				_encoded.erase(grip.handle)
				return
			if (
				intent.operation == GripIntent.Operation.ROTATE
				and grip.component.enable_manual_rotating
			):
				grip.remember(cmd, intent)
	var exclude: Array[RID] = [space.handles[grip.handle].rid, space.actors.rid_for(actor)]
	var dest := grip.sample_anchor(
		actor, root, head, cmd, eye, space.world.direct_space_state, exclude
	)
	body.frozen = false
	body.sleeping = false
	body.linear = grip.drive(body.pose, dest)
	_encoded.erase(grip.handle)
	grip.advance_eye(actor, mode, cmd.move != Vector2.ZERO, 1.0 / Engine.physics_ticks_per_second)
	var component := grip.component
	var stretch := dest.distance_to(body.pose.origin)
	var velocity := body.linear
	if (
		(authoritative or grip.locked_contact)
		and not grip.native_ccd
		and stretch < component.drop_distance
	):
		var proxy := space.handles[grip.handle]
		var rid: RID = component.parent_object.get_rid() if authoritative else proxy.rid
		velocity = body.limit_drive(
			rid,
			velocity,
			1.0 / Engine.physics_ticks_per_second,
			proxy.shapes[0] if grip.locked_contact else null
		)
		if grip.locked_contact:
			body.linear = velocity
	if authoritative:
		component.carry_position = dest
		if actor.is_dead or actor.is_sitting:
			component.leave()
			return
		component.parent_object.linear_velocity = velocity
	if stretch >= component.drop_distance:
		# Solo writes the last spring velocity before leaving. Replay that free step
		# on the command that crossed the limit, including while its grant is in flight.
		grip.flight = Grip.FLIGHT_TICKS
		if authoritative:
			component.leave()


func _predict_intent(
	actor: CogitoPlayerAdvanced, intent: GripIntent, body: Body, aim: Basis, stamina: float
) -> bool:
	var pic := actor.player_interaction_component
	var prop: Variant = grip.component.get_parent()
	if intent.operation == GripIntent.Operation.ROTATE:
		if grip.component.enable_manual_rotating:
			body.turn(
				space.handles[grip.handle].rid, intent.spin(aim, grip.component.rotation_speed)
			)
		return false
	var power := clampf(prop.mass * pic.throw_power_mass_multiplier, 0, pic.max_throw_power)
	var drop := intent.operation == GripIntent.Operation.DROP
	if not drop and pic.stamina_attribute and power >= pic.throw_stamina_threshold:
		if stamina < pic.throw_stamina_drain:
			if not pic.drop_when_cant_throw:
				return false
			drop = true
	if drop:
		power = clampf(prop.mass * pic.drop_power_mass_multiplier, 0, pic.max_drop_power)
	body.linear -= aim.z.normalized() * power / prop.mass
	grip.flight = Grip.FLIGHT_TICKS
	return true


func records(tick: int, with_impulses := false) -> Dictionary:
	var rows := {}
	if grip and members.has(grip.handle):
		rows[Vector2i(grip.handle, Grip.WIRE)] = {"life": grip.token, "payload": grip.encode()}
	for key in members:
		var age := clampi(tick - int(last_touch[key]), 0, RETAIN)
		if not space.handles.has(key):
			continue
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


func available(block: OwnerCheckpointSnapshot) -> bool:
	var count := 0
	for key in block.records:
		if key.y == Grip.WIRE:
			var row := block.records[key]
			if not block.records.has(Vector2i(key.x, WIRE)) or not space.handles.has(key.x):
				return false
			if row.payload.size() != Grip.SIZE:
				return false
			var index: int = row.payload.decode_u32(32) >> 1
			var source := space.handles[key.x].source
			if (
				index >= source.get_child_count()
				or not source.get_child(index) is CogitoCarryableComponent
			):
				return false
		if key.y == WIRE:
			count += 1
			var row := block.records[key]
			if row.life != 1 or not space.handles.has(key.x) or row.payload.size() != 102:
				return false
			if row.payload[101] > RETAIN or not Body.new().decode(row.payload.slice(0, 101)):
				return false
	return count <= LIMIT


func observe(block: OwnerCheckpointSnapshot) -> void:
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


func restore(block: OwnerCheckpointSnapshot) -> void:
	clear()
	for key in block.records:
		if key.y == Grip.WIRE:
			var row := block.records[key]
			var index: int = row.payload.decode_u32(32) >> 1
			grip = Grip.new(key.x, row.life, space.handles[key.x].source.get_child(index))
			grip.restore(row.payload)
			var state := MotorMotionRecord.state(block)
			grip.previous_look = Vector3(state.body_yaw, state.neck_yaw, state.head_pitch)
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


func confirm(block: OwnerCheckpointSnapshot) -> void:
	for key in block.records:
		if key.y == WIRE and members.has(key.x):
			confirmed[key.x] = true


func store(sequence: int, tick: int) -> void:
	_posts[sequence] = records(tick)
	if _posts.size() > 128:
		_posts.erase(_posts.keys()[0])


func matches(block: OwnerCheckpointSnapshot) -> bool:
	var posts: Dictionary = _posts.get(block.ack, {})
	var count := 0
	for key in block.records:
		if key.y == Grip.WIRE:
			count += 1
			if posts.get(key) != block.records[key]:
				return false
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
			(
				rotation.angle_to(b.pose.basis.orthonormalized().get_rotation_quaternion())
				> deg_to_rad(1)
			)
			or a.ground != b.ground
			or a.attachment.distance_to(b.attachment) > 0.01
			or a.frozen != b.frozen
			or a.sleeping != b.sleeping
			or a.angular.distance_to(b.angular) > 0.1
		):
			return false
	return count == posts.size()
