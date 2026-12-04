class_name MotorCollisionSolver
extends RefCounted
## One room's query geometry. Every sweep specifies its starting transform. The two
## layer-zero query bodies supply the prefab shapes to Jolt without moving a gameplay body.

const Support := preload("../Networking/net_support_motion.gd")
const ContactSet := preload("../Networking/net_contact_set.gd")
const ContactSpace := preload("../Networking/net_contact_space.gd")
const MODE := MotorState.Mode

var boundary_collider_id := 0
var contact_set: ContactSet
var query: ContactSpace
var query_tick := -1
var _viewport: SubViewport
var _space: PhysicsDirectSpaceState3D
var _actor: CogitoPlayerAdvanced
var _areas := PhysicsShapeQueryParameters3D.new()
var _head := PhysicsShapeQueryParameters3D.new()
var _standing: RID
var _crouching: RID
var _clearance := PhysicsShapeQueryParameters3D.new()
var _cast_offset: Transform3D
var _cast_motion: Vector3
var _params := PhysicsTestMotionParameters3D.new()
var _hit := PhysicsTestMotionResult3D.new()
var _mask: int
var _margin: float
var _snap: float
var _floor_cos: float
var _slides: int
var _ledge: ShapeCast3D
var _ledge_local: Transform3D
var _live_cast: bool
var _ledge_bodies := {}
var _exclusions: Array[RID] = []
var _carry_exclusions: Array[RID] = []
var _climb_body: PhysicsBody3D
var _climb_motion: Support
var _lip_delta := Vector3.ZERO


class Volumes:
	var observation := LedgeClimbObservation.new()
	var ledge: LedgeClimbObservation
	var ledge_key: int
	var lost_ledge := false
	var world_from_room: Transform3D
	var ladder_key: int
	var outward: Vector3
	var ladder_bounds: AABB
	var water_bounds: AABB
	var surface_height: float
	var in_water := false
	var submerged := false
	var depth := 0.0


class Contact:
	var pose: Transform3D
	var velocity: Vector3
	var floor_normal := Vector3.ZERO
	var wall_normal := Vector3.ZERO
	var ceiling := false
	var support_key := 0
	var support_local := Vector3.ZERO
	var support_velocity := Vector3.ZERO
	var floor_support: Support
	var carried := Vector3.ZERO
	var tick := -1
	var dynamic_floor := false
	var touched: Dictionary[RigidBody3D, Vector3] = {}
	var walls: Dictionary[RigidBody3D, Vector3] = {}
	var pushed_body: RigidBody3D
	var push_normal := Vector3.ZERO
	var legacy := false
	var stair := Vector3.ZERO
	var stair_normal := Vector3.ZERO
	var step_up := false

	func attach(motion: Support, point: Vector3, dt: float) -> void:
		support_key = 0
		support_local = Vector3.ZERO
		support_velocity = Vector3.ZERO
		if motion:
			var world: Node = motion.world
			support_key = motion.key
			var at: int = world.support_tick if tick < 0 else tick
			support_local = motion.world_pose(at).affine_inverse() * point
			support_velocity = motion.displacement(at, support_local) / dt


## A replica with collisions disabled can supply the original movement mask explicitly.
func _init(actor: CogitoPlayerAdvanced, authored_mask := -1, live_cast := false) -> void:
	_actor = actor
	_live_cast = live_cast
	var authored := actor.ledge_climbing_shapecast
	_ledge_local = authored.transform
	_ledge_local.origin = actor.ledge_climbing_shapecast_initial_position
	if live_cast:
		_ledge = authored
	else:
		_ledge = ShapeCast3D.new()
		_ledge.enabled = false
		_ledge.top_level = true
		_ledge.shape = authored.shape
		_ledge.margin = authored.margin
		_ledge.collision_mask = authored.collision_mask
		_ledge.max_results = authored.max_results
		actor.add_child(_ledge)
	_areas.collide_with_bodies = false
	_areas.collide_with_areas = true
	_areas.collision_mask = (
		CogitoPhysics.CollisionMask.ENVIRONMENT | CogitoPhysics.CollisionMask.WATER
	)
	_head.collide_with_bodies = false
	_head.collide_with_areas = true
	_head.shape = actor.swimming_head_shapecast.shape
	_head.collision_mask = actor.swimming_head_shapecast.collision_mask
	_head.margin = actor.swimming_head_shapecast.margin
	var world := actor.get_world_3d()
	_space = world.direct_space_state
	_mask = actor.initial_collision_mask if authored_mask < 0 else authored_mask
	_standing = _body(world.space, actor.standing_collision_shape)
	_crouching = _body(world.space, actor.crouching_collision_shape)
	var cast := actor.crouch_shapecast
	_clearance.shape = cast.shape
	_clearance.margin = cast.margin
	_clearance.collision_mask = cast.collision_mask
	_cast_offset = cast.transform
	_cast_motion = cast.target_position
	_margin = actor.safe_margin
	_snap = actor.floor_snap_length
	_floor_cos = cos(actor.floor_max_angle + 0.00001)
	_slides = actor.max_slides
	var excluded: Array[RID] = [actor.get_rid()]
	set_exclusions(excluded)


