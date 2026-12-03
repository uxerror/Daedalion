class_name CogitoNPC

extends CharacterBody3D

## Emitted when received damage. Used with the HitboxComponent
@warning_ignore("unused_signal")
signal damage_received(damage_value: float)
## Durable online behaviour or health changed.
signal net_changed(event: StringName)

enum PromptPositionMode {
	ORIGIN,  ## at the objects origin point. Recommended for smaller objects.
	## at the position of an assigned Marker3D node. Will throw an error if no marker is assigned.
	## Recommended for big objects/doors.
	MARKER,
	## at the center of the calculated AABoundingBox. Works well but has a slight performance impact.
	AABB_CENTER,
}

enum BehaviourState {
	## Null state for state processor defaults or if you want a processor to handle multiple states
	NONE,
	## NPC is Idle, just chilling
	IDLE,
	## NPC is moving along a patrol path
	PATROLLING,
	## NPC is suspicious of a potential target either by sight or sound
	INVESTIGATING,
	## NPC is checking out a disturbance, either loud noise or being hit by something
	ALERTED,
	## NPC is chasing after the player
	CHASING,
	## NPC has caught up to the player and is attacking them
	ATTACKING,
	## NPC has lost the player in a chase, and is now searching for them
	SEARCHING,
	## NPC is on fire and runs around in panic
	PANICKING,
}

const Perception := preload("../Networking/net_perception.gd")
const NetworkState := preload("../Networking/net_npc_state.gd")

#region Cogito Interaction variables needed
@export var cogito_name: String = self.name
## Name that will displayed when interacting. Leave blank to hide
@export var display_name: String

## This sets where interaction prompt gets displayed on the object.
@export var prompt_pos_mode: PromptPositionMode = PromptPositionMode.ORIGIN
@export var prompt_marker: Marker3D

## Overrides the session target selection policy for this NPC.
@export var target_policy: CogitoNpcTargetPolicy
@export var head: Node3D

#endregion

@export var patrol_path: CogitoPatrolPath

@export_group("Movement")

@export var walk_speed: float = 2
@export var sprint_speed: float = 4
@export var acceleration: float = 10.0
@export var rotation_speed: float = 0.2

@export var knockback_duration: float = 0.5
@export var knockback_strength: float = 10.0

@export_group("NPC Behaviour")
@export_enum("Friendly", "Neutral", "Hostile") var response_to_player: String = "Neutral"
@export var change_material_on_response: bool = false
@export var materials: Dictionary[String, StandardMaterial3D]
@export var sight_detection: SightDetection
@export var hearing_detection: HearingDetection
@export var behaviour_compound_state: CompoundState
## Music state requested while this NPC is chasing, attacking or searching for the player.
## Leave empty to use the scene's combat_music_state, e.g. set this only for a boss with its own
## theme.
@export var combat_music_state: CogitoMusicState
@export var weapon: NpcWieldable

@export_group("Head LookAt")
@export var head_turner: LookAtModifier3D

#FootstepPlayer variables
@export_group("Footstep Player")
##Determines if Footsteps are enabled for NPC
@export var footsteps_enabled: bool = true
##Sets Walk volume in dB
@export var walk_volume_db: float = -12
##Sets Walk volume in dB
@export var sprint_volume_db: float = -4
##Determines the footstep occurence frequency for Walking
@export var wiggle_on_walking_speed: float = 12.0
##Determines the footstep occurence frequency for Sprinting
@export var wiggle_on_sprinting_speed: float = 16.0

var interaction_nodes: Array[Node]
var perception: Perception
var network_state: NetworkState
var cogito_properties: CogitoProperties = null
## Element effects on movement and actions (chilled, frozen, stunned), or null. Found among the
## children.
var actor_elements: CogitoActorElements = null
var properties: int

## Should be a class that supports uid
var attention_target: Node3D
var last_reachable_path: Vector3

var gravity = ProjectSettings.get_setting("physics/3d/default_gravity")

var move_speed: float = 2

