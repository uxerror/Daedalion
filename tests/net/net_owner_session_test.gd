extends "memory_session_suite.gd"

const Config := preload("res://addons/cogito/Networking/net_config.gd")
const MODE := MotorState.Mode

var _root: Node3D
var _previous: Node
var _server: Facade
var _owner: Facade
var _id: String


func before_test() -> void:
	_previous = get_tree().current_scene
	_root = Node3D.new()
	get_tree().root.add_child(_root)
	get_tree().current_scene = _root


func after_test() -> void:
	super.after_test()
	get_tree().current_scene = _previous
	_root.free()


func _join(number: int, port: int) -> Facade:
	var client := _branch(number)
	assert_int(client.join("memory", port)).is_equal(OK)
	_level(client)
	_pump()
	return client


func _start(listen: bool) -> void:
	_server = _branch(1, _root)
	var cfg := {"save_dir": create_temp_dir("owner-%d" % Time.get_ticks_usec())}
	var err := _server.host(cfg) if listen else _server.start_server(cfg)
	assert_int(err).is_equal(OK)
	_level(_server)
	_network[1].capture = true
	_owner = _join(2, 1861)
	_id = _owner.local_player_id()


func test_prediction_client_uses_authoritative_poses_with_kernel_off() -> void:
	var previous := OS.get_environment("COGITO_AUTHORITY_MOVEMENT")
	var owner_setting := Config.owner_prediction
	OS.set_environment("COGITO_AUTHORITY_MOVEMENT", "0")
	Config.owner_prediction = true
	_start(false)
	OS.set_environment("COGITO_AUTHORITY_MOVEMENT", previous)
	Config.owner_prediction = owner_setting
	var view := _owner.player_world.avatar_for(_id)
	var spawn_tick := view.latest_owner_baseline().tick
	await _ticks(36)
	assert_object(view.prediction).is_null()
	assert_object(view.actor.owner_prediction).is_null()
	assert_object(MotorMotionRecord.state(view.latest_owner_baseline())).is_null()
	assert_int(view.timeline.latest().tick).is_greater(spawn_tick)


func _wire_contains(peer: int, block: OwnerCheckpointSnapshot) -> bool:
	var wire := OwnerCheckpointFixture.codec().encode(block)
	var header := wire.slice(0, OwnerCheckpointCodec.HEADER_BYTES).hex_encode()
	for i in _network[1].sent.size():
		if _network[1].destinations[i] == peer and header in _network[1].sent[i].hex_encode():
			return true
	return false


