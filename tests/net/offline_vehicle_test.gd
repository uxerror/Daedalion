extends GdUnitTestSuite

const Chair := preload("res://addons/cogito/DemoScenes/DemoPrefabs/chair_desk.tscn")
const Player := preload("res://addons/cogito/PackedScenes/cogito_player_advanced.tscn")

var _previous_scene: Node
var _level: Node3D
var _chair: CogitoVehicle
var _actor: CogitoPlayerAdvanced


func before_test() -> void:
	_previous_scene = get_tree().current_scene
	_level = Node3D.new()
	get_tree().root.add_child(_level)
	get_tree().current_scene = _level
	_chair = Chair.instantiate()
	_level.add_child(_chair)
	_actor = Player.instantiate()
	_actor.is_local_presentation = false
	_level.add_child(_actor)
	_actor.current_seat = _chair
	_actor.is_sitting = true
	_chair.player_node = _actor


func after_test() -> void:
	get_tree().current_scene = _previous_scene
	_level.free()


func test_offline_drive_trace() -> void:
	var reference := Node3D.new()
	_level.add_child(reference)
	reference.global_transform = _chair.global_transform
	var speed := Vector3.ZERO
	var turn := 0.0
	var dt := 1.0 / 60
	for tick in 120:
		var forward := 1 if tick < 50 else (-1 if tick >= 90 else 0)
		var left := 1 if tick < 30 else (-1 if tick < 70 else 0)
		var held := 0
		if forward:
			held |= (
				1
				<< (
					LegacyActorInput.wire(&"movement_forward")
					if forward > 0
					else LegacyActorInput.wire(&"movement_backward")
				)
			)
		if left:
			held |= (
				1
				<< (
					LegacyActorInput.wire(&"movement_left")
					if left > 0
					else LegacyActorInput.wire(&"movement_right")
				)
			)
		_actor.current_command.held = held
		_chair._physics_process(dt)
		var force := reference.global_basis * Vector3(0, 0, forward)
		speed = (speed + force * _chair.move_speed * dt) * _chair.momentum_damping
		turn = (turn + left * _chair.rotation_speed) * _chair.momentum_damping
		reference.global_translate(speed * dt)
		reference.rotate_y(turn * dt)
		assert_that(_chair.global_transform).is_equal(reference.global_transform)
		assert_vector(_chair.velocity).is_equal(speed)
		assert_float(_chair.rotation_momentum).is_equal(turn)


func test_exit_candidates(
	layout: String, _test_parameters := [["marker"], ["wall"], ["boxed"], ["ring"], ["original"]]
) -> void:
	_chair.freeze = true
	_chair.is_occupied = true
	_chair.interact_cooldown_duration = 0
	_chair.disable_on_jump = false
	_chair.disable_on_crouch = false
	_chair.tween_duration = 0
	_chair.rotation_tween_duration = 0
	_actor.process_mode = Node.PROCESS_MODE_DISABLED
	_actor.original_position = Transform3D(Basis.IDENTITY, Vector3(-2, 1, 0))
	_actor.displacement_position = _chair.global_position - _actor.original_position.origin
	var marker := _chair.get_node("Leave Marker") as Node3D
	marker.position = Vector3(2, 1, 0)
	if layout == "original":
		# The authored placement wins over a present marker.
		_chair.placement_on_leave = CogitoSittable.PlacementOnLeave.ORIGINAL
	elif layout != "marker":
		_wall(marker.position, Vector3.ONE if layout != "boxed" else Vector3.ONE * 12)
	if layout == "ring":
		_wall(_actor.original_position.origin, Vector3.ONE)
	await get_tree().physics_frame
	await get_tree().physics_frame
	_actor.process_mode = Node.PROCESS_MODE_INHERIT
	_actor.set_physics_process(false)
	_actor.state_chart.process_mode = Node.PROCESS_MODE_DISABLED
	_chair.interact(_actor.player_interaction_component)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_bool(_chair.is_occupied).is_equal(layout == "boxed")
	assert_bool(_actor.is_sitting).is_equal(layout == "boxed")
	if layout == "marker":
		assert_vector(_actor.global_position).is_equal_approx(
			marker.global_position, Vector3.ONE * 0.001
		)
	elif layout in ["wall", "original"]:
		assert_vector(_actor.global_position).is_equal_approx(
			_actor.original_position.origin, Vector3.ONE * 0.001
		)
	elif layout == "ring":
		assert_float(_actor.position.distance_to(marker.position)).is_greater(0.8)
		assert_float(_actor.position.distance_to(_actor.original_position.origin)).is_greater(0.8)


func _wall(at: Vector3, size: Vector3) -> void:
	var wall := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	wall.add_child(shape)
	wall.position = at
	_level.add_child(wall)
