extends RefCounted
## Local content bindings. Wire addresses only resolve entries created by this room.

const Support := preload("net_support_motion.gd")
const Registry := preload("net_sim_registry.gd")
const Clips := preload("net_scripted_clips.gd")

var ordered: Array[Support] = []
var by_address: Dictionary[String, Support] = {}
var _addresses: Dictionary[Node3D, String] = {}
var _world: Node
var _clips: Array[Clips] = []


func bind(world: Node, root: Node) -> void:
	_world = world
	var registry: Registry = world.entities.simulation
	_bind_nodes(root, registry.scripted_nodes(), "")


func bind_spawn(root: Node, id: String) -> void:
	if not _world:
		return
	var registry: Registry = _world.entities.simulation
	var nodes: Array[Node] = []
	var candidates: Array[Node] = [root]
	candidates.append_array(root.find_children("*", "Node3D", true, false))
	for node in candidates:
		for rule: Registry.Profile in registry.capabilities(node):
			if not rule.blocking.is_empty() and rule.simulation == Registry.SIM.SCRIPTED:
				if registry.for_shape(rule.blocking[0]) == rule:
					nodes.append(node)
					break
	if not nodes.is_empty():
		_bind_nodes(root, nodes, id)


func _bind_nodes(root: Node, nodes: Array[Node], runtime_id: String) -> void:
	var registry: Registry = _world.entities.simulation
	var targets := {}
	for node in nodes:
		targets[node] = true
		for shape in Registry.collider_shapes(node):
			targets[shape] = true
		var parent := node.get_parent_node_3d() as Node3D
		while parent and parent != root:
			targets[parent] = true
			parent = parent.get_parent_node_3d()
	var animated := {}
	var additions: Array[Clips] = []
	for player: AnimationPlayer in root.find_children("*", "AnimationPlayer", true, false):
		var clips := Clips.new()
		clips.bake(player, targets)
		if not clips.profiles.is_empty():
			additions.append(clips)
			animated.merge(clips.profiles, true)
	for node: Node3D in nodes:
		var shapes := Registry.collider_shapes(node)
		var profile := registry.for_shape(shapes[0])
		var movable := profile.source not in ["NetProjectiles", "Static geometry"]
		if node.get_parent() is CogitoPressureplate:
			movable = node == node.get_parent().plate_node
		var motion: Support
		if node is CogitoDoor:
			motion = node.net_support
			if not motion and runtime_id:
				motion = _world.bind_support(node, runtime_id)
				node.net_support = motion
		elif movable or _animated_ancestor(node, animated):
			motion = register(node, root, runtime_id)
		else:
			motion = Support.new(node, 0, false, true)
		if motion:
			profile.provider = motion
	for node: Node3D in animated:
		if not node.has_meta(&"cogito_motion") and not node is CogitoDoor:
			register(node, root, runtime_id)
	_clips.append_array(additions)
	for clips in additions:
		clips.bind(self)
	link_parents()


func _animated_ancestor(node: Node3D, animated: Dictionary) -> bool:
	var cursor := node
	while cursor:
		if animated.has(cursor) or (cursor != node and cursor is AnimatableBody3D):
			return true
		cursor = cursor.get_parent_node_3d() if not cursor.top_level else null
	return false


func register(node: Node3D, root: Node, runtime_id: String) -> Support:
	var id := "scripted:" + String(root.get_path_to(node))
	if runtime_id:
		id = "scripted:" + runtime_id + "/" + String(root.get_path_to(node))
	var motion: Support = _world.bind_support(node, id)
	if motion:
		by_address[id] = motion
		_addresses[node] = id
		if node is CollisionShape3D:
			motion.body = node.get_parent() as PhysicsBody3D
		node.tree_exiting.connect(_forget.bind(id, motion), CONNECT_ONE_SHOT)
	return motion


func _forget(id: String, motion: Support) -> void:
	if by_address.get(id) == motion:
		by_address.erase(id)
		_addresses.erase(motion.target_node)


func link_parents() -> void:
	ordered.assign(_world.supports.values())
	ordered.sort_custom(
		func(a: Support, b: Support) -> bool: return b.target_node.is_greater_than(a.target_node)
	)
	for motion in ordered:
		var node := motion.target_node
		var parent := node.get_parent_node_3d()
		var frame := Transform3D.IDENTITY
		while parent and not node.top_level:
			if parent.has_meta(&"cogito_motion"):
				motion.ancestor = parent.get_meta(&"cogito_motion")
				motion.parent_frame = frame
				break
			frame = parent.transform * frame
			node = parent
			parent = parent.get_parent_node_3d()


func publish(motion: Support) -> void:
	if motion.door:
		_world.publish(_world.entities.id_for(motion.door), motion.door.net_state())
		return
	var id := _addresses[motion.target_node]
	_world.publish(id, {"segment": motion.latest()})


func update_tracks(tick: int) -> void:
	for clips in _clips:
		clips.observe(tick)


func restore_playback(tick: int) -> void:
	for clips in _clips:
		clips.restore_playback(tick)


func clear() -> void:
	for clips in _clips:
		clips.close()
	_clips.clear()
	ordered.clear()
	by_address.clear()
	_addresses.clear()
	_world = null
