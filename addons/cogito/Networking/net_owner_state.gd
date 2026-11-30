class_name NetOwnerState
extends RefCounted
## Independently decodable post-simulation checkpoint for one remote owner.

enum Disposition { FRESH, HELD, NEUTRAL, GAP }

const SeatMotion := preload("net_seat_motion.gd")
const WieldPhase := preload("net_wield_phase.gd")
const Grip := preload("net_contact_grip.gd")
const Profile := preload("net_sim_profile.gd")
const VERSION := 6
const HEADER_BYTES := 96
const Displacement := preload("net_scripted_displacement.gd")
const Impulses := preload("net_external_impulses.gd")
const RECORD_BYTES := 16
const MOVEMENT_BYTES := 500
const ELIGIBLE_BYTES := HEADER_BYTES + RECORD_BYTES + MOVEMENT_BYTES
const AVATAR := Vector2i(1, 1)
const MAX_RECORDS := 16
const MAX_PAYLOAD := 4096
const ALIGNMENT := [
	"binding", "life", "revision", "generation", "tick", "ack", "last_fresh_tick", "discontinuities"
]
const VECTORS := [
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
	"wall_normal",
	"head_offset",
	"head_position",
	"eye_position"
]
const SCALARS := [
	"body_yaw",
	"neck_yaw",
	"head_pitch",
	"current_speed",
	"current_lerp_speed",
	"gravity",
	"jump_target_speed",
	"bunny_hop_speed",
	"speed_multiplier",
	"stamina",
	"previous_y"
]
const STAMINA_TUNING := [
	"value_max",
	"stamina_regen_speed",
	"run_exhaustion_speed",
	"uphill_run_exhaustion_max_speed",
	"downhill_run_exhaustion_max_speed",
	"step_slope_multiplier",
	"regenerate_after",
	"jump_cost"
]
const TIMERS := ["slide_remaining", "jump_remaining", "regen_remaining"]
const FLAGS := [
	"on_floor",
	"on_wall",
	"on_ceiling",
	"air_steps_enabled",
	"standing_shape",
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
	"has_control",
	"jump_allowed",
	"posture_locked",
	"has_stamina",
	"regen_active",
	"regen_stopped",
	"submerged",
	"was_swimming",
	"crouched_before_swim"
]

## Extra records use (room entity handle, declaration ID) and immutable payload bytes.
var records: Dictionary[Vector2i, Dictionary] = {}
var epoch := 1
var set_generation := 1
var watermark := 0
var wire_size := 0
var binding: int
var life: int
var revision: int
var generation: int
var modifier_generation: int
var tick: int
var ack := -1
var last_fresh_tick := -1
var discontinuities: int
var disposition := Disposition.NEUTRAL
var rate := 60
## Null denotes a legacy tick. Geometry and constant tuning come from the matched prefab.
var state: CogitoMovementState
var teleported := false
var input_blocked := false
var dynamic_support := false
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


## Separate immutable deliveries can coexist while a caller holds an old checkpoint.
class Reader:
	var _stream := StreamPeerBuffer.new()
	var _eligible: Array[NetOwnerState] = []
	var _fallback: Array[NetOwnerState] = []

	func read(data: PackedByteArray) -> NetOwnerState:
		var pool := _eligible if data.size() > 1 and (data[1] & 128) else _fallback
		for block in pool:
			if block.get_reference_count() == 2:
				if not block.state or block.state.get_reference_count() <= 2:
					return NetOwnerState.decode(data, block, _stream)
		var fresh := NetOwnerState.new()
		if pool.size() < 4:
			pool.append(fresh)
		return NetOwnerState.decode(data, fresh, _stream)


