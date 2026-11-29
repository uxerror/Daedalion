extends Node3D
## Run with --fixed-fps 30, 60 and 144. Sample after the frame's presentation callbacks.

signal rendered(delta: float)

const Lobby := preload("res://addons/cogito/DemoScenes/COGITO_3_Lobby.tscn")
const Player := preload("res://addons/cogito/PackedScenes/cogito_player_advanced.tscn")

var _door: CogitoDoor
var _actor: CogitoPlayerAdvanced


func _ready() -> void:
	process_priority = 100
	_run.call_deferred()


func _process(delta: float) -> void:
	rendered.emit(delta)


func _run() -> void:
	var level := Lobby.instantiate()
	_door = level.get_node("Platform")
	level.remove_child(_door)
	level.free()
	_actor = Player.instantiate()
	_actor.position = _door.position + Vector3(1, 0.3, -1)
	add_child(_actor)
	add_child(_door)
	for tick in 90:
		await get_tree().physics_frame
	var passed := _actor.is_on_floor()
	for direction: int in [1, -1]:
		var valid := await _ride(direction)
		passed = passed and valid
	var restored := await _restore_mid_travel()
	get_tree().quit(0 if passed and restored else 1)


func _restore_mid_travel() -> bool:
	_door.open_door(null)
	for tick in 40:
		await get_tree().physics_frame
	var saved: Dictionary = _door.save()
	var between := float(saved.pos_y) > 0.0 and float(saved.pos_y) < _door.open_position.y
	_door.close_door(null)
	_door.is_open = saved.is_open
	_door.set_state()
	for tick in 190:
		await get_tree().physics_frame
	return between and _door.is_open and _door.position.is_equal_approx(_door.open_position)


func _heights() -> Vector2:
	var mesh := _door.get_node("floorFull(Clone)") as Node3D
	# In the original idle-tween implementation the mesh inherits the body.
	# The segment presenter submits its shown transform to the RenderingServer.
	var motion: Variant = _door.get(&"solo_slide")
	var shown: float = motion.shown.origin.y if motion else mesh.global_position.y
	return Vector2(shown, _actor.camera.global_position.y)


func _ride(direction: int) -> bool:
	var dt: float = await rendered
	var start := _heights()
	var previous := start
	var peak := Vector2.ZERO
	var minimum := Vector2.ZERO
	var offset_error := 0.0
	var steady := _door.open_position.distance_to(_door.closed_position) / _door.door_speed
	var duration := 0.0
	var destination := _door.open_position if direction > 0 else _door.closed_position
	if direction > 0:
		_door.open_door(null)
	else:
		_door.close_door(null)
	for frame in ceili((_door.door_speed + 0.5) / dt):
		await rendered
		var heights := _heights()
		var step := direction * (heights - previous) / (steady * dt)
		peak = peak.max(step)
		minimum = minimum.min(step)
		offset_error = maxf(offset_error, absf((heights.y - heights.x) - (start.y - start.x)))
		if duration == 0 and is_equal_approx(heights.x, destination.y):
			duration = (frame + 1) * dt
		previous = heights
	print(
		(
			"SOLO LIFT fps=%d dir=%d peak=%s min=%s eye_error=%.6f time=%.6f"
			% [roundi(1.0 / dt), direction, peak, minimum, offset_error, duration]
		)
	)
	return (
		peak.x <= 1.15
		and peak.y <= 1.15
		and minimum.x >= -0.001
		and minimum.y >= -0.001
		and offset_error < 0.002
		and _door.position.is_equal_approx(destination)
		and absf(duration - _door.door_speed) <= dt + 0.00001
	)
