@tool
class_name ActionSchema
extends Resource

@export var id: String
## Empty uses the stable ID as the InputMap name.
@export var input_map: StringName
## Protocol pins take precedence over deterministic assignment of remaining slots.
@export_range(-1, 29) var wire_id := -1
@export_enum("axis", "held", "edge") var kind := "edge"
@export var context: String
@export var default_bindings: PackedStringArray
