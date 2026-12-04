@abstract class_name CheckpointRecordCodec
extends RefCounted

@abstract func put(stream: StreamPeerBuffer, block: OwnerCheckpointSnapshot) -> void
@abstract func take(stream: StreamPeerBuffer, block: OwnerCheckpointSnapshot) -> bool
@abstract func byte_size() -> int


static func _put_vector(stream: StreamPeerBuffer, vector: Vector3) -> void:
	stream.put_float(vector.x)
	stream.put_float(vector.y)
	stream.put_float(vector.z)


static func _get_vector(stream: StreamPeerBuffer) -> Vector3:
	return Vector3(stream.get_float(), stream.get_float(), stream.get_float())


static func _get_basis(stream: StreamPeerBuffer) -> Basis:
	return Basis(_get_vector(stream), _get_vector(stream), _get_vector(stream))
