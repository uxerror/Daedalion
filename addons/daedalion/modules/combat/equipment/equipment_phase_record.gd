class_name EquipmentPhaseRecord
extends CheckpointMemberCodec


func accepts(data: PackedByteArray) -> bool:
	# Wield phase carries an i32 gun flag and f32 charge and capacity.
	return (
		data.size() == 56
		and data.decode_s32(24) in [0, 1]
		and is_finite(data.decode_float(28))
		and is_finite(data.decode_float(36))
	)


func validate_set(snapshot: CheckpointSetView) -> bool:
	var handles := snapshot.handles(&"combat.equipment.phase")
	return (
		handles.is_empty()
		or (
			handles == [1]
			and snapshot.lifetime(1, &"combat.equipment.phase") == snapshot.actor_life()
		)
	)
