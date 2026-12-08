class_name CarrySpringRecord
extends CheckpointMemberCodec


func accepts(data: PackedByteArray) -> bool:
	if data.size() != 50 or data[36] > 12:
		return false
	var motion := Vector2(data.decode_float(42), data.decode_float(46))
	if data[41] > 3 or not motion.is_finite() or motion.length() > 48.0 + 0.00001:
		return false
	if data[41] != 1 and motion != Vector2.ZERO:
		return false
	for pos in range(0, 32, 4):
		if not is_finite(data.decode_float(pos)):
			return false
	return true


func validate_set(snapshot: CheckpointSetView) -> bool:
	var handles := snapshot.handles(&"physics.carry.spring")
	return (
		handles.is_empty()
		or (handles.size() == 1 and snapshot.lifetime(handles[0], &"physics.contact.motion") > 0)
	)
