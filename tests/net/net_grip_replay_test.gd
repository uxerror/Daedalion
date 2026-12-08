extends "prediction_session_suite.gd"

const StrengthPotion := preload("res://addons/cogito/InventoryPD/Items/Cogito_StrengthPotion.tres")
const Grip := preload("res://addons/cogito/Networking/net_contact_grip.gd")
const ActionsTest := preload("net_physics_actions_test.gd")
const Body := preload("res://addons/cogito/Networking/net_contact_body.gd")


func _level(branch: Facade, key: String = "arena") -> Node:
	var host := CogitoLevelHost.new()
	branch.add_child(host)
	var root := host.load_level("res://tests/net/grip_room.tscn", &"arena")
	branch.player_world.bind_level(root, Transform3D(Basis.IDENTITY, Vector3(0, 0.801, 0)), key)
	return root


func test_turning_carrier_replays_spring_from_common_checkpoint_without_repeating_pickup() -> void:
	await _ticks(40)
	_equip_rifle()
	_driver.turn = -PI / 2
	await _ticks(1)
	_driver.turn = 0.0
	await _ticks(6)
	var prop: RigidBody3D = _server.player_world.active_level().get_node("Crate")
	var component := prop.get_node("CarryableComponent") as CogitoCarryableComponent
	var effects: Array[bool] = []
	component.carry_state_changed.connect(effects.append)
	var server := _server.player_world
	server.carry.grab(component, _authority.actor.player_interaction_component)
	await _ticks(12)
	assert_array(effects).contains_exactly([true])
	_network[2].configure(1, 1, {"delay_ms": 50})
	_driver.turn = 0.009
	_driver.walking = true
	await _ticks(8)
	var stamp := server._tick
	_authority.actor.position.x += 0.30
	for tick in 30:
		await _ticks(1)
		var block := _owner.prediction.queued
		if not block or block.tick <= stamp or block.ack >= _owner.prediction.newest:
			continue
		var handle: int = prop.get_meta(&"cogito_contact").key
		assert_bool(block.records.has(Vector2i(handle, Grip.WIRE))).is_true()
		var delta := (
			MotorMotionRecord.state(block).transform.origin
			- _owner.prediction.post_at(block.ack).transform.origin
		)
		assert_float(delta.length()).is_between(0.28, 0.32)
		var expected := _independent_body(block, handle, component)
		var actual_pose := prop.global_transform
		var velocity := prop.linear_velocity
		var stamina := _authority.actor.stamina_attribute.value_current
		var client_link: MemoryPeer = _network[2]
		client_link.capture = true
		var sent := client_link.sent.size()
		_verify_replay(block)
		var final_body := _owner.prediction.solver.room.contact_set.members[handle]
		assert_vector(final_body.pose.origin).is_equal_approx(
			expected.pose.origin, Vector3.ONE * 0.0001
		)
		assert_vector(final_body.linear).is_equal_approx(expected.linear, Vector3.ONE * 0.001)
		assert_int(client_link.sent.size()).is_equal(sent)
		assert_that(prop.global_transform).is_equal(actual_pose)
		assert_vector(prop.linear_velocity).is_equal(velocity)
		assert_float(_authority.actor.stamina_attribute.value_current).is_equal(stamina)
		assert_array(effects).contains_exactly([true])
		_check_public_snap()
		return
	fail("Missing owner checkpoint after 30 cm push")


func _check_public_snap() -> void:
	var room := _client.player_world
	var body := room.active_level().get_node("Crate") as RigidBody3D
	var id := room.world.entities.id_for(body)
	var stream := room.bodies
	stream.present(room.world.clock.displayed)
	var shown := stream.displayed_rigid_pose(id)
	var old_pose := body.global_transform.translated(Vector3.RIGHT)
	var tick := stream._timelines[id].tick + 1
	var row := [id, old_pose, Vector3.ZERO, Vector3.ZERO, true, tick, true]
	stream._receive(room.world.entities.level_key, room.world.binding(), tick, [row])
	assert_vector(body.global_position).is_equal(old_pose.origin)
	assert_vector(stream.displayed_rigid_pose(id).origin).is_equal_approx(
		shown.origin, Vector3.ONE * 0.00001
	)


