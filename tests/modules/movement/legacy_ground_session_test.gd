class_name LegacyGroundSessionTest
extends "res://tests/net/prediction_session_suite.gd"


func before_test() -> void:
	pass


func _start_without(absent: Array[String]) -> void:
	var profile := GameProfile.new()
	profile.id = "ground_session"
	var actor := ArchetypeEntry.new()
	actor.archetype_id = "runner"
	for id: String in LegacyActorInput.layout().modules:
		if id not in absent:
			actor.fragments.append(id)
	profile.archetypes.append(actor)
	profile.world_defaults.actor_archetype = actor.archetype_id
	var path := create_temp_dir("profiles").path_join("actor.tres")
	assert_int(ResourceSaver.save(profile, path)).is_equal(OK)
	var original: Variant = ProjectSettings.get_setting(Framework.PROFILE_SETTING)
	ProjectSettings.set_setting(Framework.PROFILE_SETTING, path)
	super.before_test()
	ProjectSettings.set_setting(Framework.PROFILE_SETTING, original)


func test_bunny_omitted_during_jump_acknowledgements() -> void:
	_start_without(["movement.bunny_hop"])
	await _ticks(45)
	var prediction := _owner.prediction
	var corrections := prediction.corrections
	var seen := PackedInt32Array()
	_driver.tap = true
	var peak := 0.0
	for tick in 22:
		await _ticks(1)
		peak = maxf(peak, prediction.state.main_velocity.y)
		var ack := prediction.baseline
		assert_bool(ack.module_values.has(&"movement.bunny_hop.state")).is_false()
		if ack.ack not in seen:
			seen.append(ack.ack)
	assert_float(peak).is_greater(1.0)
	assert_int(seen.size()).is_greater_equal(3)
	assert_float(prediction.state.bunny_hop_speed).is_zero()
	assert_float(_authority.actor.capture_movement_state().bunny_hop_speed).is_zero()
	assert_int(prediction.corrections).is_equal(corrections)
	var block := prediction.baseline
	var post := MotorMotionRecord.state(block).duplicate() as MotorState
	post.bunny_hop_speed = 17
	assert_bool(prediction._matches(block, block, post)).is_true()
	post.jump_target_speed += 5
	assert_bool(prediction._matches(block, block, post)).is_false()


func test_stripped_legacy_connections_and_toggle() -> void:
	_start_without(["movement.slide", "movement.posture", "movement.landing"])
	await _ticks(40)
	var prediction := _owner.prediction
	var block := prediction.baseline
	for id: String in ["movement.slide.state", "movement.posture.state", "movement.landing.state"]:
		assert_bool(block.module_values.has(id)).is_false()
	var actor := _authority.actor
	var tuning := actor.capture_movement_profile()
	assert_bool(tuning.posture_enabled).is_false()
	assert_bool(tuning.slide_enabled).is_false()
	assert_object(actor.sliding_timer).is_null()
	(
		assert_bool(
			actor.animation_player.animation_finished.is_connected(
				actor._on_animation_player_animation_finished
			)
		)
		. is_false()
	)
	for connection in actor.get_incoming_connections():
		assert_bool(connection.callable.get_method() == &"_on_sliding_timer_timeout").is_false()
	for path: String in [
		"Moving/Grounded/Sliding",
		"Moving/Grounded/Rolling",
		"Moving/Airborne/FreeFall",
		"BodyPosture/Standing",
		"BodyPosture/Crouching"
	]:
		var state := actor.state_chart.get_node("Root/" + path) as StateChartState
		for sig: Signal in [
			state.state_entered, state.state_exited, state.state_physics_processing
		]:
			for connection in sig.get_connections():
				(
					assert_bool(connection.callable.get_object() == actor)
					. override_failure_message(path + "/" + str(sig.get_name()))
					. is_false()
				)
	var cmd := ActorCommand.new()
	cmd.toggle_crouch = true
	cmd.sequence = block.ack + 1
	cmd.add_edge(LegacyActorInput.wire(&"movement_crouch"))
	var post := MotorMotionRecord.state(block).duplicate() as MotorState
	assert_bool(prediction.solver.advance(post, cmd, block)).is_true()
	assert_bool(post.try_crouch).is_false()
	assert_bool(post.crouching_shape).is_false()
	var events: Array[StringName] = []
	actor.state_chart.event_received.connect(events.append)
	_driver.held = 1 << LegacyActorInput.wire(&"movement_crouch")
	await _ticks(3)
	assert_bool(actor.try_crouch).is_false()
	assert_bool(&"crouch" in events or &"stand_up" in events).is_false()