static func encode(checkpoint: NetOwnerState, stream: StreamPeerBuffer = null) -> PackedByteArray:
	if not stream:
		stream = StreamPeerBuffer.new()
	var keys := checkpoint.records.keys()
	keys.sort()
	var count := keys.size() + int(checkpoint.state != null)
	if count > MAX_RECORDS:
		return PackedByteArray()
	var size := ELIGIBLE_BYTES if checkpoint.state else HEADER_BYTES
	for key: Vector2i in keys:
		var row := checkpoint.records[key]
		if key <= AVATAR or not _valid_record(key, row.life, row.payload.size()):
			return PackedByteArray()
		size += RECORD_BYTES + row.payload.size()
	stream.resize(size)
	stream.seek(0)
	stream.put_u8(VERSION)
	var flags := 128 if checkpoint.state else (4 if checkpoint.dynamic_support else 0)
	stream.put_u8(int(checkpoint.disposition) | flags)
	stream.put_u16(checkpoint.rate)
	for field: String in ALIGNMENT:
		stream.put_64(checkpoint.get(field))
	stream.put_64(checkpoint.epoch)
	stream.put_64(checkpoint.set_generation)
	stream.put_64(checkpoint.watermark)
	stream.put_u16(Profile.SCHEMA)
	stream.put_u16(count)
	if checkpoint.state:
		_record_header(stream, AVATAR, checkpoint.life, MOVEMENT_BYTES)
		_write_state(stream, checkpoint)
	for key: Vector2i in keys:
		var row := checkpoint.records[key]
		_record_header(stream, key, row.life, row.payload.size())
		stream.put_data(row.payload)
	return stream.data_array


static func _record_header(
	stream: StreamPeerBuffer, key: Vector2i, life_id: int, size: int
) -> void:
	stream.put_u32(key.x)
	stream.put_64(life_id)
	stream.put_u8(key.y)
	stream.put_u8(Profile.SCHEMA)
	stream.put_u16(size)


static func _valid_record(key: Vector2i, life_id: int, size: int) -> bool:
	return (
		key.x > 0
		and key.y > 0
		and key.y < Profile.WIRE_IDS.size()
		and life_id > 0
		and size > 0
		and size <= MAX_PAYLOAD
	)


static func _write_state(stream: StreamPeerBuffer, checkpoint: NetOwnerState) -> void:
	var state_value := checkpoint.state
	stream.put_u8(state_value.mode)
	stream.put_u8(state_value.posture)
	var bits := 0
	for i in FLAGS.size():
		if state_value.get(FLAGS[i]):
			bits |= 1 << i
	stream.put_u32(bits)
	stream.put_u32(state_value.ladder_contact)
	stream.put_u32(state_value.ladder_ticks)
	stream.put_u32(state_value.roll_ticks)
	stream.put_u8(state_value.ledge_stage)
	stream.put_u32(state_value.ledge_key)
	_put_vector(stream, state_value.ledge_target)
	stream.put_u32(state_value.support_key)
	stream.put_u8(
		(
			(int(checkpoint.teleported) << 1)
			| (int(checkpoint.stamina_locked) << 2)
			| (int(checkpoint.use_floor_slope_for_run_exhaustion) << 3)
			| (int(checkpoint.input_blocked) << 4)
		)
	)
	_put_vector(stream, state_value.transform.origin)
	for basis: Basis in [state_value.transform.basis, state_value.body_basis]:
		for axis in 3:
			_put_vector(stream, basis[axis])
	for field: String in VECTORS:
		_put_vector(stream, state_value.get(field))
	for axes: Vector2 in [state_value.input_direction, state_value.slide_vector]:
		stream.put_float(axes.x)
		stream.put_float(axes.y)
	for field: String in SCALARS:
		stream.put_double(state_value.get(field))
	for field: String in TIMERS:
		stream.put_double(float(state_value.get(field)) * checkpoint.rate)
	_put_vector(stream, Vector3.ZERO)  # Reserved movement v6 slot.
	stream.put_u32(checkpoint.modifier_generation)
	for field: String in STAMINA_TUNING:
		stream.put_double(checkpoint.get(field))


