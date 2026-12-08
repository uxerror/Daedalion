class_name MotorPredictionController
extends RefCounted
## Owner-local command clock. RPC arrival only replaces queued; replay writes value states.

signal measurement_event(kind: String, detail: String, sequence: int, collider_id: int)

const TRACE := preload("net_carry_trace.gd")
const Channel := preload("net_command_channel.gd")
const SeatMotion := preload("net_seat_motion.gd")
const Audio := preload("net_movement_audio.gd")
const CAPACITY := 128
const REPLAY_BUDGET := 24
const HALF_LIFE := 0.05
const OFFSET_CAP := 0.25
const SNAP_DISTANCE := 1.0
const EXACT_STATE_FIELDS := (
	(
		MotorMotionRecord.STATE_FLAGS
		+ LegacyLocomotionRecord.FLAGS_FIELDS
		+ SprintRecord.FLAGS_FIELDS
		+ SlideRecord.FLAGS_FIELDS
		+ StairRecord.FLAGS_FIELDS
		+ LandingRollRecord.FLAGS_FIELDS
		+ StaminaRecord.FLAGS_FIELDS
	)
	+ [
		"mode",
		"posture",
		"ladder_contact",
		"ladder_ticks",
		"roll_ticks",
		"ledge_stage",
		"ledge_key",
		"support_key",
	]
)
# Both operands here are already decoded at wire precision. Configuration changes
# and input discontinuities are server events, independent of the predicted pose.
const CHECKPOINT_FIELDS := [
	"generation",
	"set_generation",
	"discontinuities",
	"disposition",
]
const MOTION_EYE_MODES := [
	MotorReplayStep.MODE.LADDER_CLIMBING,
	MotorReplayStep.MODE.SWIMMING,
	MotorReplayStep.MODE.LEDGE_CLIMBING,
	MotorReplayStep.MODE.ROLLING,
]
const ANGLES := ["body_yaw", "neck_yaw", "head_pitch"]
const ANGLE_EPSILON := SeatMotion.ANGLE_EPSILON
const LENGTH_EPSILON := 0.01
const SPEED_EPSILON := SeatMotion.SPEED_EPSILON
const FIELD_EPSILONS := {
	"velocity": SPEED_EPSILON,
	"main_velocity": SPEED_EPSILON,
	"last_velocity": SPEED_EPSILON,
	"requested_velocity": SPEED_EPSILON,
	"support_velocity": SPEED_EPSILON,
	"gravity_vec": SPEED_EPSILON,
	"current_speed": SPEED_EPSILON,
	"jump_target_speed": SPEED_EPSILON,
	"bunny_hop_speed": SPEED_EPSILON,
	"previous_y": LENGTH_EPSILON,
	"head_offset": LENGTH_EPSILON,
	"support_local": LENGTH_EPSILON,
	"ledge_target": LENGTH_EPSILON,
	"direction": ANGLE_EPSILON,
	"floor_normal": ANGLE_EPSILON,
	"wall_normal": ANGLE_EPSILON,
	"gravity_vector": ANGLE_EPSILON,
	"body_basis": ANGLE_EPSILON,
	"input_direction": 0.001,
	"slide_vector": 0.001,
	"speed_multiplier": 0.001,
	"gravity": 0.1,
	"current_lerp_speed": 0.001,
	"stamina": 0.000001,
}

