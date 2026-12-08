class_name BunnyHopRecord
extends MotorFieldRecord

const SCALARS_FIELDS := ["bunny_hop_speed"]


func _init() -> void:
	scalars = PackedStringArray(SCALARS_FIELDS)
