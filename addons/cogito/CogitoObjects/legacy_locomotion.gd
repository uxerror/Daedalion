class_name LegacyLocomotion
extends LocomotionModePort
## Value phases for one authority command. The adapter commits effects only after
## its room accepts the requested motion (a dynamic collision can revoke this tick).

const MODE := MotorState.Mode
const STAGE := MotorState.LedgeStage
const POSTURE := MotorState.Posture

const Collision := preload("cogito_movement_collision.gd")

var jump := false
var landed := false
var landing: MotorStepRule.Landing = MotorStepRule.Landing.NONE
var damage := 0
var lethal_landing := false
var ground_effects := false
var entered_ledge := false
var exited_ledge := false
var finished_roll := false
var entered_ladder := false
var left_volume_on_floor := false
var cadence_mode := MODE.UNDEFINED
var _enter_swim := false

## The authored chart still selects transitions. Only its active locomotion branch
## is integrated here. Ground/air request and jump math are shared value rules.
var _rig: CogitoPlayerAdvanced
var _moving: StateChartState
var _ground_chart: StateChartState
var _airborne: StateChartState


func bind_rig(rig: CogitoPlayerAdvanced) -> void:
	_rig = rig
	_moving = rig.state_chart.get_node("Root/Moving")
	_ground_chart = _moving.get_node("Grounded")
	_airborne = _moving.get_node("Airborne")


func probe(_motor: CharacterMotor, _command: ActorCommand, dt: float) -> bool:
	if _rig.authority_movement:
		_rig.authority_movement.integrate_authority(_rig, dt)
	return true


func select_mode(_motor: CharacterMotor, _command: ActorCommand, _dt: float) -> MotorState.Mode:
	if not _moving.can_process() or _rig.is_sitting:
		return MODE.SITTING
	if _ground_chart.active or _airborne.active:
		return MODE.UNDEFINED
	return (
		_rig.current_moving_state as MotorState.Mode
		if _rig.current_moving_state != MODE.UNDEFINED
		else MODE.GROUNDED
	)


func prepare_standing(s: MotorState, command: ActorCommand, _dt: float) -> bool:
	_rig.input_direction = command.move
	_rig.current_speed = clampf(_rig.current_speed, _rig.min_speed, _rig.max_speed)
	s.current_speed = _rig.current_speed
	s.speed_multiplier = _rig.get_element_speed_multiplier()
	s.direction = _rig.direction
	s.main_velocity = _rig.main_velocity
	s.current_lerp_speed = _rig.current_lerp_speed
	s.gravity_vec = _rig.gravity_vec
	return true


func resolve_standing(motor: CharacterMotor, _command: ActorCommand, dt: float) -> void:
	_rig.main_velocity = motor.state.main_velocity
	_rig.last_velocity = motor.state.last_velocity
	var request_velocity := motor.state.requested_velocity
	_rig._stair_handling(dt)
	_rig.main_velocity = MotorStepRule.with_gravity(_rig.main_velocity, _rig.gravity_vec)
	_rig.velocity = request_velocity
	_rig._move_body()
	if _ground_chart.active:
		_rig.finish_ground(dt)
	else:
		_rig.finish_air(dt)


func integrate(_motor: CharacterMotor, _command: ActorCommand, dt: float) -> void:
	if not _moving.can_process():
		return
	match _rig.current_moving_state:
		MODE.SITTING:
			if _rig.is_sitting:
				_process_on_sittable(dt)
		MODE.LADDER_CLIMBING:
			integrate_ladder(dt)
		MODE.SWIMMING:
			integrate_swim(dt)
		MODE.LEDGE_CLIMBING:
			integrate_ledge(dt)


