extends "prediction_session_suite.gd"

const Barrel := preload("res://addons/cogito/DemoScenes/DemoPrefabs/barrel.tscn")


func _level(branch: Facade, key: String = "arena") -> Node:
	var host := CogitoLevelHost.new()
	branch.add_child(host)
	var root := host.load_level("res://tests/net/flick_room.tscn", &"arena", true)
	branch.player_world.bind_level(root, Transform3D(Basis.IDENTITY, Vector3(0, 0.801, 0)), key)
	return root


func test_rendering_a_mouse_flick_between_commands_keeps_the_barrel_at_its_physics_pose() -> void:
	await _ticks(40)
	_driver.turn = -PI / 2
	await _ticks(1)
	_driver.turn = 0.0
	await _ticks(6)
	var room := _server.player_world
	var component: CogitoCarryableComponent = room.active_level().get_node(
		"Crate/CarryableComponent"
	)
	room.carry.grab(component, _authority.actor.player_interaction_component)
	await _ticks(16)
	var client := _client.player_world
	var body: Node3D = client.active_level().get_node("Crate")
	var id: String = client.world.entities.id_for(body)
	client.bodies.present(client.world.clock.displayed)
	assert_int(client.carry.attachment_token(_owner.actor)).is_greater(0)
	var shown := client.bodies.displayed_rigid_pose(id)
	var mouse := CogitoLocalInputSource.new()
	var event := InputEventMouseMotion.new()
	event.relative.x = -45.0 / _owner.actor.mouse_sens
	mouse.on_input(_owner.actor, event)
	client.bodies.present(client.world.clock.displayed)
	var turned := client.bodies.displayed_rigid_pose(id)
	var jumped := shown.origin.distance_to(turned.origin)
	print("FLICK SUBFRAME metres ", jumped)
	assert_that(turned.basis).is_equal(shown.basis)
	assert_float(jumped).is_less(0.001)


func test_mouse_look_phase_survives_redundancy_and_command_pool_reuse() -> void:
	var mouse := CogitoLocalInputSource.new()
	InputRouter.push(_owner.actor.on_input)
	var event := InputEventMouseMotion.new()
	event.relative.x = 100
	mouse.on_input(_owner.actor, event)
	var flick := mouse.sample(_owner.actor, 1)
	assert_bool(flick.grip_mouse_look).is_true()
	var quiet := mouse.sample(_owner.actor, 2)
	assert_bool(quiet.grip_mouse_look).is_false()
	var channel := Channel.new()
	channel.packet(flick)
	var frames := Channel.decode(channel.packet(quiet))
	assert_int(frames.size()).is_equal(2)
	assert_bool(frames[0].grip_mouse_look).is_true()
	assert_bool(frames[1].grip_mouse_look).is_false()
	assert_int(frames[0].held).is_equal(flick.held)
	var frozen := Channel.freeze(flick)
	assert_bool(Channel.freeze(quiet, frozen).grip_mouse_look).is_false()


func test_demo_barrels_have_the_measured_prefab_and_physics() -> void:
	for room_name: String in ["COGITO_3_Lobby", "COGITO_4_Laboratory"]:
		var scene := load("res://addons/cogito/DemoScenes/%s.tscn" % room_name) as PackedScene
		var state := scene.get_state()
		var names := PackedStringArray()
		for i in state.get_node_count():
			var path := str(state.get_node_path(i)).trim_prefix("./")
			if state.get_node_instance(i) == Barrel:
				names.append(path)
				for j in state.get_node_property_count(i):
					assert_str(str(state.get_node_property_name(i, j))).is_equal("transform")
			elif path.get_slice("/", 0) in names:
				fail("Demo overrides a child of the measured barrel: %s" % state.get_node_path(i))
		names.sort()
		print("FLICK BARRELS ", room_name, " ", names)
		var expected := (
			[] if room_name == "COGITO_3_Lobby" else ["barrel2", "barrel3", "barrel4", "barrel5"]
		)
		assert_array(Array(names)).contains_exactly(expected)


func test_pickup_checkpoint_before_grant_keeps_the_preview_visible() -> void:
	await _ticks(40)
	_driver.turn = -PI / 2
	await _ticks(1)
	_driver.turn = 0
	await _ticks(6)
	var room := _client.player_world
	var body: RigidBody3D = room.active_level().get_node("Crate")
	var component: CogitoCarryableComponent = body.get_node("CarryableComponent")
	var actor := _owner.actor
	var rest_pose := body.global_transform
	var id := room.world.entities.id_for(body)
	var authority := _server.player_world
	authority.carry.grab(
		authority.active_level().get_node("Crate/CarryableComponent"),
		_authority.actor.player_interaction_component
	)
	await _ticks(16)
	var stream := room.bodies
	stream.present(room.world.clock.displayed)
	var shown := stream.displayed_rigid_pose(id)
	# Install the ordering from the 180 Hz capture: owner checkpoint delivered,
	# reliable pickup grant and first public motion still in transit.
	actor.owner_prediction.solver.pending_grip = component
	room.carry._local_token = 0
	assert_int(actor.owner_prediction.solver.room.contact_set.grip.token).is_greater(0)
	stream._timelines[id].resting = true
	body.global_transform = rest_pose
	stream.present(room.world.clock.displayed)
	assert_float(stream.displayed_rigid_pose(id).origin.distance_to(shown.origin)).is_less(0.001)
