extends GdUnitTestSuite

const Lab := preload("res://addons/cogito/DemoScenes/COGITO_4_Laboratory.tscn")
const Route := preload("prop_route.gd")

var _level: Node3D
var _previous: Node
var _actor: CogitoPlayerAdvanced


func before_test() -> void:
	_previous = get_tree().current_scene
	_level = Lab.instantiate()
	get_tree().root.add_child(_level)
	get_tree().current_scene = _level
	_actor = _level.get_node("Player")


func after_test() -> void:
	get_tree().current_scene = _previous
	_level.free()


func test_laboratory_contacts(
	lane: String,
	_test_parameters := [
		["plate_walk"], ["plate_jump"], ["barrel_push"], ["barrel_graze"], ["barrel_sprint"]
	]
) -> void:
	for tick in 60:
		await get_tree().physics_frame
	var driver := Route.new()
	driver.route = lane
	_actor.global_position = Route.start(_level, lane)
	for tick in 15:
		await get_tree().physics_frame
	var start := _actor.global_position
	var previous := start
	var rise := 0.0
	var reversal := 0.0
	var lateral := 0.0
	var pressed := false
	var plate := _level.get_node("Cogito_Pressureplate") as CogitoPressureplate
	_actor.input_source = driver
	for tick in 90:
		await get_tree().physics_frame
		var point := _actor.global_position
		rise = maxf(rise, point.y - start.y)
		reversal = maxf(reversal, previous.z - point.z)
		lateral = maxf(lateral, absf(previous.x - point.x))
		pressed = pressed or plate.is_activated
		previous = point
	var progress := previous.z - start.z
	print(
		"SOLO CONTACT ", lane, " travel/rise/reverse/lateral=", [progress, rise, reversal, lateral]
	)
	assert_float(reversal).is_less(0.035)
	assert_float(lateral).is_less(0.055)
	if lane == "plate_walk":
		assert_float(progress).is_greater(1.6)
		assert_bool(pressed).is_true()
	elif lane == "plate_jump":
		assert_float(rise).is_greater(0.5)
	elif lane == "barrel_push":
		assert_float(progress).is_greater(0.85)
	else:
		assert_float(progress).is_greater(2)
