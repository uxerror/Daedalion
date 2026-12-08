class_name LegacyLocomotionRecord
extends MotorFieldRecord

const FLAGS_FIELDS := ["on_ladder", "submerged", "was_swimming", "crouched_before_swim"]

const INTEGERS_FIELDS := ["ledge_key", "ladder_contact", "ladder_ticks"]

const VECTORS_FIELDS := ["ledge_target"]


func _init() -> void:
	flags = PackedStringArray(FLAGS_FIELDS)
	integers = PackedStringArray(INTEGERS_FIELDS)
	vectors = PackedStringArray(VECTORS_FIELDS)
	tag = &"ledge_stage"
	tag_count = MotorState.LedgeStage.size()
