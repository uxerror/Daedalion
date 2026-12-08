class_name StaminaReplayRule
extends RefCounted


static func advance(
	s: MotorState,
	b: StaminaSettings,
	locked: bool,
	slope_exhaustion: bool,
	walk_speed: float,
	jump: bool,
	height: float,
	dt: float
) -> void:
	if jump and not locked:
		s.stamina = maxf(0, s.stamina - b.jump_cost)
	if not s.regen_stopped:
		s.regen_remaining -= dt
		if s.regen_remaining <= 0.000001:
			s.regen_remaining = 0
			s.regen_stopped = true
			s.regen_active = s.stamina < b.value_max
	if s.regen_active:
		if not locked:
			s.stamina = minf(
				b.value_max, s.stamina + SprintStaminaRule.amount(b.stamina_regen_speed, dt)
			)
		s.regen_active = s.stamina < b.value_max
	var sprint := s.mode == MotorState.Mode.SPRINTING
	if sprint and SprintStaminaRule.spends_on_run(s.current_speed, walk_speed, s.velocity):
		s.regen_remaining = 0
		s.regen_stopped = true
		s.regen_active = false
		var rate := b.run_exhaustion_speed
		if slope_exhaustion:
			rate = SprintStaminaRule.run_rate(
				s.floor_normal,
				s.main_velocity,
				height,
				s.previous_y,
				b.step_slope_multiplier,
				rate,
				b.uphill_run_exhaustion_max_speed,
				b.downhill_run_exhaustion_max_speed
			)
		if not locked:
			s.stamina = maxf(0, s.stamina - SprintStaminaRule.amount(rate, dt))
	s.previous_y = height
	if s.regen_stopped and not s.regen_active and not sprint and s.stamina < b.value_max:
		s.regen_stopped = false
		s.regen_remaining = b.regenerate_after