func _privacy(listen: bool) -> void:
	_start(listen)
	var view := _owner.player_world.avatar_for(_id)
	var spawn := view.latest_owner_baseline()
	assert_object(spawn).is_not_null()
	assert_int(spawn.life).is_equal(view.lifetime)
	assert_int(spawn.binding).is_equal(_owner.player_world.world.binding())
	var observer := _join(3, 1862)
	var remote := observer.player_world.avatar_for(_id)
	assert_bool(_wire_contains(2, spawn)).is_true()
	assert_bool(_wire_contains(3, spawn)).is_false()
	assert_object(remote.latest_owner_baseline()).is_null()
	assert_object(remote.prediction).is_null()
	assert_object(_server.player_world.avatar_for(_id).prediction).is_null()
	if listen:
		var host_id := _server.local_player_id()
		assert_object(_server.player_world.avatar_for(host_id).prediction).is_null()
		assert_object(_server.player_world.avatar_for(host_id).latest_owner_baseline()).is_null()
		assert_object(_owner.player_world.avatar_for(host_id).latest_owner_baseline()).is_null()
	_server.player_world.renew_life(_id)
	_pump()
	var renewed := view.latest_owner_baseline()
	assert_int(renewed.life).is_greater(spawn.life)
	assert_int(renewed.generation).is_greater(spawn.generation)
	assert_object(MotorMotionRecord.state(renewed)).is_null()
	assert_int(renewed.ack).is_equal(-1)
	assert_bool(_wire_contains(2, renewed)).is_true()
	assert_bool(_wire_contains(3, renewed)).is_false()
	await _ticks(36)
	var latest := view.latest_owner_baseline()
	assert_int(latest.tick).is_greater(renewed.tick)
	var enabled := OS.get_environment("COGITO_AUTHORITY_MOVEMENT") != "0"
	assert_bool(MotorMotionRecord.state(latest) != null).is_equal(enabled)
	assert_bool(_wire_contains(2, latest)).is_true()
	assert_bool(_wire_contains(3, latest)).is_false()
	assert_int(remote.timeline.latest().tick).is_equal(latest.tick)
	assert_object(remote.latest_owner_baseline()).is_null()
	_server.player_world.mark_teleport(_id)
	await _ticks(5)
	var teleported := view.latest_owner_baseline()
	assert_int(teleported.revision).is_greater(latest.revision)
	assert_int(teleported.generation).is_greater(latest.generation)
	var takeover := _join(4, 1861)
	assert_object(view.latest_owner_baseline()).is_null()
	var replacement := takeover.player_world.avatar_for(_id)
	var next := replacement.latest_owner_baseline()
	assert_int(next.generation).is_greater(teleported.generation)
	assert_int(next.life).is_greater(teleported.life)
	takeover.disconnect_session()
	_pump()
	assert_object(replacement.latest_owner_baseline()).is_null()
	var reconnect := _join(5, 1861)
	assert_int(reconnect.player_world.avatar_for(_id).latest_owner_baseline().life).is_greater(
		next.life
	)


func test_private_spawn_poses_renewal_and_takeover_dedicated() -> void:
	await _privacy(false)


func test_private_spawn_poses_renewal_and_takeover_listen() -> void:
	await _privacy(true)


func test_remote_presentation_clock_through_mode_and_seat_boundaries() -> void:
	_start(false)
	var observer := _join(3, 1862)
	await _ticks(12)
	var endpoint := observer.player_world
	var remote := endpoint.avatar_for(_id)
	var frame := remote.timeline.latest().duplicate()
	for mode in [
		MODE.SLIDING,
		MODE.JUMPING,
		MODE.LADDER_CLIMBING,
		MODE.SWIMMING,
		MODE.LEDGE_CLIMBING,
		MODE.FREE_FALL,
		MODE.ROLLING,
		MODE.SITTING,
		MODE.WALKING
	]:
		var seated: bool = mode == MODE.SITTING
		frame = frame.duplicate()
		frame.revision += int(seated != frame.sitting)
		frame.sitting = seated
		frame.moving = mode
		if mode == MODE.ROLLING:
			frame.roll_phase = 0.25
		else:
			frame.erase("roll_phase")
		frame.tick += 12
		frame.velocity = Vector3.RIGHT
		endpoint._receive_pose(_id, remote.lifetime, frame)
		frame = frame.duplicate()
		frame.tick += 12
		frame.position += Vector3.RIGHT * 0.2
		endpoint._receive_pose(_id, remote.lifetime, frame)
		var latest: Vector3 = frame.position
		var half := remote.timeline.at_tick(frame.tick - 6, 60)
		assert_vector(half.position).is_equal_approx(
			latest - Vector3.RIGHT * 0.1, Vector3.ONE * 1e-5
		)
		assert_int(half.moving).is_equal(mode)
		var cap := remote.timeline.at_tick(frame.tick + 60, 60)
		assert_vector(cap.position).is_equal_approx(
			latest + Vector3.RIGHT * 0.05, Vector3.ONE * 1e-5
		)
		var start_usec := Time.get_ticks_usec()
		endpoint.world.clock._arrival_usec = start_usec
		endpoint._process(1.0 / 60)
		var elapsed := (Time.get_ticks_usec() - start_usec) * 0.000001
		var lagged_tick := float(frame.tick) - 6.0
		assert_float(endpoint.world.clock.displayed).is_greater_equal(lagged_tick)
		assert_float(endpoint.world.clock.displayed).is_less_equal(
			lagged_tick + elapsed * 60 + 1e-6
		)
		var displayed := remote.timeline.at_tick(endpoint.world.clock.displayed, 60)
		assert_vector(remote.actor.position).is_equal(displayed.position)
		assert_bool(remote.actor.is_sitting).is_equal(seated)
		if mode == MODE.ROLLING:
			var animator: AnimationPlayer = remote.actor.get_node("AnimationPlayer")
			assert_str(animator.current_animation).is_equal("Roll")
			assert_float(animator.current_animation_position).is_greater(0.0)
		assert_bool(remote.actor.get_node("PlayerAnimationTree").active).is_equal(
			not seated and mode != MODE.ROLLING
		)
		assert_object(remote.prediction).is_null()