func test_fall_without_landing_owner() -> void:
	_start_without(["movement.landing"])
	await _ticks(40)
	var actor := _authority.actor
	var health := actor.get_node("HealthAttribute") as CogitoAttribute
	assert_bool(_owner.prediction.baseline.module_values.has(&"movement.landing.state")).is_false()
	_ear = AudioTest.Recorder.new(_owner)
	var initial := health.value_current
	var events: Array[StringName] = []
	actor.state_chart.event_received.connect(events.append)
	await _stage_volume(Vector3(0, 7, 0))
	actor.main_velocity.y = -48.0
	var fell := false
	for tick in 40:
		await _ticks(1)
		fell = fell or actor.current_moving_state == MotorState.Mode.FREE_FALL
	assert_bool(fell).is_false()
	assert_bool(&"roll" in events or &"fall" in events).is_false()
	assert_float(health.value_current).is_equal(initial)
	assert_int(_ear.feet.landings).is_zero()


func test_standing_up_with_slide_omitted_leaves_timer_untouched() -> void:
	_start_without(["movement.slide"])
	await _ticks(40)
	var prediction := _owner.prediction
	var block := prediction.baseline
	assert_bool(block.module_values.has(&"movement.slide.state")).is_false()
	var post := MotorMotionRecord.state(block).duplicate() as MotorState
	var cmd := ActorCommand.new()
	cmd.sequence = block.ack + 1
	cmd.held = 1 << LegacyActorInput.wire(&"movement_crouch")
	assert_bool(prediction.solver.advance(post, cmd, block)).is_true()
	assert_int(post.posture).is_equal(MotorState.Posture.CROUCHING)
	post.slide_remaining = 0.75
	post.slide_stopped = false
	cmd.sequence += 1
	cmd.held = 0
	assert_bool(prediction.solver.advance(post, cmd, block)).is_true()
	assert_int(post.posture).is_equal(MotorState.Posture.STANDING)
	assert_float(post.slide_remaining).is_equal(0.75)
	assert_bool(post.slide_stopped).is_false()


func test_roll_with_posture_omitted_emits_no_posture_command() -> void:
	_start_without(["movement.slide", "movement.posture"])
	await _ticks(40)
	var events: Array[StringName] = []
	var actor := _authority.actor
	actor.state_chart.event_received.connect(events.append)
	await _stage_volume(Vector3(0, 6, 0))
	var rolled := false
	var latched := false
	for tick in 150:
		await _ticks(1)
		rolled = rolled or actor.current_moving_state == MotorState.Mode.ROLLING
		latched = latched or actor.try_crouch or actor.standing_collision_shape.disabled
	assert_bool(rolled).is_true()
	assert_bool(latched).is_false()
	assert_bool(&"stand_up" in events or &"crouch" in events).is_false()


func _place_pool(position: Vector3) -> void:
	for branch in [_server, _client]:
		var pool: Area3D = branch.player_world.active_level().get_node("Pool")
		pool.position = position
		pool.force_update_transform()
		var space: RefCounted = branch.player_world.world.contact_space
		space.place(space.proxies[pool], pool.global_transform)


