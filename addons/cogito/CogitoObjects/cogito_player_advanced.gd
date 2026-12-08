# gdlint: disable=max-file-lines,max-public-methods
# 2.0a: split this file
@icon("res://addons/cogito/Assets/Graphics/Editor/Icon_CogitoPlayer.svg")
## The player class controls movement from input from the mouse, keyboard, and gamepad, as well as
## behavior parameters like stair and ladder handling.
class_name CogitoPlayerAdvanced

extends CogitoPlayer

signal mouse_movement(relative_mouse_movement: Vector2)

enum MovingState {
	UNDEFINED = MotorState.Mode.UNDEFINED,
	GROUNDED = MotorState.Mode.GROUNDED,
	IDLE = MotorState.Mode.IDLE,
	WALKING = MotorState.Mode.WALKING,
	SPRINTING = MotorState.Mode.SPRINTING,
	SLIDING = MotorState.Mode.SLIDING,
	SNEAKING = MotorState.Mode.SNEAKING,
	SITTING = MotorState.Mode.SITTING,
	LADDER_CLIMBING = MotorState.Mode.LADDER_CLIMBING,
	ROLLING = MotorState.Mode.ROLLING,
	LEDGE_CLIMBING = MotorState.Mode.LEDGE_CLIMBING,
	AIRBORNE = MotorState.Mode.AIRBORNE,
	AIR_CONTROL = MotorState.Mode.AIR_CONTROL,
	JUMPING = MotorState.Mode.JUMPING,
	FREE_FALL = MotorState.Mode.FREE_FALL,
	SWIMMING = MotorState.Mode.SWIMMING
}

enum BodyPostureState {
	UNDEFINED = MotorState.Posture.UNDEFINED,
	CROUCHING = MotorState.Posture.CROUCHING,
	STANDING = MotorState.Posture.STANDING,
	SITTING = MotorState.Posture.SITTING
}

const AuthorityMovement := preload("../Networking/net_authority_movement.gd")

#region Variables
const LADDER_JUMP_SCALE: float = 0.5

## Reference to Pause menu node
@export var pause_menu: PackedScene

## Ledge Climbing Shapecast
@export var ledge_climbing_shapecast: ShapeCast3D

## Damage the player takes if falling from great height. Leave at 0 if you don't want to use this.
@export var fall_damage: int
## Fall velocity at which fall damage is triggered. This is negative y-Axis. -5 is a good starting
## point but might be a bit too sensitive.
@export var fall_damage_threshold: float = -6

## Player can't open the pause menu in these states.
@export_node_path("StateChartState") var no_pause_menu_states: Array[NodePath]
## Player can't interact in these states.
@export_node_path("StateChartState") var no_interaction_states: Array[NodePath]

@export_group("Audio")
## AudioStream that gets played when the player jumps.
@export var jump_sound: AudioStream
## AudioStream that gets played when the player slides (sprint + crouch).
@export var slide_sound: AudioStream
@export var swim_movement_sound: AudioStream
@export var swim_under_water_sound: AudioStream
@export_subgroup("Footstep Audio")
@export var walk_volume_db: float = -38.0
@export var sprint_volume_db: float = -30.0
@export var crouch_volume_db: float = -60.0
## the time between footstep sounds when walking
@export var walk_footstep_interval: float = 0.6
## the time between footstep sounds when sprinting
@export var sprint_footstep_interval: float = 0.3
## the speed at which the player must be moving before the footsteps change from walk to sprint.
@export var footstep_interval_change_velocity: float = 5.2

@export_subgroup("Landing Audio")
## Threshold for triggering landing sound
@export var landing_threshold = -2.0
## Defines Maximum velocity (in negative) for the hardest landing sound
@export var max_landing_velocity = -8
## Defines Minimum velocity (in negative) for the softest landing sound
@export var min_landing_velocity = -2
## Max volume in dB for the landing sound
@export var max_volume_db = 0
## Min volume in dB for the landing sound
@export var min_volume_db = -40
## Highest pitch for lightest landing sound
@export var max_pitch = 0.8
## Lowest pitch for hardest landing sound
@export var min_pitch = 0.7

@export_group("Movement Properties")
@export var min_speed: float = 0.5
@export var max_speed: float = 12.0
@export var jump_velocity: float = 4.5
@export var crouch_jump_velocity: float = 3.0
@export var walking_speed: float = 5.0
@export var sprinting_speed: float = 8.0
@export var crouching_speed: float = 3.0
@export var crouching_depth: float = -0.9
@export var can_crouch_jump = true
@export var mouse_sens: float = 0.25
@export var lerp_speed: float = 10.0
@export var air_lerp_speed: float = 6.0
@export var free_look_tilt_amount: float = 5.0
@export var sliding_speed: float = 5.0
@export var slide_jump_mod: float = 1.5
@export var disable_roll_anim: bool = false
@export var can_bunnyhop: bool = true
@export var bunny_hop_acceleration: float = 0.1
@export var bunny_hop_wall_slide_angle: int = 120
@export var invert_y_axis: bool = true
## Controled by the game config. If false, player has to hold the crouch key to stay crouched.
@export var toggle_crouch: bool = false
## How much strength the player has to push RigidBody3D objects.
@export var player_push_force: float = 1.3
@export var landing_min_velocity: float = -6.0
@export var landing_min_roll_velocity: float = -8.5
@export var free_fall_min_velocity: float = -15
@export var free_fall_min_die_velocity: float = -40

@export_group("Headbob Properties")
## Head bob strength. Currently controlled/overridden by the in-game options.
@export_enum("Minimal:0.1", "Average:0.7", "Full:1") var headbobble: int
@export var wiggle_on_walking_intensity: float = 0.03
@export var wiggle_on_walking_speed: float = 12.0
@export var wiggle_on_sprinting_intensity: float = 0.05
@export var wiggle_on_sprinting_speed: float = 16.0
@export var wiggle_on_crouching_intensity: float = 0.08
@export var wiggle_on_crouching_speed: float = 8.0
@export var wiggle_on_swimming_intensity: float = 0.08
@export var wiggle_on_swimming_speed: float = 6.0

@export_group("Stair Handling")
## This sets the camera smoothing when going up/down stairs as the player snaps to each stair step.
@export var step_height_camera_lerp: float = 2.5
## This sets the height of what is still considered a step (instead of a wall/edge)
@export var step_height_default: Vector3 = Vector3(0, 0.5, 0)
## This sets the step slope degree check. When set to 0, tiny edges etc might stop the player in
## it's tracks. 1 seems to work fine.
@export var step_max_slope_degree: float = 0.0

@export_group("Ladder Handling")

@export var can_sprint_on_ladder: bool = false
@export var ladder_speed: float = 2.0
@export var ladder_sprint_speed: float = 3.3
@export var ladder_cooldown: float = 0.5

@export_group("Ledge Handling")
@export var can_climb_ledge: bool = true
@export var auto_stand_after_climb: bool = false
@export var climbing_speed: float = 2.5
@export var arm_length: float = 0.7
@export var min_free_space_above_head: float = 0.1
@export var min_climb_height: float = 1.3

@export_group("Swim Handling")
@export var swimming_speed: float = 3.0
@export var water_gravity_coefficient = 0.25
@export var auto_stand_after_swim: bool = false

@export_group("Gamepad Properties")
@export var joy_deadzone: float = 0.25
@export var joy_v_sens: float = 2
@export var joy_h_sens: float = 2

#Setup Dynamic Pitch & Volume for Landing Audio, used to store velocity based results
## An actor-addressed takeover consumes sequences with neutral movement and look.
var network_input_blocked := false
var landing_pitch: float = 1.0
var landing_volume: float = 0.8

var on_ladder: bool = false

var ladder_on_cooldown: bool = false

### WIGGLE MODIFIERS
var wiggle_intensity_modifier = 1

var step_height_in_air_default: Vector3 = step_height_default
var is_enabled_stair_stepping_in_air: bool = true
var gravity_vec: Vector3 = Vector3.ZERO
var head_offset: Vector3 = Vector3.ZERO
var is_jumping_started: bool = false
var is_in_air: bool = false

var input_direction: Vector2 = Vector2.ZERO

## Assign an independent source before adding this actor to the tree.
var input_source: ActorCommandSource
## Intent sampled before this tick's state chart callbacks.
var current_command := ActorCommand.new()
## Acknowledgement hook for the last accepted sequence.
var last_consumed_sequence: int = -1
## Origin of a discrete request while dispatching a live owner edge.
var network_action_sequence: int = -1
var owner_prediction: MotorPredictionController
var authority_movement: AuthorityMovement
var authority_solve_count := 0

# DEPRECATED Used to change carryable position based if player is standing or crouching
var initial_carryable_height

var config = ConfigFile.new()

var initial_collision_mask: int = 0
var current_speed: float = 5.0
var current_lerp_speed: float = lerp_speed
var gravity = ProjectSettings.get_setting("physics/3d/default_gravity")
var gravity_vector = ProjectSettings.get_setting("physics/3d/default_gravity_vector")
var last_velocity: Vector3 = Vector3.ZERO
var direction: Vector3 = Vector3.ZERO
var is_free_looking: bool = false
var is_roll_animation_finished: bool = false
var is_in_unpausable_state: bool = false:
	get:
		if owner_prediction and owner_prediction.active:
			if owner_prediction.state.mode == MovingState.ROLLING:
				return ^"StateChart/Root/Moving/Grounded/Rolling" in no_pause_menu_states
		return is_in_unpausable_state
var is_in_interaction_state: bool = true:
	get:
		if owner_prediction and owner_prediction.active:
			if owner_prediction.state.mode == MovingState.ROLLING:
				return ^"StateChart/Root/Moving/Grounded/Rolling" not in no_interaction_states
		return is_in_interaction_state
var slide_audio_player: AudioStreamPlayer3D
var swim_under_water_audio_player: AudioStreamPlayer3D
var standing_height: float
var crouching_height: float
var ledge_climbing_shapecast_height: float
var ledge_climbing_shapecast_initial_position: Vector3

#var external_gravity_force : Vector3 = Vector3.ZERO

#endregion

var current_moving_state: MovingState
var current_body_posture_state: BodyPostureState

var jump_target_speed: float = 0.0
var was_sprinting: bool = false
var is_sprinting_in_airborne: bool = false
var was_sliding: bool = false
var was_standing: bool = false
var was_jumping: bool = false
var jumped_from_slide: bool = false
var jumped_from_crouch: bool = false
var was_in_air: bool = false
var try_crouch: bool
var wiggle_index: float = 0.0
var wiggle_current_intensity: float = 0.0
var bunny_hop_speed: float = sprinting_speed
var ledge_position: Vector3
var ledge_collider: CollisionObject3D
var is_in_ledge_climbing_middle_stage: bool = false
var is_in_ledge_climbing_final_stage: bool = false
var was_in_crouching_state_before_swim: bool = false
var was_in_swimming_state: bool = false

var wiggle_vector: Vector2 = Vector2.ZERO
var can_play_footstep: bool = true

var slide_vector: Vector2 = Vector2.ZERO

