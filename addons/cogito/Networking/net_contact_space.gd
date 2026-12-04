extends RefCounted
## Room-local collision geometry. Only static proxy RIDs are repositioned by a query.

const Support := preload("net_support_motion.gd")
const HISTORY := 128

var pending_impulses := {}
var actors := preload("net_actor_hulls.gd").new()
var world := World3D.new()
var proxies: Dictionary[Node3D, Proxy] = {}
var by_rid: Dictionary[RID, Proxy] = {}
var handles: Dictionary[int, Proxy] = {}
var _by_live_rid: Dictionary[RID, RID] = {}
var _moving: Array[Proxy] = []


class Proxy:
	var rid: RID
	var source: Node3D
	var address: String
	var layer: int
	var mask: int
	var material: PhysicsMaterial
	var pose: Transform3D
	var bind_pose: Transform3D
	var provider: Support
	var shapes: Array[Shape3D] = []
	var handle := 0
	var impulses: DemoCheckpointRecords.Impulses
	var footing: Footing
	var shape_tracks := {}
	var samples: Array[Dictionary] = []

	func sample_at(tick: int) -> Dictionary:
		for i in range(samples.size() - 1, -1, -1):
			if samples[i].tick <= tick:
				return samples[i]
		return {}

	func observed_pose(tick: int) -> Transform3D:
		var sample := sample_at(tick)
		if sample.is_empty():
			return bind_pose
		var result: Transform3D = sample.pose
		if sample.rest or sample.tick == tick:
			return result
		var dt := mini(tick - int(sample.tick), 3) / float(Engine.physics_ticks_per_second)
		result.origin += sample.linear * dt
		var spin: Vector3 = sample.angular
		if not spin.is_zero_approx():
			result.basis = result.basis.rotated(spin.normalized(), spin.length() * dt)
		return result


class Footing:
	extends Support
	var proxy: Proxy
	var predicted_tick := -2
	var previous := Transform3D.IDENTITY
	var predicted := Transform3D.IDENTITY

	func world_pose(tick: float) -> Transform3D:
		if tick == predicted_tick:
			return predicted
		if tick == predicted_tick - 1:
			return previous
		return proxy.observed_pose(int(tick))


func bind(root: Node, prefix := "") -> void:
	var nodes: Array[Node] = [root]
	nodes.append_array(root.find_children("*", "Node3D", true, false))
	for candidate in nodes:
		var node := candidate as Node3D
		if not node or proxies.has(node):
			continue
		if node != root and CogitoLevel.root_of(node) != CogitoLevel.root_of(root):
			continue
		var proxy: Proxy
		if (
			node is PhysicalBone3D
			and node.find_children("*", "CogitoCarryableComponent", false, false)
		):
			proxy = _collision_object(node)
			# A selected bone supplies a sweep hull, never an extra locomotion obstacle.
			PhysicsServer3D.body_set_collision_layer(proxy.rid, 0)
		elif node is StaticBody3D or node is RigidBody3D or node is Area3D:
			proxy = _collision_object(node)
		elif node is CSGShape3D and node.is_root_shape() and node.use_collision:
			proxy = _csg(node)
		elif node is GridMap and node.mesh_library:
			proxy = _grid(node)
		if proxy:
			proxy.address = prefix + str(root.get_path_to(node))
			proxies[node] = proxy
			by_rid[proxy.rid] = proxy
			if node is CollisionObject3D:
				_by_live_rid[node.get_rid()] = proxy.rid
			if proxy.provider or not proxy.shape_tracks.is_empty() or node is RigidBody3D:
				_moving.append(proxy)
			node.tree_exiting.connect(_remove.bind(node), CONNECT_ONE_SHOT)


