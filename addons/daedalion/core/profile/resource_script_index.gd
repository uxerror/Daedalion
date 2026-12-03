@tool
class_name ResourceScriptIndex
extends RefCounted

var _base: StringName
var _matches := {}


func _init(base: StringName) -> void:
	_base = base
	var entries := ProjectSettings.get_global_class_list()
	var parents := {}
	for entry in entries:
		parents[entry["class"]] = entry.base
	for entry in entries:
		var name: StringName = entry["class"]
		while parents.has(name) and name != base:
			name = parents[name]
		_matches[entry.path] = name == base


## Read dependencies of text or binary metadata. Named scripts need no load.
func is_candidate(path: String, inspect_anonymous := false) -> bool:
	for dependency in ResourceLoader.get_dependencies(path):
		var parts := dependency.split("::")
		var script_path := parts[-1] if parts.size() == 3 else parts[0]
		if script_path.begins_with("uid://"):
			script_path = ResourceUID.get_id_path(ResourceUID.text_to_id(script_path))
		if script_path.get_extension() != "gd":
			continue
		if inspect_anonymous and not _matches.has(script_path):
			var script := ResourceLoader.load(script_path) as Script
			while script != null and script.get_global_name() != _base:
				script = script.get_base_script()
			_matches[script_path] = script != null
		if _matches.get(script_path, false):
			return true
	return false