var record_history := preload("net_record_history.gd").new()
var minimum_revision := 0
var in_transfer := false
var active := false
var following_authority := false
var queued: OwnerCheckpointSnapshot
var baseline: OwnerCheckpointSnapshot
var state: MotorState
var solver: MotorReplayStep
var newest := -1
var last_replay: Array[int] = []
var last_restore_tick := -1
var support_changed := false
var presented_support_key := 0
var presented_support_pose := Transform3D.IDENTITY
var support_display_offset := Vector3.ZERO
var hard_resets := 0
## Optional timing for the process measurement fixture, in microseconds per owner tick.
var measure_replay := false
## Optional qualification probe, evaluated only on an eligible, nonempty replay suffix.
var force_measurement: Callable
var measured_forced := false
var measurement_frame := -1
var live_usec := 0
var measured_resets := 0
var measured_resumes := 0
var measured_reasons := {}
var restore_samples := {}
var replay_step_times := PackedInt64Array()
## Opt-in timing for the accepted owner row and its synchronous correction callback.
var measured_receive_tick := -1
var measured_receive_usec := 0
var correction_usec := 0
var replay_usec := 0
var replay_steps := -1
var corrections := 0
var last_position_error := 0.0
var last_vehicle_error := 0.0
var compared_post := false
var reasons := {}
var render_offset := Vector3.ZERO
var reason := ""
var _observed_ticks := PackedFloat64Array()
var _commands: Array[ActorCommand] = []
var _posts: Array[MotorState] = []
var _post_valid := PackedByteArray()
var _working := MotorState.new()
var _wire := PackedByteArray()
var _sample_pool: Array[ActorCommand] = [ActorCommand.new(), ActorCommand.new()]
var _floor_sequence := -1
var _last_valid_ack := -1
var _boundary_sequence := -1
var _rig: Node3D
var _rig_rest: Vector3
var _rig_offset := Vector3.ZERO
var _resuming := false
var _actor: CogitoPlayerAdvanced
var _audio: Audio
var _camera_clearance := PhysicsShapeQueryParameters3D.new()
var _queries: Array[Node3D] = []
var _simulation_eye := Node3D.new()
var _eye_staged := false
var _debug := OS.get_environment("COGITO_PREDICTION_DEBUG") == "1"


func _init(
	actor: CogitoPlayerAdvanced, p: LegacyLocomotionSettings, mask: int, audio: Audio
) -> void:
	_actor = actor
	record_history.steps[SeatMotion.KEY.y] = advance_seat
	_rig = actor.get_node("Rig")
	_rig_rest = _rig.position
	_audio = audio
	actor.head.add_child(_simulation_eye)
	solver = MotorReplayStep.new(actor, p, mask)
	var sphere := SphereShape3D.new()
	sphere.radius = maxf(0.03, actor.camera.near * 2)
	_camera_clearance.shape = sphere
	_camera_clearance.collision_mask = mask
	var pic := actor.player_interaction_component
	_queries.assign([pic.interaction_raycast, pic.carryable_position, actor.item_drop_shapecast])
	_observed_ticks.resize(CAPACITY)
	_commands.resize(CAPACITY)
	_posts.resize(CAPACITY)
	_post_valid.resize(CAPACITY)
	for slot in CAPACITY:
		_commands[slot] = ActorCommand.new()
		_posts[slot] = MotorState.new()
	reset()


## A sampler or custom gameplay consumer can retain a command beyond its physics tick.
func sample_command(sequence: int) -> ActorCommand:
	for cmd in _sample_pool:
		# The pool and this loop variable own the two references.
		if cmd.get_reference_count() == 2:
			cmd.sequence = sequence
			cmd.move = Vector2.ZERO
			cmd.held = 0
			cmd.edges = PackedByteArray()
			cmd.has_control = true
			cmd.wield_generation = 0
			cmd.grip_mouse_look = false
			cmd.fire_intent = false
			cmd.fire_view_tick = -1
			Channel.Intent.clear(cmd)
			return cmd
	var fresh := ActorCommand.new()
	fresh.sequence = sequence
	return fresh


func reset(crossing := false) -> void:
	solver.pending_grip = null
	solver.grip_sequence = -1
	record_history.clear()
	minimum_revision = 0
	if active or following_authority:
		_hard_reset("scope")
	following_authority = false
	_suspend("")
	queued = null
	baseline = null
	for command in _commands:
		command.sequence = -1
	_post_valid.fill(0)
	newest = _actor.last_consumed_sequence
	_floor_sequence = newest
	_last_valid_ack = -1
	_boundary_sequence = newest if crossing else -1
	last_replay.clear()
	last_restore_tick = -1
	last_position_error = 0
	corrections = 0
	support_changed = false
	reasons.clear()


func close() -> void:
	# The actor is retiring. Its gameplay markers leave with their current parents,
	# including when the room has already taken the camera out of the tree.
	active = false
	render_offset = Vector3.ZERO
	_audio.reset()
	reset()
	solver.close()


func _present_predicted(enabled: bool) -> void:
	if active != enabled:
		active = enabled
		for node in _queries:
			node.reparent(_simulation_eye if enabled else _actor._aim, false)
		var socket := _actor.player_interaction_component.wieldable_container
		socket.reparent(_actor.camera if enabled else _actor.head, false)
		_audio.reset()


