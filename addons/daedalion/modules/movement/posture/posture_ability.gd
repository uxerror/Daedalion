class_name PostureAbility
extends MotorAbility

var _standing: CollisionShape3D
var _low: CollisionShape3D
var _clearance := PostureClearanceProbe.new()
var _wire: int


func _init() -> void:
	module_id = &"movement.posture"
	parameters = PostureSettings.new()


func bind_motor(layout: ResolvedProfile) -> void:
	_wire = layout.action_wires[&"movement_crouch"]
	_standing = motor.active_shape
	var capsule := _standing.shape.duplicate() as CapsuleShape3D
	var settings := parameters as PostureSettings
	capsule.height = maxf(capsule.radius * 2, capsule.height + settings.crouching_depth)
	_low = CollisionShape3D.new()
	_low.shape = capsule
	_low.position.y = capsule.height * 0.5
	_low.disabled = true
	motor.body.add_child(_low)
	motor.state.changed.connect(_restore_hulls)
	_clearance.offset = _standing.transform
	_clearance.query.shape = _standing.shape
	_clearance.query.collision_mask = motor.body.collision_mask
	_clearance.query.exclude = [motor.body.get_rid()]


func _restore_hulls() -> void:
	motor.select_hulls(_standing, motor.state.standing_shape, _low, motor.state.crouching_shape)


func tick_probes(_at: int, _dt: float) -> void:
	var s := motor.state
	s.cast_blocked = false
	if s.crouching_shape:
		s.cast_blocked = _clearance.blocked(
			motor.body.get_world_3d().direct_space_state, motor.sweep_origin()
		)


func tick_mode(_at: int, _dt: float) -> void:
	var s := motor.state
	var cmd := motor.command
	if motor.prior_mode == MotorState.Mode.ROLLING:
		_restore_hulls()
		return
	if not s.posture_locked:
		s.try_crouch = MotorPostureRule.latch(
			s.try_crouch, cmd.toggle_crouch, cmd.is_held(_wire), _wire in cmd.edges
		)
	var low := MotorPostureRule.crouch_requested(s.try_crouch, s.cast_blocked)
	s.posture = MotorState.Posture.CROUCHING if low else MotorState.Posture.STANDING
	if low:
		s.crouching_shape = true
		s.standing_shape = false
		motor.select_hulls(_standing, false, _low, true)
		var settings := parameters as PostureSettings
		motor.intent_speed = settings.crouching_speed
		if s.mode == MotorState.Mode.WALKING:
			s.mode = MotorState.Mode.SNEAKING
		if s.mode == MotorState.Mode.JUMPING:
			if settings.can_crouch_jump:
				motor.intent_jump = settings.crouch_jump_velocity
			else:
				s.mode = MotorState.Mode.SNEAKING


func tick_commit(_at: int, dt: float) -> void:
	var s := motor.state
	var low := s.posture == MotorState.Posture.CROUCHING
	var depth := (parameters as PostureSettings).crouching_depth
	s.head_position.y = MotorPostureRule.head_height(
		s.head_position.y, low, depth, dt, motor.settings.lerp_speed
	)
	if not low and MotorPostureRule.tall_shape_ready(s.head_position.y, depth):
		s.standing_shape = true
		s.crouching_shape = false
	if _low.disabled == s.crouching_shape or _standing.disabled == s.standing_shape:
		_restore_hulls()
