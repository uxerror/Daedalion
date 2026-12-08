extends "prediction_session_suite.gd"

const Schedule := preload("packet_schedule.gd")
const LANE := "res://tests/net/contact_lane.tscn"


func _level(branch: Facade, key: String = "arena") -> Node:
	var host := CogitoLevelHost.new()
	branch.add_child(host)
	var root := host.load_level(LANE, &"arena")
	branch.player_world.bind_level(root, Transform3D(Basis.IDENTITY, Vector3(0, 2.21, 8)), key)
	return root


func test_owner_and_authority_keep_rider_on_moving_contact_stack(
	rtt: int, _test_parameters := [[16], [150]]
) -> void:
	await _ticks(50)
	for peer: int in [1, 2]:
		for channel in [1, 2]:
			_network[peer].configure(3 - peer, channel, Schedule.profile(rtt))
	await _ticks(18)
	var root := _server.player_world.active_level()
	var upper := root.get_node("Upper") as RigidBody3D
	var lower := root.get_node("Lower") as RigidBody3D
	var lift := root.get_node("Lift") as CogitoDoor
	var key: int = upper.get_meta(&"cogito_contact").key
	var other: int = lower.get_meta(&"cogito_contact").key
	var prediction := _owner.prediction
	assert_int(prediction.state.support_key).is_equal(key)
	assert_bool(_owner.contact_set.members.has(other)).is_true()
	var origin := upper.global_position
	var rest_point := _authority.actor.global_position - origin
	lower.apply_central_impulse(Vector3.RIGHT * 0.4)
	lift.open_door(null)
	var errors := PackedFloat32Array()
	for i in 90:
		await _ticks(1)
		assert_bool(prediction.active).is_true()
		var block := prediction.queued
		if (
			block
			and MotorMotionRecord.state(block)
			and MotorMotionRecord.state(block).support_key == key
		):
			var error := _rider_error(block, Vector2i(key, Avatar.ContactSet.WIRE))
			if error >= 0:
				errors.append(error)
	assert_float(upper.global_position.y - origin.y).is_greater(0.55)
	assert_float(upper.global_position.x - origin.x).is_greater(0.025)
	(
		assert_float(
			(_authority.actor.global_position - upper.global_position - rest_point).length()
		)
		. is_less(0.025)
	)
	errors.sort()
	assert_int(errors.size()).is_greater(15)
	var p95 := errors[ceili(errors.size() * 0.95) - 1]
	print(
		"NS4 STACK rtt=",
		rtt,
		" ack n=",
		errors.size(),
		" p95_m=",
		p95,
		" travel=",
		upper.global_position - origin
	)
	assert_float(p95).is_less_equal(0.02)
	assert_int(prediction.reasons.get("dynamic_support", 0)).is_zero()
	assert_int(prediction.reasons.get("unsupported_contact", 0)).is_zero()


## Compare independently decoded historical poses at the acknowledged command.
func _rider_error(block: OwnerCheckpointSnapshot, record: Vector2i) -> float:
	var post := _owner.prediction.post_at(block.ack)
	if (
		not post
		or not MotorMotionRecord.state(block)
		or MotorMotionRecord.state(block).support_key != record.x
	):
		return -1
	var rows: Dictionary = _owner.contact_set._posts.get(block.ack, {})
	assert_bool(rows.has(record)).is_true()
	var predicted := Avatar.ContactSet.Body.new()
	var actual := Avatar.ContactSet.Body.new()
	predicted.decode(rows[record].payload.slice(0, 101))
	actual.decode(block.records[record].payload.slice(0, 101))
	var point := predicted.pose * post.support_local
	var target := actual.pose * MotorMotionRecord.state(block).support_local
	return maxf(
		post.transform.origin.distance_to(MotorMotionRecord.state(block).transform.origin),
		point.distance_to(target)
	)