func use_query_space(private_space: ContactSpace) -> void:
	query = private_space
	_viewport = SubViewport.new()
	_viewport.world_3d = query.world
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_actor.add_child(_viewport)
	_ledge.reparent(_viewport, false)
	_space = query.world.direct_space_state
	PhysicsServer3D.body_set_space(_standing, query.world.space)
	PhysicsServer3D.body_set_space(_crouching, query.world.space)
	_exclusions.clear()


## Release RIDs while the room is still in the tree (including engine shutdown).
func close() -> void:
	if _viewport:
		_viewport.free()
	elif not _live_cast:
		_ledge.free()
	PhysicsServer3D.free_rid(_standing)
	PhysicsServer3D.free_rid(_crouching)


func _body(space: RID, collider: CollisionShape3D) -> RID:
	var rid := PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(rid, PhysicsServer3D.BODY_MODE_KINEMATIC)
	PhysicsServer3D.body_set_collision_layer(rid, 0)
	PhysicsServer3D.body_set_collision_mask(rid, 0)
	PhysicsServer3D.body_add_shape(rid, collider.shape.get_rid(), collider.transform)
	PhysicsServer3D.body_set_space(rid, space)
	return rid


func set_exclusions(bodies: Array[RID]) -> void:
	if query:
		var mapped: Array[RID] = []
		for rid in bodies:
			var proxy := query.proxy_rid(rid)
			if proxy.is_valid():
				mapped.append(proxy)
		bodies = mapped
	if _exclusions == bodies:
		return
	_exclusions.assign(bodies)
	_ledge.clear_exceptions()
	for rid in bodies:
		_ledge.add_exception_rid(rid)
	_params.exclude_bodies = bodies
	_clearance.exclude = bodies
	_areas.exclude = bodies
	_head.exclude = bodies


func prepare_support(s: MotorState, tick := -1, block: OwnerCheckpointSnapshot = null) -> bool:
	var api := _actor.player_interaction_component.network_interactions
	if not api:
		return s.support_key == 0
	var world: Node = api.world
	if tick >= 0:
		if query:
			query_tick = tick
			query.prepare(tick)
			if contact_set:
				contact_set.integrate(tick, Engine.physics_ticks_per_second, block)
		else:
			world.drive_supports(tick)
	if s.support_key == 0:
		return true
	var motion: Support = Support.resolve(world, s.support_key)
	if not motion or not motion.available:
		if s.mode == MODE.LEDGE_CLIMBING:
			s.support_key = 0
			return true
		return false
	if s.mode == MODE.LEDGE_CLIMBING:
		var target := (
			motion.world_pose(query_tick if query else world.support_tick) * s.support_local
		)
		var parent := _actor.get_parent_node_3d()
		s.ledge_target = parent.to_local(target) if parent and not _actor.top_level else target
	return true


