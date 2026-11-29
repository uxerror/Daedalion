extends "memory_session_suite.gd"

const LAB := "res://addons/cogito/DemoScenes/COGITO_4_Laboratory.tscn"
const STONE := "NavigationRegion3D/SHOOTING_RANGE/pickup_stone_bullet"
const MACHINE := "VendingMachine/"

var _previous: Node
var _level_root: Node3D
var _server: Facade
var _client: Facade
var _replies: Array[Dictionary] = []


func before_test() -> void:
	_previous = get_tree().current_scene
	_level_root = load(LAB).instantiate()
	_level_root.get_node("Player").free()
	get_tree().root.add_child(_level_root)
	get_tree().current_scene = _level_root


func after_test() -> void:
	super.after_test()
	get_tree().current_scene = _previous
	_level_root.free()
	_replies.clear()


func _open(listen: bool) -> void:
	_server = _branch(1, _level_root)
	var config := {"save_dir": create_temp_dir("range")}
	assert_int(_server.host(config) if listen else _server.start_server(config)).is_equal(OK)
	_server.player_world.bind_level(_level_root, Transform3D(Basis.IDENTITY, Vector3.UP), "lab")
	_client = _branch(2)
	assert_int(_client.join("memory", 1912)).is_equal(OK)
	var host := CogitoLevelHost.new()
	_client.add_child(host)
	var replica := host.load_level(LAB, &"lab", true)
	_client.player_world.bind_level(replica, Transform3D(Basis.IDENTITY, Vector3.UP), "lab")
	_pump()
	for branch in [_client, _server]:
		branch.player_world.interactions.result_received.connect(_replies.append)
	await _ticks(3)


func _near(who: Facade, node: Node3D, offset: Vector3) -> void:
	var actor := _server.player_world.avatar_for(who.local_player_id()).actor
	actor.global_position = node.global_position + offset
	actor.velocity = Vector3.ZERO
	_server.player_world.mark_teleport(who.local_player_id())
	await _ticks(2)


func test_counter_projectiles_have_no_flight_lifespan() -> void:
	await _open(false)
	for branch: Facade in [_server, _client]:
		for suffix: String in ["", "2", "3"]:
			var body: CogitoProjectile = branch.player_world.active_level().get_node(STONE + suffix)
			assert_str(branch.player_world.world.entities.id_for(body)).is_equal(
				"level:" + STONE + suffix
			)
			assert_bool(body.lifespan.is_stopped()).is_true()
		var counter: Node = branch.player_world.active_level().get_node(STONE.get_base_dir())
		for component: PickupComponent in counter.find_children(
			"*", "PickupComponent", true, false
		):
			var item := component.get_parent()
			var entities := branch.player_world.world.entities
			assert_bool(entities.has_actions(entities.id_for(item))).is_true()
			if not item is CogitoProjectile:
				assert_bool(item.has_node("Lifespan")).is_false()


# Advance the authority timer independently, as when a client enters an older room.
func test_client_can_take_stone_from_an_older_room() -> void:
	await _open(false)
	var stone := _level_root.get_node(STONE) as CogitoProjectile
	await _near(_client, stone, Vector3(0, -0.15, 0.6))
	if not stone.lifespan.is_stopped():
		stone.lifespan.start(0.02)
	await _ticks(5)
	_use(_client, STONE + "/ExtendedPickupInteraction", &"press")
	assert_str(_replies.back().get("reason", "")).is_empty()
	assert_int(_client.local_player().inventory_data.find_slots("Stone Bullets").size()).is_equal(1)


func test_counter_stone_quick_pick(listen: bool, _test_parameters := [[false], [true]]) -> void:
	await _open(listen)
	var roles := [_server, _client] if listen else [_client]
	for i in roles.size():
		var who: Facade = roles[i]
		var path := STONE + ("2" if i else "")
		var stone: Node3D = _level_root.get_node(path)
		await _near(who, stone, Vector3(0, -0.15, 0.6))
		_use(who, path + "/ExtendedPickupInteraction", &"press")
		assert_str(_replies.back().get("reason", "")).is_empty()
		assert_bool(_replies.back().ok).is_true()
		for branch: Facade in [_server, _client]:
			assert_object(branch.player_world.world.entities.live_object("level:" + path)).is_null()
		assert_int(who.local_player().inventory_data.find_slots("Stone Bullets").size()).is_equal(1)