#Sittable Vars
var original_position: Transform3D
var displacement_position: Vector3
var is_sitting: bool = false
var sittable_look_marker: Vector3
var sittable_look_angle: float
var moving_seat: bool = false
var original_neck_basis: Basis = Basis()
var is_ejected: bool = false
var currently_tweening: bool = false

var ladder_direction: Vector3

var can_play_swim_movement: bool = true

var motor: CharacterMotor

var movement_layout: ResolvedProfile
var landing_enabled := true
var _crouch_wire := -1
var _sprint_wire := -1
var _roll_duration := 60
var _has_posture := true
var _has_slide := true
var _has_stairs := true
var _has_bunny_hop := true
var _admit_without_spend := false
## STAIR HANDLING STUFF
var _stair_wall_margin: float = 0.001
var _stair_down_margin: float = 0.01
var _stair_probe: StairSweepProbe
var _stair_settings: StairsSettings
var _stair_probe_count: int = 2
var _stair_damping: float = 0.3
var _input_suspended := false

# Scratch storage for math with several inputs/outputs; refreshed at the callback that uses it.
var _motion := MotorState.new()
var _stair_offset := Vector3.ZERO
var _solo_interaction_ray: RayCast3D
var _speed_profile := LegacyLocomotionSettings.new()

var _slide_floor: CogitoDoor
var _slide_eye_offset := Vector3.ZERO

# Node caching
@onready var neck: Node3D = $Body/Neck
@onready var eyes: Node3D = $Body/Neck/Head/Eyes

@onready var camera: Camera3D = get_node_or_null("Body/Neck/Head/Eyes/Camera/ViewCamera")
@onready var animation_player: AnimationPlayer = $Body/Neck/Head/Eyes/AnimationPlayer
@onready var swimming_head_shapecast: ShapeCast3D = get_node(
	^"Body/Neck/Head/Eyes/Camera/SwimmingHeadShapeCast"
)
@onready var under_water_effect: ColorRect = get_node_or_null(
	"GUI/Panel/AspectRatioContainer/UnderWaterEffect"
)
@onready var crouch_shapecast: ShapeCast3D = $CrouchShapeCast

@onready var standing_collision_shape: CollisionShape3D = $StandingCollisionShape
@onready var crouching_collision_shape: CollisionShape3D = $CrouchingCollisionShape

@onready var sliding_timer := get_node_or_null("SlidingTimer") as Timer
@onready var jump_timer: Timer = $JumpCooldownTimer

# Adding carryable position for item control.
@onready var footstep_surface_detector: FootstepSurfaceDetector = get_node_or_null("FootstepPlayer")

#Navigation agent for Player auto seat exit handling
@onready var navigation_agent = $NavigationAgent3D

## performance saving variable
@onready var footstep_interval_change_velocity_square: float = (
	footstep_interval_change_velocity * footstep_interval_change_velocity
)

@onready var self_rid: RID = self.get_rid()
@onready var test_motion_result: PhysicsTestMotionResult3D = PhysicsTestMotionResult3D.new()

@onready var wieldables = %Wieldables

@onready var state_chart: StateChart = $StateChart

@onready var _aim: Node3D = $Body/Neck/Head/Eyes/Camera

# Cache allocation of test motion parameters.
@onready var _params: PhysicsTestMotionParameters3D = PhysicsTestMotionParameters3D.new()


func _enter_tree() -> void:
	if not movement_layout:
		movement_layout = LegacyActorInput.layout()
	_bind_ground_settings()
	if is_local_presentation:
		return
	# Remove local-only subtrees before their input, HUD and device callbacks register.
	if has_node("GUI"):
		player_hud = null
		$GUI.free()
	var view := get_node_or_null("Body/Neck/Head/Eyes/Camera/ViewCamera")
	if view:
		view.free()
	# Dedicated roll completion follows physics time even without rendering.
	$Body/Neck/Head/Eyes/AnimationPlayer.callback_mode_process = (
		AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_PHYSICS
	)


func _bind_ground_settings() -> void:
	var archetype: String = movement_layout.world_defaults.get("actor_archetype", "")
	var fragments := movement_layout.modules
	if not archetype.is_empty():
		fragments = movement_layout.archetype_plans[archetype].fragments
	var settings := {}
	for module: String in fragments:
		settings[module] = movement_layout.actor_settings(module, archetype)
	_has_posture = settings.has("movement.posture")
	if _has_posture:
		_crouch_wire = movement_layout.action_wires.get(&"movement_crouch", -1)
	if settings.has("movement.sprint"):
		_sprint_wire = movement_layout.action_wires.get(&"movement_sprint", -1)
	if not _has_posture:
		current_body_posture_state = BodyPostureState.STANDING
		LegacyMotorRig.disable_state(self, ^"StateChart/Root/BodyPosture/Standing")
		LegacyMotorRig.disable_state(self, ^"StateChart/Root/BodyPosture/Crouching")
		$"StateChart/Root/BodyPosture/Standing/On Crouch".free()
	landing_enabled = settings.has("movement.landing")
	if not landing_enabled:
		var player := $Body/Neck/Head/Eyes/AnimationPlayer as AnimationPlayer
		if player.animation_finished.is_connected(_on_animation_player_animation_finished):
			player.animation_finished.disconnect(_on_animation_player_animation_finished)
		LegacyMotorRig.disable_state(self, ^"StateChart/Root/Moving/Grounded/Rolling")
		LegacyMotorRig.disable_state(self, ^"StateChart/Root/Moving/Airborne/FreeFall")
		$"StateChart/Root/Moving/Grounded/On Roll".free()
		$"StateChart/Root/Moving/Airborne/On Fall".free()
		disable_roll_anim = true
		fall_damage = 0
	_has_slide = settings.has("movement.slide")
	_has_stairs = settings.has("movement.stairs")
	_has_bunny_hop = settings.has("movement.bunny_hop")
	for id: String in [
		"movement.posture",
		"movement.bunny_hop",
		"movement.sprint",
		"movement.slide",
		"movement.landing",
		"movement.stairs"
	]:
		var values: Dictionary = settings.get(id, {})
		for key: String in values:
			match key:
				"roll_enabled":
					disable_roll_anim = not values[key]
				"free_fall_die_velocity":
					free_fall_min_die_velocity = values[key]
				"step_height_m":
					step_height_default.y = values[key]
				"air_step_height_m":
					step_height_in_air_default.y = values[key]
				"step_check_count":
					_stair_probe_count = values[key]
				"momentum_damping":
					_stair_damping = values[key]
				"wall_margin":
					_stair_wall_margin = values[key]
				"step_down_margin":
					_stair_down_margin = values[key]
				"slide_duration":
					$SlidingTimer.wait_time = values[key]
				"admit_without_spend":
					_admit_without_spend = values[key]
				"roll_duration_ticks":
					_roll_duration = values[key]
				_:
					set(key, values[key])
	if _has_stairs:
		_stair_probe = StairSweepProbe.new()
		_stair_probe.flat_top_tag = &"cogito_walkable_box_top"
		_stair_settings = StairsSettings.new()
		_stair_settings.step_check_count = _stair_probe_count
		_stair_settings.wall_margin = _stair_wall_margin
		_stair_settings.step_down_margin = _stair_down_margin
	for child in get_children():
		if not settings.has("movement.stamina"):
			if child is CogitoStaminaAttribute or child is StaminaAutoConsume:
				child.free()
		elif child is CogitoStaminaAttribute:
			var values: Dictionary = settings["movement.stamina"]
			for key: String in values:
				child.set("jump_exhaustion" if key == "jump_cost" else key, values[key])
	if not _has_slide:
		LegacyMotorRig.disable_state(self, ^"StateChart/Root/Moving/Grounded/Sliding")
		$"StateChart/Root/Moving/Grounded/On Slide".free()
		var timer := get_node_or_null("SlidingTimer")
		if timer:
			timer.free()
		var edge := (
			get_node_or_null("StateChart/Root/Moving/Grounded/Sprinting/On Crouch") as Transition
		)
		if edge:
			edge.to = NodePath("../../Sneaking")
	if not _has_bunny_hop:
		bunny_hop_speed = 0.0
		can_bunnyhop = false


func _ready():
	#Some Setup steps
	if uid == -1:
		uid = get_instance_id()

	initial_collision_mask = collision_mask
	if inventory_data:
		if not is_local_presentation or network_movement_only:
			inventory_data = inventory_data.duplicate_deep(Resource.DEEP_DUPLICATE_ALL)
		inventory_data.owner = self

	if is_local_presentation:
		CogitoSceneManager.register_player(self)
		$GUI/Panel/AspectRatioContainer/StateChartDebugger.enabled = (
			CogitoGlobals.cogito_settings.is_state_chart_debugger_enabled
		)
		if not input_source:
			input_source = LegacyActorControls.new()
	elif not input_source or input_source is ActorCommandSampler:
		input_source = ActorCommandSource.new()
	player_interaction_component.interaction_raycast = $Body/Neck/Head/Eyes/Camera/InteractionRaycast
	player_interaction_component.exclude_player(get_rid())

	if not network_movement_only:
		if player_interaction_component.interaction_raycast.enabled:
			_solo_interaction_ray = player_interaction_component.interaction_raycast
			_solo_interaction_ray.enabled = false
		randomize()

	radius = _calculate_player_radius()

	if standing_collision_shape.shape is BoxShape3D:
		standing_height = standing_collision_shape.shape.size.y
	elif (
		standing_collision_shape.shape is CylinderShape3D
		or standing_collision_shape.shape is CapsuleShape3D
	):
		standing_height = standing_collision_shape.shape.height

	if crouching_collision_shape.shape is BoxShape3D:
		crouching_height = crouching_collision_shape.shape.size.y
	elif (
		crouching_collision_shape.shape is CylinderShape3D
		or crouching_collision_shape.shape is CapsuleShape3D
	):
		crouching_height = crouching_collision_shape.shape.height

	ledge_climbing_shapecast.add_exception(self)

	ledge_climbing_shapecast_initial_position = ledge_climbing_shapecast.position

	if ledge_climbing_shapecast.shape is BoxShape3D:
		ledge_climbing_shapecast_height = ledge_climbing_shapecast.shape.size.y
	elif (
		ledge_climbing_shapecast.shape is CylinderShape3D
		or ledge_climbing_shapecast.shape is CapsuleShape3D
	):
		ledge_climbing_shapecast_height = ledge_climbing_shapecast.shape.height

	crouch_shapecast.add_exception(self)

	setup_attributes_and_currencies()
	setup_elements()
	if actor_elements:
		actor_elements.stunned.connect(_on_element_stunned)

	# Sample environment casts at the pre-movement pose, as the chart did.
	crouch_shapecast.process_physics_priority = process_physics_priority - 1
	swimming_head_shapecast.process_physics_priority = process_physics_priority - 1
	motor = CharacterMotor.new()
	motor.state = _motion
	motor.name = "CharacterMotor"
	add_child(motor)
	motor.bind_body(self, standing_collision_shape, capture_movement_profile(), movement_layout)
	motor.eye_anchor = _aim
	var locomotion := LegacyMotorRig.new()
	locomotion.bind_rig(self)
	motor.extension = locomotion
	_initialize_state_chart()
	if is_local_presentation:
		_reload_options()
		CogitoSceneManager.sit_requested.connect(_on_sit_requested)
		CogitoSceneManager.stand_requested.connect(_on_stand_requested)
		CogitoSceneManager.seat_move_requested.connect(_on_seat_move_requested)

	CogitoGlobals.debug_log(
		is_logging, "cogito_player.gd", "Player has no reference to pause menu."
	)

	if is_local_presentation:
		if _has_slide:
			call_deferred("slide_audio_init")
		call_deferred("swim_audio_init")

	if is_local_presentation:
		Input.mouse_mode = gameplay_mouse_mode
		InputRouter.active_changed.connect(_on_input_owner_changed)
		InputRouter.push(on_input)