func _suspend(why: String, collider_id := 0, seq := -1) -> void:
	record_history.clear()
	if solver.room.contact_set:
		solver.room.contact_set.clear()
	if measure_replay and why and (why != reason or active):
		measurement_event.emit(
			"suspend" if active else "wait", why, newest if seq < 0 else seq, collider_id
		)
		if active:
			measured_reasons[why] = int(measured_reasons.get(why, 0)) + 1
	presented_support_key = 0
	presented_support_pose = Transform3D.IDENTITY
	support_display_offset = Vector3.ZERO
	_eye_staged = false
	_simulation_eye.transform = Transform3D.IDENTITY
	if active:
		following_authority = why != "" and why != "travel"
		if following_authority:
			# Keep the current rendered eye (including any integrated swim height)
			# while PR2 starts following the published root and head.
			render_offset = _actor.head.global_basis * _actor.eyes.position
		_actor.reset_roll_presentation()
	if not following_authority:
		_clear_offsets()
	_post_valid.fill(0)
	_present_predicted(false)
	state = null
	if why and reason != why:
		reasons[why] = int(reasons.get(why, 0)) + 1
		if _debug:
			print("PR3 suspend ", why, " sequence=", newest)
	reason = why


func transfer(loading: bool, revision := 0) -> void:
	if loading == in_transfer:
		return
	in_transfer = loading
	queued = null
	if loading:
		if active or following_authority:
			_hard_reset("travel")
		following_authority = false
		_suspend("travel")
	else:
		# Commands sampled during loading belong to the retired source interval.
		reset()
		minimum_revision = revision
		_boundary_sequence = newest


func command_at(sequence: int) -> ActorCommand:
	var command := _commands[posmod(sequence, CAPACITY)]
	return command if command.sequence == sequence else null


func post_at(sequence: int) -> MotorState:
	var slot := posmod(sequence, CAPACITY)
	var command := _commands[slot]
	return _posts[slot] if _post_valid[slot] and command.sequence == sequence else null


func _problem(block: OwnerCheckpointSnapshot, first: int) -> String:
	var problem := ""
	if not MotorMotionRecord.state(block):
		problem = "dynamic_support" if block.dynamic_support else "fallback"
	elif solver.room.contact_set and not solver.room.contact_set.available(block):
		problem = "missing_contact_seed"
	elif not record_history.supports(block):
		problem = "missing_capability"
	elif block.rate != Engine.physics_ticks_per_second:
		problem = "physics_rate"
	elif block.ack > newest or block.ack < _last_valid_ack:
		problem = "impossible_ack"
	elif (
		MotorMotionRecord.motion(block).teleported
		or (
			MotorMotionRecord.state(block).mode not in MotorReplayStep.SUPPORTED
			and not _seated(block)
		)
	):
		problem = "unsupported_mode"
	elif block.ack < _boundary_sequence and not _seated(block):
		problem = "awaiting_boundary_ack"
	elif newest - first + 1 > CAPACITY:
		problem = "missing_history"
	elif newest - first + 1 > REPLAY_BUDGET:
		problem = "replay_budget"
	else:
		for seq in range(first, newest + 1):
			var cmd := _commands[posmod(seq, CAPACITY)]
			if not cmd or cmd.sequence != seq:
				problem = "missing_history"
				break
	return problem


func _seated(block: OwnerCheckpointSnapshot) -> bool:
	return (
		MotorMotionRecord.state(block).is_sitting
		and block.records.has(SeatMotion.KEY)
		and _actor.current_seat
	)


func advance_seat(data: PackedByteArray, cmd: ActorCommand, _at: int) -> PackedByteArray:
	var seat := SeatMotion.new()
	seat.read(data)
	if seat.driving:
		var vehicle := _actor.current_seat as CogitoVehicle
		if vehicle:
			vehicle.step_drive(seat.drive, cmd, 1.0 / baseline.rate)
	return seat.encode()


func driven_pose(target: Node3D) -> Variant:
	var seat := _actor.current_seat as CogitoVehicle
	if (
		active
		and seat
		and seat.drive_target() == target
		and record_history.current.has(SeatMotion.KEY)
	):
		var motion := SeatMotion.new()
		motion.read(record_history.current[SeatMotion.KEY].payload)
		if motion.driving:
			return motion.drive.pose
	return null


