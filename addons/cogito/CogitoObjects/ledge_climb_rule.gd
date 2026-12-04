class_name LedgeClimbRule
extends RefCounted


static func rising(center_y: float, target_y: float, tall: float, low: float) -> bool:
	return center_y + ((tall - (2 * low)) + low / 2) < target_y


static func below_lip(center_y: float, target_y: float, low: float, clearance: float) -> bool:
	return center_y - (low / 2 + clearance) < target_y


static func destination(target: Vector3, low: float) -> Vector3:
	return target + Vector3(0, low / 2, 0)


static func reached(center: Vector3, destination_point: Vector3) -> bool:
	return destination_point.distance_to(center) < 0.1
