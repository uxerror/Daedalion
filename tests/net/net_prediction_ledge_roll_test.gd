extends "prediction_session_suite.gd"

const MODE := MotorState.Mode
const STAGE := MotorState.LedgeStage


func _approach() -> void:
	_driver.walking = true
	await _ticks(17)
	_driver.held = 1 << LegacyActorInput.wire(&"movement_jump")


func test_air_capture_and_replay_crouched_middle_after_push() -> void:
	_bank()
	await _ticks(45)
	_ear = AudioTest.Recorder.new(_owner)
	_network[2].configure(1, 1, {"delay_ms": 50})
	await _approach()
	var rising := false
	for i in 75:
		var height := _owner.actor.position.y
		await _ticks(1)
		assert_bool(_owner.prediction.active).is_true()
		var s := _owner.prediction.state
		if s.mode != MODE.LEDGE_CLIMBING:
			continue
		if not rising:
			assert_int(s.ledge_stage).is_equal(STAGE.RISE)
			assert_float(s.transform.origin.y - height).is_equal_approx(2.5 / 60, 0.0001)
			rising = true
		if s.ledge_stage == STAGE.MIDDLE:
			assert_bool(s.try_crouch and s.crouching_shape).is_true()
			_driver.held = 0
			await _push_in_volume(MODE.LEDGE_CLIMBING)
			await _ticks(65)
			_driver.walking = false
			await _ticks(40)
			_assert_rest()
			return
	fail("No predicted rise/middle crossing")


func test_release_on_first_rise_tick_and_capture_on_grounded_jump() -> void:
	_bank()
	await _ticks(45)
	await _stage_volume(Vector3(0, 0.802, -1.40))
	await _ticks(12)
	var start := _owner.actor.position
	_driver.walking = true
	_driver.held = 1 << LegacyActorInput.wire(&"movement_jump")
	await _ticks(1)
	var seq := _owner.prediction.newest
	assert_int(_owner.prediction.state.mode).is_equal(MODE.LEDGE_CLIMBING)
	assert_float(_owner.actor.position.y - start.y).is_equal_approx(
		2.5 / 60, _owner.actor.safe_margin
	)
	_driver.held = 0
	await _ticks(1)
	assert_int(_owner.prediction.state.mode).is_not_equal(MODE.LEDGE_CLIMBING)
	var observed := false
	for i in 10:
		var actor := _authority.actor
		if actor.last_consumed_sequence == seq:
			assert_int(actor.current_moving_state).is_equal(MODE.LEDGE_CLIMBING)
			observed = true
		elif actor.last_consumed_sequence == seq + 1:
			assert_int(actor.current_moving_state).is_not_equal(MODE.LEDGE_CLIMBING)
		await _ticks(1)
	assert_bool(observed).is_true()


