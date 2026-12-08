class_name StairSweepProbe
extends RefCounted
## Queries the active shape at a candidate height. Live and historical solvers supply
## their own RID, exclusions and margin. A query never commits the body transform.

var hit: PhysicsTestMotionResult3D
var params: PhysicsTestMotionParameters3D
var forward: Vector3
var flat_top_tag: StringName


func _init(
	parameters: PhysicsTestMotionParameters3D = null, result: PhysicsTestMotionResult3D = null
) -> void:
	params = parameters if parameters else PhysicsTestMotionParameters3D.new()
	hit = result if result else PhysicsTestMotionResult3D.new()


func reach(
	body: RID, pose: Transform3D, motion: Vector3, height: Vector3, up: bool, wall_margin: float
) -> bool:
	forward = motion
	if up:
		if _sweep(body, pose, height, false) and hit.get_collision_normal().y < 0:
			return false
		pose.origin += height
	if _sweep(body, pose, forward, not up):
		var wall := hit.get_collision_normal()
		if not up and not is_zero_approx(wall.y):
			return false
		pose.origin += wall * wall_margin
		forward = forward.slide(wall)
		if _sweep(body, pose, forward, not up):
			return false
	pose.origin += forward
	return _sweep(body, pose, -height, not up)


func _sweep(body: RID, pose: Transform3D, motion: Vector3, recovery: bool) -> bool:
	params.from = pose
	params.motion = motion
	params.recovery_as_collision = recovery
	return PhysicsServer3D.body_test_motion(body, params, hit)


func sample(
	body: RID,
	hull: CollisionShape3D,
	pose: Transform3D,
	motion: Vector3,
	height: Vector3,
	allow_descent: bool,
	settings: StairsSettings,
	result: MotorStepResult
) -> bool:
	if motion.y >= 0:
		for i in settings.step_check_count:
			var step := StairStepRule.candidate(height, i, settings.step_check_count)
			if not reach(body, pose, motion, step, true, settings.wall_margin):
				continue
			var collider := hit.get_collider()
			var flat := (
				not flat_top_tag.is_empty() and collider != null and collider.has_meta(flat_top_tag)
			)
			var rise := StairSurfaceProbe.contact_rise(
				hit,
				hull,
				params.from.origin.y - step.y,
				step.y,
				settings.step_max_slope_degree,
				motion.y > 0,
				flat
			)
			if not is_nan(rise):
				result.is_step_up = true
				result.diff_position.y = rise
				result.normal = hit.get_collision_normal()
				return true
	if allow_descent and reach(body, pose, motion, height, false, settings.wall_margin):
		var drop := StairStepRule.descent(
			hit.get_collision_normal(),
			hit.get_travel(),
			settings.step_down_margin,
			settings.step_max_slope_degree
		)
		if not is_nan(drop):
			result.is_step_up = false
			result.diff_position.y = drop
			result.normal = hit.get_collision_normal()
			return true
	return false
