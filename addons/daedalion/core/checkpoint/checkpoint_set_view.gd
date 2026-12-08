class_name CheckpointSetView
extends RefCounted
## Query interface to a completely parsed checkpoint. Member addresses are semantic.

var _codecs: Dictionary[StringName, CheckpointRecordCodec]
var _block: OwnerCheckpointSnapshot
var _local_ids: Dictionary[StringName, int]


func _init(
	block: OwnerCheckpointSnapshot,
	local_ids: Dictionary[StringName, int],
	codecs: Dictionary[StringName, CheckpointRecordCodec]
) -> void:
	_codecs = codecs
	_block = block
	_local_ids = local_ids


func has_owner(id: StringName) -> bool:
	return _codecs.has(id) or _local_ids.has(id)


func value_fields(id: StringName) -> Dictionary:
	var fields := {}
	if _block.module_values.has(id):
		fields = _codecs[id].validation_fields(_block.module_values[id]).duplicate(true)
	fields.make_read_only()
	return fields


func actor_life() -> int:
	return _block.life


func handles(id: StringName) -> Array[int]:
	var result: Array[int] = []
	var local := _local_ids.get(id, -1) as int
	for key in _block.records:
		if key.y == local:
			result.append(key.x)
	return result


func lifetime(handle: int, id: StringName) -> int:
	var key := Vector2i(handle, _local_ids.get(id, -1))
	return _block.records.get(key, {}).get("life", -1)
