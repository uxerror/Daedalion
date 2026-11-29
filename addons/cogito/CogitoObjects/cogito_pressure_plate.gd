@icon("res://addons/cogito/Assets/Graphics/Editor/Icon_CogitoObject.svg")
class_name CogitoPressureplate
extends Node3D

## Authoritative change observed by the bound level's replication endpoint.
signal net_changed(event: StringName)
signal object_state_updated(interaction_text: String) #used to display correct interaction prompts
signal plate_activated()
signal plate_deactivated()
signal damage_received(damage_value:float)


## Sets this pressure plate as active (can be activated etc)
@export var is_usable : bool = true
## Toggle if switchable can be interacted with repeatedly or not.
@export var allows_repeated_interaction : bool = true
@export var audio_stream_player_3d: AudioStreamPlayer3D
## Sound that plays when weighed down.
@export var activation_sound : AudioStream

## Nodes that will have their interact function called when this switch is used.
@export var objects_call_interact : Array[NodePath]
@export var objects_call_delay : float = 0.0

@export_group("Plate settings")
@export var plate_node : Node3D
@export var unweighted_plate_position : Vector3
@export var weighted_down_plate_position : Vector3
@export var tween_time : float = .3

var is_activated : bool = false
var cogito_properties : CogitoProperties = null
var player_interaction_component : PlayerInteractionComponent
var _sensor: Area3D
var _occupants: Array[PhysicsBody3D] = []
var _was_frozen := false
var _rise_probe := PhysicsTestMotionParameters3D.new()
var _rise_paused := false
var _offline_priority := 0
var _was_freeze_mode: RigidBody3D.FreezeMode

@onready var base: StaticBody3D = $Base


func _ready():
	add_to_group("save_object_state")
	for surface in [base, plate_node]:
		if surface:
			surface.set_meta(&"cogito_walkable_box_top", true)
	if not audio_stream_player_3d:
		var players: Array[Node] = find_children("", "AudioStreamPlayer3D")
		if len(players) > 0: audio_stream_player_3d = players[0]
	
	if audio_stream_player_3d:
		audio_stream_player_3d.stream = activation_sound


func weigh_down():
	if is_inside_tree() and not multiplayer.is_server():
		return
	if audio_stream_player_3d: audio_stream_player_3d.play()
	
	is_activated = true
	if has_meta(&"cogito_net_world"):
		_start_stroke()
		net_changed.emit(&"down")
	plate_activated.emit()
	
	if !objects_call_interact:
		return
	var instigator := player_interaction_component
	var needs_actor := is_instance_valid(instigator)
	var online := has_meta(&"cogito_net_world")
	var world: Node = get_meta(&"cogito_net_world") if online else null
	for nodepath in objects_call_interact:
		await CogitoLevel.delay(self, objects_call_delay)
		if nodepath != null:
			var object = get_node(nodepath)
			if not online:
				object.interact(player_interaction_component)
			elif is_instance_valid(world) and (not needs_actor or is_instance_valid(instigator)):
				world.activate_link(object, instigator)


func _physics_process(_delta: float) -> void:
	if _sensor:
		_check_rising_stroke()
		return
	if is_inside_tree() and not multiplayer.is_server():
		return
	if !is_activated and (plate_node.position - weighted_down_plate_position).length() <= 0.03:
		weigh_down()
	if is_activated and (plate_node.position - weighted_down_plate_position).length() > 0.03:
		weight_lifted()


## Pause before the next upward sweep would intrude into an occupant outside the sensor.
func _check_rising_stroke() -> void:
	if is_activated or not plate_node.has_meta(&"cogito_motion"):
		return
	var motion: RefCounted = plate_node.get_meta(&"cogito_motion")
	var tick: int = motion.world.support_tick
	var current: Transform3D = motion.pose(tick)
	var remaining := unweighted_plate_position - current.origin
	if remaining.is_zero_approx():
		return
	var step: Vector3 = motion.world_pose(tick + 1).origin - motion.world_pose(tick).origin
	if _rise_paused:
		step = global_basis * remaining.limit_length(0.01)
	if step.is_zero_approx():
		return
	_rise_probe.from = motion.world_pose(tick)
	_rise_probe.motion = step
	var blocked := PhysicsServer3D.body_test_motion(plate_node.get_rid(), _rise_probe)
	if blocked != _rise_paused:
		_rise_paused = blocked
		if blocked:
			motion.transition(tick, current, 0)
		else:
			_start_stroke()
		net_changed.emit(&"phase")


func weight_lifted():
	if is_inside_tree() and not multiplayer.is_server():
		return
	is_activated = false
	if has_meta(&"cogito_net_world"):
		_start_stroke()
		net_changed.emit(&"up")
	plate_deactivated.emit()


func set_state():
	var target := weighted_down_plate_position if is_activated else unweighted_plate_position
	plate_node.position = target


func _start_stroke() -> void:
	_rise_paused = false
	if not plate_node.has_meta(&"cogito_motion"):
		set_state()
		return
	var motion: RefCounted = plate_node.get_meta(&"cogito_motion")
	var tick: int = motion.world.support_tick
	var end: Transform3D = motion.pose(tick)
	end.origin = weighted_down_plate_position if is_activated else unweighted_plate_position
	motion.transition(tick, end, tween_time * Engine.physics_ticks_per_second)


