extends Node
## The same holder commands and physical crate as the dedicated fixture, at 60 Hz in solo.

const GripRoom := preload("res://tests/net/grip_room.tscn")
const FlickRoom := preload("res://tests/net/flick_room.tscn")
const Player := preload("res://addons/cogito/PackedScenes/cogito_player_advanced.tscn")
const Route := preload("grip_route.gd")
const Samples := preload("res://tests/net/measure_samples.gd")

var _driver := Route.new()
var _actor: CogitoPlayerAdvanced
var _component: CogitoCarryableComponent
var _grip := []
var _flick := []
var _throws := 0
var _ticks := 420


func _ready() -> void:
	process_priority = 2147483647
	process_physics_priority = 2147483647
	_setup.call_deferred()


func _setup() -> void:
	var args := OS.get_cmdline_user_args()
	_driver.route = args[0] if args.size() else "carry"
	var scene := FlickRoom if _driver.route == "flick" else GripRoom
	if args.size() > 2:
		_driver.body_path = NodePath(args[2])
		scene = load("res://addons/cogito/DemoScenes/COGITO_4_Laboratory.tscn")
	var level := scene.instantiate() as Node3D
	if args.size() > 2:
		_driver.place_for_barrel(level.get_node("Player"), level)
	get_tree().root.add_child(level)
	get_tree().current_scene = level
	if _driver.route == "flick":
		_actor = level.get_node("Player")
	else:
		_actor = Player.instantiate()
		_actor.position = Vector3(0, 0.801, 0)
		level.add_child(_actor)
	_actor.player_attributes.strength.value_current = 6
	_component = level.get_node(_driver.body_path).get_node("CarryableComponent")
	_component.thrown.connect(func(_impulse): _throws += 1)
	_driver.offline_level = level
	if args.size() > 1:
		_ticks = int(args[1])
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
	if (held != expected and _driver.route != "flick") or tick != _grip.size():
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
	_grip.append(row)
	if _driver.ticks == _ticks:
		var data := {
			"grip": _grip,
			"turns": Route.FLICKS,
			"flick": _flick,
			"first_sequence": _driver.first_sequence,
			"phases": _driver.phases
		}
		print("OFFLINE GRIP ", JSON.stringify(data))
		get_tree().quit(int(_throws != int(_driver.route == "carry")))
