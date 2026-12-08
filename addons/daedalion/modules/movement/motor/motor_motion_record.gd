class_name MotorMotionRecord
extends CheckpointRecordCodec

const STATE_FLAGS := [
	"on_floor",
	"on_wall",
	"on_ceiling",
	"standing_shape",
	"has_control",
	"is_jumping_started",
	"is_in_air",
	"was_in_air",
	"was_jumping",
	"jump_allowed",
	"jump_stopped",
	"is_sitting"
]
const STATE_VECTORS := [
	"support_local",
	"support_velocity",
	"requested_velocity",
	"velocity",
	"main_velocity",
	"last_velocity",
	"direction",
	"gravity_vector",
	"gravity_vec",
	"floor_normal",
	"wall_normal"
]
const STATE_SCALARS := [
	"body_yaw",
	"neck_yaw",
	"head_pitch",
	"current_speed",
	"current_lerp_speed",
	"gravity",
	"speed_multiplier"
]

const ID := &"movement.motor.motion"
const MODE_OWNERS := {
	MotorState.Mode.SITTING: &"transport.seat.occupancy",
	MotorState.Mode.SLIDING: &"movement.slide.state",
	MotorState.Mode.SPRINTING: &"movement.sprint.state",
	MotorState.Mode.SNEAKING: &"movement.posture.state",
	MotorState.Mode.ROLLING: &"movement.landing.state",
}


static func motion(block: OwnerCheckpointSnapshot) -> MotorMotionValue:
	return block.module_values.get(ID)


static func state(block: OwnerCheckpointSnapshot) -> MotorState:
	var value := motion(block)
	if not value:
		return null
	if not value.assembled:
		for part: RefCounted in block.module_values.values():
			if part is MotorCheckpointPart:
				for field in part.fields:
					value.state.set(field, part.fields[field])
		value.assembled = true
	return value.state


static func capture(block: OwnerCheckpointSnapshot, source: MotorState) -> void:
	if not source:
		block.module_values.clear()
		return
	var value := motion(block)
	if not value:
		value = MotorMotionValue.new()
		block.module_values[ID] = value
	value.state = source
	value.assembled = true


func put(stream: StreamPeerBuffer, block: OwnerCheckpointSnapshot) -> void:
	var s := state(block)
	stream.put_u8(s.mode | (s.posture << 4))
	var s_flags := 0
	for i in STATE_FLAGS.size():
		if s.get(STATE_FLAGS[i]):
			s_flags |= 1 << i
	var value := motion(block)
	s_flags |= int(value.teleported) << 12
	s_flags |= int(value.input_blocked) << 13
	s_flags |= int(s.jump_target_speed != 0.0) << 14
	s_flags |= int(s.jump_remaining != 0.0) << 15
	stream.put_u16(s_flags)
	stream.put_u32(s.support_key)
	_put_vector(stream, s.transform.origin)
	for basis: Basis in [s.transform.basis, s.body_basis]:
		for axis in 3:
			_put_vector(stream, basis[axis])
	for field: String in STATE_VECTORS:
		_put_vector(stream, s.get(field))
	stream.put_float(s.input_direction.x)
	stream.put_float(s.input_direction.y)
	for field: String in STATE_SCALARS:
		stream.put_double(float(s.get(field)))
	stream.put_u32(value.modifier_generation)
	if s_flags & (1 << 14):
		stream.put_double(s.jump_target_speed)
	if s_flags & (1 << 15):
		stream.put_double(s.jump_remaining * block.rate)


func decode(stream: StreamPeerBuffer, alignment: OwnerCheckpointSnapshot) -> Variant:
	var decoded := MotorMotionValue.new()
	var s := MotorState.new()
	decoded.state = s
	var valid := true
	var modes := stream.get_u8()
	var mode := modes & 15
	valid = valid and mode < MotorState.Mode.size()
	s.mode = mode as MotorState.Mode
	var posture := modes >> 4
	valid = valid and posture < MotorState.Posture.size()
	s.posture = posture as MotorState.Posture
	var s_flags := stream.get_u16()
	for i in STATE_FLAGS.size():
		s.set(STATE_FLAGS[i], (s_flags & (1 << i)) != 0)
	s.support_key = stream.get_u32()
	var origin := _get_vector(stream)
	s.transform = Transform3D(_get_basis(stream), origin)
	s.body_basis = _get_basis(stream)
	valid = valid and s.transform.is_finite() and s.body_basis.is_finite()
	for field: String in STATE_VECTORS:
		var value := _get_vector(stream)
		valid = valid and value.is_finite()
		s.set(field, value)
	s.input_direction = Vector2(stream.get_float(), stream.get_float())
	valid = valid and s.input_direction.is_finite()
	for field: String in STATE_SCALARS:
		var value := stream.get_double()
		valid = valid and is_finite(value)
		s.set(field, value)
	decoded.teleported = bool(s_flags & (1 << 12))
	decoded.input_blocked = bool(s_flags & (1 << 13))
	decoded.modifier_generation = stream.get_u32()
	var tail_length := 8 * (int(bool(s_flags & (1 << 14))) + int(bool(s_flags & (1 << 15))))
	if stream.get_available_bytes() != tail_length:
		return null
	if s_flags & (1 << 14):
		s.jump_target_speed = stream.get_double()
		valid = valid and is_finite(s.jump_target_speed) and s.jump_target_speed != 0.0
	if s_flags & (1 << 15):
		s.jump_remaining = stream.get_double() / alignment.rate
		valid = valid and is_finite(s.jump_remaining) and s.jump_remaining > 0.0
	return decoded if valid else null


func validate_set(snapshot: CheckpointSetView) -> bool:
	var fields := snapshot.value_fields(ID)
	if fields.is_empty():
		return true
	if fields.is_sitting and not snapshot.has_owner(&"transport.seat.occupancy"):
		return false
	return not MODE_OWNERS.has(fields.mode) or snapshot.has_owner(MODE_OWNERS[fields.mode])


func validation_fields(value: RefCounted) -> Dictionary:
	var s := (value as MotorMotionValue).state
	return {"mode": s.mode, "is_sitting": s.is_sitting}
