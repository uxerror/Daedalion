class_name TrailingCheckpointCodec
extends CheckpointRecordCodec
## A test owner deliberately leaves a byte inside its bounded record.


func decode(stream: StreamPeerBuffer, _alignment: OwnerCheckpointSnapshot) -> Variant:
	stream.get_data(stream.get_available_bytes() - 1)
	return MotorCheckpointPart.new()
