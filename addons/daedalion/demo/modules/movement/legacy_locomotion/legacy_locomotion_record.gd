class_name LegacyLocomotionRecord
extends CheckpointRecordCodec

const STATE_VECTORS := ["ledge_target", "head_offset", "head_position", "eye_position"]
const STATE_FLAGS := [
	"air_steps_enabled",
	"crouching_shape",
	"cast_enabled",
	"cast_blocked",
	"try_crouch",
	"is_jumping_started",
	"is_in_air",
	"was_in_air",
	"was_jumping",
	"was_sprinting",
	"is_sprinting_in_airborne",
	"was_standing",
	"was_sliding",
	"jumped_from_slide",
	"jumped_from_crouch",
	"slide_stopped",
	"jump_stopped",
	"is_sitting",
	"on_ladder",
	"jump_allowed",
	"posture_locked",
	"has_stamina",
	"regen_active",
	"regen_stopped",
	"submerged",
	"was_swimming",
	"crouched_before_swim"
]
const STATE_SCALARS := ["jump_target_speed", "bunny_hop_speed", "stamina", "previous_y"]
const STATE_TIMERS := ["slide_remaining", "jump_remaining", "regen_remaining"]
const ADAPTER_FLAGS := ["stamina_locked", "use_floor_slope_for_run_exhaustion"]
const ADAPTER_TUNING := [
	"value_max",
	"stamina_regen_speed",
	"run_exhaustion_speed",
	"uphill_run_exhaustion_max_speed",
	"downhill_run_exhaustion_max_speed",
	"step_slope_multiplier",
	"regenerate_after",
	"jump_cost"
]


class Tuning:
	var stamina_locked := false
	var use_floor_slope_for_run_exhaustion := false
	var value_max: float
	var stamina_regen_speed: float
	var run_exhaustion_speed: float
	var uphill_run_exhaustion_max_speed: float
	var downhill_run_exhaustion_max_speed: float
	var step_slope_multiplier: float
	var regenerate_after: float
	var jump_cost: float


static func tuning(block: OwnerCheckpointSnapshot) -> Tuning:
	const RECORD := &"movement.legacy_locomotion.state"
	if not block.module_values.has(RECORD):
		block.module_values[RECORD] = Tuning.new()
	return block.module_values[RECORD] as Tuning


func byte_size() -> int:
	return 198


func put(stream: StreamPeerBuffer, block: OwnerCheckpointSnapshot) -> void:
	var adapter := tuning(block)
	var s := block.state
	stream.put_u8(s.ledge_stage)
	stream.put_u32(s.ledge_key)
	stream.put_u32(s.ladder_contact)
	stream.put_u32(s.ladder_ticks)
	stream.put_u32(s.roll_ticks)
	for field: String in STATE_VECTORS:
		_put_vector(stream, s.get(field))
	var s_flags := 0
	for i in STATE_FLAGS.size():
		if s.get(STATE_FLAGS[i]):
			s_flags |= 1 << i
	stream.put_u32(s_flags)
	stream.put_float(s.slide_vector.x)
	stream.put_float(s.slide_vector.y)
	for field: String in STATE_SCALARS:
		stream.put_double(float(s.get(field)))
	for field: String in STATE_TIMERS:
		stream.put_double(float(s.get(field)) * block.rate)
	var block_flags := 0
	for i in ADAPTER_FLAGS.size():
		if adapter.get(ADAPTER_FLAGS[i]):
			block_flags |= 1 << i
	stream.put_u8(block_flags)
	for field: String in ADAPTER_TUNING:
		stream.put_double(float(adapter.get(field)))


func take(stream: StreamPeerBuffer, block: OwnerCheckpointSnapshot) -> bool:
	var adapter := tuning(block)
	var s := block.state
	var valid := true
	var ledge_stage := stream.get_u8()
	valid = valid and ledge_stage < MotorState.LedgeStage.size()
	s.ledge_stage = ledge_stage as MotorState.LedgeStage
	s.ledge_key = stream.get_u32()
	s.ladder_contact = stream.get_u32()
	s.ladder_ticks = stream.get_u32()
	s.roll_ticks = stream.get_u32()
	for field: String in STATE_VECTORS:
		var value := _get_vector(stream)
		valid = valid and value.is_finite()
		s.set(field, value)
	var s_flags := stream.get_u32()
	valid = valid and (s_flags >> STATE_FLAGS.size()) == 0
	for i in STATE_FLAGS.size():
		s.set(STATE_FLAGS[i], (s_flags & (1 << i)) != 0)
	s.slide_vector = Vector2(stream.get_float(), stream.get_float())
	valid = valid and s.slide_vector.is_finite()
	for field: String in STATE_SCALARS:
		var value := stream.get_double()
		valid = valid and is_finite(value)
		s.set(field, value)
	for field: String in STATE_TIMERS:
		var value := stream.get_double()
		valid = valid and is_finite(value) and value >= 0
		value /= block.rate
		s.set(field, value)
	var block_flags := stream.get_u8()
	valid = valid and (block_flags >> ADAPTER_FLAGS.size()) == 0
	for i in ADAPTER_FLAGS.size():
		adapter.set(ADAPTER_FLAGS[i], (block_flags & (1 << i)) != 0)
	for field: String in ADAPTER_TUNING:
		var value := stream.get_double()
		valid = valid and is_finite(value)
		adapter.set(field, value)
	return valid
