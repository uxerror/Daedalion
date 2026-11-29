extends GdUnitTestSuite
## Section 3 of netsim-plan.md. All temporary bodies live in their own scheduled Jolt space.

const STATES := [
	PhysicsServer3D.BODY_STATE_TRANSFORM,
	PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY,
	PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY,
	PhysicsServer3D.BODY_STATE_SLEEPING,
]
var _world: World3D
var _resources: Array[RID] = []


func before_test() -> void:
	_world = World3D.new()
	PhysicsServer3D.space_set_active(_world.space, true)


func after_test() -> void:
	_resources.reverse()
	for rid in _resources:
		PhysicsServer3D.free_rid(rid)
	_resources.clear()
	_world = null


func _box(mode: PhysicsServer3D.BodyMode, point: Vector3, half := Vector3.ONE * 0.5) -> RID:
	var shape := PhysicsServer3D.box_shape_create()
	_resources.append(shape)
	PhysicsServer3D.shape_set_data(shape, half)
	var rid := PhysicsServer3D.body_create()
	_resources.append(rid)
	PhysicsServer3D.body_set_mode(rid, mode)
	PhysicsServer3D.body_add_shape(rid, shape)
	PhysicsServer3D.body_set_state(
		rid, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, point)
	)
	PhysicsServer3D.body_set_space(rid, _world.space)
	return rid


func _state(rid: RID) -> Array:
	var state := []
	for field: PhysicsServer3D.BodyState in STATES:
		state.append(PhysicsServer3D.body_get_state(rid, field))
	return state


func _ray(x: float) -> RID:
	var query := PhysicsRayQueryParameters3D.create(Vector3(x, 2, 0), Vector3(x, -2, 0))
	return _world.direct_space_state.intersect_ray(query).get("rid", RID())


func test_private_spaces_only_advance_on_engine_ticks() -> void:
	assert_int(Engine.physics_ticks_per_second).is_equal(60)
	assert_bool(ProjectSettings.get_setting("physics/common/physics_interpolation")).is_false()
	var second := World3D.new()
	assert_bool(second.space.is_valid() and _world.space.is_valid()).is_true()
	assert_that(second.space).is_not_equal(_world.space)
	for method: String in ["space_step", "step", "_step"]:
		assert_bool(PhysicsServer3D.has_method(method)).is_false()
	var falling := _box(PhysicsServer3D.BODY_MODE_RIGID, Vector3.UP * 12)
	for tick in 5:
		await get_tree().physics_frame
	var original: Transform3D = _state(falling)[0]
	for tick in 24:
		PhysicsServer3D.space_set_active(_world.space, false)
		PhysicsServer3D.space_set_active(_world.space, true)
	assert_that(_state(falling)[0]).is_equal(original)
	await get_tree().physics_frame
	var later: Transform3D = _state(falling)[0]
	assert_float(later.origin.y).is_less(original.origin.y)


func test_static_queries_update_in_callback_kinematic_targets_wait() -> void:
	var fixed := _box(PhysicsServer3D.BODY_MODE_STATIC, Vector3.ZERO)
	var kinematic := _box(PhysicsServer3D.BODY_MODE_KINEMATIC, Vector3.RIGHT * 5)
	await get_tree().physics_frame
	for step in range(1, 4):
		var pose := Transform3D(Basis.IDENTITY, Vector3.RIGHT * step)
		PhysicsServer3D.body_set_state(fixed, PhysicsServer3D.BODY_STATE_TRANSFORM, pose)
		assert_that(_ray(step - 1)).is_equal(RID())
		assert_that(_ray(step)).is_equal(fixed)
		pose.origin.x += 5
		PhysicsServer3D.body_set_state(kinematic, PhysicsServer3D.BODY_STATE_TRANSFORM, pose)
		var actual: Transform3D = _state(kinematic)[0]
		assert_float(actual.origin.x).is_equal(5.0)
		assert_that(_ray(5)).is_equal(kinematic)
		assert_that(_ray(step + 5)).is_equal(RID())


