extends RefCounted
## One registry per live room binding. The lookup tables never participate in the physics step.

signal collider_bound(node: Node, profiles: Array)

const Profile := preload("net_sim_profile.gd")
const SIM := Profile.Simulation
const FURNITURE := [
	"res://addons/cogito/DemoScenes/DemoPrefabs/lounge_design_sofa.tscn",
	"res://addons/cogito/DemoScenes/DemoPrefabs/lounge_design_chair.tscn",
]
const FRIDGES := [
	"res://addons/cogito/DemoScenes/DemoPrefabs/kitchen_fridge_container.tscn",
	"res://addons/cogito/DemoScenes/DemoPrefabs/respawning_fridge.tscn",
]

var flights: Dictionary[int, Array] = {}
var _profiles: Dictionary[Node, Array] = {}
var _blocking: Dictionary[Node, Profile] = {}
var _warned := {}


## Runtime spawns and the scene audit enter through the same resolver.
func bind_tree(root: Node) -> void:
	bind_node(root)
	for child in root.get_children():
		if not child.is_queued_for_deletion() and not child.is_in_group(CogitoLevel.HOSTED_ROOT):
			bind_tree(child)


func bind_node(node: Node) -> void:
	if _profiles.has(node):
		return
	var rows: Array
	var authored := node.has_method("net_simulation_profiles")
	if authored:
		rows = node.call("net_simulation_profiles")
	else:
		rows = _builtin(node)
	var shapes := collider_shapes(node)
	if not shapes.is_empty():
		var contributed: Array = []
		for child in node.get_children():
			if child.has_method("net_collider_profiles"):
				contributed.append_array(child.call("net_collider_profiles", node))
		if not contributed.is_empty():
			if not authored:
				rows = rows.filter(func(rule: Profile) -> bool: return rule.blocking.is_empty())
			rows.append_array(contributed)
	if rows.is_empty() and shapes.is_empty():
		return
	_profiles[node] = rows
	if node is CogitoPlayer or node is CogitoNPC:
		for rule: Profile in rows:
			if rule.capability == &"motion":
				node.set_meta(&"cogito_actor_profile", rule)
	for shape in shapes:
		var claims := 0
		for profile: Profile in rows:
			if shape in profile.blocking:
				claims += 1
				_blocking[shape] = profile
		if claims != 1:
			_blocking.erase(shape)
			_unknown(node, shape, claims)
	node.tree_exiting.connect(_forget.bind(node, shapes), CONNECT_ONE_SHOT)
	if not shapes.is_empty():
		collider_bound.emit(node, rows)


func bind_hit_history(history: RefCounted) -> void:
	for node: Node in _profiles:
		if not collider_shapes(node).is_empty():
			history.bind(node, _profiles[node])
	collider_bound.connect(history.bind)


func scripted_nodes() -> Array[Node]:
	var nodes: Array[Node] = []
	for node: Node in _profiles:
		for rule: Profile in _profiles[node]:
			if rule.simulation == SIM.SCRIPTED and not rule.blocking.is_empty():
				if rule.blocking.all(func(shape: Node) -> bool: return for_shape(shape) == rule):
					nodes.append(node)
					break
	return nodes


func capabilities(node: Node) -> Array:
	return _profiles.get(node, [])


func for_shape(shape: Node) -> Profile:
	return _blocking.get(shape)


func _forget(node: Node, shapes: Array[Node]) -> void:
	for shape in shapes:
		_blocking.erase(shape)
	_profiles.erase(node)


func _unknown(node: Node, shape: Node, count: int) -> void:
	var scene := node
	while scene.get_parent() and scene.scene_file_path.is_empty():
		scene = scene.get_parent()
	var location := "%s/%s" % [scene.scene_file_path, scene.get_path_to(shape)]
	if not _warned.has(location):
		_warned[location] = true
		push_warning(
			"Network collider %s has %d declarations. Using live physics." % [location, count]
		)


## Include disabled posture shapes, convex polygons and CSG-generated static bodies.
static func collider_shapes(node: Node) -> Array[Node]:
	var shapes: Array[Node] = []
	if node is PhysicsBody3D:
		for child in node.get_children():
			if child is CollisionShape3D and child.shape:
				shapes.append(child)
			elif child is CollisionPolygon3D and child.polygon.size() >= 3:
				shapes.append(child)
	elif node is CSGShape3D and node.use_collision and node.is_root_shape():
		shapes.append(node)
	elif node is GridMap and node.mesh_library:
		shapes.append(node)
	return shapes


