class_name StairSurfaceProbe
extends RefCounted


## At a shallow Jolt box edge the declared top face may be within this step.
static func contact_rise(
	hit: PhysicsTestMotionResult3D,
	player_hull: CollisionShape3D,
	origin_y: float,
	height: float,
	max_slope: float,
	rising: bool,
	flat_top: bool,
	query_top := Vector3.INF,
	query_up := Vector3.UP
) -> float:
	var normal := hit.get_collision_normal()
	var climb := StairStepRule.rise(normal, hit.get_remainder(), max_slope)
	var body := hit.get_collider() as CollisionObject3D
	if rising and (body is RigidBody3D or flat_top):
		# A jump clears a prop with its vertical velocity. An air stair here can
		# add a whole STEP_HEIGHT at a barrel rim and change which side lands.
		return NAN
	if not flat_top or not is_nan(climb) or normal.y <= 0 or not player_hull.shape is BoxShape3D:
		return climb
	var owner_id := body.shape_find_owner(hit.get_collider_shape())
	var hull := body.shape_owner_get_owner(owner_id) as CollisionShape3D
	if hull and hull.shape is BoxShape3D:
		var up := query_up
		var top := query_top
		if not top.is_finite():
			up = hull.global_basis.y.normalized()
			top = hull.to_global(Vector3.UP * (hull.shape as BoxShape3D).size.y * 0.5)
		var half_height := (player_hull.shape as BoxShape3D).size.y * 0.5
		var feet_y := origin_y + player_hull.position.y - half_height
		var lift := top.y - feet_y
		if up.angle_to(Vector3.UP) <= deg_to_rad(max_slope) and lift > 0 and lift <= height:
			climb = lift
	return climb
