class_name SlideAbility
extends MotorAbility

var _sprint_wire: int


func _init() -> void:
	module_id = &"movement.slide"
	parameters = SlideSettings.new()


func bind_motor(layout: ResolvedProfile) -> void:
	_sprint_wire = layout.action_wires[&"movement_sprint"]


func tick_mode(_at: int, dt: float) -> void:
	var s := motor.state
	if motor.prior_mode == MotorState.Mode.ROLLING:
		return
	var settings := parameters as SlideSettings
	var jumping := s.mode == MotorState.Mode.JUMPING
	var low := s.posture == MotorState.Posture.CROUCHING
	if jumping:
		s.jumped_from_slide = false
	s.slide_remaining = maxf(0, s.slide_remaining - dt)
	if s.was_sliding and not low:
		s.slide_remaining = 0
	s.slide_stopped = s.slide_remaining <= 0
	if motor.prior_mode == MotorState.Mode.SPRINTING and low and s.on_floor:
		s.input_direction = motor.command.move
		SlideRule.start(s, settings.slide_duration)
	elif motor.prior_mode != MotorState.Mode.SLIDING:
		return
	if not low:
		s.slide_remaining = 0
		s.slide_stopped = true
		if jumping:
			return
	if not s.on_floor:
		s.was_sliding = true
		return
	var speed := SlideRule.speed(s.slide_remaining, settings.slide_duration, settings.sliding_speed)
	if jumping:
		s.mode = MotorState.Mode.JUMPING
		s.jumped_from_slide = true
		s.jump_target_speed = speed
		motor.intent_speed = speed
		motor.intent_jump = JumpRule.slide_velocity(
			motor.settings.jump_velocity, settings.slide_jump_mod
		)
		s.slide_remaining = 0
		s.slide_stopped = true
		s.try_crouch = false
		return
	var action := SlideRule.action(
		motor.command.move, motor.command.is_held(_sprint_wire), s.slide_stopped, not low
	)
	if action == SlideRule.Action.CONTINUE:
		s.mode = MotorState.Mode.SLIDING
		motor.intent_speed = speed
		motor.intent_axes = s.slide_vector
	else:
		_exit_slide(s, action)


func _exit_slide(s: MotorState, action: SlideRule.Action) -> void:
	match action:
		SlideRule.Action.IDLE:
			s.mode = MotorState.Mode.IDLE
		SlideRule.Action.WALK:
			s.mode = MotorState.Mode.WALKING
			motor.intent_speed = motor.settings.walking_speed
		SlideRule.Action.SNEAK:
			s.mode = MotorState.Mode.SNEAKING
	s.was_sliding = false
	s.slide_remaining = 0
	s.slide_stopped = true


func tick_contacts(_at: int, _dt: float) -> void:
	var s := motor.state
	if s.mode == MotorState.Mode.ROLLING or motor.prior_mode == MotorState.Mode.ROLLING:
		if s.was_sliding:
			s.was_sliding = false
			s.slide_remaining = 0
			s.slide_stopped = true
		s.was_jumping = false
		return
	if not s.on_floor:
		return
	var sprint := motor.command.is_held(_sprint_wire)
	var low := s.posture == MotorState.Posture.CROUCHING
	var resume := (
		s.was_sliding
		or SlideRule.from_jump(
			s.was_jumping,
			s.jumped_from_slide,
			sprint,
			s.is_sprinting_in_airborne,
			low,
			s.jumped_from_crouch
		)
	)
	if resume:
		var stopped := not low or (s.was_sliding and s.slide_stopped)
		var action := SlideRule.action(motor.command.move, sprint, stopped, not low)
		if action == SlideRule.Action.CONTINUE:
			SlideRule.start(s, (parameters as SlideSettings).slide_duration)
		else:
			_exit_slide(s, action)
	s.was_jumping = false