func _make(node: Node3D) -> Proxy:
	var proxy := Proxy.new()
	proxy.source = node
	proxy.bind_pose = node.global_transform
	proxy.pose = proxy.bind_pose
	proxy.layer = node.get("collision_layer")
	proxy.mask = node.get("collision_mask")
	if node.has_meta(&"cogito_motion"):
		proxy.provider = node.get_meta(&"cogito_motion")
	if node is Area3D:
		proxy.rid = PhysicsServer3D.area_create()
		PhysicsServer3D.area_attach_object_instance_id(proxy.rid, node.get_instance_id())
		PhysicsServer3D.area_set_collision_layer(proxy.rid, proxy.layer)
		PhysicsServer3D.area_set_collision_mask(proxy.rid, 0)
		PhysicsServer3D.area_set_transform(proxy.rid, proxy.pose)
		PhysicsServer3D.area_set_space(proxy.rid, world.space)
	else:
		proxy.rid = PhysicsServer3D.body_create()
		PhysicsServer3D.body_set_mode(proxy.rid, PhysicsServer3D.BODY_MODE_STATIC)
		PhysicsServer3D.body_attach_object_instance_id(proxy.rid, node.get_instance_id())
		PhysicsServer3D.body_set_collision_layer(proxy.rid, proxy.layer)
		PhysicsServer3D.body_set_collision_mask(proxy.rid, proxy.mask)
		PhysicsServer3D.body_set_state(proxy.rid, PhysicsServer3D.BODY_STATE_TRANSFORM, proxy.pose)
		PhysicsServer3D.body_set_space(proxy.rid, world.space)
	return proxy


func _collision_object(node: CollisionObject3D) -> Proxy:
	var proxy := _make(node)
	if node is StaticBody3D or node is RigidBody3D:
		proxy.material = node.physics_material_override
		if proxy.material:
			for param in [PhysicsServer3D.BODY_PARAM_FRICTION, PhysicsServer3D.BODY_PARAM_BOUNCE]:
				PhysicsServer3D.body_set_param(
					proxy.rid, param, PhysicsServer3D.body_get_param(node.get_rid(), param)
				)
	var indexed := {}
	for owner_id in node.get_shape_owners():
		for slot in node.shape_owner_get_shape_count(owner_id):
			indexed[node.shape_owner_get_shape_index(owner_id, slot)] = [owner_id, slot]
	for index in indexed.size():
		var owner_id: int = indexed[index][0]
		var slot: int = indexed[index][1]
		var shape := node.shape_owner_get_shape(owner_id, slot)
		var local := node.shape_owner_get_transform(owner_id)
		var disabled := node.is_shape_owner_disabled(owner_id)
		var hull := node.shape_owner_get_owner(owner_id)
		if hull and hull.has_meta(&"cogito_motion") and not node is Area3D:
			proxy.shape_tracks[index] = hull.get_meta(&"cogito_motion")
			shape = shape.duplicate()
		proxy.shapes.append(shape)
		if node is Area3D:
			PhysicsServer3D.area_add_shape(proxy.rid, shape.get_rid(), local, disabled)
		else:
			PhysicsServer3D.body_add_shape(proxy.rid, shape.get_rid(), local, disabled)
	return proxy


func _csg(node: CSGShape3D) -> Proxy:
	var hull := node.bake_collision_shape()
	if not hull:
		return null
	var proxy := _make(node)
	proxy.shapes.append(hull)
	PhysicsServer3D.body_add_shape(proxy.rid, hull.get_rid())
	return proxy


func _grid(node: GridMap) -> Proxy:
	var proxy := _make(node)
	for cell in node.get_used_cells():
		var frame := Transform3D(node.get_cell_item_basis(cell), node.map_to_local(cell))
		frame.basis = frame.basis.scaled(Vector3.ONE * node.cell_scale)
		var parts := node.mesh_library.get_item_shapes(node.get_cell_item(cell))
		for i in range(0, parts.size(), 2):
			var hull: Shape3D = parts[i]
			proxy.shapes.append(hull)
			PhysicsServer3D.body_add_shape(proxy.rid, hull.get_rid(), frame * parts[i + 1])
	return proxy


func register_body(room: Node, body: PhysicsBody3D, handle: int) -> void:
	var proxy := proxies.get(body) as Proxy
	if not proxy or proxy.provider or handles.has(handle) or room.supports.has(handle):
		return
	for hull in proxy.shapes:
		if (
			hull is ConcavePolygonShape3D
			or hull is HeightMapShape3D
			or hull is WorldBoundaryShape3D
		):
			return
	if proxy.shapes.is_empty():
		return
	proxy.handle = handle
	proxy.footing = Footing.new(body, handle, false, true)
	proxy.footing.world = room
	proxy.footing.proxy = proxy
	body.set_meta(&"cogito_contact", proxy.footing)
	handles[handle] = proxy


