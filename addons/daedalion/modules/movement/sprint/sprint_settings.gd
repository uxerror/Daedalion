@tool
class_name SprintSettings
extends ModuleSettings

@export var sprinting_speed := 7.0
@export var admit_without_spend := false


func required_modules(settings: Dictionary) -> PackedStringArray:
	return (
		PackedStringArray()
		if settings.admit_without_spend
		else PackedStringArray(["movement.stamina"])
	)
