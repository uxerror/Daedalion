@tool
class_name ActionSchema
extends Resource

@export var id: String
@export_enum("axis", "held", "edge") var kind := "edge"
@export var context: String
@export var default_bindings: PackedStringArray
