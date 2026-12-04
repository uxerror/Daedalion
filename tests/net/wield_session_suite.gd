extends "memory_session_suite.gd"

const GRID := preload("res://addons/cogito/Networking/net_grid.gd")

const Phase := preload("res://addons/cogito/Networking/net_wield_phase.gd")
const LaserRay := preload("res://addons/cogito/PackedScenes/laser_ray.gd")

var _server: Facade
var _owner: Facade
var _other: Facade
var _actor: CogitoPlayerAdvanced
var _sequence := 1000

var _previous: Node
var _level_root: Node3D


func before_test() -> void:
	_previous = get_tree().current_scene
	_level_root = preload("process_arena.tscn").instantiate()
	get_tree().root.add_child(_level_root)
	get_tree().current_scene = _level_root


func after_test() -> void:
	super.after_test()
	get_tree().current_scene = _previous
	_level_root.free()


func _open(listen := false, overrides := {}) -> void:
	_server = _branch(1, _level_root)
	var config := {"save_dir": create_temp_dir("wield-%d" % Time.get_ticks_usec())}
	config.merge(overrides, true)
	assert_int(_server.host(config) if listen else _server.start_server(config)).is_equal(OK)
	var start := Transform3D(Basis.IDENTITY, Vector3(5.3, 0.1, -12.6))
	_server.player_world.bind_level(_level_root, start, "arena")
	_owner = _observer(2)
	_other = _observer(3)
	_actor = _server.player_world.avatar_for(_owner.local_player_id()).actor
	_actor.position = Vector3(-24, 0.1, -3)
	_actor.inventory_data.inventory_slots.fill(null)


func _grant(asset: String, count := 1) -> InventorySlotPD:
	var origin := InventorySlotPD.new()
	origin.inventory_item = load("res://addons/cogito/InventoryPD/Items/Cogito_%s.tres" % asset)
	assert_int(GRID.insert(_actor.inventory_data, origin, count, false)).is_equal(count)
	_server.player_world.inventory.flush_actor(_actor)
	_pump()
	return _actor.inventory_data.find_slots(origin.inventory_item.name)[0]


func _equip(slot: InventorySlotPD, wrong := false) -> void:
	_server.player_world.inventory.flush_actor(_actor)
	_pump()
	var api := _owner.player_world.inventory
	var replica := api.local.data.inventory_slots[slot.origin_index]
	var id := api.local.id_of(replica)
	var request := api.make_request("use", [slot.origin_index, id + int(wrong)])
	api.dispatch(request)
	api.dispatch(request)
	_pump()


func _tick(edge: int, delta := 1.0 / 60, held := 0, stale := false) -> void:
	var wield := _server.player_world.avatar_for(_owner.local_player_id()).wield
	var command := ActorCommand.new()
	_sequence += 1
	command.sequence = _sequence
	command.wield_generation = wield.generation - int(stale)
	command.held = held
	command.fire_intent = (
		edge == LegacyActorInput.wire(&"input_primary")
		or command.is_held(LegacyActorInput.wire(&"input_primary"))
	)
	if edge >= 0:
		command.add_edge(edge)
	_actor.current_command = command
	wield.tick(delta)
	_pump()


func _rays(branch: Facade) -> Array[Node]:
	var level := branch.player_world.active_level()
	return level.find_children("*", "", true, false).filter(
		func(node: Node) -> bool: return node.get_script() == LaserRay
	)
