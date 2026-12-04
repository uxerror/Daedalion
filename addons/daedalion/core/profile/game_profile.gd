@tool
class_name GameProfile
extends Resource

@export var id: String
@export var version := "1.0.0"
@export var base_profile: GameProfile
## Zero inherits the base rate. A root profile defaults to 60 Hz.
@export var ticks_per_second: int
@export var modules: Array[ModuleEntry]
@export var providers: Array[ProviderChoice]
@export var archetypes: Array[ArchetypeEntry]
@export var actions: Array[ActionOverride]
@export var world_defaults: Dictionary[String, String]
## Null inherits the base policy, or offline for a root profile.
@export var online_policy: OnlinePolicy
@export var content_revision: String
@export var collision_rules: Dictionary[String, String]
## Self-contained catalogs can omit the installed module roots. Inherited by derived profiles.
@export var standalone_catalog := false
## Extra roots for a self-contained game or test package.
@export var module_roots: PackedStringArray
