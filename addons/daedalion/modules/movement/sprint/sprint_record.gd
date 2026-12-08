class_name SprintRecord
extends MotorFieldRecord

const FLAGS_FIELDS := ["was_sprinting", "is_sprinting_in_airborne"]


func _init() -> void:
	flags = PackedStringArray(FLAGS_FIELDS)