## Seed a new pose after a teleport or check the support on leaving legacy.
func support(pose: Transform3D, standing: bool) -> Contact:
	_climb_body = null
	var result := Contact.new()
	result.pose = pose
	boundary_collider_id = 0
	var body := _standing if standing else _crouching
	PhysicsServer3D.body_set_collision_mask(body, _mask)
	_params.margin = _margin
	# Authored teleports can place the hull inside several faces. Advanced owns
	# penetration recovery until this origin admits an ordinary support query.
	if _sweep(body, pose, Vector3.ZERO, true):
		result.legacy = _hit.get_collision_depth() > 2.0 * _margin
		if result.legacy:
			boundary_collider_id = _hit.get_collider_id()
	if _sweep(body, pose, Vector3.DOWN * maxf(_snap, _margin), true):
		var normal := _hit.get_collision_normal()
		if normal.y >= _floor_cos:
			result.floor_normal = normal
			result.dynamic_floor = _dynamic_contact(true)
			result.legacy = result.legacy or result.dynamic_floor
			result.floor_support = _floor_provider(_hit.get_collider(), _hit.get_collider_shape())
	PhysicsServer3D.body_set_collision_mask(body, 0)
	return result


## Only the simulation hull and head enter these queries, including during replay.
func volumes(
	pose: Transform3D, s: MotorState, cmd: ActorCommand = null, result: Volumes = null
) -> Volumes:
	if not result:
		result = Volumes.new()
	result.ledge = null
	result.ledge_key = 0
	result.lost_ledge = false
	result.ladder_key = 0
	result.outward = Vector3.ZERO
	result.ladder_bounds = AABB()
	result.water_bounds = AABB()
	result.surface_height = 0.0
	result.in_water = false
	result.depth = 0.0
	var hull := (
		_actor.standing_collision_shape if s.standing_shape else _actor.crouching_collision_shape
	)
	_areas.shape = hull.shape
	_areas.transform = pose * hull.transform
	var room_from_world := s.transform * pose.affine_inverse()
	result.world_from_room = pose * s.transform.affine_inverse()
	_observe_ledge(result, pose, s, cmd)
	var neck := _actor.neck.position
	var head_at := (
		pose.origin + s.body_basis * (neck + Basis(Vector3.UP, s.neck_yaw) * s.head_position)
	)
	_head.transform = Transform3D(_actor.swimming_head_shapecast.global_basis, head_at)
	result.submerged = not _space.intersect_shape(_head, 1).is_empty()
	for hit: Dictionary in _space.intersect_shape(_areas):
		var area := hit.collider as Area3D
		if area is Ladder or area is WaterArea:
			var shape := (
				area.shape_owner_get_owner(area.shape_find_owner(hit.shape)) as CollisionShape3D
			)
			if area is Ladder:
				var key := String(_actor.get_parent().get_path_to(shape)).hash()
				if result.ladder_key == 0 or key < result.ladder_key:
					result.ladder_key = key
					result.outward = area.outward(shape)
					result.ladder_bounds = _room_bounds(shape, room_from_world)
			else:
				var surface := head_at
				surface.y = area.surface_y(shape)
				var depth := surface.y - head_at.y
				if not result.in_water or depth > result.depth:
					result.depth = depth
					result.water_bounds = _room_bounds(shape, room_from_world)
					result.surface_height = (room_from_world * surface).y
				result.in_water = true
	return result


func _observe_ledge(v: Volumes, pose: Transform3D, s: MotorState, cmd: ActorCommand) -> void:
	_climb_body = null
	_climb_motion = null
	_lip_delta = Vector3.ZERO
	if s.mode == MODE.LEDGE_CLIMBING:
		if s.ledge_key != 0:
			_climb_body = _resolve_ledge(s.ledge_key)
			v.lost_ledge = not is_instance_valid(_climb_body)
			if not v.lost_ledge:
				if s.support_key:
					var world: Node = _actor.player_interaction_component.network_interactions.world
					_climb_motion = Support.resolve(world, s.support_key)
				else:
					var target := _ledge_frame() * s.support_local
					_lip_delta = target - v.world_from_room * s.ledge_target
					s.ledge_target = v.world_from_room.affine_inverse() * target
		return
	if not cmd or not cmd.is_held(LegacyActorInput.wire(&"movement_jump")) or s.posture_locked:
		return
	var swim := s.mode == MODE.SWIMMING
	var takeoff := s.on_floor and s.mode in [MODE.IDLE, MODE.WALKING, MODE.SPRINTING]
	if not swim and (not _actor.can_climb_ledge or (s.mode != MODE.JUMPING and not takeoff)):
		return
	if not swim and s.posture == MotorState.Posture.CROUCHING:
		return
	var forward := -s.body_basis.z
	if MotorStepRule.heading(s.body_basis, cmd.move).dot(forward) < 0.5:
		return
	_ledge.global_transform = pose * _ledge_local
	var observation := v.observation
	if _actor.probe_ledge(_ledge, _ledge.position, forward, swim, false, observation):
		v.ledge = observation
		_climb_body = observation.collider
		if _climb_body:
			v.ledge_key = String(_actor.get_parent().get_path_to(_climb_body)).hash()
			_ledge_bodies[v.ledge_key] = _climb_body
			_climb_motion = _floor_provider(_climb_body, observation.shape_index)


