class_name LandingRollRule
extends RefCounted


static func remaining(ticks: int) -> int:
	return maxi(0, ticks - 1)


static func phase(ticks: int, duration: int) -> float:
	return clampf(1.0 - float(ticks) / maxi(1, duration), 0.0, 1.0)


static func starts(impact: MotorStepRule.Landing, disabled: bool) -> bool:
	return impact == MotorStepRule.Landing.HARD and not disabled


static func exit_event(was_standing: bool) -> StringName:
	return &"stand_up" if was_standing else &"grounded"