func _advance(cmd: ActorCommand, tick: float) -> bool:
	var at := baseline.tick + cmd.sequence - baseline.ack
	if state.mode == MotorState.Mode.SITTING and _actor.current_seat:
		record_history.advance(cmd, at)
		var seat := SeatMotion.new()
		seat.read(record_history.current[SeatMotion.KEY].payload)
		var pose := seat.drive.pose * seat.attachment
		var seated := solver.motor.state
		seated.copy_from(state)
		seated.transform = solver.world_from_room.affine_inverse() * pose
		var target := SeatMotion.target(_actor.current_seat)
		var spin := CogitoVehicle.parent_basis(target).y.normalized() * seat.drive.turn
		seated.velocity = seat.drive.velocity + spin.cross(pose.origin - seat.drive.pose.origin)
		seated.body_basis = pose.basis
		seated.has_control = cmd.has_control
		var center := SeatMotion.center_yaw(_actor, _actor.current_seat)
		var limit := deg_to_rad(_actor.current_seat.horizontal_look_angle)
		seated.body_yaw = 0
		seated.neck_yaw = (
			center + clampf(wrapf(cmd.yaw + cmd.neck_yaw - center, -PI, PI), -limit, limit)
		)
		limit = deg_to_rad(_actor.current_seat.vertical_look_angle)
		seated.head_pitch = clampf(cmd.pitch, -limit, limit)
		solver.motor.commit_replay_post(state, seated)
		return true
	if not solver.advance(state, cmd, baseline, tick):
		return false
	record_history.advance(cmd, at)
	return true


func _miss(key: String, magnitude := 0.0) -> bool:
	if measure_replay:
		if not restore_samples.has(key):
			restore_samples[key] = []
		restore_samples[key].append(magnitude)
	return false


func _difference(a: Variant, b: Variant) -> float:
	match typeof(a):
		TYPE_FLOAT:
			return absf(a - b)
		TYPE_VECTOR2, TYPE_VECTOR3:
			return a.distance_to(b)
		TYPE_BASIS:
			return SeatMotion.basis_error(a, b)
	return 0.0


func _stamina_gate(value: float, block: OwnerCheckpointSnapshot) -> int:
	var adapter := StaminaRecord.tuning(block)
	if not adapter:
		return 0
	var gates := int(SprintStaminaRule.sprint(true, value))
	gates |= int(SprintStaminaRule.can_start_sprint(false, true, true, value)) << 2
	gates |= int(SprintStaminaRule.jump_affordable(true, value, adapter.settings.jump_cost)) << 3
	return gates | (int(value >= adapter.settings.value_max) << 4)


func _matches(
	block: OwnerCheckpointSnapshot, previous: OwnerCheckpointSnapshot, post: MotorState
) -> bool:
	if support_changed:
		return _miss("support_changed")
	if previous and not _same_modifiers(block, previous):
		return false
	if not post or not previous or not active:
		return _miss("seed")
	if block.disposition != OwnerCheckpointSnapshot.Disposition.FRESH:
		return _miss("disposition")
	if MotorMotionRecord.state(block).is_sitting or post.is_sitting:
		return (
			last_position_error <= 0.02
			and MotorMotionRecord.state(block).is_sitting == post.is_sitting
			and MotorMotionRecord.state(block).mode == post.mode
			and post.velocity.distance_to(MotorMotionRecord.state(block).velocity) <= SPEED_EPSILON
			and (
				absf(angle_difference(post.neck_yaw, MotorMotionRecord.state(block).neck_yaw))
				<= ANGLE_EPSILON
			)
			and absf(post.head_pitch - MotorMotionRecord.state(block).head_pitch) <= ANGLE_EPSILON
		)
	return _state_matches(block, post)