var knockback_force: Vector3 = Vector3.ZERO
var knockback_timer: float = 0.0

var last_direction

var can_play_footstep: bool = true
var wiggle_vector: Vector2 = Vector2.ZERO
var wiggle_index: float = 0.0

var serialized_state: SerializedStateChart
var patrol_path_nodepath: NodePath
var attention_target_uid: int
# Persistent ids, saved instead of the node path and uid above. Saves made before ids only have
# those.
var patrol_path_id: String
var attention_target_id: String

var health: CogitoHealthAttribute

var previous_behaviour: BehaviourState
var current_behaviour: BehaviourState

@onready var footstep_player = get_node_or_null("FootstepPlayer")
@onready var nav_agent: NavigationAgent3D = $NavigationAgent3D
@onready var animation_tree: AnimationTree = $AnimationTree
@onready var velocity_debug_shape: MeshInstance3D = $VelocityDebugShape
@onready var hand_slot: Node3D = %HandSlot

# NPC State related vars
@onready var state_chart: StateChart = $StateChart

@onready var _authored_process_mode := process_mode


func in_state(states: Array) -> bool:
	return states.any(func(state): return current_behaviour == state)


## Requests combat music while the NPC is in a combat behaviour and releases it otherwise.
## Called by StateProcessor.enter_state().
func update_combat_music() -> void:
	if network_state or not multiplayer.is_server():
		return
	if is_inside_tree() and CogitoLevel.hosted_root(self):
		return
	var state: CogitoMusicState = (
		combat_music_state if combat_music_state else CogitoAudio.get_scene_combat_music_state()
	)
	if (
		state
		and in_state([BehaviourState.CHASING, BehaviourState.ATTACKING, BehaviourState.SEARCHING])
	):
		CogitoAudio.push_music_state(state, self)
	else:
		CogitoAudio.release_music_state(self)


## Gets the active state processor. Requires the state processor to be childed to the Atomic State.
func _get_active_state() -> StateProcessor:
	var active_state = behaviour_compound_state._active_state
	if active_state:
		var processor = active_state.find_children("", "StateProcessor", false)
		if len(processor) > 0:
			return processor.front()
	return null


func _try_end_investigation():
	if hearing_detection.current_suspicion <= 0 and sight_detection.current_suspicion <= 0:
		state_chart.send_event("patrol")


func _ready():
	self.add_to_group("interactable")
	self.add_to_group("Persist")  #Adding object to group for persistence
	_find_interaction_nodes()
	find_cogito_properties()
	_find_actor_elements()
	_connect_weapon_to_hand()
	_find_health_attribute()


## Capture the public state for late joins and live changes.
func net_state() -> Dictionary:
	return network_state.capture() if network_state else {}


## Restore public presentation without running gameplay signals.
func apply_net_state(fields: Dictionary, _silent: bool) -> void:
	network_state.apply(fields)


## Start the online authority when the level registry binds.
func net_bind_authority() -> void:
	_bind_network_state()
	perception = Perception.new(self, network_state.players)
	process_physics_priority = -10
	network_state.published = net_state()
	net_changed.emit(&"")


## Stop every gameplay subtree, leaving the animation mixer available to presentation.
func net_bind_replica() -> void:
	_bind_network_state()
	network_state.disable_simulation()
	hide()


func _bind_network_state() -> void:
	network_state = NetworkState.new(self, get_meta(&"cogito_net_world").get_parent())
	if sight_detection:
		sight_detection.set_physics_process(false)
	if hearing_detection:
		hearing_detection.set_process(false)
	network_state.present_listener(Vector3i.ZERO)


## Return a surviving scene to its authored role on session shutdown.
func net_unbind() -> void:
	network_state.restore()
	perception = null
	network_state = null


func _find_interaction_nodes():
	# Grabs all attached interaction components
	interaction_nodes = find_children("", "InteractionComponent", true)


func _find_health_attribute():
	health = find_children("", "CogitoHealthAttribute", true).front()


