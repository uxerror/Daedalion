@abstract class_name CheckpointRecordCodec
extends RefCounted

## Decode from a stream bounded to the declared payload. Null refuses the envelope.
@abstract func decode(payload: StreamPeerBuffer, alignment: OwnerCheckpointSnapshot) -> Variant


func bind_settings(_values: Dictionary) -> void:
	pass


func put(_stream: StreamPeerBuffer, _block: OwnerCheckpointSnapshot) -> void:
	pass


## Public facts used by other owners after the entire set parses.
func validation_fields(_value: RefCounted) -> Dictionary:
	return {}


func validate_set(_snapshot: CheckpointSetView) -> bool:
	return true


static func _put_vector(stream: StreamPeerBuffer, vector: Vector3) -> void:
	stream.put_float(vector.x)
	stream.put_float(vector.y)
	stream.put_float(vector.z)


static func _get_vector(stream: StreamPeerBuffer) -> Vector3:
	return Vector3(stream.get_float(), stream.get_float(), stream.get_float())


static func _get_basis(stream: StreamPeerBuffer) -> Basis:
	return Basis(_get_vector(stream), _get_vector(stream), _get_vector(stream))