func _same_modifiers(block: OwnerCheckpointSnapshot, previous: OwnerCheckpointSnapshot) -> bool:
	for key: String in CHECKPOINT_FIELDS:
		if block.get(key) != previous.get(key):
			return _miss(key, _difference(block.get(key), previous.get(key)))
	var current := MotorMotionRecord.motion(block)
	var prior_motion := MotorMotionRecord.motion(previous)
	for key: String in ["modifier_generation", "input_blocked"]:
		if current.get(key) != prior_motion.get(key):
			return _miss(key, _difference(current.get(key), prior_motion.get(key)))
	var adapter := StaminaRecord.tuning(block)
	var prior := StaminaRecord.tuning(previous)
	if not adapter or not prior:
		return adapter == prior
	for key: String in StaminaRecord.ADAPTER_FLAGS:
		if adapter.get(key) != prior.get(key):
			return _miss(key, _difference(adapter.get(key), prior.get(key)))
	for key: String in StaminaRecord.ADAPTER_TUNING:
		if adapter.settings.get(key) != prior.settings.get(key):
			return _miss(key, _difference(adapter.settings.get(key), prior.settings.get(key)))
	return true


func _state_matches(block: OwnerCheckpointSnapshot, post: MotorState) -> bool:
	var s := MotorMotionRecord.state(block)
	if last_position_error > 0.02:
		return _miss("position", last_position_error)
	for key: String in EXACT_STATE_FIELDS:
		if post.get(key) != s.get(key):
			return _miss(key)
	if (
		post.stamina != s.stamina
		and _stamina_gate(post.stamina, block) != _stamina_gate(s.stamina, block)
	):
		return _miss("stamina_gate", absf(post.stamina - s.stamina))
	var basis_error := _difference(post.transform.basis, s.transform.basis)
	if basis_error > ANGLE_EPSILON:
		return _miss("basis", basis_error)
	# standing_shape and posture are in the motor record even for stripped actors.
	if block.module_values.has(&"movement.posture.state") and not _posture_matches(post, s):
		return false
	return _continuous_matches(post, s, block)


func _posture_matches(post: MotorState, s: MotorState) -> bool:
	for key: String in PostureRecord.FLAGS_FIELDS:
		if post.get(key) != s.get(key):
			return _miss(key)
	var head_error := post.head_position.distance_to(s.head_position)
	if head_error > LENGTH_EPSILON:
		return _miss("head_position", head_error)
	# Advanced writes cosmetic head bob to Eyes outside the modes integrating eye height.
	var eye_error := absf(post.eye_position.y - s.eye_position.y)
	if s.mode in MOTION_EYE_MODES and eye_error > LENGTH_EPSILON:
		return _miss("eye_position", eye_error)
	return true


func _continuous_matches(post: MotorState, s: MotorState, block: OwnerCheckpointSnapshot) -> bool:
	for key: String in ANGLES:
		var difference := absf(angle_difference(post.get(key), s.get(key)))
		if difference > ANGLE_EPSILON:
			return _miss(key, difference)
	for key: String in FIELD_EPSILONS:
		if key == "bunny_hop_speed" and not block.module_values.has(&"movement.bunny_hop.state"):
			continue
		var predicted: Variant = post.get(key)
		var authoritative: Variant = s.get(key)
		if predicted != authoritative:
			var distance := _difference(predicted, authoritative)
			if distance > FIELD_EPSILONS[key]:
				return _miss(key, distance)
	for key: String in SlideRecord.TIMERS_FIELDS + ["jump_remaining", "regen_remaining"]:
		var difference := absf(post.get(key) - s.get(key))
		if difference > 1.0 / block.rate:
			return _miss(key, difference)
	return true


