extends GdUnitTestSuite

const GripRoom := preload("grip_room.tscn")
const Player := preload("res://addons/cogito/PackedScenes/cogito_player_advanced.tscn")
const Bodies := preload("res://addons/cogito/Networking/net_bodies.gd")
const Samples := preload("measure_samples.gd")

var _level: Node3D
var _previous_scene: Node


func before_test() -> void:
	_previous_scene = get_tree().current_scene
	_level = GripRoom.instantiate()
	get_tree().root.add_child(_level)
	get_tree().current_scene = _level


func after_test() -> void:
	get_tree().current_scene = _previous_scene
	_level.free()


func test_displayed_body_at_and_one_metre_from_grip_destination() -> void:
	_level.transform = Transform3D(Basis(Vector3.UP, 0.45), Vector3(3, 0, -2))
	var actor := Player.instantiate() as CogitoPlayerAdvanced
	_level.add_child(actor)
	var body := _level.get_node("Crate") as RigidBody3D
	var held := body.get_node("CarryableComponent") as CogitoCarryableComponent
	var handler := actor.player_interaction_component.carrying
	held.carry_distance_offset = 0.35
	handler.start_carrying(held)
	var destination := handler.get_carryable_destination_point(held.carry_distance_offset)
	var stream := Bodies.new()
	_level.add_child(stream)
	stream._bodies["crate"] = body
	# Cross the collider and submitted poses to detect accidental substitution in either channel.
	stream._visuals["crate"] = [body.get_node("MeshInstance3D2")]
	var pose := body.global_transform
	pose.origin = destination
	body.global_position = destination + Vector3.RIGHT
	var body_displaced := Samples.grip_sample(handler, body.global_transform)
	assert_float(body_displaced[2]).is_between(99.5, 100.5)
	stream._present_rigid("crate", pose)
	var at_hand := Samples.display_sample(handler, stream, "crate")
	assert_float(at_hand[2]).is_between(0.0, 0.5)
	pose.origin += Vector3.RIGHT
	body.global_position = destination
	var body_at_hand := Samples.grip_sample(handler, body.global_transform)
	assert_float(body_at_hand[2]).is_between(0.0, 0.5)
	stream._present_rigid("crate", pose)
	var displaced := Samples.display_sample(handler, stream, "crate")
	assert_float(displaced[2]).is_between(99.5, 100.5)
	print(
		"Grip at hand / displaced (cm), body ",
		[body_at_hand[2], body_displaced[2]],
		" display ",
		[at_hand[2], displaced[2]]
	)
