class_name CharacterMotor
extends Node3D
## A clock fragment creates its standing body. A rig can instead lend its own
## CharacterBody to the explicit driver (including the authored collision hull).
signal before_sample
signal sampled(command: ActorCommand)
signal presented(pose: Transform3D, eye: Transform3D)

var body: CharacterBody3D
var standing_hull: CollisionShape3D
var active_shape: CollisionShape3D
var archetype_id: String
var settings := MotorSettings.new()
var state := MotorState.new()
var source: ActorCommandSource
var extension: LocomotionModePort
var eye_anchor: Node3D
var simulation_eye: Transform3D:
	get:
		if eye_anchor:
			return eye_anchor.global_transform
		var aim := (
			Basis(Vector3.UP, _command.neck_yaw) * Basis(Vector3.RIGHT, _command.pitch)
			if _command
			else Basis.IDENTITY
		)
		return body.global_transform * Transform3D(aim, Vector3.UP * settings.eye_height)
var commit_count := 0

## Bound by the admitted stamina provider for this actor or private replay body.
var stamina_budget: Callable
var jump_affordable: Callable
var took_off := false
var abilities: Array[MotorAbility] = []
var prior_mode: MotorState.Mode
var intent_speed: float
var intent_axes: Vector2
var intent_jump: float
var command: ActorCommand:
	get:
		return _command
var ability_phases: Dictionary[StringName, Array]

var _command: ActorCommand
var _last_sequence := -1
var _fresh := false
var _chart: StateChart
var _air_state: StateChartState
var _source_actor: Node
var _jump_wire: int
var _extension_mode := MotorState.Mode.UNDEFINED
var _prepared := false
var _committed := false
var _rejected := false
var _pending_motion := Vector3.ZERO
var _carried := Vector3.ZERO
var _pose := Transform3D.IDENTITY
var _contact := KinematicCollision3D.new()
var _tick := 0


func bind_context(entity: EntityContext, _role: String) -> void:
	var profile := entity.session.profile
	archetype_id = entity.archetype_id
	var tuning := profile.actor_settings(&"movement.motor", archetype_id)
	for key: String in tuning:
		settings.set(key, tuning[key])
	_chart = entity.chart
	if _chart:
		_air_state = _chart.get_node("Root/locomotion/air")
	_source_actor = entity
	_jump_wire = profile.action_wires[&"movement_jump"]
	name = "CharacterMotor"
	body = CharacterBody3D.new()
	body.collision_layer = settings.collision_layer
	body.collision_mask = settings.collision_mask
	add_child(body)
	active_shape = CollisionShape3D.new()
	standing_hull = active_shape
	var hull := CapsuleShape3D.new()
	hull.radius = settings.standing_radius
	hull.height = settings.standing_height
	active_shape.shape = hull
	active_shape.position.y = hull.height * 0.5
	body.add_child(active_shape)
	body.platform_on_leave = settings.platform_on_leave as CharacterBody3D.PlatformOnLeave
	state.standing_shape = true
	state.posture = MotorState.Posture.STANDING


func bind_body(
	actor: CharacterBody3D, hull: CollisionShape3D, tuning: MotorSettings, layout: ResolvedProfile
) -> void:
	body = actor
	active_shape = hull
	standing_hull = hull
	settings = tuning.duplicate(true) as MotorSettings
	_jump_wire = layout.action_wires[&"movement_jump"]
	_source_actor = actor


func _run_abilities(phase: StringName, dt: float) -> void:
	if ability_phases.has(phase):
		for handler: Callable in ability_phases[phase]:
			handler.call(_tick, dt)


func tick(command: ActorCommand, dt: float) -> void:
	_begin(command, body.global_transform)
	_advance(dt)
	tick_commit(_tick, dt)
	_run_abilities(&"commit", dt)
	tick_present(_tick, dt)


## Evaluate the same phases against a private post. The query provider may use
## historical geometry. Only a successful solve publishes the destination state.
func replay_tick(
	post: MotorState,
	command: ActorCommand,
	dt: float,
	previous: int,
	query_from_local := Transform3D.IDENTITY
) -> bool:
	state.copy_from(post)
	_last_sequence = previous
	_begin(command, query_from_local * post.transform)
	if not _advance(dt):
		return false
	if _extension_mode == MotorState.Mode.UNDEFINED:
		state.transform = query_from_local.affine_inverse() * _pose
	_run_abilities(&"commit", dt)
	commit_replay_post(post, state)
	return true


