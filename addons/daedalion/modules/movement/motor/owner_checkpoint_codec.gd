class_name OwnerCheckpointCodec
extends RefCounted
## Record owners are resolved once per session. A reader only reuses unpublished storage.

const VERSION := 7
const HEADER_BYTES := 96
const MAX_RECORDS := 16
const MAX_PAYLOAD := 4096
const MEMBER_HEADER := 16
const VALUE_HEADER := 4

var _schema: Dictionary[int, Dictionary]
var _owners: Dictionary[int, CheckpointRecordCodec]
var _validate_members: Callable
var _member_to_wire: Dictionary[int, int]
var _wire_to_member: Dictionary[int, int]


class Reader:
	var codec: OwnerCheckpointCodec
	var _stream := StreamPeerBuffer.new()
	var _eligible: Array[OwnerCheckpointSnapshot] = []
	var _fallback: Array[OwnerCheckpointSnapshot] = []

	func read(data: PackedByteArray) -> OwnerCheckpointSnapshot:
		var eligible := data.size() > 1 and (data[1] & 128) != 0
		var pool := _eligible if eligible else _fallback
		for block in pool:
			if block.get_reference_count() == 2:
				if not block.state or block.state.get_reference_count() <= 2:
					return codec._read(data, block, _stream)
		var fresh := OwnerCheckpointSnapshot.new()
		if pool.size() < 4:
			pool.append(fresh)
		return codec._read(data, fresh, _stream)


func _init(profile: ResolvedProfile, validate_members := Callable(), member_ids := {}) -> void:
	_schema = profile.checkpoint_schema.duplicate(true)
	_validate_members = validate_members
	var wires := _schema.keys()
	wires.sort()
	for wire: int in wires:
		var path: String = _schema[wire].codec
		if path.is_empty():
			var local_id: int = member_ids.get(_schema[wire].id, wire)
			_member_to_wire[local_id] = wire
			_wire_to_member[wire] = local_id
		else:
			_owners[wire] = (load(path) as Script).new()


func reader() -> Reader:
	var result := Reader.new()
	result.codec = self
	return result


func encode(block: OwnerCheckpointSnapshot, stream: StreamPeerBuffer = null) -> PackedByteArray:
	if block.records.size() + int(block.state != null) > MAX_RECORDS:
		return PackedByteArray()
	var rows := {}
	for local in block.records:
		var key := Vector2i(local.x, _member_to_wire.get(local.y, 0))
		rows[key] = block.records[local]
	var keys := rows.keys()
	keys.sort()
	var count := _owners.size() if block.state else 0
	if count > MAX_RECORDS or (block.state and not count):
		return PackedByteArray()
	var size := HEADER_BYTES
	if block.state:
		for owner: CheckpointRecordCodec in _owners.values():
			var length := owner.byte_size()
			if length < 1 or length > MAX_PAYLOAD:
				return PackedByteArray()
			size += VALUE_HEADER + length
	for key: Vector2i in keys:
		var row: Dictionary = rows[key]
		if not _valid_member(key, row.life, row.payload.size()):
			return PackedByteArray()
		size += MEMBER_HEADER + row.payload.size()
	if not stream:
		stream = StreamPeerBuffer.new()
	stream.resize(size)
	stream.seek(0)
	stream.put_u8(VERSION)
	stream.put_u8(
		int(block.disposition) | (128 if block.state else int(block.dynamic_support) << 2)
	)
	stream.put_u16(block.rate)
	for field: String in OwnerCheckpointSnapshot.ALIGNMENT:
		stream.put_64(block.get(field))
	stream.put_64(block.epoch)
	stream.put_64(block.set_generation)
	stream.put_64(block.watermark)
	stream.put_u16(count)
	stream.put_u16(keys.size())
	if block.state:
		put_values(block, stream)
	for key: Vector2i in keys:
		var row: Dictionary = rows[key]
		stream.put_u32(key.x)
		stream.put_64(row.life)
		stream.put_u8(key.y)
		stream.put_u8(_schema[key.y].version)
		stream.put_u16(row.payload.size())
		stream.put_data(row.payload)
	return stream.data_array


