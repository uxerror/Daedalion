class_name MinimalActorTest
extends GdUnitTestSuite

const PROFILE := "res://tests/world/fixtures/minimal_actor_profile.tres"
const MemoryPeer := preload("res://tests/net/memory_peer.gd")
var _network := {}


func _peer(id: int) -> MemoryPeer:
	var peer := MemoryPeer.new()
	peer.id = id
	peer.network = _network
	_network[id] = peer
	return peer


func _listen(session: SessionContext, _request: BootRequest) -> Error:
	WorldAdmission.install(session, _peer(1))
	return OK


func _boot(role: String) -> GameBoot:
	var request := BootRequest.resolve(
		["--game-profile", PROFILE, "--world-definition", "motor_hall", "--entry", "west"]
	)
	request.role = role
	var boot := auto_free(GameBoot.new()) as GameBoot
	assert_int(boot.start(request, _listen)).is_equal(OK)
	boot.world.set_physics_process(false)
	return boot


func after_test() -> void:
	Input.action_release(&"forward")
	while Framework.session():
		Framework.stop_session(Framework.session())
	_network.clear()


func test_boot_at_entry_with_local_sampler_and_committed_chart() -> void:
	var world := _boot("offline_authority").world
	var actor := world.local_actor
	var motor := actor.service("movement.motor.step", "offline_authority") as CharacterMotor
	var view := world.get_camera_3d() as FirstPersonMotorView
	assert_object(view.sampler).is_same(motor.source)
	assert_vector(motor.body.global_position).is_equal(world.entry_point.global_position)
	await get_tree().physics_frame
	var profile := world.session.profile
	var forward := profile.input_by_wire[profile.action_wires[&"movement_forward"]]
	var jump := profile.input_by_wire[profile.action_wires[&"movement_jump"]]
	var press := InputEventAction.new()
	press.action = jump
	press.pressed = true
	var peak := 0.0
	Input.action_press(forward)
	for at in 100:
		if at == 12:
			view.sampler.collect(press)
			press.pressed = false
			view.sampler.collect(press)
		world.clock.step()
		peak = maxf(peak, motor.body.position.y)
		if at == 16:
			assert_bool(actor.chart.get_node("Root/locomotion/air").active).is_true()
	Input.action_release(forward)
	assert_float(peak).is_greater(0.5)
	assert_float(motor.body.position.z).is_less(-4.0)
	assert_bool(actor.chart.get_node("Root/locomotion/ground").active).is_true()
	assert_that(view.global_transform).is_equal(motor.simulation_eye)


func test_memory_owner_walk_jump(
	delay: int, role: String, _test_parameters := [[0, "listen"], [50, "listen"], [0, "server"]]
) -> void:
	var server := _boot(role)
	var client := _boot("client")
	var control := WorldAdmission.install(client.session, _peer(2))
	var api := server.session.get_node("Control").multiplayer
	_network[1].arrivals.append(2)
	_network[2].arrivals.append(1)
	for index in 12:
		api.poll()
		control.multiplayer.poll()
	var endpoint := server.session.get_node("MotorEndpoint") as MotorSessionEndpoint
	var prediction := client.session.get_node("MotorEndpoint") as MotorSessionEndpoint
	var remote := endpoint._owned[2]
	var authority := remote.service("movement.motor.step", "server") as CharacterMotor
	var owner_motor := (
		client.world.local_actor.service("movement.motor.step", "predicting_owner")
		as CharacterMotor
	)
	assert_array(remote.find_children("*", "Camera3D", true, false)).is_empty()
	assert_bool(authority.source is MotorCommandQueue).is_true()
	assert_object(prediction._replay.world_3d).is_not_same(client.world.world_3d)
	if role == "server":
		assert_array(server.session.find_children("*", "Camera3D", true, false)).is_empty()
		assert_object(server.world.local_actor).is_null()
	else:
		var host := (
			server.world.local_actor.service("movement.motor.step", "server") as CharacterMotor
		)
		assert_object(host.state).is_not_same(authority.state)
		assert_bool(host.source is ActorCommandSampler).is_true()
	var driver := MotorTrajectorySource.new()
	driver.jump = client.session.profile.action_wires[&"movement_jump"]
	owner_motor.source = driver
	if delay:
		_network[1].configure(2, 1, {"delay_ms": delay})
		_network[2].configure(1, 1, {"delay_ms": delay})
	var peak := 0.0
	for tick in 110:
		await get_tree().physics_frame
		if tick == 70:
			owner_motor.source = ActorCommandSource.new()
		if delay and tick == 45:
			owner_motor.body.position.x += 0.04
		client.world.clock.step()
		api.poll()
		server.world.clock.step()
		control.multiplayer.poll()
		peak = maxf(peak, owner_motor.body.position.y)
	assert_float(peak).is_greater(0.5)
	assert_float(authority.body.position.z).is_less(-4.0)
	assert_vector(owner_motor.body.position).is_equal_approx(
		authority.body.position, Vector3.ONE * 0.002
	)
	assert_int(prediction._ack).is_greater(95)
	print(
		(
			"MOTOR OWNER role=%s delay=%d ack=%d corrections=%d max_m=%f"
			% [role, delay, prediction._ack, prediction.corrections, prediction.largest_correction]
		)
	)
	if delay:
		(
			assert_float(
				_network[1].schedule.mean_delay_ms(2, 1, MultiplayerPeer.TRANSFER_MODE_RELIABLE)
			)
			. is_greater_equal(delay)
		)
		assert_int(prediction.corrections).is_greater(0)
		assert_float(prediction.largest_correction).is_less(0.08)
	else:
		assert_int(prediction.corrections).is_zero()
