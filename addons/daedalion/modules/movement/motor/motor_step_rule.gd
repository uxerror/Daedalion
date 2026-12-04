class_name MotorStepRule
extends RefCounted
## Fixed-delta phases. Inputs are values observed at the corresponding chart callback.
## Keep the requested solver velocity across stair queries. A successful stair can
## damp the momentum carried into the following tick without changing that request.

enum Landing { NONE, LAND, HARD }


## Fill only the three motion outputs. Input and output may be the same scratch record.
static func request_motion(
	state: MotorState, control: bool, dt: float, out_state: MotorState
) -> void:
	var result := GroundMovementRule.accelerate(
		state.main_velocity,
		state.direction,
		state.current_speed * state.speed_multiplier,
		dt * state.current_lerp_speed,
		control
	)
	out_state.main_velocity = result
	out_state.last_velocity = result
	out_state.requested_velocity = with_gravity(result, state.gravity_vec)


## Advanced retains only the vertical platform component in its explicit jump momentum.
static func platform_takeoff(velocity: Vector3, policy: int) -> Vector3:
	if policy == CharacterBody3D.PLATFORM_ON_LEAVE_DO_NOTHING:
		return Vector3.ZERO
	return Vector3.UP * velocity.y


static func with_gravity(momentum: Vector3, accumulator: Vector3) -> Vector3:
	return momentum + accumulator


static func gravity_delta(axis: Vector3, magnitude: float, dt: float) -> Vector3:
	return axis * magnitude * dt


## Post-solve air phase. Floor transitions, slide audio and water checks belong to the adapter.
static func finish_air(
	state: MotorState,
	ceiling: bool,
	sprint: bool,
	sprint_speed: float,
	dt: float,
	out_state: MotorState
) -> void:
	var momentum := state.main_velocity
	if ceiling:
		momentum.y = 0
	out_state.main_velocity = momentum
	out_state.gravity_vec = gravity_delta(state.gravity_vector, state.gravity, dt)
	var air_sprint := state.was_sprinting and sprint
	out_state.was_sprinting = air_sprint
	out_state.is_sprinting_in_airborne = air_sprint
	out_state.bunny_hop_speed = state.bunny_hop_speed if air_sprint else sprint_speed


static func air_heading(previous: Vector3, body_basis: Basis, axes: Vector2) -> Vector3:
	return heading(body_basis, axes) if axes != Vector2.ZERO else previous


static func heading(body_basis: Basis, axes: Vector2) -> Vector3:
	return (body_basis * Vector3(axes.x, 0, axes.y)).normalized()


static func approach(value: float, target: float, dt: float, rate: float) -> float:
	return lerpf(value, target, dt * rate)


static func landing(vertical_speed: float, roll_limit: float, landing_limit: float) -> Landing:
	if vertical_speed <= roll_limit:
		return Landing.HARD
	if vertical_speed <= landing_limit:
		return Landing.LAND
	return Landing.NONE


## Steering in a gravity plane preserves momentum along its normal.
static func request_air_motion(s: MotorState, control: bool, dt: float) -> void:
	if s.gravity_vector == Vector3.DOWN or s.gravity_vector.is_zero_approx():
		request_motion(s, control, dt, s)
		return
	# Apply steering in the plane perpendicular to gravity. Keep fall momentum.
	var axis := s.gravity_vector.normalized()
	var along := s.main_velocity.project(axis)
	var target := s.direction * s.current_speed * s.speed_multiplier if control else Vector3.ZERO
	s.main_velocity = (
		along + s.main_velocity.slide(axis).lerp(target.slide(axis), dt * s.current_lerp_speed)
	)
	s.last_velocity = s.main_velocity
	s.requested_velocity = s.main_velocity + s.gravity_vec
