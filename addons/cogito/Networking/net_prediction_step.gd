extends RefCounted
## Value-only iteration against the owner's room. No actor movement or gameplay callbacks.

const Tick := preload("../CogitoObjects/cogito_movement_tick.gd")
const Collision := preload("../CogitoObjects/cogito_movement_collision.gd")
const MODE := CogitoMovementState.Mode
const TRACE := preload("net_carry_trace.gd")
const ACTION := CogitoPlayerCommand.Action
const STAMINA := CogitoMovementStep.Stamina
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
var profile: CogitoMovementProfile
var world_from_room := Transform3D.IDENTITY
var exclusions: Array[RID] = []
var suspend_reason := "unsupported_contact"
var sampled_eye := Transform3D.IDENTITY
var pending_grip: CogitoCarryableComponent
var grip_sequence := -1
var grip_token := 0
var _actor: CogitoPlayerAdvanced
var _step := Tick.new()
var _volume := Collision.Volumes.new()
var _contact := Collision.Contact.new()
var _blocked_command := CogitoPlayerCommand.new()


func _init(actor: CogitoPlayerAdvanced, tuning: CogitoMovementProfile, mask: int) -> void:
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
	s: CogitoMovementState, raw: CogitoPlayerCommand, block: NetOwnerState, observed_tick := -1.0
) -> bool:
	room.boundary_collider_id = 0
	var cmd := raw
	if block.input_blocked:
		cmd = _blocked_command
		cmd.yaw = s.body_yaw
		cmd.pitch = s.head_pitch
		cmd.neck_yaw = s.neck_yaw
		cmd.has_control = false
	var at := block.tick + raw.sequence - block.ack
	if room.query:
		room.query.actors.prepare(observed_tick if observed_tick >= 0 else float(at), room._mask)
	if is_instance_valid(pending_grip) and raw.sequence == grip_sequence:
		var key: int = pending_grip.get_parent().get_meta(&"cogito_contact").key
		room.contact_set.start_grip(key, grip_token, pending_grip, at)
	if not room.prepare_support(s, at, block):
		suspend_reason = "dynamic_support"
		return false
	var dt := 1.0 / block.rate
	var origin := world_from_room * s.transform
	var rotation := Basis.from_euler(Vector3(0, cmd.yaw, 0))
	s.body_basis = origin.basis * rotation
	s.body_yaw = cmd.yaw
	s.head_pitch = cmd.pitch
	s.neck_yaw = cmd.neck_yaw
	s.has_control = cmd.has_control
	var grip_head := s.head_position
	var grip_mode := s.mode
	var fixed_posture := s.mode in [MODE.SWIMMING, MODE.LEDGE_CLIMBING]
	if cmd.toggle_crouch and not s.posture_locked and not fixed_posture:
		for edge in cmd.edges:
			if edge == ACTION.CROUCH:
				s.try_crouch = not s.try_crouch
	s.cast_blocked = (s.cast_enabled or not s.standing_shape) and room.blocked(origin)
	var step := _step
	var volume := room.volumes(origin, s, cmd, _volume)
	suspend_reason = "unsupported_contact"
	step.request(s, profile, cmd, dt, volume)
	if block.records.has(NetOwnerState.Profile.DISPLACEMENT):
		var data: PackedByteArray = block.records[NetOwnerState.Profile.DISPLACEMENT].payload
		var world: Node = _actor.player_interaction_component.network_interactions.world
		s.requested_velocity += (
			NetOwnerState.Displacement.displacement(data, world, at, s.support_key) / dt
		)
	if not block.records.is_empty():
		s.requested_velocity += NetOwnerState.Impulses.replay(block.records, 1, at)
	var hit := room.solve(origin, s, profile, dt, _contact)
	if hit.legacy:
		suspend_reason = "dynamic_support" if hit.dynamic_floor else "unsupported_contact"
		return false
	if room.contact_set:
		room.contact_set.select(hit.support_key, hit.touched, room.query_tick, false)
		room.contact_set.push(hit.walls, s.requested_velocity, _actor)
		room.contact_set.drive_grip(_actor, cmd, origin, grip_head, grip_mode, false, s.stamina)
		room.contact_set.store(raw.sequence, room.query_tick)
	step.finish(s, profile, cmd, hit, dt, world_from_room.affine_inverse())
	if room.contact_set and room.contact_set.grip:
		var body := Transform3D(Basis(Vector3.UP, cmd.yaw), _actor.body.position)
		var neck := Transform3D(Basis(Vector3.UP, cmd.neck_yaw), _actor.neck.position)
		var head := Transform3D(Basis(Vector3.RIGHT, cmd.pitch), s.head_position)
		sampled_eye = world_from_room * s.transform * body * neck * head
	if s.has_stamina:
		_advance_stamina(s, block, step.jump, hit.pose.origin.y, dt)
	return s.mode in SUPPORTED


func close() -> void:
	room.close()


## Mirror the authority's fixed stamina timer against private movement values only.
func _advance_stamina(
	s: CogitoMovementState, b: NetOwnerState, jump: bool, height: float, dt: float
) -> void:
	if jump and not b.stamina_locked:
		s.stamina = maxf(0, s.stamina - b.jump_cost)
	if not s.regen_stopped:
		s.regen_remaining -= dt
		if s.regen_remaining <= 0.000001:
			s.regen_remaining = 0
			s.regen_stopped = true
			s.regen_active = s.stamina < b.value_max
	if s.regen_active:
		if not b.stamina_locked:
			s.stamina = minf(b.value_max, s.stamina + STAMINA.amount(b.stamina_regen_speed, dt))
		s.regen_active = s.stamina < b.value_max
	var sprint := s.mode == MODE.SPRINTING
	if sprint and STAMINA.spends_on_run(s.current_speed, profile.walking_speed, s.velocity):
		s.regen_remaining = 0
		s.regen_stopped = true
		s.regen_active = false
		var rate := b.run_exhaustion_speed
		if b.use_floor_slope_for_run_exhaustion:
			rate = STAMINA.run_rate(
				s.floor_normal,
				s.main_velocity,
				height,
				s.previous_y,
				b.step_slope_multiplier,
				rate,
				b.uphill_run_exhaustion_max_speed,
				b.downhill_run_exhaustion_max_speed
			)
		if not b.stamina_locked:
			s.stamina = maxf(0, s.stamina - STAMINA.amount(rate, dt))
	s.previous_y = height
	if s.regen_stopped and not s.regen_active and not sprint and s.stamina < b.value_max:
		s.regen_stopped = false
		s.regen_remaining = b.regenerate_after