func _exit_tree() -> void:
	if authority_movement:
		authority_movement.unbind(self)
	if is_local_presentation:
		InputRouter.active_changed.disconnect(_on_input_owner_changed)
		InputRouter.remove(on_input)


func neutral_command(sequence: int) -> ActorCommand:
	var command: ActorCommand
	if owner_prediction:
		command = owner_prediction.sample_command(sequence)
		command.yaw = body.rotation.y
		command.pitch = head.rotation.x
	else:
		command = super.neutral_command(sequence)
	command.neck_yaw = neck.rotation.y
	command.toggle_crouch = toggle_crouch
	return command


## The animated eye transform is also available on an avatar without a viewport camera.
func get_aim_transform() -> Transform3D:
	if owner_prediction and owner_prediction.active:
		return owner_prediction.aim_transform()
	if (
		authority_movement
		and current_moving_state in [MovingState.ROLLING, MovingState.LEDGE_CLIMBING]
	):
		return head.global_transform
	return motor.simulation_eye


func _on_input_owner_changed(active_owner: Object) -> void:
	_input_suspended = active_owner != self
	if input_source is ActorCommandSampler:
		input_source.set_active(not _input_suspended)
	if not _input_suspended or not is_node_ready():
		return
	current_command = neutral_command(last_consumed_sequence)
	current_command.has_control = false
	player_interaction_component.release_held_actions()
	var hud := player_hud as CogitoPlayerHudManager
	if hud and hud.hold_ui and hud.hold_ui.is_holding:
		hud.hold_ui.stop_holding()


## Capture on demand at a tick boundary. The live chart remains the owner of its state.
func capture_movement_state(state: MotorState = null) -> MotorState:
	if not state:
		state = MotorState.new()
	else:
		state.support_key = 0
		state.support_velocity = Vector3.ZERO
		state.support_local = Vector3.ZERO
		state.roll_ticks = 0
		state.ledge_key = 0
		state.ledge_target = Vector3.ZERO
		state.ledge_stage = MotorState.LedgeStage.RISE
		state.regen_remaining = 0.0
	var stamina := stamina_attribute as CogitoStaminaAttribute
	state.transform = transform
	state.body_basis = body.global_transform.basis
	state.body_yaw = body.rotation.y
	state.neck_yaw = neck.rotation.y
	state.head_pitch = head.rotation.x
	state.requested_velocity = _motion.requested_velocity
	state.velocity = velocity
	state.main_velocity = main_velocity
	state.last_velocity = last_velocity
	state.direction = direction
	state.input_direction = input_direction
	state.current_speed = current_speed
	state.current_lerp_speed = current_lerp_speed
	state.gravity = gravity
	state.gravity_vector = gravity_vector
	state.gravity_vec = gravity_vec
	state.on_floor = movement_grounded()
	state.floor_normal = movement_floor_normal() if state.on_floor else Vector3.ZERO
	state.on_wall = is_on_wall()
	state.wall_normal = get_wall_normal() if state.on_wall else Vector3.ZERO
	state.on_ceiling = is_on_ceiling()
	if authority_movement and authority_movement.contacts:
		var contact := authority_movement.contacts
		state.support_key = contact.support_key
		state.support_local = contact.support_local
		state.support_velocity = contact.support_velocity
		state.wall_normal = contact.wall_normal
		state.on_wall = contact.wall_normal != Vector3.ZERO
		state.on_ceiling = contact.ceiling
	elif authority_movement and current_moving_state == MovingState.LEDGE_CLIMBING:
		state.support_key = _motion.support_key
		state.support_local = _motion.support_local
		state.support_velocity = _motion.support_velocity
	state.head_offset = head_offset
	state.air_steps_enabled = is_enabled_stair_stepping_in_air
	state.mode = current_moving_state as MotorState.Mode
	state.posture = current_body_posture_state as MotorState.Posture
	state.standing_shape = not standing_collision_shape.disabled
	state.crouching_shape = not crouching_collision_shape.disabled
	state.cast_enabled = crouch_shapecast.enabled
	state.cast_blocked = crouch_shapecast.is_colliding()
	state.try_crouch = try_crouch
	state.head_position = head.position
	state.eye_position = eyes.position
	state.jump_target_speed = jump_target_speed
	state.is_jumping_started = is_jumping_started
	state.is_in_air = is_in_air
	state.was_in_air = was_in_air
	state.was_jumping = was_jumping
	state.was_sprinting = was_sprinting
	state.is_sprinting_in_airborne = is_sprinting_in_airborne
	state.was_standing = was_standing
	if current_moving_state == MovingState.ROLLING:
		state.roll_ticks = _motion.roll_ticks
	if current_moving_state == MovingState.LEDGE_CLIMBING:
		state.ledge_target = _motion.ledge_target
		state.ledge_stage = _motion.ledge_stage
		state.ledge_key = _motion.ledge_key
	state.was_sliding = was_sliding
	state.jumped_from_slide = jumped_from_slide
	state.jumped_from_crouch = jumped_from_crouch
	state.bunny_hop_speed = bunny_hop_speed if _has_bunny_hop else 0.0
	state.slide_vector = slide_vector
	state.slide_remaining = sliding_timer.time_left if sliding_timer else 0.0
	state.jump_remaining = jump_timer.time_left
	state.slide_stopped = not sliding_timer or sliding_timer.is_stopped()
	state.jump_stopped = jump_timer.is_stopped()
	state.is_sitting = is_sitting
	state.on_ladder = on_ladder
	state.ladder_contact = _motion.ladder_contact
	state.ladder_ticks = _motion.ladder_ticks
	state.submerged = _motion.submerged
	state.swim_depth = _motion.swim_depth
	state.was_swimming = was_in_swimming_state
	state.crouched_before_swim = was_in_crouching_state_before_swim
	state.has_control = current_command.has_control
	state.speed_multiplier = get_element_speed_multiplier()
	state.jump_allowed = not actor_elements or actor_elements.can_jump()
	state.posture_locked = is_movement_locked_by_elements()
	state.has_stamina = stamina_attribute != null
	state.stamina = stamina_attribute.value_current if stamina_attribute else 0.0
	state.regen_active = stamina.is_regenerating if stamina else false
	state.regen_stopped = true
	if stamina and stamina.regen_timer:
		state.regen_remaining = stamina.regen_timer.time_left
		state.regen_stopped = stamina.regen_timer.is_stopped()
	state.previous_y = stamina.last_y if stamina else 0.0
	return state


func uses_volume_queries() -> bool:
	return (
		authority_movement != null
		and (
			is_sitting
			or is_dead
			or current_moving_state == MovingState.LEDGE_CLIMBING
			or authority_movement.supports_volumes(self)
		)
	)


func movement_grounded() -> bool:
	if owner_prediction and owner_prediction.active:
		return owner_prediction.state.on_floor
	if authority_movement and authority_movement.contacts:
		return authority_movement.contacts.floor_normal != Vector3.ZERO
	return is_on_floor()


func movement_floor_normal() -> Vector3:
	if owner_prediction and owner_prediction.active:
		return owner_prediction.state.floor_normal
	if authority_movement and authority_movement.contacts:
		return authority_movement.contacts.floor_normal
	return get_floor_normal()


## An inherited or custom prefab opts in by overriding this method with its matched tuning.
func authority_movement_profile() -> LegacyLocomotionSettings:
	if get_script().resource_path != "res://addons/cogito/CogitoObjects/cogito_player_advanced.gd":
		return null
	if scene_file_path != "res://addons/cogito/PackedScenes/cogito_player_advanced.tscn":
		return null
	return capture_movement_profile()


func capture_movement_profile() -> LegacyLocomotionSettings:
	var profile := LegacyLocomotionSettings.new()
	profile.landing_enabled = landing_enabled
	profile.posture_enabled = _has_posture
	profile.bunny_hop_enabled = _has_bunny_hop
	profile.slide_enabled = _has_slide
	profile.stairs_enabled = _has_stairs
	profile.admit_without_spend = _admit_without_spend
	profile.crouch_wire = _crouch_wire
	profile.sprint_wire = _sprint_wire
	profile.min_speed = min_speed
	profile.max_speed = max_speed
	profile.walking_speed = walking_speed
	profile.sprinting_speed = sprinting_speed
	profile.crouching_speed = crouching_speed
	profile.ladder_speed = ladder_speed
	profile.ladder_sprint_speed = ladder_sprint_speed
	profile.can_sprint_on_ladder = can_sprint_on_ladder
	profile.ladder_cooldown = ladder_cooldown
	profile.ladder_jump_scale = LADDER_JUMP_SCALE
	profile.swimming_speed = swimming_speed
	profile.water_gravity = water_gravity_coefficient
	profile.auto_stand_after_swim = auto_stand_after_swim
	profile.lerp_speed = lerp_speed
	profile.air_lerp_speed = air_lerp_speed
	profile.crouching_depth = crouching_depth
	profile.jump_velocity = jump_velocity
	profile.crouch_jump_velocity = crouch_jump_velocity
	profile.platform_on_leave = platform_on_leave
	profile.can_crouch_jump = can_crouch_jump
	profile.can_bunnyhop = can_bunnyhop
	profile.bunny_hop_acceleration = bunny_hop_acceleration
	profile.bunny_hop_wall_slide_angle = bunny_hop_wall_slide_angle
	profile.sliding_speed = sliding_speed
	profile.slide_jump_mod = slide_jump_mod
	profile.landing_min_velocity = landing_min_velocity
	profile.landing_min_roll_velocity = landing_min_roll_velocity
	profile.free_fall_min_velocity = free_fall_min_velocity
	profile.free_fall_die_velocity = free_fall_min_die_velocity
	profile.fall_damage_threshold = fall_damage_threshold
	profile.fall_damage = fall_damage
	profile.disable_roll_anim = disable_roll_anim
	profile.roll_duration_ticks = _roll_duration
	profile.climb_speed = climbing_speed
	profile.standing_height = standing_height
	profile.crouching_height = crouching_height
	profile.crouching_center = crouching_collision_shape.position
	profile.head_clearance = min_free_space_above_head
	profile.auto_stand_after_climb = auto_stand_after_climb
	profile.landing_threshold = landing_threshold
	profile.step_height_default = step_height_default
	profile.step_height_in_air_default = step_height_in_air_default
	profile.step_max_slope_degree = step_max_slope_degree
	profile.step_height_camera_lerp = step_height_camera_lerp
	profile.step_check_count = _stair_probe_count
	profile.wall_margin = _stair_wall_margin
	profile.step_down_margin = _stair_down_margin
	profile.speed_clamp_after_jump_coefficient = _stair_damping
	profile.slide_duration = sliding_timer.wait_time if sliding_timer else 0.0
	profile.jump_cooldown = jump_timer.wait_time
	profile.jump_cost = stamina_attribute.jump_exhaustion if stamina_attribute else 0.0
	var stamina := stamina_attribute as CogitoStaminaAttribute
	if stamina:
		profile.run_exhaustion_speed = stamina.run_exhaustion_speed
		profile.uphill_run_exhaustion_max_speed = stamina.uphill_run_exhaustion_max_speed
		profile.downhill_run_exhaustion_max_speed = stamina.downhill_run_exhaustion_max_speed
		profile.step_slope_multiplier = stamina.step_slope_multiplier
		profile.stamina_regen_speed = stamina.stamina_regen_speed
		profile.regenerate_after = stamina.regenerate_after
		profile.use_floor_slope_for_run_exhaustion = stamina.use_floor_slope_for_run_exhaustion
		profile.value_max = stamina.value_max
	return profile


