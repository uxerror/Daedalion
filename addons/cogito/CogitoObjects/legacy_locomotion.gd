class_name LegacyLocomotion
extends LocomotionModePort
## Volume and ledge transitions retained by the authored rig until M5.

const MODE := MotorState.Mode
const STAGE := MotorState.LedgeStage
const POSTURE := MotorState.Posture

const Collision := preload("cogito_movement_collision.gd")

var entered_ledge := false
var exited_ledge := false
var entered_ladder := false
var left_volume_on_floor := false
var _enter_swim := false
var _rig: CogitoPlayerAdvanced


func _start_ledge(s: MotorState, p: LegacyLocomotionSettings, v: Collision.Volumes) -> void:
	entered_ledge = true
	if p.bunny_hop_enabled and s.mode == MODE.JUMPING:
		s.bunny_hop_speed = p.sprinting_speed
	s.mode = MODE.LEDGE_CLIMBING
	s.ledge_target = v.world_from_room.affine_inverse() * v.ledge.target
	s.ledge_key = v.ledge_key
	s.ledge_stage = STAGE.RISE
	s.main_velocity = Vector3.ZERO
	s.last_velocity = Vector3.ZERO
	s.gravity_vec = Vector3.ZERO
	s.direction = Vector3.ZERO
	s.was_jumping = false
	s.submerged = v.submerged
	s.requested_velocity = Vector3.UP * p.climb_speed


func _ledge(s: MotorState, p: LegacyLocomotionSettings, world: Transform3D) -> void:
	var center := world * (s.transform * p.crouching_center)
	var target := world * s.ledge_target
	s.requested_velocity = Vector3.UP * p.climb_speed
	if LedgeClimbRule.rising(center.y, target.y, p.standing_height, p.crouching_height):
		return
	var needs_low := s.posture != POSTURE.CROUCHING if p.posture_enabled else s.standing_shape
	if needs_low:
		s.ledge_stage = STAGE.MIDDLE
		if p.posture_enabled:
			s.try_crouch = true
			s.posture = POSTURE.CROUCHING
		s.standing_shape = false
		s.crouching_shape = true
		s.requested_velocity = Vector3.ZERO
		return
	if s.ledge_stage != STAGE.FINAL:
		s.ledge_stage = STAGE.MIDDLE
		if LedgeClimbRule.below_lip(center.y, target.y, p.crouching_height, p.head_clearance):
			return
	s.ledge_stage = STAGE.FINAL
	var goal := LedgeClimbRule.destination(target, p.crouching_height)
	s.requested_velocity = center.direction_to(goal) * p.climb_speed


func _leave_ledge(s: MotorState, p: LegacyLocomotionSettings, stand: bool) -> void:
	exited_ledge = true
	s.mode = MODE.IDLE
	s.ledge_key = 0
	s.ledge_target = Vector3.ZERO
	s.ledge_stage = STAGE.RISE
	s.current_lerp_speed = p.lerp_speed
	if p.posture_enabled and stand:
		s.try_crouch = false
		if not s.cast_blocked:
			MotorPostureRule.stand(s, p.slide_enabled)


func _volume_mode(
	s: MotorState, p: LegacyLocomotionSettings, v: Collision.Volumes, aim: Basis, dt: float
) -> void:
	s.submerged = v.submerged
	s.swim_depth = v.depth
	var entered := v.ladder_key != 0 and s.ladder_contact != v.ladder_key
	s.ladder_contact = v.ladder_key
	if entered and LadderClimbRule.accepts(aim, v.outward):
		entered_ladder = true
		s.mode = MODE.LADDER_CLIMBING
		s.on_ladder = true
		s.last_velocity = Vector3.ZERO
		s.was_jumping = false
		s.ladder_ticks = ceili(p.ladder_cooldown / dt)
	if s.on_ladder and v.ladder_key != 0:
		if s.was_swimming and not v.submerged:
			_leave_swim(s, p)
		return
	if s.mode == MODE.LADDER_CLIMBING:
		s.on_ladder = false
		s.mode = MODE.AIR_CONTROL
		s.was_in_air = true
		s.current_lerp_speed = p.air_lerp_speed
	if s.mode == MODE.SWIMMING:
		if not v.submerged and (s.on_floor or not v.in_water):
			_leave_swim(s, p)
			left_volume_on_floor = s.on_floor
			s.mode = MODE.IDLE if s.on_floor else MODE.AIR_CONTROL
			s.current_lerp_speed = p.lerp_speed if s.on_floor else p.air_lerp_speed
	elif v.submerged:
		_enter_swim = true
		s.crouched_before_swim = s.posture == POSTURE.CROUCHING


func _start_swim(s: MotorState, p: LegacyLocomotionSettings) -> void:
	s.was_swimming = true
	s.mode = MODE.SWIMMING
	if p.posture_enabled:
		s.try_crouch = true
		s.posture = POSTURE.CROUCHING
	s.standing_shape = false
	s.crouching_shape = true
	s.last_velocity = Vector3.ZERO
	s.gravity_vec = Vector3.ZERO
	s.direction = Vector3.ZERO


