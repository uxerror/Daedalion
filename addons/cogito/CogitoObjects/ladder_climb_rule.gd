class_name LadderClimbRule
extends RefCounted


static func accepts(aim: Basis, outward: Vector3) -> bool:
	return aim.z.dot(Vector3.UP) > 0.5 or aim.z.dot(outward) >= 0.33


static func heading(body: Basis, aim: Basis, axes: Vector2) -> Vector3:
	var vertical := axes.y if aim.z.dot(Vector3.UP) > 0.5 else -axes.y
	return (body * Vector3(axes.x, vertical, 0)).normalized()


static func speed(axes: Vector2, sprint: bool, stamina: float, normal: float, fast: float) -> float:
	return fast if sprint and axes.length_squared() > 0.1 and stamina > 0 else normal


static func jumping(body: Basis, axes: Vector2, outward: Vector3) -> bool:
	var horizontal := MotorStepRule.heading(body, axes)
	return horizontal != Vector3.ZERO and horizontal.dot(outward) >= 0
