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


func _boot(role: String, ground_rate := 0) -> GameBoot:
	var request := BootRequest.resolve(
		["--game-profile", PROFILE, "--world-definition", "motor_hall", "--entry", "west"]
	)
	if ground_rate > 0:
		var profile := load(PROFILE).duplicate(true) as GameProfile
		profile.ticks_per_second = ground_rate
		for id: String in [
			"movement.landing", "movement.posture", "movement.stamina", "movement.sprint"
		]:
			var entry := ModuleEntry.new()
			entry.module_id = id
			profile.modules.append(entry)
			profile.archetypes[0].fragments.append(id)
		request.profile = Framework.compile(profile)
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


func _connected_ground(rate: int, low_ceiling := false) -> Array[MotorSessionEndpoint]:
	var server := _boot("server", rate)
	var client := _boot("client", rate)
	if low_ceiling:
		for world: WorldContext in [server.world, client.world]:
			var roof := StaticBody3D.new()
			var hull := CollisionShape3D.new()
			var box := BoxShape3D.new()
			box.size = Vector3(3, 0.1, 3)
			hull.shape = box
			roof.add_child(hull)
			roof.position = world.entry_point.position + Vector3.UP * 1.15
			world.add_child(roof)
	var control := WorldAdmission.install(client.session, _peer(2))
	var api := server.session.get_node("Control").multiplayer
	_network[1].arrivals.append(2)
	_network[2].arrivals.append(1)
	for index in 12:
		api.poll()
		control.multiplayer.poll()
	return [server.session.get_node("MotorEndpoint"), client.session.get_node("MotorEndpoint")]


func _publish_ack(server: MotorSessionEndpoint, client: MotorSessionEndpoint, seq: int) -> void:
	var motor: CharacterMotor = server._owned[2].service("movement.motor.step", "server")
	var command := ActorCommand.new()
	command.sequence = seq
	client._send_command(command)
	client._save_post(Transform3D.IDENTITY, Transform3D.IDENTITY)
	server.multiplayer.poll()
	var queue := motor.source as MotorCommandQueue
	queue.sample(null, seq)
	server._publish(Transform3D.IDENTITY, Transform3D.IDENTITY, 2, motor, queue)
	client.multiplayer.poll()
	assert_object(client._pending).is_not_null()


func test_equal_ground_timers_match_at_session_rate() -> void:
	var ends := _connected_ground(120)
	var server: CharacterMotor = ends[0]._owned[2].service("movement.motor.step", "server")
	for motor: CharacterMotor in [server, ends[1]._local]:
		motor.state.jump_remaining = 0.125
		motor.state.regen_remaining = 1.5
		motor.state.roll_ticks = 12
		motor.state.mode = MotorState.Mode.ROLLING
	_publish_ack(ends[0], ends[1], 1)
	assert_int(ends[1]._pending.rate).is_equal(120)
	ends[1].reconcile()
	assert_int(ends[1].corrections).is_zero()


func test_visible_correction_restores_both_hulls_without_history() -> void:
	var ends := _connected_ground(60)
	var server: CharacterMotor = ends[0]._owned[2].service("movement.motor.step", "server")
	var live := ends[1]._local
	for seq in range(1, 4):
		var low := seq % 2 == 1
		server.state.standing_shape = not low
		server.state.crouching_shape = low
		server.state.posture = MotorState.Posture.CROUCHING if low else MotorState.Posture.STANDING
		server.state.transform.origin.x = seq
		_publish_ack(ends[0], ends[1], seq)
		ends[1].reconcile()
		assert_that(live.body.transform).is_equal(server.state.transform)
		assert_bool(live.standing_hull.disabled).is_equal(low)
		assert_bool(live.active_shape == live.standing_hull).is_equal(not low)
		assert_bool(live.active_shape.disabled).is_false()
		for shape: CollisionShape3D in live.body.get_children():
			assert_bool(shape.disabled).is_equal(shape != live.active_shape)
		assert_int(ends[1]._history.size()).is_zero()


