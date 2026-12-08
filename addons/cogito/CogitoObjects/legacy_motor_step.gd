class_name LegacyMotorStep
extends LegacyLocomotion
## Schedules module rules around the legacy room solve on authority and replay.

var jump := false
var landed := false
var landing: LandingRollRule.Landing = LandingRollRule.Landing.NONE
var damage := 0
var lethal_landing := false
var ground_effects := false
var finished_roll := false
var cadence_mode := MODE.UNDEFINED


func request(
	s: MotorState,
	p: LegacyLocomotionSettings,
	cmd: ActorCommand,
	dt: float,
	volume: Collision.Volumes = null
) -> void:
	jump = false
	landed = false
	landing = LandingRollRule.Landing.NONE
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
	if p.slide_enabled:
		s.slide_remaining = maxf(0, s.slide_remaining - dt)
		s.slide_stopped = s.slide_remaining <= 0
	s.jump_stopped = s.jump_remaining <= 0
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
			_climb(s, p, cmd, volume.outward, aim, dt, _takeoff)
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


func _posture(s: MotorState, p: LegacyLocomotionSettings, cmd: ActorCommand) -> void:
	if (
		p.posture_enabled
		and MotorPostureRule.select(
			s, cmd.toggle_crouch, cmd.is_held(p.crouch_wire), p.slide_enabled
		)
	):
		SlideRule.start(s, p.slide_duration)


func _takeoff(s: MotorState, p: LegacyLocomotionSettings, cmd: ActorCommand, dt: float) -> bool:
	if (
		not cmd.is_held(LegacyActorInput.wire(&"movement_jump"))
		or (not s.jump_stopped and not s.on_ladder)
	):
		return false
	var crouched := s.posture == POSTURE.CROUCHING
	var affordable := SprintStaminaRule.jump_affordable(s.has_stamina, s.stamina, p.jump_cost)
	if (
		JumpRule.eligibility(false, s.jump_allowed, affordable, crouched, p.can_crouch_jump)
		!= JumpRule.Eligibility.READY
	):
		return false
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
			MotorPostureRule.stand(s)
	elif s.mode == MODE.SPRINTING and p.bunny_hop_enabled:
		BunnyHopRule.sprint_takeoff(
			s,
			p.sprinting_speed,
			p.bunny_hop_acceleration,
			p.max_speed,
			p.can_bunnyhop,
			p.lerp_speed,
			dt,
			s
		)
		s.jump_target_speed = s.bunny_hop_speed
	elif s.mode == MODE.SPRINTING:
		s.jump_target_speed = p.sprinting_speed
	s.main_velocity += MotorStepRule.platform_takeoff(s.support_velocity, p.platform_on_leave)
	s.was_sprinting = cmd.is_held(p.sprint_wire)
	s.was_jumping = true
	s.was_in_air = true
	s.is_jumping_started = true
	s.mode = MODE.JUMPING
	s.current_lerp_speed = p.air_lerp_speed
	s.jump_remaining = p.jump_cooldown
	s.jump_stopped = false
	jump = true
	return true


func finish(
	s: MotorState,
	p: LegacyLocomotionSettings,
	cmd: ActorCommand,
	hit: Collision.Contact,
	dt: float,
	room_from_world: Transform3D
) -> void:
	s.is_in_air = not s.on_floor or s.is_jumping_started
	if p.stairs_enabled:
		StairStepRule.finish(
			s,
			hit.stair,
			hit.stair_normal,
			hit.step_up,
			p.step_height_camera_lerp,
			p.lerp_speed,
			p.speed_clamp_after_jump_coefficient,
			dt
		)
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
		_start_swim(s, p)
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
					MotorPostureRule.stand(s, p.slide_enabled)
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
	if p.posture_enabled:
		_finish_posture(s, p, crouched, dt)
	elif not s.standing_shape and not s.is_sitting:
		# The motor record carries the hull used by the legacy query. The
		# optional posture record is absent on a stripped checkpoint.
		var temporary := s.mode in [MODE.SWIMMING, MODE.LEDGE_CLIMBING]
		s.crouching_shape = temporary or s.cast_blocked
		s.standing_shape = not s.crouching_shape
	if climbing and exited_ledge:
		hit.attach(hit.floor_support, hit.pose.origin, dt)
	s.support_key = hit.support_key
	s.support_local = hit.support_local
	s.support_velocity = hit.support_velocity


func _finish_posture(s: MotorState, p: LegacyLocomotionSettings, crouched: bool, dt: float) -> void:
	s.cast_enabled = crouched
	s.head_position.y = MotorPostureRule.head_height(
		s.head_position.y, crouched, p.crouching_depth, dt, p.lerp_speed
	)
	if not crouched and MotorPostureRule.tall_shape_ready(s.head_position.y, p.crouching_depth):
		s.standing_shape = true
		s.crouching_shape = false


