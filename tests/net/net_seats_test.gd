extends "memory_session_suite.gd"

var _server: Facade
var _a: Facade
var _b: Facade
var _level_root: Node3D
var _previous_scene: Node
var _scene: Node3D


class DriveInput:
	extends ActorCommandSource
	var axes := Vector2.ZERO

	func sample(node: Node, sequence: int) -> ActorCommand:
		var cmd := super.sample(node, sequence)
		cmd.move = axes
		return cmd


class RiderProbe:
	extends Node
	var viewers: Array[Facade] = []
	var errors: Array[float] = []

	func _process(_delta: float) -> void:
		for viewer in viewers:
			var room := viewer.player_world
			var car: CogitoVehicle = room.active_level().get_node("Vehicle")
			var seat: CogitoSittable = car.get_node("Passenger")
			var rider := room.avatar_for(seat.occupant_id)
			if not rider or not rider.actor.is_sitting:
				continue
			var id := room.world.entities.id_for(car)
			var displayed := room.bodies.displayed_rigid_pose(id)
			var local := displayed.affine_inverse() * rider.actor.global_position
			errors.append(local.distance_to(car.to_local(seat.sit_position_node.global_position)))


func before_test() -> void:
	_previous_scene = get_tree().current_scene
	_scene = Node3D.new()
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene
	_server = _branch(1, _scene)
	_server.start_server(
		{"save_dir": create_temp_dir("physics-actions-%d" % Time.get_ticks_usec())}
	)
	_level_root = _arena(_server)
	_a = _observer(2)
	_b = _observer(3)
	await _ticks(10)


func after_test() -> void:
	super.after_test()
	get_tree().current_scene = _previous_scene
	_scene.free()


func _stage(place: String) -> void:
	_level_root.stage_physics(_server.player_world, place, _a.local_player_id())
	await _ticks(8)


func _actor(branch: Facade) -> CogitoPlayerAdvanced:
	return _server.player_world.avatar_for(branch.local_player_id()).actor


func test_peer_ordered_seat_claim(
	path: String,
	rtt: int,
	staggered: bool,
	_test_parameters := [
		["Vehicle/Passenger", 16, false],
		["Vehicle/Passenger", 150, false],
		["Vehicle/Passenger", 16, true],
		["Vehicle/Passenger", 150, true],
		["Vehicle", 16, false],
		["Vehicle", 150, false],
		["Vehicle", 16, true],
		["Vehicle", 150, true]
	]
) -> void:
	await _stage("vehicle")
	for peer in [2, 3]:
		var options := {"delay_ms": rtt * 0.5, "jitter_ms": 10, "seed": 719}
		_network[peer].configure(1, 2, options)
		_network[1].configure(peer, 1, options)
		# Equal reliable delivery deadlines create an exact tie on the server.
		_network[1].configure(peer, 2, {"delay_ms": rtt * 0.5})
	var winner := _b if staggered else _a
	var loser := _a if staggered else _b
	var rejected: Array[String] = []
	var cancelled: Array[String] = []
	loser.player_world.interactions.result_received.connect(
		func(row: Dictionary): rejected.append(row.get("reason", ""))
	)
	loser.player_world.actions.local_avatar().feedback.cancelled.connect(
		func(_key: String, reason: String): cancelled.append(reason)
	)
	# Freeze both envelopes at the pre-grant object revision.
	var requests := {}
	for branch in [_b, _a]:
		var obj: Node = branch.player_world.active_level().get_node(path + "/BasicInteraction")
		requests[branch] = branch.player_world.interactions.make_request(obj, &"interact")
	_b.player_world.interactions.dispatch(requests[_b])
	if staggered:
		await _ticks(5)
	_a.player_world.interactions.dispatch(requests[_a])
	await _ticks(30)
	assert_str(_level_root.get_node(path).occupant_id).is_equal(winner.local_player_id())
	assert_array(rejected).contains_exactly(["In use"])
	assert_array(cancelled).contains_exactly(["In use"])
	assert_bool(loser.local_player().is_sitting).is_false()


