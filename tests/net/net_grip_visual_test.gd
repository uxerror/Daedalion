extends "prediction_session_suite.gd"

const Battery := preload("res://addons/cogito/PackedScenes/Pickups/pickup_battery.tscn")
const ActionsTest := preload("net_physics_actions_test.gd")


class SubmittedMeshes:
	extends "res://addons/cogito/Networking/net_bodies.gd"
	var poses: Dictionary[RID, Transform3D] = {}

	func _submit_mesh(mesh: GeometryInstance3D, displayed: Transform3D) -> void:
		super(mesh, displayed)
		poses[mesh.get_instance()] = displayed


func _level(branch: Facade, key := "arena") -> Node:
	var host := CogitoLevelHost.new()
	branch.add_child(host)
	var level := host.load_level("res://tests/net/grip_room.tscn", &"arena")
	level.get_node("Crate").free()
	for index in [2, 3, 4]:
		# The host has already consumed an earlier pickup when this client joins.
		if branch.is_server() and index == 2:
			continue
		var prop := Battery.instantiate() as RigidBody3D
		prop.name = "Pickup_Battery%d" % index
		prop.position = Vector3(1.5, 1.35, 0) if index == 4 else Vector3(-4 * index, 1, 0)
		prop.freeze = true
		level.add_child(prop)
		prop.owner = level
		CogitoPersistentId.restore(prop, "level:" + str(prop.name))
	if not branch.is_server():
		branch.player_world.bodies.set_script(SubmittedMeshes)
	branch.player_world.bind_level(level, Transform3D(Basis.IDENTITY, Vector3(0, 0.801, 0)), key)
	return level


func test_only_granted_battery_meshes_follow_carry_and_throw() -> void:
	InputRouter.push(_owner.actor.on_input)
	await _ticks(40)
	_driver.turn = -PI / 2
	await _ticks(1)
	_driver.turn = 0
	await _ticks(6)
	var room := _client.player_world
	var level := room.active_level()
	var target := level.get_node("Pickup_Battery4") as RigidBody3D
	var other := level.get_node("Pickup_Battery3") as RigidBody3D
	var stream := room.bodies as SubmittedMeshes
	var original := target.find_children("*", "MeshInstance3D", true, false)
	assert_int(original.size()).is_equal(3)
	var authority := _server.player_world
	var component: CogitoCarryableComponent = authority.active_level().get_node(
		"Pickup_Battery4/CarryableComponent"
	)
	var thrown: Array[Vector3] = []
	component.thrown.connect(thrown.append)
	var pic := _owner.actor.player_interaction_component
	pic.targeting.interactable = target
	pic.start_interaction(target.get_node("CarryableComponent").input_map_action)
	await _ticks(16)
	assert_int(room.carry._local_token).is_greater(0)
	var driver := ActionsTest.ThrowInput.new()
	_owner.actor.input_source = driver
	var extra := [0, 0]
	var displaced := [0.0, 0.0]
	var bad_pose := false
	var bad_offset := false
	var flight_seen := false
	var id := room.world.entities.id_for(target)
	var other_id := room.world.entities.id_for(other)
	for frame in 38:
		if frame == 15:
			driver.pressed = true
		await _ticks(1)
		stream.present(room.world.clock.displayed)
		var phase := int(not thrown.is_empty())
		var pose := stream.displayed_rigid_pose(id)
		# Screen prompts map collider points through this correction onto the drawn mesh.
		var correction: Variant = stream.display_offset(id)
		bad_offset = (
			bad_offset
			or correction == null
			or (correction[1] * target.global_position).distance_to(pose.origin) > 0.0001
		)
		var bounds := AABB()
		for part: MeshInstance3D in original:
			var expected := pose * part.transform
			var actual: Transform3D = stream.poses.get(part.get_instance(), part.global_transform)
			bad_pose = bad_pose or not actual.is_equal_approx(expected)
			var box := expected * part.get_aabb()
			bounds = bounds.merge(box) if bounds.has_volume() else box
		var visible := _overlapping(level, bounds, stream)
		for part: MeshInstance3D in original:
			bad_pose = bad_pose or not visible.has(part)
		extra[phase] = maxi(extra[phase], visible.size() - original.size())
		var offset := stream.displayed_rigid_pose(other_id).origin.distance_to(
			other.global_position
		)
		displaced[phase] = maxf(displaced[phase], offset)
		flight_seen = (
			flight_seen or (stream._releases.has(id) and stream._releases[id].flight != null)
		)
	assert_array(thrown).has_size(1)
	assert_array(extra).is_equal([0, 0])
	assert_bool(bad_pose).is_false()
	assert_bool(bad_offset).is_false()
	assert_float(displaced[0]).is_less(0.0001)
	assert_float(displaced[1]).is_less(0.0001)
	assert_bool(flight_seen).is_true()


func _overlapping(level: Node, bounds: AABB, stream: SubmittedMeshes) -> Array[Node]:
	var found: Array[Node] = []
	for part: GeometryInstance3D in level.find_children("*", "GeometryInstance3D", true, false):
		if part.is_visible_in_tree():
			var pose: Transform3D = stream.poses.get(part.get_instance(), part.global_transform)
			if bounds.intersects(pose * part.get_aabb()):
				found.append(part)
	return found