func save():
	var state_dict = {
		"node_path" : self.get_path(),
		"is_activated" : is_activated,
		"is_usable" : is_usable,
		"pos_x" : position.x,
		"pos_y" : position.y,
		"pos_z" : position.z,
		"rot_x" : rotation.x,
		"rot_y" : rotation.y,
		"rot_z" : rotation.z,
		
	}
	return state_dict


func _on_plate_body_exited(body: Node) -> void:
	if _sensor:
		return
	if is_inside_tree() and not multiplayer.is_server():
		return
	if body is CogitoObject:
		CogitoGlobals.debug_log(true,"cogito_pressure_plate.gd", str(body) + " has exited.")
		weight_lifted()
	if body is CogitoPlayer:
		plate_node.constant_force = Vector3(0, 0, 0)


func _on_plate_body_entered(body: Node) -> void:
	if _sensor:
		return
	if is_inside_tree() and not multiplayer.is_server():
		return
	CogitoGlobals.debug_log(true,"cogito_pressure_plate.gd","Detected " + body.name)
	if body is CogitoPlayer:
		CogitoGlobals.debug_log(true,"cogito_pressure_plate.gd", "Player detected. applying force.")
		var plate := plate_node as RigidBody3D
		var gravity := float(ProjectSettings.get_setting("physics/3d/default_gravity"))
		# Overcome the upward return force of the slider when a player loads it.
		plate.constant_force = Vector3.DOWN * plate.mass * gravity * (1.0 + absf(plate.gravity_scale))


## Use an overlap above the moving plate to count simultaneous authoritative occupants.
func net_bind_authority() -> void:
	net_bind_replica()
	_offline_priority = process_physics_priority
	process_physics_priority = -101
	_rise_probe.exclude_bodies = [base.get_rid()]
	_rise_probe.margin = 0.0001
	set_physics_process(true)
	_sensor = Area3D.new()
	_sensor.collision_layer = 0
	_sensor.collision_mask = 0xffffffff
	for source in plate_node.find_children("*", "CollisionShape3D", true, false):
		var shape := source as CollisionShape3D
		var copy := CollisionShape3D.new()
		copy.shape = shape.shape
		copy.transform = global_transform.affine_inverse() * shape.global_transform
		copy.position += unweighted_plate_position - plate_node.position
		copy.position.y += 0.10
		_sensor.add_child(copy)
	_sensor.body_entered.connect(_net_enter)
	_sensor.body_exited.connect(_net_exit)
	add_child(_sensor)


func _net_enter(body: Node3D) -> void:
	if not is_usable or not body is PhysicsBody3D or is_ancestor_of(body):
		return
	# Offline only players (explicit force) and physics weights press the plate. A walking NPC
	# and its bone hitboxes never do, so an investigating NPC must not hold a lamp on.
	if (body is CharacterBody3D and not body is CogitoPlayer) or body.owner is CogitoNPC:
		return
	_occupants.append(body)
	if not is_activated:
		player_interaction_component = null
		if body is CogitoPlayer:
			player_interaction_component = body.player_interaction_component
		weigh_down()


func _net_exit(body: Node3D) -> void:
	_occupants.erase(body)
	if _occupants.is_empty() and is_activated and allows_repeated_interaction:
		weight_lifted()


## Restore the original offline solver when ending a session in a running scene.
func net_unbind() -> void:
	if _sensor:
		process_physics_priority = _offline_priority
		_sensor.queue_free()
		_sensor = null
	_occupants.clear()
	set_state()
	set_physics_process(true)
	if plate_node is RigidBody3D:
		plate_node.freeze_mode = _was_freeze_mode
		plate_node.freeze = _was_frozen


## Disable the replica sensor including its independently simulated rigid body.
func net_bind_replica() -> void:
	set_physics_process(false)
	if plate_node is RigidBody3D:
		_was_frozen = plate_node.freeze
		_was_freeze_mode = plate_node.freeze_mode
		plate_node.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		plate_node.freeze = true
		set_state()


## State of the authoritative plate sensor.
func net_state() -> Dictionary:
	var state := {"pressed": is_activated}
	if plate_node.has_meta(&"cogito_motion"):
		state.segment = plate_node.get_meta(&"cogito_motion").latest()
	return state


## Position the plate without activating its targets.
func apply_net_state(state: Dictionary, silent: bool) -> void:
	is_activated = state.pressed
	if state.has("segment") and plate_node.has_meta(&"cogito_motion"):
		var motion: RefCounted = plate_node.get_meta(&"cogito_motion")
		motion.world._install_motion(motion, state, silent)
	else:
		set_state()
		if plate_node.has_meta(&"cogito_motion"):
			plate_node.get_meta(&"cogito_motion").hold()


## Only the downstroke has a configured sound.
func present_net_event(event: StringName) -> void:
	if event == &"down" and audio_stream_player_3d:
		audio_stream_player_3d.play()
