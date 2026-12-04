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
