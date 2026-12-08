class_name PostureClearanceProbe
extends RefCounted

var query := PhysicsShapeQueryParameters3D.new()
var offset := Transform3D.IDENTITY
var sweep := Vector3.ZERO


func blocked(space: PhysicsDirectSpaceState3D, pose: Transform3D) -> bool:
	query.transform = pose * offset
	query.motion = Vector3.ZERO
	if not space.intersect_shape(query, 1).is_empty():
		return true
	if sweep.is_zero_approx():
		return false
	query.motion = query.transform.basis * sweep
	return space.cast_motion(query)[0] < 1.0
