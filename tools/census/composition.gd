extends RefCounted
## Counts live nodes, including internal children, without serializing their identities.

const CALLBACKS := {
	"_process": &"is_processing",
	"_physics_process": &"is_physics_processing",
	"_input": &"is_processing_input",
	"_unhandled_input": &"is_processing_unhandled_input",
	"_shortcut_input": &"is_processing_shortcut_input",
}
const SimProfile := preload("res://addons/cogito/Networking/net_sim_profile.gd")


static func subtree(root: Node, exclude: Node = null) -> Array[Node]:
	var nodes: Array[Node] = []
	_collect(root, exclude, nodes)
	return nodes


static func _collect(root: Node, exclude: Node, nodes: Array[Node]) -> void:
	if root == exclude:
		return
	nodes.append(root)
	for child in root.get_children(true):
		_collect(child, exclude, nodes)


static func measure(nodes: Array[Node], online := false) -> Dictionary:
	var scripts := {}
	var classes := {}
	var processing := {}
	var physics := {
		"ray_casts": 0,
		"enabled_ray_casts": 0,
		"shape_casts": 0,
		"enabled_shape_casts": 0,
		"areas": 0,
		"monitoring_areas": 0,
		"bodies_by_type": {},
		"collision_shapes": 0,
	}
	var timers := {"nodes": 0, "running": 0}
	var groups := {}
	var persistence := {
		"persist": 0,
		"save_method": 0,
		"persist_with_save": 0,
		"save_object_state_with_save": 0,
	}
	var connections := 0
	var rpc_by_script := {}
	var sessions := []
	for callback: String in CALLBACKS:
		processing[callback] = {"count": 0, "by_script": {}}
	for node in nodes:
		if node is SessionContext:
			var counts: ContextCensus = node.census()
			sessions.append(
				{
					"profile": node.profile.id,
					"role": node.role,
					"services": counts.services,
					"fragments": counts.fragments,
					"handlers": counts.handlers,
					"timers": counts.timers,
					"subscriptions": counts.subscriptions
				}
			)
		var script := node.get_script() as Script
		var path := script.resource_path if script else "<native>"
		var native := node.get_class()
		if script:
			_increment(scripts, path)
		_increment(classes, native)
		for callback: String in CALLBACKS:
			if node.call(CALLBACKS[callback]):
				processing[callback].count += 1
				_increment(processing[callback].by_script, path)
		_count_physics(node, native, physics)
		if node is Timer:
			timers.nodes += 1
			timers.running += int(not node.is_stopped())
		for membership: String in node.get_groups():
			_increment(groups, _group_name(membership))
		connections += _outgoing_connections(node)
		var persist := node.is_in_group(&"Persist")
		var save_method := node.has_method(&"save")
		persistence.persist += int(persist)
		persistence.save_method += int(save_method)
		persistence.persist_with_save += int(persist and save_method)
		persistence.save_object_state_with_save += int(
			save_method and node.is_in_group(&"save_object_state")
		)
		if online:
			var config := {}
			var node_config: Variant = node.get_node_rpc_config()
			if node_config is Dictionary:
				config.merge(node_config)
			if script:
				var script_config: Variant = script.get_rpc_config()
				if script_config is Dictionary:
					config.merge(script_config)
			if not config.is_empty():
				_increment(rpc_by_script, path, config.size())
	var result := {
		"nodes": nodes.size(),
		"top_script_paths": _top(scripts, 30),
		"top_native_classes": _top(classes, 20),
		"processing": processing,
		"physics": physics,
		"timers": timers,
		"groups": groups,
		"outgoing_connections": connections,
		"persistence": persistence,
	}
	if online:
		result["rpc_endpoints_by_script"] = rpc_by_script
	if not sessions.is_empty():
		result["sessions"] = sessions
	return result


static func _group_name(membership: String) -> String:
	# Godot appends process-local viewport, canvas or world identifiers to these groups.
	for prefix in ["_vp_", "_root_canvas", "_world_environment_"]:
		if membership.begins_with(prefix):
			return membership.rstrip("0123456789")
	return membership


static func _outgoing_connections(node: Node) -> int:
	var count := 0
	for declaration in node.get_signal_list():
		var links := node.get_signal_connection_list(declaration.name)
		if declaration.name in [&"tree_entered", &"tree_exiting"]:
			for entry in links:
				var target: Callable = entry.callable
				# Area3D creates these native links as contacts enter/leave. Boundary
				# contacts vary with physics ordering even in repeated headless runs.
				if not String(target.get_method()).begins_with("Area3D::_"):
					count += 1
		else:
			count += links.size()
	return count


static func _count_physics(node: Node, native: String, counts: Dictionary) -> void:
	if node is RayCast3D:
		counts.ray_casts += 1
		counts.enabled_ray_casts += int(node.enabled)
	elif node is ShapeCast3D:
		counts.shape_casts += 1
		counts.enabled_shape_casts += int(node.enabled)
	elif node is Area3D:
		counts.areas += 1
		counts.monitoring_areas += int(node.monitoring)
	elif node is PhysicsBody3D:
		_increment(counts.bodies_by_type, native)
	elif node is CollisionShape3D:
		counts.collision_shapes += 1