func test_driver_predicts_after_grant(rtt: int, _test_parameters := [[16], [150]]) -> void:
	var enabled := (
		OS.get_environment("COGITO_AUTHORITY_MOVEMENT") != "0"
		and OS.get_environment("COGITO_OWNER_PREDICTION") != "0"
	)
	assert_bool(_a.local_player().owner_prediction != null).is_equal(enabled)
	if not enabled:
		return
	await _stage("vehicle")
	var options := {"delay_ms": rtt * 0.5, "jitter_ms": 10, "seed": 719}
	for peer in [2, 3]:
		for channel in [1, 2]:
			_network[1].configure(peer, channel, options)
			_network[peer].configure(1, channel, options)
	var driver := _a.local_player() as CogitoPlayerAdvanced
	var replica: CogitoVehicle = _a.player_world.active_level().get_node("Vehicle")
	var passenger: CogitoSittable = _level_root.get_node("Vehicle/Passenger")
	var seats := _server.player_world.seats
	assert_bool(seats.use(passenger, _actor(_b).player_interaction_component).ok).is_true()
	driver.owner_prediction.measure_replay = true
	var input := DriveInput.new()
	InputRouter.push(driver.on_input)
	driver.input_source = input
	_use(_a, "Vehicle/BasicInteraction")
	for tick in 40:
		await _ticks(1)
		if driver.current_seat == replica:
			break
	assert_object(driver.current_seat).is_same(replica)
	var seq := driver.last_consumed_sequence
	var start_position := driver.global_position
	var vehicle_seed := replica.drive_target().global_transform
	input.axes = Vector2(0.5, -1).normalized()
	await _ticks(1)
	assert_bool(driver.owner_prediction.active).is_true()
	print(
		"NS7 FIRST ",
		[
			seq,
			driver.last_consumed_sequence,
			driver.current_command.move,
			driver.current_command.has_control,
			driver.global_position - start_position,
			driver.owner_prediction.driven_pose(replica),
			driver.owner_prediction.record_history.current.keys()
		]
	)
	var vehicle_pose: Transform3D = driver.owner_prediction.driven_pose(replica)
	assert_int(driver.last_consumed_sequence).is_equal(seq + 1)
	assert_float(vehicle_pose.origin.distance_to(vehicle_seed.origin)).is_greater(0.0001)
	assert_float(driver.global_position.distance_to(start_position)).is_greater(0.0001)
	var errors: Array[float] = []
	var costs: Array[int] = []
	var probe := RiderProbe.new()
	probe.viewers.assign([_a, _b])
	probe.process_priority = 200
	_scene.add_child(probe)
	var vehicles: Array[float] = []
	var depths: Array[int] = []
	for tick in 90:
		await _ticks(1)
		var predictor := driver.owner_prediction
		if predictor.compared_post:
			errors.append(predictor.last_position_error)
			vehicles.append(predictor.last_vehicle_error)
		if predictor.replay_steps > 0:
			costs.append(predictor.correction_usec)
			depths.append(predictor.replay_steps)
	errors.sort()
	costs.sort()
	var gaps := probe.errors
	assert_int(gaps.size()).is_greater(0)
	gaps.sort()
	vehicles.sort()
	depths.sort()
	print(
		"NS7 END ",
		driver.global_position - start_position,
		" authority=",
		_actor(_a).global_position - start_position
	)
	print(
		"NS7 DRIVE rtt=",
		rtt,
		" first=1 corrections=",
		errors,
		" vehicle=",
		vehicles,
		" cpu_us=",
		costs,
		" depths=",
		depths,
		" passenger_p95_max=",
		[gaps[ceili(gaps.size() * 0.95) - 1], gaps.back()],
		" suspensions=",
		driver.owner_prediction.measured_reasons
	)
	assert_float(gaps.back()).is_less(0.02)
	assert_float(vehicles.back()).is_less(0.02)
	assert_dict(driver.owner_prediction.measured_reasons).is_empty()
	await _correct_drive(driver, replica)


func _correct_drive(driver: CogitoPlayerAdvanced, replica: CogitoVehicle) -> void:
	var predictor := driver.owner_prediction
	for tick in 30:
		await _ticks(1)
		var block := predictor.queued
		if not block or predictor.newest <= block.ack:
			continue
		var update := DemoCheckpointRecords.codec().decode(
			DemoCheckpointRecords.codec().encode(block)
		)
		var key := DemoCheckpointRecords.SeatMotion.KEY
		var seat := DemoCheckpointRecords.SeatMotion.new()
		seat.read(update.records[key].payload)
		seat.drive.pose.origin.x += 0.30
		update.records[key].payload = seat.encode()
		var original: Transform3D = predictor.driven_pose(replica)
		var events: Array[int] = []
		replica.vehicle_moved.connect(func(): events.append(1), CONNECT_ONE_SHOT)
		var commits := predictor.solver.motor.commit_count
		predictor.queued = update
		predictor.begin_tick()
		var corrected: Transform3D = predictor.driven_pose(replica)
		assert_float(predictor.last_vehicle_error).is_equal_approx(0.30, 0.001)
		assert_float(corrected.origin.x - original.origin.x).is_equal_approx(0.30, 0.002)
		assert_int(predictor.last_replay.size()).is_equal(predictor.newest - update.ack)
		assert_int(predictor.solver.motor.commit_count - commits).is_equal(
			predictor.last_replay.size()
		)
		assert_array(events).is_empty()
		assert_bool(predictor.active).is_true()
		return
	fail("No seated checkpoint with a pending driver command")


