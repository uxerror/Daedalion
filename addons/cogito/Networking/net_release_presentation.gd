extends RefCounted
## Only the former holder samples this body on its command clock. Keep progressing along the
## trajectory when retiring the lead, even if an observation arrives out of phase with render.

const Flight := preload("net_release_flight.gd")
const Timeline := preload("net_body_timeline.gd")
const RoomClock := preload("net_room_clock.gd")
const MAX_LEAD_SECONDS := 0.30
const SLOW_CLOCK_RATE := 0.35
const ROLLING_CLOCK_RATE := 0.98
const FULL_SPEED_SECONDS := 3.0
const SLOW_SPEED_SQUARED := 0.25

var flight: Flight
var release_tick := -1
var last_private_tick := -1.0
var tick := -1.0
var _previous_owner := -1.0
var _closing := false
var _started := -1.0
var _last_fast := -1
var _offset := Transform3D.IDENTITY
var _query := PhysicsTestMotionParameters3D.new()
var _hit := PhysicsTestMotionResult3D.new()
var _shape_cast := PhysicsShapeQueryParameters3D.new()


func finished(render_tick: float) -> bool:
	return _closing and is_equal_approx(tick, render_tick)


func pose(
	line: Timeline,
	body: RigidBody3D,
	proxy: RID,
	owner: float,
	render: float,
	delta: float,
	last: Transform3D
) -> Transform3D:
	var rate := Engine.physics_ticks_per_second
	var newest: Array = line._frames.back()
	var velocity: Vector3 = newest[2]
	var horizon := clampf((owner - render) / rate, RoomClock.MAX_EXTRAPOLATION, MAX_LEAD_SECONDS)
	var first := tick < 0.0
	var angular: Vector3 = newest[3]
	var slow := maxf(velocity.length_squared(), angular.length_squared()) < SLOW_SPEED_SQUARED
	_advance_clock(owner, render, slow, line.tick)
	if flight and (line.tick <= release_tick or tick > line.tick):
		var confirmed := line.tick if line.tick > release_tick else int(last_private_tick)
		var limit := confirmed + horizon * rate
		line.displayed_tick = minf(tick, limit)
		var forecast: Variant = flight.sample(
			line, line.displayed_tick, release_tick, confirmed, ceili(MAX_LEAD_SECONDS * rate)
		)
		if forecast != null:
			return forecast
	var result := line.pose(tick, rate, null, horizon)
	var dt := (line.displayed_tick - line.tick) / rate
	if dt > 0.0:
		# Jolt integrates the new velocity each tick. Include its gravity and linear drag.
		_query.from = newest[1]
		_query.margin = 0.0001
		var gravity: Vector3 = ProjectSettings.get_setting("physics/3d/default_gravity_vector")
		gravity *= (
			float(ProjectSettings.get_setting("physics/3d/default_gravity")) * body.gravity_scale
		)
		var drag := body.linear_damp
		if body.linear_damp_mode == RigidBody3D.DAMP_MODE_COMBINE:
			drag += float(ProjectSettings.get_setting("physics/3d/default_linear_damp"))
		var motion := (velocity + (gravity - velocity * drag) * ((dt + 1.0 / rate) * 0.5)) * dt
		_query.motion = motion
		var fraction := _travel_fraction(body, proxy) if proxy.is_valid() else 1.0
		if fraction < 1.0:
			motion *= fraction
			result = line.pose(line.tick + dt * fraction * rate, rate, null, horizon)
		result.origin = _query.from.origin + motion
	if first:
		# Only the residual between predictions at the SAME time is a spatial correction.
		_offset = Transform3D(result.basis.inverse() * last.basis, last.origin - result.origin)
	var shown := Transform3D(result.basis * _offset.basis, result.origin + _offset.origin)
	_offset = Transform3D.IDENTITY.interpolate_with(_offset, exp(-delta * 12.0))
	return shown


func _travel_fraction(body: RigidBody3D, proxy: RID) -> float:
	if PhysicsServer3D.body_test_motion(proxy, _query, _hit):
		return _hit.get_collision_safe_fraction()
	# Jolt's body motion test can miss the next surface while sliding in contact
	# with another. Sweep the enabled shapes from the same authoritative pose.
	var space := PhysicsServer3D.space_get_direct_state(PhysicsServer3D.body_get_space(proxy))
	_shape_cast.exclude = [proxy]
	_shape_cast.collision_mask = PhysicsServer3D.body_get_collision_mask(proxy)
	_shape_cast.margin = _query.margin
	_shape_cast.motion = _query.motion
	var fraction := 1.0
	for owner_id in body.get_shape_owners():
		if body.is_shape_owner_disabled(owner_id):
			continue
		_shape_cast.transform = _query.from * body.shape_owner_get_transform(owner_id)
		for slot in body.shape_owner_get_shape_count(owner_id):
			_shape_cast.shape = body.shape_owner_get_shape(owner_id, slot)
			fraction = minf(fraction, space.cast_motion(_shape_cast)[0])
	return fraction


func _advance_clock(owner: float, render: float, slow: bool, newest: int) -> void:
	if not slow:
		_last_fast = newest
	if tick < 0:
		_started = owner
		tick = floorf(owner) if flight else minf(last_private_tick, owner)
	else:
		var elapsed := maxf(0, owner - _previous_owner)
		# The entire delayed interval must be quiet before retiring quickly.
		var quiet := slow and render > _last_fast and newest > release_tick
		var rolling := owner - _started >= FULL_SPEED_SECONDS * Engine.physics_ticks_per_second
		_closing = quiet or rolling
		if _closing:
			var scale := SLOW_CLOCK_RATE if quiet else ROLLING_CLOCK_RATE
			tick = minf(tick + elapsed, maxf(render, tick + elapsed * scale))
		else:
			tick += elapsed
	_previous_owner = owner
