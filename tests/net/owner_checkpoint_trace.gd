extends RefCounted
## Shadow a live authority from one packet. Only the next commands, the static room
## and matched prefab tuning cross from the reference run after K.

const Collision := preload("res://addons/cogito/CogitoObjects/cogito_movement_collision.gd")
const DT := 1.0 / 60
const LANES := {
	"ground": [158], "slide": [64, 78], "crouch": [90], "tired": [35, 132], "stairs": [55]
}

var state: MotorState
var profile: LegacyLocomotionSettings
var room: Collision
var body: StaminaBody
var stamina: CogitoStaminaAttribute
var world_from_room: Transform3D
var first: int
var next_tick: int
var compared := 0
var pos_error := 0.0
var vel_error := 0.0
var eye_error := 0.0
var stamina_error := 0.0
var mismatches := {}
var start_mode: int
var start_clearance: bool


class StaminaBody:
	extends Node3D
	var state: MotorState
	var walking_speed: float
	var current_speed: float
	var velocity: Vector3
	var main_velocity: Vector3

	func _get(property: StringName) -> Variant:
		if property == &"walking_speed":
			return walking_speed
		return null

	func is_in_sprinting_state() -> bool:
		return state.mode == MotorState.Mode.SPRINTING

	func movement_floor_normal() -> Vector3:
		return state.floor_normal


func _init(actor: CogitoPlayerAdvanced, k: int, checkpoint: OwnerCheckpointSnapshot = null) -> void:
	first = k
	next_tick = k
	world_from_room = actor.global_transform * actor.transform.affine_inverse()
	var source := checkpoint
	if not source:
		source = OwnerCheckpointSnapshot.new()
		source.binding = 1
		source.life = 1
		source.generation = 1
		source.tick = k
		actor.authority_movement.capture_checkpoint(actor, source)
	var block := OwnerCheckpointFixture.codec().decode(
		OwnerCheckpointFixture.codec().encode(source)
	)
	state = MotorMotionRecord.state(block)
	profile = actor.capture_movement_profile()
	var adapter := StaminaRecord.tuning(block)
	profile.jump_cost = adapter.settings.jump_cost
	room = Collision.new(actor)
	body = StaminaBody.new()
	actor.get_parent().add_child(body)
	body.state = state
	body.walking_speed = profile.walking_speed
	stamina = CogitoStaminaAttribute.new()
	for key: String in StaminaRecord.ADAPTER_TUNING:
		if key != "jump_cost":
			stamina.set(key, adapter.settings.get(key))
	stamina.use_floor_slope_for_run_exhaustion = adapter.use_floor_slope_for_run_exhaustion
	stamina.is_locked = adapter.stamina_locked
	body.add_child(stamina)
	stamina.set_process(false)
	stamina.value_current = state.stamina
	stamina.is_regenerating = state.regen_active
	stamina.last_y = state.previous_y
	stamina.regen_timer.paused = true
	if not state.regen_stopped:
		stamina.regen_timer.start(state.regen_remaining)
		stamina.regen_timer.wait_time = adapter.settings.regenerate_after
	start_mode = state.mode
	start_clearance = state.cast_blocked


func advance(cmd: ActorCommand) -> void:
	next_tick += 1
	room.prepare_support(state, next_tick)
	var step := LegacyMotorStep.new()
	state.has_control = cmd.has_control
	state.neck_yaw = cmd.neck_yaw
	state.head_pitch = cmd.pitch
	state.body_yaw = cmd.yaw
	var origin := world_from_room * state.transform
	state.body_basis = origin.basis * Basis(Vector3.UP, cmd.yaw)
	var fixed := state.mode in [MotorState.Mode.SWIMMING, MotorState.Mode.LEDGE_CLIMBING]
	if (
		cmd.toggle_crouch
		and not fixed
		and not state.posture_locked
		and LegacyActorInput.wire(&"movement_crouch") in cmd.edges
	):
		state.try_crouch = not state.try_crouch
	state.cast_blocked = ((state.cast_enabled or not state.standing_shape) and room.blocked(origin))
	step.request(state, profile, cmd, DT, room.volumes(origin, state, cmd))
	var hit := room.solve(origin, state, profile, DT)
	step.finish(state, profile, cmd, hit, DT, world_from_room.affine_inverse())
	body.transform = state.transform
	body.velocity = state.velocity
	body.main_velocity = state.main_velocity
	body.current_speed = state.current_speed
	if step.jump:
		stamina.subtract(profile.jump_cost)
	stamina.advance_movement_tick(DT)
	state.stamina = stamina.value_current
	state.regen_active = stamina.is_regenerating
	state.regen_remaining = stamina.regen_timer.time_left
	state.regen_stopped = stamina.regen_timer.is_stopped()
	state.previous_y = stamina.last_y


func compare_to(actual: MotorState) -> void:
	compared += 1
	pos_error = maxf(pos_error, state.transform.origin.distance_to(actual.transform.origin))
	vel_error = maxf(vel_error, state.velocity.distance_to(actual.velocity))
	eye_error = maxf(eye_error, absf(state.head_position.y - actual.head_position.y))
	stamina_error = maxf(stamina_error, absf(state.stamina - actual.stamina))
	for key: String in (
		(
			MotorMotionRecord.STATE_FLAGS
			+ LegacyLocomotionRecord.FLAGS_FIELDS
			+ PostureRecord.FLAGS_FIELDS
			+ SprintRecord.FLAGS_FIELDS
			+ SlideRecord.FLAGS_FIELDS
			+ StairRecord.FLAGS_FIELDS
			+ LandingRollRecord.FLAGS_FIELDS
			+ StaminaRecord.FLAGS_FIELDS
		)
		+ ["mode", "posture", "floor_normal", "wall_normal", "ladder_contact", "ladder_ticks"]
		+ ["ledge_stage", "ledge_target", "ledge_key", "roll_ticks"]
		+ ["support_key", "support_local", "support_velocity"]
	):
		if state.get(key) != actual.get(key):
			mismatches[key] = mismatches.get(key, 0) + 1
	for key: String in SlideRecord.TIMERS_FIELDS + ["jump_remaining", "regen_remaining"]:
		if ceili(state.get(key) / DT) != ceili(actual.get(key) / DT):
			mismatches[key] = mismatches.get(key, 0) + 1


func report(lane: String) -> void:
	var result := {
		"k": first,
		"n": compared,
		"pos": pos_error,
		"vel": vel_error,
		"eye": eye_error,
		"stamina": stamina_error,
		"mismatches": mismatches,
		"mode": start_mode,
		"blocked": start_clearance
	}
	print("PR2 TRACE ", lane, " ", JSON.stringify(result))
	room.close()
	body.free()
