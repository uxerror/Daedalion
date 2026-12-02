extends RefCounted
## A free convex prop is advanced only in the owner's query space.

const Space := preload("net_contact_space.gd")
const SLIDES := 4
const ANGULAR_STEPS := 8
const ANGULAR_STEP := PI / 90.0
const MARGIN := 0.0001

const JOLT := "physics/jolt_physics_3d/simulation/"

static var _ccd_threshold: float = ProjectSettings.get_setting(
	JOLT + "continuous_cd_movement_threshold"
)
static var _contact_distance: float = ProjectSettings.get_setting(
	JOLT + "speculative_contact_distance"
)
static var _slop: float = ProjectSettings.get_setting(JOLT + "penetration_slop")
static var _recovery_fraction := (
	1.0
	- pow(
		1.0 - float(ProjectSettings.get_setting(JOLT + "baumgarte_stabilization_factor")),
		int(ProjectSettings.get_setting(JOLT + "position_steps"))
	)
)

var pose := Transform3D.IDENTITY
var linear := Vector3.ZERO
var angular := Vector3.ZERO
var sleeping := false
var frozen := false
var ground := 0
var attachment := Vector3.ZERO
var normal := Vector3.ZERO
var grip_friction := false
var locked_ccd := false
var locked_discrete := false
var blocked := false
var _params := PhysicsTestMotionParameters3D.new()
var _hit := PhysicsTestMotionResult3D.new()


func capture(body: PhysicsBody3D) -> void:
	pose = body.global_transform
	linear = PhysicsServer3D.body_get_state(
		body.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY
	)
	angular = PhysicsServer3D.body_get_state(
		body.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY
	)
	sleeping = (
		body.sleeping
		if body is RigidBody3D
		else PhysicsServer3D.body_get_state(body.get_rid(), PhysicsServer3D.BODY_STATE_SLEEPING)
	)
	frozen = body is RigidBody3D and body.freeze


func encode() -> PackedByteArray:
	var fields := PackedFloat32Array()
	for value: Vector3 in [
		pose.origin, pose.basis.x, pose.basis.y, pose.basis.z, linear, angular, attachment, normal
	]:
		fields.append(value.x)
		fields.append(value.y)
		fields.append(value.z)
	var payload := fields.to_byte_array()
	payload.resize(101)
	payload.encode_u32(96, ground)
	payload[100] = int(sleeping) | (int(frozen) << 1)
	return payload


func decode(bytes: PackedByteArray) -> bool:
	if bytes.size() != 101 or bytes[100] > 3:
		return false
	var axes := PackedVector3Array()
	for i in range(0, 96, 12):
		var v := Vector3(
			bytes.decode_float(i), bytes.decode_float(i + 4), bytes.decode_float(i + 8)
		)
		if not v.is_finite():
			return false
		axes.append(v)
	pose = Transform3D(Basis(axes[1], axes[2], axes[3]), axes[0])
	linear = axes[4]
	angular = axes[5]
	attachment = axes[6]
	normal = axes[7]
	ground = bytes.decode_u32(96)
	sleeping = bool(bytes[100] & 1)
	frozen = bool(bytes[100] & 2)
	return not is_zero_approx(pose.basis.determinant())


func advance(
	space: Space, proxy: Space.Proxy, dt: float, impulse := Vector3.ZERO, carry := Vector3.ZERO
) -> void:
	var body: Variant = proxy.source
	blocked = false
	space.place(proxy, pose)
	if frozen or (sleeping and impulse.is_zero_approx() and carry.is_zero_approx()):
		return
	_params.margin = MARGIN
	_params.recovery_as_collision = true
	var locked_grip := locked_ccd or locked_discrete
	if not locked_grip and _overlaps(proxy.rid, pose):
		blocked = true
		return
	sleeping = false
	linear += impulse / body.mass
	var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
	var direction: Vector3 = ProjectSettings.get_setting("physics/3d/default_gravity_vector")
	linear += direction * gravity * body.gravity_scale * dt
	var drag: float = body.linear_damp
	if body.linear_damp_mode == RigidBody3D.DAMP_MODE_COMBINE:
		drag += float(ProjectSettings.get_setting("physics/3d/default_linear_damp"))
	var spin_drag: float = body.angular_damp
	if body.angular_damp_mode == RigidBody3D.DAMP_MODE_COMBINE:
		spin_drag += float(ProjectSettings.get_setting("physics/3d/default_angular_damp"))
	linear *= maxf(0, 1.0 - drag * dt)
	angular *= maxf(0, 1.0 - spin_drag * dt)
	var motion := linear * dt + carry
	if not (locked_grip and _locked_contact(space, proxy, motion, dt)):
		if locked_grip and _overlaps(proxy.rid, pose):
			blocked = true
			return
		_slide(proxy.rid, motion)
	if not angular.is_zero_approx():
		_rotate(proxy.rid, dt)
	space.place(proxy, pose)


