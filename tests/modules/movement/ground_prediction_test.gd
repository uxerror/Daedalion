class_name GroundPredictionTest
extends "res://tests/net/prediction_session_suite.gd"

const MODE := MotorState.Mode


func test_slide_jump_live_audio_and_replay() -> void:
	await _ticks(45)
	_ear = AudioTest.Recorder.new(_owner)
	_network[2].configure(1, 1, {"delay_ms": 65})
	_driver.walking = true
	_driver.held = 1 << LegacyActorInput.wire(&"movement_sprint")
	await _ticks(35)
	_driver.held |= 1 << LegacyActorInput.wire(&"movement_crouch")
	await _ticks(3)
	var state := _owner.prediction.state
	assert_int(state.mode).is_equal(MotorState.Mode.SLIDING)
	assert_float(state.slide_remaining).is_greater(1.0)
	assert_vector(state.slide_vector).is_equal(Vector2.UP)
	await _replay_after_spend()
	_driver.held |= 1 << LegacyActorInput.wire(&"movement_jump")
	await _ticks(1)
	_driver.held = 0
	_driver.walking = false
	state = _owner.prediction.state
	assert_bool(state.jumped_from_slide).is_true()
	assert_bool(state.slide_stopped).is_true()
	assert_float(state.jump_remaining).is_greater(0.0)
	await _replay_after_spend()
	await _ticks(90)
	assert_array(_ear.slides).contains_exactly([true, false])
	assert_int(_ear.jumps).is_equal(1)
	assert_int(_ear.feet.landings).is_equal(1)
	assert_int(_ear.feet.footsteps).is_greater(0)
	_assert_rest()


func test_static_stairs_replay_both_directions() -> void:
	for branch in [_server, _client]:
		var level: Node = branch.player_world.active_level()
		var obstacles := StaticBody3D.new()
		level.add_child(obstacles)
		for i in 3:
			var shape := CollisionShape3D.new()
			var box := BoxShape3D.new()
			box.size = Vector3(4, 1, 1)
			shape.shape = box
			shape.position = Vector3(0, -0.3 + 0.2 * i, -1.5 - i)
			obstacles.add_child(shape)
		branch.player_world.world.contact_space.bind(obstacles)
	await _ticks(45)
	_ear = AudioTest.Recorder.new(_owner)
	_network[2].configure(1, 1, {"delay_ms": 65})
	var ground := _owner.actor.position.y
	_driver.walking = true
	await _ticks(15)
	await _replay_after_spend()
	await _ticks(23)
	assert_float(_owner.actor.position.y - ground).is_greater(0.38)
	_driver.reverse = true
	await _ticks(12)
	await _replay_after_spend()
	await _ticks(54)
	assert_float(_owner.actor.position.y).is_equal_approx(ground, 0.01)
	_driver.walking = false
	await _ticks(60)
	_assert_rest()


func test_stamina_gate_after_external_spend_and_sprint_exhaustion() -> void:
	await _ticks(45)
	_ear = AudioTest.Recorder.new(_owner)
	_authority.actor.stamina_attribute.value_current = 6.3
	var stamina := _authority.actor.stamina_attribute as CogitoStaminaAttribute
	stamina.run_exhaustion_speed = 8.0
	stamina.use_floor_slope_for_run_exhaustion = false
	await _ticks(12)
	_driver.walking = true
	_driver.held = 1 << LegacyActorInput.wire(&"movement_sprint")
	await _ticks(10)
	assert_int(_owner.prediction.state.mode).is_equal(MotorState.Mode.SPRINTING)
	await _replay_after_spend()
	await _ticks(36)
	var tired := _owner.prediction.state.duplicate() as MotorState
	assert_float(tired.stamina).is_less(
		StaminaRecord.tuning(_owner.prediction.baseline).settings.jump_cost
	)
	assert_int(tired.mode).is_equal(MotorState.Mode.WALKING)
	_driver.tap = true
	await _ticks(1)
	assert_bool(_owner.prediction.state.on_floor).is_true()
	_driver.held = 0
	_driver.walking = false
	await _ticks(150)
	assert_float(_owner.prediction.state.stamina).is_greater(tired.stamina)
	assert_int(_ear.jumps).is_zero()


