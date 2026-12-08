@tool
class_name ResolvedProfile
extends RefCounted

const DEFAULT_TICKS_PER_SECOND := 60

var id: String
var version: String
var ticks_per_second := DEFAULT_TICKS_PER_SECOND
## Scope -> factory records in dependency order. Paths stay lazy.
var scoped_factories: Dictionary[String, Array]
## Dependency order, with module ID as the independent tie breaker.
var modules: PackedStringArray
var simulation_modules: PackedStringArray
var simulation_settings: Dictionary[String, Dictionary]
var admitted_authority_only_capabilities: PackedStringArray
var versions: Dictionary[String, String]
var reasons: Dictionary[String, PackedStringArray]
var resolved_settings: Dictionary[String, Dictionary]
var factories_by_role: Dictionary[String, PackedStringArray]
var phases_by_role: Dictionary[String, Dictionary]
var presentation_modules_by_role: Dictionary[String, PackedStringArray]
var providers_by_role: Dictionary[String, Dictionary]
var capability_schemas: Dictionary[String, Dictionary]
var wire_schemas: Dictionary[String, int]
## Numeric wire ID -> semantic ID, owner, version and optional value codec path.
var checkpoint_schema: Dictionary[int, Dictionary]
var action_schema: Dictionary[String, Dictionary]
var action_wires: Dictionary[StringName, int]
var input_by_wire: Dictionary[int, StringName]
var action_mask := 0
var action_context_masks: Dictionary[StringName, int]
var save_schemas: Dictionary[String, Dictionary]
var phase_order: Dictionary[String, PackedStringArray]
var archetype_plans: Dictionary[String, Dictionary]
var archetype_catalog: Dictionary[String, Dictionary]
var world_defaults: Dictionary[String, String]
var collision_rules: Dictionary[String, String]
var content_revision: String
var simulation_digest: String
var diagnostics: Array[ProfileDiagnostic]


func actor_settings(module: StringName, archetype := "") -> Dictionary:
	var values: Dictionary = resolved_settings.get(module, {}).duplicate()
	if not archetype.is_empty():
		var patch: Dictionary = archetype_plans[archetype].settings
		for key in values:
			if patch.has(key):
				values[key] = patch[key]
	return values


func admission_digest() -> String:
	var schema := {}
	for wire in checkpoint_schema:
		var row := checkpoint_schema[wire]
		schema[str(wire)] = [
			row.id, row.module, row.version, row.kind, row.min_bytes, row.max_bytes
		]
	return JSON.stringify([simulation_digest, schema], "", true).sha256_text()


## Session-owned copy. Compiler output contains value containers and diagnostics only.
func snapshot() -> ResolvedProfile:
	var copy := ResolvedProfile.new()
	for prop in get_property_list():
		if not (int(prop.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE) or prop.name == &"diagnostics":
			continue
		var value: Variant = get(prop.name)
		if value is Dictionary or value is Array:
			value = value.duplicate(true)
		elif value is PackedStringArray:
			value = value.duplicate()
		copy.set(prop.name, value)
	for issue in diagnostics:
		copy.reject(issue.code, issue.module, issue.field, issue.message)
		copy.diagnostics[-1].severity = issue.severity
		copy.diagnostics[-1].profile = issue.profile
	return copy


func reject(code: String, module: String, field: String, message: String) -> void:
	diagnostics.append(ProfileDiagnostic.error(id, code, module, field, message))


func is_valid() -> bool:
	for issue in diagnostics:
		if issue.severity == ProfileDiagnostic.Severity.ERROR:
			return false
	return true
