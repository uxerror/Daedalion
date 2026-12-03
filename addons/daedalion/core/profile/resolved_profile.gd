@tool
class_name ResolvedProfile
extends RefCounted

var id: String
var version: String
## Dependency order, with module ID as the independent tie breaker.
var modules: PackedStringArray
var simulation_modules: PackedStringArray
var versions: Dictionary[String, String]
var reasons: Dictionary[String, PackedStringArray]
var resolved_settings: Dictionary[String, Dictionary]
var factories_by_role: Dictionary[String, PackedStringArray]
var phases_by_role: Dictionary[String, Dictionary]
var presentation_modules_by_role: Dictionary[String, PackedStringArray]
var providers_by_role: Dictionary[String, Dictionary]
var capability_schemas: Dictionary[String, Dictionary]
var wire_schemas: Dictionary[String, int]
var action_schema: Dictionary[String, Dictionary]
var save_schemas: Dictionary[String, Dictionary]
var archetype_catalog: Dictionary[String, Dictionary]
var world_defaults: Dictionary[String, String]
var collision_rules: Dictionary[String, String]
var content_revision: String
var simulation_digest: String
var diagnostics: Array[ProfileDiagnostic]


func reject(code: String, module: String, field: String, message: String) -> void:
	var issue := ProfileDiagnostic.new()
	issue.code = code
	issue.profile = id
	issue.module = module
	issue.field = field
	issue.message = message
	diagnostics.append(issue)


func is_valid() -> bool:
	for issue in diagnostics:
		if issue.severity == ProfileDiagnostic.Severity.ERROR:
			return false
	return true
