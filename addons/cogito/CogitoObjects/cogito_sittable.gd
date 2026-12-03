@icon("res://addons/cogito/Assets/Graphics/Editor/Icon_CogitoSittable.svg")
extends Node3D
class_name CogitoSittable

signal object_state_updated(interaction_text: String) #used to display correct interaction prompts
signal player_sit_down()
signal player_stand_up()
signal net_changed(event: StringName)

#region Variables
## Name that will displayed when interacting. Leave blank to hide
@export var display_name : String

enum PromptPositionMode{
	ORIGIN, ## at the objects origin point. Recommended for smaller objects.
	MARKER, ## at the position of an assigned Marker3D node. Will throw an error if no marker is assigned. Recommended for big objects/doors.
	AABB_CENTER, ## at the center of the calculated AABoundingBox. Works well but has a slight performance impact. 
}
## This sets where interaction prompt gets displayed on the object.
@export var prompt_pos_mode : PromptPositionMode = PromptPositionMode.ORIGIN
@export var prompt_marker : Marker3D

@export var is_sat_on_start: bool = false
##Is this Sittable static or a Physics object?
@export var physics_sittable: bool =  false
##Interaction text when Sat Down
@export var interaction_text_when_on : String = "SEAT_Stand_Up"
##Interction text when not Sat Down
@export var interaction_text_when_off : String = "SEAT_Sit"

@export_category("Sittable Behaviour")
##Area in which the Sitable can be interacted with
@export var sit_area_behaviour: SitAreaBehaviour = SitAreaBehaviour.MANUAL
##Where should player be placed on Sittable exit
@export var placement_on_leave: PlacementOnLeave = PlacementOnLeave.ORIGINAL
##Disable interaction while player is in the air
@export var disable_on_jump: bool = true
##Disable interaction while player is in the Crouching
@export var disable_on_crouch: bool = true
##Disables child Carryable Component if found, prevents Carrying sat on Chair
@export var disable_carry : bool = true
##Should the player get ejected from the seat if it falls beyond eject_angle?
@export var eject_on_fall: bool = false
##What angle should the player get ejected from Seat at? Also used to define fallen chair angle, to prevent interaction with fallen chairs
@export var eject_angle: float = 45

@export_group("Vision")
##Players maximum Horizontal Look angle in either direction when Sitting
@export var horizontal_look_angle: float = 120
##Players maximum Vertical Look angle in either direction when Sitting
@export var vertical_look_angle: float = 90
##Height to lower Sit marker by, to account for the difference between player head and body height
@export var sit_marker_displacement: float = 0.7

@export_group("Animation")
##Move the player to the Sit marker location using a Tween
@export var tween_to_location : bool = true
##Make the player look at the look marker. Required for Limited look angles
@export var tween_to_look_marker : bool = true
##Length of time player tweens into seat
@export var tween_duration: float = 0.8
##Time for rotation tween to face Look marker
@export var rotation_tween_duration: float = 0.4
##Name of animation in the Animation player node, to play on enter
@export var animation_on_enter: String 
##Name of animation in the Animation player node, to play on leave
@export var animation_on_leave: String

@export_group("Audio")
@export var audio_stream_player_3d : AudioStreamPlayer3D
@export var sit_sound : AudioStream
@export var stand_sound : AudioStream
@export var sit_pitch : float = 0.5
@export var stand_pitch : float = 0.5

@export_group("Nodes")
##Node used as the Sit marker, Defines Player location when sitting
@export var sit_position_node_path: NodePath
##Node used as the Look marker, Defines centre of vision when sitting
@export var look_marker_node_path: NodePath
##Area in which the Sitable can be interacted with
@export var sit_area_node_path: NodePath
## Node used to place player when Placement leave behaviour tells it to
@export var leave_node_path: NodePath 
##Animation player node
@export var animation_player_node_path: NodePath