func test_offline_ammo_buttons_dispense_on_press_without_waiting_a_frame() -> void:
	for suffix: String in ["", "2"]:
		var zone: Node = _level_root.get_node(MACHINE + "Spawnzone_VendingMachine" + suffix)
		var initial := _level_root.get_child_count()
		_level_root.get_node(MACHINE + "GenericButton" + suffix).press()
		assert_int(_level_root.get_child_count()).is_greater(initial)
		var emitted := _level_root.get_children().slice(initial).filter(
			func(node: Node): return node.scene_file_path == zone.object_to_spawn.resource_path
		)
		assert_int(emitted.size()).is_equal(1)


func test_ammo_buttons_spawn_shared_collectible(
	listen: bool, _test_parameters := [[false], [true]]
) -> void:
	await _open(listen)
	# Keep either player's automatic ammo zone from winning the explicit manual pickup.
	for record in _server.players():
		var actor := _server.player_world.avatar_for(record.player_id).actor
		actor.get_node("AutoPickUpZone").set_physics_process(false)
	for index in 2:
		var button := MACHINE + ("GenericButton2" if index else "GenericButton")
		var buyer := _server if listen and not index else _client
		await _near(buyer, _level_root.get_node(button), Vector3(-0.7, 0, 0))
		_use(buyer, button + "/BasicInteraction")
		assert_str(_replies.back().get("reason", "")).is_empty()
		var id := "runtime:%d" % (index + 1)
		var drop := _server.player_world.world.entities.live_object(id) as Node3D
		assert_object(drop).is_not_null()
		if not drop:
			return
		var replica := _client.player_world.world.entities.live_object(id) as Node3D
		assert_object(replica).is_not_null()
		var collector := _server if listen and index else _client
		await _near(collector, drop, Vector3(-0.8, -0.2, 0))
		var ext := drop.get_node("ExtendedPickupInteraction") as ExtendedPickupInteraction
		var product := ext.pickup.slot_data.inventory_item.name
		var actions := collector.player_world.interactions
		var remote := collector.player_world.world.entities.live_object(id)
		actions.submit(remote.get_node("ExtendedPickupInteraction"), &"press")
		_pump()
		assert_str(_replies.back().get("reason", "")).is_empty()
		assert_int(collector.local_player().inventory_data.find_slots(product).size()).is_equal(1)
		assert_object(_client.player_world.world.entities.live_object(id)).is_null()


func test_target_button_spawns_its_three_authored_targets() -> void:
	await _open(false)
	var button := STONE.get_base_dir() + "/KSI_console_spawn/GenericButton"
	var body := _level_root.get_node(button) as Node3D
	await _near(_client, body, Vector3(0, 0.1, 0.55))
	_use(_client, button + "/BasicInteraction")
	assert_str(_replies.back().get("reason", "")).is_empty()
	for i in 3:
		var id := "runtime:%d" % (i + 1)
		var target := _client.player_world.world.entities.live_object(id)
		assert_object(target).is_not_null()
		if target:
			assert_bool(target.has_node("QuestUpdater")).is_true()


func test_only_zone_output_becomes_a_loose_round() -> void:
	await _open(false)
	var scene: PackedScene = (
		_level_root.get_node(MACHINE + "Spawnzone_VendingMachine2").object_to_spawn
	)
	var flight := scene.instantiate() as CogitoProjectile
	flight.position = Vector3.UP * 20
	_level_root.add_child(flight)
	assert_bool(flight.lifespan.is_stopped()).is_false()
	assert_str(_server.player_world.world.entities.id_for(flight)).is_empty()
