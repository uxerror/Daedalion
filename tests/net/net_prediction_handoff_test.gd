extends "prediction_session_suite.gd"

const Lamp := preload("res://addons/cogito/PackedScenes/ceiling_lamp.tscn")


func _level(branch: Facade, key: String = "arena") -> Node:
	var host := CogitoLevelHost.new()
	branch.add_child(host)
	var root := host.load_level("res://tests/player/movement_level.tscn", &"arena")
	var lamp := Lamp.instantiate() as AnimatableBody3D
	lamp.name = "FixedLamp"
	lamp.basis = lamp.basis.rotated(Vector3.UP, PI)
	lamp.position = Vector3(0, 0.9, -1.5)
	root.add_child(lamp)
	branch.player_world.bind_level(root, Transform3D(Basis.IDENTITY, Vector3.UP), key)
	return root


func test_ascending_jump_keeps_its_height_at_the_side_of_a_rigid_prop() -> void:
	await _ticks(45)
	var crate := RigidBody3D.new()
	crate.freeze = true
	var hull := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1, 1, 2)
	hull.shape = box
	crate.add_child(hull)
	crate.position = Vector3(1, 0.5, 0)
	_client.player_world.active_level().add_child(crate)
	_client.player_world.world.entities.register_runtime("runtime:121", crate)
	await _ticks(1)
	var solver := _owner.prediction.solver
	var state := MotorState.new()
	state.copy_from(_owner.prediction.state)
	state.mode = MotorState.Mode.JUMPING
	state.on_floor = false
	state.air_steps_enabled = true
	state.main_velocity = Vector3(4, 1.8, 0)
	state.requested_velocity = state.main_velocity
	var origin := Transform3D(Basis.IDENTITY, Vector3(0.199, 1.5, 0))
	var hit := solver.room.solve(origin, state, solver.profile, 1.0 / 60)
	assert_float(hit.pose.origin.y - origin.origin.y).is_less(0.04)


func test_large_replay_on_rigid_footing_preserves_the_visible_eye() -> void:
	await _ticks(45)
	var prediction := _owner.prediction
	var actor := _owner.actor
	var crate := RigidBody3D.new()
	crate.freeze = true
	var hull := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(3, 0.2, 3)
	hull.shape = box
	crate.add_child(hull)
	crate.position = actor.position + Vector3.DOWN * 0.76
	_client.player_world.active_level().add_child(crate)
	_client.player_world.world.entities.register_runtime("runtime:121", crate)
	await _ticks(4)
	var eye := actor.camera.global_position
	var block := OwnerCheckpointFixture.codec().decode(
		OwnerCheckpointFixture.codec().encode(prediction.baseline)
	)
	MotorMotionRecord.state(block).copy_from(prediction.state)
	MotorMotionRecord.state(block).transform.origin.x += 0.65
	block.tick += 1
	block.ack = prediction.newest
	block.disposition = OwnerCheckpointSnapshot.Disposition.FRESH
	prediction.queued = block
	prediction.begin_tick()
	prediction.live(actor.neutral_command(prediction.newest + 1))
	assert_float(absf(actor.camera.global_position.x - eye.x)).is_less(0.002)
	assert_float(actor.camera.global_position.distance_to(eye)).is_less(0.075)


func test_suspending_ahead_of_last_pose_limits_the_first_render_step() -> void:
	await _ticks(45)
	var actor := _owner.actor
	actor.position.x += 0.7
	_owner.prediction._suspend("dynamic_support")
	var start := actor.camera.global_position
	_client.player_world._process(1.0 / 60)
	assert_float(actor.camera.global_position.distance_to(start)).is_less(0.075)


func test_scripted_switch_blocks_walking_until_authoritative_revision() -> void:
	await _ticks(45)
	_driver.walking = true
	await _ticks(24)
	var prediction := _owner.prediction
	assert_bool(prediction.active).is_true()
	assert_bool(prediction.state.on_wall).is_true()
	var lamp: AnimatableBody3D = _server.player_world.active_level().get_node("FixedLamp")
	var motion: RefCounted = lamp.get_meta(&"cogito_motion")
	var tick: int = motion.world.support_tick
	var end := lamp.transform
	end.origin += Vector3.RIGHT * 3
	var start_z := _owner.actor.position.z
	motion.move_to(end, 0.25, 2.0)
	await _ticks(36)
	var copy: Node = _client.player_world.active_level().get_node("FixedLamp")
	var replica: RefCounted = copy.get_meta(&"cogito_motion")
	assert_vector(replica.pose(tick + 8).origin).is_equal(motion.pose(tick + 8).origin)
	assert_bool(prediction.active).is_true()
	assert_float(start_z - _owner.actor.position.z).is_greater(0.5)