## Called before Advanced samples the live input source. Keep current look on scene nodes.
func begin_tick() -> void:
	var correction_start := Time.get_ticks_usec() if measure_replay and queued else 0
	replay_usec = 0
	replay_steps = -1
	measured_forced = false
	compared_post = false
	if measure_replay:
		live_usec = 0
		measurement_frame = Engine.get_physics_frames()
		correction_usec = 0
		replay_step_times.clear()
	solver.prepare()
	if not queued or in_transfer:
		return
	var block := queued
	queued = null
	var previous := baseline
	baseline = block
	if (
		active
		and MotorMotionRecord.state(block)
		and previous
		and previous.generation != block.generation
	):
		# A complete legacy excursion can fall between two delivered eligible poses.
		_suspend("mode_transition")
	var first := maxi(block.ack, _floor_sequence) + 1
	var problem := _problem(block, first)
	if block.ack <= newest:
		_last_valid_ack = maxi(_last_valid_ack, block.ack)
	if problem:
		_suspend(problem)
		return
	if solver.room.contact_set:
		solver.room.contact_set.observe(block)
		_actor.player_interaction_component.network_interactions.get_parent().carry.observe_grip(
			block
		)
	var post := post_at(block.ack)
	if not post and previous and previous.ack == block.ack:
		post = MotorMotionRecord.state(previous)
	if active and not post and block.ack > _floor_sequence:
		_suspend("missing_history")
		return
	compared_post = active and post != null
	last_position_error = (
		post.transform.origin.distance_to(MotorMotionRecord.state(block).transform.origin)
		if active and post
		else 0.0
	)
	if measure_replay and compared_post and block.records.has(SeatMotion.KEY):
		var data: PackedByteArray = record_history.post_at(SeatMotion.KEY, block.ack)
		if not data.is_empty():
			var predicted := SeatMotion.new()
			var sealed := SeatMotion.new()
			predicted.read(data)
			sealed.read(block.records[SeatMotion.KEY].payload)
			last_vehicle_error = predicted.drive.pose.origin.distance_to(sealed.drive.pose.origin)
	var matched := _matches(block, previous, post) and record_history.matches(block)
	if matched and solver.room.contact_set:
		matched = solver.room.contact_set.matches(block)
	if measure_replay and force_measurement.is_valid() and compared_post and first <= newest:
		measured_forced = force_measurement.call(block)
		matched = matched and not measured_forced
	support_changed = false
	if matched:
		if solver.room.contact_set:
			solver.room.contact_set.confirm(block)
		_retire(block.ack)
		return
	if measure_replay and last_position_error > 0.02:
		measurement_event.emit("correction", str(last_position_error), block.ack, 0)
	if TRACE.enabled:
		TRACE.event(
			"correction",
			{"ack": block.ack, "tick": block.tick, "newest": newest, "err": last_position_error}
		)
	var started := Time.get_ticks_usec() if measure_replay else 0
	var was_active := state != null
	var old_origin := _actor.position
	var old_eye := _actor.eyes.global_position - support_display_offset
	state = _working
	state.copy_from(MotorMotionRecord.state(block))
	record_history.restore(block)
	if solver.room.contact_set:
		solver.room.contact_set.restore(block)
	var meter := StaminaRecord.tuning(block)
	solver.profile.jump_cost = meter.settings.jump_cost if meter else 0.0
	last_restore_tick = block.tick
	last_replay.clear()
	for seq in range(first, newest + 1):
		var slot := posmod(seq, CAPACITY)
		var step_start := Time.get_ticks_usec() if measure_replay else 0
		if not _advance(_commands[slot], _observed_ticks[slot]):
			# Retry as soon as an eligible checkpoint can supply the dependency.
			_boundary_sequence = seq if was_active else _floor_sequence
			if measure_replay:
				replay_usec = Time.get_ticks_usec() - started
				replay_steps = seq - first + 1
				replay_step_times.append(Time.get_ticks_usec() - step_start)
			_suspend(solver.suspend_reason, solver.room.boundary_collider_id, seq)
			if measure_replay:
				_time_correction(correction_start, block.tick)
			return
		_store_post(slot)
		last_replay.append(seq)
		if solver.room.contact_set and not solver.room.contact_set.members.is_empty():
			solver.room.contact_set.replays += 1
		if measure_replay:
			replay_step_times.append(Time.get_ticks_usec() - step_start)
	if measure_replay:
		replay_usec = Time.get_ticks_usec() - started
		replay_steps = last_replay.size()
	if was_active:
		corrections += 1
	if was_active or following_authority:
		# A correction may replay a newly arrived floor segment. Its display offset
		# already covers the displacement along that segment for the attached viewer.
		if state.support_key and presented_support_key == state.support_key:
			var world: Node = _actor.player_interaction_component.network_interactions.world
			var motion: Variant = MotorReplayStep.Collision.Support.resolve(
				world, state.support_key
			)
			if motion:
				var tick := block.tick + newest - block.ack
				var shift: Vector3 = (
					motion.world_pose(tick) * state.support_local
					- presented_support_pose * state.support_local
				)
				old_origin += solver.world_from_room.basis.inverse() * shift
				old_eye += shift
		_smooth_restore(old_origin, old_eye)
	_retire(block.ack)
	if following_authority and measure_replay:
		measured_resumes += 1
		measurement_event.emit("resume", reason, newest, 0)
	following_authority = false
	reason = ""
	_present_predicted(true)
	_eye_staged = true
	sync_eye()
	if measure_replay:
		_time_correction(correction_start, block.tick)