func _send(block: OwnerCheckpointSnapshot, frame: Dictionary, life: int) -> void:
	frame.owner_state = OwnerCheckpointFixture.codec().encode(block)
	frame.tick = block.tick
	frame.revision = block.revision
	frame.ack = block.ack
	_owner.player_world._receive_pose(_id, life, frame, block.ack)


func test_newer_held_state_and_movement_ack_preserve_pending_action() -> void:
	_start(false)
	await _ticks(16)
	var view := _owner.player_world.avatar_for(_id)
	view.feedback.start("interact/77", view.feedback.Policy.WAIT)
	var block := OwnerCheckpointFixture.codec().decode(
		OwnerCheckpointFixture.codec().encode(view.latest_owner_baseline())
	)
	var frame := view.timeline.latest().duplicate()
	block.tick += 10
	block.ack = 40
	block.disposition = OwnerCheckpointSnapshot.Disposition.FRESH
	block.last_fresh_tick = block.tick
	_send(block, frame, view.lifetime)
	block.tick += 1
	block.disposition = OwnerCheckpointSnapshot.Disposition.HELD
	block.discontinuities += 1
	frame.position += Vector3.RIGHT
	_send(block, frame, view.lifetime)
	var held := view.latest_owner_baseline()
	assert_int(held.tick).is_equal(block.tick)
	assert_vector(view.timeline.latest().position).is_equal(frame.position)
	block.tick -= 1
	_send(block, frame, view.lifetime)
	block.tick += 5
	block.life -= 1
	_send(block, frame, view.lifetime)
	block.life = view.lifetime
	block.binding += 9
	_send(block, frame, view.lifetime)
	assert_object(view.latest_owner_baseline()).is_same(held)
	assert_bool(view.feedback.pending.has("interact/77")).is_true()


func test_incompatible_hello_is_rejected_at_admission(
	protocol: int,
	expected: String,
	_test_parameters := [
		[26, "Protocol version mismatch"], [Config.PROTOCOL_VERSION, "Simulation schema mismatch"]
	]
) -> void:
	_start(false)
	var old := _branch(3)
	var failures: Array[String] = []
	old.session_failed.connect(func(reason: String): failures.append(reason))
	assert_int(old.join("memory", 1863)).is_equal(OK)
	var session := old._session
	if old.multiplayer.connected_to_server.is_connected(session._connected):
		old.multiplayer.connected_to_server.disconnect(session._connected)
	var hello := func(): session._hello.rpc_id(1, protocol, session.config.content_version, "")
	old.multiplayer.connected_to_server.connect(hello, CONNECT_ONE_SHOT)
	_pump()
	assert_array(failures).contains_exactly([expected])
	assert_int(_server.players().size()).is_equal(1)
	assert_object(_owner.local_player()).is_not_null()