func request(
	s: MotorState,
	p: LegacyLocomotionSettings,
	cmd: ActorCommand,
	dt: float,
	volume: Collision.Volumes = null
) -> void:
	jump = false
	landed = false
	landing = MotorStepRule.Landing.NONE
	damage = 0
	lethal_landing = false
	ground_effects = false
	entered_ledge = false
	exited_ledge = false
	finished_roll = false
	entered_ladder = false
	left_volume_on_floor = false
	cadence_mode = MODE.UNDEFINED
	_enter_swim = false
	s.input_direction = cmd.move
	s.jump_remaining = maxf(0, s.jump_remaining - dt)
	s.slide_remaining = maxf(0, s.slide_remaining - dt)
	s.jump_stopped = s.jump_remaining <= 0
	s.slide_stopped = s.slide_remaining <= 0
	s.ladder_ticks = maxi(0, s.ladder_ticks - 1)
	if volume:
		if volume.ledge and s.mode in [MODE.JUMPING, MODE.SWIMMING]:
			_start_ledge(s, p, volume)
			return
		if s.mode == MODE.LEDGE_CLIMBING:
			s.submerged = volume.submerged
			if (
				not volume.lost_ledge
				and (
					cmd.is_held(LegacyActorInput.wire(&"movement_jump"))
					or s.ledge_stage != STAGE.RISE
				)
			):
				_ledge(s, p, volume.world_from_room)
				return
			_leave_ledge(s, p, true)
			s.ladder_contact = 0
		var aim := s.body_basis * Basis(Vector3.UP, s.neck_yaw) * Basis(Vector3.RIGHT, s.head_pitch)
		_volume_mode(s, p, volume, aim, dt)
		if s.mode == MODE.SWIMMING:
			_swim(s, p, cmd, aim, dt)
			return
		if s.mode == MODE.LADDER_CLIMBING:
			_posture(s, p, cmd)
			_climb(s, p, cmd, volume.outward, aim, dt)
			return
	if s.mode == MODE.ROLLING:
		MotorStepRule.request_motion(s, cmd.has_control, dt, s)
		return
	_posture(s, p, cmd)
	var air := s.mode in [MODE.JUMPING, MODE.AIR_CONTROL, MODE.FREE_FALL]
	if not air and s.on_floor and not _enter_swim:
		_takeoff(s, p, cmd, dt)
		if jump and volume and volume.ledge:
			_start_ledge(s, p, volume)
			return
	var axes := s.slide_vector if s.mode == MODE.SLIDING else cmd.move
	s.direction = (
		MotorStepRule.air_heading(s.direction, s.body_basis, axes)
		if air
		else MotorStepRule.heading(s.body_basis, axes)
	)
	s.current_speed = clampf(s.current_speed, p.min_speed, p.max_speed)
	if air:
		MotorStepRule.request_air_motion(s, cmd.has_control, dt)
	else:
		MotorStepRule.request_motion(s, cmd.has_control, dt, s)


func _start_ledge(s: MotorState, p: LegacyLocomotionSettings, v: Collision.Volumes) -> void:
	entered_ledge = true
	if s.mode == MODE.JUMPING:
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
	if s.posture != POSTURE.CROUCHING:
		s.ledge_stage = STAGE.MIDDLE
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
	if stand:
		s.try_crouch = false
		if not s.cast_blocked:
			_stand(s)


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


func _start_swim(s: MotorState) -> void:
	s.was_swimming = true
	s.mode = MODE.SWIMMING
	s.try_crouch = true
	s.posture = POSTURE.CROUCHING
	s.standing_shape = false
	s.crouching_shape = true
	s.last_velocity = Vector3.ZERO
	s.gravity_vec = Vector3.ZERO
	s.direction = Vector3.ZERO


func _leave_swim(s: MotorState, p: LegacyLocomotionSettings) -> void:
	s.was_swimming = false
	if p.auto_stand_after_swim or not s.crouched_before_swim:
		s.try_crouch = false
		if not s.cast_blocked:
			_stand(s)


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
	dt: float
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
		_takeoff(s, p, cmd, dt)
		if jump:
			s.on_ladder = false
			s.jump_target_speed = p.walking_speed
			s.main_velocity.y *= p.ladder_jump_scale
			s.direction = MotorStepRule.heading(s.body_basis, cmd.move)
			MotorStepRule.request_motion(s, cmd.has_control, dt, s)
			return
		s.requested_velocity = Vector3.ZERO
	else:
		s.requested_velocity = s.main_velocity


func _posture(s: MotorState, p: LegacyLocomotionSettings, cmd: ActorCommand) -> void:
	if s.posture_locked:
		return
	s.try_crouch = MotorPostureRule.latch(
		s.try_crouch, cmd.toggle_crouch, cmd.is_held(LegacyActorInput.wire(&"movement_crouch"))
	)
	var crouch := MotorPostureRule.crouch_requested(s.try_crouch, s.cast_blocked)
	if crouch and s.posture != POSTURE.CROUCHING:
		s.posture = POSTURE.CROUCHING
		s.standing_shape = false
		s.crouching_shape = true
		if s.mode == MODE.SPRINTING:
			_start_slide(s, p)
		elif s.mode == MODE.WALKING:
			s.mode = MODE.SNEAKING
	elif not crouch and s.posture == POSTURE.CROUCHING:
		_stand(s)


