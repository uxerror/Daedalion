class_name ContactImpulseRecord
extends CheckpointMemberCodec


func accepts(data: PackedByteArray) -> bool:
	if data.is_empty() or data.size() % 28:
		return false
	for i in range(0, data.size(), 28):
		if (
			data.decode_s64(i) < 0
			or not (
				Vector3(
					data.decode_float(i + 16), data.decode_float(i + 20), data.decode_float(i + 24)
				)
				. is_finite()
			)
		):
			return false
	return true


func validate_set(snapshot: CheckpointSetView) -> bool:
	for handle in snapshot.handles(&"physics.contact.impulse"):
		var expected := (
			snapshot.actor_life()
			if handle == 1
			else snapshot.lifetime(handle, &"physics.contact.motion")
		)
		if snapshot.lifetime(handle, &"physics.contact.impulse") != expected:
			return false
	return true
