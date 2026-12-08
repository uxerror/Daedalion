class_name ScriptedDisplacementRecord
extends CheckpointMemberCodec


func accepts(data: PackedByteArray) -> bool:
	return (
		data.size() == 32
		and data.decode_u32(0) != 0
		and data.decode_s64(4) > 0
		and data.decode_s64(12) >= data.decode_s64(4)
		and Vector3(data.decode_float(20), data.decode_float(24), data.decode_float(28)).is_finite()
	)


func validate_set(snapshot: CheckpointSetView) -> bool:
	var handles := snapshot.handles(&"physics.scripted_motion.displacement")
	return (
		handles.is_empty()
		or (
			handles == [1]
			and (
				snapshot.lifetime(1, &"physics.scripted_motion.displacement")
				== snapshot.actor_life()
			)
		)
	)