## A locked body's resting overlap still permits sliding and lifting off the surface.
## Replay the discrete Jolt constraints, including speculative contacts. Authored CCD
## uses the swept solver above its movement threshold.
func _locked_contact(space: Space, proxy: Space.Proxy, motion: Vector3, dt: float) -> bool:
	if (
		proxy.shapes.size() != 1
		or not (proxy.shapes[0] is CylinderShape3D or proxy.shapes[0] is BoxShape3D)
		or (proxy.material and proxy.material.bounce > 0)
	):
		return false
	var shape := proxy.shapes[0]
	var local := PhysicsServer3D.body_get_shape_transform(proxy.rid, 0)
	if locked_ccd:
		var scale := (pose * local).basis.get_scale().abs()
		var extent: Vector3
		if shape is CylinderShape3D:
			extent = Vector3(shape.radius, shape.height * 0.5, shape.radius)
		else:
			extent = (shape as BoxShape3D).size * 0.5
		extent *= scale
		if motion.length() >= extent[extent.min_axis_index()] * _ccd_threshold:
			return false
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.transform = pose * local
	query.exclude = [proxy.rid]
	query.collision_mask = proxy.mask
	query.margin = _contact_distance
	var direct := space.world.direct_space_state
	var surfaces: Array[Space.Proxy] = []
	var excluded: Array[RID] = []
	for row in direct.intersect_shape(query, 8):
		var surface := space.by_rid.get(row.rid) as Space.Proxy
		if not _static_surface(surface):
			return false
		if not surfaces.has(surface):
			surfaces.append(surface)
			excluded.append(surface.rid)
	_params.from = pose
	_params.motion = motion
	while surfaces.size() <= 2:
		_params.exclude_bodies = excluded
		var hit := PhysicsServer3D.body_test_motion(proxy.rid, _params, _hit)
		_params.exclude_bodies = []
		if not hit:
			break
		var other := space.by_rid.get(_hit.get_collider_rid()) as Space.Proxy
		if not _static_surface(other):
			return false
		surfaces.append(other)
		excluded.append(other.rid)
	return (
		not surfaces.is_empty()
		and surfaces.size() <= 2
		and _integrate_contacts(direct, query, proxy, surfaces, motion, dt)
	)


func _static_surface(other: Space.Proxy) -> bool:
	return (
		other
		and (other.source is StaticBody3D or other.source is CSGShape3D or other.source is GridMap)
		and not other.provider
		and not other.shape_tracks
		and (not other.material or other.material.bounce <= 0)
	)


func _integrate_contacts(
	direct: PhysicsDirectSpaceState3D,
	query: PhysicsShapeQueryParameters3D,
	proxy: Space.Proxy,
	surfaces: Array[Space.Proxy],
	motion: Vector3,
	dt: float
) -> bool:
	var velocity := linear
	var recover := Vector3.ZERO
	var last_normal := Vector3.ZERO
	var start := query.transform
	for surface in surfaces:
		query.exclude = [proxy.rid]
		if surfaces.size() == 2:
			var other := surfaces[1] if surface == surfaces[0] else surfaces[0]
			query.exclude = [proxy.rid, other.rid]
		var contact := direct.get_rest_info(query)
		if contact.get("rid") != surface.rid:
			# A short discrete step may reach a surface. Sweep if it would pass through.
			query.transform = start.translated(motion)
			var reaches: bool = direct.get_rest_info(query).get("rid") == surface.rid
			query.transform = start
			if not reaches:
				return false
			continue
		var n: Vector3 = contact.normal
		var depth := _depth(direct.collide_shape(query, 8), n) - query.margin
		var speed := velocity.dot(n)
		var pressure := maxf(-speed + minf(depth, 0) / dt, 0)
		velocity = velocity.slide(n).move_toward(Vector3.ZERO, pressure * _friction(proxy, surface))
		velocity += n * (speed + pressure)
		recover += n * maxf(0, depth - velocity.dot(n) * dt - _slop)
		last_normal = n
	linear = velocity
	normal = last_normal
	pose.origin += linear * dt + recover * _recovery_fraction
	return true


func _depth(pairs: PackedVector3Array, n: Vector3) -> float:
	var deepest := 0.0
	for i in range(0, pairs.size(), 2):
		deepest = maxf(deepest, (pairs[i + 1] - pairs[i]).dot(n))
	return deepest