## Seal T first. The impulse enters Jolt's step whose completed pose is sampled at T+1.
func flush_impulses(tick: int) -> void:
	for proxy: Proxy in pending_impulses.keys():
		var impulse := proxy.impulses.at(tick + 1)
		if impulse != Vector3.ZERO:
			(proxy.source as RigidBody3D).apply_central_impulse(impulse)
		proxy.impulses.prune(tick)
		if proxy.impulses.events.is_empty():
			proxy.impulses = null
			pending_impulses.erase(proxy)


func sample_authority(tick: int) -> void:
	for proxy in handles.values():
		var prop := proxy.source as RigidBody3D
		if not prop:
			continue
		var rest := prop.freeze or prop.sleeping
		if rest and not proxy.samples.is_empty():
			var last: Dictionary = proxy.samples.back()
			if last.rest and last.frozen == prop.freeze and last.pose == prop.global_transform:
				continue
		observe(
			prop,
			tick,
			prop.global_transform,
			prop.linear_velocity,
			prop.angular_velocity,
			rest,
			false,
			prop.freeze
		)
		place(proxy, prop.global_transform)


func observe(
	node: Node3D,
	tick: int,
	pose: Transform3D,
	linear: Vector3,
	angular: Vector3,
	rest: bool,
	entry := false,
	frozen := false
) -> void:
	var proxy := proxies.get(node) as Proxy
	if not proxy:
		return
	# The MP4 and private streams arrive independently. Retain a late older seed
	# for corrections whose replay starts before the latest delivered sample.
	if entry:
		while not proxy.samples.is_empty() and proxy.samples.front().tick < tick:
			proxy.samples.pop_front()
	var sample := {
		"tick": tick,
		"pose": pose,
		"linear": linear,
		"angular": angular,
		"rest": rest,
		"frozen": frozen
	}
	var index := proxy.samples.size()
	while index > 0 and proxy.samples[index - 1].tick > tick:
		index -= 1
	if index > 0 and proxy.samples[index - 1].tick == tick:
		if frozen or not proxy.samples[index - 1].frozen:
			proxy.samples[index - 1] = sample
	else:
		proxy.samples.insert(index, sample)
	if proxy.samples.size() > HISTORY:
		proxy.samples.pop_front()


func prepare(tick: int) -> void:
	for proxy in _moving:
		var pose := proxy.bind_pose
		if proxy.provider:
			pose = proxy.provider.world_pose(tick)
		elif not proxy.samples.is_empty():
			pose = proxy.observed_pose(tick)
		place(proxy, pose)
		for index: int in proxy.shape_tracks:
			var track: Support = proxy.shape_tracks[index]
			var local := pose.affine_inverse() * track.world_pose(tick)
			PhysicsServer3D.body_set_shape_transform(proxy.rid, index, local)
			var values := track.shape_at(tick)
			for property: String in values:
				if property == "disabled":
					PhysicsServer3D.body_set_shape_disabled(proxy.rid, index, values[property])
				else:
					proxy.shapes[index].set_indexed(
						property.trim_prefix("shape:"), values[property]
					)


func place(proxy: Proxy, pose: Transform3D) -> void:
	if proxy.pose != pose:
		proxy.pose = pose
		if proxy.source is Area3D:
			PhysicsServer3D.area_set_transform(proxy.rid, pose)
			return
		PhysicsServer3D.body_set_state(proxy.rid, PhysicsServer3D.BODY_STATE_TRANSFORM, pose)


func _remove(node: Node3D) -> void:
	var proxy := proxies[node]
	pending_impulses.erase(proxy)
	if proxy.footing:
		node.remove_meta(&"cogito_contact")
		proxy.footing.proxy = null
		proxy.footing = null
		handles.erase(proxy.handle)
	if node.tree_exiting.is_connected(_remove.bind(node)):
		node.tree_exiting.disconnect(_remove.bind(node))
	_moving.erase(proxy)
	by_rid.erase(proxy.rid)
	if node is CollisionObject3D:
		_by_live_rid.erase(node.get_rid())
	proxies.erase(node)
	PhysicsServer3D.free_rid(proxy.rid)


func proxy_rid(live: RID) -> RID:
	return _by_live_rid.get(live, RID())


func close() -> void:
	actors.close()
	for node: Node3D in proxies.keys():
		_remove(node)
	world = null