func create_new_state() -> CogitoPlayerState:
	return CogitoPlayerAdvancedState.new()


func slide_audio_init():
	slide_audio_player = create_slide_audio_player()


func create_slide_audio_player() -> AudioStreamPlayer3D:
	var player := AudioStreamPlayer3D.new()
	player.stream = slide_sound
	player.bus = OptionsConstants.SFX_BUS_NAME
	add_child(player)
	return player


func swim_audio_init():
	#setup sound effect for swimming
	swim_under_water_audio_player = AudioStreamPlayer3D.new()
	swim_under_water_audio_player.stream = swim_under_water_sound
	swim_under_water_audio_player.bus = OptionsConstants.SFX_BUS_NAME
	add_child(swim_under_water_audio_player)


# reload options user may have changed while paused.
func _reload_options():
	var err = config.load(OptionsConstants.CONFIG_FILE_NAME)
	if err == 0:
		CogitoGlobals.debug_log(is_logging, "cogito_player.gd", "Options reloaded.")

		headbobble = config.get_value(
			OptionsConstants.SECTION_NAME, OptionsConstants.HEAD_BOBBLE_KEY, 1
		)
		mouse_sens = config.get_value(
			OptionsConstants.SECTION_NAME, OptionsConstants.MOUSE_SENS_KEY, 0.25
		)
		invert_y_axis = config.get_value(
			OptionsConstants.SECTION_NAME, OptionsConstants.INVERT_VERTICAL_AXIS_KEY, true
		)
		toggle_crouch = config.get_value(
			OptionsConstants.SECTION_NAME, OptionsConstants.TOGGLE_CROUCHING_KEY, true
		)
		joy_h_sens = config.get_value(
			OptionsConstants.SECTION_NAME, OptionsConstants.GP_LOOKSENS_KEY, 2
		)
		joy_v_sens = config.get_value(
			OptionsConstants.SECTION_NAME, OptionsConstants.GP_LOOKSENS_KEY, 2
		)


# Signal from Pause Menu
func _on_pause_menu_resume() -> void:
	_reload_options()
	if network_movement_only and is_dead:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif not network_movement_only and not CogitoNet.is_online():
		resume()


func _on_pause_menu_pause() -> void:
	if not network_movement_only and not CogitoNet.is_online():
		pause()


func pause() -> void:
	state_chart.send_event("pause")


func resume() -> void:
	is_in_unpausable_state = false
	is_in_interaction_state = true
	state_chart.send_event("resume")


## Compatibility entry point for InputRouter and custom local input callers.
func on_input(event: InputEvent) -> void:
	if is_local_presentation and input_source is LegacyActorControls:
		input_source.on_input(self, event)
	elif is_local_presentation and input_source is ActorCommandSampler:
		input_source.collect(event)


func _handle_menu() -> void:
	if CogitoSceneManager.is_currently_loading:
		return

	# Behaviour when pressing ESC/menu while external UI is open (Readables, Keypad, etc)
	if is_showing_ui:
		menu_pressed.emit(player_interaction_component)
	elif (network_movement_only and is_dead) or (not is_in_unpausable_state and not is_dead):
		if not currently_tweening or is_dead:
			if pause_menu:
				var current_pause_menu = pause_menu.instantiate()
				current_pause_menu.pause_menu_closed.connect(_on_pause_menu_resume)
				current_pause_menu.pause_menu_opened.connect(_on_pause_menu_pause)
				add_child(current_pause_menu)
			else:
				(
					CogitoGlobals
					. debug_log(
						true,
						"cogito_player_advanced",
						"Unable to open Pause Menu! Player has no reference to a Pause Menu PackedScene!"
					)
				)
		else:
			player_interaction_component.send_hint(null, "Wait until I’m seated or standing")


## Notifies first-person wieldables of immediate look motion.
func report_mouse_movement(movement: Vector2) -> void:
	mouse_movement.emit(movement)


## Passes a local presentation event to the configured quickslot views.
func handle_quickslot_input(event: InputEvent) -> void:
	var fp_hud: CogitoPlayerHudManager = player_hud as CogitoPlayerHudManager
	if (
		fp_hud
		and fp_hud.inventory_interface
		and fp_hud.inventory_interface.quick_slots
		and can_act()
	):
		fp_hud.inventory_interface.quick_slots.on_input(event)


## A stun ends held wieldable actions (e.g. automatic fire).
func _on_element_stunned() -> void:
	var wieldables_handler := player_interaction_component.wieldables
	if wieldables_handler.primary_action_held:
		wieldables_handler.primary_action_held = false
		if wieldables_handler.is_wielding and !player_interaction_component.carrying.is_carrying:
			wieldables_handler.attempt_action_primary(true)


## True while an element state (frozen, stunned) keeps the player from moving, crouching or
## climbing.
func is_movement_locked_by_elements() -> bool:
	return actor_elements != null and actor_elements.is_movement_locked()


func get_params(transform3d, motion):
	var params: PhysicsTestMotionParameters3D = _params
	params.from = transform3d
	params.motion = motion
	params.recovery_as_collision = true
	return params


func test_motion(transform3d: Transform3D, motion: Vector3) -> bool:
	return PhysicsServer3D.body_test_motion(
		self_rid, get_params(transform3d, motion), test_motion_result
	)


## The local sampler uses the same free-look rule as the animation.
func free_look_requested(command: ActorCommand) -> bool:
	return (
		command.is_held(LegacyActorInput.wire(&"view_free_look"))
		or (sliding_timer and not sliding_timer.is_stopped())
		or current_moving_state == MovingState.ROLLING
	)


func _free_look(delta):
	if free_look_requested(current_command):
		is_free_looking = true
		if not sliding_timer or sliding_timer.is_stopped():
			eyes.rotation.z = -deg_to_rad(neck.rotation.y * free_look_tilt_amount)
		else:
			eyes.rotation.z = lerp(eyes.rotation.z, deg_to_rad(4.0), delta * lerp_speed)
	else:
		is_free_looking = false
		eyes.rotation.z = lerp(eyes.rotation.z, 0.0, delta * lerp_speed)


func _stair_handling(delta):
	if not _has_stairs:
		return
	if not is_jumping_started and movement_grounded():
		is_jumping_started = false
		is_in_air = false
	else:
		is_in_air = true

	var step_result: MotorStepResult = MotorStepResult.new()

	_stair_settings.step_max_slope_degree = step_max_slope_degree
	var hull := (
		crouching_collision_shape if standing_collision_shape.disabled else standing_collision_shape
	)
	var height := StairStepRule.search_height(
		is_in_air, is_enabled_stair_stepping_in_air, step_height_default, step_height_in_air_default
	)
	var is_step := _stair_probe.sample(
		get_rid(),
		hull,
		_stair_origin(),
		main_velocity * delta,
		height,
		not is_jumping_started and movement_grounded(),
		_stair_settings,
		step_result
	)

	if is_step:
		var is_enabled_stair_stepping: bool = true
		if step_result.is_step_up and is_in_air and not is_enabled_stair_stepping_in_air:
			is_enabled_stair_stepping = false

		if is_enabled_stair_stepping:
			_stair_offset = step_result.diff_position
			head_offset = step_result.diff_position
			head.position -= head_offset
			head.position.y = lerp(head.position.y, 0.0, delta * step_height_camera_lerp)  #TODO * 10
	else:
		head_offset = head_offset.lerp(Vector3.ZERO, delta * lerp_speed)
		#head.position.y = lerp(head.position.y, 0.0, delta * step_height_camera_lerp)

	if (
		is_step
		and StairStepRule.damp_momentum(
			step_result.is_step_up,
			is_enabled_stair_stepping_in_air,
			is_in_air,
			direction,
			step_result.normal
		)
	):
		main_velocity *= _stair_damping
		gravity_vec *= _stair_damping

	if is_jumping_started:
		is_jumping_started = false
		is_in_air = true


# move_and_slide carries the rider through this displacement. Probe for stairs
# from the carried position so the floor itself never lowers or raises the head.
func _stair_origin() -> Transform3D:
	var origin := motor.sweep_origin()
	if is_instance_valid(_slide_floor) and _slide_floor.solo_slide and is_on_floor():
		origin.origin += _slide_floor.slide_displacement
	return origin


func _on_sliding_timer_timeout():
	is_free_looking = false


func present_roll_ticks(ticks: int, duration: int) -> void:
	if not animation_player.has_animation(&"roll"):
		return
	if animation_player.current_animation != &"roll":
		animation_player.play(&"roll", -1.0, 0.0)
	var phase := LandingRollRule.phase(ticks, duration)
	animation_player.seek(phase * animation_player.get_animation(&"roll").length, true)


func reset_roll_presentation() -> void:
	if animation_player.current_animation == &"roll":
		animation_player.play(&"RESET")
		animation_player.advance(0.0)
		animation_player.stop()


func _on_animation_player_animation_finished(anim_name):
	if landing_enabled and not authority_movement and not owner_prediction:
		is_roll_animation_finished = anim_name == "roll"


func _move_body() -> void:
	var offset := _stair_offset
	_stair_offset = Vector3.ZERO
	if network_movement_only:
		authority_solve_count += 1
		if authority_movement:
			authority_movement.contacts = null
			if authority_movement.handoff_support:
				var floors := platform_floor_layers
				var walls := platform_wall_layers
				platform_floor_layers = 0
				platform_wall_layers = 0
				motor.commit_slide(offset)
				platform_floor_layers = floors
				platform_wall_layers = walls
				authority_movement.handoff_support = false
				return
	motor.commit_slide(offset)
	if not network_movement_only:
		_track_slide_floor()