func test_static_ledge_starts_moving_during_rise(
	rotating: bool, _test_parameters := [[false], [true]]
) -> void:
	_bank()
	await _ticks(45)
	await _stage_volume(Vector3(0, 0.802, -1.40))
	await _ticks(12)
	_network[2].configure(1, 1, {"delay_ms": 80})
	_driver.walking = true
	_driver.held = 1 << LegacyActorInput.wire(&"movement_jump")
	await _ticks(5)
	var actor := _authority.actor
	assert_int(actor.current_moving_state).is_equal(MODE.LEDGE_CLIMBING)
	assert_int(_owner.prediction.state.mode).is_equal(MODE.LEDGE_CLIMBING)
	for branch in [_server, _client]:
		var bank: StaticBody3D = branch.player_world.active_level().get_node("TrainingBank")
		if rotating:
			bank.constant_angular_velocity = Vector3.UP * 0.1
		else:
			bank.constant_linear_velocity = Vector3.RIGHT * 0.1
	var initial_reasons := _owner.prediction.reasons.duplicate()
	var start := actor.position
	var count := actor.authority_solve_count
	var commits := actor.authority_movement.solves
	await _ticks(1)
	assert_int(actor.authority_solve_count - count).is_equal(1)
	assert_int(actor.authority_movement.solves - commits).is_equal(1)
	assert_bool(_owner.prediction.active).is_true()
	var delta := actor.position - start
	assert_float(delta.y).is_equal_approx(actor.climbing_speed / 60, actor.safe_margin)
	print("PR7 CROSS static->moving ledge ", delta)
	for i in 30:
		await _ticks(1)
		if actor.is_in_ledge_climbing_middle_stage:
			break
	assert_bool(actor.is_in_ledge_climbing_middle_stage).is_true()
	for branch in [_server, _client]:
		var bank: StaticBody3D = branch.player_world.active_level().get_node("TrainingBank")
		bank.constant_linear_velocity = Vector3.ZERO
		bank.constant_angular_velocity = Vector3.ZERO
	start = actor.position
	count = actor.authority_solve_count
	commits = actor.authority_movement.solves
	await _ticks(1)
	assert_int(actor.authority_solve_count - count).is_equal(1)
	assert_int(actor.authority_movement.solves - commits).is_equal(1)
	assert_int(actor._motion.ledge_stage).is_equal(STAGE.MIDDLE)
	delta = actor.position - start
	assert_float(delta.y).is_equal_approx(actor.climbing_speed / 60, actor.safe_margin)
	print("PR7 CROSS moving->static ledge ", delta)
	await _ticks(14)
	assert_int(MotorMotionRecord.state(_owner.prediction.baseline).mode).is_equal(
		MODE.LEDGE_CLIMBING
	)
	assert_bool(_owner.prediction.active).is_true()
	assert_dict(_owner.prediction.reasons).is_equal(initial_reasons)


func test_matched_ledge_and_roll_routes_under_loss(_timeout := 55000) -> void:
	_bank()
	await _ticks(45)
	_network[2].drop_every_tenth_command = true
	for rtt: int in [0, 16, 100, 150]:
		for peer: int in [1, 2]:
			_network[peer].configure(3 - peer, 1, preload("packet_schedule.gd").profile(rtt))
		for mode in [MODE.LEDGE_CLIMBING, MODE.ROLLING]:
			await _measure(mode, rtt)


func _measure(mode: int, rtt: int) -> void:
	_driver.held = 0
	_driver.walking = false
	var ledge := mode == MODE.LEDGE_CLIMBING
	await _stage_volume(Vector3.UP if ledge else Vector3(0, 6, 0))
	if ledge:
		await _ticks(30)
		await _approach()
	var prediction := _owner.prediction
	var initial := prediction.reasons.duplicate()
	var errors: Array[float] = []
	var resets := 0
	var depth := 0
	var matched := 0
	var seen := false
	for i in 165:
		await _ticks(1)
		resets += int(not prediction.active)
		if not prediction.active:
			continue
		if prediction.state.mode == mode:
			seen = true
		elif seen:
			_driver.held = 0
			_driver.walking = false
		var block := prediction.queued
		if block and MotorMotionRecord.state(block):
			var post := prediction.post_at(block.ack)
			if post:
				errors.append(
					post.transform.origin.distance_to(
						MotorMotionRecord.state(block).transform.origin
					)
				)
				if MotorMotionRecord.state(block).mode == mode:
					matched += 1
					assert_int(post.mode).is_equal(mode)
					assert_int(post.ledge_stage).is_equal(
						MotorMotionRecord.state(block).ledge_stage
					)
					assert_int(post.roll_ticks).is_equal(MotorMotionRecord.state(block).roll_ticks)
		depth = maxi(depth, prediction.last_replay.size())
	assert_int(matched).is_greater(5)
	assert_bool(seen).is_true()
	assert_dict(prediction.reasons).is_equal(initial)
	assert_int(resets).is_zero()
	errors.sort()
	var p95 := errors[ceili(errors.size() * 0.95) - 1]
	var row := {
		"p50": errors[errors.size() >> 1],
		"p95": p95,
		"max": errors.back(),
		"depth": depth,
		"resets": resets,
		"matched": matched,
		"suspensions": prediction.reasons
	}
	print("PR7 LANE ", MODE.keys()[mode], " ", rtt, " ", JSON.stringify(row))
	assert_float(p95).is_less_equal(0.02)