## The same canonical bytes serve as the retained post for owner comparisons.
func put_values(block: OwnerCheckpointSnapshot, stream: StreamPeerBuffer) -> void:
	for wire in _owners:
		var owner := _owners[wire]
		stream.put_u8(wire)
		stream.put_u8(_schema[wire].version)
		stream.put_u16(owner.byte_size())
		owner.put(stream, block)


func _valid_member(key: Vector2i, life: int, length: int) -> bool:
	return (
		key.x > 0
		and _wire_to_member.has(key.y)
		and life > 0
		and length > 0
		and length <= MAX_PAYLOAD
	)


func decode(data: PackedByteArray) -> OwnerCheckpointSnapshot:
	return _read(data, OwnerCheckpointSnapshot.new(), StreamPeerBuffer.new())


func _read(
	data: PackedByteArray, value: OwnerCheckpointSnapshot, stream: StreamPeerBuffer
) -> OwnerCheckpointSnapshot:
	if (
		data.size() > HEADER_BYTES + 2 * MAX_RECORDS * (MEMBER_HEADER + MAX_PAYLOAD)
		or data.size() < HEADER_BYTES
		or data[0] != VERSION
		or (data[1] & 0x78) != 0
	):
		return null
	var eligible := (data[1] & 128) != 0
	var count := data.decode_u16(92)
	var members := data.decode_u16(94)
	if (
		count > MAX_RECORDS
		or members + int(eligible) > MAX_RECORDS
		or eligible != (count > 0)
		or (eligible and (count != _owners.size() or (data[1] & 4) != 0))
	):
		return null
	value.dynamic_support = (data[1] & 4) != 0
	value.epoch = data.decode_s64(68)
	value.set_generation = data.decode_s64(76)
	value.watermark = data.decode_s64(84)
	value.rate = data.decode_u16(2)
	value.disposition = (data[1] & 3) as OwnerCheckpointSnapshot.Disposition
	for i in OwnerCheckpointSnapshot.ALIGNMENT.size():
		value.set(OwnerCheckpointSnapshot.ALIGNMENT[i], data.decode_s64(4 + 8 * i))
	if not value.valid_alignment():
		return null
	value.module_values = {}
	var offset := HEADER_BYTES
	if eligible:
		offset = _read_values(data, value, stream, offset)
		if offset < 0:
			return null
	else:
		value.state = null
	offset = _read_members(data, value, members, offset)
	if (
		offset != data.size()
		or (_validate_members.is_valid() and not _validate_members.call(value))
	):
		return null
	value.wire_size = offset
	return value


func _read_values(
	data: PackedByteArray, value: OwnerCheckpointSnapshot, stream: StreamPeerBuffer, offset: int
) -> int:
	if not value.state:
		value.state = MotorState.new()
	stream.data_array = data
	for wire in _owners:
		var owner := _owners[wire]
		var length := owner.byte_size()
		if length < 1 or length > MAX_PAYLOAD or offset + VALUE_HEADER + length > data.size():
			return -1
		if (
			data[offset] != wire
			or data[offset + 1] != _schema[wire].version
			or data.decode_u16(offset + 2) != length
		):
			return -1
		stream.seek(offset + VALUE_HEADER)
		if not owner.take(stream, value):
			return -1
		offset += VALUE_HEADER + length
	return offset


func _read_members(
	data: PackedByteArray, value: OwnerCheckpointSnapshot, members: int, offset: int
) -> int:
	var previous := Vector2i.ZERO
	value.records = {}
	for index in members:
		if offset + MEMBER_HEADER > data.size():
			return -1
		var key := Vector2i(data.decode_u32(offset), data[offset + 12])
		var lifetime := data.decode_s64(offset + 4)
		var version := data[offset + 13]
		var length := data.decode_u16(offset + 14)
		offset += MEMBER_HEADER
		if key <= previous or not _valid_member(key, lifetime, length):
			return -1
		if version != _schema[key.y].version or offset + length > data.size():
			return -1
		value.records[Vector2i(key.x, _wire_to_member[key.y])] = {
			"life": lifetime, "payload": data.slice(offset, offset + length)
		}
		previous = key
		offset += length
	return offset
