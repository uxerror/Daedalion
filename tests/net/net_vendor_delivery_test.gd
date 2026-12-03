extends "memory_session_suite.gd"

const Stock := preload("res://addons/cogito/Networking/net_stock.gd")
const Grid := preload("res://addons/cogito/Networking/net_grid.gd")
const DispenseSound := preload("res://addons/cogito/Assets/Audio/vending_machine_sfx.ogg")
const BUTTON := "Vendor/GenericButton/BasicInteraction"
const POTION := "res://addons/cogito/PackedScenes/Pickups/pickup_health_potion.tscn"

var _previous: Node
var _level_root: Node3D
var _dir: String
var _server: Facade
var _sounds: Dictionary
var _poses: Dictionary


func before_test() -> void:
	_previous = get_tree().current_scene
	_dir = create_temp_dir("vendor-%d" % Time.get_ticks_usec())
	get_tree().node_added.connect(_observe)
	_mount()


func _mount() -> void:
	_level_root = preload("process_arena.tscn").instantiate()
	get_tree().root.add_child(_level_root)
	get_tree().current_scene = _level_root


func _observe(node: Node) -> void:
	if node is AudioStreamPlayer3D and node.stream == DispenseSound:
		var room := node.get_parent().get_instance_id()
		_sounds[room] = int(_sounds.get(room, 0)) + 1
	elif node is Node3D and node.scene_file_path == POTION:
		_poses.get_or_add(node.get_parent().get_instance_id(), []).append(node.global_transform)


func after_test() -> void:
	get_tree().node_added.disconnect(_observe)
	_close()
	_sounds.clear()
	_poses.clear()


func _close() -> void:
	super.after_test()
	get_tree().current_scene = _previous
	_level_root.free()


func _open(listen: bool) -> void:
	_server = _branch(1, _level_root)
	var config := {"save_dir": _dir}
	assert_int(_server.host(config) if listen else _server.start_server(config)).is_equal(OK)
	_server.player_world.bind_level(_level_root, Transform3D(Basis.IDENTITY, Vector3.UP), "arena")


func _near(who: Facade, pos: Vector3) -> void:
	var actor := _server.player_world.avatar_for(who.local_player_id()).actor
	actor.global_position = pos
	actor.velocity = Vector3.ZERO
	_server.player_world.mark_teleport(who.local_player_id())
	await _ticks(3)
	await _owner_revision(_server, who)


func _buy(buyer: Facade) -> void:
	var actor := _server.player_world.avatar_for(buyer.local_player_id()).actor
	var wallet: CogitoCurrency = actor.player_currencies.credits
	wallet.value_current = 20
	await _near(buyer, _level_root.get_node("Vendor").to_global(Vector3(0.4, 0.1, 1.5)))
	var hints: Array[Array] = []
	buyer.local_player().player_interaction_component.hint_prompt.connect(
		func(icon: Texture2D, msg: String): hints.append([icon, msg])
	)
	var root := buyer.player_world.active_level()
	var api := buyer.player_world.interactions
	var request := api.make_request(root.get_node(BUTTON), &"interact")
	api.dispatch(request)
	_pump()
	api.dispatch(request)
	_pump()
	assert_array(hints).contains(
		[[wallet.currency_icon, root.get_node("Vendor").purchased_hint_text]]
	)
	assert_float(wallet.value_current).is_equal(15.0)
	assert_int(_level_root.get_node("Vendor").amount_remaining).is_equal(2)
	assert_int(actor.inventory_data.find_slots("Health Potion").size()).is_zero()
	assert_array(buyer.local_player().inventory_data.find_slots("Health Potion")).is_empty()