func _track_slide_floor() -> void:
	if not is_on_floor():
		_slide_floor = null
		return
	for index in get_slide_collision_count():
		var hit := get_slide_collision(index)
		if hit.get_normal().dot(up_direction) > cos(floor_max_angle):
			var door := hit.get_collider() as CogitoDoor
			_slide_floor = door if door and door.door_type == CogitoDoor.DoorType.SLIDING else null
			return


func _clear_slide_eye_offset() -> void:
	if _slide_eye_offset != Vector3.ZERO:
		eyes.position -= _slide_eye_offset
		_slide_eye_offset = Vector3.ZERO


## Only a rider on a sliding door works here; subclasses may extend _process freely.
func _process(_delta: float) -> void:
	if _slide_eye_offset == Vector3.ZERO and not _slide_floor:
		return
	_clear_slide_eye_offset()
	if is_instance_valid(_slide_floor) and _slide_floor.solo_slide:
		var visual := _slide_floor.solo_slide.shown.origin - _slide_floor.global_position
		_slide_eye_offset = head.global_basis.inverse() * visual
		eyes.position += _slide_eye_offset


func apply_external_force(force_vector: Vector3, source: Node = null):
	if CogitoProperties.is_client_copy(self):
		return
	if authority_movement:
		var world: Node = player_interaction_component.network_interactions.world
		authority_movement.impulses.add(world.support_tick + 1, force_vector, source)
	else:
		super.apply_external_force(force_vector)


func override_gravity(_external_gravity_force: float, _external_gravity_vector: Vector3):
	CogitoGlobals.debug_log(
		true,
		"cogito_player.gd",
		(
			"override gravity with "
			+ str(_external_gravity_force)
			+ ", "
			+ str(_external_gravity_vector)
		)
	)
	gravity = _external_gravity_force
	gravity_vector = _external_gravity_vector

	gravity_vec = gravity_vector * gravity
	if authority_movement:
		gravity_vec = MotorStepRule.gravity_delta(
			gravity_vector, gravity, get_physics_process_delta_time()
		)
		return
	velocity += gravity_vec
	motor.queue_motion(velocity * get_physics_process_delta_time())


func _on_player_state_loaded():
	#TODO - reset look on load if needed
	#self.global_transform.basis = Basis()
	#neck.global_transform.basis = Basis()
	pass


func _physics_process(delta):
	_clear_slide_eye_offset()
	if owner_prediction and not is_dead:
		owner_prediction.begin_tick()
	var next_sequence := last_consumed_sequence + 1
	var command: ActorCommand
	if _input_suspended:
		command = neutral_command(next_sequence)
		command.has_control = false
	else:
		command = input_source.sample(self, next_sequence)
	if network_movement_only and is_dead:
		if (
			is_local_presentation
			and command
			and LegacyActorInput.wire(&"menu_toggle") in command.edges
		):
			_handle_command_edge(LegacyActorInput.wire(&"menu_toggle"), 0)
		return
	if network_input_blocked and command:
		command = neutral_command(command.sequence)
		command.has_control = false
	if not command and network_movement_only:
		current_command = neutral_command(last_consumed_sequence)
		current_command.has_control = false
	if command and command.sequence > last_consumed_sequence:
		current_command = command
		last_consumed_sequence = command.sequence
		body.rotation.y = command.yaw
		head.rotation.x = clampf(command.pitch, -PI / 2.0, PI / 2.0)
		neck.rotation.y = command.neck_yaw
		if owner_prediction:
			owner_prediction.sync_eye()
		if network_movement_only and current_seat:
			player_interaction_component.network_interactions.get_parent().seats.clamp_look(self)
		if network_movement_only and is_local_presentation:
			network_action_sequence = command.sequence
		for index in command.edges.size():
			_handle_command_edge(command.edges[index], index)
			if current_command != command:
				break  # Opening a menu transferred input while consuming this frame.
		if network_movement_only and is_local_presentation:
			network_action_sequence = -1
	_free_look(delta)
	# Solo carry uses this tick's look and the eye before the motor moves the body.
	if _solo_interaction_ray and _solo_interaction_ray.can_process():
		_solo_interaction_ray.force_raycast_update()
	if state_chart.can_process() or authority_movement:
		motor.tick(current_command, delta)
		if (
			not _has_posture
			and not is_sitting
			and not crouching_collision_shape.disabled
			and current_moving_state not in [MovingState.SWIMMING, MovingState.LEDGE_CLIMBING]
			and (
				not authority_movement
				or authority_movement.committed_tick != Engine.get_physics_frames()
			)
		):
			crouch_shapecast.force_shapecast_update()
			if not crouch_shapecast.is_colliding():
				motor.select_hulls(standing_collision_shape, true, crouching_collision_shape, false)


func _handle_command_edge(edge: int, index: int) -> void:
	var action := edge & ~ActorCommand.RELEASE
	var pressed := (edge & ActorCommand.RELEASE) == 0
	if network_movement_only and is_dead:
		if is_local_presentation and pressed and action == LegacyActorInput.wire(&"menu_toggle"):
			_handle_menu()
		return
	if (
		action <= LegacyActorInput.wire(&"movement_backward")
		and pressed
		and actor_elements
		and actor_elements.is_frozen()
	):
		actor_elements.struggle()
	if (
		action == _crouch_wire
		and pressed
		and current_command.toggle_crouch
		and not is_movement_locked_by_elements()
	):
		if current_moving_state not in [MovingState.SWIMMING, MovingState.LEDGE_CLIMBING]:
			try_crouch = MotorPostureRule.latch(try_crouch, true, false, true)
	if network_movement_only:
		if (
			is_local_presentation
			and (
				action
				in [
					LegacyActorInput.wire(&"interaction_use"),
					LegacyActorInput.wire(&"interaction_use_alternate")
				]
			)
		):
			var intent := InputEventAction.new()
			intent.action = LegacyActorInput.layout().input_by_wire[action]
			intent.pressed = pressed
			player_interaction_component.on_action_input(intent)
		if (
			is_local_presentation
			and pressed
			and action == LegacyActorInput.wire(&"inventory_open")
			and not is_dead
		):
			player_hud.set_inventory_visibility(true)
		elif is_local_presentation and pressed and action == LegacyActorInput.wire(&"menu_toggle"):
			_handle_menu()
		elif is_local_presentation and input_source is ActorCommandSampler:
			var local_event := (input_source as ActorCommandSampler).view_event(index)
			if local_event:
				handle_quickslot_input(local_event)
		if action == LegacyActorInput.wire(&"movement_jump") and pressed:
			current_command.held |= 1 << LegacyActorInput.wire(&"movement_jump")
		return
	var event := InputEventAction.new()
	event.action = LegacyActorInput.layout().input_by_wire[action]
	event.pressed = pressed
	if can_act() or not pressed:
		player_interaction_component.on_action_input(event)
	if not is_local_presentation:
		return
	if pressed and action == LegacyActorInput.wire(&"menu_toggle"):
		_handle_menu()
	elif pressed and action == LegacyActorInput.wire(&"inventory_open") and not is_dead:
		player_hud.set_inventory_visibility(true)
	var view_event := event as InputEvent
	if input_source is ActorCommandSampler:
		view_event = input_source.view_event(index)
	if view_event:
		handle_quickslot_input(view_event)
	if not pressed and player_hud is CogitoPlayerHudManager:
		var hud := player_hud as CogitoPlayerHudManager
		if hud.hold_ui:
			hud.hold_ui.release_action(event.action)


#region State Chart
func _initialize_state_chart():
	state_chart.set_expression_property("on_ladder", on_ladder)
	state_chart.set_expression_property("is_sitting", is_sitting)
	state_chart.set_expression_property("is_crouch_shapecast_colliding", false)

	for node_path in no_pause_menu_states:
		var state = get_node(node_path)
		state.state_entered.connect(func(): is_in_unpausable_state = true)
		state.state_exited.connect(func(): is_in_unpausable_state = false)

	for node_path in no_interaction_states:
		var state = get_node(node_path)
		state.state_entered.connect(func(): is_in_interaction_state = false)
		state.state_exited.connect(func(): is_in_interaction_state = true)


func is_in_crouching_state():
	return current_body_posture_state == BodyPostureState.CROUCHING


func is_in_sprinting_state():
	return current_moving_state == MovingState.SPRINTING


func _is_ledge_climbable() -> bool:
	if not input_direction:
		return false
	if is_movement_locked_by_elements():
		return false

	direction = (
		(body.global_transform.basis * Vector3(input_direction.x, 0, input_direction.y))
		. normalized()
	)

	if direction.dot(-body.global_basis.z) < 0.5:
		return false

	if current_moving_state != MovingState.SWIMMING and not can_climb_ledge:
		return false

	return probe_ledge(
		ledge_climbing_shapecast,
		ledge_climbing_shapecast_initial_position,
		-body.global_basis.z,
		current_moving_state == MovingState.SWIMMING,
		true
	)


## MotorPredictionController supplies a separate cast at the hypothetical pose. Only a live capture
## records a collider and climb target for the chart.
func probe_ledge(
	probe: ShapeCast3D,
	rest_position: Vector3,
	forward: Vector3,
	swimming: bool,
	commit: bool,
	observation: LedgeClimbObservation = null
) -> bool:
	probe.position = rest_position

	# Check ladder first because its priority is higher
	probe.global_position -= Vector3(0, ledge_climbing_shapecast_height, 0)
	probe.target_position = probe.global_basis.inverse() * (forward * radius)

	probe.collide_with_areas = true

	probe.force_shapecast_update()

	if probe.is_colliding():
		if probe.get_collider(0) is Ladder:
			return false

	probe.collide_with_areas = false

	probe.position = rest_position

	probe.target_position = Vector3.ZERO

	if swimming:
		probe.global_position -= Vector3(0, standing_height - crouching_height, 0)

	probe.force_shapecast_update()

	if probe.is_colliding():
		return false

	probe.target_position = Vector3(0, arm_length + min_free_space_above_head, 0)

	probe.force_shapecast_update()

	var collision_safe_fraction: float = 1.0

	if probe.is_colliding():
		collision_safe_fraction = probe.get_closest_collision_safe_fraction()

	probe.global_position += (
		Vector3(0, arm_length + min_free_space_above_head, 0) * collision_safe_fraction
	)
	probe.target_position = probe.global_basis.inverse() * (forward * radius)

	probe.force_shapecast_update()

	if probe.is_colliding():
		probe.position = rest_position

		if swimming:
			probe.global_position -= Vector3(0, standing_height - crouching_height, 0)

		probe.force_shapecast_update()

		if probe.is_colliding():
			return false

	probe.global_position += forward * radius
	probe.target_position = Vector3(
		0, -(arm_length + min_free_space_above_head) - (standing_height - min_climb_height), 0
	)

	probe.force_shapecast_update()

	if not probe.is_colliding():
		return false

	var collider := probe.get_collider(0)
	if observation:
		observation.shape_index = probe.get_collider_shape(0)
	if commit:
		ledge_collider = null
		# Warning: Don't use CSGs as moving platforms. It seems there is a bug in getting CSGs as collider
		if collider is not CSGPrimitive3D:
			ledge_collider = collider

	var collision_normal: Vector3 = probe.get_collision_normal(0)

	if not collision_normal.is_equal_approx(Vector3.UP):
		return false

	var collision_point = probe.get_collision_point(0)

	probe.global_position.y = collision_point.y + (crouching_height + min_free_space_above_head) / 2
	probe.target_position = Vector3.ZERO

	probe.force_shapecast_update()

	if probe.is_colliding():
		return false

	probe.global_position.y = collision_point.y + (crouching_height + min_free_space_above_head) / 2
	probe.target_position = probe.global_basis.inverse() * (forward * radius)

	probe.force_shapecast_update()

	if probe.is_colliding():
		return false

	var target := probe.global_position
	target.y = collision_point.y
	target += forward * radius / 2
	if commit:
		ledge_position = target
	if observation:
		observation.target = target
		observation.collider = collider as PhysicsBody3D

	# Keep the failed geometry checks as early exits for each stage of the probe.
	# gdlint: ignore=max-returns
	return true