func find_cogito_properties():
	# A CogitoProperties directly on the NPC wins over ones further down (e.g. on a weapon).
	var property_nodes = find_children("", "CogitoProperties", false)
	if !property_nodes:
		# Grabs all attached property components
		property_nodes = find_children("", "CogitoProperties", true)
	if property_nodes:
		cogito_properties = property_nodes[0]


## Finds the CogitoActorElements child and hooks up fire panic. Without one, element states don't
## affect the NPC.
func _find_actor_elements():
	var nodes := find_children("", "CogitoActorElements", false)
	if !nodes:
		return
	actor_elements = nodes[0]
	if actor_elements.properties:
		cogito_properties = actor_elements.properties
	if cogito_properties and !cogito_properties.has_ignited.is_connected(_on_ignited):
		cogito_properties.has_ignited.connect(_on_ignited)
		cogito_properties.has_been_extinguished.connect(_on_extinguished)


## Multiplier for the NPC's movement speed from element states (chilled, frozen, stunned).
func get_speed_multiplier() -> float:
	return actor_elements.speed_multiplier if actor_elements else 1.0


## False while the NPC can't attack: stunned, frozen or panicking.
func can_act() -> bool:
	if is_dead() or current_behaviour == BehaviourState.PANICKING:
		return false
	return actor_elements == null or actor_elements.can_act()


func is_panicking() -> bool:
	return current_behaviour == BehaviourState.PANICKING


# A burning NPC panics (the "panic" event leads to the Panic state of the state chart).
func _on_ignited() -> void:
	if is_dead():
		return
	state_chart.send_event("panic")


func _on_extinguished() -> void:
	state_chart.send_event("calm_down")


func _connect_weapon_to_hand():
	# Look for a cogito wieldable childed to the NPC, then automatically connect it to the hand
	# attachment if applicable
	if weapon:
		weapon.reparent(hand_slot, false)
		weapon.npc_wielding = true


func change_player_response(response: String):
	response_to_player = response
	if change_material_on_response:
		var mannequin: MeshInstance3D = %Mannequin
		mannequin.mesh.surface_set_material(0, materials[response])


func is_dead():
	if health:
		return health.value_current <= 0


func _physics_process(delta: float) -> void:
	if perception:
		perception.advance(delta)
		network_state.target_id = perception.target_id
		if network_state.players.local_actor:
			var id: String = network_state.players.local_actor.get_meta(&"net_player_id")
			network_state.present_listener(network_state.listener(id))
		var fields := net_state()
		if fields != network_state.published:
			network_state.published = fields
			net_changed.emit(&"")
	if knockback_timer > 0:
		knockback_timer -= delta
		velocity = knockback_force
		knockback_force = lerp(knockback_force, Vector3.ZERO, delta * 5)
		move_and_slide()
		return

	if not is_on_floor():
		velocity.y -= gravity * delta

	if footsteps_enabled and (not network_state or network_state.players.local_actor):
		_npc_footsteps(delta)

	#move_and_slide()


func move_npc_to_next_position(_delta: float) -> void:
	var next_position = nav_agent.get_next_path_position()

	if nav_agent.is_target_reachable():
		last_reachable_path = next_position

	move_npc_towards(next_position, _delta)


## Moves the NPC straight towards a position at move_speed (scaled by element states).
func move_npc_towards(next_position: Vector3, _delta: float) -> void:
	var current_location = global_transform.origin
	var speed: float = move_speed * get_speed_multiplier()
	var new_velocity = (next_position - current_location).normalized() * speed
	# Add the gravity.
	if not is_on_floor():
		new_velocity += get_gravity() * _delta

	var direction = global_position.direction_to(next_position)
	var facing_point := Vector3(
		global_position.x + velocity.x, global_position.y, global_position.z + velocity.z
	)

	if direction:
		face_direction(facing_point)
		velocity.x = velocity.move_toward(new_velocity, .25).x
		velocity.z = velocity.move_toward(new_velocity, .25).z
	else:
		velocity.x = move_toward(velocity.x, 0, move_speed)
		velocity.z = move_toward(velocity.z, 0, move_speed)

	move_and_slide()


