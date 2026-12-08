class_name GroundMovementRule
extends RefCounted


## Horizontal acceleration retains the vertical component of the incoming momentum.
static func accelerate(
	momentum: Vector3, direction: Vector3, speed: float, weight: float, control: bool
) -> Vector3:
	var result := momentum
	if direction and control:
		result.x = lerpf(result.x, direction.x * speed, weight)
		result.z = lerpf(result.z, direction.z * speed, weight)
	else:
		result.x = lerpf(result.x, 0.0, weight)
		result.z = lerpf(result.z, 0.0, weight)
	return result


static func speed(
	mode: MotorState.Mode,
	state: MotorState,
	walk_speed: float,
	sprint_speed: float,
	crouch_speed: float,
	bunny_hop: bool,
	lerp_speed: float,
	dt: float
) -> float:
	var target := walk_speed
	match mode:
		MotorState.Mode.SPRINTING:
			target = state.bunny_hop_speed if bunny_hop else sprint_speed
		MotorState.Mode.SNEAKING:
			target = crouch_speed
		MotorState.Mode.JUMPING:
			target = state.jump_target_speed
	return MotorStepRule.approach(state.current_speed, target, dt, lerp_speed)
