extends RefCounted
## A short server-tick timeline per avatar. All samples use server level coordinates.

enum Acceptance { REJECTED, ACCEPTED, RESET }

const Clock := preload("net_room_clock.gd")
const Support := preload("net_support_motion.gd")
const MAX_EXTRAPOLATION := Clock.MAX_EXTRAPOLATION
const TELEPORT_DISTANCE := 4.0

## Receipt timestamp for transport diagnostics.
var arrival_usec := 0
var displayed_tick := -1.0
var _frames: Array[Dictionary] = []


## Optional mannequin clip phase for an online, tick-driven roll.
static func roll_phase(actor: CogitoPlayerAdvanced) -> float:
	if (
		not actor.authority_movement
		or actor.current_moving_state != CogitoPlayerAdvanced.MovingState.Rolling
	):
		return -1.0
	var duration := actor.authority_movement.profile.roll_duration_ticks
	return CogitoMovementStep.Roll.phase(actor._motion.roll_ticks, duration)


## Captures the simulated pose after movement. Revision changes force even a small teleport.
static func capture(actor: CogitoPlayerAdvanced, tick: int, revision: int) -> Dictionary:
	return capture_into(actor, tick, revision, {})


static func _floor_provider(actor: CogitoPlayerAdvanced) -> Support:
	if not actor.movement_grounded():
		return null
	var kernel := actor.authority_movement
	if kernel and kernel.contacts:
		return kernel.contacts.floor_support
	for index in actor.get_slide_collision_count():
		var hit := actor.get_slide_collision(index)
		if hit.get_normal().dot(actor.up_direction) >= cos(actor.floor_max_angle):
			var motion: Support = Support.for_contact(
				hit.get_collider(), hit.get_collider_shape_index()
			)
			if motion:
				return motion
	return null


static func capture_into(
	actor: CogitoPlayerAdvanced, tick: int, revision: int, frame: Dictionary
) -> Dictionary:
	frame.tick = tick
	frame.revision = revision
	frame.ack = actor.last_consumed_sequence
	frame.position = actor.position
	frame.velocity = actor.velocity
	frame.yaw = actor.body.rotation.y
	frame.pitch = actor.head.rotation.x
	frame.neck = actor.neck.rotation.y
	frame.height = actor.head.position.y
	frame.moving = int(actor.current_moving_state)
	frame.posture = int(actor.current_body_posture_state)
	frame.sitting = actor.is_sitting
	if (
		actor.initial_collision_mask & CogitoPhysics.CollisionMask.PLAYER
		and actor.has_meta(&"cogito_actor_profile")
	):
		frame.hull_bits = (preload("net_actor_hulls.gd").active_shapes(actor))
	frame.erase("support")
	frame.erase("footing")
	frame.erase("roll_phase")
	frame.erase("seat")
	frame.erase("basis")
	var support_motion := _floor_provider(actor)
	if support_motion:
		frame.support = support_motion.key
		frame.footing = support_motion.target_node.to_local(actor.global_position)
	var phase := roll_phase(actor)
	if phase >= 0:
		frame.roll_phase = phase
	if actor.is_sitting and actor.current_seat:
		var api := actor.player_interaction_component.network_interactions
		if api:
			frame.seat = api.world.entities.id_for(actor.current_seat)
			frame.basis = actor.transform.basis
	return frame


static func discontinuous(last: Dictionary, frame: Dictionary) -> bool:
	var previous: Vector3 = last.position
	return (
		last.revision != frame.revision
		or previous.distance_to(frame.position) > TELEPORT_DISTANCE
		or last.sitting != frame.sitting
	)


## Only an accepted reset replaces position and local look immediately.
func push(frame: Dictionary) -> Acceptance:
	var reset := _frames.is_empty()
	if not reset:
		var last := _frames.back() as Dictionary
		if frame.tick <= last.tick or frame.revision < last.revision:
			return Acceptance.REJECTED
		reset = discontinuous(last, frame)
	if reset:
		_frames.clear()
	if frame.has("owner_state"):
		frame = frame.duplicate()
		frame.erase("owner_state")
	arrival_usec = Time.get_ticks_usec()
	_frames.append(frame)
	if _frames.size() > 32:
		_frames.pop_front()
	return Acceptance.RESET if reset else Acceptance.ACCEPTED


## Latest authoritative frame for owner smoothing and acknowledgement.
func latest() -> Dictionary:
	return _frames.back() if not _frames.is_empty() else {}


## Record the effective sample at presentation, including hold at either history boundary.
func presentation(room_tick: float, rate: int) -> Dictionary:
	if _frames.is_empty():
		return {}
	displayed_tick = clampf(
		room_tick, _frames.front().tick, latest().tick + MAX_EXTRAPOLATION * rate
	)
	return at_tick(displayed_tick, rate)


## Interpolates continuous fields on the shortest angular arc and holds discrete states.
func at_tick(tick: float, rate: int) -> Dictionary:
	if _frames.is_empty():
		return {}
	var before := _frames.front() as Dictionary
	if tick <= before.tick:
		return before
	for after in _frames:
		if tick < after.tick:
			var weight := (tick - float(before.tick)) / float(after.tick - before.tick)
			var pose := before.duplicate()
			var pos: Vector3 = before.position
			var vel: Vector3 = before.velocity
			pose.position = pos.lerp(after.position, weight)
			pose.velocity = vel.lerp(after.velocity, weight)
			if before.has("support"):
				if before.support == after.get("support", 0):
					var local: Vector3 = before.footing
					pose.footing = local.lerp(after.footing, weight)
				else:
					pose.erase("support")
					pose.erase("footing")
			if before.has("roll_phase") and after.has("roll_phase"):
				pose.roll_phase = lerpf(before.roll_phase, after.roll_phase, weight)
			pose.yaw = lerp_angle(before.yaw, after.yaw, weight)
			pose.neck = lerp_angle(before.neck, after.neck, weight)
			pose.pitch = lerpf(before.pitch, after.pitch, weight)
			pose.height = lerpf(before.height, after.height, weight)
			return pose
		before = after
	var extrapolated := before.duplicate()
	var elapsed := minf((tick - float(before.tick)) / rate, MAX_EXTRAPOLATION)
	extrapolated.position += extrapolated.velocity * elapsed
	return extrapolated
