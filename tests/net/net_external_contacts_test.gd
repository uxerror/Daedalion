extends "prediction_session_suite.gd"

const External := preload("process_external.gd")
const Schedule := preload("packet_schedule.gd")
const MODE := MotorState.Mode


func _level(branch: Facade, key: String = "arena") -> Node:
	var host := CogitoLevelHost.new()
	branch.add_child(host)
	var root := host.load_level(External.LANE, &"arena")
	branch.player_world.bind_level(root, Transform3D(Basis.IDENTITY, Vector3.UP), key)
	return root


func _impair(rtt: int) -> void:
	for peer: int in [1, 2]:
		for channel in [0, 1, 2, 3]:
			_network[peer].configure(3 - peer, channel, Schedule.profile(rtt))


func test_observer_blast_waits_for_authoritative_motion() -> void:
	var observer := _branch(3)
	assert_int(observer.join("memory", 1974)).is_equal(OK)
	var replica_level := _level(observer)
	_pump()
	await _ticks(45)
	var box := _server.player_world.active_level().get_node("Single") as RigidBody3D
	await _stage_volume(box.position + Vector3.UP * 1.05)
	await _ticks(45)
	var replica_box := replica_level.get_node("Single") as RigidBody3D
	var remote := observer.player_world.avatar_for(_client.local_player_id())
	var hp: float = remote.actor.player_attributes.health.value_current
	var body_x := replica_box.position.x
	var actor_x := remote.actor.position.x
	var visual := External.blast(replica_level, replica_box)
	assert_bool(visual.monitoring).is_false()
	await _ticks(40)
	assert_object(remote.prediction).is_null()
	assert_float(remote.actor.position.x).is_equal_approx(actor_x, 0.001)
	assert_float(replica_box.position.x).is_equal_approx(body_x, 0.001)
	assert_float(remote.actor.player_attributes.health.value_current).is_equal(hp)
	External.blast(_server.player_world.active_level(), box)
	await _ticks(75)
	assert_float(replica_box.position.x - body_x).is_greater(0.02)
	assert_float(replica_box.position.x).is_equal_approx(box.position.x, 0.005)
	assert_object(remote.latest_owner_baseline()).is_null()


func test_lost_small_impulse_recovers_from_sealed_position(
	gap: int, _test_parameters := [[20], [140]]
) -> void:
	await _ticks(55)
	var prediction := _owner.prediction
	var generation := MotorMotionRecord.motion(prediction.baseline).modifier_generation
	var start := _authority.actor.position
	_network[2].configure(1, 1, {"loss": 1.0})
	_authority.actor.apply_external_force(Vector3.RIGHT * 0.24)
	await _ticks(gap)
	_network[2].configure(1, 1, {"loss": 0.0})
	await _ticks(12)
	# All snapshots containing the event were lost. The 4 mm displacement is
	# inside the normal match tolerance and the second gap exceeds the command ring.
	assert_bool(prediction.active).is_true()
	assert_int(MotorMotionRecord.motion(prediction.baseline).modifier_generation).is_greater(
		generation
	)
	assert_float(_authority.actor.position.x - start.x).is_equal_approx(0.004, 0.0001)
	assert_float(_owner.actor.position.x).is_equal_approx(_authority.actor.position.x, 0.0001)


func test_npc_hull_keeps_previous_shape_after_stationary_change() -> void:
	await _ticks(40)
	var guard := _server.player_world.active_level().get_node("Guard") as CogitoNPC
	var replica := _client.player_world.active_level().get_node("Guard") as CogitoNPC
	guard.state_chart.freeze()
	guard.set_physics_process(false)
	var shape := guard.get_node("CollisionShape3D") as CollisionShape3D
	var query := _owner.prediction.solver.room.query
	var start := guard.global_position
	await _ticks(9)
	var original_tick: int = _server.player_world._tick
	shape.disabled = true
	await _ticks(16)
	var mask := int(CogitoPhysics.CollisionMask.NPC)
	var ray := PhysicsRayQueryParameters3D.create(
		start + Vector3.UP + Vector3.BACK * 2, start + Vector3.UP + Vector3.FORWARD * 2, mask
	)
	query.actors.prepare(original_tick, mask)
	assert_object(query.world.direct_space_state.intersect_ray(ray).get("collider")).is_same(
		replica
	)
	query.actors.prepare(_server.player_world._tick - 3, mask)
	assert_bool(query.world.direct_space_state.intersect_ray(ray).is_empty()).is_true()
	assert_vector(guard.global_position).is_equal(start)


