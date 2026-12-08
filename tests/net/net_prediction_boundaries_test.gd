extends "prediction_session_suite.gd"


func test_lost_impulse_restores_post_impact_and_replays_pending_walk() -> void:
	await _ticks(45)
	_driver.walking = true
	await _ticks(12)
	var prediction := _owner.prediction
	var generation := prediction.baseline.generation
	_network[2].configure(1, 1, {"loss": 1.0})
	_authority.actor.apply_external_force(Vector3.RIGHT * 6)
	await _ticks(4)
	assert_bool(prediction.active).is_true()
	_network[2].configure(1, 1, {"loss": 0.0})
	for i in 8:
		await _ticks(1)
		var block := prediction.queued
		if (
			block
			and MotorMotionRecord.state(block)
			and MotorMotionRecord.state(block).transform.origin.x > 0.05
		):
			assert_int(block.generation).is_equal(generation)
			assert_object(MotorMotionRecord.state(block)).is_not_null()
			var z := _owner.actor.camera.global_position.z
			var resets := prediction.hard_resets
			prediction.begin_tick()
			assert_bool(prediction.active).is_true()
			assert_float(prediction.render_offset.length()).is_between(0.001, prediction.OFFSET_CAP)
			assert_int(prediction.hard_resets).is_equal(resets)
			var pending := range(block.ack + 1, prediction.newest + 1)
			assert_array(prediction.last_replay).contains_exactly(pending)
			await _ticks(1)
			assert_float(_owner.actor.camera.global_position.z).is_less(z)
			return
	fail("Missing post-impulse checkpoint after packet loss")


func test_local_dynamic_support_waits_for_crossing_ack_and_continues_sending() -> void:
	await _ticks(45)
	var platform := AnimatableBody3D.new()
	var hull := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4, 1, 4)
	hull.shape = box
	platform.add_child(hull)
	platform.position = _owner.actor.position - Vector3.UP * 1.25
	_client.player_world.active_level().add_child(platform)
	_client.player_world.world.contact_space.bind(platform)
	_network[2].configure(1, 1, {"delay_ms": 100})
	await _ticks(4)
	var prediction := _owner.prediction
	assert_bool(prediction.active).is_false()
	var crossing := prediction._boundary_sequence
	assert_int(crossing).is_greater(prediction.baseline.ack)
	var packets := _channel.packets
	platform.free()
	for i in 18:
		await _ticks(1)
		if prediction.baseline.ack < crossing:
			assert_bool(prediction.active).is_false()
	assert_int(_channel.packets - packets).is_equal(18)
	assert_bool(prediction.active).is_true()
	assert_int(prediction.baseline.ack).is_greater_equal(crossing)
	assert_vector(prediction.render_offset).is_equal(Vector3.ZERO)


func test_ledge_capture_remains_predicted_while_pose_delivery_is_held() -> void:
	for branch in [_server, _client]:
		var level: Node = branch.player_world.active_level()
		var ledge := StaticBody3D.new()
		ledge.name = "MovingBank"
		ledge.constant_linear_velocity = Vector3.RIGHT * 0.1
		var hull := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(4, 1, 5)
		hull.shape = box
		ledge.add_child(hull)
		ledge.position = Vector3(0, 1.25, -4.3)
		level.add_child(ledge)
		branch.player_world.world.contact_space.bind(ledge)
	await _ticks(40)
	_network[2].configure(1, 1, {"loss": 1.0})
	_driver.walking = true
	await _ticks(17)
	_driver.held = 1 << LegacyActorInput.wire(&"movement_jump")
	for i in 22:
		await _ticks(1)
		if (
			_owner.prediction.state
			and _owner.prediction.state.mode == MotorState.Mode.LEDGE_CLIMBING
		):
			break
	assert_bool(_owner.prediction.active).is_true()
	assert_int(_owner.prediction.state.mode).is_equal(MotorState.Mode.LEDGE_CLIMBING)
	_driver.held = 0
	_driver.reverse = true
	_network[2].configure(1, 1, {"loss": 0.0})
	var saw_capture := false
	for i in 100:
		await _ticks(1)
		saw_capture = (
			saw_capture
			or (
				_authority.actor.current_moving_state
				== CogitoPlayerAdvanced.MovingState.LEDGE_CLIMBING
			)
		)
	assert_bool(saw_capture).is_true()
	assert_bool(_owner.prediction.active).is_true()


