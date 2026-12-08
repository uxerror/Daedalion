class_name LandingRollRule
extends RefCounted

enum Landing { NONE, LAND, HARD }


static func classify(vertical_speed: float, roll_limit: float, landing_limit: float) -> Landing:
	if vertical_speed <= roll_limit:
		return Landing.HARD
	if vertical_speed <= landing_limit:
		return Landing.LAND
	return Landing.NONE


static func remaining(ticks: int) -> int:
	return maxi(0, ticks - 1)


static func phase(ticks: int, duration: int) -> float:
	return clampf(1.0 - float(ticks) / maxi(1, duration), 0.0, 1.0)


static func starts(impact: Landing, disabled: bool) -> bool:
	return impact == Landing.HARD and not disabled


static func exit_event(was_standing: bool) -> StringName:
	return &"stand_up" if was_standing else &"grounded"


static func begin(s: MotorState, duration: int, posture_enabled := true) -> void:
	s.was_standing = posture_enabled and s.posture == MotorState.Posture.STANDING
	s.is_sprinting_in_airborne = false
	s.mode = MotorState.Mode.ROLLING
	s.roll_ticks = duration
	if posture_enabled:
		s.try_crouch = true
		s.posture = MotorState.Posture.CROUCHING
		s.standing_shape = false
		s.crouching_shape = true


static func finished(fixed: bool, ticks: int, animation_finished: bool) -> bool:
	return ticks == 0 if fixed else animation_finished