func _ledge_frame() -> Transform3D:
	if query and query.proxies.has(_climb_body):
		return query.proxies[_climb_body].pose
	return query.actors.frame(_climb_body) if query else _climb_body.global_transform


## A newly bound owner can first see a climb halfway up the wall.
func _resolve_ledge(key: int) -> PhysicsBody3D:
	if is_instance_valid(_ledge_bodies.get(key)):
		return _ledge_bodies[key]
	var root := _actor.get_parent()
	for node in root.find_children("*", "PhysicsBody3D", true, false):
		if String(root.get_path_to(node)).hash() == key:
			_ledge_bodies[key] = node
			return node
	return null


func _room_bounds(hull: CollisionShape3D, room_from_world: Transform3D) -> AABB:
	var box := hull.shape as BoxShape3D
	var local_bounds := (
		AABB(-box.size * 0.5, box.size) if box else hull.shape.get_debug_mesh().get_aabb()
	)
	return room_from_world * hull.global_transform * local_bounds


func blocked(pose: Transform3D) -> bool:
	_clearance.transform = pose * _cast_offset
	_clearance.motion = Vector3.ZERO
	if not _space.intersect_shape(_clearance, 1).is_empty():
		return true
	_clearance.motion = _clearance.transform.basis * _cast_motion
	return _space.cast_motion(_clearance)[0] < 1.0


func _sweep(body: RID, pose: Transform3D, motion: Vector3, recovery := false) -> bool:
	_params.from = pose
	_params.motion = motion
	_params.recovery_as_collision = recovery
	return PhysicsServer3D.body_test_motion(body, _params, _hit)


## Trial at the raised (or original, for descent) height, then slide along a wall
## before the downward probe. The caller keeps the actual horizontal travel for solve().
func _step_probe(
	body: RID,
	pose: Transform3D,
	forward: Vector3,
	height: Vector3,
	up: bool,
	profile: LegacyLocomotionSettings,
	result: Contact
) -> bool:
	if up:
		if _sweep(body, pose, height) and _hit.get_collision_normal().y < 0:
			return false
		pose.origin += height
	if _sweep(body, pose, forward, not up):
		var wall := _hit.get_collision_normal()
		if not up and not is_zero_approx(wall.y):
			return false
		pose.origin += wall * profile.wall_margin
		forward = forward.slide(wall)
		if _sweep(body, pose, forward, not up):
			return false
	pose.origin += forward
	if not _sweep(body, pose, -height, not up):
		return false
	var normal := _hit.get_collision_normal()
	var hull := (
		_actor.standing_collision_shape if body == _standing else _actor.crouching_collision_shape
	)
	# A moving loose prop has no stable tread for a speculative stair.
	var tread := _hit.get_collider() as RigidBody3D
	var top := Vector3.INF
	var top_up := Vector3.UP
	if query and _hit.get_collider() and _hit.get_collider().has_meta(&"cogito_walkable_box_top"):
		var proxy := query.by_rid.get(_hit.get_collider_rid()) as ContactSpace.Proxy
		var index := _hit.get_collider_shape()
		if proxy and proxy.shapes[index] is BoxShape3D:
			var frame := proxy.pose * PhysicsServer3D.body_get_shape_transform(proxy.rid, index)
			top = frame * (Vector3.UP * (proxy.shapes[index] as BoxShape3D).size.y * 0.5)
			top_up = frame.basis.y.normalized()
	var rise := contact_rise(
		_hit,
		hull,
		pose.origin.y - height.y,
		height.y,
		profile.step_max_slope_degree,
		forward.y > 0,
		top,
		top_up
	)
	if not up:
		rise = StairStepRule.descent(
			normal, _hit.get_travel(), profile.step_down_margin, profile.step_max_slope_degree
		)
	if is_nan(rise) or (tread and not tread.has_meta(&"cogito_contact") and _moving_rigid(tread)):
		return false
	result.legacy = result.legacy or _dynamic_contact()
	result.stair = Vector3.UP * rise
	result.stair_normal = normal
	result.step_up = up
	return true


