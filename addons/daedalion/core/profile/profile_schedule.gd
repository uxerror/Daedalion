@tool
class_name ProfileSchedule
extends RefCounted

const PHASES := ["input", "probes", "mode", "integrate", "contacts", "commit", "present"]

var _edges: Dictionary[String, Array]
var _catalog: Dictionary[String, ModuleManifest]
var _result: ResolvedProfile


func _init(
	catalog: Dictionary[String, ModuleManifest], selected: Dictionary, result: ResolvedProfile
) -> void:
	_catalog = catalog
	_result = result
	for id: String in selected:
		var edges := catalog[id].depends.keys()
		edges.append_array(catalog[id].order)
		_edges[id] = edges.filter(func(dep: String) -> bool: return selected.has(dep))
	_result.modules = _order(_edges, "depends/order")


func compile_phases() -> void:
	for phase: String in PHASES:
		var edges := _edges.duplicate(true)
		var participants := PackedStringArray()
		for role: String in ModuleManifest.ROLES:
			var modules: PackedStringArray = _result.phases_by_role[role].get(
				phase, PackedStringArray()
			)
			for id in modules:
				if id not in participants:
					participants.append(id)
				_add_inputs(edges[id], id, role, modules)
		var order := PackedStringArray()
		if not participants.is_empty():
			for id in _order(edges, "phases/" + phase):
				if id in participants:
					order.append(id)
		_result.phase_order[phase] = order
		for role: String in ModuleManifest.ROLES:
			if _result.phases_by_role[role].has(phase):
				var scheduled := PackedStringArray()
				for id in order:
					if role in _catalog[id].roles:
						scheduled.append(id)
				_result.phases_by_role[role][phase] = scheduled


func _add_inputs(edges: Array, id: String, role: String, modules: PackedStringArray) -> void:
	for other in modules:
		if other != id and other not in edges:
			for field in _catalog[id].reads:
				if field in _catalog[other].writes:
					edges.append(other)
					break
	for cap in _catalog[id].requires:
		if cap == null or role not in cap.roles:
			continue
		var provider: String = _result.providers_by_role[role].get(cap.scope + "/" + cap.id, "")
		if provider in modules and provider != id and provider not in edges:
			edges.append(provider)


## Emit the smallest ready ID. On a stall every remaining vertex has a remaining predecessor.
func _order(edges: Dictionary[String, Array], field: String) -> PackedStringArray:
	var pending := ProfileFormat.sorted_keys(edges)
	var sorted := PackedStringArray()
	while not pending.is_empty():
		var ready := ""
		for id: String in pending:
			if edges[id].all(func(dep: String) -> bool: return dep in sorted):
				ready = id
				break
		if ready.is_empty():
			var path := PackedStringArray()
			var next: String = pending[0]
			while next not in path:
				path.append(next)
				for dep: String in pending:
					if dep in edges[next]:
						next = dep
						break
			path = path.slice(path.find(next))
			path.append(next)
			_result.reject(
				"module_cycle", next, field, "Break the module cycle: " + " -> ".join(path)
			)
			return sorted
		sorted.append(ready)
		pending.erase(ready)
	return sorted