func _air(s: MotorState, p: LegacyLocomotionSettings, cmd: ActorCommand, dt: float) -> void:
	MotorStepRule.finish_air(
		s, s.on_ceiling, cmd.is_held(p.sprint_wire), p.sprinting_speed, dt, s, p.bunny_hop_enabled
	)
	if s.on_floor:
		if p.landing_enabled and s.mode == MODE.FREE_FALL:
			var impact_speed := s.last_velocity.dot(-s.gravity_vector.normalized())
			lethal_landing = impact_speed <= p.free_fall_die_velocity
		landed = true
		s.mode = MODE.IDLE
		s.current_lerp_speed = p.lerp_speed
		s.was_in_air = false
		if not p.landing_enabled:
			return
		var impact := LandingRollRule.classify(
			s.last_velocity.y, p.landing_min_roll_velocity, p.landing_min_velocity
		)
		if LandingRollRule.starts(impact, p.disable_roll_anim):
			_ground(s, p, cmd, dt)
	elif s.mode == MODE.JUMPING:
		s.current_speed = GroundMovementRule.speed(
			MODE.JUMPING,
			s,
			p.walking_speed,
			p.sprinting_speed,
			p.crouching_speed,
			p.can_bunnyhop,
			p.lerp_speed,
			dt
		)
		if (
			p.bunny_hop_enabled
			and s.on_wall
			and JumpRule.hits_wall(s.direction, s.wall_normal, p.bunny_hop_wall_slide_angle)
		):
			s.bunny_hop_speed = p.sprinting_speed
	var falling_speed := s.main_velocity.dot(-s.gravity_vector.normalized())
	if p.landing_enabled and not s.on_floor and falling_speed <= p.free_fall_min_velocity:
		s.mode = MODE.FREE_FALL


func _ground(s: MotorState, p: LegacyLocomotionSettings, cmd: ActorCommand, dt: float) -> void:
	s.main_velocity.y = 0
	s.gravity_vec = Vector3.ZERO
	if p.landing_enabled:
		if p.fall_damage > 0 and s.last_velocity.y <= p.fall_damage_threshold:
			damage = int(p.fall_damage * s.last_velocity.y / p.fall_damage_threshold)
		landing = LandingRollRule.classify(
			s.last_velocity.y, p.landing_min_roll_velocity, p.landing_min_velocity
		)
		if LandingRollRule.starts(landing, p.disable_roll_anim):
			LandingRollRule.begin(s, p.roll_duration_ticks, p.posture_enabled)
			return
	var sprint := cmd.is_held(p.sprint_wire)
	var crouched := s.posture == POSTURE.CROUCHING
	if (
		p.slide_enabled
		and (
			s.was_sliding
			or SlideRule.from_jump(
				s.was_jumping,
				s.jumped_from_slide,
				sprint,
				s.is_sprinting_in_airborne,
				crouched,
				s.jumped_from_crouch
			)
		)
	):
		SlideRule.start(s, p.slide_duration)
	s.is_sprinting_in_airborne = false
	ground_effects = true
	match s.mode:
		MODE.IDLE:
			if not s.main_velocity.is_equal_approx(Vector3.ZERO):
				s.mode = MODE.SNEAKING if crouched else MODE.WALKING
		MODE.WALKING:
			if SprintStaminaRule.can_start_sprint(
				false, sprint, s.has_stamina, s.stamina, p.admit_without_spend
			):
				s.mode = MODE.SPRINTING
			else:
				cadence_mode = MODE.WALKING
				s.current_speed = GroundMovementRule.speed(
					s.mode,
					s,
					p.walking_speed,
					p.sprinting_speed,
					p.crouching_speed,
					p.can_bunnyhop,
					p.lerp_speed,
					dt
				)
		MODE.SPRINTING:
			if (
				not sprint
				or (
					SprintStaminaRule.sprint(s.has_stamina, s.stamina)
					!= SprintStaminaRule.Sprint.ACTIVE
				)
			):
				if p.bunny_hop_enabled:
					s.bunny_hop_speed = p.sprinting_speed
				s.mode = MODE.WALKING
			else:
				cadence_mode = MODE.SPRINTING
				if p.bunny_hop_enabled and p.can_bunnyhop:
					s.bunny_hop_speed = p.sprinting_speed
				s.current_speed = GroundMovementRule.speed(
					s.mode,
					s,
					p.walking_speed,
					p.sprinting_speed,
					p.crouching_speed,
					p.can_bunnyhop,
					p.lerp_speed,
					dt
				)
		MODE.SNEAKING:
			cadence_mode = MODE.SNEAKING
			s.current_speed = GroundMovementRule.speed(
				s.mode,
				s,
				p.walking_speed,
				p.sprinting_speed,
				p.crouching_speed,
				p.can_bunnyhop,
				p.lerp_speed,
				dt
			)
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
