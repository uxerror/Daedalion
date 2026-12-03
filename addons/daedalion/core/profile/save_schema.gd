@tool
class_name SaveSchema
extends Resource

@export_enum("world", "sector", "entity", "player_identity") var scope := "entity"
@export var component_key: String
@export var field_version := 1