func test_death_during_slide_jump_and_reused_node_respawn() -> void:
	await _ticks(45)
	_driver.walking = true
	_driver.held = 1 << LegacyActorInput.wire(&"movement_sprint")
	await _ticks(25)
	_driver.held |= 1 << LegacyActorInput.wire(&"movement_crouch")
	await _ticks(5)
	_driver.tap = true
	await _ticks(4)
	var actor := _owner.actor
	var old := _owner.latest_owner_baseline()
	var sequence := actor.last_consumed_sequence
	var prediction := _owner.prediction
	var id := _client.local_player_id()
	var server := _server.player_world
	assert_bool(_authority.actor.jumped_from_slide).is_true()
	_driver.held = 0
	_driver.walking = false
	actor.player_interaction_component.wieldables.primary_action_held = true
	server.death.die(_authority.actor)
	_pump()
	assert_bool(actor.is_dead).is_true()
	assert_bool(actor.player_interaction_component.wieldables.primary_action_held).is_false()
	assert_bool(prediction.active).is_false()
	assert_object(prediction.queued).is_null()
	assert_object(prediction.post_at(sequence)).is_null()
	assert_array(_channel._history).is_empty()
	assert_bool(_owner.movement_audio._previous.is_empty()).is_true()
	assert_vector(prediction.render_offset).is_equal(Vector3.ZERO)
	await _ticks(4)
	assert_int(actor.last_consumed_sequence).is_equal(sequence)
	assert_str(server.death.try_respawn(id, old.life)).is_empty()
	_pump()
	assert_object(_owner.actor).is_same(actor)
	assert_int(_owner.lifetime).is_greater(old.life)
	var fresh := _owner.latest_owner_baseline()
	_deliver(old)
	assert_object(_owner.latest_owner_baseline()).is_same(fresh)
	await _ticks(15)
	assert_bool(prediction.active).is_true()
	assert_bool(prediction.state.jumped_from_slide).is_false()
	assert_bool(prediction.state.jump_stopped and prediction.state.slide_stopped).is_true()
	assert_float(prediction.state.stamina).is_equal(_authority.actor.stamina_attribute.value_max)
	assert_int(prediction.baseline.ack).is_greater(sequence)


func test_slide_expiry_replays_across_last_timer_tick() -> void:
	await _ticks(45)
	_ear = AudioTest.Recorder.new(_owner)
	_network[2].configure(1, 1, {"delay_ms": 80})
	_driver.held = 1 << LegacyActorInput.wire(&"movement_sprint")
	_driver.walking = true
	await _ticks(20)
	_driver.held |= 1 << LegacyActorInput.wire(&"movement_crouch")
	await _ticks(87)
	assert_int(_owner.prediction.state.mode).is_equal(MotorState.Mode.SLIDING)
	await _replay_after_spend()
	var state := _owner.prediction.state
	assert_bool(state.slide_stopped).is_true()
	assert_int(state.mode).is_equal(MotorState.Mode.SNEAKING)
	assert_array(_ear.slides).contains_exactly([true, false])


func test_cosmetic_bob_wrapped_look_and_stamina_gate() -> void:
	await _ticks(45)
	var prediction := _owner.prediction
	var block := OwnerCheckpointFixture.codec().decode(
		OwnerCheckpointFixture.codec().encode(prediction.baseline)
	)
	block.disposition = OwnerCheckpointSnapshot.Disposition.FRESH
	MotorMotionRecord.state(block).body_yaw = PI - 0.0001
	MotorMotionRecord.state(block).stamina = 5.0000002
	var post := MotorMotionRecord.state(block).duplicate() as MotorState
	post.eye_position += Vector3(0.03, 0.03, 0)
	post.body_yaw = -PI + 0.0001
	assert_bool(prediction._matches(block, block, post)).is_true()
	post.stamina -= 0.0000004
	assert_bool(prediction._matches(block, block, post)).is_false()
	post.stamina = MotorMotionRecord.state(block).stamina
	MotorMotionRecord.state(block).mode = MotorState.Mode.SWIMMING
	post.mode = MotorMotionRecord.state(block).mode
	assert_bool(prediction._matches(block, block, post)).is_false()


