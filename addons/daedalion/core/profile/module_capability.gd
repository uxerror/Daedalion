@tool
class_name ModuleCapability
extends Resource

@export var id: String
@export_enum("session", "world", "entity", "local_view") var scope := "entity"
@export var version := "1.0.0"
## Audience of the provided capability's published state.
@export_enum("public", "owner", "authority", "local") var visibility := "public"
## Provider implementation roles, or consumer roles that require this service.
@export var roles: PackedStringArray
