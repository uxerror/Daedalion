extends GdUnitTestSuite

const Body := preload("res://addons/cogito/Networking/net_contact_body.gd")
const World := preload("res://addons/cogito/Networking/net_world_state.gd")

var _level: Node3D
var _previous: Node


func before_test() -> void:
	_previous = get_tree().current_scene
	_level = Node3D.new()
	get_tree().root.add_child(_level)
	get_tree().current_scene = _level


func after_test() -> void:
	get_tree().current_scene = _previous
	_level.free()


func test_offline_room_has_no_query_space() -> void:
	var world := World.new()
	_level.add_child(world)
	assert_bool("contact_space" in world).is_true()
	assert_that(world.get("contact_space")).is_null()


func _box(body: PhysicsBody3D, point: Vector3, size: Vector3) -> void:
	var collider := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	collider.shape = box
	body.add_child(collider)
	body.position = point
	_level.add_child(body)


func test_swept_body_slides_and_stops_on_private_floor() -> void:
	var crate := RigidBody3D.new()
	crate.freeze = true
	_box(crate, Vector3.UP * 2, Vector3.ONE)
	_box(StaticBody3D.new(), Vector3.DOWN * 0.5, Vector3(16, 1, 16))
	var space := World.ContactSpace.new()
	space.bind(_level)
	await get_tree().physics_frame
	var state := Body.new()
	state.capture(crate)
	state.frozen = false
	state.linear = Vector3(2, -120, 0)
	var proxy := space.proxies[crate]
	for tick in 5:
		state.advance(space, proxy, 1.0 / 60)
	assert_float(state.pose.origin.y).is_equal_approx(0.5, 0.002)
	assert_float(state.pose.origin.x).is_greater(0.10)
	assert_float(absf(state.linear.y)).is_less(0.01)
	assert_vector(crate.global_position).is_equal(Vector3.UP * 2)
	var copy := Body.new()
	assert_bool(copy.decode(state.encode())).is_true()
	assert_that(copy.encode()).is_equal(state.encode())
	space.close()


func test_rewind_uses_older_seed_and_never_changes_live_ray() -> void:
	var crate := RigidBody3D.new()
	crate.freeze = true
	_box(crate, Vector3.ZERO, Vector3.ONE)
	var space := World.ContactSpace.new()
	space.bind(_level)
	await get_tree().physics_frame
	var p := space.proxies[crate]
	var live := crate.get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.create(Vector3.UP, Vector3.DOWN)
	for tick in [5, 10]:
		space.observe(
			crate,
			tick,
			Transform3D(Basis.IDENTITY, Vector3.RIGHT * tick),
			Vector3.ZERO,
			Vector3.ZERO,
			true
		)
	for tick in [10, 5, 7, 3]:
		space.prepare(tick)
		var expected := 10 if tick == 10 else (0 if tick < 5 else 5)
		assert_float(p.pose.origin.x).is_equal(float(expected))
		assert_that(live.intersect_ray(ray).get("rid")).is_equal(crate.get_rid())
		var probe := PhysicsRayQueryParameters3D.create(
			ray.from + p.pose.origin, ray.to + p.pose.origin
		)
		var hit := space.world.direct_space_state.intersect_ray(probe)
		assert_that(hit.get("rid")).is_equal(p.rid)
		assert_object(space.by_rid[p.rid].source).is_same(crate)
	crate.free()
	assert_dict(space.by_rid).is_empty()
	space.close()


func test_scripted_queries_do_not_move_live_door() -> void:
	var door := AnimatableBody3D.new()
	_box(door, Vector3.ZERO, Vector3.ONE)
	var motion := World.Support.new(door, 7, false, true)
	door.set_meta(&"cogito_motion", motion)
	var end := Transform3D(Basis.IDENTITY, Vector3.RIGHT * 4)
	motion.install(motion.segment(10, door.transform, end, 4))
	var space := World.ContactSpace.new()
	space.bind(_level)
	await get_tree().physics_frame
	for tick in [14, 11, 13, 10]:
		space.prepare(tick)
		assert_that(space.proxies[door].pose).is_equal(motion.world_pose(tick))
		assert_vector(door.global_position).is_equal(Vector3.ZERO)
	space.close()


func test_angular_clearance_and_initial_overlap_preserve_pose() -> void:
	var crate := RigidBody3D.new()
	crate.freeze = true
	crate.gravity_scale = 0
	_box(crate, Vector3.ZERO, Vector3(4, 0.2, 0.2))
	_box(StaticBody3D.new(), Vector3(1.9, 0, -0.26), Vector3(0.2, 1, 0.2))
	var space := World.ContactSpace.new()
	space.bind(_level)
	await get_tree().physics_frame
	var state := Body.new()
	state.angular = Vector3.UP * 8
	state.advance(space, space.proxies[crate], 1.0 / 60)
	assert_bool(state.blocked).is_true()
	assert_vector(state.angular).is_equal(Vector3.ZERO)
	state.pose.origin = Vector3(1.9, 0, -0.26)
	var embedded := state.pose
	state.linear = Vector3.RIGHT
	state.advance(space, space.proxies[crate], 1.0 / 60)
	assert_that(state.pose).is_equal(embedded)
	assert_bool(state.blocked).is_true()
	space.close()


