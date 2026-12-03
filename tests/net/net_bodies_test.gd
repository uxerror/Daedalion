extends "memory_session_suite.gd"

const Timeline := preload("res://addons/cogito/Networking/net_body_timeline.gd")
const ReleasePresentation := preload("res://addons/cogito/Networking/net_release_presentation.gd")
const BODIES := preload("res://addons/cogito/Networking/net_bodies.gd")


func test_interest_batches_reliable_rest_then_silence_and_reentry() -> void:
	var stream := BODIES.new()
	auto_free(stream)
	var pose := Transform3D.IDENTITY
	var samples := {"box": [pose, Vector3.RIGHT, Vector3.UP, false, true]}
	samples["other"] = samples.box.duplicate()
	var first := stream.batch_for(2, Vector3.ZERO, samples)
	assert_int(first.rows.size()).is_equal(2)
	assert_bool(first.reliable).is_true()
	assert_bool(stream.batch_for(2, Vector3.ZERO, samples).reliable).is_false()
	assert_bool(stream.batch_for(3, Vector3.ZERO, samples).reliable).is_true()
	samples.box[3] = true
	assert_bool(stream.batch_for(2, Vector3.ZERO, samples).reliable).is_true()
	assert_int(stream.batch_for(2, Vector3.ZERO, samples).rows.size()).is_equal(1)
	samples.box[3] = false
	assert_int(stream.batch_for(2, Vector3.ZERO, samples).rows.size()).is_equal(2)
	assert_array(stream.batch_for(2, Vector3.RIGHT * 120, samples).rows).is_empty()
	pose.origin = Vector3.RIGHT * 10
	samples.box = [pose, Vector3.ZERO, Vector3.ZERO, true, true]
	var reentry := stream.batch_for(2, pose.origin, samples)
	assert_bool(reentry.reliable).is_true()
	assert_that(reentry.rows[0][1]).is_equal(pose)


func _float_level(branch: Facade) -> FloatableBody3D:
	var host := CogitoLevelHost.new()
	branch.add_child(host)
	var root := host.load_level("res://tests/player/movement_level.tscn", &"pool")
	var body := FloatableBody3D.new()
	body.name = "Float"
	body.position = Vector3(4, 3, 0)
	body.gravity_scale = 0
	root.add_child(body)
	branch.player_world.bind_level(root, Transform3D.IDENTITY, "pool")
	return body


func test_float_authority_and_sleeping_late_join() -> void:
	var server := _branch(1)
	assert_int(server.start_server({"save_dir": create_temp_dir("float")})).is_equal(OK)
	var body := _float_level(server)
	body.global_position = Vector3(5, 2, 1)
	body.sleeping = true
	var client := _branch(2)
	assert_int(client.join("memory", 2302)).is_equal(OK)
	var copy := _float_level(client)
	await _ticks(10)
	assert_bool(body.freeze).is_false()
	assert_bool(body.is_physics_processing()).is_true()
	assert_bool(copy.freeze).is_true()
	assert_int(copy.freeze_mode).is_equal(RigidBody3D.FREEZE_MODE_KINEMATIC)
	assert_bool(copy.is_physics_processing()).is_false()
	assert_vector(copy.global_position).is_equal(body.global_position)


func test_reentry_and_fluid_force_over_memory_transport() -> void:
	var server := _branch(1)
	server.start_server({"save_dir": create_temp_dir("interest")})
	var body := _float_level(server)
	var client := _branch(2)
	client.join("memory", 2502)
	var copy := _float_level(client)
	await _ticks(12)
	var actor := server.player_world.avatar_for(client.local_player_id()).actor
	actor.position.x += 140
	await _ticks(5)
	var away := copy.global_transform
	body.global_position += Vector3.RIGHT * 2
	body.sleeping = true
	await _ticks(8)
	assert_that(copy.global_transform).is_equal(away)
	actor.position = Vector3.ZERO
	await _ticks(5)
	assert_that(copy.global_transform).is_equal(body.global_transform)
	var water := FluidArea3D.new()
	water.position.y = 5
	body.get_parent().add_child(water)
	body.gravity_scale = 1
	body.fluid_interactor.add_floater(Vector3.ZERO, 0.5)
	body.fluid_interactor.volume = 1
	body.fluid_area_enter(water)
	body.sleeping = false
	await _ticks(8)
	assert_float(body.linear_velocity.y).is_greater(0)
	assert_vector(copy.fluid_interactor.float_force).is_equal(Vector3.ZERO)


func test_fast_release_keeps_its_speed_when_a_wall_is_still_ahead() -> void:
	var line := Timeline.new()
	var view := ReleasePresentation.new()
	var body := RigidBody3D.new()
	body.freeze = true
	body.gravity_scale = 0
	body.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	var wall := StaticBody3D.new()
	wall.position.x = 4
	for obstacle: PhysicsBody3D in [body, wall]:
		var hull := CollisionShape3D.new()
		hull.shape = BoxShape3D.new()
		obstacle.add_child(hull)
		add_child(auto_free(obstacle))
	await get_tree().physics_frame
	var speed := Vector3.RIGHT * 12
	var previous := Transform3D.IDENTITY
	var samples: Array[Vector3] = []
	view.last_private_tick = 60
	for frame in 36:
		# 180 Hz rendering, 60 Hz simulation. The last sample is still short of the wall.
		var owner_tick := 60.0 + frame / 3.0
		var stamp := floori(owner_tick) - 3
		var origin := speed * ((stamp - 60) / 60.0)
		line.push(
			stamp,
			["box", Transform3D(Basis.IDENTITY, origin), speed, Vector3.ZERO, false, 0, false]
		)
		previous = view.pose(
			line, body, body.get_rid(), owner_tick, owner_tick - 12, 1.0 / 180, previous
		)
		samples.append(previous.origin)
	var minimum := 1.0
	for i in range(6, samples.size()):
		var ratio := samples[i].distance_to(samples[i - 6]) / (speed.length() * 6.0 / 180)
		minimum = minf(minimum, ratio)
	assert_float(minimum).is_greater_equal(0.85)