func test_free_fall_stays_predicted_until_authoritative_landing(
	lethal: bool, rtt: int, _test_parameters := [[false, 16], [true, 16], [false, 150], [true, 150]]
) -> void:
	await _ticks(40)
	var actor := _authority.actor
	var health: CogitoAttribute = actor.player_attributes.health
	var debits: Array[float] = []
	health.attribute_changed.connect(
		func(_id: String, amount: float, _limit: float, up: bool) -> void:
			if not up:
				debits.append(amount)
	)
	var speed := absf(actor.free_fall_min_die_velocity)
	var height := speed * speed / (2.0 * float(actor.gravity))
	var floor_height := actor.position.y
	var margin := speed / 60.0 * 2.0
	await _stage_volume(Vector3.UP * (floor_height + height + (margin if lethal else -margin)))
	_impair(rtt)
	var saw_fall := false
	for i in 400:
		await _ticks(1)
		if actor.is_dead or actor.movement_grounded():
			break
		assert_bool(_owner.actor.is_dead).is_false()
		assert_bool(_owner.prediction.active).is_true()
		saw_fall = saw_fall or _owner.prediction.state.mode == MODE.FREE_FALL
	assert_bool(saw_fall).is_true()
	assert_float(actor.position.y).is_equal_approx(floor_height, 0.02)
	assert_bool(actor.is_dead).is_equal(lethal)
	await _ticks(12)
	assert_bool(_owner.actor.is_dead).is_equal(lethal)
	assert_int(debits.size()).is_equal(1)


func test_horizontal_gravity_integrates_without_losing_fall_momentum() -> void:
	await _ticks(40)
	await _stage_volume(Vector3.UP * 15)
	var actor := _authority.actor
	actor.override_gravity(12.0, Vector3.RIGHT)
	await _ticks(30)
	assert_bool(_owner.prediction.active).is_true()
	assert_vector(_owner.prediction.state.gravity_vector).is_equal(Vector3.RIGHT)
	assert_float(actor.main_velocity.x).is_equal_approx(6.0, 0.21)
	assert_float(_owner.prediction.state.main_velocity.x).is_greater(5.5)


func test_moving_lip_climbs_in_body_frame(
	crate: bool, rtt: int, _test_parameters := [[false, 16], [false, 150], [true, 16], [true, 150]]
) -> void:
	await _ticks(40)
	var root := _server.player_world.active_level()
	var body := root.get_node("CrateBank" if crate else "MovingBank") as Node3D
	await _stage_volume(Vector3(body.position.x, 0.802, -1.40))
	_impair(rtt)
	await _ticks(24)
	var prediction := _owner.prediction
	var reasons := prediction.reasons.duplicate()
	var start_x := body.position.x
	var errors := PackedFloat32Array()
	var captured := false
	_driver.walking = true
	_driver.held = 1 << LegacyActorInput.wire(&"movement_jump")
	for i in 120:
		await _ticks(1)
		assert_bool(prediction.active).is_true()
		if not captured and _authority.actor.current_moving_state == MODE.LEDGE_CLIMBING:
			captured = true
			if crate:
				(body as RigidBody3D).apply_central_impulse(Vector3.RIGHT * 0.6)
			else:
				(body as CogitoDoor).open_door(null)
		var block := prediction.queued
		if (
			block
			and MotorMotionRecord.state(block)
			and MotorMotionRecord.state(block).mode == MODE.LEDGE_CLIMBING
		):
			var post := prediction.post_at(block.ack)
			if post:
				assert_int(post.support_key).is_equal(MotorMotionRecord.state(block).support_key)
				assert_int(post.support_key).is_not_zero()
				errors.append(
					post.transform.origin.distance_to(
						MotorMotionRecord.state(block).transform.origin
					)
				)
		if captured and _authority.actor.movement_grounded() and _authority.actor.position.y > 2.0:
			break
	assert_bool(captured).is_true()
	assert_float(_authority.actor.position.y).is_greater(2.0)
	assert_float(body.position.x - start_x).is_greater(0.01)
	assert_dict(prediction.reasons).is_equal(reasons)
	_error_gate("moving_ledge", rtt, errors, 0.02)


