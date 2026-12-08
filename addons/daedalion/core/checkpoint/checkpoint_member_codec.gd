class_name CheckpointMemberCodec
extends CheckpointRecordCodec
## Room replay consumes packed member values. Individual owners verify their payload.


func decode(stream: StreamPeerBuffer, _alignment: OwnerCheckpointSnapshot) -> Variant:
	var bytes: PackedByteArray = stream.get_data(stream.get_available_bytes())[1]
	return bytes if accepts(bytes) else null


func accepts(_bytes: PackedByteArray) -> bool:
	return true
