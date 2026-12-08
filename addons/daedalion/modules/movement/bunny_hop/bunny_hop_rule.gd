class_name BunnyHopRule
extends RefCounted


## The two scalar results retain float64 precision, even when out_state aliases state.
static func sprint_takeoff(
	state: MotorState,
	base_speed: float,
	acceleration: float,
	limit: float,
	enabled: bool,
	lerp_speed: float,
	dt: float,
	out_state: MotorState
) -> void:
	var takeoff_speed := state.current_speed
	var hop := state.bunny_hop_speed
	if takeoff_speed < hop - 0.2:
		takeoff_speed = MotorStepRule.approach(takeoff_speed, hop, dt, lerp_speed)
	elif enabled:
		hop = clampf(hop + acceleration, base_speed, limit)
		takeoff_speed = hop
	else:
		takeoff_speed = base_speed
	out_state.bunny_hop_speed = hop
	out_state.current_speed = takeoff_speed