func _stand(s: MotorState) -> void:
	s.posture = POSTURE.STANDING
	s.slide_remaining = 0
	s.slide_stopped = true
	if s.mode == MODE.SLIDING:
		s.mode = MODE.IDLE
	elif s.mode == MODE.SNEAKING:
		s.mode = MODE.WALKING


func _start_slide(s: MotorState, p: LegacyLocomotionSettings) -> void:
	s.mode = MODE.SLIDING
	SlideRule.enter(s, s.input_direction, p.slide_duration, s)
	s.slide_stopped = false


func _takeoff(s: MotorState, p: LegacyLocomotionSettings, cmd: ActorCommand, dt: float) -> void:
	if (
		not cmd.is_held(LegacyActorInput.wire(&"movement_jump"))
		or (not s.jump_stopped and not s.on_ladder)
	):
		return
	var crouched := s.posture == POSTURE.CROUCHING
	var affordable := SprintStaminaRule.jump_affordable(s.has_stamina, s.stamina, p.jump_cost)
	if (
		JumpRule.eligibility(false, s.jump_allowed, affordable, crouched, p.can_crouch_jump)
		!= JumpRule.Eligibility.READY
	):
		return
	s.jumped_from_slide = s.mode == MODE.SLIDING
	s.jumped_from_crouch = crouched
	s.jump_target_speed = p.crouching_speed if crouched else p.walking_speed
	s.main_velocity.y = JumpRule.velocity(crouched, p.jump_velocity, p.crouch_jump_velocity)
	if s.jumped_from_slide:
		s.current_speed = SlideRule.speed(s.slide_remaining, p.slide_duration, p.sliding_speed)
		s.jump_target_speed = s.current_speed
		s.main_velocity.y = JumpRule.slide_velocity(p.jump_velocity, p.slide_jump_mod)
		s.slide_remaining = 0
		s.slide_stopped = true
		s.try_crouch = false
		if not s.cast_blocked:
			_stand(s)
	elif s.mode == MODE.SPRINTING:
		LegacyGroundRule.sprint_takeoff(s, p, dt, s)
		s.jump_target_speed = s.bunny_hop_speed
	s.main_velocity += MotorStepRule.platform_takeoff(s.support_velocity, p.platform_on_leave)
	s.was_sprinting = cmd.is_held(LegacyActorInput.wire(&"movement_sprint"))
	s.was_jumping = true
	s.was_in_air = true
	s.is_jumping_started = true
	s.mode = MODE.JUMPING
	s.current_lerp_speed = p.air_lerp_speed
	s.jump_remaining = p.jump_cooldown
	s.jump_stopped = false
	jump = true