func _floor_provider(node: Object, index: int) -> Support:
	if node is RigidBody3D and node.has_meta(&"cogito_contact"):
		return node.get_meta(&"cogito_contact")
	return Support.for_contact(node, index)


func _dynamic_contact(floor_hit := false) -> bool:
	var object := _hit.get_collider()
	var dynamic := false
	if Support.for_contact(object) or (object and object.has_meta(&"cogito_actor_profile")):
		return false
	if is_instance_valid(_climb_body) and object == _climb_body:
		return false
	if object is RigidBody3D:
		dynamic = floor_hit and not object.has_meta(&"cogito_contact") and not object.freeze
	elif object is StaticBody3D:
		dynamic = (
			object is AnimatableBody3D
			or object.constant_linear_velocity != Vector3.ZERO
			or object.constant_angular_velocity != Vector3.ZERO
		)
	else:
		dynamic = object is PhysicsBody3D
	if dynamic:
		boundary_collider_id = object.get_instance_id()
	return dynamic


func _moving_rigid(body: RigidBody3D) -> bool:
	if body.has_meta(&"cogito_replica_moving"):
		return body.get_meta(&"cogito_replica_moving")
	return (
		not body.freeze
		and (
			body.linear_velocity.length_squared() > 0.0001
			or body.angular_velocity.length_squared() > 0.0001
		)
	)


func _stairs(
	body: RID, state: MotorState, profile: LegacyLocomotionSettings, dt: float, result: Contact
) -> void:
	var air := state.is_jumping_started or not state.on_floor
	var height := StairStepRule.search_height(
		air,
		state.air_steps_enabled,
		profile.step_height_default,
		profile.step_height_in_air_default
	)
	var forward := state.main_velocity * dt
	if state.main_velocity.y >= 0:
		for i in profile.step_check_count:
			var candidate := StairStepRule.candidate(height, i, profile.step_check_count)
			if _step_probe(body, result.pose, forward, candidate, true, profile, result):
				if air and not state.air_steps_enabled:
					result.stair = Vector3.ZERO
				return
	if state.on_floor and not state.is_jumping_started:
		_step_probe(body, result.pose, forward, height, false, profile, result)


func _carry(body: RID, s: MotorState, result: Contact) -> void:
	var delta := Vector3.ZERO
	var collider: PhysicsBody3D
	if s.support_key:
		var world: Node = _actor.player_interaction_component.network_interactions.world
		var motion: Support = Support.resolve(world, s.support_key)
		if motion:
			delta = motion.displacement(
				query_tick if query else world.support_tick, s.support_local
			)
			collider = motion.body
	elif s.mode == MODE.LEDGE_CLIMBING and is_instance_valid(_climb_body):
		delta = _lip_delta
		collider = _climb_body
	if delta != Vector3.ZERO:
		_carry_exclusions.assign(_exclusions)
		var rid := collider.get_rid()
		if query:
			rid = query.proxy_rid(rid)
			if not rid.is_valid():
				rid = query.actors.rid_for(collider)
		if rid.is_valid():
			_carry_exclusions.append(rid)
		_params.exclude_bodies = _carry_exclusions
		_params.margin = _margin
		if _sweep(body, result.pose, delta):
			result.legacy = _dynamic_contact()
		result.carried = _hit.get_travel()
		result.pose.origin += result.carried
		_params.exclude_bodies = _exclusions