func face_direction(facing_point: Vector3) -> void:
	if actor_elements and actor_elements.is_movement_locked():
		return  # Frozen or stunned NPCs can't turn.
	var face_at_target = global_position.direction_to(facing_point)
	var face_at_target_xz := Vector3(face_at_target.x, 0, face_at_target.z)
	if face_at_target_xz != Vector3.ZERO:
		var target_basis = Basis.looking_at(face_at_target_xz, Vector3.UP, false)
		basis = basis.slerp(target_basis, rotation_speed)


# NPC Footstep system, adapted from players
func _npc_footsteps(delta):
	# Sprinting Case, so using defined number from Chase speed.
	# rounded velocity.length used due to tiny speed fluctuations

	if round(velocity.length()) >= sprint_speed:
		wiggle_vector.y = sin(wiggle_index)
		wiggle_index += wiggle_on_sprinting_speed * delta

		if can_play_footstep and wiggle_vector.y > 0.9:
			if footstep_player:
				footstep_player.volume_db = sprint_volume_db
				footstep_player._play_interaction("footstep", 1)
			can_play_footstep = false

		if !can_play_footstep and wiggle_vector.y < 0.9:
			can_play_footstep = true

	# Walking Case, so only checks if the NPC has any speed before playing sound
	elif velocity.length() >= 0.2:
		wiggle_vector.y = sin(wiggle_index)
		wiggle_index += wiggle_on_walking_speed * delta

		if can_play_footstep and wiggle_vector.y > 0.9:
			if footstep_player:
				footstep_player.volume_db = walk_volume_db
				footstep_player._play_interaction("footstep", 1)
			can_play_footstep = false

		if !can_play_footstep and wiggle_vector.y < 0.9:
			can_play_footstep = true


func apply_knockback(direction: Vector3):
	knockback_force = direction.normalized() * knockback_strength
	knockback_timer = knockback_duration


# Method to set object state when a scene state file is loaded.
func set_state():
	if is_dead():
		process_mode = Node.PROCESS_MODE_DISABLED
		CogitoAudio.release_music_state(self)
		return
	process_mode = _authored_process_mode
	find_cogito_properties()
	_load_nodepaths()
	_load_state_chart()
	_load_attention_target()


# Function to handle persistence and saving
func save():
	if patrol_path:
		patrol_path_nodepath = patrol_path.get_path()
		patrol_path_id = CogitoPersistentId.of(patrol_path)
	# A target can be freed between perception ticks (a player leaving or travelling).
	var target: Node = attention_target if is_instance_valid(attention_target) else null
	attention_target_uid = target.uid if target and "uid" in target else 0
	attention_target_id = CogitoPersistentId.of(target) if target else ""
	if perception and target is CogitoPlayer:
		attention_target_id = "player:" + str(target.get_meta(&"net_player_id", ""))

	var node_data = {
		"filename": get_scene_file_path(),
		"parent": get_parent().get_path(),
		"pos_x": position.x,
		"pos_y": position.y,
		"pos_z": position.z,
		"rot_x": rotation.x,
		"rot_y": rotation.y,
		"rot_z": rotation.z,
		"patrol_path_nodepath": patrol_path_nodepath,
		"serialized_state": StateChartSerializer.serialize(state_chart),
		"attention_target_uid": attention_target_uid,
		"patrol_path_id": patrol_path_id,
		"attention_target_id": attention_target_id,
		"response_to_player": response_to_player
	}
	return node_data


func _load_nodepaths():
	if !patrol_path_id.is_empty():
		patrol_path = CogitoPersistentId.find_in_level(self, patrol_path_id)
	elif patrol_path_nodepath:
		CogitoGlobals.debug_log(
			true, "CogitoNPC", "Loading patrol path: " + str(patrol_path_nodepath)
		)
		patrol_path = CogitoPersistentId.resolve_path(self, patrol_path_nodepath, self)