func finish(
	s: MotorState,
	p: LegacyLocomotionSettings,
	cmd: ActorCommand,
	hit: Collision.Contact,
	dt: float,
	room_from_world: Transform3D
) -> void:
	s.is_in_air = not s.on_floor or s.is_jumping_started
	if hit.stair != Vector3.ZERO:
		s.head_offset = hit.stair
		s.head_position -= s.head_offset
		s.head_position.y = MotorStepRule.approach(
			s.head_position.y, 0.0, dt, p.step_height_camera_lerp
		)
	else:
		s.head_offset = s.head_offset.lerp(Vector3.ZERO, dt * p.lerp_speed)
	if StairStepRule.damp_momentum(
		hit.step_up, s.air_steps_enabled, s.is_in_air, s.direction, hit.stair_normal
	):
		s.main_velocity *= p.speed_clamp_after_jump_coefficient
		s.gravity_vec *= p.speed_clamp_after_jump_coefficient
	var volume_mode := s.mode in [MODE.LADDER_CLIMBING, MODE.SWIMMING]
	var climbing := s.mode == MODE.LEDGE_CLIMBING
	if not volume_mode and not climbing:
		s.main_velocity = MotorStepRule.with_gravity(s.main_velocity, s.gravity_vec)
	s.transform = room_from_world * hit.pose
	s.velocity = hit.velocity
	s.is_jumping_started = false
	s.floor_normal = hit.floor_normal
	s.on_floor = hit.floor_normal != Vector3.ZERO
	s.wall_normal = hit.wall_normal
	s.on_wall = hit.wall_normal != Vector3.ZERO
	s.on_ceiling = hit.ceiling
	if climbing:
		s.eye_position.y = SwimRule.eye_height(s.eye_position.y, s.submerged, dt * p.lerp_speed)
		var target := room_from_world.affine_inverse() * s.ledge_target
		var goal := LedgeClimbRule.destination(target, p.crouching_height)
		if (
			s.ledge_stage == STAGE.FINAL
			and LedgeClimbRule.reached(hit.pose * p.crouching_center, goal)
		):
			_leave_ledge(s, p, p.auto_stand_after_climb)
	elif _enter_swim:
		# Advanced observes the head after the ground/air solve. Swim input starts
		# on the first tick spent in the new state.
		_start_swim(s)
	elif volume_mode:
		s.eye_position.y = SwimRule.eye_height(s.eye_position.y, s.submerged, dt * p.lerp_speed)
		if s.on_ladder and s.on_floor and s.ladder_ticks == 0:
			s.on_ladder = false
			s.mode = MODE.IDLE
			s.current_lerp_speed = p.lerp_speed
			left_volume_on_floor = true
	elif s.mode in [MODE.AIR_CONTROL, MODE.JUMPING, MODE.FREE_FALL]:
		_air(s, p, cmd, dt)
	elif s.mode == MODE.ROLLING and s.on_floor:
		s.roll_ticks = LandingRollRule.remaining(s.roll_ticks)
		if s.roll_ticks == 0:
			finished_roll = true
			s.mode = MODE.IDLE
			if s.was_standing:
				s.try_crouch = false
				if not s.cast_blocked:
					_stand(s)
	elif s.on_floor:
		_ground(s, p, cmd, dt)
	else:
		s.was_sliding = s.mode == MODE.SLIDING
		s.was_in_air = true
		s.mode = MODE.AIR_CONTROL
		s.current_lerp_speed = p.air_lerp_speed
	if s.mode == MODE.ROLLING or finished_roll:
		s.eye_position.y = SwimRule.eye_height(s.eye_position.y, s.submerged, dt * p.lerp_speed)
	if s.mode != MODE.ROLLING:
		s.roll_ticks = 0
	var crouched := s.posture == POSTURE.CROUCHING
	s.cast_enabled = crouched
	s.head_position.y = MotorPostureRule.head_height(
		s.head_position.y, crouched, p.crouching_depth, dt, p.lerp_speed
	)
	if not crouched and MotorPostureRule.tall_shape_ready(s.head_position.y, p.crouching_depth):
		s.standing_shape = true
		s.crouching_shape = false
	if climbing and exited_ledge:
		hit.attach(hit.floor_support, hit.pose.origin, dt)
	s.support_key = hit.support_key
	s.support_local = hit.support_local
	s.support_velocity = hit.support_velocity


func _air(s: MotorState, p: LegacyLocomotionSettings, cmd: ActorCommand, dt: float) -> void:
	MotorStepRule.finish_air(
		s,
		s.on_ceiling,
		cmd.is_held(LegacyActorInput.wire(&"movement_sprint")),
		p.sprinting_speed,
		dt,
		s
	)
	if s.on_floor:
		var impact_speed := s.last_velocity.dot(-s.gravity_vector.normalized())
		lethal_landing = s.mode == MODE.FREE_FALL and impact_speed <= p.free_fall_die_velocity
		landed = true
		s.mode = MODE.IDLE
		s.current_lerp_speed = p.lerp_speed
		s.was_in_air = false
		var impact := MotorStepRule.landing(
			s.last_velocity.y, p.landing_min_roll_velocity, p.landing_min_velocity
		)
		if LandingRollRule.starts(impact, p.disable_roll_anim):
			_ground(s, p, cmd, dt)
	elif s.mode == MODE.JUMPING:
		s.current_speed = LegacyGroundRule.speed(MODE.JUMPING, s, p, dt)
		if (
			s.on_wall
			and JumpRule.hits_wall(s.direction, s.wall_normal, p.bunny_hop_wall_slide_angle)
		):
			s.bunny_hop_speed = p.sprinting_speed
	var falling_speed := s.main_velocity.dot(-s.gravity_vector.normalized())
	if not s.on_floor and falling_speed <= p.free_fall_min_velocity:
		s.mode = MODE.FREE_FALL


