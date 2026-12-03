@tool
class_name ProfileDiagnostic
extends RefCounted

enum Severity { WARNING, ERROR }

var severity := Severity.ERROR
var code: String
var profile: String
var module: String
var field: String
var message: String


static func error(
	profile_id: String, error_code: String, module_id: String, property: String, detail: String
) -> ProfileDiagnostic:
	var issue := ProfileDiagnostic.new()
	issue.profile = profile_id
	issue.code = error_code
	issue.module = module_id
	issue.field = property
	issue.message = detail
	return issue


func _to_string() -> String:
	return (
		"%s [%s] %s / %s / %s: %s"
		% [Severity.keys()[severity], code, profile, module, field, message]
	)