## Publish one accepted value tick, including an explicit seat/drive grant.
func commit_replay_post(post: MotorState, resolved: MotorState) -> void:
	post.copy_from(resolved)
	_count_commit()


func _advance(dt: float) -> bool:
	_tick += 1
	tick_probes(_tick, dt)
	_run_abilities(&"probes", dt)
	if _rejected:
		return false
	tick_mode(_tick, dt)
	_run_abilities(&"mode", dt)
	tick_integrate(_tick, dt)
	_run_abilities(&"integrate", dt)
	tick_contacts(_tick, dt)
	_run_abilities(&"contacts", dt)
	return not _rejected


func reject_replay() -> void:
	_rejected = true


func tick_input(at: int, _dt: float) -> void:
	before_sample.emit()
	var command := source.sample(_source_actor, at) if source else ActorCommand.new()
	_begin(command, body.global_transform)
	sampled.emit(_command)


func _begin(command: ActorCommand, origin: Transform3D) -> void:
	if not command:
		command = ActorCommand.new()
		command.sequence = _last_sequence
		command.has_control = false
		command.yaw = state.body_yaw
		command.pitch = state.head_pitch
		command.neck_yaw = state.neck_yaw
	_fresh = command.sequence > _last_sequence
	_last_sequence = maxi(_last_sequence, command.sequence)
	_command = command
	prior_mode = state.mode
	took_off = false
	intent_axes = command.move
	intent_speed = settings.walking_speed
	intent_jump = settings.jump_velocity
	_committed = false
	_rejected = false
	_pose = origin
	_carried = _pending_motion
	_pose.origin += _carried
	_pending_motion = Vector3.ZERO


func tick_probes(_at: int, dt: float) -> void:
	if extension and extension.probe(self, _command, dt):
		return
	if not _committed:
		state.on_floor = (
			not (
				prior_mode in [MotorState.Mode.JUMPING, MotorState.Mode.AIR_CONTROL]
				and state.main_velocity.y > 0
			)
			and body.test_move(_pose, Vector3.DOWN * 0.01, _contact)
			and _contact.get_normal().dot(Vector3.UP) >= cos(body.floor_max_angle)
		)


func tick_mode(_at: int, dt: float) -> void:
	_extension_mode = (
		extension.select_mode(self, _command, dt) if extension else MotorState.Mode.UNDEFINED
	)
	_prepared = false
	if _committed or _extension_mode != MotorState.Mode.UNDEFINED:
		return
	if extension:
		_prepared = extension.prepare_standing(state, _command, dt)
		if _prepared:
			return
	if prior_mode == MotorState.Mode.ROLLING:
		return
	state.mode = MotorState.Mode.AIR_CONTROL
	if state.on_floor:
		state.mode = (
			MotorState.Mode.IDLE if _command.move.is_zero_approx() else MotorState.Mode.WALKING
		)
	if (
		state.on_floor
		and _command.has_control
		and (_command.is_held(_jump_wire) or (_fresh and _jump_wire in _command.edges))
		and (not jump_affordable.is_valid() or jump_affordable.call())
	):
		state.mode = MotorState.Mode.JUMPING


func tick_integrate(_at: int, dt: float) -> void:
	if _committed:
		return
	if _extension_mode != MotorState.Mode.UNDEFINED:
		extension.integrate(self, _command, dt)
		return
	if not _prepared:
		_prepare_standing(dt)
	MotorStepRule.request_motion(state, _command.has_control, dt, state)
	if not _prepared:
		state.main_velocity = state.requested_velocity
		_pose.basis = state.body_basis


func _prepare_standing(dt: float) -> void:
	state.body_yaw = _command.yaw
	state.head_pitch = _command.pitch
	state.neck_yaw = _command.neck_yaw
	state.input_direction = _command.move
	state.body_basis = Basis(Vector3.UP, _command.yaw)
	state.direction = (
		MotorStepRule.heading(state.body_basis, intent_axes)
		if state.on_floor
		else MotorStepRule.air_heading(state.direction, state.body_basis, intent_axes)
	)
	state.current_speed = intent_speed
	state.current_lerp_speed = settings.lerp_speed if state.on_floor else settings.air_lerp_speed
	state.speed_multiplier = 1.0
	if state.mode == MotorState.Mode.JUMPING:
		took_off = true
		state.was_jumping = true
		state.jumped_from_crouch = state.posture == MotorState.Posture.CROUCHING
		state.main_velocity.y = intent_jump
		state.main_velocity += MotorStepRule.platform_takeoff(
			state.support_velocity, settings.platform_on_leave
		)
	elif state.on_floor:
		state.main_velocity.y = minf(state.main_velocity.y, 0.0)
	state.gravity_vec = MotorStepRule.gravity_delta(Vector3.DOWN, settings.gravity, dt)


