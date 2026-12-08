class_name OwnerCheckpointCodec
extends RefCounted
## Record owners are resolved once per session. A reader only reuses unpublished storage.

const VERSION := 8
const HEADER_BYTES := 94
const MAX_RECORDS := 16
const MAX_PAYLOAD := 4096
const MEMBER_HEADER := 16
const VALUE_HEADER := 3

var _bound := false
var _schema: Dictionary[int, Dictionary]
var _by_id: Dictionary[StringName, CheckpointRecordCodec]
var _owners: Dictionary[int, CheckpointRecordCodec]
var _members: Dictionary[int, CheckpointRecordCodec]
var _member_to_wire: Dictionary[int, int]
var _wire_to_member: Dictionary[int, int]
var _local_ids: Dictionary[StringName, int]


func _init(profile: ResolvedProfile, member_ids := {}, archetype := "") -> void:
	var fragments: PackedStringArray = profile.modules
	if not archetype.is_empty():
		if not profile.archetype_plans.has(archetype):
			return
		fragments = profile.archetype_plans[archetype].fragments
	var wires := profile.checkpoint_schema.keys()
	wires.sort()
	for wire: int in wires:
		var row := profile.checkpoint_schema[wire]
		if row.module not in fragments:
			continue
		_schema[wire] = row.duplicate()
		var script := load(row.codec) as Script
		if not script or not script.can_instantiate():
			return
		var owner := script.new() as CheckpointRecordCodec
		if not owner:
			return
		owner.bind_settings(profile.actor_settings(row.module, archetype))
		if row.kind == "value":
			_owners[wire] = owner
			_by_id[row.id] = owner
		else:
			var local_id: int = member_ids.get(row.id, wire)
			if local_id < 1 or _member_to_wire.has(local_id):
				return
			_members[wire] = owner
			_local_ids[row.id] = local_id
			_member_to_wire[local_id] = wire
			_wire_to_member[wire] = local_id
	_bound = true


func reader() -> OwnerCheckpointReader:
	return OwnerCheckpointReader.new(self)


func encode(block: OwnerCheckpointSnapshot, stream: StreamPeerBuffer = null) -> PackedByteArray:
	if not _bound or block.records.size() + int(not block.module_values.is_empty()) > MAX_RECORDS:
		return PackedByteArray()
	var rows := {}
	for local in block.records:
		var key := Vector2i(local.x, _member_to_wire.get(local.y, 0))
		rows[key] = block.records[local]
	var keys := rows.keys()
	keys.sort()
	var count := _owners.size() if not block.module_values.is_empty() else 0
	if count > MAX_RECORDS or (not block.module_values.is_empty() and not count):
		return PackedByteArray()
	for key: Vector2i in keys:
		var row: Dictionary = rows[key]
		if not _valid_member(key, row.life, row.payload.size()):
			return PackedByteArray()
	if not stream:
		stream = StreamPeerBuffer.new()
	stream.seek(0)
	stream.put_u8(VERSION)
	stream.put_u8(
		(
			int(block.disposition)
			| (128 if not block.module_values.is_empty() else int(block.dynamic_support) << 2)
		)
	)
	stream.put_u16(block.rate)
	for field: String in OwnerCheckpointSnapshot.ALIGNMENT:
		stream.put_64(block.get(field))
	stream.put_64(block.epoch)
	stream.put_64(block.set_generation)
	stream.put_64(block.watermark)
	stream.put_u8(count)
	stream.put_u8(keys.size())
	if count > 0 and not put_values(block, stream):
		return PackedByteArray()
	for key: Vector2i in keys:
		var row: Dictionary = rows[key]
		stream.put_u32(key.x)
		stream.put_64(row.life)
		stream.put_u8(key.y)
		stream.put_u8(_schema[key.y].version)
		stream.put_u16(row.payload.size())
		stream.put_data(row.payload)
	stream.resize(stream.get_position())
	return stream.data_array