@export_group("Interaction")
##Time before player can interact again. To prevent Spam which can cause issues with the player movement
@export var interact_cooldown_duration = 0.4
##Enable this node on sit (useful for enabling collision shapes)
@export var enable_on_sit: Node
## Nodes that will become visible when switch is ON. These will hide again when switch is OFF.
@export var nodes_to_show_when_on : Array[Node]
## Nodes that will become hidden when switch is ON. These will show again when switch is OFF.
@export var nodes_to_hide_when_on : Array[Node]
## Nodes that will have their interact function called when this is used.
@export var objects_call_interact : Array[NodePath]
@export var objects_call_delay : float = 0.0

enum SitAreaBehaviour {
	MANUAL,  ## Player needs to interact manually
	AUTO,    ## Player sits automatically on entry
	NONE     ## Player can interact from outside Sit Area
}

enum PlacementOnLeave {
	ORIGINAL,  ## Player returns to original location
	AUTO,    ## Attempt to find nearby available location for Player using Navmesh - Experimental
	TRANSFORM,     ## Player is placed at defined Leave node  Make sure this is setup in Nodes section
	DISPLACEMENT	## The displacement between player and Sittable is taken on sit down, and used on standup relative to Sittables new location
}

var grant_generation := 0

@onready var BasicInteraction = $BasicInteraction

var is_occupied: bool = false
var occupant_id: String = "" 
var interaction_text : String 
var sit_position_node: Node3D = null
var look_marker_node: Node3D = null
var animation_player: AnimationPlayer
var original_position: Transform3D  
var interaction_nodes : Array[Node]
var carryable_components: Array = [Node]
var player_node: Node3D = null
var player_in_sit_area: bool = false
var cogito_properties : CogitoProperties = null

var interaction_component_state:bool = false
#endregion


func _ready():
	if !audio_stream_player_3d:
		var players = find_children("", "AudioStreamPlayer3D")
		if len(players) > 0: audio_stream_player_3d = players[0]
	
	#find player node
	player_node = CogitoSceneManager.get_player()
	self.add_to_group("interactable")
	add_to_group("save_object_state")
	interaction_nodes = find_children("","InteractionComponent",true) #Grabs all attached interaction components
	interaction_component_state = false # set interaction component to disabled on startup
	interaction_text = tr(interaction_text_when_off) # Inital set of interaction text to make sure its localized
	
	#find sit position node
	sit_position_node = get_node_or_null(sit_position_node_path)
	if not sit_position_node:
		CogitoGlobals.debug_log(true, "CogitoSittable", "Sit position node not found. Ensure the path is correct.")
	else:
		displace_sit_marker()
		
	# find the look marker node
	look_marker_node = get_node_or_null(look_marker_node_path)
	if not look_marker_node:
		CogitoGlobals.debug_log(true, "CogitoSittable", "Look marker node not found.")	
	
	#find optional animation player node
	animation_player = get_node_or_null(animation_player_node_path)
	
	match sit_area_behaviour:
			SitAreaBehaviour.MANUAL:
				BasicInteraction.is_disabled = true
			SitAreaBehaviour.MANUAL:
				BasicInteraction.is_disabled = true
			SitAreaBehaviour.NONE:
				BasicInteraction.is_disabled = false
				
	if disable_carry:
		carryable_components = get_child_carryable_components()
		
	if is_sat_on_start and player_node and not CogitoNet.is_online():
		interact(player_node.player_interaction_component)
		BasicInteraction.is_disabled = false
	
	find_cogito_properties()


func get_child_carryable_components() -> Array:
	var components = []
	# iterate through child nodes and check for CogitoCarryableComponent
	for child in self.get_children():
		if child is CogitoCarryableComponent:
			components.append(child)
	return components


func displace_sit_marker():
	if sit_position_node:
		# Adjust the sit marker node downward based on sit_marker_displacement
		var adjusted_transform = sit_position_node.transform
		adjusted_transform.origin.y -= sit_marker_displacement
		sit_position_node.transform = adjusted_transform