func _assert_temporary_hull(s: MotorState, low: bool) -> void:
	assert_bool(s.standing_shape).is_equal(not low)
	assert_bool(s.crouching_shape).is_equal(low)
	assert_bool(s.try_crouch).is_false()
	assert_int(s.posture).is_equal(MotorState.Posture.STANDING)


func _assert_actor_hull(low: bool) -> void:
	var actor := _authority.actor
	var expected := actor.crouching_collision_shape if low else actor.standing_collision_shape
	assert_bool(actor.motor.active_shape == expected).is_true()
	_assert_temporary_hull(actor.capture_movement_state(), low)


func _advance_decoded(block: OwnerCheckpointSnapshot, held := 0) -> MotorState:
	assert_bool(block.module_values.has(&"movement.posture.state")).is_false()
	var state := MotorMotionRecord.state(block).duplicate() as MotorState
	var cmd := ActorCommand.new()
	cmd.sequence = block.ack + 1
	cmd.held = held
	assert_bool(_owner.prediction.solver.advance(state, cmd, block)).is_true()
	return state


# Consume the actual queued checkpoint while the predicted post for its sequence still exists.
func _check_hull_ack(block: OwnerCheckpointSnapshot, mismatch := "") -> void:
	var prediction := _owner.prediction
	var decoded := MotorMotionRecord.state(block)
	var post := prediction.post_at(block.ack)
	assert_object(post).is_not_null()
	if post == null:
		return
	assert_int(block.disposition).is_equal(OwnerCheckpointSnapshot.Disposition.FRESH)
	assert_int(block.ack).is_greater(prediction.baseline.ack)
	assert_int(post.mode).is_equal(decoded.mode)
	assert_int(post.ledge_stage).is_equal(decoded.ledge_stage)
	assert_bool(post.standing_shape).is_equal(decoded.standing_shape)
	assert_float(post.transform.origin.distance_to(decoded.transform.origin)).is_less(0.001)
	if not block.module_values.has(&"movement.posture.state"):
		assert_bool(decoded.standing_shape).is_false()
		assert_bool(decoded.crouching_shape).is_false()
		_assert_temporary_hull(post, true)
	if mismatch == "eye_position":
		assert_int(decoded.mode).is_equal(MotorState.Mode.SWIMMING)
		assert_float(absf(post.eye_position.y - decoded.eye_position.y)).is_less(0.01)
		post.eye_position.y += 0.1
	elif not mismatch.is_empty():
		assert_that(post.get(mismatch)).is_equal(decoded.get(mismatch))
		post.set(mismatch, not post.get(mismatch))
	var corrections := prediction.corrections
	var restore := prediction.last_restore_tick
	prediction.measure_replay = true
	prediction.restore_samples.clear()
	prediction.begin_tick()
	assert_bool(prediction.active and prediction.compared_post).is_true()
	assert_object(prediction.baseline).is_same(block)
	var delta := prediction.corrections - corrections
	var trace := "Hull ACK %d %s mismatch=%s corrections=%d fields=%s"
	print(
		(
			trace
			% [
				block.ack,
				MotorState.Mode.keys()[decoded.mode],
				mismatch,
				delta,
				prediction.restore_samples.keys()
			]
		)
	)
	assert_int(delta).is_equal(int(not mismatch.is_empty()))
	if mismatch.is_empty():
		assert_int(prediction.last_restore_tick).is_equal(restore)
		assert_dict(prediction.restore_samples).is_empty()
	else:
		assert_int(prediction.last_restore_tick).is_equal(block.tick)
		assert_array(prediction.restore_samples.keys()).contains_exactly([mismatch])


func test_posture_ack_corrects_transmitted_fields(
	field: String, _test_parameters := [["crouching_shape"], ["eye_position"]]
) -> void:
	_start_without([])
	await _ticks(45)
	if field == "eye_position":
		_place_pool(Vector3(0, 1, 0))
		await _ticks(20)
	for tick in 12:
		await _ticks(1)
		var block := _owner.prediction.queued
		if block:
			assert_bool(block.module_values.has(&"movement.posture.state")).is_true()
			_check_hull_ack(block, field)
			return
	fail("No fresh posture checkpoint")