func test_two_players_pushing_opposite_faces_cancel_on_authority() -> void:
	var previous_env := OS.get_environment("COGITO_AUTHORITY_MOVEMENT")
	OS.set_environment("COGITO_AUTHORITY_MOVEMENT", "1")
	var guest := _branch(3)
	assert_int(guest.join("memory", 1952)).is_equal(OK)
	_level(guest)
	_pump()
	OS.set_environment("COGITO_AUTHORITY_MOVEMENT", previous_env)
	var opposite := Driver.new()
	opposite.reverse = true
	var other := _server.player_world.avatar_for(guest.local_player_id())
	# Sample both inputs on the same authority tick. Client devices share one Input singleton.
	var forward := Driver.new()
	_authority.actor.input_source = forward
	other.actor.input_source = opposite
	var box := _server.player_world.active_level().get_node("Single") as RigidBody3D
	box.freeze = true
	box.lock_rotation = true
	await _ticks(30)
	_authority.actor.position = box.position + Vector3(0, 0.55, 1.3)
	other.actor.position = box.position + Vector3(0, 0.55, -1.3)
	_server.player_world.mark_teleport(_client.local_player_id())
	_server.player_world.mark_teleport(guest.local_player_id())
	forward.walking = true
	opposite.walking = true
	await _ticks(40)
	var pos := box.position
	var pushes: RefCounted = _server.player_world.world.pushes
	var count: int = pushes.applications
	box.freeze = false
	await _ticks(30)
	assert_int(pushes.applications).is_equal(count)
	assert_float(absf(box.position.z - pos.z)).is_less(0.001)
	assert_bool(_authority.contact_set.members.has(box.get_meta(&"cogito_contact").key)).is_true()
	assert_bool(other.contact_set.members.has(box.get_meta(&"cogito_contact").key)).is_true()
	opposite.walking = false
	await _ticks(25)
	assert_int(pushes.applications).is_greater(count)
	assert_float(pos.z - box.position.z).is_greater(0.01)


func test_overflow_is_read_only_and_set_expires_after_six_clear_ticks() -> void:
	await _ticks(45)
	var world: Node = _server.player_world.world
	var box := world.entities.root.get_node("Bridge") as RigidBody3D
	var key: int = box.get_meta(&"cogito_contact").key
	var selected := Avatar.ContactSet.new(world.contact_space)
	var tick: int = world.support_tick
	selected.select(key, {}, tick, true)
	assert_int(selected.members.size()).is_equal(4)
	assert_bool(selected.members.has(key)).is_true()
	assert_int(selected.overflow).is_equal(3)
	var checkpoint := OwnerCheckpointSnapshot.new()
	checkpoint.records.merge(selected.records(tick))
	assert_int(checkpoint.records.size()).is_equal(4)
	for clear_tick in range(1, 7):
		selected.select(0, {}, tick + clear_tick, true)
		assert_int(selected.members.size()).is_equal(4)
	selected.select(0, {}, tick + 7, true)
	assert_dict(selected.members).is_empty()


func test_forced_push_correction_replays_private_body_and_actor_once() -> void:
	await _ticks(45)
	var server_world: Node = _server.player_world.world
	var box := server_world.entities.root.get_node("Single") as RigidBody3D
	box.lock_rotation = true
	_authority.actor.position = box.position + Vector3(0, 0.55, 1.35)
	_authority.actor.velocity = Vector3.ZERO
	_server.player_world.mark_teleport(_client.local_player_id())
	await _ticks(12)
	_network[1].configure(2, 1, {"delay_ms": 60})
	_driver.walking = true
	var key: int = box.get_meta(&"cogito_contact").key
	var prediction := _owner.prediction
	for i in 80:
		await _ticks(1)
		var block := prediction.queued
		if (
			not block
			or not MotorMotionRecord.state(block)
			or not block.records.has(Vector2i(key, Avatar.ContactSet.WIRE))
		):
			continue
		if prediction.newest - block.ack < 2 or server_world.pushes.applications == 0:
			continue
		var bad := OwnerCheckpointFixture.codec().decode(
			OwnerCheckpointFixture.codec().encode(block)
		)
		MotorMotionRecord.state(bad).transform.origin.x += 0.30
		var solver := MotorReplayStep.new(
			_owner.actor, prediction.solver.profile, prediction.solver.room._mask
		)
		solver.room.use_query_space(prediction.solver.room.query)
		solver.room.contact_set = Avatar.ContactSet.new(solver.room.query)
		solver.room.contact_set.restore(bad)
		var reference := MotorMotionRecord.state(bad).duplicate()
		solver.prepare()
		for seq in range(bad.ack + 1, prediction.newest + 1):
			(
				assert_bool(solver.advance(reference, Channel.freeze(_driver.commands[seq]), bad))
				. is_true()
			)
		var expected := solver.room.contact_set.records(bad.tick + prediction.newest - bad.ack)
		solver.close()
		var packets := _channel.packets
		var impulses: int = server_world.pushes.applications
		var live := box.global_transform
		var stamina := _owner.actor.stamina_attribute.value_current
		prediction.queued = bad
		prediction.begin_tick()
		assert_that(prediction.state.transform).is_equal(reference.transform)
		assert_dict(_owner.contact_set.records(bad.tick + prediction.newest - bad.ack)).is_equal(
			expected
		)
		assert_int(prediction.last_replay.size()).is_equal(prediction.newest - bad.ack)
		assert_int(_channel.packets).is_equal(packets)
		assert_int(server_world.pushes.applications).is_equal(impulses)
		assert_float(_owner.actor.stamina_attribute.value_current).is_equal(stamina)
		assert_that(box.global_transform).is_equal(live)
		return
	fail("No acknowledged push with an outstanding command suffix")