## Integrate the freely suspended crate from the wire independently of Contact's query solver.
func _independent_body(
	block: OwnerCheckpointSnapshot, handle: int, component: CogitoCarryableComponent
) -> Body:
	var shadow := Shadow.new(_authority.actor, block.tick, block)
	var row := block.records[Vector2i(handle, Grip.WIRE)]
	var spring := Grip.new(handle, row.life, component)
	spring.restore(row.payload)
	var result := Body.new()
	result.decode(
		block.records[Vector2i(handle, SimulationCapability.CONTACT)].payload.slice(0, 101)
	)
	var prop := component.get_parent() as RigidBody3D
	var drag := (
		prop.linear_damp + float(ProjectSettings.get_setting("physics/3d/default_linear_damp"))
	)
	var dt := 1.0 / block.rate
	var actor := _authority.actor
	for seq in range(block.ack + 1, _owner.prediction.newest + 1):
		var cmd := Channel.freeze(_driver.commands[seq])
		var eye := spring.sample_eye(
			actor, shadow.world_from_room * shadow.state.transform, shadow.state.head_position, cmd
		)
		result.linear.y -= (
			float(ProjectSettings.get_setting("physics/3d/default_gravity"))
			* prop.gravity_scale
			* dt
		)
		result.linear *= 1.0 - drag * dt
		result.pose.origin += dt * result.linear
		var target := spring.target(
			eye, actor.player_interaction_component.carryable_position.position
		)
		result.linear = spring.drive(result.pose, spring.response_target(target))
		spring.advance_eye(actor, shadow.state.mode, cmd.move != Vector2.ZERO, dt)
		shadow.advance(cmd)
	shadow.room.close()
	shadow.body.free()
	return result


func test_equipped_rifle_stays_silent_after_throw_while_primary_remains_down() -> void:
	await _ticks(40)
	var rifle := _equip_rifle()
	var ammo := rifle.charge_current
	var prop: Node = _server.player_world.active_level().get_node("Crate")
	var component := prop.get_node("CarryableComponent") as CogitoCarryableComponent
	_driver.turn = -PI / 2
	await _ticks(1)
	_driver.turn = 0.0
	await _ticks(6)
	var api := _server.player_world.carry
	api.grab(component, _authority.actor.player_interaction_component)
	await _ticks(6)
	var actor := _owner.actor
	var driver := ActionsTest.ThrowInput.new()
	actor.input_source = driver
	InputRouter.push(actor.on_input)
	var throws: Array[Vector3] = []
	component.thrown.connect(throws.append)
	driver.held = true
	driver.pressed = true
	await _ticks(22)
	assert_array(throws).has_size(1)
	assert_bool(actor.player_interaction_component.carrying.is_carrying).is_false()
	assert_bool(actor.current_command.is_held(LegacyActorInput.wire(&"input_primary"))).is_false()
	(
		assert_bool(
			_authority.actor.current_command.is_held(LegacyActorInput.wire(&"input_primary"))
		)
		. is_false()
	)
	assert_int(_shots).is_zero()
	assert_float(rifle.charge_current).is_equal(ammo)


