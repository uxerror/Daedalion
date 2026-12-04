class_name JumpRule
extends RefCounted

enum Eligibility { READY, BLOCKED, EXHAUSTED }


static func eligibility(
	sitting: bool, permitted: bool, affordable: bool, crouched: bool, crouch_jump: bool
) -> Eligibility:
	if sitting or not permitted:
		return Eligibility.BLOCKED
	if not affordable:
		return Eligibility.EXHAUSTED
	return Eligibility.READY if not crouched or crouch_jump else Eligibility.BLOCKED


static func velocity(crouched: bool, standing_speed: float, crouching_speed: float) -> float:
	return crouching_speed if crouched else standing_speed


static func slide_velocity(standing_speed: float, multiplier: float) -> float:
	return standing_speed * multiplier


static func hits_wall(direction: Vector3, normal: Vector3, limit_degrees: int) -> bool:
	return rad_to_deg(direction.angle_to(normal)) > limit_degrees