func test_contact_set_cost_for_two_hundred_twelve_command_corrections(_timeout := 45000) -> void:
	await _ticks(40)
	var bridge := _server.player_world.active_level().get_node("Bridge") as RigidBody3D
	_authority.actor.position = bridge.position + Vector3.UP * 1.05
	_server.player_world.mark_teleport(_client.local_player_id())
	await _ticks(35)
	var p := _owner.prediction
	var checkpoint := OwnerCheckpointFixture.codec().decode(
		OwnerCheckpointFixture.codec().encode(p.baseline)
	)
	assert_int(checkpoint.records.size()).is_equal(4)
	checkpoint.ack = p.newest
	MotorMotionRecord.capture(checkpoint, p.state.duplicate())
	var bytes := OwnerCheckpointFixture.codec().encode(checkpoint)
	for i in 12:
		p.live(_owner.actor.neutral_command(p.newest + 1))
	p.measure_replay = true
	var elapsed := PackedInt64Array()
	for i in 204:
		var started := Time.get_ticks_usec()
		p.queued = OwnerCheckpointFixture.codec().decode(bytes)
		p.support_changed = true
		p.begin_tick()
		if i >= 4:
			elapsed.append(Time.get_ticks_usec() - started)
		assert_int(p.last_replay.size()).is_equal(12)
	elapsed.sort()
	print(
		"NS4 CPU K=4 depth=12 n=200 us p50/p95/p99/max=",
		elapsed[99],
		"/",
		elapsed[189],
		"/",
		elapsed[197],
		"/",
		elapsed[199]
	)


func test_single_pushed_box_agrees_at_rest_within_two_poses(
	rtt: int, _test_parameters := [[16], [150]]
) -> void:
	await _ticks(35)
	var box := _server.player_world.active_level().get_node("Single") as RigidBody3D
	_authority.actor.position = box.position + Vector3.UP * 1.05
	_server.player_world.mark_teleport(_client.local_player_id())
	for peer: int in [1, 2]:
		for channel in [1, 2]:
			_network[peer].configure(3 - peer, channel, Schedule.profile(rtt))
	await _ticks(40)
	var start := box.global_position
	var rider := _authority.actor.global_position
	var key := Vector2i(box.get_meta(&"cogito_contact").key, Avatar.ContactSet.WIRE)
	var pushes: RefCounted = _server.player_world.world.pushes
	var walk := _authority.actor.walking_speed
	var force := _authority.actor.player_push_force
	var rests := 0
	var p := _owner.prediction
	var latest := -1
	var errors := PackedFloat32Array()
	for i in 240:
		if i < 100:
			pushes.collect(&"pusher", box, Vector3.LEFT, Vector3.RIGHT * walk, walk, force)
		await _ticks(1)
		var block := p.queued
		if not block or block.tick == latest or not block.records.has(key):
			continue
		latest = block.tick
		var sample := _rider_error(block, key)
		if sample >= 0:
			errors.append(sample)
		var actual := Avatar.ContactSet.Body.new()
		actual.decode(block.records[key].payload.slice(0, 101))
		if not actual.sleeping or actual.pose.origin.x - start.x < 0.04:
			continue
		rests += 1
		if rests == 2:
			var posts: Dictionary = _owner.contact_set._posts.get(block.ack, {})
			assert_bool(posts.has(key)).is_true()
			var post := Avatar.ContactSet.Body.new()
			post.decode(posts[key].payload.slice(0, 101))
			var distance := post.pose.origin.distance_to(actual.pose.origin)
			var rotation := post.pose.basis.get_rotation_quaternion()
			var angle := rad_to_deg(rotation.angle_to(actual.pose.basis.get_rotation_quaternion()))
			var speed := post.linear.distance_to(actual.linear)
			print("NS4 REST rtt=", rtt, " poses=2 m/deg/mps=", [distance, angle, speed])
			assert_float(distance).is_less_equal(0.02)
			assert_float(angle).is_less_equal(2.0)
			assert_float(speed).is_less_equal(0.1)
			break
	assert_int(rests).is_equal(2)
	errors.sort()
	assert_int(errors.size()).is_greater(10)
	var p95 := errors[ceili(errors.size() * 0.95) - 1]
	print("NS4 SINGLE rtt=", rtt, " ack n=", errors.size(), " p95_m=", p95)
	assert_float(p95).is_less_equal(0.02)
	var travel := box.global_position.x - start.x
	assert_float(travel).is_greater(0.04)
	assert_float(_authority.actor.global_position.x - rider.x).is_equal_approx(travel, 0.02)
	assert_int(p.reasons.get("dynamic_support", 0)).is_zero()