func _friction(proxy: Space.Proxy, other: Space.Proxy) -> float:
	var friction_a := proxy.material.friction if proxy.material else 1.0
	var friction_b := other.material.friction if other.material else 1.0
	var friction := minf(friction_a, friction_b)
	if proxy.material and proxy.material.rough:
		friction = friction_a
	if other.material and other.material.rough:
		friction = (
			maxf(friction_a, friction_b) if proxy.material and proxy.material.rough else friction_b
		)
	return friction


func _overlaps(rid: RID, candidate: Transform3D) -> bool:
	_params.from = candidate
	_params.motion = Vector3.ZERO
	return (
		PhysicsServer3D.body_test_motion(rid, _params, _hit)
		and _hit.get_collision_depth() > MARGIN * 2
	)


func _slide(rid: RID, motion: Vector3) -> void:
	normal = Vector3.ZERO
	for i in SLIDES:
		if motion.is_zero_approx():
			return
		_params.from = pose
		_params.motion = motion
		var collision := PhysicsServer3D.body_test_motion(rid, _params, _hit)
		var travel := _hit.get_travel()
		var rest := _hit.get_remainder()
		var n := _hit.get_collision_normal() if collision else Vector3.ZERO
		var next := pose.translated(travel)
		if _overlaps(rid, next):
			blocked = true
			return
		pose = next
		if not collision:
			return
		normal = n
		linear -= n * minf(0.0, linear.dot(n))
		motion = rest - n * minf(0.0, rest.dot(n))
		if grip_friction:
			var other := PhysicsServer3D.body_get_object_instance_id(rid)
			var prop := instance_from_id(other) as RigidBody3D
			var friction := 1.0
			if prop and prop.physics_material_override:
				friction = prop.physics_material_override.friction
			motion = motion.move_toward(Vector3.ZERO, absf(rest.dot(n)) * friction)
	blocked = not motion.is_zero_approx()


## Sweep the orientation without adding spin to a locked carried body.
func turn(rid: RID, spin: Vector3) -> void:
	if spin.is_zero_approx():
		return
	_params.margin = MARGIN
	_params.recovery_as_collision = true
	var previous := angular
	angular = spin
	_rotate(rid, 1.0 / Engine.physics_ticks_per_second)
	angular = previous


func limit_drive(rid: RID, velocity: Vector3, dt: float, discrete_shape: Shape3D = null) -> Vector3:
	_params.from = pose
	_params.motion = velocity * dt
	_params.margin = MARGIN
	_params.recovery_as_collision = false
	if PhysicsServer3D.body_test_motion(rid, _params, _hit):
		# Forced CCD owns established contacts on the legacy carry path.
		if not discrete_shape and _hit.get_collision_safe_fraction() <= 0.01:
			return velocity
		# Jolt resolves a discrete strike at its end pose. Clipping a glancing strike
		# early changes the tangential trajectory. Only guard a step past the obstacle.
		if discrete_shape:
			var query := PhysicsShapeQueryParameters3D.new()
			query.shape = discrete_shape
			query.transform = (
				pose.translated(velocity * dt) * PhysicsServer3D.body_get_shape_transform(rid, 0)
			)
			query.collision_mask = PhysicsServer3D.body_get_collision_mask(rid)
			query.margin = _contact_distance
			query.exclude = [rid]
			var direct := PhysicsServer3D.space_get_direct_state(
				PhysicsServer3D.body_get_space(rid)
			)
			for row in direct.intersect_shape(query):
				if row.rid == _hit.get_collider_rid():
					return velocity
		var n := _hit.get_collision_normal()
		var leftover := maxf(0.0, -_hit.get_remainder().dot(n) - MARGIN)
		velocity += n * (leftover / dt)
	return velocity


func display_origin(rid: RID, offset: Vector3) -> Vector3:
	if offset.is_zero_approx():
		return pose.origin
	_params.from = pose
	_params.margin = MARGIN
	_params.motion = offset
	if PhysicsServer3D.body_test_motion(rid, _params, _hit):
		return pose.origin + offset * _hit.get_collision_safe_fraction()
	return pose.origin + offset


func _rotate(rid: RID, dt: float) -> void:
	var angle := angular.length() * dt
	var steps := mini(ANGULAR_STEPS, ceili(angle / ANGULAR_STEP))
	var increment := minf(angle / steps, ANGULAR_STEP)
	var axis := angular.normalized()
	for i in steps:
		var next := Transform3D(pose.basis.rotated(axis, increment), pose.origin)
		if _overlaps(rid, next):
			angular = Vector3.ZERO
			blocked = true
			return
		pose = next
	blocked = blocked or angle > ANGULAR_STEP * ANGULAR_STEPS
