class_name SprintStaminaRule
extends RefCounted

enum Sprint { ACTIVE, LOW, EMPTY }


static func can_start_sprint(
	on_ladder: bool, held: bool, present: bool, value: float, admit_without_spend := false
) -> bool:
	return not on_ladder and held and (value > 5 if present else admit_without_spend)


static func sprint(present: bool, value: float) -> Sprint:
	if present and not (value > 0):
		return Sprint.EMPTY
	if present and value <= 0.2:
		return Sprint.LOW
	return Sprint.ACTIVE


static func jump_affordable(present: bool, value: float, cost: float) -> bool:
	return not present or value >= cost


static func spends_on_run(speed: float, walk_speed: float, velocity: Vector3) -> bool:
	return speed > walk_speed and velocity.length() > 0.1


static func run_rate(
	floor_normal: Vector3,
	momentum: Vector3,
	height: float,
	previous_y: float,
	step_multiplier: float,
	base: float,
	uphill: float,
	downhill: float
) -> float:
	var slope := momentum.normalized().dot(floor_normal)
	if is_equal_approx(slope, 0.0):
		if is_equal_approx(height, previous_y):
			return base
		slope = clampf((previous_y - height) * step_multiplier, -1.0, 1.0)
	if slope < 0.0001:
		return lerpf(base, uphill, absf(slope))
	return lerpf(base, downhill, slope)


static func amount(rate: float, dt: float) -> float:
	return rate * dt