func test_endpoint_replays_runtime_stamina_then_uses_it_live(
	locked: bool, _test_parameters := [[true], [false]]
) -> void:
	var ends := _connected_ground(60)
	var server := ends[0]
	var client := ends[1]
	var provider: StaminaAbility = server._owned[2].service("movement.stamina.budget", "server")
	var tuning := provider.parameters as StaminaSettings
	await get_tree().physics_frame
	_publish_ack(server, client, 1)
	var initial := client._pending
	assert_bool(StaminaRecord.tuning(initial).use_floor_slope_for_run_exhaustion).is_true()
	client.reconcile()
	tuning.value_max = 75
	tuning.jump_cost = 11
	provider.set("stamina_locked", locked)
	provider.set("use_floor_slope_for_run_exhaustion", false)
	provider.motor.state.stamina = 49
	_publish_ack(server, client, 2)
	var ack := client._pending
	assert_int(ack.wire_size - initial.wire_size).is_equal(16)
	var bytes := server._codec.encode(ack)
	var cursor := OwnerCheckpointCodec.HEADER_BYTES
	for index in bytes[92]:
		var length := (bytes.decode_u16(cursor + 1) & 0x0fff) + 1
		if bytes[cursor] == 16:
			assert_int(bytes[cursor + 4]).is_equal(0x81)
			assert_int(length).is_equal(42)
		cursor += 3 + length
	print("STAMINA ENDPOINT default=%d sparse=%d" % [initial.wire_size, ack.wire_size])
	var stored := StaminaRecord.tuning(ack)
	assert_float(stored.settings.value_max).is_equal(75.0)
	assert_float(stored.settings.jump_cost).is_equal(11.0)
	assert_bool(stored.stamina_locked).is_equal(locked)
	assert_bool(stored.use_floor_slope_for_run_exhaustion).is_false()
	var jump := ActorCommand.new()
	jump.sequence = 3
	jump.held = 1 << client._world.session.profile.action_wires.movement_jump
	client._send_command(jump)
	client.reconcile()
	var budget := 49.0 if locked else 38.0
	assert_float(client._local.state.stamina).is_equal(budget)
	assert_float(client._replay.motor.state.stamina).is_equal(budget)
	assert_float(MotorMotionRecord.state(ack).stamina).is_equal(49.0)
	assert_float(StaminaRecord.tuning(initial).settings.jump_cost).is_equal(5.0)
	for motor: CharacterMotor in [client._replay.motor, client._local]:
		for ability in motor.abilities:
			if ability is StaminaAbility:
				assert_float(ability.parameters.get("jump_cost")).is_equal(11.0)
				assert_float(ability.parameters.get("value_max")).is_equal(75.0)
				assert_that(ability.get("stamina_locked")).is_equal(locked)
				assert_that(ability.get("use_floor_slope_for_run_exhaustion")).is_equal(false)
	# Take the next live jump after landing at rest.
	client._local.body.position = Vector3.ZERO
	client._local.state.mode = MotorState.Mode.IDLE
	client._local.state.main_velocity = Vector3.ZERO
	jump.sequence += 1
	client._local.tick(jump, 1.0 / 60)
	assert_float(client._local.state.stamina).is_equal(budget if locked else budget - 11.0)


func test_next_replay_and_live_run_use_slope_flag(
	slope: bool, _test_parameters := [[true], [false]]
) -> void:
	var ends := _connected_ground(60)
	var client := ends[1]
	var provider: StaminaAbility = ends[0]._owned[2].service("movement.stamina.budget", "server")
	await get_tree().physics_frame
	provider.set("use_floor_slope_for_run_exhaustion", slope)
	var initial_motor_state := provider.motor.state
	initial_motor_state.mode = MotorState.Mode.SPRINTING
	initial_motor_state.stamina = 50
	initial_motor_state.previous_y = 1
	_publish_ack(ends[0], client, 1)
	var sprint := ActorCommand.new()
	sprint.sequence = 2
	sprint.move = Vector2.UP
	sprint.held = 1 << client._world.session.profile.action_wires.movement_sprint
	client._send_command(sprint)
	client.reconcile()
	var expected := 50.0 - (2.0 if slope else 3.0) / 60.0
	assert_float(client._replay.motor.state.stamina).is_equal_approx(expected, 0.000001)
	client._local.state.previous_y = 1.0
	sprint.sequence += 1
	client._local.tick(sprint, 1.0 / 60)
	assert_float(client._local.state.stamina).is_equal_approx(2.0 * expected - 50.0, 0.000001)


func test_runtime_maximum_caps_regen_on_next_command() -> void:
	var ends := _connected_ground(60)
	var client := ends[1]
	var provider: StaminaAbility = ends[0]._owned[2].service("movement.stamina.budget", "server")
	await get_tree().physics_frame
	(provider.parameters as StaminaSettings).value_max = 71
	provider.motor.state.stamina = 70.99
	provider.motor.state.regen_active = true
	_publish_ack(ends[0], client, 1)
	var ack := client._pending
	var idle := ActorCommand.new()
	idle.sequence = 2
	client._send_command(idle)
	client.reconcile()
	assert_float(client._local.state.stamina).is_equal(71.0)
	assert_float(MotorMotionRecord.state(ack).stamina).is_equal(70.99)
	# Authority now acknowledges the same command with the replayed state.
	provider.motor.tick(idle, 1.0 / 60)
	var previous := client.corrections
	var queue := provider.motor.source as MotorCommandQueue
	ends[0].multiplayer.poll()
	queue.sample(null, 2)
	ends[0]._publish(Transform3D.IDENTITY, Transform3D.IDENTITY, 2, provider.motor, queue)
	client.multiplayer.poll()
	assert_object(client._pending).is_not_null()
	client.reconcile()
	assert_int(client.corrections).is_equal(previous)


func test_crouched_correction_under_roof_with_one_unacked_command() -> void:
	var ends := _connected_ground(60, true)
	var client := ends[1]
	var server: CharacterMotor = ends[0]._owned[2].service("movement.motor.step", "server")
	await get_tree().physics_frame
	server.state.posture = MotorState.Posture.CROUCHING
	server.state.crouching_shape = true
	server.state.standing_shape = false
	server.state.transform.origin.z = 0.2
	_publish_ack(ends[0], client, 1)
	var held := client._pending
	var unacked := ActorCommand.new()
	unacked.sequence = 2
	unacked.move = Vector2.UP
	client._send_command(unacked)
	client.reconcile()
	assert_int(client._replay.motor.commit_count).is_equal(1)
	for motor: CharacterMotor in [client._replay.motor, client._local]:
		assert_bool(motor.state.cast_blocked).is_true()
		assert_bool(motor.standing_hull.disabled).is_true()
		assert_bool(motor.active_shape.disabled).is_false()
		assert_bool(motor.active_shape == motor.standing_hull).is_false()
	assert_that(client._local.body.transform).is_equal(client._replay.motor.state.transform)
	assert_that(MotorMotionRecord.state(held).transform).is_equal(server.state.transform)