static func _increment(counts: Dictionary, key: String, amount := 1) -> void:
	counts[key] = counts.get(key, 0) + amount


static func _top(counts: Dictionary, limit: int) -> Array:
	var keys := counts.keys()
	keys.sort_custom(
		func(a: String, b: String) -> bool:
			if counts[a] == counts[b]:
				return a < b
			return counts[a] > counts[b]
	)
	var rows := []
	for key: String in keys.slice(0, limit):
		rows.append({"name": key, "count": counts[key]})
	return rows


static func report(level: Node, physics_frames: int, endpoint: Node = null) -> Dictionary:
	var online := endpoint != null
	var nodes := subtree(level)
	var result := {
		"scene": level.scene_file_path,
		"physics_frames": physics_frames,
		"physics_source": "Scene tree; PhysicsServer3D does not enumerate RIDs.",
		"composition": measure(nodes, online),
		"players": {},
		"npcs": {},
		"interactables": {},
		"ui": {},
		"autoloads": {},
	}
	var interactables := {}
	for node in nodes:
		if node is CogitoPlayer:
			var components := {}
			for child in node.get_children(true):
				components[str(child.name)] = measure(subtree(child), online)
			result.players[_path(level, node)] = {
				"composition": measure(subtree(node), online),
				"components": components,
			}
		if node is CogitoNPC:
			result.npcs[_path(level, node)] = measure(subtree(node), online)
		if node.is_in_group(&"interactable"):
			var script := node.get_script() as Script
			var key := node.get_class()
			if script:
				key = str(script.get_global_name())
				if key.is_empty():
					key = script.resource_path
			if not interactables.has(key):
				interactables[key] = {"roots": [], "nodes": {}}
			interactables[key].roots.append(_path(level, node))
			for member in subtree(node):
				interactables[key].nodes[member] = true
		if _is_ui_root(node, level):
			result.ui[_path(level, node)] = measure(subtree(node), online)
	for key: String in interactables:
		var entry: Dictionary = interactables[key]
		var members: Array[Node] = []
		members.assign(entry.nodes.keys())
		entry.roots.sort()
		result.interactables[key] = {
			"roots": entry.roots,
			"composition": measure(members, online),
		}
	var root := level.get_tree().root
	for child in root.get_children():
		if ProjectSettings.has_setting("autoload/" + str(child.name)):
			result.autoloads[str(child.name)] = measure(subtree(child, level), online)
	var snapshot := CogitoSceneManager._scene_persistence.capture(level)
	var records := {
		"nodes": snapshot.saved_nodes.size(),
		"object_states": snapshot.saved_states.size(),
		"attributes": snapshot.saved_attribute_states.size(),
		"elements": snapshot.saved_element_states.size(),
		"destroyed": snapshot.saved_destroyed_nodes.size(),
	}
	var total := 0
	for count: int in records.values():
		total += count
	records["total"] = total
	result["save_records"] = records
	if online:
		result["network"] = _network(endpoint, level, nodes)
	return result


static func _path(level: Node, node: Node) -> String:
	# @-names contain a process-wide allocation counter. Keep only the sibling ordinal.
	var parts := PackedStringArray()
	while node != level:
		var label := str(node.name)
		if node.has_meta(&"net_player_id"):
			label = "Player[%d]" % node.get_index(true)
		elif label.begins_with("@"):
			label = "@%s[%d]" % [node.get_class(), node.get_index(true)]
		parts.insert(0, label)
		node = node.get_parent()
	return "/".join(parts) if not parts.is_empty() else "."


static func _is_ui_root(node: Node, level: Node) -> bool:
	if node is CogitoHud:
		return true
	if not (node is Control or node is CanvasLayer):
		return false
	while node != level:
		node = node.get_parent()
		if node is Control or node is CanvasLayer:
			return false
	return true


static func _network(endpoint: Node, level: Node, nodes: Array[Node]) -> Dictionary:
	var entities: RefCounted = endpoint.world.entities
	var simulation: RefCounted = entities.simulation
	var declarations := {}
	for node in nodes:
		for profile: SimProfile in simulation.capabilities(node):
			_increment(declarations, profile.class_label())
	for flight: Array in simulation.flights.values():
		for profile: SimProfile in flight:
			_increment(declarations, profile.class_label())
	var resolved: ResolvedProfile = endpoint.get_parent().game_profile
	var wire_ids := PackedStringArray()
	for wire: int in ProfileFormat.sorted_keys(resolved.checkpoint_schema):
		wire_ids.append(resolved.checkpoint_schema[wire].id)
	return {
		"role": "dedicated",
		"rpc_endpoints_by_script":
		measure(subtree(endpoint.get_parent(), level), true).rpc_endpoints_by_script,
		"registered_entities": entities.objects.size(),
		"avatars": endpoint._avatars.size(),
		"live_flights": simulation.flights.size(),
		"sim_declarations_by_class": declarations,
		"wire_ids": wire_ids,
		"wire_id_count": wire_ids.size(),
	}


static func write(report_data: Dictionary, path: String) -> Error:
	var output := FileAccess.open(path, FileAccess.WRITE)
	if not output:
		return FileAccess.get_open_error()
	output.store_string(JSON.stringify(report_data, "\t") + "\n")
	return output.get_error()
