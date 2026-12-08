class_name ContactMotionRecord
extends CheckpointMemberCodec


## The first 101 bytes also form the contact seed used independently of checkpoints.
static func motion_axes(data: PackedByteArray) -> PackedVector3Array:
	if data.size() < 101 or data[100] > 3:
		return PackedVector3Array()
	var axes := data.slice(0, 96).to_vector3_array()
	for axis in axes:
		if not axis.is_finite():
			return PackedVector3Array()
	if is_zero_approx(Basis(axes[1], axes[2], axes[3]).determinant()):
		return PackedVector3Array()
	return axes


func accepts(data: PackedByteArray) -> bool:
	return data.size() == 102 and data[101] <= 6 and not motion_axes(data).is_empty()


func validate_set(snapshot: CheckpointSetView) -> bool:
	return snapshot.handles(&"physics.contact.motion").size() <= 4
