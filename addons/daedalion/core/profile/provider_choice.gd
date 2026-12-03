@tool
class_name ProviderChoice
extends Resource

@export_enum("session", "world", "entity", "local_view") var scope := "entity"
@export var capability_id: String
## Module ID of the chosen implementation.
@export var implementation_id: String