func test_released_crate_keeps_advancing_after_the_private_grip_ends(
	throw_input: bool, _test_parameters := [[true], [false]]
) -> void:
	_server.spawn_policy = func(_level_root: Node, _id: String, marker: Transform3D) -> Transform3D:
		return marker.translated(Vector3.BACK * 5)
	var observer := _branch(3)
	assert_int(observer.join("memory", 1953)).is_equal(OK)
	_level(observer)
	_pump()
	InputRouter.push(_owner.actor.on_input)
	await _ticks(40)
	_driver.turn = -PI / 2
	await _ticks(1)
	_driver.turn = 0.0
	await _ticks(6)
	var room := _server.player_world
	var component: CogitoCarryableComponent = room.active_level().get_node(
		"Crate/CarryableComponent"
	)
	var claim := room.carry.grab(component, _authority.actor.player_interaction_component)
	assert_bool(claim.ok).is_true()
	await _ticks(20)
	var client := _client.player_world
	var prop := client.active_level().get_node("Crate") as RigidBody3D
	var id: String = client.world.entities.id_for(prop)
	assert_int(client.carry.attachment_token(_owner.actor)).is_greater(0)
	var direction := -_owner.actor.camera.global_basis.z.normalized()
	if not throw_input:
		_driver.walking = true
		await _ticks(20)
	var last := client.bodies.displayed_rigid_pose(id).origin
	var excursion := 0.0
	var worst := 0.0
	var advance := 0.0
	var observer_error := 0.0
	var watcher := observer.player_world
	if throw_input:
		var driver := ActionsTest.ThrowInput.new()
		_owner.actor.input_source = driver
		driver.pressed = true
	else:
		# A broken grant has no private flight trailer. Leave with the carry spring's velocity.
		component.leave()
		_driver.walking = false
	for frame in 36:
		await _ticks(1)
		var point := client.bodies.displayed_rigid_pose(id).origin
		var along := direction.dot(point - last)
		excursion = excursion + along if along < 0.0 else 0.0
		worst = minf(worst, excursion)
		advance += along
		# Compare the third peer's submitted mesh against a plain room-clock sample.
		var render := watcher.world.clock.displayed
		watcher.bodies.present(render)
		var timeline := watcher.bodies._timelines[id]
		var expected := timeline.pose(render, Engine.physics_ticks_per_second)
		var observed := watcher.bodies.displayed_rigid_pose(id)
		observer_error = maxf(observer_error, expected.origin.distance_to(observed.origin))
		last = point
	assert_int(client.carry.attachment_token(_owner.actor)).is_zero()
	assert_float(advance).is_greater(0.5)
	assert_float(-worst).is_less_equal(0.01)
	assert_float(observer_error).is_less(0.0001)


func test_heavy_crate_stays_put_until_owner_gains_strength() -> void:
	await _ticks(40)
	_driver.turn = -PI / 2
	await _ticks(1)
	_driver.turn = 0
	await _ticks(6)
	var client := _client.player_world
	var prop := client.active_level().get_node("Crate") as RigidBody3D
	var component := prop.get_node("CarryableComponent") as CogitoCarryableComponent
	var id := client.world.entities.id_for(prop)
	var pic := _owner.actor.player_interaction_component
	var server_component := (
		_server.player_world.active_level().get_node("Crate/CarryableComponent")
		as CogitoCarryableComponent
	)
	var changes: Array[bool] = []
	server_component.carry_state_changed.connect(changes.append)
	var hints: Array[String] = []
	pic.hint_prompt.connect(func(_icon: Texture2D, message: String): hints.append(message))
	assert_bool(component.attribute_passes(pic)).is_false()
	_network[2].configure(1, 2, {"delay_ms": 100})
	var rest := client.bodies.displayed_rigid_pose(id).origin
	var excursion := 0.0
	var previews := 0
	for tick in 32:
		if tick % 8 == 0:
			pic.targeting.interactable = prop
			pic.start_interaction(component.input_map_action)
			previews += int(_owner.prediction.solver.pending_grip != null)
		await _ticks(1)
		client.bodies.present(client.world.clock.displayed)
		excursion = maxf(excursion, rest.distance_to(client.bodies.displayed_rigid_pose(id).origin))
	assert_float(excursion).is_less_equal(0.001)
	assert_int(previews).is_zero()
	assert_array(hints).is_not_empty()
	assert_int(hints.count(component.message_on_fail)).is_equal(hints.size())
	assert_array(changes).is_empty()
	assert_bool(_server.player_world.carry._grants.has(2)).is_false()
	assert_int(client.carry._local_token).is_zero()
	assert_bool(StrengthPotion.use(_authority.actor)).is_true()
	await _ticks(16)
	assert_bool(component.attribute_passes(pic)).is_true()
	pic.targeting.interactable = prop
	pic.start_interaction(component.input_map_action)
	assert_that(_owner.prediction.solver.pending_grip).is_same(component)
	var armed := _owner.prediction.solver.grip_sequence
	await _ticks(1)
	pic.targeting.interactable = prop
	pic.start_interaction(component.input_map_action)
	assert_int(_owner.prediction.solver.grip_sequence).is_equal(armed)
	await _ticks(20)
	assert_bool(_server.player_world.carry._grants.has(2)).is_true()
	assert_int(client.carry._local_token).is_greater(0)
	assert_array(changes).contains_exactly([true])