func _sit_down(play_sound: bool = true):
	
	if animation_player:
		animation_player.play(animation_on_enter)
	
	#sit down audio
	if play_sound and audio_stream_player_3d and sit_sound:
		audio_stream_player_3d.stream = sit_sound
		audio_stream_player_3d.pitch_scale = sit_pitch
		audio_stream_player_3d.play()
	
	#update interaction text
	interaction_text = tr(interaction_text_when_on)
	object_state_updated.emit(interaction_text)
	
	#enable any enable on sit node
	if enable_on_sit:
		enable_on_sit.disabled = false
		
	# Disable carryable components if necessary
	if disable_carry:
		for component in carryable_components:
			component.is_disabled = true
			
	#show any show on sit node		
	for node in nodes_to_show_when_on:
		node.show()
	for node in nodes_to_hide_when_on:
		node.hide()
	
	is_occupied = true
	player_sit_down.emit()
	if has_meta(&"cogito_net_world"):
		net_changed.emit(&"sit")


func _stand_up(play_sound: bool = true):
	if animation_player and animation_player.is_inside_tree():
		animation_player.play(animation_on_leave)
	
	#stand up audio
	if play_sound and audio_stream_player_3d and stand_sound:
		audio_stream_player_3d.stream = stand_sound
		audio_stream_player_3d.pitch_scale = stand_pitch
		audio_stream_player_3d.play()
	
	#update interaction text
	interaction_text = tr(interaction_text_when_off)
	object_state_updated.emit(interaction_text)
	
	#disable any enable_on_sit node
	if enable_on_sit:
		enable_on_sit.disabled = true
		
	# Enable carryable components if necessary
	if disable_carry:
		for component in carryable_components:
			component.is_disabled = false
	
	#hide any show on sit node		
	for node in nodes_to_show_when_on:
		node.hide()
	for node in nodes_to_hide_when_on:
		node.show()
	
	is_occupied = false
	player_stand_up.emit()
	if has_meta(&"cogito_net_world"):
		net_changed.emit(&"stand")


func switch():
	if is_occupied:
		_stand_up()
	else:
		_sit_down()


func set_state():
	#On loadet behaviour
	match sit_area_behaviour:
			SitAreaBehaviour.MANUAL:
				BasicInteraction.is_disabled = true
			SitAreaBehaviour.MANUAL:
				BasicInteraction.is_disabled = true
			SitAreaBehaviour.NONE:
				BasicInteraction.is_disabled = false
	
	find_cogito_properties()
	
	#If the saved interaction state is true, override on load to avoid player getting stuck. Can ignore the reverse
	if interaction_component_state == true:
		BasicInteraction.is_disabled = false
		
	if is_occupied:
		_sit_down(false)
	else:
		_stand_up(false)


func _on_sit_area_body_entered(body):
	if has_meta(&"cogito_net_world"):
		if sit_area_behaviour == SitAreaBehaviour.AUTO and body is CogitoPlayerAdvanced:
			var pic: PlayerInteractionComponent = body.player_interaction_component
			if pic.network_interactions and multiplayer.is_server() and not body.is_sitting:
				pic.network_interactions.get_parent().seats.use(self, pic)
		return
	if body is CogitoPlayer and (not is_occupied or body == player_node):
		player_node = body
		player_in_sit_area = true
		
		match sit_area_behaviour:
			SitAreaBehaviour.MANUAL:
				BasicInteraction.is_disabled = false
				interaction_component_state = true
			
			SitAreaBehaviour.AUTO:
				if not player_node.is_sitting:
					interact(player_node.player_interaction_component)
					BasicInteraction.is_disabled = false
					interaction_component_state = true
			SitAreaBehaviour.NONE:
				BasicInteraction.is_disabled = false
				interaction_component_state = true


func _on_sit_area_body_exited(body):
	if has_meta(&"cogito_net_world"):
		return
	if body == player_node:
		player_in_sit_area = false
		if player_node.is_sitting:
			#don't disable interactable if the players sitting to avoid player getting stuck
			interaction_component_state = true
			BasicInteraction.is_disabled = false
		else: 
			BasicInteraction.is_disabled = true
			interaction_component_state = false