## The same canonical bytes serve as the retained post for owner comparisons.
func put_values(block: OwnerCheckpointSnapshot, stream: StreamPeerBuffer) -> bool:
	if not _bound:
		return false
	for wire in _owners:
		var declaration := _schema[wire]
		var version: int = declaration.version
		stream.put_u8(wire)
		var header := stream.get_position()
		stream.put_u16(0)
		if version >= 16:
			stream.put_u8(version)
		var start := stream.get_position()
		_owners[wire].put(stream, block)
		var end := stream.get_position()
		var length := end - start
		if length < int(declaration.min_bytes) or length > int(declaration.max_bytes):
			return false
		stream.seek(header)
		stream.put_u16((mini(version - 1, 15) << 12) | (length - 1))
		stream.seek(end)
	return true


func _valid_member(key: Vector2i, life: int, length: int) -> bool:
	return (
		key.x > 0
		and _wire_to_member.has(key.y)
		and life > 0
		and length >= int(_schema[key.y].min_bytes)
		and length <= int(_schema[key.y].max_bytes)
	)


func decode(data: PackedByteArray) -> OwnerCheckpointSnapshot:
	return read_stream(data, StreamPeerBuffer.new())


func read_stream(data: PackedByteArray, stream: StreamPeerBuffer) -> OwnerCheckpointSnapshot:
	var value := OwnerCheckpointSnapshot.new()
	if (
		not _bound
		or data.size() > HEADER_BYTES + 2 * MAX_RECORDS * (MEMBER_HEADER + MAX_PAYLOAD)
		or data.size() < HEADER_BYTES
		or data[0] != VERSION
		or (data[1] & 0x78) != 0
	):
		return null
	var eligible := (data[1] & 128) != 0
	var count := data[92]
	var members := data[93]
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
	offset = _read_members(data, value, members, offset, stream)
	if offset != data.size() or not _valid_set(value):
		return null
	value.wire_size = offset
	return value


func _valid_set(value: OwnerCheckpointSnapshot) -> bool:
	var view := CheckpointSetView.new(value, _local_ids, _by_id)
	for owner: CheckpointRecordCodec in _members.values():
		if not owner.validate_set(view):
			return false
	for owner: CheckpointRecordCodec in _owners.values():
		if not owner.validate_set(view):
			return false
	return true


func _read_values(
	data: PackedByteArray, value: OwnerCheckpointSnapshot, stream: StreamPeerBuffer, offset: int
) -> int:
	for wire in _owners:
		var declaration := _schema[wire]
		if offset + VALUE_HEADER > data.size() or data[offset] != wire:
			return -1
		var word := data.decode_u16(offset + 1)
		var length := (word & 0x0fff) + 1
		var version := (word >> 12) + 1
		offset += VALUE_HEADER
		if version == 16:
			if offset >= data.size() or data[offset] < 16:
				return -1
			version = data[offset]
			offset += 1
		if (
			version != declaration.version
			or length < int(declaration.min_bytes)
			or length > int(declaration.max_bytes)
			or offset + length > data.size()
		):
			return -1
		stream.data_array = data.slice(offset, offset + length)
		stream.seek(0)
		var parsed := _owners[wire].decode(stream, value) as RefCounted
		if not parsed or stream.get_position() != length:
			return -1
		value.module_values[_schema[wire].id] = parsed
		offset += length
	return offset


func _read_members(
	data: PackedByteArray,
	value: OwnerCheckpointSnapshot,
	members: int,
	offset: int,
	stream: StreamPeerBuffer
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
		stream.data_array = data.slice(offset, offset + length)
		stream.seek(0)
		var parsed: Variant = _members[key.y].decode(stream, value)
		if parsed == null or stream.get_position() != length:
			return -1
		value.records[Vector2i(key.x, _wire_to_member[key.y])] = {
			"life": lifetime, "payload": parsed
		}
		previous = key
		offset += length
	return offset
