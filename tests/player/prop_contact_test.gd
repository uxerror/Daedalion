extends GdUnitTestSuite

const Lab := preload("res://addons/cogito/DemoScenes/COGITO_4_Laboratory.tscn")
const Route := preload("prop_route.gd")
const GripRoute := preload("grip_route.gd")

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


func test_barrel_walk_clamps_the_carry_target_at_the_pre_movement_eye() -> void:
	var driver := GripRoute.new()
	driver.route = "flick"
	driver.body_path = ^"barrel2"
	driver.offline_level = _level
	driver.place_for_barrel(_actor, _level)
	_actor.player_attributes.strength.value_current = 6
	_actor.input_source = driver
	var barrel := _level.get_node(driver.body_path) as RigidBody3D
	var component := barrel.get_node("CarryableComponent") as CogitoCarryableComponent
	var ray := _actor.player_interaction_component.interaction_raycast
	var query := PhysicsRayQueryParameters3D.new()
	query.collision_mask = ray.collision_mask
	query.exclude = [_actor.get_rid(), barrel.get_rid()]

	# Finish the third flick, then compare the nine held walk commands with a ray
	# from the eye before that command moves the player.
	while driver.ticks < 162:
		driver.flick_mouse(_actor)
		await get_tree().physics_frame
	var max_error := 0.0
	for tick in 9:
		query.from = ray.global_position
		query.to = ray.to_global(ray.target_position)
		var hit := _actor.get_world_3d().direct_space_state.intersect_ray(query)
		assert_that(hit).is_not_empty()
		if hit.is_empty():
			return
		await get_tree().physics_frame
		assert_bool(component.is_being_carried).is_true()
		max_error = maxf(max_error, component.carry_position.distance_to(hit.position))
	assert_float(max_error).is_less(0.001)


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