func find_cogito_properties():
	var property_nodes = find_children("","CogitoProperties",true) #Grabs all attached property components
	if property_nodes:
		cogito_properties = property_nodes[0]

var interact_cooldown = 0.0


func interact(player_interaction_component):
	var actor: CogitoPlayer = player_interaction_component.player
	if _net_interact(player_interaction_component):
		pass # Online: the server's seat registry decided.
	elif not actor or (is_occupied and is_instance_valid(player_node) and actor != player_node):
		pass
	else:
		_interact_local(player_interaction_component, actor)


func _interact_local(player_interaction_component, actor: CogitoPlayer) -> void:
	player_node = actor
	#Prevent entering fallen chair
	if !is_occupied and _is_fallen():
		player_interaction_component.send_hint(null, "I can't sit there!")
		return
	
	# Get the current time from the engine
	var current_time = Time.get_ticks_msec()/ 1000.0

	# If cooldown hasn't passed, return early to prevent spamming
	if current_time < interact_cooldown:
		return
	
	# Reset cooldown to current time + duration
	interact_cooldown = current_time + interact_cooldown_duration
	
	if disable_on_crouch == true:
		if player_node.is_in_crouching_state():
			player_interaction_component.send_hint(null, "I should stand up first")
			return
	
	if disable_on_jump == true:
		if player_node.is_in_air:
			player_interaction_component.send_hint(null, "I should land first")
			return
	
	# If the player is already sitting in a seat, and interacts with that seat then stand
	if player_node.is_sitting and player_node.current_seat == self:
		if player_node.is_local_presentation:
			CogitoSceneManager.emit_signal("stand_requested")
		else:
			player_node._on_stand_requested()
		if not actor is CogitoPlayerAdvanced:
			_stand_up()
		elif is_occupied:
			return

	# If the player is already sitting in a seat, and interacts with a different seat then move seat
	elif player_node.is_sitting and player_node.current_seat != self :
		var previous_seat = player_node.current_seat
		previous_seat._stand_up()
		player_node.current_seat = self
		if player_node.is_local_presentation:
			CogitoSceneManager.emit_signal("seat_move_requested", self)
		else:
			player_node._on_seat_move_requested(self)
		_sit_down()

	# If the player is not in any seat, then sit down
	elif not player_node.is_sitting:
		player_node.current_seat = self
		if player_node.is_local_presentation:
			CogitoSceneManager.emit_signal("sit_requested", self)
		else:
			player_node._on_sit_requested(self)
		_sit_down()

	if !objects_call_interact or not actor.is_local_presentation:
		return
	for nodepath in objects_call_interact:
		await CogitoLevel.delay(self, objects_call_delay)
		if nodepath != null:
			var object = get_node(nodepath)
			object.interact(player_interaction_component)


## Test the standing body in its room before changing occupancy or starting a tween.
func exit_candidates(actor: CogitoPlayerAdvanced) -> Array[Transform3D]:
	var marker := get_node_or_null(leave_node_path) as Node3D
	var displaced := actor.original_position
	displaced.origin = global_position - actor.displacement_position
	# The authored placement comes first; the other placements and the ring are fallbacks.
	var candidates: Array[Transform3D] = [actor.original_position]
	match placement_on_leave:
		PlacementOnLeave.DISPLACEMENT:
			candidates = [displaced]
		PlacementOnLeave.TRANSFORM, PlacementOnLeave.AUTO:
			if marker:
				candidates = [marker.global_transform]
	if marker:
		candidates.append(marker.global_transform)
	candidates.append(displaced)
	candidates.append(actor.original_position)
	for index in 8:
		var pose := displaced
		var offset := Vector3.RIGHT.rotated(Vector3.UP, index * TAU / 8)
		pose.origin.x = global_position.x + offset.x * 1.25
		pose.origin.z = global_position.z + offset.z * 1.25
		candidates.append(pose)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = actor.standing_collision_shape.shape
	query.collision_mask = actor.initial_collision_mask
	query.exclude = [actor.get_rid()]
	var space := actor.get_world_3d().direct_space_state
	for pose in candidates:
		# Stand completion restores an upright root, even for a tilted leave marker.
		var upright := Transform3D(Basis.IDENTITY, pose.origin)
		query.transform = upright * actor.standing_collision_shape.transform
		if space.intersect_shape(query, 1).is_empty():
			return [pose]
	return []