func test_roll_live_animation_and_mid_roll_replay_after_push(
	first_frame: bool, _test_parameters := [[false], [true]]
) -> void:
	await _ticks(45)
	_ear = AudioTest.Recorder.new(_owner)
	_network[2].configure(1, 1, {"delay_ms": 65})
	await _stage_volume(Vector3(0, 6, 0))
	var clips: Array[StringName] = []
	_owner.actor.animation_player.animation_started.connect(clips.append)
	var started := -1
	for i in 160:
		var airborne := not _owner.prediction.state.on_floor
		if first_frame and airborne and started < 0:
			_owner.movement_audio.reset()
		await _ticks(1)
		assert_bool(_owner.prediction.active).is_true()
		var s := _owner.prediction.state
		if started < 0 and s.mode == MODE.ROLLING:
			assert_bool(airborne and s.on_floor).is_true()
			assert_int(s.roll_ticks).is_equal(60)
			assert_str(_owner.actor.animation_player.current_animation).is_equal("roll")
			assert_bool(_owner.actor.is_in_interaction_state).is_false()
			assert_bool(_owner.actor.is_in_unpausable_state).is_true()
			started = _owner.prediction.newest
			await _push_in_volume(MODE.ROLLING)
		elif started >= 0 and s.mode != MODE.ROLLING:
			assert_int(_owner.prediction.newest - started).is_equal(60)
			assert_int(_ear.feet.landings).is_equal(1)
			assert_int(clips.count(&"roll")).is_equal(1)
			assert_bool(_owner.actor.is_in_interaction_state).is_true()
			assert_bool(_owner.actor.is_in_unpausable_state).is_false()
			return
	fail("No predicted roll entry/exit")


func test_owner_roll_clip_recovers_phase_on_next_live_tick() -> void:
	await _ticks(45)
	await _stage_volume(Vector3(0, 6, 0))
	var prediction := _owner.prediction
	for tick in 160:
		await _ticks(1)
		if prediction.state.mode == MODE.ROLLING and prediction.state.roll_ticks < 45:
			var animator := _owner.actor.animation_player
			animator.seek(0.0, true)
			await _ticks(1)
			var remaining := prediction.state.roll_ticks
			var seconds := animator.get_animation(&"roll").length
			var expected := (
				seconds * (1.0 - float(remaining) / prediction.solver.profile.roll_duration_ticks)
			)
			assert_float(animator.current_animation_position).is_equal_approx(expected, 0.02)
			return
	fail("No owner roll during landing")


func test_freeze_replays_a_live_jump_and_thaw_restores_permissions() -> void:
	await _ticks(45)
	_ear = AudioTest.Recorder.new(_owner)
	_network[2].configure(1, 1, {"delay_ms": 65})
	var initial := MotorMotionRecord.motion(_owner.prediction.baseline).modifier_generation
	var floor_y := _owner.actor.position.y
	var props := _authority.actor.cogito_properties
	props.make_wet()
	props.apply_element(CogitoProperties.Element.COLD, 1.1)
	_driver.tap = true
	await _ticks(1)
	assert_float(_owner.actor.position.y).is_greater(floor_y)
	for i in 16:
		await _ticks(1)
		var block := _owner.prediction.queued
		if block and not MotorMotionRecord.state(block).jump_allowed:
			assert_int(MotorMotionRecord.motion(block).modifier_generation).is_greater(initial)
			assert_bool(MotorMotionRecord.state(block).posture_locked).is_true()
			assert_float(MotorMotionRecord.state(block).speed_multiplier).is_zero()
			_verify_replay(block)
			assert_bool(_owner.prediction.state.on_floor).is_true()
			assert_int(_ear.jumps).is_equal(1)
			initial = MotorMotionRecord.motion(block).modifier_generation
			break
	assert_bool(MotorMotionRecord.state(_owner.prediction.baseline).jump_allowed).is_false()
	for i in 6:
		_authority.actor.actor_elements.struggle()
	await _ticks(18)
	var thawed := _owner.prediction.baseline
	assert_int(MotorMotionRecord.motion(thawed).modifier_generation).is_greater(initial)
	assert_bool(MotorMotionRecord.state(thawed).jump_allowed).is_true()
	assert_bool(MotorMotionRecord.state(thawed).posture_locked).is_false()
	_driver.tap = true
	await _ticks(1)
	assert_float(_owner.actor.position.y).is_greater(floor_y)
	assert_int(_ear.jumps).is_equal(2)
