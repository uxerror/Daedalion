class_name SlideRecord
extends MotorFieldRecord

const FLAGS_FIELDS := ["was_sliding", "jumped_from_slide", "slide_stopped"]

const AXES_FIELDS := ["slide_vector"]

const TIMERS_FIELDS := ["slide_remaining"]


func _init() -> void:
	flags = PackedStringArray(FLAGS_FIELDS)
	axes = PackedStringArray(AXES_FIELDS)
	timers = PackedStringArray(TIMERS_FIELDS)
