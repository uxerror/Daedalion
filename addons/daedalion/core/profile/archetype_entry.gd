@tool
class_name ArchetypeEntry
extends Resource

@export var archetype_id: String
@export var base_id: String
@export var fragments: PackedStringArray
## Inherited simulation parameters copied into each EntityContext.
@export var settings_patch: Dictionary[String, Variant]
