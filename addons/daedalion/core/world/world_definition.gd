@tool
class_name WorldDefinition
extends Resource

@export var id: String
@export var content_revision: String
@export var profile_id: String
## Reserved until module overrides can be compiled as a world layer.
@export var world_overrides: Dictionary
@export var placements: PackedScene
## Entry ID -> relative path to an authored Node3D below the WorldContext.
@export var entries: Dictionary[String, NodePath]
