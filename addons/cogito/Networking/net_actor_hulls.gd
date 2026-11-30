extends RefCounted
## Read-only movement geometry for observed actors. The rendering bodies can stay disabled.

const Profile := preload("net_sim_profile.gd")
const HISTORY := 128

var _actors: Dictionary[PhysicsBody3D, Hull] = {}


class Hull:
	var rid: RID
	var shape_bits := PackedInt32Array()
	var layer: int
	var samples: Array[Dictionary] = []
	var bits := -2
	var pose: Transform3D

	func place(stamp: float) -> void:
		if samples.is_empty():
			return
		var i := samples.size() - 1
		while i > 0 and samples[i].tick > stamp:
			i -= 1
		var row := samples[i]
		var frame: Transform3D = row.pose
		if i + 1 < samples.size() and stamp > row.tick:
			var next := samples[i + 1]
			frame = frame.interpolate_with(next.pose, inverse_lerp(row.tick, next.tick, stamp))
		elif stamp > row.tick:
			frame.origin += (
				Vector3(row.velocity)
				* minf(stamp - row.tick, 3.0)
				/ Engine.physics_ticks_per_second
			)
		if pose != frame:
			PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM, frame)
			pose = frame
		var enabled: int = row.bits if stamp >= row.tick else 0
		if bits != enabled:
			bits = enabled
			for index in shape_bits.size():
				var disabled := not (bits & (1 << shape_bits[index]))
				PhysicsServer3D.body_set_shape_disabled(rid, index, disabled)


static func active_shapes(node: PhysicsBody3D) -> int:
	var rule: Profile = node.get_meta(&"cogito_actor_profile")
	var bits := 0
	for i in rule.blocking.size():
		if not rule.blocking[i].disabled:
			bits |= 1 << i
	return bits


func bind(node: PhysicsBody3D, space: RID) -> void:
	if _actors.has(node) or not node.has_meta(&"cogito_actor_profile"):
		return
	var rule: Profile = node.get_meta(&"cogito_actor_profile")
	var hull := Hull.new()
	hull.layer = rule.query_layer
	hull.rid = PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(hull.rid, PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_attach_object_instance_id(hull.rid, node.get_instance_id())
	PhysicsServer3D.body_set_collision_layer(hull.rid, rule.query_layer)
	PhysicsServer3D.body_set_collision_mask(hull.rid, 0)
	for owner_id in node.get_shape_owners():
		var bit := rule.blocking.find(node.shape_owner_get_owner(owner_id))
		if bit < 0:
			continue
		var local := node.shape_owner_get_transform(owner_id)
		for slot in node.shape_owner_get_shape_count(owner_id):
			var shape := node.shape_owner_get_shape(owner_id, slot)
			PhysicsServer3D.body_add_shape(hull.rid, shape.get_rid(), local, true)
			hull.shape_bits.append(bit)
	PhysicsServer3D.body_set_space(hull.rid, space)
	_actors[node] = hull
	node.tree_exiting.connect(remove.bind(node), CONNECT_ONE_SHOT)


func observe(
	node: PhysicsBody3D, tick: int, pose: Transform3D, velocity: Vector3, bits: int, reset := false
) -> void:
	var hull := _actors.get(node) as Hull
	if not hull or (not hull.samples.is_empty() and hull.samples.back().tick >= tick and not reset):
		return
	if reset:
		hull.samples.clear()
	hull.samples.append({"tick": tick, "pose": pose, "velocity": velocity, "bits": bits})
	if hull.samples.size() > HISTORY:
		hull.samples.pop_front()


func prepare(stamp: float, mask: int) -> void:
	for hull: Hull in _actors.values():
		if hull.layer & mask:
			hull.place(stamp)


func frame(node: PhysicsBody3D) -> Transform3D:
	return _actors[node].pose if _actors.has(node) else node.global_transform


func rid_for(node: PhysicsBody3D) -> RID:
	return _actors[node].rid if _actors.has(node) else RID()


func remove(node: PhysicsBody3D) -> void:
	if _actors.has(node):
		if node.tree_exiting.is_connected(remove.bind(node)):
			node.tree_exiting.disconnect(remove.bind(node))
		PhysicsServer3D.free_rid(_actors[node].rid)
		_actors.erase(node)


func close() -> void:
	for node in _actors.keys():
		remove(node)