func _can_jump() -> bool:
	var permitted := not is_sitting and (not actor_elements or actor_elements.can_jump())
	if not permitted:
		return false
	var affordable := SprintStaminaRule.jump_affordable(
		stamina_attribute != null,
		stamina_attribute.value_current if stamina_attribute else 0.0,
		stamina_attribute.jump_exhaustion if stamina_attribute else 0.0
	)
	var eligibility := JumpRule.eligibility(
		is_sitting,
		permitted,
		affordable,
		current_body_posture_state == BodyPostureState.CROUCHING,
		can_crouch_jump
	)
	if eligibility == JumpRule.Eligibility.EXHAUSTED:
		CogitoGlobals.debug_log(is_logging, "cogito_player.gd", "Not enough stamina to jump.")
	return eligibility == JumpRule.Eligibility.READY


func _handle_jump_on_platform():
	var platform_velocity := get_platform_velocity()
	if authority_movement and authority_movement.handoff_support:
		platform_velocity = authority_movement.handoff_velocity
	main_velocity += MotorStepRule.platform_takeoff(platform_velocity, platform_on_leave)


func _jump(_jump_target_speed) -> void:
	jump_target_speed = _jump_target_speed

	if current_command.is_held(_sprint_wire):
		was_sprinting = true
	else:
		was_sprinting = false

	jump_timer.start()  # prevent spam
	is_jumping_started = true
	is_in_air = false
	jumped_from_crouch = current_body_posture_state == BodyPostureState.CROUCHING

	var jump_vel := JumpRule.velocity(jumped_from_crouch, jump_velocity, crouch_jump_velocity)

	# If Stamina Component is used, this checks if there's enough stamina to jump and denies it if not.
	if stamina_attribute:
		decrease_attribute("stamina", stamina_attribute.jump_exhaustion)

	animation_player.play("jump")
	if is_local_presentation:
		CogitoAudio.play_sound(jump_sound)

	if current_moving_state != MovingState.LADDER_CLIMBING:
		main_velocity.y = jump_vel
	else:
		main_velocity.y = jump_vel * LADDER_JUMP_SCALE

	was_jumping = true
	jumped_from_slide = false

	_handle_jump_on_platform()

	state_chart.send_event("jump")


func _sliding_jump(_jump_target_speed) -> void:
	jump_target_speed = _jump_target_speed

	jump_timer.start()  # prevent spam
	is_jumping_started = true
	is_in_air = false
	jumped_from_crouch = current_body_posture_state == BodyPostureState.CROUCHING

	# If Stamina Component is used, this checks if there's enough stamina to jump and denies it if not.
	if stamina_attribute:
		decrease_attribute("stamina", stamina_attribute.jump_exhaustion)

	animation_player.play("jump")
	if is_local_presentation:
		CogitoAudio.play_sound(jump_sound)

	main_velocity.y = JumpRule.slide_velocity(jump_velocity, slide_jump_mod)

	was_jumping = true
	jumped_from_slide = true

	sliding_timer.stop()

	_handle_jump_on_platform()

	try_crouch = false
	state_chart.send_event("stand_up")
	state_chart.send_event("jump")


func _show_underwater_effect(show_effect: bool) -> void:
	if under_water_effect:
		under_water_effect.visible = show_effect


func _handle_swim_under_water_sounds():
	if not is_local_presentation:
		return
	_set_underwater_audio(is_head_in_water())


func _set_underwater_audio(submerged: bool) -> void:
	if submerged:
		if not swim_under_water_audio_player:
			swim_audio_init()

		if !swim_under_water_audio_player.playing:
			var audio_length: float = swim_under_water_audio_player.stream.get_length()
			swim_under_water_audio_player.play(randf_range(0, audio_length))
	else:
		if swim_under_water_audio_player:
			swim_under_water_audio_player.stop()


# To reduce artifacts when the camera moves in and out of the water
func _handle_eyes_position_in_water(delta):
	eyes.position.y = SwimRule.eye_height(eyes.position.y, is_head_in_water(), delta * lerp_speed)


#region Grounded State
func _on_grounded_on_pause_taken() -> void:
	if not is_dead:
		if current_moving_state == MovingState.SLIDING:
			was_sliding = true
	else:
		was_sliding = false


func set_landing_audio(vertical_velocity: float) -> void:
	var ratio: float = clamp(
		(vertical_velocity - min_landing_velocity) / (max_landing_velocity - min_landing_velocity),
		0.0,
		1.0
	)
	landing_volume = lerp(min_volume_db, max_volume_db, ratio)
	landing_pitch = lerp(max_pitch, min_pitch, ratio)


func _on_grounded_state_entered() -> void:
	current_lerp_speed = lerp_speed
	# Only trigger landing sound if the player was airborne and the velocity exceeds the threshold
	if landing_enabled and was_in_air and last_velocity.y < landing_threshold:
		set_landing_audio(last_velocity.y)
		# Play the landing sound
		_network_footstep(current_lerp_speed)
		if footstep_surface_detector and (not network_movement_only or is_local_presentation):
			footstep_surface_detector._play_interaction("landing", current_lerp_speed)
	was_in_air = false  # Reset airborne state


func finish_ground(delta: float) -> void:
	if is_sitting:
		return

	if not is_head_in_water():
		_show_underwater_effect(false)
	else:
		_show_underwater_effect(true)

	_handle_swim_under_water_sounds()

	if is_head_in_water():
		state_chart.send_event("swim")
		return

	if not is_on_floor():
		if current_moving_state == MovingState.SLIDING:
			was_sliding = true
		state_chart.send_event("airborne")
		return

	if current_moving_state == MovingState.ROLLING:
		return

	if not is_jumping_started:
		main_velocity.y = 0
		gravity_vec = Vector3.ZERO

	## Taking fall damage
	if fall_damage > 0 and last_velocity.y <= fall_damage_threshold:
		var damage_ratio: float = last_velocity.y / fall_damage_threshold
		decrease_attribute("health", int(fall_damage * damage_ratio))

	if landing_enabled:
		var landing := LandingRollRule.classify(
			last_velocity.y, landing_min_roll_velocity, landing_min_velocity
		)
		if LandingRollRule.starts(landing, disable_roll_anim):
			was_standing = _has_posture and current_body_posture_state == BodyPostureState.STANDING
			is_sprinting_in_airborne = false
			state_chart.send_event("roll")
			return
		if landing == LandingRollRule.Landing.LAND:
			animation_player.play("landing")

	if _has_slide and was_sliding and is_on_floor():
		state_chart.send_event("slide")
		return

	_ground_eye(delta)
	direction = MotorStepRule.heading(body.global_transform.basis, input_direction)
	_footstep_sounds_system()

	if (
		_has_slide
		and SlideRule.from_jump(
			was_jumping,
			jumped_from_slide,
			current_command.is_held(_sprint_wire),
			is_sprinting_in_airborne,
			current_body_posture_state == BodyPostureState.CROUCHING,
			jumped_from_crouch
		)
	):
		was_sprinting = false
		state_chart.send_event("slide")

	is_sprinting_in_airborne = false


func _ground_eye(delta: float) -> void:
	if current_moving_state != MovingState.SLIDING and input_direction != Vector2.ZERO:
		wiggle_vector.y = sin(wiggle_index)
		wiggle_vector.x = sin(wiggle_index / 2) + 0.5
		eyes.position.y = lerp(
			eyes.position.y, wiggle_vector.y * (wiggle_current_intensity / 2.0), delta * lerp_speed
		)
		eyes.position.x = lerp(
			eyes.position.x, wiggle_vector.x * wiggle_current_intensity, delta * lerp_speed
		)
	else:
		eyes.position.y = lerp(eyes.position.y, 0.0, delta * lerp_speed)
		eyes.position.x = lerp(eyes.position.x, 0.0, delta * lerp_speed)


## Submit a movement stimulus to the authoritative NPCs in this level.
func _network_footstep(speed: float) -> void:
	if network_movement_only and multiplayer.is_server():
		var endpoint := player_interaction_component.network_interactions
		if endpoint:
			endpoint.get_parent().npcs.noise(self, speed * 0.5)


func _footstep_sounds_system():
	# FOOTSTEP SOUNDS SYSTEM = CHECK IF ON GROUND AND MOVING
	if main_velocity.length() >= 0.2:
		if current_moving_state == MovingState.SLIDING:
			if (
				slide_audio_player
				and not slide_audio_player.playing
				and (not network_movement_only or is_local_presentation)
			):
				slide_audio_player.play()
		else:
			if slide_audio_player:
				slide_audio_player.stop()

			if can_play_footstep && wiggle_vector.y > 0.9:
				_network_footstep(main_velocity.length())
				can_play_footstep = false
				if (
					not footstep_surface_detector
					or (network_movement_only and not is_local_presentation)
				):
					return
				#dynamic volume for footsteps
				if current_moving_state == MovingState.WALKING:
					footstep_surface_detector.volume_db = walk_volume_db
				elif current_moving_state == MovingState.SNEAKING:
					footstep_surface_detector.volume_db = crouch_volume_db
				elif current_moving_state == MovingState.SPRINTING:
					footstep_surface_detector.volume_db = sprint_volume_db
				footstep_surface_detector._play_interaction("footstep", main_velocity.length())

			if !can_play_footstep && wiggle_vector.y < 0.9:
				can_play_footstep = true


#endregion


#region Idle State
func _on_idle_state_entered() -> void:
	current_moving_state = MovingState.IDLE


func _on_idle_state_exited() -> void:
	current_moving_state = MovingState.UNDEFINED


func _on_idle_state_physics_processing(_delta: float) -> void:
	if not main_velocity.is_equal_approx(Vector3.ZERO):
		if current_body_posture_state == BodyPostureState.CROUCHING:
			state_chart.send_event("sneak")
			return
		state_chart.send_event("walk")
		return

	if current_command.is_held(LegacyActorInput.wire(&"movement_jump")) and jump_timer.is_stopped():
		if not _can_jump():
			return

		_jump(walking_speed)


#endregion


#region Walking State
func _on_walking_state_entered() -> void:
	current_moving_state = MovingState.WALKING


func _on_walking_state_exited() -> void:
	current_moving_state = MovingState.UNDEFINED