func tick_contacts(_at: int, dt: float) -> void:
	if _committed:
		return
	if _extension_mode != MotorState.Mode.UNDEFINED:
		extension.resolve_mode(self, _command, dt)
		return
	if _prepared:
		extension.resolve_standing(self, _command, dt)
		return
	var motion := state.requested_velocity * dt
	if state.on_floor and state.mode != MotorState.Mode.JUMPING:
		motion += state.support_velocity * dt
	state.on_floor = false
	state.floor_normal = Vector3.ZERO
	state.on_wall = false
	state.wall_normal = Vector3.ZERO
	state.on_ceiling = false
	state.support_velocity = Vector3.ZERO
	for sweep in body.max_slides:
		if motion.is_zero_approx():
			break
		if not body.test_move(_pose, motion, _contact, body.safe_margin, true):
			_pose.origin += motion
			break
		_pose.origin += _contact.get_travel()
		var normal := _contact.get_normal()
		var slope := normal.dot(Vector3.UP)
		if slope >= cos(body.floor_max_angle):
			state.on_floor = true
			state.floor_normal = normal
			state.support_velocity = _contact.get_collider_velocity()
		elif slope <= -cos(body.floor_max_angle):
			state.on_ceiling = true
		else:
			state.on_wall = true
			state.wall_normal = normal
		state.main_velocity = state.main_velocity.slide(normal)
		motion = _contact.get_remainder().slide(normal)
	if state.on_floor and state.mode in [MotorState.Mode.AIR_CONTROL, MotorState.Mode.JUMPING]:
		state.mode = MotorState.Mode.IDLE
	state.velocity = state.main_velocity


func tick_commit(_at: int, _dt: float) -> void:
	if not _committed:
		commit_pose(_pose)
	state.transform = body.transform
	if _air_state and (_air_state.get_parent() as StateChartState).active:
		if _air_state.active == state.on_floor:
			_chart.send_event(&"motor_grounded" if state.on_floor else &"motor_airborne")


## Native slide updates both contacts and pose atomically from the chart's perspective.
func commit_slide(offset := Vector3.ZERO) -> void:
	assert(not _committed)
	if _committed:
		return
	if _carried != Vector3.ZERO or offset != Vector3.ZERO:
		body.global_position = _pose.origin + offset
	body.move_and_slide()
	_count_commit()


func commit_pose(pose: Transform3D) -> void:
	assert(not _committed)
	if _committed:
		return
	body.global_transform = pose
	_count_commit()


func _count_commit() -> void:
	_committed = true
	commit_count += 1


func tick_present(_at: int, _dt: float) -> void:
	presented.emit(body.global_transform, simulation_eye)


func select_hulls(
	standing: CollisionShape3D, tall: bool, crouching: CollisionShape3D, low: bool
) -> void:
	standing.disabled = not tall
	crouching.disabled = not low
	active_shape = standing if tall else crouching if low else null


func commit_local_pose(pose: Transform3D) -> void:
	assert(not _committed)
	if _committed:
		return
	body.transform = pose
	_count_commit()


## An area can request a move between ticks. Sweep it from the queued origin
## and apply its travel in the next commit, without changing persistent velocity.
func queue_motion(displacement: Vector3) -> void:
	var start := body.global_transform
	start.origin += _pending_motion
	for slide in body.max_slides:
		if displacement.is_zero_approx():
			break
		if not body.test_move(start, displacement, _contact, body.safe_margin, true):
			_pending_motion += displacement
			break
		var travel := _contact.get_travel()
		_pending_motion += travel
		start.origin += travel
		displacement = _contact.get_remainder().slide(_contact.get_normal())


func carry_origin(displacement: Vector3) -> void:
	_carried += displacement
	_pose.origin += displacement


func sweep_origin() -> Transform3D:
	return _pose