func _time_correction(started: int, tick: int) -> void:
	correction_usec = Time.get_ticks_usec() - started
	if measured_receive_tick == tick:
		correction_usec += measured_receive_usec


func _hard_reset(detail: String) -> void:
	hard_resets += 1
	if measure_replay:
		measured_resets += 1
		measurement_event.emit("hard_reset", detail, newest, 0)


func fallback_snap(target: Vector3, previous: Vector3) -> bool:
	# Compare consecutive authoritative samples. A sprinting owner can be over
	# a metre ahead of the first fallback sample at WAN latency.
	if following_authority and previous.distance_to(target) > SNAP_DISTANCE:
		_clear_offsets()
		_hard_reset("fallback_distance")
		return true
	return false


func _clear_offsets() -> void:
	_resuming = false
	render_offset = Vector3.ZERO
	_rig_offset = Vector3.ZERO
	_rig.position = _rig_rest
	_actor.eyes.position = Vector3.ZERO


func _smooth_restore(old_origin: Vector3, old_eye: Vector3) -> void:
	var root_motion := solver.world_from_room.basis * (old_origin - state.transform.origin)
	var head_pose := _actor.head.transform
	head_pose.origin = state.head_position
	var target := solver.world_from_room * state.transform * _actor.body.transform
	target = target * _actor.neck.transform * head_pose
	var eye_height := state.eye_position.y if state.mode in MOTION_EYE_MODES else 0.0
	var eye_motion := old_eye - (target * (Vector3.UP * eye_height))
	# During a handoff the displayed root follows a published pose, while
	# state already includes the pending commands. Compare the baseline
	# before replay; accumulated eye compensation is not a teleport.
	var error := last_position_error
	if following_authority:
		error = old_origin.distance_to(MotorMotionRecord.state(baseline).transform.origin)
	if root_motion.length() > SNAP_DISTANCE and error > SNAP_DISTANCE:
		_hard_reset("distance")
		_resuming = false
		render_offset = Vector3.ZERO
		_rig_offset = Vector3.ZERO
	else:
		render_offset = eye_motion
		_rig_offset += root_motion
		_resuming = maxf(render_offset.length(), _rig_offset.length()) > OFFSET_CAP


## Reconciliation precedes live input edges. Move only the gameplay queries in that interval.
func sync_eye() -> void:
	if _eye_staged:
		var head_pose := _actor.head.transform
		head_pose.origin = state.head_position
		var root_pose := solver.world_from_room * state.transform
		_simulation_eye.global_transform = (
			root_pose * _actor.body.transform * _actor.neck.transform * head_pose
		)


func aim_transform() -> Transform3D:
	sync_eye()
	return _simulation_eye.global_transform


func _store_post(slot: int) -> void:
	_posts[slot].copy_from(state)
	_post_valid[slot] = 1


func _retire(ack: int) -> void:
	for seq in range(maxi(_floor_sequence + 1, newest - CAPACITY + 1), ack + 1):
		var slot := posmod(seq, CAPACITY)
		_commands[slot].sequence = -1
		_post_valid[slot] = 0
	_floor_sequence = maxi(_floor_sequence, ack)