func test_remote_holder_body_and_marker_share_render_time_after_reorder() -> void:
	_start(false)
	var endpoint := _join(3, 1862).player_world
	var remote := endpoint.avatar_for(_id)
	var body := RigidBody3D.new()
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	body.add_child(mesh)
	var grip := Marker3D.new()
	grip.position = Vector3.UP * 0.25
	body.add_child(grip)
	endpoint.active_level().add_child(body)
	endpoint.bodies.track("crate", body)
	var entities := endpoint.world.entities
	endpoint.world.holders["crate"] = _id
	var frame := remote.timeline.latest().duplicate()
	var marker := remote.actor.player_interaction_component.carryable_position
	var offset := marker.global_position - remote.actor.global_position
	var base: Vector3 = remote.actor.global_position
	var stamp: int = frame.tick + 60
	frame.revision += 1
	for step: int in [0, 12, 8]:
		frame.tick = stamp + step
		frame.position = base + Vector3.RIGHT * step * 0.1
		endpoint._receive_pose(_id, remote.lifetime, frame.duplicate())
	for step: int in [0, 9, 5]:
		var pose := Transform3D(Basis.IDENTITY, base + offset + Vector3.RIGHT * step * 0.1)
		var row := ["crate", pose, Vector3.RIGHT * 6, Vector3.ZERO, step == 0, stamp, false]
		endpoint.bodies._receive(entities.level_key, endpoint.world.binding(), stamp + step, [row])
	endpoint._process(1.0 / 60)
	var displayed := endpoint.bodies.displayed_rigid_pose("crate")
	assert_float(remote.actor.global_position.x - base.x).is_between(0.59, 0.65)
	assert_float(displayed.origin.distance_to(marker.global_position)).is_less(0.002)
	var shown_grip := endpoint.bodies.displayed_rigid_pose("crate", grip)
	var expected := marker.global_position + grip.position
	assert_float(shown_grip.origin.distance_to(expected)).is_less(0.002)
	var relative: Transform3D = endpoint.bodies.observed_grip("crate", grip)
	assert_float((marker.global_transform * relative).origin.distance_to(expected)).is_less(0.002)
	endpoint.world.holders.erase("crate")
	assert_that(endpoint.bodies.observed_grip("crate", grip)).is_null()
	# A delayed sample from an earlier visit to this resident epoch cannot reseed playback.
	var stale := ["crate", Transform3D.IDENTITY, Vector3.ZERO, Vector3.ZERO, true, stamp, true]
	endpoint.bodies._receive(entities.level_key, endpoint.world.binding() - 1, stamp + 99, [stale])
	assert_int(endpoint.bodies._timelines["crate"].tick).is_equal(stamp + 9)


func test_action_waits_for_input_across_ui_and_result_repairs_dropped_poses() -> void:
	_start(false)
	var observer := _join(3, 1865)
	await _ticks(12)
	var view := _owner.player_world.avatar_for(_id)
	var stock := _owner.player_world.inventory
	var results := []
	view.feedback.resolved.connect(results.append)
	_network[2].configure(1, 1, {"loss": 1.0})
	_network[2].configure(1, 2, {"delay_ms": 75, "jitter_ms": 10})
	var req := stock.make_request("unbind", [999])
	var target := view.actor.last_consumed_sequence + 3
	req.sequence = target & 0xffffffff
	stock.dispatch(req)
	stock.dispatch(req)
	view.actor.player_hud.set_inventory_visibility(true)
	_pump()
	assert_int(view.feedback.pending.size()).is_equal(1)
	await _ticks(24)
	assert_int(results.size()).is_equal(1)
	assert_str(results[0].status).is_equal("rejected")
	assert_int(results[0].sequence).is_equal(target)
	assert_dict(view.feedback.pending).is_empty()
	assert_int(observer.player_world.avatar_for(_id).feedback.delivered).is_zero()
	var earlier := stock.make_request("unbind", [999])
	var later := stock.make_request("unbind", [999])
	stock.dispatch(later)
	stock.dispatch(earlier)
	stock.dispatch(earlier)
	await _ticks(18)
	assert_int(results.size()).is_equal(3)
	assert_str(results[2].id).is_equal("inventory/%d" % earlier.request_id)
	assert_str(results[2].status).is_equal("superseded")
	assert_dict(view.feedback.pending).is_empty()


