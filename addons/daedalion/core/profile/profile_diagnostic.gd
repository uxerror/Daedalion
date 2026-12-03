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


func _to_string() -> String:
	return (
		"%s [%s] %s / %s / %s: %s"
		% [Severity.keys()[severity], code, profile, module, field, message]
	)
