extends "prediction_session_suite.gd"

const Support := preload("res://addons/cogito/Networking/net_support_motion.gd")
const Fridge := preload("res://addons/cogito/DemoScenes/DemoPrefabs/kitchen_fridge_container.tscn")
const LANE := "res://tests/net/scripted_lane.tscn"


func _level(branch: Facade, key: String = "arena") -> Node:
	var host := CogitoLevelHost.new()
	branch.add_child(host)
	var root := host.load_level(LANE, &"arena")
	var fridge := Fridge.instantiate() as CogitoContainer
	fridge.name = "Fridge"
	fridge.position = Vector3(-20, 0, 10)
	root.add_child(fridge)
	branch.player_world.bind_level(root, Transform3D(Basis.IDENTITY, Vector3.UP), key)
	return root


func test_baked_panel_and_hull_reverse_join_and_restore() -> void:
	await _ticks(32)
	var room := _server.player_world.world
	var panel := room.entities.root.get_node("Panel") as CogitoDoor
	panel.open_door(null)
	await _ticks(14)
	var forward := panel.net_support.latest()
	assert_bool(forward.has("profile")).is_true()
	assert_float(panel.position.x).is_greater(8.1)
	panel.close_door(null)
	await _ticks(2)
	var reverse := panel.net_support.latest()
	assert_int(reverse.direction).is_equal(-1)
	assert_str(reverse.profile).is_equal(forward.profile)
	var late := _branch(3)
	late.join("memory", 1911)
	_level(late)
	_pump()
	var prior: int = reverse.tick
	var uninterrupted: Transform3D = panel.net_support.tracks[forward.profile].sample(
		forward, prior
	)
	assert_bool(panel.net_support.pose(prior).is_equal_approx(uninterrupted)).is_true()
	assert_float(panel.net_support.velocity(prior + 1).x).is_less(0)
	for tick in range(prior - 1, prior + 2):
		var expected := panel.net_support.world_pose(tick)
		var shape: Support = panel.get_node("Hull").get_meta(&"cogito_motion")
		for branch in [_client, late]:
			var seen := branch.player_world.active_level().get_node("Panel") as CogitoDoor
			var seen_shape: Support = seen.get_node("Hull").get_meta(&"cogito_motion")
			assert_bool(seen.net_support.world_pose(tick).is_equal_approx(expected)).is_true()
			assert_vector(seen_shape.shape_at(tick)["shape:size"]).is_equal(
				shape.shape_at(tick)["shape:size"]
			)
	var saved := room.capture()
	var future := panel.net_support.pose(room.support_tick + 2)
	await _ticks(18)
	assert_int(room.restore(saved)).is_equal(OK)
	await _ticks(2)
	assert_bool(panel.transform.is_equal_approx(future)).is_true()


func test_two_players_leave_weight_on_scripted_tread() -> void:
	await _ticks(30)
	var plate := _server.player_world.active_level().get_node("Plate") as CogitoPressureplate
	var replica := _client.player_world.active_level().get_node("Plate") as CogitoPressureplate
	var guest := _branch(3)
	guest.join("memory", 1912)
	_level(guest)
	_pump()
	var world := _server.player_world
	var actors := [
		world.avatar_for(_client.local_player_id()), world.avatar_for(guest.local_player_id())
	]
	for i in actors.size():
		actors[i].actor.global_position = plate.to_global(Vector3(-0.23 + i * 0.46, 1.0, 0))
		world.mark_teleport(actors[i].actor.get_meta(&"net_player_id"))
	await _ticks(24)
	assert_int(plate._occupants.size()).is_equal(2)
	var weight := RigidBody3D.new()
	var hull := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3.ONE * 0.18
	hull.shape = box
	weight.add_child(hull)
	plate.get_parent().add_child(weight)
	weight.global_position = plate.to_global(Vector3(0, 0.18, 0.33))
	await _ticks(12)
	for rider: Avatar in actors:
		rider.actor.position += Vector3.RIGHT * 4
		world.mark_teleport(rider.actor.get_meta(&"net_player_id"))
	await _ticks(20)
	assert_array(plate._occupants).contains_exactly([weight])
	assert_bool(replica.is_activated).is_true()
	assert_vector(replica.plate_node.position).is_equal(plate.weighted_down_plate_position)
	weight.queue_free()
	await _ticks(4)
	var provider: Support = plate.plate_node.get_meta(&"cogito_motion")
	var copy: Support = replica.plate_node.get_meta(&"cogito_motion")
	var start: int = provider.latest().tick
	for tick in range(start - 1, start + 3):
		assert_vector(copy.pose(tick).origin).is_equal(provider.pose(tick).origin)
	await _ticks(25)
	assert_vector(replica.plate_node.position).is_equal(plate.unweighted_plate_position)
	var cap := replica.plate_node.get_node("MeshInstance3D") as Node3D
	assert_vector(cap.global_position).is_equal(replica.plate_node.global_position)


func test_walk_through_opening_panel() -> void:
	await _stage_volume(Vector3(8, 0.81, 9.1))
	await _ticks(16)
	var panel := _server.player_world.active_level().get_node("Panel") as CogitoDoor
	_driver.walking = true
	await _ticks(30)
	assert_float(_authority.actor.position.z).is_greater(8.1)
	panel.open_door(null)
	await _ticks(34)
	assert_float(_authority.actor.position.z).is_less(7.9)
	assert_bool(_owner.prediction.active).is_true()


func test_container_grant_drives_baked_fridge_leaves() -> void:
	await _ticks(25)
	var room := _server.player_world
	var fridge := room.active_level().get_node("Fridge") as CogitoContainer
	var copy := _client.player_world.active_level().get_node("Fridge") as CogitoContainer
	var api := room.containers
	api.open(fridge, fridge.get_node("BasicInteraction"), _authority.actor)
	await _ticks(10)
	var leaf: Support = fridge.get_node("FridgeDoorLeft").get_meta(&"cogito_motion")
	var seen: Support = copy.get_node("FridgeDoorLeft").get_meta(&"cogito_motion")
	assert_bool(leaf.latest().has("profile")).is_true()
	var initial: Transform3D = leaf.latest().from
	assert_bool(initial.basis.is_equal_approx(leaf.pose(room.world.support_tick).basis)).is_false()
	api.forget(room.peer_for_actor(_authority.actor))
	await _ticks(2)
	assert_int(leaf.latest().direction).is_equal(-1)
	for tick in range(leaf.latest().tick - 1, leaf.latest().tick + 2):
		assert_bool(seen.pose(tick).is_equal_approx(leaf.pose(tick))).is_true()
