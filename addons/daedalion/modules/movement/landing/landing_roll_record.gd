class_name LandingRollRecord
extends MotorFieldRecord

const FLAGS_FIELDS := ["was_standing"]

const INTEGERS_FIELDS := ["roll_ticks"]


func _init() -> void:
	flags = PackedStringArray(FLAGS_FIELDS)
	integers = PackedStringArray(INTEGERS_FIELDS)
