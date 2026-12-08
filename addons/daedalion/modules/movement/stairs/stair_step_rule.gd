class_name StairStepRule
extends RefCounted


static func search_height(
	air: bool, air_steps: bool, ground: Vector3, airborne: Vector3
) -> Vector3:
	return airborne if air and air_steps else ground


static func candidate(height: Vector3, index: int, count: int) -> Vector3:
	return height - index * (height / count)


static func along_wall(velocity: Vector3, dt: float, normal: Vector3) -> Vector3:
	return (velocity * dt).slide(normal)


## Each sweep returns its own normal and either remainder (up) or travel (down).
## NAN rejects the candidate and lets the adapter continue its ordered search.
static func rise(normal: Vector3, remainder: Vector3, max_slope: float) -> float:
	if normal.angle_to(Vector3.UP) <= deg_to_rad(max_slope):
		return -remainder.y
	return NAN


static func descent(normal: Vector3, travel: Vector3, margin: float, max_slope: float) -> float:
	if travel.y < -margin and normal.angle_to(Vector3.UP) <= deg_to_rad(max_slope):
		return travel.y
	return NAN


static func damp_momentum(
	step_up: bool, air_steps: bool, airborne: bool, direction: Vector3, normal: Vector3
) -> bool:
	return step_up and air_steps and (airborne or direction.dot(normal) > 0)


static func finish(
	s: MotorState,
	stair: Vector3,
	normal: Vector3,
	step_up: bool,
	camera_lerp: float,
	lerp_speed: float,
	damping: float,
	dt: float
) -> void:
	if stair != Vector3.ZERO:
		s.head_offset = stair
		s.head_position -= s.head_offset
		s.head_position.y = MotorStepRule.approach(s.head_position.y, 0.0, dt, camera_lerp)
	else:
		s.head_offset = s.head_offset.lerp(Vector3.ZERO, dt * lerp_speed)
	if damp_momentum(step_up, s.air_steps_enabled, s.is_in_air, s.direction, normal):
		s.main_velocity *= damping
		s.gravity_vec *= damping
