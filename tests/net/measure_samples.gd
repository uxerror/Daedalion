extends RefCounted
## Read-only measurements taken after the authority tick or the client's presentation pass.
## Cross-process joins use the same host's wall clock. Both wire streams use authority room ticks.

const ACTION := CogitoPlayerCommand.Action
var clock := []
var grip := []
var observations := {}
var membership := {}
var reloads := {}
var _initial_velocity := {}
var _last_command := {}
var _reload_left := {}
var _overlap := PhysicsShapeQueryParameters3D.new()
var _motion := PhysicsTestMotionParameters3D.new()
var _floor := PhysicsTestMotionResult3D.new()


func before_authority(room: Node) -> void:
	_initial_velocity.clear()
	for body: Node3D in room.bodies._bodies.values():
		if body is RigidBody3D and not body.freeze:
			_initial_velocity[body] = body.linear_velocity


func authority(room: Node, grip_route: bool) -> void:
	var stamp := Time.get_unix_time_from_system()
	clock.append([stamp, room._tick, room.bodies._tick])
	for record in CogitoNet.players():
		var id: String = record.display_name
		var avatar = room.avatar_for(record.player_id)
		var actor: CogitoPlayerAdvanced = avatar.actor
		if grip_route and id == "P1":
			var grant: Dictionary = room.carry._grants.get(record.peer_id, {})
			var handler := actor.player_interaction_component.carrying
			var row := [stamp, actor.last_consumed_sequence, grant.get("token", 0)]
			if not grant.is_empty():
				assert(grant.component == handler.carried_object)
				var body: RigidBody3D = grant.component.get_parent()
				row.append_array(grip_sample(handler, body.global_transform))
			grip.append(row)
		var members := _contacts(actor, room.active_level())
		var runs: Array = membership.get_or_add(id, [])
		if runs and runs.back().members == members:
			runs.back().end = room._tick
		else:
			runs.append({"start": room._tick, "end": room._tick, "members": members})
		_reload(avatar, id)


func _reload(avatar: RefCounted, id: String) -> void:
	var cmd: CogitoPlayerCommand = avatar.actor.current_command
	var left: float = avatar.wield.reload_left
	var previous: float = _reload_left.get(id, 0.0)
	var outcomes: Dictionary = reloads.get_or_add(id, {"confirmed": 0, "rejected": 0})
	var started := left > previous
	if started:
		outcomes.confirmed += 1
	if cmd and cmd.sequence != _last_command.get(id, -1):
		if ACTION.RELOAD in cmd.edges and not started:
			outcomes.rejected += 1
		_last_command[id] = cmd.sequence
	_reload_left[id] = left


func _contacts(actor: CogitoPlayerAdvanced, level: Node) -> Dictionary:
	var touched := {}
	var stood := {}
	var targets := {}
	var pushed := {}
	var hull := actor.standing_collision_shape
	if hull.disabled:
		hull = actor.crouching_collision_shape
	if not hull.disabled:
		_overlap.shape = hull.shape
		_overlap.transform = hull.global_transform
		_overlap.collision_mask = actor.collision_mask
		_overlap.exclude = [actor.get_rid()]
		_overlap.margin = 0.005
		for hit in actor.get_world_3d().direct_space_state.intersect_shape(_overlap, 64):
			touched[str(level.get_path_to(hit.collider))] = true
		_motion.from = actor.global_transform
		_motion.motion = Vector3.DOWN * 0.012
		_motion.max_collisions = 32
		if PhysicsServer3D.body_test_motion(actor.get_rid(), _motion, _floor):
			for index in _floor.get_collision_count():
				if _floor.get_collision_normal(index).y >= cos(actor.floor_max_angle):
					var path := str(level.get_path_to(_floor.get_collider(index)))
					stood[path] = true
					touched[path] = true
	var kernel := actor.authority_movement
	if kernel and kernel.committed_tick == Engine.get_physics_frames():
		if kernel.contacts and kernel.contacts.pushed_body:
			var path := str(level.get_path_to(kernel.contacts.pushed_body))
			targets[path] = true
			if _gained_speed(kernel.contacts.pushed_body, -kernel.contacts.push_normal):
				pushed[path] = true
			touched[path] = true
	else:
		for i in actor.get_slide_collision_count():
			var hit := actor.get_slide_collision(i)
			var collider := hit.get_collider()
			if collider is PhysicsBody3D:
				var path := str(level.get_path_to(collider))
				touched[path] = true
				if collider is RigidBody3D:
					targets[path] = true
					if _gained_speed(collider, -hit.get_normal()):
						pushed[path] = true
				if hit.get_normal().y >= cos(actor.floor_max_angle):
					stood[path] = true
	var members := {
		"touched": touched.keys(),
		"stood": stood.keys(),
		"push_targets": targets.keys(),
		"pushed": pushed.keys()
	}
	for paths: Array in members.values():
		paths.sort()
	return members