func test_authority_aggregates_once_and_opposite_or_tangential_pushes_cancel() -> void:
	var push := World.Push.new()
	var crate := RigidBody3D.new()
	_box(crate, Vector3.ZERO, Vector3.ONE)
	var direction := Vector3.RIGHT
	crate.linear_velocity = direction * 0.1
	for actor: StringName in [&"B", &"A", &"A"]:
		var inward := direction if actor == &"A" else -direction
		push.collect(actor, crate, -inward, inward * 4, 4, 1)
	push.collect(&"C", crate, Vector3.BACK, Vector3.RIGHT * 8, 4, 1)
	push.flush()
	assert_int(push.applications).is_zero()
	for i in 3:
		push.collect(&"A", crate, -direction, direction * 4, 4, 1)
	push.flush()
	push.flush()
	assert_int(push.applications).is_equal(1)
	assert_vector(World.Push.impulse(-direction, direction * 4, Vector3.ZERO, 1, 4, 1)).is_equal(
		direction * 0.2
	)


func test_rotating_long_grip_and_fast_translation_stop_at_thin_door() -> void:
	var crate := RigidBody3D.new()
	crate.freeze = true
	crate.gravity_scale = 0
	_box(crate, Vector3.ZERO, Vector3(4, 0.2, 0.08))
	_box(AnimatableBody3D.new(), Vector3.FORWARD * 0.25, Vector3(5, 2, 0.01))
	var space := World.ContactSpace.new()
	space.bind(_level)
	await get_tree().physics_frame
	var state := Body.new()
	state.capture(crate)
	var proxy := space.proxies[crate]
	for tick in 8:
		state.turn(proxy.rid, Vector3.UP * 8)
	var tip := state.pose * Vector3(2, 0, -0.04)
	assert_float(-tip.z).is_between(0.17, 0.25)
	assert_bool(state.blocked).is_true()
	state.pose = Transform3D.IDENTITY
	state.linear = Vector3.FORWARD * 180
	state.sleeping = false
	state.frozen = false
	state.advance(space, proxy, 1.0 / 60)
	assert_float(-state.pose.origin.z + 0.04).is_between(0.24, 0.25)
	space.close()


func test_locked_cylinder_leaves_a_restored_wall_contact_and_sweeps_a_fast_move() -> void:
	var barrel := RigidBody3D.new()
	barrel.freeze = true
	barrel.gravity_scale = 0
	var collider := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = 0.38
	shape.height = 1.0
	collider.shape = shape
	barrel.add_child(collider)
	_level.add_child(barrel)
	_box(StaticBody3D.new(), Vector3.ZERO, Vector3(8, 2, 0.02))
	var space := World.ContactSpace.new()
	space.bind(_level)
	await get_tree().physics_frame
	var state := Body.new()
	state.locked_ccd = true
	state.pose.origin = Vector3(0, 0, 0.34)
	state.linear = Vector3(4, 0, -1)
	state.advance(space, space.proxies[barrel], 1.0 / 60)
	assert_bool(state.blocked).is_false()
	assert_float(state.pose.origin.x).is_greater(0.04)
	assert_float(state.pose.origin.z).is_greater(0.34)
	state.pose.origin = Vector3(0, 0, 1)
	state.linear = Vector3.FORWARD * 150
	state.advance(space, space.proxies[barrel], 1.0 / 60)
	assert_float(state.pose.origin.z).is_between(0.389, 0.392)
	space.close()


func test_discrete_grip_keeps_the_impact_velocity_but_cannot_cross_a_thin_wall() -> void:
	var bar := RigidBody3D.new()
	bar.freeze = true
	_box(bar, Vector3.ZERO, Vector3(1, 0.1, 0.1))
	_box(StaticBody3D.new(), Vector3.FORWARD * 0.15, Vector3(4, 2, 0.02))
	var space := World.ContactSpace.new()
	space.bind(_level)
	await get_tree().physics_frame
	var state := Body.new()
	var proxy := space.proxies[bar]
	var strike := Vector3(2, 0, -8)
	var dt := 1.0 / 60
	for rid: RID in [bar.get_rid(), proxy.rid]:
		assert_vector(state.limit_drive(rid, strike, dt, proxy.shapes[0])).is_equal(strike)
		var limited := state.limit_drive(rid, Vector3.FORWARD * 30, dt, proxy.shapes[0])
		assert_float(-limited.z * dt).is_between(0.089, 0.091)
	space.close()
