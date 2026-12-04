@tool
class_name ModuleManifest
extends Resource

const ROLES := ["offline_authority", "server", "predicting_owner", "observer", "local_presentation"]
const SCOPES := ["session", "world", "entity", "local_view"]
const ONLINE_CLASSES := [
	"Input", "Contact", "Scripted", "Commit", "Observed", "local_only", "transient"
]

@export var id: String
@export var version := "1.0.0"
@export var settings_type: ModuleSettings
## Exported property name -> simulation or presentation.
@export var settings_schema: Dictionary[String, String]
## Module ID -> version constraint.
@export var depends: Dictionary[String, String]
@export var conflicts: PackedStringArray
@export var provides: Array[ModuleCapability]
@export var requires: Array[ModuleCapability]
@export var attach: PackedStringArray
@export var roles: PackedStringArray
@export var factories: Dictionary[String, PackedStringArray]
## Path/UID -> scope when the factory scope differs from the provided capability scope.
@export var factory_scopes: Dictionary[String, String]
@export var phases: PackedStringArray
@export var reads: PackedStringArray
@export var writes: PackedStringArray
## Run after these modules when both are selected.
@export var order: PackedStringArray
@export var actions: Array[ActionSchema]
## Null explicitly declares no persistent record.
@export var save: SaveSchema
## Capability ID -> online class.
@export var simulation: Dictionary[String, String]
@export var wire_schemas: Dictionary[String, int]
## Stable semantic record ID -> numeric wire ID. Versions come from wire_schemas.
@export var checkpoint_wires: Dictionary[String, int]
## One value-state record owner per module. Other records describe room entities.
@export var checkpoint_record: String
@export_file("*.gd") var checkpoint_codec: String
@export var chart_fragments: Array[ChartFragment]
## Additional fragments for local_presentation.
@export var presentation: PackedStringArray
## component_keys, shapes, sockets, required_refs, spawn_archetypes -> stable names.
@export var authoring: Dictionary[String, PackedStringArray]
