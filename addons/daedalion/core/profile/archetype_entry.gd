@tool
class_name ArchetypeEntry
extends Resource

@export var archetype_id: String
@export var base_id: String
@export var fragments: PackedStringArray
## Simulation parameters for the future entity host.
@export var settings_patch: Dictionary[String, Variant]
