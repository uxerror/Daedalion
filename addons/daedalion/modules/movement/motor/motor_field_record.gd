class_name MotorFieldRecord
extends CheckpointRecordCodec

var flags: PackedStringArray
var integers: PackedStringArray
var vectors: PackedStringArray
var axes: PackedStringArray
var scalars: PackedStringArray
var timers: PackedStringArray
var tag: StringName
var tag_count := 1


func put(stream: StreamPeerBuffer, block: OwnerCheckpointSnapshot) -> void:
	var s := MotorMotionRecord.state(block)
	if not flags.is_empty() or tag_count > 1:
		var bits := int(s.get(tag)) if tag_count > 1 else 0
		bits <<= flags.size()
		for i in flags.size():
			bits |= int(s.get(flags[i])) << i
		stream.put_u8(bits)
	for key in integers:
		stream.put_u32(s.get(key))
	for key in vectors:
		_put_vector(stream, s.get(key))
	for key in axes:
		var pair: Vector2 = s.get(key)
		stream.put_float(pair.x)
		stream.put_float(pair.y)
	for key in scalars:
		stream.put_double(s.get(key))
	for key in timers:
		stream.put_double(float(s.get(key)) * block.rate)


func decode(stream: StreamPeerBuffer, alignment: OwnerCheckpointSnapshot) -> Variant:
	var part := MotorCheckpointPart.new()
	var fields := part.fields
	if not flags.is_empty() or tag_count > 1:
		var bits := stream.get_u8()
		var tag_value := bits >> flags.size()
		if tag_value >= tag_count:
			return null
		if tag_count > 1:
			fields[tag] = tag_value
		for i in flags.size():
			fields[flags[i]] = bool(bits & (1 << i))
	for key in integers:
		fields[key] = stream.get_u32()
	for key in vectors:
		var vector := _get_vector(stream)
		if not vector.is_finite():
			return null
		fields[key] = vector
	for key in axes:
		var pair := Vector2(stream.get_float(), stream.get_float())
		if not pair.is_finite():
			return null
		fields[key] = pair
	for key in scalars:
		var value := stream.get_double()
		if not is_finite(value):
			return null
		fields[key] = value
	for key in timers:
		var ticks := stream.get_double()
		if not is_finite(ticks) or ticks < 0:
			return null
		fields[key] = ticks / alignment.rate
	return part
