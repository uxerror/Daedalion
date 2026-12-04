class_name MotorMotionRecord
extends CheckpointRecordCodec

const STATE_FLAGS := ["on_floor", "on_wall", "on_ceiling", "standing_shape", "has_control"]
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
const ADAPTER_FLAGS := ["teleported", "input_blocked"]


func byte_size() -> int:
	return 292


func put(stream: StreamPeerBuffer, block: OwnerCheckpointSnapshot) -> void:
	var s := block.state
	stream.put_u8(s.mode)
	stream.put_u8(s.posture)
	var s_flags := 0
	for i in STATE_FLAGS.size():
		if s.get(STATE_FLAGS[i]):
			s_flags |= 1 << i
	stream.put_u8(s_flags)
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
	var block_flags := 0
	for i in ADAPTER_FLAGS.size():
		if block.get(ADAPTER_FLAGS[i]):
			block_flags |= 1 << i
	stream.put_u8(block_flags)
	stream.put_u32(block.modifier_generation)


func take(stream: StreamPeerBuffer, block: OwnerCheckpointSnapshot) -> bool:
	var s := block.state
	var valid := true
	var mode := stream.get_u8()
	valid = valid and mode < MotorState.Mode.size()
	s.mode = mode as MotorState.Mode
	var posture := stream.get_u8()
	valid = valid and posture < MotorState.Posture.size()
	s.posture = posture as MotorState.Posture
	var s_flags := stream.get_u8()
	valid = valid and (s_flags >> STATE_FLAGS.size()) == 0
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
	var block_flags := stream.get_u8()
	valid = valid and (block_flags >> ADAPTER_FLAGS.size()) == 0
	for i in ADAPTER_FLAGS.size():
		block.set(ADAPTER_FLAGS[i], (block_flags & (1 << i)) != 0)
	block.modifier_generation = stream.get_u32()
	return valid