func test_authority_exit(
	layout: String, _test_parameters := [["marker"], ["wall"], ["ring"], ["boxed"]]
) -> void:
	await _stage("vehicle")
	_use(_a, "Vehicle/BasicInteraction")
	await _owner_revision(_server, _a)
	var seat: CogitoVehicle = _level_root.get_node("Vehicle")
	var actor := _actor(_a)
	var marker := seat.get_node("Leave Marker") as Node3D
	marker.global_position = seat.global_position + Vector3.RIGHT * 2
	var displaced := seat.global_position - actor.displacement_position
	if layout != "marker":
		_add_wall(marker.global_position, 12.0 if layout == "boxed" else 0.8)
	if layout == "ring":
		_add_wall(displaced, 0.8)
	await _ticks(2)
	var rows: Array[Dictionary] = []
	_a.player_world.interactions.result_received.connect(func(row: Dictionary): rows.append(row))
	_use(_a, "Vehicle/BasicInteraction")
	if layout == "boxed":
		assert_bool(seat.is_occupied and actor.is_sitting).is_true()
		assert_str(rows[0].reason).is_equal("Exit blocked")
	else:
		assert_object(actor.current_seat).is_null()
		assert_bool(seat.is_occupied).is_false()
		match layout:
			"marker":
				assert_vector(actor.global_position).is_equal(marker.global_position)
			"wall":
				assert_vector(actor.global_position).is_equal(displaced)
			"ring":
				assert_float(actor.global_position.distance_to(marker.global_position)).is_greater(
					0.6
				)
				assert_float(actor.global_position.distance_to(displaced)).is_greater(0.6)


func _add_wall(point: Vector3, width: float) -> void:
	var wall := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3.ONE * width
	shape.shape = box
	wall.add_child(shape)
	wall.position = point
	_level_root.add_child(wall)


func test_occupied_removal(
	driver_leaves: bool,
	cause: String,
	_test_parameters := [
		[true, "disconnect"],
		[false, "disconnect"],
		[true, "death"],
		[false, "death"],
		[true, "takeover"],
		[false, "takeover"],
		[true, "travel"],
		[false, "travel"],
		[false, "seat"]
	]
) -> void:
	await _stage("vehicle")
	var vehicle: CogitoVehicle = _level_root.get_node("Vehicle")
	var passenger: CogitoSittable = vehicle.get_node("Passenger")
	var endpoint := _server.player_world
	_use(_a, "Vehicle/BasicInteraction")
	assert_bool(endpoint.seats.use(passenger, _actor(_b).player_interaction_component).ok).is_true()
	var leaving := _a if driver_leaves else _b
	var remaining := _b if driver_leaves else _a
	var seat := vehicle as CogitoSittable if driver_leaves else passenger
	var other := passenger if driver_leaves else vehicle as CogitoSittable
	var released: Array[int] = []
	seat.player_stand_up.connect(func(): released.append(1))
	vehicle.velocity = Vector3.BACK
	vehicle.rotation_momentum = 0.3
	var actor := _actor(leaving)
	match cause:
		"disconnect":
			leaving.disconnect_session()
			_pump()
		"death":
			endpoint.death.die(actor)
			actor.player_interaction_component.on_death()
		"takeover":
			_server._session._replace(endpoint.peer_for_actor(actor))
		"travel":
			endpoint._remove(leaving.local_player_id())
		"seat":
			vehicle.remove_child(passenger)
			passenger.free()
	assert_array(released).contains_exactly([1])
	if cause != "seat":
		assert_str(seat.occupant_id).is_empty()
	assert_bool(vehicle.has_meta(&"net_driver")).is_equal(not driver_leaves)
	assert_str(other.occupant_id).is_equal(remaining.local_player_id())
	if driver_leaves:
		assert_vector(vehicle.velocity).is_equal(Vector3.ZERO)
		assert_float(vehicle.rotation_momentum).is_zero()