func _read_speed_inputs() -> void:
	_motion.current_speed = current_speed
	_motion.bunny_hop_speed = bunny_hop_speed
	_motion.jump_target_speed = jump_target_speed
	_speed_profile.walking_speed = walking_speed
	_speed_profile.sprinting_speed = sprinting_speed
	_speed_profile.crouching_speed = crouching_speed
	_speed_profile.lerp_speed = lerp_speed
	_speed_profile.can_bunnyhop = can_bunnyhop


func _speed_for(mode: MotorState.Mode, delta: float) -> float:
	_read_speed_inputs()
	return GroundMovementRule.speed(
		mode,
		_motion,
		_speed_profile.walking_speed,
		_speed_profile.sprinting_speed,
		_speed_profile.crouching_speed,
		_speed_profile.can_bunnyhop,
		_speed_profile.lerp_speed,
		delta
	)


func _on_walking_state_physics_processing(delta: float) -> void:
	if current_body_posture_state == BodyPostureState.CROUCHING:
		state_chart.send_event("sneak")
		return

	if SprintStaminaRule.can_start_sprint(
		on_ladder,
		current_command.is_held(_sprint_wire),
		stamina_attribute != null,
		stamina_attribute.value_current if stamina_attribute else 0.0,
		_admit_without_spend
	):
		state_chart.send_event("sprint")
		return

	current_speed = _speed_for(MotorState.Mode.WALKING, delta)
	wiggle_current_intensity = wiggle_on_walking_intensity * headbobble
	wiggle_index += wiggle_on_walking_speed * delta

	if main_velocity.is_equal_approx(Vector3.ZERO):
		state_chart.send_event("idle")

	if current_command.is_held(LegacyActorInput.wire(&"movement_jump")) and jump_timer.is_stopped():
		if not _can_jump():
			return

		#current_speed = walking_speed
		_jump(walking_speed)


#endregion


#region Sprinting State
func _on_sprinting_state_entered() -> void:
	current_moving_state = MovingState.SPRINTING


func _on_sprinting_state_exited() -> void:
	current_moving_state = MovingState.UNDEFINED


func _on_sprinting_state_physics_processing(delta: float) -> void:
	if current_command.is_held(_sprint_wire):
		var eligibility := SprintStaminaRule.sprint(
			stamina_attribute != null, stamina_attribute.value_current if stamina_attribute else 0.0
		)
		if eligibility != SprintStaminaRule.Sprint.EMPTY:
			if eligibility == SprintStaminaRule.Sprint.LOW:
				if _has_bunny_hop:
					bunny_hop_speed = sprinting_speed
				state_chart.send_event("walk")
				return

			if !current_command.is_held(LegacyActorInput.wire(&"movement_jump")):
				if can_bunnyhop:
					bunny_hop_speed = sprinting_speed
				current_speed = _speed_for(MotorState.Mode.SPRINTING, delta)

			wiggle_current_intensity = wiggle_on_sprinting_intensity * headbobble
			wiggle_index += wiggle_on_sprinting_speed * delta

		if (
			current_command.is_held(LegacyActorInput.wire(&"movement_jump"))
			and jump_timer.is_stopped()
		):
			_read_speed_inputs()
			_speed_profile.bunny_hop_acceleration = bunny_hop_acceleration
			_speed_profile.max_speed = max_speed
			if _has_bunny_hop:
				BunnyHopRule.sprint_takeoff(
					_motion,
					_speed_profile.sprinting_speed,
					_speed_profile.bunny_hop_acceleration,
					_speed_profile.max_speed,
					_speed_profile.can_bunnyhop,
					_speed_profile.lerp_speed,
					delta,
					_motion
				)
				bunny_hop_speed = _motion.bunny_hop_speed
			current_speed = _motion.current_speed

			if not _can_jump():
				if _has_bunny_hop:
					bunny_hop_speed = sprinting_speed
				return

			_jump(bunny_hop_speed if _has_bunny_hop else sprinting_speed)
	else:
		if _has_bunny_hop:
			bunny_hop_speed = sprinting_speed
		state_chart.send_event("walk")


#endregion


#region Sliding State
func _on_sliding_state_entered() -> void:
	current_moving_state = MovingState.SLIDING

	_motion.was_sliding = was_sliding
	_motion.slide_vector = slide_vector
	_motion.slide_remaining = sliding_timer.time_left
	SlideRule.enter(_motion, input_direction, sliding_timer.wait_time, _motion)
	if not was_sliding:
		sliding_timer.start()
	slide_vector = _motion.slide_vector
	was_sliding = _motion.was_sliding


func _on_sliding_state_exited() -> void:
	current_moving_state = MovingState.UNDEFINED

	if slide_audio_player:
		slide_audio_player.stop()


func _on_sliding_state_physics_processing(_delta: float) -> void:
	var sprint := current_command.is_held(_sprint_wire)
	var action := SlideRule.action(
		input_direction,
		sprint,
		sliding_timer.is_stopped(),
		current_body_posture_state == BodyPostureState.STANDING
	)
	if action != SlideRule.Action.CONTINUE:
		if input_direction == Vector2.ZERO or not sprint:
			sliding_timer.stop()
		match action:
			SlideRule.Action.IDLE:
				state_chart.send_event("idle")
			SlideRule.Action.WALK:
				state_chart.send_event("walk")
			SlideRule.Action.SNEAK:
				state_chart.send_event("sneak")
		return

	direction = MotorStepRule.heading(body.global_transform.basis, slide_vector)
	current_speed = SlideRule.speed(sliding_timer.time_left, sliding_timer.wait_time, sliding_speed)

	if current_command.is_held(LegacyActorInput.wire(&"movement_jump")) and jump_timer.is_stopped():
		if not _can_jump():
			return
		_sliding_jump(current_speed)


#endregion


#region Sneaking State
func _on_sneaking_state_entered() -> void:
	current_moving_state = MovingState.SNEAKING


func _on_sneaking_state_exited() -> void:
	current_moving_state = MovingState.UNDEFINED


func _on_sneaking_state_physics_processing(delta: float) -> void:
	wiggle_index += wiggle_on_crouching_speed * delta
	eyes.position.y = lerp(eyes.position.y, 0.0, delta * lerp_speed)
	eyes.position.x = lerp(eyes.position.x, 0.0, delta * lerp_speed)

	current_speed = _speed_for(MotorState.Mode.SNEAKING, delta)

	if main_velocity.is_equal_approx(Vector3.ZERO):
		state_chart.send_event("idle")

	if current_command.is_held(LegacyActorInput.wire(&"movement_jump")) and jump_timer.is_stopped():
		if not _can_jump():
			return

		jumped_from_crouch = true
		_jump(crouching_speed)


#endregion


#region Sitting State
func _on_sitting_state_entered() -> void:
	state_chart.set_expression_property("is_sitting", is_sitting)
	current_moving_state = MovingState.SITTING


func _on_sitting_state_exited() -> void:
	state_chart.set_expression_property("is_sitting", is_sitting)
	current_moving_state = MovingState.UNDEFINED


func toggle_sitting():
	if is_sitting:
		_stand_up()
	else:
		_sit_down()


func _on_sit_requested(_sittable: Node):
	if not is_sitting:
		_sit_down()


func _on_stand_requested():
	if is_sitting:
		_stand_up()


func _on_seat_move_requested(_sittable: Node):
	moving_seat = true
	_sit_down()


func handle_sitting_look(event: InputEventMouseMotion) -> void:
	if is_local_presentation and input_source is LegacyActorControls:
		input_source.apply_seated_look(self, event.relative)


func _sit_down():
	is_ejected = false

	var sittable = current_seat
	if sittable:
		is_sitting = true
		collision_mask = CogitoPhysics.CollisionMask.NONE
		state_chart.send_event("sit")
		if sittable.look_marker_node:
			sittable_look_marker = sittable.look_marker_node.global_transform.origin
		sittable_look_angle = sittable.horizontal_look_angle
		if moving_seat == false:
			original_position = self.global_transform
			original_neck_basis = neck.global_transform.basis
			displacement_position = sittable.global_transform.origin - self.global_transform.origin

		#TODO: Implement crouch handling

		# Check if the sittable is physics-based
		if sittable.physics_sittable:
			currently_tweening = true
			collision_mask = initial_collision_mask
			# just using same tween for now with less tween time on chair_desk, TODO create a more dynamic
			# 'tween' in physics process
			var tween = create_tween()
			tween.tween_property(
				self,
				"global_transform",
				sittable.sit_position_node.global_transform,
				sittable.tween_duration
			)
			tween.tween_callback(Callable(self, "_sit_down_finished"))

		else:
			# Static tween for non-physics sittable
			currently_tweening = true
			var tween = create_tween()
			tween.tween_property(
				self,
				"global_transform",
				sittable.sit_position_node.global_transform,
				sittable.tween_duration
			)
			tween.tween_callback(Callable(self, "_sit_down_finished"))


func _sit_down_finished():
	is_sitting = true
	crouch_shapecast.enabled = false
	collision_mask = initial_collision_mask
	var sittable = current_seat
	currently_tweening = false
	if sittable_look_marker:
		var tween = create_tween()
		var target_transform = neck.global_transform.looking_at(sittable_look_marker, Vector3.UP)
		tween.tween_property(
			neck, "global_transform:basis", target_transform.basis, sittable.rotation_tween_duration
		)


func _stand_up():
	var sittable := current_seat
	if not sittable:
		return
	var poses := sittable.exit_candidates(self)
	if poses.is_empty():
		player_interaction_component.send_hint(null, "Exit blocked")
		return
	collision_mask = CogitoPhysics.CollisionMask.NONE
	state_chart.send_event("grounded")
	currently_tweening = true
	var tween := create_tween()
	tween.tween_property(self, "global_transform", poses[0], sittable.tween_duration)
	tween.tween_property(
		neck, "global_transform:basis", original_neck_basis, sittable.rotation_tween_duration
	)
	tween.tween_callback(_stand_up_finished)
	moving_seat = false
	sittable._stand_up()


func _stand_up_finished():
	is_sitting = false
	crouch_shapecast.enabled = true
	collision_mask = initial_collision_mask
	state_chart.send_event("grounded")
	try_crouch = false
	state_chart.send_event("stand_up")
	self.global_transform.basis = Basis()
	neck.global_transform.basis = original_neck_basis
	currently_tweening = false


#endregion


#region Rolling state
func _on_rolling_state_entered() -> void:
	current_moving_state = MovingState.ROLLING
	if authority_movement:
		authority_movement.mode_eye(self, true)
		_motion.roll_ticks = authority_movement.profile.roll_duration_ticks
		present_roll_ticks(_motion.roll_ticks, authority_movement.profile.roll_duration_ticks)
	else:
		animation_player.play("roll")
	if _has_posture:
		try_crouch = true
		state_chart.send_event("crouch")


func _on_rolling_state_exited() -> void:
	if authority_movement:
		reset_roll_presentation()
		authority_movement.mode_eye(self, false)
	current_moving_state = MovingState.UNDEFINED


