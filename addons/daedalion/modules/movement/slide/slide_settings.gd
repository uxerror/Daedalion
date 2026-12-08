@tool
class_name SlideSettings
extends ModuleSettings

@export var slide_duration := 1.5
@export var sliding_speed := 5.0
@export var slide_jump_mod := 1.3


func setting_error(key: String, value: Variant) -> String:
	if key == "slide_duration" and value <= 0.0:
		return "Set slide_duration above zero."
	return ""
