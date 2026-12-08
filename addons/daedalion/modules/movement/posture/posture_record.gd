class_name PostureRecord
extends MotorFieldRecord

const FLAGS_FIELDS := [
	"crouching_shape",
	"cast_enabled",
	"cast_blocked",
	"try_crouch",
	"jumped_from_crouch",
	"posture_locked"
]

const VECTORS_FIELDS := ["head_position", "eye_position"]


func _init() -> void:
	flags = PackedStringArray(FLAGS_FIELDS)
	vectors = PackedStringArray(VECTORS_FIELDS)