func _leave_swim(s: MotorState, p: LegacyLocomotionSettings) -> void:
	s.was_swimming = false
	if p.posture_enabled and (p.auto_stand_after_swim or not s.crouched_before_swim):
		s.try_crouch = false
		if not s.cast_blocked:
			MotorPostureRule.stand(s, p.slide_enabled)


func _swim(
	s: MotorState, p: LegacyLocomotionSettings, cmd: ActorCommand, aim: Basis, dt: float
) -> void:
	var rise := cmd.is_held(LegacyActorInput.wire(&"movement_jump"))
	var dive := cmd.is_held(LegacyActorInput.wire(&"movement_crouch"))
	if rise and cmd.move != Vector2.ZERO and not s.posture_locked:
		s.direction = MotorStepRule.heading(s.body_basis, cmd.move)
	var heading := SwimRule.heading(aim, cmd.move, rise, dive, s.on_floor, s.submerged)
	s.current_speed = MotorStepRule.approach(s.current_speed, p.swimming_speed, dt, p.lerp_speed)
	var idle := cmd.move == Vector2.ZERO and not rise and not dive
	var sink := s.gravity * p.water_gravity * dt if idle and not s.on_floor else 0.0
	s.main_velocity = SwimRule.velocity(
		s.main_velocity, heading, s.current_speed * s.speed_multiplier, dt * p.lerp_speed, sink
	)
	s.requested_velocity = s.main_velocity


func _climb(
	s: MotorState,
	p: LegacyLocomotionSettings,
	cmd: ActorCommand,
	outward: Vector3,
	aim: Basis,
	dt: float,
	takeoff: Callable
) -> void:
	s.direction = LadderClimbRule.heading(s.body_basis, aim, cmd.move)
	var sprint := p.can_sprint_on_ladder and cmd.is_held(LegacyActorInput.wire(&"movement_sprint"))
	var speed := LadderClimbRule.speed(
		cmd.move, sprint, s.stamina, p.ladder_speed, p.ladder_sprint_speed
	)
	s.main_velocity = s.direction * speed * s.speed_multiplier
	if (
		cmd.is_held(LegacyActorInput.wire(&"movement_jump"))
		and LadderClimbRule.jumping(s.body_basis, cmd.move, outward)
	):
		if takeoff.call(s, p, cmd, dt):
			s.on_ladder = false
			s.jump_target_speed = p.walking_speed
			s.main_velocity.y *= p.ladder_jump_scale
			s.direction = MotorStepRule.heading(s.body_basis, cmd.move)
			MotorStepRule.request_motion(s, cmd.has_control, dt, s)
			return
		s.requested_velocity = Vector3.ZERO
	else:
		s.requested_velocity = s.main_velocity


func integrate_ladder(delta: float) -> void:
	if not _rig.is_head_in_water():
		_rig._show_underwater_effect(false)

		if _rig.was_in_swimming_state:
			_rig.was_in_swimming_state = false
			if (
				(_rig.auto_stand_after_swim or not _rig.was_in_crouching_state_before_swim)
				and _rig.is_in_crouching_state()
			):
				_rig.try_crouch = false
				_rig.state_chart.send_event("stand_up")
	else:
		_rig._show_underwater_effect(true)

	_process_on_ladder(delta)


func _process_on_ladder(_delta):
	var input_dir = _rig.current_command.move

	_rig._handle_swim_under_water_sounds()

	var climb_speed := LadderClimbRule.speed(
		input_dir,
		(
			_rig.can_sprint_on_ladder
			and _rig.current_command.is_held(LegacyActorInput.wire(&"movement_sprint"))
		),
		_rig.stamina_attribute.value_current if _rig.stamina_attribute else 0.0,
		_rig.ladder_speed,
		_rig.ladder_sprint_speed
	)
	_rig.direction = LadderClimbRule.heading(
		_rig.body.global_basis, _rig.get_aim_transform().basis, input_dir
	)
	_rig.main_velocity = _rig.direction * climb_speed * _rig.get_element_speed_multiplier()

	if _rig.current_command.is_held(LegacyActorInput.wire(&"movement_jump")):
		if LadderClimbRule.jumping(_rig.body.global_basis, input_dir, _rig.ladder_direction):
			if not _rig._can_jump():
				return

			_rig._jump(_rig.walking_speed)
			if _rig.authority_movement and _rig.current_moving_state == MODE.JUMPING:
				_rig.authority_movement.integrate_authority(_rig, _delta)
			return

	_rig.velocity = _rig.main_velocity
	_rig._move_body()

	#Step off ladder when on ground
	if _rig.is_on_floor() and not _rig.ladder_on_cooldown:
		_rig.on_ladder = false
		_rig.state_chart.send_event("grounded")


