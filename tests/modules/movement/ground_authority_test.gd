class_name GroundAuthorityTest
extends GroundAuthorityFixture


func _route() -> Array[Vector3]:
	var path: Array[Vector3] = []
	var start := _actor.position
	_driver.axes = Vector2.UP
	for tick in 90:
		if tick == 35:
			_driver.held = 1 << LegacyActorInput.wire(&"movement_sprint")
		elif tick == 60:
			_driver.held = 0
			_driver.axes = Vector2.ZERO
		await _one_move(true)
		path.append(_actor.position - start)
	return path


func test_dedicated_and_listen_follow_same_route_and_replicate_drain() -> void:
	await _stage(false)
	var dedicated := await _route()
	var stamina := _actor.stamina_attribute.value_current
	assert_float(stamina).is_less(_actor.stamina_attribute.value_max)
	_server.player_world.flush_attributes(_owner.local_player_id(), true)
	await _ticks(10)
	var hud := _owner.local_player().player_hud as CogitoPlayerHudManager
	assert_float(hud.fixed_stamina_bar.attribute_bar.value_current).is_equal_approx(stamina, 0.05)
	_reset_branches()
	_driver = Driver.new()
	await _stage()
	var listen := await _route()
	var maximum := 0.0
	for tick in listen.size():
		maximum = maxf(maximum, listen[tick].distance_to(dedicated[tick]))
	assert_float(maximum).is_less(0.001)


func test_hard_landing_roll_and_return_to_ground(
	ceiling: bool,
	disabled: bool,
	crouched: bool,
	_test_parameters := [
		[false, false, false], [true, false, false], [false, true, false], [false, false, true]
	]
) -> void:
	await _stage()
	_driver.held = (1 << LegacyActorInput.wire(&"movement_crouch")) if crouched else 0
	_actor.authority_movement.profile.disable_roll_anim = disabled
	_actor.position = Vector3(0, 6, 0)
	_server.player_world.mark_teleport(_server.local_player_id())
	var entered := -1
	var shadow: Shadow = null
	for i in 160:
		var airborne := not _actor.movement_grounded()
		var delta := await _one_move(true)
		if shadow:
			shadow.advance(_actor.current_command)
			var checkpoint := OwnerCheckpointSnapshot.new()
			_actor.authority_movement.capture_checkpoint(_actor, checkpoint)
			shadow.compare_to(MotorMotionRecord.state(checkpoint))
		elif entered >= 0 and i == entered + 30:
			shadow = Shadow.new(_actor, i)
		if disabled:
			assert_int(_actor.current_moving_state).is_not_equal(MODE.ROLLING)
			if airborne and _actor.movement_grounded():
				await _ticks(5)
				assert_int(_actor._motion.roll_ticks).is_zero()
				return
		if entered < 0 and _actor.current_moving_state == MODE.ROLLING:
			assert_bool(airborne and _actor.movement_grounded()).is_true()
			assert_int(_actor._motion.roll_ticks).is_equal(60)
			assert_bool(_actor.was_standing).is_equal(not crouched)
			entered = i
			print("PR7 CROSS air->roll ", delta)
			_actor.animation_player.stop()
			if ceiling:
				_add_roof(_actor.position + Vector3.UP * 0.49, Vector3(2, 0.1, 2))
		elif entered >= 0 and _actor.current_moving_state != MODE.ROLLING:
			assert_int(i - entered).is_equal(60)
			assert_dict(shadow.mismatches).is_empty()
			assert_float(shadow.pos_error).is_zero()
			assert_float(shadow.vel_error).is_zero()
			assert_float(shadow.eye_error).is_zero()
			shadow.report("roll")
			var standing := _actor.current_body_posture_state == MotorState.Posture.STANDING
			assert_bool(standing).is_equal(not ceiling and not crouched)
			print("PR7 CROSS roll exit ceiling=", ceiling, " delta=", delta)
			if not ceiling and not crouched:
				await _slide_after_roll()
			return
	fail("Missing hard landing or roll completion")


func _slide_after_roll() -> void:
	_driver.axes = Vector2.UP
	_driver.held = 1 << LegacyActorInput.wire(&"movement_sprint")
	for i in 20:
		await _one_move(true)
		if _actor.current_moving_state == MODE.SPRINTING:
			break
	assert_int(_actor.current_moving_state).is_equal(MODE.SPRINTING)
	_driver.held |= 1 << LegacyActorInput.wire(&"movement_crouch")
	var delta := await _one_move(true)
	assert_int(_actor.current_moving_state).is_equal(MODE.SLIDING)
	print("PR7 CROSS sprint->slide after roll ", delta)
