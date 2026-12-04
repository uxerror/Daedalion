class_name MotorPostureRule
extends RefCounted


static func latch(previous: bool, toggle: bool, crouch_held: bool, pressed := false) -> bool:
	if toggle:
		return not previous if pressed else previous
	return crouch_held


static func crouch_requested(latched: bool, clearance_blocked: bool) -> bool:
	return latched or clearance_blocked


static func head_height(
	height: float, crouched: bool, depth: float, dt: float, rate: float
) -> float:
	return MotorStepRule.approach(height, depth if crouched else 0.0, dt, rate)


static func tall_shape_ready(height: float, crouching_depth: float) -> bool:
	return height > crouching_depth / 4