func _load_state_chart():
	var errors = StateChartSerializer.deserialize(serialized_state, state_chart)
	CogitoGlobals.debug_log(true, "CogitoNPC", "Deserialising state chart, errors: %s" % errors)
	# Deserializing doesn't emit state_entered, so the state processors' enter_state() doesn't run.
	_restore_current_behaviour()
	# The element states of a scene state are restored after set_state() (CogitoSceneManager applies
	# them deferred),
	# so the panic is checked against the fire once they are.
	_end_panic_without_fire.call_deferred()


## A loaded NPC keeps panicking only if it is still on fire.
func _end_panic_without_fire() -> void:
	if is_panicking() and !(cogito_properties and cogito_properties.is_on_fire):
		state_chart.send_event("calm_down")


## Sets current_behaviour from the active behaviour state, as its StateProcessor would on enter.
func _restore_current_behaviour() -> void:
	for state in behaviour_compound_state.get_children():
		if not (state is StateChartState and state.active):
			continue
		for child in state.get_children():
			if child is StateProcessor and child.behaviour_state != BehaviourState.NONE:
				current_behaviour = child.behaviour_state
	update_combat_music()


func _load_attention_target():
	if perception and attention_target_id.begins_with("player:"):
		var id := attention_target_id.trim_prefix("player:")
		attention_target = perception.eligible_actor(id)
	elif !attention_target_id.is_empty():
		attention_target = CogitoPersistentId.find_in_level(self, attention_target_id)
	elif attention_target_uid:
		# Do a fast check for uid matching player before scanning the tree
		var player := CogitoLevel.local_player(self)
		if player and attention_target_uid == player.uid:
			attention_target = player
		else:
			attention_target = CogitoSceneManager._find_object_from_uid(attention_target_uid, self)
	else:
		attention_target = null


func _on_hitbox_component_got_hit(object) -> void:
	if network_state and (not multiplayer.is_server() or network_state.dead):
		return
	if object == null or object == self or object is CogitoElementArea:
		# Damage ticks of its own element states (burning, poison) or element areas give nothing to look
		# at.
		return
	var attacker := attacker_of(object)
	if attacker == self:
		return
	if attacker is CogitoPlayer and response_to_player == "Hostile":
		# Shot by the player it is hostile to: fight back right away, in every behaviour.
		if perception:
			perception.threatened(attacker)
		else:
			attention_target = attacker
		if (
			not perception
			and not in_state(
				[BehaviourState.CHASING, BehaviourState.ATTACKING, BehaviourState.PANICKING]
			)
		):
			state_chart.send_event("chase")
	else:
		var source: Variant = _hit_source_position(object, attacker)
		if source == null:
			return  # Nothing to look at, so no alert (alerted needs an attention target).
		if object is CogitoObject and not attacker and not object is CogitoProjectile:
			look_at(source)
			attention_target = object
		else:
			sight_detection.generate_attention_target(source)
		state_chart.send_event("alerted")
	if not network_state:
		animation_tree.set("parameters/Transition/transition_request", "hit")


## Who caused a hit: the shooter of a projectile or thrown object, the wielder of a weapon,
## or the attacking player or NPC itself. Null when unknown.
func attacker_of(object: Node) -> Node3D:
	if object is CogitoObject and is_instance_valid(object.shooter):
		return object.shooter
	if object is CogitoWieldable and object.player_interaction_component:
		return object.player_interaction_component.player
	if object is CogitoPlayer or object is CogitoNPC:
		return object
	return null


# Where a hit came from, or null.
func _hit_source_position(object: Node, attacker: Node3D) -> Variant:
	if attacker:
		return attacker.global_position
	if object is CogitoObject:
		if object.was_thrown or object.throw_point != Vector3.ZERO:
			return object.throw_point
		return object.global_position
	if object is Node3D:
		# Any other attacker (the player casting a spell, another NPC): look where it is.
		return object.global_position
	return null