func _ground(s: MotorState, p: LegacyLocomotionSettings, cmd: ActorCommand, dt: float) -> void:
	s.main_velocity.y = 0
	s.gravity_vec = Vector3.ZERO
	if p.fall_damage > 0 and s.last_velocity.y <= p.fall_damage_threshold:
		damage = int(p.fall_damage * s.last_velocity.y / p.fall_damage_threshold)
	landing = MotorStepRule.landing(
		s.last_velocity.y, p.landing_min_roll_velocity, p.landing_min_velocity
	)
	if LandingRollRule.starts(landing, p.disable_roll_anim):
		s.was_standing = s.posture == POSTURE.STANDING
		s.is_sprinting_in_airborne = false
		s.mode = MODE.ROLLING
		s.roll_ticks = p.roll_duration_ticks
		s.try_crouch = true
		s.posture = POSTURE.CROUCHING
		s.standing_shape = false
		s.crouching_shape = true
		return
	var sprint := cmd.is_held(LegacyActorInput.wire(&"movement_sprint"))
	var crouched := s.posture == POSTURE.CROUCHING
	if (
		s.was_sliding
		or SlideRule.from_jump(
			s.was_jumping,
			s.jumped_from_slide,
			sprint,
			s.is_sprinting_in_airborne,
			crouched,
			s.jumped_from_crouch
		)
	):
		_start_slide(s, p)
	s.is_sprinting_in_airborne = false
	ground_effects = true
	match s.mode:
		MODE.IDLE:
			if not s.main_velocity.is_equal_approx(Vector3.ZERO):
				s.mode = MODE.SNEAKING if crouched else MODE.WALKING
		MODE.WALKING:
			if SprintStaminaRule.can_start_sprint(false, sprint, s.has_stamina, s.stamina):
				s.mode = MODE.SPRINTING
			else:
				cadence_mode = MODE.WALKING
				s.current_speed = LegacyGroundRule.speed(s.mode, s, p, dt)
		MODE.SPRINTING:
			if (
				not sprint
				or (
					SprintStaminaRule.sprint(s.has_stamina, s.stamina)
					!= SprintStaminaRule.Sprint.ACTIVE
				)
			):
				s.bunny_hop_speed = p.sprinting_speed
				s.mode = MODE.WALKING
			else:
				cadence_mode = MODE.SPRINTING
				if p.can_bunnyhop:
					s.bunny_hop_speed = p.sprinting_speed
				s.current_speed = LegacyGroundRule.speed(s.mode, s, p, dt)
		MODE.SNEAKING:
			cadence_mode = MODE.SNEAKING
			s.current_speed = LegacyGroundRule.speed(s.mode, s, p, dt)
		MODE.SLIDING:
			var action := SlideRule.action(cmd.move, sprint, s.slide_stopped, not crouched)
			match action:
				SlideRule.Action.IDLE:
					s.mode = MODE.IDLE
				SlideRule.Action.SNEAK:
					s.mode = MODE.SNEAKING
				SlideRule.Action.WALK:
					s.mode = MODE.WALKING
				SlideRule.Action.CONTINUE:
					s.current_speed = SlideRule.speed(
						s.slide_remaining, p.slide_duration, p.sliding_speed
					)
			if not sprint or cmd.move == Vector2.ZERO:
				s.slide_remaining = 0
				s.slide_stopped = true
	if s.mode in [MODE.WALKING, MODE.SNEAKING] and s.main_velocity.is_equal_approx(Vector3.ZERO):
		s.mode = MODE.IDLE


func _process_on_sittable(_delta):
	if _rig.network_movement_only and not _rig.current_seat:
		return
	var sittable = _rig.current_seat
	#avoids instantly moving to seat before tween is finished
	if not _rig.currently_tweening:
		_rig.motor.commit_pose(sittable.sit_position_node.global_transform)
	#Check if the player should be ejected, is_ejected is flag to prevent multiple calls
	if sittable.eject_on_fall == true and not _rig.is_ejected:
		var chair_up_vector = sittable.global_transform.basis.y
		var global_up_vector = Vector3(0, 1, 0)
		# Calculate angle between chair's up vector and the global up vector
		var angle_to_up = rad_to_deg(chair_up_vector.angle_to(global_up_vector))
		# If the angle is greater than a threshold of 45 degrees, the chair has fallen over
		if angle_to_up > sittable.eject_angle:
			_rig.is_ejected = true  # Set the flag to avoid repeated ejections
			# Interact with sittable to reset state and eject
			_rig.current_seat.interact(_rig.player_interaction_component)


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

	if _rig.current_body_posture_state != POSTURE.CROUCHING:
		_rig.is_in_ledge_climbing_middle_stage = true
		_rig.try_crouch = true
		_rig.state_chart.send_event("crouch")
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
		if _rig.auto_stand_after_climb:
			_rig.try_crouch = false
			_rig.state_chart.send_event("stand_up")