func test_suspend_resume_preserves_rendered_eye_and_rig_and_counts_only_snaps() -> void:
	await _ticks(45)
	var prediction := _owner.prediction
	var actor := _owner.actor
	var rig: Node3D = actor.get_node("Rig")
	prediction.measure_replay = true
	for shift: float in [0.18, 1.2]:
		var block := OwnerCheckpointFixture.codec().decode(
			OwnerCheckpointFixture.codec().encode(prediction.baseline)
		)
		MotorMotionRecord.state(block).copy_from(prediction.state)
		MotorMotionRecord.state(block).transform.origin.x += shift
		block.tick += 1
		block.last_fresh_tick = block.tick
		block.ack = prediction.newest
		block.disposition = OwnerCheckpointSnapshot.Disposition.FRESH
		var eye := actor.camera.global_position
		var visible_body := rig.global_position
		prediction._suspend("dynamic_support")
		assert_vector(actor.camera.global_position).is_equal_approx(eye, Vector3.ONE * 0.00001)
		assert_vector(rig.global_position).is_equal_approx(visible_body, Vector3.ONE * 0.00001)
		prediction.queued = block
		prediction.begin_tick()
		prediction.live(actor.neutral_command(prediction.newest + 1))
		assert_bool(prediction.active).is_true()
		if shift < prediction.OFFSET_CAP:
			assert_vector(actor.camera.global_position).is_equal_approx(eye, Vector3.ONE * 0.001)
			assert_vector(rig.global_position).is_equal_approx(visible_body, Vector3.ONE * 0.001)
			assert_float(prediction.render_offset.length()).is_equal_approx(shift, 0.001)
			prediction.render(0.25)
			assert_float(prediction.render_offset.length()).is_less(0.01)
			assert_int(prediction.measured_resets).is_zero()
		else:
			assert_vector(prediction.render_offset).is_equal(Vector3.ZERO)
			assert_float(rig.global_position.distance_to(visible_body)).is_greater(1)
	assert_int(prediction.measured_resets).is_equal(1)
	assert_int(prediction.measured_resumes).is_equal(2)
	assert_dict(prediction.measured_reasons).is_equal({"dynamic_support": 2})


func test_resume_retries_pending_suffix_when_dependency_is_available() -> void:
	await _ticks(45)
	var prediction := _owner.prediction
	var block := OwnerCheckpointFixture.codec().decode(
		OwnerCheckpointFixture.codec().encode(prediction.baseline)
	)
	block.ack = prediction.newest
	MotorMotionRecord.state(block).copy_from(prediction.state)
	prediction._suspend("dynamic_support")
	for i in 8:
		prediction.live(_owner.actor.neutral_command(prediction.newest + 1))
	block.disposition = OwnerCheckpointSnapshot.Disposition.HELD
	# The pending replay cannot resolve the authoritative footing in this room.
	MotorMotionRecord.state(block).support_key = 424242
	block.tick += 1
	prediction.queued = block
	prediction.begin_tick()
	assert_str(prediction.reason).is_equal("dynamic_support")
	block = OwnerCheckpointFixture.codec().decode(OwnerCheckpointFixture.codec().encode(block))
	MotorMotionRecord.state(block).support_key = 0
	block.ack += 1
	block.tick += 1
	prediction.queued = block
	prediction.begin_tick()
	assert_bool(prediction.active).is_true()
	assert_int(prediction.last_replay.size()).is_equal(7)


func test_rigid_wall_graze_predicts_without_a_handoff() -> void:
	await _ticks(45)
	var obstacle := RigidBody3D.new()
	obstacle.freeze = true
	var hull := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.5, 2, 1)
	hull.shape = box
	obstacle.add_child(hull)
	obstacle.position = _owner.actor.position + Vector3(0.45, 0, -0.95)
	_client.player_world.active_level().add_child(obstacle)
	_client.player_world.world.entities.register_runtime("runtime:122", obstacle)
	_driver.walking = true
	_owner.prediction.measure_replay = true
	await _ticks(20)
	assert_dict(_owner.prediction.measured_reasons).is_empty()
	assert_bool(_owner.prediction.state.on_wall).is_true()


func test_resume_beyond_offset_cap_keeps_the_eye_continuous() -> void:
	await _ticks(45)
	var prediction := _owner.prediction
	var actor := _owner.actor
	var eye := actor.camera.global_position
	var block := OwnerCheckpointFixture.codec().decode(
		OwnerCheckpointFixture.codec().encode(prediction.baseline)
	)
	MotorMotionRecord.state(block).copy_from(prediction.state)
	MotorMotionRecord.state(block).transform.origin.x += 0.7
	block.tick += 1
	block.ack = prediction.newest
	block.disposition = OwnerCheckpointSnapshot.Disposition.FRESH
	prediction._suspend("dynamic_support")
	prediction.queued = block
	prediction.begin_tick()
	prediction.live(actor.neutral_command(prediction.newest + 1))
	assert_vector(actor.camera.global_position).is_equal_approx(eye, Vector3.ONE * 0.001)
	prediction.render(1.0 / 60.0)
	assert_float(actor.camera.global_position.distance_to(eye)).is_less(0.035)


func test_registered_rigid_footing_keeps_prediction_active() -> void:
	await _ticks(45)
	var crate := RigidBody3D.new()
	crate.freeze = true
	var hull := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(3, 0.2, 3)
	hull.shape = box
	crate.add_child(hull)
	crate.position = _owner.actor.position + Vector3.DOWN * 0.76
	_client.player_world.active_level().add_child(crate)
	_client.player_world.world.entities.register_runtime("runtime:121", crate)
	crate.set_meta(&"cogito_replica_moving", false)
	await _ticks(3)
	assert_bool(_owner.prediction.active).is_true()
	crate.set_meta(&"cogito_replica_moving", true)
	await _ticks(2)
	assert_bool(_owner.prediction.active).is_true()
