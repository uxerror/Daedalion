extends RefCounted
## Instantiate packaged scenes off-tree so the audit includes dormant and runtime-only prefabs.

const Registry := preload("res://addons/cogito/Networking/net_sim_registry.gd")
const REPORT := "res://tests/net/ns1-shapes.tsv"
const FIXTURES := [
	"res://tests/net/process_arena.tscn",
	"res://tests/net/grip_room.tscn",
	"res://tests/net/travel_a.tscn",
	"res://tests/net/travel_b.tscn",
]


static func _scenes(directory: String, paths: Array[String]) -> void:
	for file in ResourceLoader.list_directory(directory):
		var path := directory.path_join(file)
		if file.ends_with("/"):
			_scenes(path.trim_suffix("/"), paths)
		elif file.ends_with(".tscn"):
			paths.append(path)


static func run() -> Dictionary:
	var paths: Array[String] = []
	_scenes("res://addons/cogito", paths)
	paths.append_array(FIXTURES)
	paths.sort()
	var rows := PackedStringArray(["scene\tnode path\tclass\tsource"])
	var errors := PackedStringArray()
	var counts := {}
	for path in paths:
		var scene := load(path) as PackedScene
		if not scene:
			errors.append("Cannot load " + path)
			continue
		# A lone plain Node or Node3D has no authored collision geometry.
		var state := scene.get_state()
		if state.get_node_count() == 1 and state.get_node_type(0) in [&"Node", &"Node3D"]:
			continue
		print_verbose("Audit ", path)
		var root := scene.instantiate()
		var registry := Registry.new()
		registry.bind_tree(root)
		var nodes := root.find_children("*", "", true, false)
		nodes.push_front(root)
		for node in nodes:
			_adopt_pending_child(node)
			if _is_blocking_shape(node):
				var profile := registry.for_shape(node)
				var location := path + "\t" + str(root.get_path_to(node))
				if not profile:
					errors.append(location)
				else:
					var kind := profile.class_label()
					counts[kind] = counts.get(kind, 0) + 1
					rows.append(location + "\t" + kind + "\t" + profile.source)
		root.free()
	return {
		"table": "\n".join(rows) + "\n", "errors": errors, "scenes": paths.size(), "counts": counts
	}


## Enumerate from shape nodes independently of registry discovery.
static func _is_blocking_shape(node: Node) -> bool:
	if node is CollisionShape3D:
		return node.get_parent() is PhysicsBody3D and node.shape != null
	if node is CollisionPolygon3D:
		return node.get_parent() is PhysicsBody3D and node.polygon.size() >= 3
	if node is CSGShape3D:
		return node.use_collision and node.is_root_shape()
	return node is GridMap and node.mesh_library != null


## These solo scripts construct a child in _init and normally parent it in _ready.
## The off-tree audit owns the instances and can release those children with their scene.
static func _adopt_pending_child(node: Node) -> void:
	var child: Node
	match node.get_script():
		preload("res://addons/cogito/Scripts/cogito_cutscene_trigger.gd"):
			child = node.get("cutscene_timer")
		preload("res://addons/cogito/Scripts/cogito_credits.gd"):
			child = node.get("timer")
		preload("res://addons/cogito/PackedScenes/laser_ray.gd"):
			child = node.get("mesh_instance")
	if child and not child.get_parent():
		node.add_child(child)