func test_same_tick_climb_jump_off_and_restore() -> void:
	await _ticks(45)
	_ear = AudioTest.Recorder.new(_owner)
	await _stage_volume(Vector3(-10, 4, 0.2))
	var s := _owner.prediction.state
	assert_int(s.mode).is_equal(MotorState.Mode.LADDER_CLIMBING)
	assert_int(s.ladder_ticks).is_greater(0)
	_network[2].configure(1, 1, {"delay_ms": 65})
	var start := _owner.actor.position.y
	_driver.walking = true
	await _ticks(1)
	assert_float(_owner.actor.position.y - start).is_equal_approx(2.0 / 60, 0.00001)
	await _ticks(5)
	await _push_in_volume(MotorState.Mode.LADDER_CLIMBING)
	_driver.reverse = true
	start = _owner.actor.position.y
	await _ticks(1)
	assert_float(_owner.actor.position.y - start).is_equal_approx(-2.0 / 60, 0.00001)
	var push_tick := _server.player_world._tick
	_authority.actor.position.x += 0.30
	await _ticks(3)
	_driver.held = 1 << LegacyActorInput.wire(&"movement_jump")
	await _ticks(1)
	var departure := _owner.actor.last_consumed_sequence
	assert_int(_owner.prediction.state.mode).is_equal(MotorState.Mode.JUMPING)
	assert_int(_ear.jumps).is_equal(1)
	_driver.held = 0
	var crossed := false
	for i in 10:
		var block := _owner.prediction.queued
		if (
			block
			and MotorMotionRecord.state(block)
			and block.tick > push_tick
			and block.ack < departure
		):
			assert_int(MotorMotionRecord.state(block).mode).is_equal(
				MotorState.Mode.LADDER_CLIMBING
			)
			assert_int(MotorMotionRecord.state(block).ladder_ticks).is_greater(0)
			_verify_replay(block)
			assert_bool(departure in _owner.prediction.last_replay).is_true()
			var post := _owner.prediction.post_at(departure)
			assert_int(post.mode).is_equal(MotorState.Mode.JUMPING)
			assert_bool(post.on_ladder).is_false()
			print("PR6 REPLAY jump-off sequence=", departure, " from ladder ack=", block.ack)
			crossed = true
			break
		await _ticks(1)
	assert_bool(crossed).is_true()
	await _replay_after_spend()
	assert_int(_ear.jumps).is_equal(1)


func test_same_tick_dive_and_restore_rise_to_surface() -> void:
	await _ticks(45)
	_ear = AudioTest.Recorder.new(_owner)
	await _stage_volume(Vector3(10, 9, 0))
	_network[2].configure(1, 1, {"delay_ms": 65})
	var start := _owner.actor.position.y
	var initial := _owner.prediction.state
	var profile := _owner.prediction.solver.profile
	var dt := 1.0 / _owner.prediction.baseline.rate
	var weight := dt * profile.lerp_speed
	var speed := lerpf(initial.current_speed, profile.swimming_speed, weight)
	var expected := lerpf(initial.main_velocity.y, -speed * initial.speed_multiplier, weight) * dt
	_driver.held = 1 << LegacyActorInput.wire(&"movement_crouch")
	await _ticks(1)
	var dive_delta := _owner.actor.position.y - start
	assert_float(dive_delta).is_less(0)
	assert_float(dive_delta).is_equal_approx(expected, 0.000001)
	print("PR6 INPUT dive dy=", dive_delta, " expected=", expected)
	assert_int(_owner.prediction.state.mode).is_equal(MotorState.Mode.SWIMMING)
	assert_bool(_owner.prediction.state.submerged).is_true()
	await _ticks(8)
	await _push_in_volume(MotorState.Mode.SWIMMING)
	_driver.held = 1 << LegacyActorInput.wire(&"movement_jump")
	await _ticks(125)
	assert_float(_owner.actor.position.y).is_greater(start)
	assert_bool(_owner.prediction.state.submerged).is_false()
	assert_float(absf(_owner.actor.velocity.y)).is_less(0.02)
	assert_int(_ear.strokes).is_greater(0)