func test_request_at_u32_wrap_and_reconnect_with_trigger_down() -> void:
	_start(false)
	var authority := _server.player_world.avatar_for(_id)
	var client := _owner.player_world.actions.local_avatar()
	client.actor.set_physics_process(false)
	authority.actor.last_consumed_sequence = 0xfffffffe
	authority.source._ack = 0xfffffffe
	authority.source._latest_received = 0xfffffffe
	var req := _owner.player_world.inventory.make_request("unbind", [999])
	req.sequence = 0
	var outcomes := []
	client.feedback.resolved.connect(outcomes.append)
	_owner.player_world.inventory.dispatch(req)
	_pump()
	assert_array(outcomes).is_empty()
	var command := ActorCommand.new()
	command.held = 1 << LegacyActorInput.wire(&"input_primary")
	var channel := _owner.player_world.command_channel
	var packet := PackedByteArray()
	for seq in [0xffffffff, 0x100000000]:
		command.sequence = seq
		packet = channel.packet(command)
	_owner.player_world._commands.rpc_id(1, authority.lifetime, authority.revision, packet)
	await _ticks(6)
	assert_int(outcomes.size()).is_equal(1)
	assert_int(outcomes[0].sequence).is_equal(0x100000000)
	(
		assert_bool(
			authority.actor.current_command.is_held(LegacyActorInput.wire(&"input_primary"))
		)
		. is_true()
	)
	var old_life := client.lifetime
	_owner.disconnect_session()
	_pump()
	var returning := _join(4, 1861)
	var next := returning.player_world.actions.local_avatar()
	assert_int(next.lifetime).is_greater(old_life)
	returning.player_world._commands.rpc_id(1, old_life, 0, packet)
	_pump()
	var fresh := _server.player_world.avatar_for(_id)
	assert_int(fresh.source.last_fresh_sequence).is_equal(-1)
	(
		assert_bool(fresh.actor.current_command.is_held(LegacyActorInput.wire(&"input_primary")))
		. is_false()
	)
	assert_dict(next.feedback.pending).is_empty()


func test_first_weapon_claim_after_idle_and_loss_of_all_redundant_copies() -> void:
	_start(false)
	var endpoint := _owner.player_world
	var replica := endpoint.actions.local_avatar()
	replica.actor.set_physics_process(false)
	var outcomes := []
	replica.feedback.resolved.connect(outcomes.append)
	var cmd := ActorCommand.new()
	cmd.sequence = 64
	cmd.add_edge(LegacyActorInput.wire(&"input_primary"))
	endpoint.actions.claim_command(replica, cmd)
	_pump()
	assert_array(outcomes).is_empty()
	var packet := endpoint.command_channel.packet(cmd)
	endpoint._commands.rpc_id(1, replica.lifetime, replica.revision, packet)
	await _ticks(8)
	assert_int(outcomes.size()).is_equal(1)
	assert_int(outcomes[0].sequence).is_equal(64)
	assert_str(outcomes[0].reason).is_equal("No equipped item")
	_network[1].configure(2, 1, {"loss": 1.0})
	cmd.sequence = 65
	endpoint.actions.claim_command(replica, cmd)
	for sequence in range(65, 69):
		cmd.sequence = sequence
		packet = endpoint.command_channel.packet(cmd)
		endpoint._commands.rpc_id(1, replica.lifetime, replica.revision, packet)
		cmd.edges.clear()
		await _ticks(1)
	await _ticks(26)
	assert_int(outcomes.size()).is_equal(2)
	assert_int(outcomes[1].sequence).is_equal(65)
	assert_str(outcomes[1].status).is_equal("superseded")
	assert_str(outcomes[1].reason).is_equal("Command expired")
