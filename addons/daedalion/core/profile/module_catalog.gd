@tool
class_name ModuleCatalog
extends RefCounted

const DEFAULT_ROOT := "res://addons/daedalion/modules/"
const ROOT_SETTING := "framework/module_roots"


## Visit metadata only; factories remain references throughout compilation.
static func discover(
	extra: PackedStringArray, result: ResolvedProfile, standalone := false
) -> Dictionary[String, ModuleManifest]:
	var manifests: Dictionary[String, ModuleManifest]
	var roots := PackedStringArray([DEFAULT_ROOT])
	var configured: Variant = ProjectSettings.get_setting(ROOT_SETTING, PackedStringArray())
	if configured is PackedStringArray:
		roots.append_array(configured)
	else:
		result.reject(
			"invalid_root",
			"",
			ROOT_SETTING,
			"Set module roots to a PackedStringArray of res:// directories."
		)
	if standalone:
		roots.clear()
	roots.append_array(extra)
	roots.sort()
	var visited := {}
	var index := ResourceScriptIndex.new(&"ModuleManifest")
	for root in roots:
		if root == DEFAULT_ROOT and not DirAccess.dir_exists_absolute(root):
			continue
		if not root.begins_with("res://") or not DirAccess.dir_exists_absolute(root):
			result.reject(
				"invalid_root", "", "module_roots", "Choose an existing resource directory: " + root
			)
			continue
		_scan(root.simplify_path(), manifests, visited, result, index)
	return manifests


static func _scan(
	root: String,
	manifests: Dictionary[String, ModuleManifest],
	visited: Dictionary,
	result: ResolvedProfile,
	index: ResourceScriptIndex
) -> void:
	if root != "res://":
		root = root.trim_suffix("/")
	if visited.has(root):
		return
	visited[root] = true
	var names := ResourceLoader.list_directory(root)
	names.sort()
	for entry in names:
		var path := root.path_join(entry)
		if entry.ends_with("/"):
			_scan(path, manifests, visited, result, index)
		elif entry.get_extension() in ["tres", "res"]:
			var reserved := entry in ["manifest.tres", "manifest.res"]
			if not reserved and not index.is_candidate(path):
				continue
			var manifest := ResourceLoader.load(path) as ModuleManifest
			if manifest == null:
				if reserved:
					result.reject(
						"invalid_manifest", "", "manifest", "Assign a ModuleManifest at " + path
					)
			elif not ProfileFormat.module_id(manifest.id):
				result.reject(
					"invalid_manifest", manifest.id, "id", "Set a <domain>.<module> ID at " + path
				)
			elif manifests.has(manifest.id):
				result.reject(
					"duplicate_module",
					manifest.id,
					"id",
					"Use unique IDs at %s and %s." % [path, manifests[manifest.id].resource_path]
				)
			else:
				manifests[manifest.id] = manifest