func test_character_sweeps_share_one_tick_and_floor_flag_survives_teleport() -> void:
	var viewport := SubViewport.new()
	viewport.world_3d = _world
	add_child(viewport)
	_box(PhysicsServer3D.BODY_MODE_STATIC, Vector3.DOWN * 0.5, Vector3(8, 0.5, 8))
	var actor := CharacterBody3D.new()
	actor.position.y = 1.001
	var hull := CollisionShape3D.new()
	hull.shape = CapsuleShape3D.new()
	actor.add_child(hull)
	viewport.add_child(actor)
	await get_tree().physics_frame
	for step in range(1, 4):
		actor.velocity = Vector3(6, -1, 0)
		actor.move_and_slide()
		assert_float(actor.position.x).is_equal_approx(step * 0.1, 0.0001)
		assert_bool(actor.is_on_floor()).is_true()
	actor.position.y += 4
	assert_bool(actor.is_on_floor()).is_true()
	actor.move_and_slide()
	assert_bool(actor.is_on_floor()).is_false()
	viewport.free()


func test_public_restore_free_and_stacked_boxes() -> void:
	_box(PhysicsServer3D.BODY_MODE_STATIC, Vector3.DOWN * 0.5, Vector3(12, 0.5, 12))
	var bodies := [
		_box(PhysicsServer3D.BODY_MODE_RIGID, Vector3.UP * 12),
		_box(PhysicsServer3D.BODY_MODE_RIGID, Vector3(4, 0.5, 0)),
		_box(PhysicsServer3D.BODY_MODE_RIGID, Vector3(4.12, 1.5, 0)),
	]
	PhysicsServer3D.body_set_state(
		bodies[2], PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3(0.05, 0.2, 0.1)
	)
	for tick in 5:
		await get_tree().physics_frame
	var saved := bodies.map(_state)
	var trace := []
	for tick in 20:
		await get_tree().physics_frame
		trace.append(bodies.map(_state))
	for index in bodies.size():
		for field in STATES.size():
			PhysicsServer3D.body_set_state(bodies[index], STATES[field], saved[index][field])
	var exact := [0, 0, 0]
	var max_mm := [0.0, 0.0, 0.0]
	for tick in 20:
		await get_tree().physics_frame
		for index in bodies.size():
			var state := _state(bodies[index])
			var expected: Array = trace[tick][index]
			exact[index] += int(var_to_bytes(state) == var_to_bytes(expected))
			var error: float = state[0].origin.distance_to(expected[0].origin)
			max_mm[index] = maxf(max_mm[index], error * 1000)
	print("NS0 RESTORE exact=", exact, " max_mm=", max_mm)
	assert_array(exact).contains_exactly([20, 0, 0])
	for mm: float in max_mm:
		assert_float(mm).is_less_equal(0.3)


func test_swept_fallback_cost(_timeout := 30000) -> void:
	_box(PhysicsServer3D.BODY_MODE_STATIC, Vector3.DOWN * 0.5, Vector3(40, 0.5, 40))
	var bodies: Array[RID] = []
	var params := PhysicsTestMotionParameters3D.new()
	var result := PhysicsTestMotionResult3D.new()
	await get_tree().physics_frame
	for count: int in [1, 5, 20]:
		while bodies.size() < count:
			bodies.append(
				_box(PhysicsServer3D.BODY_MODE_STATIC, Vector3.RIGHT * bodies.size() * 1.5)
			)
		var timings := PackedInt64Array()
		var reference := PackedByteArray()
		for batch in 272:
			var poses: Array[Transform3D] = []
			for i in count:
				poses.append(Transform3D(Basis.IDENTITY, Vector3(i * 1.5, 0.501, 0)))
				PhysicsServer3D.body_set_state(
					bodies[i], PhysicsServer3D.BODY_STATE_TRANSFORM, poses[i]
				)
			var hits := 0
			var started := Time.get_ticks_usec()
			for tick in 12:
				for i in count:
					params.from = poses[i]
					params.motion = Vector3.DOWN * 0.03
					hits += int(PhysicsServer3D.body_test_motion(bodies[i], params, result))
					params.from.origin += result.get_travel()
					params.motion = Vector3.BACK * 0.03
					PhysicsServer3D.body_test_motion(bodies[i], params, result)
					poses[i] = params.from.translated(result.get_travel())
					PhysicsServer3D.body_set_state(
						bodies[i], PhysicsServer3D.BODY_STATE_TRANSFORM, poses[i]
					)
			var elapsed := Time.get_ticks_usec() - started
			if batch >= 32:
				timings.append(elapsed)
			if batch == 0:
				reference = var_to_bytes(poses)
			assert_int(hits).is_equal(count * 12)
			assert_that(var_to_bytes(poses)).is_equal(reference)
		timings.sort()
		print("NS0 SWEEP K=", count, " us p50/p95=", timings[119], "/", timings[227])
		assert_int(timings[227]).is_less(100000)