## A malformed block has no usable prefix. Validate its full extent before reading the tail.
static func decode(
	data: PackedByteArray, value: NetOwnerState = null, stream: StreamPeerBuffer = null
) -> NetOwnerState:
	if data.size() < HEADER_BYTES or data[0] != VERSION or (data[1] & 0x78) != 0:
		return null
	var eligible := (data[1] & 128) != 0
	if data.decode_u16(92) != Profile.SCHEMA or data.decode_u16(94) > MAX_RECORDS:
		return null
	if not value:
		value = NetOwnerState.new()
	value.dynamic_support = (data[1] & 4) != 0
	if eligible and value.dynamic_support:
		return null
	value.epoch = data.decode_s64(68)
	value.set_generation = data.decode_s64(76)
	value.watermark = data.decode_s64(84)
	value.rate = data.decode_u16(2)
	value.disposition = (data[1] & 3) as Disposition
	for i in ALIGNMENT.size():
		value.set(ALIGNMENT[i], data.decode_s64(4 + 8 * i))
	if not value._valid_alignment():
		return null
	if not stream:
		stream = StreamPeerBuffer.new()
	stream.data_array = data
	if not _read_records(data, stream, value, eligible):
		return null
	value.wire_size = data.size()
	return value


static func _read_records(
	data: PackedByteArray, stream: StreamPeerBuffer, value: NetOwnerState, eligible: bool
) -> bool:
	var offset := HEADER_BYTES
	var previous := Vector2i.ZERO
	var found_avatar := false
	var contact_count := 0
	var found_grip := false
	value.records = {}
	for index in data.decode_u16(94):
		if offset + RECORD_BYTES > data.size():
			return false
		var key := Vector2i(data.decode_u32(offset), data[offset + 12])
		var lifetime := data.decode_s64(offset + 4)
		var length := data.decode_u16(offset + 14)
		var version := data[offset + 13]
		offset += RECORD_BYTES
		if version != Profile.SCHEMA or key <= previous or offset + length > data.size():
			return false
		if not _valid_record(key, lifetime, length):
			return false
		if key.y == SeatMotion.KEY.y:
			if key != SeatMotion.KEY or not SeatMotion.valid(data.slice(offset, offset + length)):
				return false
		if key == WieldPhase.KEY:
			if lifetime != value.life or length != WieldPhase.BYTES:
				return false
		if key.y == Profile.DISPLACEMENT.y:
			if (
				key != Profile.DISPLACEMENT
				or lifetime != value.life
				or not Displacement.valid(data.slice(offset, offset + length))
			):
				return false
		if key.y == Profile.IMPULSE:
			if (
				key.x != 1
				and (
					value.records.get(Vector2i(key.x, Profile.CONTACT), {}).get("life", -1)
					!= lifetime
				)
			):
				return false
			if (
				(key.x == 1 and lifetime != value.life)
				or not Impulses.valid(data.slice(offset, offset + length))
			):
				return false
		if key.y == Grip.WIRE:
			if found_grip or not value.records.has(Vector2i(key.x, Profile.CONTACT)):
				return false
			if not Grip.valid(data.slice(offset, offset + length)):
				return false
			found_grip = true
		if key.y == Profile.CONTACT:
			contact_count += 1
			if contact_count > Profile.CONTACT_LIMIT or length != Profile.CONTACT_BYTES:
				return false
			if data[offset + 100] > 3 or data[offset + 101] > Profile.CONTACT_RETAIN:
				return false
		if key == AVATAR:
			stream.seek(offset)
			if lifetime != value.life or length != MOVEMENT_BYTES or not _read_state(stream, value):
				return false
			found_avatar = true
		else:
			value.records[key] = {"life": lifetime, "payload": data.slice(offset, offset + length)}
		previous = key
		offset += length
	if not found_avatar:
		value.state = null
	var seated := found_avatar and value.state.mode == CogitoMovementState.Mode.SITTING
	return (
		found_avatar == eligible
		and offset == data.size()
		and value.records.has(SeatMotion.KEY) == seated
		and (not seated or value.state.is_sitting)
	)