func test_purchase_dispenses_one_shared_pickup(
	listen: bool, host_buys: bool, _test_parameters := [[false, false], [true, false], [true, true]]
) -> void:
	_open(listen)
	var client := _observer(2)
	var buyer := _server if host_buys else client
	var other := client if host_buys else (_server if listen else _observer(3))
	var vendor: Node = _level_root.get_node("Vendor")
	await _buy(buyer)
	var world := client.player_world.world
	var machine := client.player_world.active_level().get_node("Vendor")
	var address: String = world.entities.id_for(machine)
	var replay := [address, world.revisions[address], machine.net_state(), &"dispense"]
	world._delta("arena", world.entities.epoch, replay)
	await get_tree().create_timer(vendor.spawn_delay * 0.5).timeout
	assert_bool(vendor.is_dispensing).is_true()
	assert_dict(_poses).is_empty()
	await get_tree().create_timer(vendor.spawn_delay * 0.6).timeout
	_pump()
	var expected := Transform3D(
		Basis.from_euler(vendor.spawn_rotation), vendor.spawn_point.global_position
	)
	for peer in _branches:
		var room := peer.player_world.active_level()
		var seen: Array = _poses.get(room.get_instance_id(), [])
		assert_int(seen.size()).is_equal(1)
		if not seen.is_empty():
			assert_bool(expected.is_equal_approx(seen[0])).is_true()
		assert_int(room.get_node("Vendor").amount_remaining).is_equal(2)
		var sounds := int(_sounds.get(room.get_instance_id(), 0))
		assert_int(sounds).is_equal(0 if peer == _server and not listen else 1)
	assert_bool(vendor.is_dispensing).is_false()
	var late := _observer(4)
	var id := "runtime:1"
	var drop := _server.player_world.world.entities.live_object(id) as Node3D
	var joined := late.player_world.world.entities.live_object(id) as Node3D
	assert_object(joined).is_not_null()
	if not drop or not joined:
		return
	assert_bool(drop.global_transform.is_equal_approx(joined.global_transform)).is_true()
	assert_int(late.player_world.active_level().get_node("Vendor").amount_remaining).is_equal(2)
	assert_int(_sounds.get(late.player_world.active_level().get_instance_id(), 0)).is_zero()
	await _near(buyer, Vector3(32, 0.1, 1.5))
	await get_tree().create_timer(1.0).timeout
	var spot: Vector3 = drop.global_position + vendor.global_basis.z * 1.2
	spot.y = 0.8
	await _near(other, spot)
	var replica := other.player_world.world.entities.live_object(id)
	other.player_world.interactions.submit(replica.get_node("ExtendedPickupInteraction"), &"press")
	_pump()
	assert_array(buyer.local_player().inventory_data.find_slots("Health Potion")).is_empty()
	assert_int(other.local_player().inventory_data.find_slots("Health Potion").size()).is_equal(1)
	for peer in _branches:
		assert_object(peer.player_world.world.entities.live_object(id)).is_null()


func test_pending_purchase_survives_two_restarts(
	listen: bool, _test_parameters := [[false], [true]]
) -> void:
	_open(listen)
	await _buy(_server if listen else _observer(2))
	assert_int(_server.save_world()).is_equal(OK)
	for pending: bool in [true, false]:
		_close()
		_mount()
		_open(listen)
		var replica := _observer(2)
		var vendor: Node = _level_root.get_node("Vendor")
		if pending:
			vendor.set_state()
		var buyer := _server if listen else replica
		var wallet: CogitoCurrency = buyer.local_player().player_currencies.credits
		assert_float(wallet.value_current).is_equal(15.0)
		assert_array(buyer.local_player().inventory_data.find_slots("Health Potion")).is_empty()
		assert_bool(vendor.is_dispensing).is_equal(pending)
		assert_int(vendor.amount_remaining).is_equal(2)
		assert_int(_poses.get(_level_root.get_instance_id(), []).size()).is_equal(int(not pending))
		await get_tree().create_timer(vendor.spawn_delay + 0.1).timeout
		_pump()
		for peer in [_server, replica]:
			var room_id: int = peer.player_world.active_level().get_instance_id()
			assert_int(_poses.get(room_id, []).size()).is_equal(1)
			assert_int(_sounds.get(room_id, 0)).is_zero()
			assert_object(peer.player_world.world.entities.live_object("runtime:1")).is_not_null()
		assert_bool(vendor.is_dispensing).is_false()
		assert_int(_server.save_world()).is_equal(OK)


