class_name MotorReplayStep
extends LocomotionModePort
## Value-only iteration against the owner's room. No actor movement or gameplay callbacks.

const Collision := preload("../CogitoObjects/cogito_movement_collision.gd")
const MODE := MotorState.Mode
const TRACE := preload("net_carry_trace.gd")

const SUPPORTED := [
	MODE.IDLE,
	MODE.WALKING,
	MODE.SPRINTING,
	MODE.SNEAKING,
	MODE.SLIDING,
	MODE.JUMPING,
	MODE.AIR_CONTROL,
	MODE.FREE_FALL,
	MODE.LADDER_CLIMBING,
	MODE.SWIMMING,
	MODE.ROLLING,
	MODE.LEDGE_CLIMBING
]

var room: Collision
var profile: LegacyLocomotionSettings
var world_from_room := Transform3D.IDENTITY
var exclusions: Array[RID] = []
var suspend_reason := "unsupported_contact"
var sampled_eye := Transform3D.IDENTITY
var pending_grip: CogitoCarryableComponent
var grip_sequence := -1
var grip_token := 0
var motor := CharacterMotor.new()
var _block: OwnerCheckpointSnapshot
var _at: int
var _grip_head: Vector3
var _grip_mode: MotorState.Mode
var _actor: CogitoPlayerAdvanced
var _step := LegacyMotorStep.new()
var _volume := Collision.Volumes.new()
var _contact := Collision.Contact.new()
var _blocked_command := ActorCommand.new()


func _init(actor: CogitoPlayerAdvanced, tuning: LegacyLocomotionSettings, mask: int) -> void:
	motor.extension = self
	_actor = actor
	profile = tuning
	room = Collision.new(actor, mask)
	prepare()


func prepare() -> void:
	var parent := _actor.get_parent_node_3d()
	if parent and not _actor.top_level:
		world_from_room = parent.global_transform
	exclusions.clear()
	exclusions.append(_actor.get_rid())
	for exception in _actor.get_collision_exceptions():
		if is_instance_valid(exception):
			exclusions.append(exception.get_rid())
	var held: Node = _actor.player_interaction_component.carrying.carried_object
	if is_instance_valid(held) and held.get_parent() is PhysicsBody3D:
		exclusions.append_array(NetNpcCorpse.held_rids(held.get_parent()))
	room.set_exclusions(exclusions)


func arm_grip(component: CogitoCarryableComponent, sequence: int) -> void:
	var body := component.get_parent()
	if not room.contact_set or not body.has_meta(&"cogito_contact"):
		return
	pending_grip = component
	grip_sequence = sequence
	grip_token = 0
	if TRACE.enabled:
		TRACE.pending_body = body
		TRACE.event("pickup_preview", {"seq": sequence, "body": String(body.name)})


func advance(
	s: MotorState, raw: ActorCommand, block: OwnerCheckpointSnapshot, observed_tick := -1.0
) -> bool:
	room.boundary_collider_id = 0
	var cmd := raw
	if MotorMotionRecord.motion(block).input_blocked:
		cmd = _blocked_command
		cmd.yaw = s.body_yaw
		cmd.pitch = s.head_pitch
		cmd.neck_yaw = s.neck_yaw
		cmd.has_control = false
	_at = block.tick + raw.sequence - block.ack
	_block = block
	if room.query:
		room.query.actors.prepare(observed_tick if observed_tick >= 0 else float(_at), room._mask)
	var accepted := motor.replay_tick(s, cmd, 1.0 / block.rate, raw.sequence - 1)
	_block = null
	return accepted


func probe(driver: CharacterMotor, cmd: ActorCommand, _dt: float) -> bool:
	var s := driver.state
	if is_instance_valid(pending_grip) and _at == _block.tick + grip_sequence - _block.ack:
		var key: int = pending_grip.get_parent().get_meta(&"cogito_contact").key
		room.contact_set.start_grip(key, grip_token, pending_grip, _at)
	if not room.prepare_support(s, _at, _block):
		suspend_reason = "dynamic_support"
		driver.reject_replay()
		return true
	var origin := world_from_room * s.transform
	var rotation := Basis.from_euler(Vector3(0, cmd.yaw, 0))
	s.body_basis = origin.basis * rotation
	s.body_yaw = cmd.yaw
	s.head_pitch = cmd.pitch
	s.neck_yaw = cmd.neck_yaw
	s.has_control = cmd.has_control
	_grip_head = s.head_position
	_grip_mode = s.mode
	var fixed_posture := s.mode in [MODE.SWIMMING, MODE.LEDGE_CLIMBING]
	if profile.posture_enabled and cmd.toggle_crouch and not s.posture_locked and not fixed_posture:
		for edge in cmd.edges:
			if edge == profile.crouch_wire:
				s.try_crouch = not s.try_crouch
	s.cast_blocked = (s.cast_enabled or not s.standing_shape) and room.blocked(origin)
	room.volumes(origin, s, cmd, _volume)
	return true


func select_mode(driver: CharacterMotor, _cmd: ActorCommand, _dt: float) -> MotorState.Mode:
	return driver.state.mode


func integrate(driver: CharacterMotor, cmd: ActorCommand, dt: float) -> void:
	var block := _block
	var s := driver.state
	suspend_reason = "unsupported_contact"
	_step.request(s, profile, cmd, dt, _volume)
	if block.records.has(SimulationCapability.DISPLACEMENT):
		var data: PackedByteArray = block.records[SimulationCapability.DISPLACEMENT].payload
		var world: Node = _actor.player_interaction_component.network_interactions.world
		s.requested_velocity += (
			ScriptedDisplacementState.displacement(data, world, _at, s.support_key) / dt
		)
	if not block.records.is_empty():
		s.requested_velocity += ExternalImpulseHistory.replay(block.records, 1, _at)


func resolve_mode(driver: CharacterMotor, cmd: ActorCommand, dt: float) -> void:
	var s := driver.state
	var origin := world_from_room * s.transform
	var hit := room.solve(origin, s, profile, dt, _contact)
	if hit.legacy:
		suspend_reason = "dynamic_support" if hit.dynamic_floor else "unsupported_contact"
		driver.reject_replay()
		return
	if room.contact_set:
		room.contact_set.select(hit.support_key, hit.touched, room.query_tick, false)
		room.contact_set.push(hit.walls, s.requested_velocity, _actor)
		room.contact_set.drive_grip(_actor, cmd, origin, _grip_head, _grip_mode, false, s.stamina)
		room.contact_set.store(_at - _block.tick + _block.ack, room.query_tick)
	_step.finish(s, profile, cmd, hit, dt, world_from_room.affine_inverse())
	if room.contact_set and room.contact_set.grip:
		var body := Transform3D(Basis(Vector3.UP, cmd.yaw), _actor.body.position)
		var neck := Transform3D(Basis(Vector3.UP, cmd.neck_yaw), _actor.neck.position)
		var head := Transform3D(Basis(Vector3.RIGHT, cmd.pitch), s.head_position)
		sampled_eye = world_from_room * s.transform * body * neck * head
	if s.has_stamina:
		var meter := StaminaRecord.tuning(_block)
		StaminaReplayRule.advance(
			s,
			meter.settings,
			meter.stamina_locked,
			meter.use_floor_slope_for_run_exhaustion,
			profile.walking_speed,
			_step.jump,
			hit.pose.origin.y,
			dt
		)
	if s.mode not in SUPPORTED:
		driver.reject_replay()


func close() -> void:
	motor.extension = null
	motor.free()
	room.close()