func integrate_swim(delta: float) -> void:
	_rig.wiggle_index += _rig.wiggle_on_swimming_speed * delta
	_rig.wiggle_vector.y = sin(_rig.wiggle_index)
	_rig.wiggle_vector.x = sin(_rig.wiggle_index / 2) + 0.5

	if not _rig.is_head_in_water():
		_rig._show_underwater_effect(false)
		if _rig.movement_grounded():
			_rig.state_chart.send_event("grounded")

			if (
				(_rig.auto_stand_after_swim or not _rig.was_in_crouching_state_before_swim)
				and _rig.is_in_crouching_state()
			):
				_rig.try_crouch = false
				_rig.state_chart.send_event("stand_up")

			return
	else:
		_rig._show_underwater_effect(true)

	_handle_water_physics(delta)

	if (
		_rig.current_command.is_held(LegacyActorInput.wire(&"movement_jump"))
		and _rig._is_ledge_climbable()
	):
		_rig.state_chart.send_event("ledge_climb")


func _handle_water_physics(delta) -> void:
	_rig.input_direction = _rig.current_command.move

	var rise := _rig.current_command.is_held(LegacyActorInput.wire(&"movement_jump"))
	var dive := _rig.current_command.is_held(LegacyActorInput.wire(&"movement_crouch"))
	var grounded := _rig.movement_grounded()
	var heading := SwimRule.heading(
		_rig.get_aim_transform().basis,
		_rig.input_direction,
		rise,
		dive,
		grounded,
		_rig.is_head_in_water()
	)
	_rig.current_speed = MotorStepRule.approach(
		_rig.current_speed, _rig.swimming_speed, delta, _rig.lerp_speed
	)
	var is_moving := _rig.input_direction != Vector2.ZERO or rise or dive
	var sink := 0.0
	if not is_moving and not grounded:
		sink = _rig.gravity * _rig.water_gravity_coefficient * delta
	var speed := _rig.current_speed * _rig.get_element_speed_multiplier() if is_moving else 0.0
	_rig.main_velocity = SwimRule.velocity(
		_rig.main_velocity, heading, speed, delta * _rig.lerp_speed, sink
	)

	_rig._handle_swim_under_water_sounds()

	if is_moving and _rig.main_velocity.length() >= 0.2:
		if _rig.can_play_swim_movement && _rig.wiggle_vector.y > 0.9:
			if not _rig.network_movement_only or _rig.is_local_presentation:
				CogitoAudio.play_sound_3d_attached(_rig.swim_movement_sound, _rig)
			_rig.can_play_swim_movement = false

		if !_rig.can_play_swim_movement && _rig.wiggle_vector.y < 0.9:
			_rig.can_play_swim_movement = true

	_rig.velocity = _rig.main_velocity

	_rig._move_body()


func integrate_ledge(delta: float) -> void:
	if not _rig.is_head_in_water():
		_rig._show_underwater_effect(false)
	else:
		_rig._show_underwater_effect(true)

	_rig._handle_swim_under_water_sounds()

	if (
		not _rig.current_command.is_held(LegacyActorInput.wire(&"movement_jump"))
		and not _rig.is_in_ledge_climbing_middle_stage
	):
		_rig.state_chart.send_event("idle")
		if _rig._has_posture:
			_rig.try_crouch = false
			_rig.state_chart.send_event("stand_up")
		if _rig.authority_movement:
			_rig.authority_movement.integrate_authority(_rig, delta)
		return

	var platfrom_linear_velocity: Vector3 = Vector3.ZERO

	if _rig.ledge_collider:
		platfrom_linear_velocity = PhysicsServer3D.body_get_state(
			_rig.ledge_collider.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY
		)
		_rig.ledge_position += platfrom_linear_velocity * delta

	var move_direction = Vector3.UP
	_rig.velocity = move_direction * _rig.climbing_speed + platfrom_linear_velocity

	var center := _rig.crouching_collision_shape.global_position
	if LedgeClimbRule.rising(
		center.y, _rig.ledge_position.y, _rig.standing_height, _rig.crouching_height
	):
		_rig._move_body()
		return

	var needs_low := (
		_rig.current_body_posture_state != POSTURE.CROUCHING
		if _rig._has_posture
		else not _rig.standing_collision_shape.disabled
	)
	if needs_low:
		_rig.is_in_ledge_climbing_middle_stage = true
		if _rig._has_posture:
			_rig.try_crouch = true
			_rig.state_chart.send_event("crouch")
		else:
			_rig.motor.select_hulls(
				_rig.standing_collision_shape, false, _rig.crouching_collision_shape, true
			)
		return

	_rig.is_in_ledge_climbing_middle_stage = true

	if (
		not _rig.is_in_ledge_climbing_final_stage
		and LedgeClimbRule.below_lip(
			center.y, _rig.ledge_position.y, _rig.crouching_height, _rig.min_free_space_above_head
		)
	):
		_rig._move_body()
		return

	_rig.is_in_ledge_climbing_final_stage = true

	var target := LedgeClimbRule.destination(_rig.ledge_position, _rig.crouching_height)
	move_direction = center.direction_to(target)

	_rig.velocity = move_direction * _rig.climbing_speed + platfrom_linear_velocity

	_rig._move_body()

	if LedgeClimbRule.reached(_rig.crouching_collision_shape.global_position, target):
		_rig.state_chart.send_event("idle")
		if _rig._has_posture and _rig.auto_stand_after_climb:
			_rig.try_crouch = false
			_rig.state_chart.send_event("stand_up")