func test_unpredicted_barrel_release_along_a_wall_stops_at_the_floor() -> void:
	var barrel: RigidBody3D = (
		preload("res://addons/cogito/DemoScenes/DemoPrefabs/barrel.tscn").instantiate()
	)
	var wall: StaticBody3D = (
		preload("res://addons/cogito/DemoScenes/DemoPrefabs/ksi_wall_painted.tscn").instantiate()
	)
	var floor_tile: StaticBody3D = (
		preload("res://addons/cogito/DemoScenes/DemoPrefabs/floor_3x_3_00.tscn").instantiate()
	)
	wall.transform = Transform3D(Basis(Vector3.UP, PI / 2), Vector3(-3, 0, 2))
	floor_tile.position = Vector3(-6, 0, -1)
	# Last descending snapshot while sliding along Laboratory wall 66, before the floor hit.
	barrel.freeze = true
	barrel.transform = Transform3D(
		Basis(
			Vector3(0.964533, 0.052276, -0.258733),
			Vector3(-0.054089, 0.998536, 0.000110),
			Vector3(0.258360, 0.013888, 0.965949)
		),
		Vector3(-3.29496, 0.874831, 1.079976)
	)
	for prop: PhysicsBody3D in [floor_tile, wall, barrel]:
		add_child(auto_free(prop))
	await get_tree().physics_frame
	var line := Timeline.new()
	var view := ReleasePresentation.new()
	view.last_private_tick = 420
	var shown := barrel.global_transform
	line.push(420, ["barrel", shown, Vector3(-0.1999, -3.236, 0), Vector3.ZERO, false, 0, false])
	for owner_tick in range(420, 434):
		shown = view.pose(
			line, barrel, barrel.get_rid(), owner_tick, owner_tick - 15, 1.0 / 60, shown
		)
	assert_float(shown.origin.y).is_between(0.49, 0.53)


func test_continuously_rolling_body_retires_its_lead_at_nearly_full_speed() -> void:
	var line := Timeline.new()
	var view := ReleasePresentation.new()
	var body := RigidBody3D.new()
	auto_free(body)
	body.gravity_scale = 0
	body.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	view.last_private_tick = 60
	var previous := Transform3D.IDENTITY
	var minimum := 1.0
	for step in 900:
		var owner_tick := 60 + step
		var render := owner_tick - 10
		var stamp := owner_tick - 3
		var speed := Vector3.RIGHT * 3
		var origin := speed * ((stamp - 60) / 60.0)
		line.push(
			stamp,
			["box", Transform3D(Basis.IDENTITY, origin), speed, Vector3.ZERO, false, 0, false]
		)
		var shown := view.pose(line, body, RID(), owner_tick, render, 1.0 / 60, previous)
		if step > 0:
			minimum = minf(minimum, (shown.origin.x - previous.origin.x) * 60 / speed.x)
		if view.finished(render):
			assert_float(minimum).is_greater(0.979)
			return
		previous = shown
	fail("A continuously moving body did not return to the room timeline")


func test_late_battery_samples_preserve_the_solved_floor_contact() -> void:
	var floor_body := StaticBody3D.new()
	var floor_shape := BoxShape3D.new()
	floor_shape.size = Vector3(80, 1, 80)
	var hull := CollisionShape3D.new()
	hull.shape = floor_shape
	floor_body.add_child(hull)
	floor_body.position.y = -0.5
	add_child(auto_free(floor_body))
	var battery: RigidBody3D = (
		preload("res://addons/cogito/PackedScenes/Pickups/pickup_battery.tscn").instantiate()
	)
	battery.freeze = true
	add_child(auto_free(battery))
	await get_tree().physics_frame
	# Command +87 of throw_battery. The offset cylinder is tipping on its rim.
	var observed := ReleasePresentation.Flight.Body.new()
	observed.pose = Transform3D(
		Basis(Quaternion(-0.1106463, -0.1384629, -0.00738235, 0.9841397)),
		Vector3(13.138176, 0.132087, -0.164235)
	)
	observed.linear = Vector3(4.062171, -0.214218, 0.630463)
	observed.angular = Vector3(5.191570, -5.755223, -24.879707)
	var flight := ReleasePresentation.Flight.new(battery, battery.get_rid(), 87, observed)
	var line := Timeline.new()
	for tick in 5:
		await get_tree().physics_frame
	# The new packet confirms exactly the state used by Jolt five steps ago.
	var solved: Transform3D = PhysicsServer3D.body_get_state(
		flight._rid, PhysicsServer3D.BODY_STATE_TRANSFORM
	)
	line.push(87, ["battery", observed.pose, observed.linear, observed.angular, false, 0, false])
	var shown: Transform3D = flight.sample(line, 92, 0, 87, 18)
	assert_float(solved.origin.distance_to(shown.origin)).is_less(0.001)
