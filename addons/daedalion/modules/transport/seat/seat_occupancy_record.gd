class_name SeatOccupancyRecord
extends CheckpointMemberCodec


func accepts(data: PackedByteArray) -> bool:
	if data.size() != 125 or data[124] > 1 or data.decode_s64(116) < int(data[124]):
		return false
	for vector: Vector3 in data.slice(0, 108).to_vector3_array():
		if not vector.is_finite():
			return false
	return is_finite(data.decode_double(108))


func validate_set(snapshot: CheckpointSetView) -> bool:
	var motion := snapshot.value_fields(MotorMotionRecord.ID)
	var seated: bool = not motion.is_empty() and motion.mode == MotorState.Mode.SITTING
	var handles := snapshot.handles(&"transport.seat.occupancy")
	if not seated:
		return handles.is_empty()
	return handles == [1] and motion.is_sitting