func _error_gate(route: String, rtt: int, errors: PackedFloat32Array, limit: float) -> void:
	assert_int(errors.size()).is_greater(5)
	if errors.is_empty():
		return
	errors.sort()
	var p95 := errors[ceili(errors.size() * 0.95) - 1]
	print("NS4b ", route, " rtt=", rtt, " n=", errors.size(), " p95_m=", p95)
	assert_float(p95).is_less_equal(limit)


func test_explosion_hits_each_target_once_and_replays_owner(
	rtt: int, _test_parameters := [[16], [150]]
) -> void:
	await _ticks(40)
	var root := _server.player_world.active_level()
	var box := root.get_node("Single") as RigidBody3D
	await _stage_volume(box.position + Vector3.UP * 1.05)
	_impair(rtt)
	await _ticks(36)
	var prediction := _owner.prediction
	var reasons := prediction.reasons.duplicate()
	var health: CogitoHealthAttribute = _authority.actor.player_attributes.health
	var damage_count: Array[bool] = []
	health.damage_taken.connect(func() -> void: damage_count.append(true))
	var original := health.value_current
	var start := box.position.x
	var effect := External.blast(root, box)
	var source := effect.get_instance_id()
	var client_level := _client.player_world.active_level()
	var replica := External.blast(client_level, client_level.get_node("Single"))
	assert_bool(replica.monitoring).is_false()
	var errors := PackedFloat32Array()
	var recorded := {}
	for i in 90:
		await _ticks(1)
		assert_bool(prediction.active).is_true()
		var block := prediction.queued
		if block and MotorMotionRecord.state(block):
			var post := prediction.post_at(block.ack)
			if post:
				errors.append(
					post.transform.origin.distance_to(
						MotorMotionRecord.state(block).transform.origin
					)
				)
			for key in block.records:
				if key.y == SimulationCapability.IMPULSE:
					var payload: PackedByteArray = block.records[key].payload
					assert_int(payload.size()).is_equal(ExternalImpulseHistory.STRIDE)
					assert_int(payload.decode_u64(8)).is_equal(source)
					recorded[key.x] = true
	assert_int(recorded.size()).is_equal(2)
	assert_float(box.position.x - start).is_greater(0.02)
	assert_int(damage_count.size()).is_equal(1)
	assert_float(health.value_current).is_equal(original - 6.0)
	assert_float(_owner.actor.player_attributes.health.value_current).is_equal(health.value_current)
	assert_dict(prediction.reasons).is_equal(reasons)
	_error_gate("explosion", rtt, errors, 0.0384 if rtt == 16 else INF)


func test_npc_brush_stops_owner_without_steering_guard(
	rtt: int, _test_parameters := [[16], [150]]
) -> void:
	await _ticks(40)
	External.stage(_server.player_world, "npc_brush", _client.local_player_id())
	_impair(rtt)
	await _ticks(40)
	var prediction := _owner.prediction
	var reasons := prediction.reasons.duplicate()
	var root := _server.player_world.active_level()
	var guard := root.get_node("Guard") as CogitoNPC
	var start := guard.position
	_driver.walking = true
	await _ticks(70)
	assert_bool(prediction.active).is_true()
	assert_dict(prediction.reasons).is_equal(reasons)
	assert_float(guard.position.x - start.x).is_greater(0.04)
	assert_float(guard.position.z).is_equal(start.z)
	assert_float(_authority.actor.position.z - start.z).is_between(0.2, 1.0)
	assert_float(absf(_owner.actor.position.z - _authority.actor.position.z)).is_less_equal(0.02)


