extends RefCounted
## The room collects all actors before applying one net impulse to each Jolt body.

var applications := 0
var _pending := {}


## xyz is the horizontal normal target speed. w is the actor's impulse budget.
static func _intent(normal: Vector3, requested: Vector3, walk: float, force: float) -> Vector4:
	var inward := -normal.slide(Vector3.UP).normalized()
	var approach := maxf(requested.dot(inward), 0.0)
	if approach <= 0 or walk <= 0:
		return Vector4.ZERO
	var fraction := clampf(approach / maxf(walk, requested.slide(Vector3.UP).length()), 0, 1)
	var speed := minf(approach, walk * 0.05 * fraction * fraction)
	return Vector4(inward.x * speed, 0, inward.z * speed, force * fraction)


static func _resolve(target: Vector3, velocity: Vector3, mass: float, cap: float) -> Vector3:
	var inward := target.normalized()
	var closing := maxf(0, target.length() - velocity.dot(inward))
	return inward * minf(mass * closing, cap)


static func impulse(
	normal: Vector3, requested: Vector3, velocity: Vector3, mass: float, walk: float, force: float
) -> Vector3:
	var intent := _intent(normal, requested, walk, force)
	return _resolve(Vector3(intent.x, 0, intent.z), velocity, mass, intent.w)


func collect(
	actor: StringName,
	prop: RigidBody3D,
	normal: Vector3,
	request: Vector3,
	walk: float,
	force: float
) -> void:
	if prop.freeze:
		return
	var pair: Dictionary = _pending.get_or_add(
		prop, {"velocity": prop.linear_velocity, "actors": {}}
	)
	var intent := _intent(normal, request, walk, force)
	var previous: Vector4 = pair.actors.get(actor, Vector4.ZERO)
	if intent.w > previous.w:
		pair.actors[actor] = intent


func flush() -> void:
	for instance in _pending:
		if not is_instance_valid(instance):
			continue
		var prop := instance as RigidBody3D
		if prop.freeze:
			continue
		var row: Dictionary = _pending[prop]
		var actors: Array = row.actors.keys()
		actors.sort()
		var target := Vector3.ZERO
		var cap := 0.0
		for actor: StringName in actors:
			var intent: Vector4 = row.actors[actor]
			target += Vector3(intent.x, 0, intent.z)
			cap = maxf(cap, intent.w)
		var total := _resolve(target, row.velocity, prop.mass, cap)
		if not total.is_zero_approx():
			prop.apply_central_impulse(total)
			applications += 1
	_pending.clear()
