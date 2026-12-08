class_name ContextAssembly
extends RefCounted
## Instantiates one scope and publishes selected service roots before binding consumers.

var _instances: Array[Dictionary] = []
var _clock: SimulationClock
var _services: Dictionary[String, Node]


func service(capability: String, role: String, scope: String) -> Node:
	return _services.get("/".join([role, scope, capability]))


func census(module: String, fragments := false) -> ContextCensus:
	var result := ContextCensus.new()
	for instance in _instances:
		if not module.is_empty() and module != instance.module:
			continue
		if not is_instance_valid(instance.root):
			continue
		if fragments:
			result.fragments += 1
		else:
			result.services += 1
		for phase: int in instance.handlers:
			result.handlers[ProfileSchedule.PHASES[phase]] += 1
		result.inspect_node(instance.root)
	return result


func build(
	parent: Node,
	profile: ResolvedProfile,
	scope: String,
	roles: PackedStringArray,
	modules: PackedStringArray,
	diagnostics: Array[ProfileDiagnostic],
	clock: SimulationClock = null
) -> bool:
	_clock = clock
	var factories: Array = profile.scoped_factories.get(scope, [])
	if scope == "entity":
		factories = factories + profile.scoped_factories.get("local_view", [])
	for record: Dictionary in factories:
		var role: String = record.role
		if role not in roles or record.module not in modules:
			continue
		var selected := PackedStringArray()
		for capability: String in record.capabilities:
			if (
				profile.providers_by_role[role].get(record.scope + "/" + capability)
				== record.module
			):
				selected.append("/".join([role, record.scope, capability]))
		if (
			not record.capabilities.is_empty()
			and selected.is_empty()
			and scope in ["session", "world"]
		):
			continue
		var root := _instantiate(record.path)
		if root == null:
			diagnostics.append(
				ProfileDiagnostic.error(
					profile.id,
					"invalid_factory",
					record.module,
					"factories",
					"Expected a Node scene or Node script at " + String(record.path)
				)
			)
			_discard_staged()
			return false
		if root.has_method(&"validate_context"):
			var issue: ProfileDiagnostic = root.call(&"validate_context", parent, role)
			if issue != null:
				diagnostics.append(issue)
				root.free()
				_discard_staged()
				return false
		for key in selected:
			if not _services.has(key):
				_services[key] = root
		_instances.append({"module": record.module, "role": role, "root": root, "handlers": {}})
	for instance in _instances:
		var root: Node = instance.root
		if root.has_method(&"bind_context"):
			root.call(&"bind_context", parent, instance.role)
		if _clock != null:
			_bind_clock(profile, instance)
	for instance in _instances:
		var root: Node = instance.root
		root.tree_exiting.connect(_on_instance_tree_exiting.bind(instance), CONNECT_ONE_SHOT)
		parent.add_child(root)
	return true


func _discard_staged() -> void:
	for instance in _instances:
		var staged: Node = instance.root
		staged.free()
	_instances.clear()
	_services.clear()


func _bind_clock(profile: ResolvedProfile, instance: Dictionary) -> void:
	var root: Node = instance.root
	var phases := profile.phases_by_role[String(instance.role)]
	for index in ProfileSchedule.PHASES.size():
		var phase: String = ProfileSchedule.PHASES[index]
		if instance.module not in phases.get(phase, PackedStringArray()):
			continue
		var method := StringName("tick_" + phase)
		if root.has_method(method):
			var handler := Callable(root, method)
			_clock.bind_handler(index, instance.module, handler)
			instance.handlers[index] = handler


func _on_instance_tree_exiting(instance: Dictionary) -> void:
	for phase: int in instance.handlers:
		_clock.unbind_handler(phase, instance.handlers[phase])
	for key in _services.keys():
		if _services[key] == instance.root:
			_services.erase(key)
	_instances.erase(instance)


static func _instantiate(path: String) -> Node:
	var factory := ResourceLoader.load(path)
	if factory is PackedScene:
		return factory.instantiate()
	if (
		factory is Script
		and factory.can_instantiate()
		and ClassDB.is_parent_class(factory.get_instance_base_type(), &"Node")
	):
		return factory.new() as Node
	return null
