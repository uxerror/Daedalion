class_name LegacyGroundRule
extends RefCounted


static func speed(
	mode: MotorState.Mode, state: MotorState, profile: LegacyLocomotionSettings, dt: float
) -> float:
	var target := profile.walking_speed
	match mode:
		MotorState.Mode.SPRINTING:
			target = state.bunny_hop_speed if profile.can_bunnyhop else profile.sprinting_speed
		MotorState.Mode.SNEAKING:
			target = profile.crouching_speed
		MotorState.Mode.JUMPING:
			target = state.jump_target_speed
	return MotorStepRule.approach(state.current_speed, target, dt, profile.lerp_speed)


## The two scalar results retain float64 precision, even when out_state aliases state.
static func sprint_takeoff(
	state: MotorState, profile: LegacyLocomotionSettings, dt: float, out_state: MotorState
) -> void:
	var takeoff_speed := state.current_speed
	var hop := state.bunny_hop_speed
	if takeoff_speed < hop - 0.2:
		takeoff_speed = MotorStepRule.approach(takeoff_speed, hop, dt, profile.lerp_speed)
	elif profile.can_bunnyhop:
		hop = clampf(
			hop + profile.bunny_hop_acceleration, profile.sprinting_speed, profile.max_speed
		)
		takeoff_speed = hop
	else:
		takeoff_speed = profile.sprinting_speed
	out_state.bunny_hop_speed = hop
	out_state.current_speed = takeoff_speed