func _gained_speed(body: RigidBody3D, normal: Vector3) -> bool:
	var velocity: Vector3 = PhysicsServer3D.body_get_state(
		body.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY
	)
	return _initial_velocity.has(body) and normal.dot(velocity - _initial_velocity[body]) > 0.00001


func frame(room: Node, actor: CogitoPlayerAdvanced, measure_holder: bool) -> void:
	var stamp := Time.get_unix_time_from_system()
	for id: String in room.bodies._timelines:
		var line = room.bodies._timelines[id]
		var bracketed: bool = (
			not line.resting
			and line._frames.front()[0] <= room.world.clock.displayed
			and room.world.clock.displayed <= line.tick
		)
		_observe("body/" + id, stamp, line.displayed_tick, line.tick, line.resting, bracketed)
	for id: String in room._avatars:
		var avatar = room.avatar_for(id)
		if avatar.actor == actor or not avatar.timeline or avatar.timeline.latest().is_empty():
			continue
		var observed: float = avatar.timeline.displayed_tick
		var latest: int = avatar.timeline.latest().tick
		var bracketed: bool = (
			avatar.timeline._frames.front().tick <= room.world.clock.displayed
			and room.world.clock.displayed <= latest
		)
		_observe("avatar/" + id, stamp, observed, latest, false, bracketed)
	if measure_holder:
		var handler := actor.player_interaction_component.carrying
		var token: int = room.carry.attachment_token(actor)
		var row := [stamp, actor.last_consumed_sequence, token]
		if token:
			var body: Node3D = handler.carried_object.get_parent()
			var id: String = room.world.entities.id_for(body)
			row.append_array(display_sample(handler, room.bodies, id))
		grip.append(row)


static func display_sample(handler: CarryHandler, bodies: Node, id: String) -> Array:
	return grip_sample(handler, bodies.displayed_rigid_pose(id))


## CarryableComponent drives the parent body's origin to this world-space destination.
static func grip_sample(handler: CarryHandler, pose: Transform3D) -> Array:
	var component: CogitoCarryableComponent = handler.carried_object
	var hand := handler.get_carryable_destination_point(component.carry_distance_offset)
	var point := pose.origin
	return [[point.x, point.y, point.z], [hand.x, hand.y, hand.z], 100.0 * point.distance_to(hand)]


## Actual rendered body origin and camera look. Sequence joins the authority at owner time.
static func release_sample(
	actor: CogitoPlayerAdvanced, pose: Transform3D, token: int, resting: bool
) -> Array:
	var p := pose.origin
	var look := -actor.get_aim_transform().basis.z
	if actor.camera:
		look = -actor.camera.global_basis.z
	return [actor.last_consumed_sequence, token, [p.x, p.y, p.z], [look.x, look.y, look.z], resting]


## One uncensored pose per command, even when a grant is absent or has just ended.
static func flick_sample(
	actor: CogitoPlayerAdvanced, pose: Transform3D, token: int, target: Variant
) -> Array:
	var q := pose.basis.get_rotation_quaternion()
	var p := pose.origin
	var cmd := actor.current_command
	var marker: Variant
	if target != null:
		marker = [target.x, target.y, target.z]
	var correction: Variant
	var prediction := actor.owner_prediction
	if (
		prediction
		and prediction.measurement_frame == Engine.get_physics_frames()
		and prediction.replay_steps >= 0
	):
		correction = [
			prediction.replay_steps, prediction.correction_usec, prediction.measured_forced
		]
	return [
		actor.last_consumed_sequence,
		token,
		[p.x, p.y, p.z],
		[q.x, q.y, q.z, q.w],
		marker,
		cmd.yaw,
		cmd.pitch,
		correction,
	]


func _observe(
	id: String, stamp: float, observed: float, latest: int, resting: bool, bracketed: bool
) -> void:
	var samples: Array = observations.get_or_add(id, [])
	# A rest baseline holds one pose indefinitely. Record its installation once.
	if resting and samples and samples.back()[2] == latest:
		return
	samples.append([stamp, observed, latest, bracketed])
