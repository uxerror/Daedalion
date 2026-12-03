@tool
class_name ModuleEntry
extends Resource

@export var module_id: String
@export var version_constraint := "*"
@export var enabled := true
@export var settings_patch: Dictionary[String, Variant]