static func _geometry(node: Node3D, kind: Profile.Simulation, source: String) -> Profile:
	var profile := Profile.new(&"motion", kind, source, node.get_transform)
	profile.query_layer = node.get("collision_layer")
	profile.query_mask = node.get("collision_mask")
	profile.hit_layer = node.get("collision_layer")
	profile.blocking = collider_shapes(node)
	if profile.hit_layer:
		profile.hittable = collider_shapes(node)
	profile.support_eligible = (
		kind in [SIM.CONTACT, SIM.SCRIPTED] and not node is CogitoProjectile
	)
	return profile


static func _motion(node: Node) -> Profile:
	var kind := SIM.SCRIPTED
	var source := ""
	if node is CogitoPlayer:
		kind = SIM.INPUT
		source = "CogitoPlayer"
	elif node is CogitoNPC or node.owner is CogitoNPC and node == node.owner.head:
		kind = SIM.OBSERVED
		source = "NetNpcState"
	elif node is PhysicalBone3D:
		kind = SIM.OBSERVED
		source = "NetNpcCorpse"
	elif node is CogitoVehicle:
		kind = SIM.INPUT
		source = "CogitoVehicle"
	elif node is CogitoProjectile and not node.has_meta(&"cogito_item_drop"):
		source = "NetProjectiles"
	elif node.get_parent() is CogitoPressureplate:
		source = "CogitoPressureplate"
	elif node is AnimatableBody3D:
		source = _animatable_source(node)
	elif node is RigidBody3D:
		kind = SIM.CONTACT
		source = "NetBodies"
	elif node is StaticBody3D or node is GridMap or node is CSGShape3D:
		source = "Static geometry"
	if source.is_empty():
		return null
	return _geometry(node, kind, source)


static func _animatable_source(node: Node) -> String:
	var source := ""
	if (
		node is CogitoDoor
		or node is CogitoButton
		or node is CogitoSwitch
		or node is CogitoTurnwheel
	):
		source = node.get_script().get_global_name()
	elif node.scene_file_path in FURNITURE:
		source = "Constant furniture"
	elif node.get_parent() and node.get_parent().scene_file_path in FRIDGES:
		source = "Fridge door track"
	elif node is CogitoStaticInteractable:
		source = "CogitoStaticInteractable"
	return source


static func _builtin(node: Node) -> Array:
	var rows: Array = []
	if node is PhysicsBody3D or node is GridMap or node is CSGShape3D and node.use_collision:
		var motion := _motion(node)
		if motion:
			rows.append(motion)
	if node is CogitoRagdoll:
		rows.append(Profile.new(&"bones", SIM.OBSERVED, "NetNpcCorpse"))
	if node is CogitoCarryableComponent and node.get_parent() is PhysicalBone3D:
		rows.append(Profile.new(&"grip", SIM.CONTACT, "NetNpcCorpse"))
	if node is CogitoWieldable or node is WieldableHandler:
		rows.append(Profile.new(&"wield", SIM.INPUT, "NetWield"))
		rows.append(Profile.new(&"fire", SIM.COMMIT, "NetCombatEvents"))
	if node is Area3D:
		var volume := Profile.new(&"overlap", SIM.COMMIT, "Area3D")
		volume.query_layer = node.collision_layer
		volume.query_mask = node.collision_mask
		rows.append(volume)
	if node.has_method("net_state"):
		rows.append(Profile.new(&"state", SIM.COMMIT, "NetWorldState", Callable(node, "net_state")))
	elif (
		node is InteractionComponent
		or node is CogitoAttribute
		or node is CogitoProperties
		or node is HitboxComponent
		or node is CogitoWieldable
		or node is CogitoProjectile
	):
		rows.append(Profile.new(&"action", SIM.COMMIT, node.get_script().resource_path))
	return rows


## A live ballistic flight is a value record even on a headless authority.
func bind_flight(id: int, row: Dictionary) -> void:
	var flight := Profile.new(&"flight", SIM.SCRIPTED, "NetProjectiles", _flight_state.bind(row))
	flight.provider = preload("net_ballistic_path.gd").new(row)
	flights[id] = [flight, Profile.new(&"impact", SIM.COMMIT, "NetProjectiles")]


static func _flight_state(row: Dictionary) -> Dictionary:
	return row.duplicate()