func _is_fallen() -> bool:
	var current_rotation = global_transform.basis.get_euler()
	var pitch_angle = rad_to_deg(abs(current_rotation.x))
	var roll_angle = rad_to_deg(abs(current_rotation.z))
	if pitch_angle > eject_angle or roll_angle > eject_angle:
		return true
	return false


func save():
	var state_dict = {
		"node_path" : self.get_path(),
		"is_occupied" : is_occupied,
		"occupant_id" : occupant_id,
		"physics_sittable" : physics_sittable,
		"interaction_text" : interaction_text,
		"interaction_component_state" : interaction_component_state,
		"pos_x" : position.x,
		"pos_y" : position.y,
		"pos_z" : position.z,
		"rot_x" : rotation.x,
		"rot_y" : rotation.y,
		"rot_z" : rotation.z,
		"global_pos_x" : global_position.x,
		"global_pos_y" : global_position.y,
		"global_pos_z" : global_position.z,
		
	}
	# If the node is a RigidBody3D, then save the physics properties of it
	var rigid_body = find_rigid_body()
	if rigid_body:
		state_dict["linear_velocity_x"] = rigid_body.linear_velocity.x
		state_dict["linear_velocity_y"] = rigid_body.linear_velocity.y
		state_dict["linear_velocity_z"] = rigid_body.linear_velocity.z
		state_dict["angular_velocity_x"] = rigid_body.angular_velocity.x
		state_dict["angular_velocity_y"] = rigid_body.angular_velocity.y
		state_dict["angular_velocity_z"] = rigid_body.angular_velocity.z
	return state_dict
	
	
func find_rigid_body() -> RigidBody3D:
	var current = self
	while current:
		if current is RigidBody3D:
			return current as RigidBody3D
		current = current.get_parent()
	return null


## Area restrictions are checked per server actor during the MP2 commit.
func net_bind_authority() -> void:
	player_node = null
	BasicInteraction.is_disabled = false


## Replica overlap callbacks never select a driver or move an avatar.
func net_bind_replica() -> void:
	net_bind_authority()


## The reliable seat row also covers occupied seats outside body interest.
func net_state() -> Dictionary:
	return {"occupant": occupant_id}


## Restore occupancy and visuals without firing sit/stand gameplay signals.
func apply_net_state(state: Dictionary, _silent: bool) -> void:
	occupant_id = state.occupant
	is_occupied = not occupant_id.is_empty()
	interaction_text = tr(interaction_text_when_on if is_occupied else interaction_text_when_off)
	BasicInteraction.interaction_text = interaction_text
	if enable_on_sit:
		enable_on_sit.disabled = not is_occupied
	if disable_carry:
		for component in carryable_components:
			component.is_disabled = is_occupied
	for node in nodes_to_show_when_on:
		node.visible = is_occupied
	for node in nodes_to_hide_when_on:
		node.visible = not is_occupied


## Live seat sound is independent of late-join occupancy.
func present_net_event(event: StringName) -> void:
	if audio_stream_player_3d:
		audio_stream_player_3d.stream = sit_sound if event == &"sit" else stand_sound
		if audio_stream_player_3d.stream:
			audio_stream_player_3d.play()


## Online, seats are granted by the server's seat registry. Returns true when handled.
func _net_interact(player_interaction_component) -> bool:
	if not has_meta(&"cogito_net_world"):
		return false
	if multiplayer.is_server() and player_interaction_component.network_interactions:
		player_interaction_component.network_interactions.get_parent().seats.use(
			self, player_interaction_component
		)
	return true
