extends Node
## The same holder commands and physical crate as the dedicated fixture, at 60 Hz in solo.

const GripRoom := preload("res://tests/net/grip_room.tscn")
const PickupRoom := preload("res://tests/net/pickup_room.tscn")
const FlickRoom := preload("res://tests/net/flick_room.tscn")
const BatteryRoom := preload("res://tests/net/throw_battery_room.tscn")
const Player := preload("res://addons/cogito/PackedScenes/cogito_player_advanced.tscn")
const Route := preload("grip_route.gd")
const Samples := preload("res://tests/net/measure_samples.gd")

var _driver := Route.new()
var _actor: CogitoPlayerAdvanced
var _component: CogitoCarryableComponent
var _grip := []
var _flick := []
var _release := []
var _release_mesh: GeometryInstance3D
var _mesh_to_body := Transform3D.IDENTITY
var _throws := 0
var _ticks := 420


func _ready() -> void:
	process_priority = 2147483647
	process_physics_priority = 2147483647
	_setup.call_deferred()


func _setup() -> void:
	var args := OS.get_cmdline_user_args()
	_driver.route = args[0] if args.size() else "carry"
	var scene := GripRoom
	if _driver.route in Route.PICKUPS:
		scene = PickupRoom
		_driver.body_path = Route.PICKUPS[_driver.route]
	elif _driver.route.begins_with("flick") or _driver.route == "throw_barrel":
		scene = FlickRoom
	elif _driver.route == "throw_battery":
		scene = BatteryRoom
	if args.size() > 2:
		_driver.body_path = NodePath(args[2])
		scene = load("res://addons/cogito/DemoScenes/COGITO_4_Laboratory.tscn")
	var level := scene.instantiate() as Node3D
	if _driver.route == "pickup_bar":
		level.get_node("Player").position.z = 6
	if args.size() > 2:
		_driver.place_for_barrel(level.get_node("Player"), level)
	get_tree().root.add_child(level)
	get_tree().current_scene = level
	if level.get_node("Player") is CogitoPlayerAdvanced:
		_actor = level.get_node("Player")
	else:
		_actor = Player.instantiate()
		_actor.position = Vector3(0, 0.801, 0)
		level.add_child(_actor)
	_actor.player_attributes.strength.value_current = 6
	_component = level.get_node(_driver.body_path).get_node("CarryableComponent")
	if _driver.route in Route.RELEASE_ROUTES or _driver.route in Route.PICKUPS:
		var prop := _component.get_parent() as RigidBody3D
		_release_mesh = prop.find_children("*", "MeshInstance3D", true, false)[0]
		_mesh_to_body = _release_mesh.global_transform.affine_inverse() * prop.global_transform
	_component.thrown.connect(func(_impulse): _throws += 1)
	_driver.offline_level = level
	if args.size() > 1:
		_ticks = int(args[1])
	_driver.configure_throw(_actor)
	_actor.input_source = _driver


func _physics_process(_dt: float) -> void:
	if _actor:
		_driver.flick_mouse(_actor)


func _process(_delta: float) -> void:
	if _driver.ticks == 0:
		return
	var handler := _actor.player_interaction_component.carrying
	var held: bool = handler.carried_object == _component and _component.is_being_carried
	var seq := _actor.last_consumed_sequence
	var tick := seq - _driver.first_sequence
	var expected := tick >= 25 and (_driver.route == "shield" or tick < 300)
	if _driver.route == "flick_gui" or _driver.route in Route.PICKUPS:
		_driver.replay_gui_frame(_actor)
		var prop := _component.get_parent() as RigidBody3D
		var pose := prop.global_transform
		if _driver.route in Route.PICKUPS:
			pose = _release_mesh.get_global_transform_interpolated() * _mesh_to_body
		_flick.append(Samples.flick_sample(_actor, pose, int(held), null))
		if tick < _grip.size():
			return
	if (held != expected and _driver.route in ["carry", "shield"]) or tick != _grip.size():
		printerr("Unexpected solo carry state or frame at command ", tick, ", held=", held)
		get_tree().quit(1)
		return
	var row := [tick / 60.0, seq, int(held)]
	if held:
		var body: RigidBody3D = _component.get_parent()
		row.append_array(Samples.grip_sample(handler, body.global_transform))
	if _driver.route == "flick":
		var prop := _component.get_parent() as RigidBody3D
		var target: Variant
		if held:
			target = _component.carry_position
		_flick.append(Samples.flick_sample(_actor, prop.global_transform, int(held), target))
	if _driver.route in Route.RELEASE_ROUTES:
		var prop := _component.get_parent() as RigidBody3D
		var shown := _release_mesh.get_global_transform_interpolated() * _mesh_to_body
		var sample := Samples.release_sample(
			_actor, prop.global_transform, int(held), prop.sleeping
		)
		sample.append([shown.origin.x, shown.origin.y, shown.origin.z])
		_release.append(sample)
	_grip.append(row)
	if _driver.ticks == _ticks:
		var data := {
			"grip": _grip,
			"release": _release,
			"turns": Route.FLICKS,
			"flick": _flick,
			"first_sequence": _driver.first_sequence,
			"phases": _driver.phases
		}
		print("OFFLINE GRIP ", JSON.stringify(data))
		get_tree().quit(int(_throws != int(_driver.route in Route.RELEASE_ROUTES)))