## The ordinary send path calls this once even if its packet policy drops the datagram.
func live(raw: ActorCommand) -> void:
	if raw.sequence <= newest:
		return
	var contiguous := raw.sequence == newest + 1
	newest = raw.sequence
	var slot := posmod(newest, CAPACITY)
	var api := _actor.player_interaction_component.network_interactions
	_observed_ticks[slot] = api.world.clock.displayed if api else -1.0
	var command := Channel.freeze(raw, _commands[slot], _wire)
	if not command:
		_commands[slot].sequence = -1
	_post_valid[slot] = 0
	if not active:
		return
	if not contiguous or not command or newest - _floor_sequence > CAPACITY:
		_suspend("missing_history")
		return
	var live_start := Time.get_ticks_usec() if measure_replay else 0
	var was_rolling := state.mode == MotorReplayStep.MODE.ROLLING
	if not _advance(command, _observed_ticks[slot]):
		_boundary_sequence = newest
		_suspend(solver.suspend_reason, solver.room.boundary_collider_id)
		return
	_store_post(slot)
	_actor.transform = state.transform
	if presented_support_key != state.support_key:
		render_offset += support_display_offset
		_rig_offset += support_display_offset
		support_display_offset = Vector3.ZERO
	presented_support_key = state.support_key
	if presented_support_key:
		var world: Node = _actor.player_interaction_component.network_interactions.world
		presented_support_pose = (
			MotorReplayStep
			. Collision
			. Support
			. resolve(world, presented_support_key)
			. world_pose(baseline.tick + newest - baseline.ack)
		)
	_actor.velocity = state.velocity
	_actor.current_moving_state = state.mode as CogitoPlayerAdvanced.MovingState
	_actor.current_body_posture_state = state.posture as CogitoPlayerAdvanced.BodyPostureState
	_actor.head.position = state.head_position
	_eye_staged = false
	_simulation_eye.transform = Transform3D.IDENTITY
	_clip_offset()
	_display_offset()
	var roll_impact := (
		state.last_velocity.y
		if not was_rolling and state.mode == MotorReplayStep.MODE.ROLLING
		else INF
	)
	var vehicle := _actor.current_seat as CogitoVehicle
	if state.is_sitting and vehicle and SeatMotion.predicts_vehicle(vehicle):
		vehicle.vehicle_moved.emit()
	if state.mode == MotorReplayStep.MODE.ROLLING:
		_actor.present_roll_ticks(state.roll_ticks, solver.profile.roll_duration_ticks)
	else:
		_actor.reset_roll_presentation()
	_audio.observe_actor(newest, baseline.revision, state.submerged, roll_impact)
	if measure_replay:
		live_usec = Time.get_ticks_usec() - live_start


func _clip_offset() -> void:
	if render_offset.is_zero_approx():
		return
	var space := _actor.get_world_3d().direct_space_state
	_camera_clearance.transform = Transform3D(Basis.IDENTITY, _actor.head.global_position)
	_camera_clearance.exclude = solver.exclusions
	_camera_clearance.motion = Vector3.ZERO
	if not space.intersect_shape(_camera_clearance, 1).is_empty():
		render_offset = Vector3.ZERO
	else:
		_camera_clearance.motion = render_offset
		render_offset *= space.cast_motion(_camera_clearance)[0]


func render(delta: float) -> void:
	var decay := exp(-log(2.0) * delta / HALF_LIFE)
	if _resuming:
		var excess := maxf(render_offset.length(), _rig_offset.length()) - OFFSET_CAP
		var interval := minf(delta, maxf(0, excess) / maxf(0.01, _actor.walking_speed * 0.5))
		var distance := _actor.walking_speed * 0.5 * interval
		decay = pow(0.5, (delta - interval) / HALF_LIFE)
		render_offset = (
			render_offset.move_toward(render_offset.limit_length(OFFSET_CAP), distance) * decay
		)
		_rig_offset = (
			_rig_offset.move_toward(_rig_offset.limit_length(OFFSET_CAP), distance) * decay
		)
		_resuming = maxf(render_offset.length(), _rig_offset.length()) > OFFSET_CAP
	else:
		render_offset *= decay
		_rig_offset *= decay
	_display_offset()


func _display_offset() -> void:
	if presented_support_key:
		var world: Node = _actor.player_interaction_component.network_interactions.world
		var motion: Variant = MotorReplayStep.Collision.Support.resolve(
			world, presented_support_key
		)
		if motion and not motion is MotorReplayStep.Collision.ContactSpace.Footing:
			support_display_offset = (
				(motion.shown * state.support_local - presented_support_pose * state.support_local)
				if state
				else Vector3.ZERO
			)
	_rig.position = (
		_rig_rest + _actor.global_basis.inverse() * (_rig_offset + support_display_offset)
	)
	var local_offset := (
		_actor.head.global_basis.inverse() * (render_offset + support_display_offset)
	)
	if active and state.mode in MOTION_EYE_MODES:
		local_offset.y += state.eye_position.y
	_actor.eyes.position = local_offset
