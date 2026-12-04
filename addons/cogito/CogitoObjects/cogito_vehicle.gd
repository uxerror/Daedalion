@icon("res://addons/cogito/Assets/Graphics/Editor/Icon_CogitoVehicle.svg")
class_name CogitoVehicle

extends CogitoSittable

signal vehicle_moved

const Drive := preload("../Networking/net_vehicle_drive.gd")

#region Variables
@export var move_speed: float = 5
@export var rotation_speed: float = 0.5
@export var momentum_damping: float = 0.95
@export var vehicle_node: Node

var velocity: Vector3 = Vector3.ZERO
var rotation_momentum: float = 0.0
var acceleration: Vector3 = Vector3.ZERO

#endregion


func _ready():
	super._ready()
	physics_sittable = true


func _physics_process(delta):
	if has_meta(&"cogito_net_world"):
		return
	if player_node and player_node.is_sitting and player_node.current_seat == self:
		handle_input(delta)
		apply_momentum(delta)
		if vehicle_node:
			_move_vehicle(vehicle_node, delta)
		vehicle_moved.emit()


func drive_target() -> Node3D:
	return vehicle_node as Node3D if vehicle_node else self


func drive_state(target: Node3D) -> Drive:
	var state := Drive.new()
	state.pose = target.global_transform
	state.velocity = velocity
	state.turn = rotation_momentum
	state.acceleration = acceleration
	return state


func handle_input(delta):
	var held: int
	if player_node is CogitoPlayerAdvanced:
		held = player_node.current_command.held
	elif player_node.is_local_presentation:
		var layout := LegacyActorInput.layout()
		held = ActorCommandSampler.sample_buttons(layout, layout.action_context_masks[&"actor"])
	var axes := Vector2.ZERO
	if held & (1 << LegacyActorInput.wire(&"movement_forward")):
		axes.y = -1
	elif held & (1 << LegacyActorInput.wire(&"movement_backward")):
		axes.y = 1
	if held & (1 << LegacyActorInput.wire(&"movement_left")):
		axes.x = -1
	elif held & (1 << LegacyActorInput.wire(&"movement_right")):
		axes.x = 1
	var state := drive_state(drive_target())
	state.steer(axes, move_speed, rotation_speed, delta)
	if vehicle_node:
		acceleration = state.acceleration
	rotation_momentum = state.turn


func apply_momentum(_delta):
	var state := drive_state(drive_target())
	state.damp(momentum_damping)
	velocity = state.velocity
	rotation_momentum = state.turn
	acceleration = state.acceleration


func _move_vehicle(target: Node3D, delta: float) -> void:
	var state := drive_state(target)
	state.move(delta, parent_basis(target))
	target.global_transform = state.pose


static func parent_basis(target: Node3D) -> Basis:
	var parent := target.get_parent_node_3d()
	return parent.global_basis if parent and not target.top_level else Basis.IDENTITY


func step_drive(state: Drive, command: ActorCommand, delta: float) -> void:
	var axes := command.move if command.has_control else Vector2.ZERO
	state.steer(axes, move_speed, rotation_speed, delta)
	state.damp(momentum_damping)
	state.move(delta, parent_basis(drive_target()))


func _drive_command(delta: float) -> void:
	var target := drive_target()
	var state := drive_state(target)
	step_drive(state, player_node.current_command, delta)
	target.global_transform = state.pose
	velocity = state.velocity
	rotation_momentum = state.turn
	vehicle_moved.emit()
