class_name GroundAuthorityFixture
extends "res://tests/net/memory_session_suite.gd"

const MODE := MotorState.Mode

const SWITCH := "COGITO_AUTHORITY_MOVEMENT"
const Shadow := preload("res://tests/net/owner_checkpoint_trace.gd")
const CustomPlayer := preload("res://tests/net/custom_movement_player.tscn")
const Seat := preload("res://addons/cogito/DemoScenes/DemoPrefabs/cogito_sittable.tscn")

var _old_switch: String
var _previous: Node
var _room: Node3D
var _server: Facade
var _owner: Facade
var _actor: CogitoPlayerAdvanced
var _driver := Driver.new()


class Driver:
	extends ActorCommandSource
	var axes := Vector2.ZERO
	var pitch := 0.0
	var held := 0

	func sample(node: Node, sequence: int) -> ActorCommand:
		var cmd := super.sample(node, sequence)
		cmd.move = axes
		cmd.pitch = pitch
		cmd.held = held
		cmd.toggle_crouch = false
		return cmd


func before_test() -> void:
	_old_switch = OS.get_environment(SWITCH)
	OS.set_environment(SWITCH, "1")
	_previous = get_tree().current_scene
	_room = load("res://tests/player/golden_level.tscn").instantiate()
	get_tree().root.add_child(_room)
	get_tree().current_scene = _room
	_driver = Driver.new()


func after_test() -> void:
	super.after_test()
	get_tree().current_scene = _previous
	_room.free()
	OS.set_environment(SWITCH, _old_switch)


func _stage(listen := true) -> void:
	_server = _branch(1, _room)
	var folder := create_temp_dir("authority-%s" % Time.get_ticks_usec())
	var config := {"save_dir": folder, "respawn_delay": 0.0}
	if listen:
		assert_int(_server.host(config)).is_equal(OK)
	else:
		assert_int(_server.start_server(config)).is_equal(OK)
	_server.player_world.bind_level(_room, Transform3D(Basis.IDENTITY, Vector3.UP), "arena")
	if listen:
		_actor = _server.player_world.local_actor
	else:
		_owner = _branch(2)
		assert_int(_owner.join("memory", 1839)).is_equal(OK)
		_level(_owner)
		_pump()
		_actor = _server.player_world.avatar_for(_owner.local_player_id()).actor
	_actor.input_source = _driver
	await _ticks(30)
	assert_bool(_actor.movement_grounded()).is_true()


func _one_move(kernel: bool) -> Vector3:
	var start := _actor.position
	var count := _actor.authority_solve_count
	var solves := _actor.authority_movement.solves
	await _ticks(1)
	assert_int(_actor.authority_solve_count - count).is_equal(1)
	assert_int(_actor.authority_movement.solves - solves).is_equal(int(kernel))
	var displacement := _actor.position - start
	if not kernel:
		assert_vector(displacement).is_equal_approx(
			_actor.get_position_delta(), Vector3.ONE * 0.0001
		)
	return displacement


func _add_roof(at: Vector3, size: Vector3) -> void:
	var hull := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	hull.shape = box
	hull.position = at
	_room.get_node("Obstacles").add_child(hull)


func _reset_branches() -> void:
	super.after_test()