func _on_rolling_state_physics_processing(_delta: float) -> void:
	if authority_movement:
		_motion.roll_ticks = LandingRollRule.remaining(_motion.roll_ticks)
		present_roll_ticks(_motion.roll_ticks, authority_movement.profile.roll_duration_ticks)
	if LandingRollRule.finished(
		authority_movement != null, _motion.roll_ticks, is_roll_animation_finished
	):
		is_roll_animation_finished = false
		if was_standing:
			try_crouch = false
		state_chart.send_event(LandingRollRule.exit_event(was_standing))


#endregion


#region Airborne State
func _on_airborne_state_entered() -> void:
	was_in_air = true  # Set airborne state
	current_moving_state = MovingState.AIRBORNE
	current_lerp_speed = air_lerp_speed


func finish_air(delta: float) -> void:
	if is_head_in_water():
		state_chart.send_event("swim")
		return

	_motion.main_velocity = main_velocity
	_motion.gravity_vector = gravity_vector
	_motion.gravity = gravity
	_motion.was_sprinting = was_sprinting
	_motion.bunny_hop_speed = bunny_hop_speed
	MotorStepRule.finish_air(
		_motion,
		is_on_ceiling(),
		current_command.is_held(_sprint_wire),
		sprinting_speed,
		delta,
		_motion,
		_has_bunny_hop
	)
	main_velocity = _motion.main_velocity
	gravity_vec = _motion.gravity_vec
	was_sprinting = _motion.was_sprinting
	is_sprinting_in_airborne = _motion.is_sprinting_in_airborne
	if _has_bunny_hop:
		bunny_hop_speed = _motion.bunny_hop_speed

	if slide_audio_player:
		slide_audio_player.stop()

	if is_on_floor():
		state_chart.send_event("grounded")


#endregion


#region AirControl State
func _on_air_control_state_entered() -> void:
	current_moving_state = MovingState.AIR_CONTROL


func _on_air_control_state_exited() -> void:
	current_moving_state = MovingState.UNDEFINED


func _on_air_control_state_physics_processing(_delta: float) -> void:
	direction = MotorStepRule.air_heading(direction, body.global_transform.basis, input_direction)

	if landing_enabled and main_velocity.y <= free_fall_min_velocity:
		state_chart.send_event("fall")


#endregion


#region Jumping State
func _on_jumping_state_entered() -> void:
	current_moving_state = MovingState.JUMPING


func _on_jumping_state_exited() -> void:
	current_moving_state = MovingState.UNDEFINED


func _on_jumping_state_physics_processing(delta: float) -> void:
	direction = MotorStepRule.air_heading(direction, body.global_transform.basis, input_direction)

	current_speed = _speed_for(MotorState.Mode.JUMPING, delta)

	if _has_bunny_hop and is_on_wall():
		if JumpRule.hits_wall(direction, get_wall_normal(), bunny_hop_wall_slide_angle):
			bunny_hop_speed = sprinting_speed

	if current_body_posture_state != BodyPostureState.CROUCHING:
		if _is_ledge_climbable():
			if _has_bunny_hop:
				bunny_hop_speed = sprinting_speed
			state_chart.send_event("ledge_climb")
			return

	if landing_enabled and main_velocity.y <= free_fall_min_velocity:
		state_chart.send_event("fall")


#endregion


#region FreeFall State
func _on_free_fall_state_entered() -> void:
	current_moving_state = MovingState.FREE_FALL


func _on_free_fall_state_exited() -> void:
	current_moving_state = MovingState.UNDEFINED


func _on_free_fall_state_physics_processing(_delta: float) -> void:
	if main_velocity.y <= free_fall_min_die_velocity:
		decrease_attribute("health", $HealthAttribute.value_max)
		state_chart.send_event("pause")


#endregion


#region LadderClimbing State
func _on_ladder_climbing_state_entered() -> void:
	current_moving_state = MovingState.LADDER_CLIMBING

	last_velocity = Vector3.ZERO

	was_jumping = false


func _on_ladder_climbing_state_exited() -> void:
	on_ladder = false
	state_chart.set_expression_property("on_ladder", on_ladder)
	current_moving_state = MovingState.UNDEFINED


func ladder_buffer_finished():
	ladder_on_cooldown = false


func enter_ladder(_ladder: CollisionShape3D, ladder_dir: Vector3):
	# called by ladder_area.gd
	ladder_direction = ladder_dir
	# try and capture player's intent based on where they're looking
	if LadderClimbRule.accepts(get_aim_transform().basis, ladder_dir):
		var ladder_timer = get_tree().create_timer(ladder_cooldown)
		ladder_timer.timeout.connect(ladder_buffer_finished)
		ladder_on_cooldown = true
		if not on_ladder:
			on_ladder = true
			state_chart.send_event("climb_ladder")
			state_chart.set_expression_property("on_ladder", on_ladder)


func exit_ladder():
	# Prevent falling of player when collision shape toggled between crouching and standing
	var is_still_on_ladder = false

	var ladder_check_shapecast: ShapeCast3D = ShapeCast3D.new()
	add_child(ladder_check_shapecast)
	ladder_check_shapecast.add_exception(self)
	ladder_check_shapecast.collision_mask = CogitoPhysics.CollisionMask.WATER
	ladder_check_shapecast.collide_with_areas = true
	ladder_check_shapecast.position = crouching_collision_shape.position
	ladder_check_shapecast.target_position = Vector3.ZERO
	ladder_check_shapecast.shape = crouching_collision_shape.shape
	ladder_check_shapecast.force_shapecast_update()
	if ladder_check_shapecast.is_colliding():
		for i in ladder_check_shapecast.get_collision_count():
			var collider = ladder_check_shapecast.get_collider(i)
			if collider is Ladder:
				is_still_on_ladder = true
				break

	ladder_check_shapecast.free()

	if is_still_on_ladder:
		on_ladder = true
		return

	on_ladder = false
	state_chart.set_expression_property("on_ladder", on_ladder)

	state_chart.send_event("airborne")


#endregion


#region Swimming State
func is_body_in_water() -> bool:
	var water_areas := CogitoLevel.nodes_in_group(self, &"water_area")
	if water_areas.all(func(area): return !area.overlaps_body(self)):
		return false
	return true


func is_head_in_water() -> bool:
	swimming_head_shapecast.force_shapecast_update()

	if not swimming_head_shapecast.is_colliding():
		return false

	return true


func _on_swimming_state_entered() -> void:
	current_moving_state = MovingState.SWIMMING

	last_velocity = Vector3.ZERO
	gravity_vec = Vector3.ZERO
	direction = Vector3.ZERO

	was_in_swimming_state = true
	was_in_crouching_state_before_swim = is_in_crouching_state()

	if _has_posture:
		try_crouch = true
		state_chart.send_event("crouch")
	else:
		motor.select_hulls(standing_collision_shape, false, crouching_collision_shape, true)


func _on_swimming_state_exited() -> void:
	current_moving_state = MovingState.UNDEFINED


#endregion


#region LedgeClimbing State
func _on_ledge_climbing_state_entered() -> void:
	if authority_movement:
		authority_movement.mode_eye(self, true)
	current_moving_state = MovingState.LEDGE_CLIMBING

	main_velocity = Vector3.ZERO
	last_velocity = Vector3.ZERO
	gravity_vec = Vector3.ZERO
	direction = Vector3.ZERO

	was_jumping = false


func _on_ledge_climbing_state_exited() -> void:
	if authority_movement:
		authority_movement.mode_eye(self, false)
	current_moving_state = MovingState.UNDEFINED
	is_in_ledge_climbing_final_stage = false
	is_in_ledge_climbing_middle_stage = false


#endregion


#region Crouching State
func _on_crouching_state_entered() -> void:
	current_body_posture_state = BodyPostureState.CROUCHING
	motor.select_hulls(standing_collision_shape, false, crouching_collision_shape, true)
	wiggle_current_intensity = wiggle_on_crouching_intensity


func _on_crouching_state_exited() -> void:
	current_body_posture_state = BodyPostureState.UNDEFINED


func _on_crouching_state_physics_processing(delta: float) -> void:
	head.position.y = MotorPostureRule.head_height(
		head.position.y, true, crouching_depth, delta, lerp_speed
	)

	_handle_eyes_position_in_water(delta)

	swimming_head_shapecast.global_position = head.global_position

	# Kept up to date while swimming too: the swimming state sends "stand_up" itself.
	state_chart.set_expression_property(
		"is_crouch_shapecast_colliding", crouch_shapecast.is_colliding()
	)

	if (
		current_moving_state != MovingState.SWIMMING
		and current_moving_state != MovingState.LEDGE_CLIMBING
		and !is_movement_locked_by_elements()
	):
		try_crouch = MotorPostureRule.latch(
			try_crouch, current_command.toggle_crouch, current_command.is_held(_crouch_wire)
		)

		if not MotorPostureRule.crouch_requested(try_crouch, crouch_shapecast.is_colliding()):
			state_chart.send_event("stand_up")


#endregion


#region Standing State
func _on_standing_state_entered() -> void:
	current_body_posture_state = BodyPostureState.STANDING
	if sliding_timer:
		sliding_timer.stop()
	crouch_shapecast.enabled = false


func _on_standing_state_exited() -> void:
	current_body_posture_state = BodyPostureState.UNDEFINED
	crouch_shapecast.enabled = true


func _on_standing_state_physics_processing(delta: float) -> void:
	if (
		not current_command.toggle_crouch
		and not is_movement_locked_by_elements()
		and current_moving_state != MovingState.ROLLING
	):
		try_crouch = MotorPostureRule.latch(
			try_crouch, false, current_command.is_held(_crouch_wire)
		)
	if current_moving_state != MovingState.LEDGE_CLIMBING:
		if MotorPostureRule.crouch_requested(try_crouch, crouch_shapecast.is_colliding()):
			state_chart.send_event("crouch")
			return

	head.position.y = MotorPostureRule.head_height(
		head.position.y, false, crouching_depth, delta, lerp_speed
	)

	_handle_eyes_position_in_water(delta)

	swimming_head_shapecast.global_position = head.global_position

	if MotorPostureRule.tall_shape_ready(head.position.y, crouching_depth):
		if is_sitting:
			return
		motor.select_hulls(standing_collision_shape, true, crouching_collision_shape, false)


#endregion


#region PushingObjects State
func _on_pushing_objects_state_physics_processing(_delta: float) -> void:
	# The slide cache belongs to the previous chart solve on a committed kernel tick.
	if authority_movement and authority_movement.committed_tick == Engine.get_physics_frames():
		return
	for col_idx in get_slide_collision_count():
		var col := get_slide_collision(col_idx)
		if col.get_collider() is RigidBody3D:
			var api := player_interaction_component.network_interactions
			if api:
				if api.multiplayer.is_server() and absf(col.get_normal().y) < cos(floor_max_angle):
					api.world.pushes.collect(
						name,
						col.get_collider(),
						col.get_normal(),
						main_velocity,
						walking_speed,
						player_push_force
					)
				continue
			col.get_collider().apply_central_impulse(-col.get_normal() * player_push_force)

#endregion
#endregion
