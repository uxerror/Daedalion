class_name StairRecord
extends MotorFieldRecord

const FLAGS_FIELDS := ["air_steps_enabled"]

const VECTORS_FIELDS := ["head_offset"]


func _init() -> void:
	flags = PackedStringArray(FLAGS_FIELDS)
	vectors = PackedStringArray(VECTORS_FIELDS)