func test_vendor_rejections_and_sale() -> void:
	_open(false)
	var client := _observer(2)
	var actor := _server.player_world.avatar_for(client.local_player_id()).actor
	var vendor: Node = _level_root.get_node("Vendor")
	var wallet: CogitoCurrency = actor.player_currencies.credits
	var results: Array[Dictionary] = []
	client.player_world.interactions.result_received.connect(results.append)
	await _near(client, _level_root.get_node("Vendor").to_global(Vector3(0.4, 0.1, 1.5)))
	wallet.value_current = 0
	_use(client, BUTTON)
	assert_str(results.back().reason).is_equal("Insufficient funds")
	wallet.value_current = 20
	wallet.is_locked = true
	_use(client, BUTTON)
	assert_str(results.back().reason).is_equal("Vendor unavailable")
	wallet.is_locked = false
	vendor.amount_remaining = 0
	_use(client, BUTTON)
	assert_str(results.back().reason).is_equal("Sold out")
	_use(client, BUTTON, &"sell")
	assert_str(results.back().reason).is_equal("Cannot sell item")
	var sold: Array[Node] = []
	vendor.currency_check.transaction_success.connect(func(who: Node): sold.append(who))
	var stack := Stock.pickup_template(vendor.object_to_spawn)
	Grid.insert(actor.inventory_data, stack, 1, false)
	_use(client, BUTTON, &"sell")
	assert_array(sold).contains_exactly([actor])
	assert_int(client.player_world.active_level().get_node("Vendor").amount_remaining).is_equal(1)
	assert_float(wallet.value_current).is_equal(25.0)
	assert_array(client.local_player().inventory_data.find_slots("Health Potion")).is_empty()
	assert_bool(vendor.is_dispensing).is_false()
	assert_dict(_sounds).is_empty()
	assert_dict(_poses).is_empty()


func test_two_windows_request_same_dispenser_revision_once(
	vending: bool, _test_parameters := [[false], [true]]
) -> void:
	var address := BUTTON
	var point: Vector3 = _level_root.get_node("Vendor").to_global(Vector3(0.4, 0.1, 1.5))
	var vendor := _level_root.get_node("Vendor")
	if vending:
		vendor.amount_remaining = 1
	else:
		address = "Button/Use"
		point = Vector3(7.3, 0.1, -12.1)
		var zone := preload("res://addons/cogito/Scripts/cogito_spawnzone.gd").new()
		zone.spawn_area = CollisionShape3D.new()
		zone.spawn_area.shape = BoxShape3D.new()
		zone.add_child(zone.spawn_area)
		zone.object_to_spawn = load(POTION)
		zone.position = Vector3(0, 2, 2)
		_level_root.get_node("Button").pressed.connect(zone._on_generic_button_pressed)
		_level_root.add_child(zone)
	_open(false)
	var clients := [_observer(2), _observer(3)]
	var results := []
	var requests := []
	for client: Facade in clients:
		var actor := _server.player_world.avatar_for(client.local_player_id()).actor
		actor.player_currencies.credits.value_current = 20
		await _near(client, point)
		var actions := client.player_world.interactions
		actions.result_received.connect(results.append)
		requests.append(
			actions.make_request(client.player_world.active_level().get_node(address), &"interact")
		)
	for index in clients.size():
		clients[index].player_world.interactions.dispatch(requests[index])
	_pump()
	assert_int(results.size()).is_equal(2)
	assert_int(results.filter(func(row): return row.ok).size()).is_equal(1)
	await get_tree().create_timer(vendor.spawn_delay + 0.1).timeout
	_pump()
	var total := 0.0
	for client: Facade in clients:
		total += client.local_player().player_currencies.credits.value_current
		assert_array(client.local_player().inventory_data.find_slots("Health Potion")).is_empty()
	for branch in _branches:
		var level := branch.player_world.active_level()
		assert_int(_poses.get(level.get_instance_id(), []).size()).is_equal(1)
		assert_object(branch.player_world.world.entities.live_object("runtime:1")).is_not_null()
		assert_object(branch.player_world.world.entities.live_object("runtime:2")).is_null()
	assert_float(total).is_equal(35.0 if vending else 40.0)