func test_climb_and_swim_rubber_banding(_timeout := 45000) -> void:
	await _ticks(45)
	_network[2].drop_every_tenth_command = true
	for rtt: int in [0, 16, 100, 150]:
		for peer: int in [1, 2]:
			_network[peer].configure(3 - peer, 1, preload("packet_schedule.gd").profile(rtt))
		for swimming: bool in [false, true]:
			_driver.held = 0
			_driver.walking = false
			await _stage_volume(Vector3(10, 8, 0) if swimming else Vector3(-10, 4, 0.2))
			await _ticks(35)
			var mode := MotorState.Mode.SWIMMING if swimming else MotorState.Mode.LADDER_CLIMBING
			assert_int(_owner.prediction.state.mode).is_equal(mode)
			var samples: Array[float] = []
			var depth := 0
			var last_tick := -1
			var resets := 0
			var initial := _owner.prediction.reasons.duplicate()
			for i in 90:
				_driver.walking = not swimming
				_driver.reverse = i >= 45
				_driver.held = (
					(
						1
						<< (
							LegacyActorInput.wire(&"movement_crouch")
							if i < 45
							else LegacyActorInput.wire(&"movement_jump")
						)
					)
					if swimming
					else 0
				)
				await _ticks(1)
				var prediction := _owner.prediction
				resets += int(not prediction.active)
				if last_tick != prediction.baseline.tick:
					last_tick = prediction.baseline.tick
					samples.append(prediction.last_position_error)
					if prediction.last_restore_tick == last_tick:
						depth = maxi(depth, prediction.last_replay.size())
			samples.sort()
			var p95 := samples[ceili(samples.size() * 0.95) - 1]
			print(
				"PR6 LANE ",
				"swim" if swimming else "ladder",
				" ",
				rtt,
				" ",
				JSON.stringify(
					{
						"p50": samples[samples.size() >> 1],
						"p95": p95,
						"max": samples.back(),
						"depth": depth,
						"resets": resets,
						"suspensions": _owner.prediction.reasons
					}
				)
			)
			assert_int(resets).is_zero()
			assert_dict(_owner.prediction.reasons).is_equal(initial)
			assert_float(p95).is_less_equal(0.02)


func test_swim_ledge_capture_stays_predicted() -> void:
	for branch in [_server, _client]:
		var bank := StaticBody3D.new()
		bank.name = "Bank"
		var hull := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(4, 1, 5)
		hull.shape = box
		bank.add_child(hull)
		bank.position = Vector3(10, 11.8, -6.4)
		branch.player_world.active_level().add_child(bank)
		branch.player_world.world.contact_space.bind(bank)
	await _ticks(40)
	await _stage_volume(Vector3(10, 11.3, 0))
	_network[2].configure(1, 1, {"delay_ms": 50})
	_driver.held = 1 << LegacyActorInput.wire(&"movement_jump")
	_driver.walking = true
	var captured := false
	var predicted := false
	var reasons := _owner.prediction.reasons.duplicate()
	for i in 180:
		await _ticks(1)
		captured = (
			captured or _authority.actor.current_moving_state == MotorState.Mode.LEDGE_CLIMBING
		)
		assert_bool(_owner.prediction.active).is_true()
		predicted = (predicted or _owner.prediction.state.mode == MotorState.Mode.LEDGE_CLIMBING)
		if captured and predicted and _owner.prediction.state.mode == MotorState.Mode.IDLE:
			break
	assert_dict(_owner.prediction.reasons).is_equal(reasons)
	assert_bool(captured and predicted).is_true()
	assert_bool(_owner.prediction.active).is_true()
	assert_array(_entries).is_empty()


func test_live_volume_audio_edges_and_vertical_steps() -> void:
	await _ticks(40)
	_ear = AudioTest.Recorder.new(_owner)
	for branch in [_server, _client]:
		var pool: Area3D = branch.player_world.active_level().get_node("Pool")
		pool.position = Vector3(0, 1, 0)
		pool.force_update_transform()
		var space: RefCounted = branch.player_world.world.contact_space
		space.place(space.proxies[pool], pool.global_transform)
	await _ticks(3)
	assert_int(_owner.prediction.state.mode).is_equal(MotorState.Mode.SWIMMING)
	assert_int(_ear.strokes).is_equal(1)
	for branch in [_server, _client]:
		var pool: Area3D = branch.player_world.active_level().get_node("Pool")
		pool.position = Vector3(10, 6, 0)
		pool.force_update_transform()
		var space: RefCounted = branch.player_world.world.contact_space
		space.place(space.proxies[pool], pool.global_transform)
	await _ticks(5)
	assert_int(_ear.strokes).is_equal(2)
	await _stage_volume(Vector3(-10, 4, 0.2))
	_driver.walking = true
	var initial := _ear.feet.footsteps
	await _ticks(45)
	assert_int(_ear.feet.footsteps).is_greater(initial)
	assert_int(_ear.strokes).is_equal(2)