func _valid_alignment() -> bool:
	return (
		rate > 0
		and epoch > 0
		and set_generation > 0
		and watermark >= 0
		and binding > 0
		and life > 0
		and revision >= 0
		and generation > 0
		and tick >= 0
		and ack >= -1
		and last_fresh_tick >= -1
		and last_fresh_tick <= tick
		and (ack == -1) == (last_fresh_tick == -1)
		and discontinuities >= 0
		and (disposition == Disposition.NEUTRAL or ack >= 0)
		and (disposition not in [Disposition.FRESH, Disposition.GAP] or last_fresh_tick == tick)
	)


static func _read_state(stream: StreamPeerBuffer, value: NetOwnerState) -> bool:
	var s := value.state if value.state else CogitoMovementState.new()
	var mode_value := stream.get_u8()
	var posture_value := stream.get_u8()
	var bits := stream.get_u32()
	s.ladder_contact = stream.get_u32()
	s.ladder_ticks = stream.get_u32()
	s.roll_ticks = stream.get_u32()
	var stage := stream.get_u8()
	s.ledge_stage = stage as CogitoMovementState.LedgeStage
	s.ledge_key = stream.get_u32()
	s.ledge_target = _get_vector(stream)
	s.support_key = stream.get_u32()
	var adapter := stream.get_u8()
	if (
		mode_value >= CogitoMovementState.Mode.size()
		or stage >= CogitoMovementState.LedgeStage.size()
		or not s.ledge_target.is_finite()
		or posture_value >= CogitoMovementState.Posture.size()
	):
		return false
	if bits >> FLAGS.size() or adapter > 31 or adapter & 1:
		return false
	s.mode = mode_value as CogitoMovementState.Mode
	s.posture = posture_value as CogitoMovementState.Posture
	for i in FLAGS.size():
		s.set(FLAGS[i], (bits & (1 << i)) != 0)
	value.teleported = (adapter & 2) != 0
	value.input_blocked = (adapter & 16) != 0
	value.stamina_locked = (adapter & 4) != 0
	value.use_floor_slope_for_run_exhaustion = (adapter & 8) != 0
	var origin := _get_vector(stream)
	s.transform = Transform3D(_get_basis(stream), origin)
	s.body_basis = _get_basis(stream)
	var valid := s.transform.is_finite() and s.body_basis.is_finite()
	for field: String in VECTORS:
		var vector := _get_vector(stream)
		valid = valid and vector.is_finite()
		s.set(field, vector)
	s.input_direction = Vector2(stream.get_float(), stream.get_float())
	s.slide_vector = Vector2(stream.get_float(), stream.get_float())
	for field: String in SCALARS:
		var scalar := stream.get_double()
		valid = valid and is_finite(scalar)
		s.set(field, scalar)
	for field: String in TIMERS:
		var ticks := stream.get_double()
		valid = valid and is_finite(ticks) and ticks >= 0
		s.set(field, ticks / value.rate)
	valid = (_get_vector(stream) == Vector3.ZERO) and valid
	value.modifier_generation = stream.get_u32()
	for field: String in STAMINA_TUNING:
		var tuning := stream.get_double()
		valid = valid and is_finite(tuning)
		value.set(field, tuning)
	value.state = s
	return valid and s.input_direction.is_finite() and s.slide_vector.is_finite()


static func _put_vector(stream: StreamPeerBuffer, vector: Vector3) -> void:
	stream.put_float(vector.x)
	stream.put_float(vector.y)
	stream.put_float(vector.z)


static func _get_vector(stream: StreamPeerBuffer) -> Vector3:
	return Vector3(stream.get_float(), stream.get_float(), stream.get_float())


static func _get_basis(stream: StreamPeerBuffer) -> Basis:
	return Basis(_get_vector(stream), _get_vector(stream), _get_vector(stream))