func _attachment(s: MotorState, result: Contact, dt: float) -> void:
	var motion := result.floor_support
	if motion and (motion.body.collision_layer & _actor.platform_floor_layers) == 0:
		motion = null
		result.floor_support = null
	var point := result.pose.origin
	if s.mode == MODE.LEDGE_CLIMBING:
		motion = _climb_motion
		var parent := _actor.get_parent_node_3d()
		point = (
			parent.to_global(s.ledge_target) if parent and not _actor.top_level else s.ledge_target
		)
	result.attach(motion, point, dt)
	if s.mode == MODE.LEDGE_CLIMBING and not motion and is_instance_valid(_climb_body):
		result.support_local = _ledge_frame().affine_inverse() * point


## state.on_floor describes the previous solve. No CharacterBody contact cache is read.
func solve(
	origin: Transform3D,
	state: MotorState,
	profile: LegacyLocomotionSettings,
	dt: float,
	result: Contact = null
) -> Contact:
	if state.mode != MODE.LEDGE_CLIMBING:
		_climb_body = null
	if not result:
		result = Contact.new()
	result.floor_normal = Vector3.ZERO
	result.wall_normal = Vector3.ZERO
	result.ceiling = false
	result.floor_support = null
	result.carried = Vector3.ZERO
	result.dynamic_floor = false
	result.touched.clear()
	result.walls.clear()
	result.pushed_body = null
	result.legacy = false
	result.stair = Vector3.ZERO
	result.stair_normal = Vector3.ZERO
	result.step_up = false
	result.tick = query_tick
	result.pose = origin
	boundary_collider_id = 0
	result.velocity = state.requested_velocity
	var body := _standing if state.standing_shape else _crouching
	# Only a synchronous query sees the authored mask. A room physics step sees
	# two layer-zero, mask-zero bodies and cannot collide with them at world zero.
	PhysicsServer3D.body_set_collision_mask(body, _mask)
	_carry(body, state, result)
	_params.margin = 0.001  # PhysicsTestMotionParameters3D default used for Advanced's steps.
	if state.mode not in [MODE.LADDER_CLIMBING, MODE.SWIMMING, MODE.LEDGE_CLIMBING]:
		_stairs(body, state, profile, dt, result)
	var prop_contact := false
	if result.stair.y < 0 and _sweep(body, result.pose, Vector3.DOWN * _snap, true):
		var footing := _hit.get_collider() as Node
		prop_contact = (
			footing is RigidBody3D or (footing and footing.has_meta(&"cogito_walkable_box_top"))
		)
	result.pose.origin += result.stair
	var motion := result.velocity * dt
	_params.margin = _margin
	for i in _slides:
		var collided := _sweep(body, result.pose, motion, true)
		var travel := _hit.get_travel()
		if collided and _hit.get_collider() is RigidBody3D:
			prop_contact = true
			result.touched[_hit.get_collider() as RigidBody3D] = _hit.get_collision_normal()
			# A rolling prop or the trailing lip of a step-down may overlap the
			# hull before travel. Recovery must not supply extra horizontal speed.
			var flat := motion.slide(Vector3.UP)
			if absf(_hit.get_collision_normal().y) < _floor_cos:
				travel.y = clampf(travel.y, minf(motion.y, 0), maxf(motion.y, 0))
			var along_flat := flat.normalized()
			var moved := along_flat * clampf(travel.dot(along_flat), 0, flat.length())
			travel.x = moved.x
			travel.z = moved.z
		# CharacterBody cancels small lateral recovery on its first grounded sweep.
		var along := motion.normalized()
		var projected := along * travel.dot(along)
		if i == 0 and (travel - projected).length() < _margin + 0.00001:
			travel = projected
		result.pose.origin += travel
		if not collided:
			break
		result.legacy = result.legacy or _dynamic_contact()
		var normal := _hit.get_collision_normal()
		var remainder := _hit.get_remainder()
		if normal.y >= _floor_cos:
			result.floor_normal = normal
			result.floor_support = _floor_provider(_hit.get_collider(), _hit.get_collider_shape())
			result.dynamic_floor = result.velocity.y <= 0 and _dynamic_contact(true)
			result.legacy = result.legacy or result.dynamic_floor
			if result.velocity.y <= 0:
				result.velocity.y = 0
			if motion.slide(Vector3.UP).is_zero_approx():
				if travel.length() <= _margin + 0.00001:
					result.pose.origin -= travel
				break
		elif normal.y <= -_floor_cos:
			result.ceiling = true
			result.velocity.y = minf(0.0, result.velocity.y)
		else:
			result.wall_normal = normal
			if _hit.get_collider() is RigidBody3D:
				result.walls[_hit.get_collider() as RigidBody3D] = normal
			if not result.pushed_body and _hit.get_collider() is RigidBody3D:
				result.pushed_body = _hit.get_collider()
				result.push_normal = normal
			var horizontal := normal.slide(Vector3.UP).normalized()
			if result.velocity.dot(horizontal) < 0:
				result.velocity = result.velocity.slide(horizontal)
		motion = remainder.slide(normal)
		if motion.dot(state.requested_velocity) <= 0.0 or motion.is_zero_approx():
			break
	if (
		result.floor_normal == Vector3.ZERO
		and state.on_floor
		and result.velocity.y <= 0
		and _sweep(body, result.pose, Vector3.DOWN * maxf(_snap, _margin), true)
	):
		var normal := _hit.get_collision_normal()
		if normal.y >= _floor_cos:
			prop_contact = prop_contact or _hit.get_collider() is RigidBody3D
			result.legacy = result.legacy or _dynamic_contact()
			result.floor_normal = normal
			result.floor_support = _floor_provider(_hit.get_collider(), _hit.get_collider_shape())
			result.dynamic_floor = _dynamic_contact(true)
			result.legacy = result.legacy or result.dynamic_floor
			var travel := _hit.get_travel()
			if travel.length() > _margin:
				result.pose.origin.y += travel.y
	if prop_contact:
		# The downward stair probe tested the destination. Its starting pose
		# can still overlap the trailing edge and add recovery to forward travel.
		var start := origin.origin + result.carried
		var flat := (result.pose.origin - start).slide(Vector3.UP)
		var allowed := state.requested_velocity.slide(Vector3.UP).length() * dt
		flat = flat.limit_length(allowed)
		result.pose.origin.x = start.x + flat.x
		result.pose.origin.z = start.z + flat.z
	_attachment(state, result, dt)
	if state.support_key and not result.support_key and not result.floor_normal:
		var inherited := state.support_velocity
		if profile.platform_on_leave == CharacterBody3D.PLATFORM_ON_LEAVE_ADD_UPWARD_VELOCITY:
			inherited.y = maxf(0.0, inherited.y)
		if profile.platform_on_leave != CharacterBody3D.PLATFORM_ON_LEAVE_DO_NOTHING:
			result.velocity += inherited
	PhysicsServer3D.body_set_collision_mask(body, 0)
	return result