func test_stripped_swim_uses_temporary_hull_until_volume_exit() -> void:
	_start_without(["movement.slide", "movement.posture"])
	await _ticks(45)
	var events: Array[StringName] = []
	_authority.actor.state_chart.event_received.connect(events.append)
	var dry := _owner.prediction.baseline
	_place_pool(Vector3(0, 1, 0))
	await _ticks(10)
	var entered := _advance_decoded(dry)
	assert_int(entered.mode).is_equal(MotorState.Mode.SWIMMING)
	_assert_temporary_hull(entered, true)
	_assert_actor_hull(true)
	var wet := _owner.prediction.baseline
	assert_int(MotorMotionRecord.state(wet).mode).is_equal(MotorState.Mode.SWIMMING)
	assert_bool(MotorMotionRecord.state(wet).standing_shape).is_false()
	_assert_temporary_hull(_advance_decoded(wet), true)
	var confirmed := 0
	for tick in 24:
		await _ticks(1)
		var block := _owner.prediction.queued
		if block == null:
			continue
		assert_int(MotorMotionRecord.state(block).mode).is_equal(MotorState.Mode.SWIMMING)
		_check_hull_ack(block, "standing_shape" if confirmed == 3 else "")
		confirmed += 1
		if confirmed == 4:
			break
	assert_int(confirmed).is_equal(4)
	_place_pool(Vector3(10, 6, 0))
	await _ticks(10)
	var exited := _advance_decoded(wet)
	assert_int(exited.mode).is_equal(MotorState.Mode.IDLE)
	_assert_temporary_hull(exited, false)
	_assert_actor_hull(false)
	assert_bool(MotorMotionRecord.state(_owner.prediction.baseline).standing_shape).is_true()
	assert_bool(&"stand_up" in events or &"crouch" in events).is_false()


func test_stripped_ledge_advances_through_middle_and_releases_hull() -> void:
	_start_without(["movement.slide", "movement.posture"])
	_bank()
	await _ticks(45)
	var events: Array[StringName] = []
	_authority.actor.state_chart.event_received.connect(events.append)
	_driver.walking = true
	await _ticks(17)
	_driver.held = 1 << LegacyActorInput.wire(&"movement_jump")
	var middle := false
	var decoded_middle := false
	var matched_middle := false
	var final := false
	var exited := false
	for tick in 120:
		await _ticks(1)
		var queued := _owner.prediction.queued
		if queued and not matched_middle:
			if MotorMotionRecord.state(queued).ledge_stage == MotorState.LedgeStage.MIDDLE:
				_check_hull_ack(queued)
				matched_middle = true
		var block := _owner.prediction.baseline
		var decoded := MotorMotionRecord.state(block)
		if not decoded_middle and decoded.ledge_stage == MotorState.LedgeStage.MIDDLE:
			assert_bool(decoded.standing_shape).is_false()
			var post := _advance_decoded(block, _driver.held)
			_assert_temporary_hull(post, true)
			assert_float(post.transform.origin.y).is_greater(decoded.transform.origin.y)
			decoded_middle = true
		var s := _authority.actor.capture_movement_state()
		if s.ledge_stage == MotorState.LedgeStage.MIDDLE and not middle:
			_assert_actor_hull(true)
			middle = true
			_driver.held = 0
		if s.ledge_stage == MotorState.LedgeStage.FINAL:
			final = true
		if middle and s.mode != MotorState.Mode.LEDGE_CLIMBING:
			_assert_actor_hull(false)
			exited = true
			break
	assert_bool(matched_middle).is_true()
	assert_bool(middle and decoded_middle).is_true()
	assert_bool(final and exited).is_true()
	assert_bool(&"stand_up" in events or &"crouch" in events).is_false()
