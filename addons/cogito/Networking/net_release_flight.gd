extends RefCounted
## A visual rigid body in the owner's private collision space. Layer zero keeps it out
## of scene queries. Jolt supplies the contact response during the snapshot delay.

const Body := preload("net_contact_body.gd")
const Timeline := preload("net_body_timeline.gd")

const MAX_CONTACT_ERROR := 0.05

var _rid: RID
var _seed_frame := 0
var _seed_tick := 0
var _observed := -1
var _stalled_at := -1
var _last_contact := -1
var _history: Array[Array] = []
var _cast := PhysicsTestMotionParameters3D.new()
var _hit := PhysicsTestMotionResult3D.new()
var _center := Vector3.ZERO
var _proxy: RID


func _init(body: RigidBody3D, proxy: RID, at: int, state: Body) -> void:
	_seed_frame = Engine.get_physics_frames()
	_seed_tick = at
	_proxy = proxy
	_cast.margin = Body.MARGIN
	_rid = PhysicsServer3D.body_create()
	var live := body.get_rid()
	for owner_id in body.get_shape_owners():
		for slot in body.shape_owner_get_shape_count(owner_id):
			var shape := body.shape_owner_get_shape(owner_id, slot)
			PhysicsServer3D.body_add_shape(
				_rid,
				shape.get_rid(),
				body.shape_owner_get_transform(owner_id),
				body.is_shape_owner_disabled(owner_id)
			)
	for param in range(PhysicsServer3D.BODY_PARAM_MAX):
		if (
			param != PhysicsServer3D.BODY_PARAM_CENTER_OF_MASS
			or body.center_of_mass_mode == RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
		):
			PhysicsServer3D.body_set_param(_rid, param, PhysicsServer3D.body_get_param(live, param))
	var mode := (
		PhysicsServer3D.BODY_MODE_RIGID_LINEAR
		if body.lock_rotation
		else PhysicsServer3D.BODY_MODE_RIGID
	)
	PhysicsServer3D.body_set_mode(_rid, mode)
	for index in 6:
		var axis := 1 << index
		PhysicsServer3D.body_set_axis_lock(_rid, axis, body.get_axis_lock(axis))
	PhysicsServer3D.body_set_collision_layer(_rid, 0)
	PhysicsServer3D.body_set_collision_mask(_rid, body.collision_mask)
	PhysicsServer3D.body_add_collision_exception(_rid, proxy)
	PhysicsServer3D.body_set_enable_continuous_collision_detection(_rid, body.continuous_cd)
	PhysicsServer3D.body_set_max_contacts_reported(_rid, 1)
	PhysicsServer3D.body_set_state_sync_callback(_rid, _physics_state)
	PhysicsServer3D.body_set_space(_rid, PhysicsServer3D.body_get_space(proxy))
	_set_state(state.pose, state.linear, state.angular)
	_history.append([at, state.pose])


func _physics_state(state: PhysicsDirectBodyState3D) -> void:
	if state.get_contact_count() > 0:
		_last_contact = current_tick()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rid.is_valid():
		PhysicsServer3D.free_rid(_rid)


func _set_state(pose: Transform3D, linear: Vector3, angular: Vector3) -> void:
	PhysicsServer3D.body_set_state(_rid, PhysicsServer3D.BODY_STATE_TRANSFORM, pose)
	PhysicsServer3D.body_set_state(_rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, linear)
	PhysicsServer3D.body_set_state(_rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, angular)


## Integrate from the last packet on the server's fixed steps. If a cast reaches a
## surface, the running Jolt body already includes its impulse and angular response.
func _observe(line: Timeline, at: int, rate: int) -> void:
	var latest: Array = line._frames.back()
	var base: Transform3D = latest[1]
	var velocity: Vector3 = latest[2]
	var angular: Vector3 = latest[3]
	var direct := PhysicsServer3D.body_get_direct_state(_rid)
	if not direct:
		return
	_center = direct.center_of_mass_local
	# A linear shape cast cannot reconstruct an impulse from a rotating rim.
	# Keep the solved contact interval when the packet confirms its starting pose.
	var expected := _sample_history(line.tick)
	var agrees := expected.origin.distance_to(base.origin) <= MAX_CONTACT_ERROR
	if _last_contact >= line.tick and _stalled_at < 0 and agrees:
		return
	var com := base * _center
	var gravity := direct.total_gravity
	var dt := 1.0 / rate
	var linear_factor := maxf(0, 1 - direct.total_linear_damp * dt)
	var angular_factor := maxf(0, 1 - direct.total_angular_damp * dt)
	for step in at - line.tick:
		_cast.from = base
		velocity = velocity * linear_factor + gravity * dt
		com += velocity * dt
		angular *= angular_factor
		if not angular.is_zero_approx():
			base.basis = base.basis.rotated(angular.normalized(), angular.length() * dt)
		base.origin = com - base.basis * _center
		_cast.motion = base.origin - _cast.from.origin
		if PhysicsServer3D.body_test_motion(_proxy, _cast, _hit):
			# An unexpected collision/impulse can invalidate the private trajectory.
			# Only retain it if it agreed with the packet at the packet's own time.
			if _stalled_at >= 0 or not agrees:
				base.origin = _cast.from.origin + _cast.motion * _hit.get_collision_safe_fraction()
				_set_state(base, velocity, angular)
			return
	_set_state(base, velocity, angular)


func _sample_history(tick: float) -> Transform3D:
	var previous: Array = _history.front()
	if tick <= previous[0]:
		return previous[1]
	for frame in _history:
		if frame[0] > tick:
			var weight := inverse_lerp(previous[0], frame[0], tick)
			return (previous[1] as Transform3D).interpolate_with(frame[1], weight)
		previous = frame
	return previous[1]


func current_tick() -> int:
	return _seed_tick + Engine.get_physics_frames() - _seed_frame


## A stream still delivering packets outside the forecast horizon uses bounded timeline samples.
func sample(line: Timeline, tick: float, release: int, confirmed: int, budget: int) -> Variant:
	var at := current_tick()
	var rate := Engine.physics_ticks_per_second
	if at > confirmed + budget:
		if _stalled_at < 0:
			PhysicsServer3D.body_set_state(_rid, PhysicsServer3D.BODY_STATE_SLEEPING, true)
			_stalled_at = confirmed
		if confirmed == _stalled_at:
			return _sample_history(tick)
		return null
	if line.tick > maxi(_observed, release) and at >= line.tick and at - line.tick <= budget:
		_observed = line.tick
		_observe(line, at, rate)
		_stalled_at = -1
	var current: Transform3D = PhysicsServer3D.body_get_state(
		_rid, PhysicsServer3D.BODY_STATE_TRANSFORM
	)
	if at > _history.back()[0]:
		_history.append([at, current])
		while _history.size() > budget + 2:
			_history.pop_front()
	if tick <= at:
		return _sample_history(tick)
	# Continue between physics steps at render frequency, bounded by the next step.
	var dt := minf(1, tick - at) / rate
	var linear: Vector3 = PhysicsServer3D.body_get_state(
		_rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY
	)
	var spin: Vector3 = PhysicsServer3D.body_get_state(
		_rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY
	)
	var next := current
	if not spin.is_zero_approx():
		next.basis = current.basis.rotated(spin.normalized(), spin.length() * dt)
	next.origin = current * _center + linear * dt - next.basis * _center
	_cast.from = current
	_cast.motion = next.origin - current.origin
	if PhysicsServer3D.body_test_motion(_proxy, _cast, _hit):
		return current.interpolate_with(next, _hit.get_collision_safe_fraction())
	return next
