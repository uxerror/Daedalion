extends RefCounted
## Same bounded primitive in the historical and obstruction spaces.

const MELEE_RADIUS := 0.08


static func first(
	space: PhysicsDirectSpaceState3D, start: Vector3, end: Vector3, exclude: Array[RID], melee: bool
) -> Dictionary:
	if melee:
		return _sweep(space, start, end, exclude)
	var ray := PhysicsRayQueryParameters3D.create(start, end)
	ray.exclude = exclude
	ray.hit_from_inside = true
	var point := PhysicsPointQueryParameters3D.new()
	point.position = start
	point.exclude = exclude
	var inside := space.intersect_point(point, 1)
	if not inside.is_empty():
		var contact := inside[0]
		contact.merge({"position": start, "normal": Vector3.ZERO, "distance": 0.0})
		return contact
	var result := space.intersect_ray(ray)
	if not result.is_empty():
		result.distance = start.distance_to(result.position)
	return result


static func _sweep(
	space: PhysicsDirectSpaceState3D, start: Vector3, end: Vector3, exclude: Array[RID]
) -> Dictionary:
	var sphere := SphereShape3D.new()
	sphere.radius = MELEE_RADIUS
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.exclude = exclude
	query.transform.origin = start
	var distance := 0.0
	var contact := space.get_rest_info(query)
	if contact.is_empty():
		var motion := end - start
		query.motion = motion
		var limits := space.cast_motion(query)
		if limits.size() < 2 or limits[0] >= 1.0:
			return {}
		distance = limits[0] * motion.length()
		query.motion = Vector3.ZERO
		query.transform.origin = start + motion * limits[1]
		contact = space.get_rest_info(query)
	if not contact.is_empty():
		contact.position = contact.point
		contact.distance = distance
		contact.collider = instance_from_id(contact.collider_id) if contact.collider_id else null
	return contact
