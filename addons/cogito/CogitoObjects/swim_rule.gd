class_name SwimRule
extends RefCounted


static func eye_height(current: float, submerged: bool, weight: float) -> float:
	return lerpf(current, -0.01 if submerged else 0.01, weight * 1.5)


static func heading(
	aim: Basis, axes: Vector2, rise: bool, dive: bool, grounded: bool, submerged: bool
) -> Vector3:
	var result := aim * Vector3(axes.x, 0, axes.y).normalized()
	if rise:
		result.y = 1
	elif dive and not grounded:
		result.y = -1
	if not submerged and result.dot(Vector3.UP) > 0:
		result = result.slide(Vector3.UP)
	return result.normalized()


static func velocity(
	momentum: Vector3, direction: Vector3, speed: float, weight: float, sink: float
) -> Vector3:
	var result := momentum.lerp(direction * speed, weight)
	result.y -= sink
	return result