func test_solid_seated_hull_follows_published_marker() -> void:
	_server._session.config.solid_players = true
	var driver := _observer(4)
	await _ticks(16)
	var room := _server.player_world
	var replica := _b.player_world.avatar_for(driver.local_player_id())
	var actor := _actor(driver)
	var seat: CogitoVehicle = _level_root.get_node("Vehicle")
	assert_bool(room.seats.use(seat, actor.player_interaction_component).ok).is_true()
	await _ticks(12)
	var hulls := _b.player_world.world.contact_space.actors
	var stamp: int = replica.timeline.latest().tick
	var start := seat.sit_position_node.global_transform
	seat.drive_target().translate(Vector3.RIGHT)
	seat.drive_target().rotate_y(0.4)
	await _ticks(12)
	hulls.prepare(stamp, CogitoPhysics.CollisionMask.PLAYER)
	assert_float(hulls.frame(replica.actor).origin.distance_to(start.origin)).is_less(0.001)
	hulls.prepare(replica.timeline.latest().tick, CogitoPhysics.CollisionMask.PLAYER)
	var moved := seat.sit_position_node.global_transform
	assert_float(hulls.frame(replica.actor).origin.distance_to(moved.origin)).is_less(0.001)
	assert_bool(hulls.frame(replica.actor).basis.is_equal_approx(moved.basis)).is_true()


func test_custom_observed_vehicle_keeps_its_own_motion() -> void:
	await _stage("vehicle")
	for branch: Facade in [_server, _a, _b]:
		var room := branch.player_world
		var car := room.active_level().get_node("Vehicle") as CogitoVehicle
		for rule: DemoCheckpointRecords.Profile in room.world.entities.simulation.capabilities(car):
			if rule.capability == &"motion":
				rule.simulation = DemoCheckpointRecords.Profile.Simulation.OBSERVED
	var vehicle := _level_root.get_node("Vehicle") as CogitoVehicle
	var initial := vehicle.global_transform
	_use(_a, "Vehicle/BasicInteraction")
	var driver := _a.local_player() as CogitoPlayerAdvanced
	var input := DriveInput.new()
	InputRouter.push(driver.on_input)
	driver.input_source = input
	input.axes = Vector2.UP
	await _ticks(20)
	assert_float(vehicle.global_position.distance_to(initial.origin)).is_less(0.001)
	var target := vehicle.global_position + Vector3.RIGHT
	vehicle.global_position = target
	await _ticks(30)
	assert_float(vehicle.global_position.distance_to(target)).is_less(0.001)
	var shown := _a.player_world.bodies.seat_pose(driver.current_seat)
	assert_float(driver.global_position.distance_to(shown.origin)).is_less(0.02)
	if driver.owner_prediction:
		assert_that(driver.owner_prediction.driven_pose(driver.current_seat)).is_null()


func test_removing_driver_seat_preserves_separate_passenger() -> void:
	await _stage("vehicle")
	var vehicle: CogitoVehicle = _level_root.get_node("Vehicle")
	var passenger: CogitoSittable = vehicle.get_node("Passenger")
	var chassis: RigidBody3D = _level_root.get_node("CarryBox")
	var room := _server.player_world
	passenger.reparent(chassis)
	vehicle.vehicle_node = chassis
	assert_bool(room.seats.use(vehicle, _actor(_a).player_interaction_component).ok).is_true()
	assert_bool(room.seats.use(passenger, _actor(_b).player_interaction_component).ok).is_true()
	var released: Array[int] = []
	vehicle.player_stand_up.connect(func(): released.append(1))
	vehicle.velocity = Vector3.RIGHT
	vehicle.rotation_momentum = 0.2
	_level_root.remove_child(vehicle)
	assert_array(released).contains_exactly([1])
	assert_bool(chassis.has_meta(&"net_driver")).is_false()
	assert_float(vehicle.rotation_momentum).is_zero()
	assert_vector(vehicle.velocity).is_equal(Vector3.ZERO)
	assert_str(passenger.occupant_id).is_equal(_b.local_player_id())
	assert_object(_actor(_b).current_seat).is_same(passenger)
	vehicle.free()