func test_profile_players_and_independent_hit_shapes(
	solid: bool,
	doorway: bool,
	_test_parameters := [[false, false], [true, false], [false, true], [true, true]]
) -> void:
	# A fresh reliable spawn delivers the server-selected profile to this owner.
	_server.get_node("Session").config.solid_players = solid
	var setting := OS.get_environment("COGITO_AUTHORITY_MOVEMENT")
	OS.set_environment("COGITO_AUTHORITY_MOVEMENT", "1")
	var blocker := _branch(3)
	assert_int(blocker.join("memory", 1971)).is_equal(OK)
	_level(blocker)
	_pump()
	var guest := _branch(4)
	assert_int(guest.join("memory", 1972)).is_equal(OK)
	_level(guest)
	_pump()
	OS.set_environment("COGITO_AUTHORITY_MOVEMENT", setting)
	await _ticks(48)
	var local := guest.player_world.avatar_for(guest.local_player_id())
	var rule: Avatar.Registry.Profile = local.actor.get_meta(&"cogito_actor_profile")
	assert_int(rule.hittable.size()).is_equal(2)
	assert_bool(bool(rule.query_mask & CogitoPhysics.CollisionMask.PLAYER)).is_equal(solid)
	var endpoint := _server.player_world
	var host_actor := endpoint.avatar_for(guest.local_player_id()).actor
	var other := endpoint.avatar_for(blocker.local_player_id()).actor
	var other_local := blocker.player_world.actions.local_avatar().actor
	var x := -16.0 if doorway else -12.0
	host_actor.position = Vector3(x, 0.802, -2.5)
	other.position = Vector3(x, 0.802, -5.5)
	endpoint.mark_teleport(guest.local_player_id())
	endpoint.mark_teleport(blocker.local_player_id())
	var forward := Driver.new()
	var backward := Driver.new()
	backward.reverse = true
	local.actor.input_source = forward
	other_local.input_source = backward
	await _ticks(30)
	# The two scripted clients share one test viewport and sample independent controls.
	local.actor._input_suspended = false
	other_local._input_suspended = false
	forward.walking = true
	backward.walking = true
	await _ticks(70)
	var gap := host_actor.position.z - other.position.z
	var predicted_gap := local.actor.position.z - other_local.position.z
	print("NS7 HULL solid=", solid, " doorway=", doorway, " server/owners=", [gap, predicted_gap])
	if solid:
		assert_float(gap).is_between(0.55, 0.95)
		assert_float(predicted_gap).is_between(0.50, 0.95)
	else:
		assert_float(gap).is_less(-0.5)
		assert_float(predicted_gap).is_less(-0.5)
	forward.walking = false
	backward.walking = false
	await _ticks(40)
	assert_float(absf(host_actor.position.z - local.actor.position.z)).is_less_equal(0.02)
	assert_float(absf(other.position.z - other_local.position.z)).is_less_equal(0.02)
	if doorway:
		forward.walking = false
		backward.walking = false
		External.stage(endpoint, "npc_brush", guest.local_player_id())
		await _ticks(35)
		forward.walking = true
		await _ticks(65)
		var guard := endpoint.active_level().get_node("Guard") as CogitoNPC
		assert_float(host_actor.position.z - guard.position.z).is_between(0.2, 1.0)
		assert_float(local.actor.position.z - guard.position.z).is_between(0.2, 1.0)


func test_displacement_provider_and_future_impulse_survive_replay() -> void:
	await _ticks(40)
	var actor := _authority.actor
	var motion := actor.authority_movement
	var door := _server.player_world.active_level().get_node("MovingBank") as CogitoDoor
	var at: int = _server.player_world.world.support_tick + 12
	var start := actor.position.x
	motion.follow_motion(actor, door.net_support, at, at + 59)
	motion.impulses.add(at + 8, Vector3.FORWARD * 3.0, door)
	door.open_door(null)
	var outlined := false
	var pushed := false
	var prediction := _owner.prediction
	var reasons := prediction.reasons.duplicate()
	for i in 95:
		await _ticks(1)
		assert_bool(prediction.active).is_true()
		var block := prediction.baseline
		if (
			not outlined
			and block.tick < at
			and block.records.has(SimulationCapability.DISPLACEMENT)
		):
			outlined = true
			_network[2].configure(1, 1, {"loss": 1.0})
		var simulated := block.tick + prediction.newest - block.ack
		if outlined and not pushed and simulated >= at + 8:
			assert_int(block.tick).is_less(at + 8)
			assert_float(prediction.state.transform.origin.z).is_equal_approx(-0.05, 0.002)
			pushed = true
			_network[2].configure(1, 1, {"loss": 0.0})
	assert_bool(outlined and pushed).is_true()
	assert_float(actor.position.x - start).is_equal_approx(0.25, 0.01)
	assert_float(actor.position.z).is_equal_approx(-0.05, 0.002)
	assert_vector(_owner.actor.position).is_equal_approx(actor.position, Vector3.ONE * 0.002)
	assert_dict(prediction.reasons).is_equal(reasons)