## At the shallow lip Jolt can return the rounded box edge rather than its top face.
## Use the declared box top only within the height of this tested step.
static func contact_rise(
	hit: PhysicsTestMotionResult3D,
	player_hull: CollisionShape3D,
	origin_y: float,
	height: float,
	max_slope: float,
	rising: bool,
	query_top := Vector3.INF,
	query_up := Vector3.UP
) -> float:
	var normal := hit.get_collision_normal()
	var climb := StairStepRule.rise(normal, hit.get_remainder(), max_slope)
	var body := hit.get_collider() as CollisionObject3D
	var flat_top := body != null and body.has_meta(&"cogito_walkable_box_top")
	if rising and (body is RigidBody3D or flat_top):
		# A jump clears a prop with its vertical velocity. An air stair here can
		# add a whole STEP_HEIGHT at a barrel rim and change which side lands.
		return NAN
	if not flat_top or not is_nan(climb) or normal.y <= 0 or not player_hull.shape is BoxShape3D:
		return climb
	var owner_id := body.shape_find_owner(hit.get_collider_shape())
	var hull := body.shape_owner_get_owner(owner_id) as CollisionShape3D
	if hull and hull.shape is BoxShape3D:
		var up := query_up
		var top := query_top
		if not top.is_finite():
			up = hull.global_basis.y.normalized()
			top = hull.to_global(Vector3.UP * (hull.shape as BoxShape3D).size.y * 0.5)
		var half_height := (player_hull.shape as BoxShape3D).size.y * 0.5
		var feet_y := origin_y + player_hull.position.y - half_height
		var lift := top.y - feet_y
		if up.angle_to(Vector3.UP) <= deg_to_rad(max_slope) and lift > 0 and lift <= height:
			climb = lift
	return climb
