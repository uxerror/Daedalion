class_name ActorCommandChannel
extends RefCounted
## Four length-prefixed MP1a commands, oldest first. No actor ID or position on this channel.

const Intent := preload("net_grip_intent.gd")
const REDUNDANCY := 4
const MAX_EDGES := 32
const GENERATION_BYTES := 4
const VIEW_BYTES := 8
const MAX_FRAME := (
	ActorCommand.HEADER_SIZE + MAX_EDGES + GENERATION_BYTES + Intent.BYTES + VIEW_BYTES
)
# Protocol 29 reserves these button positions for the admitted movement and wield channels.
const GRIP_MOUSE_LOOK := 1 << 24
const FIRE_INTENT := 1 << 29
const WIELD_MASK := 0x3c00
const WIRE_MASK := 0xff | WIELD_MASK

var _history: Array[PackedByteArray] = []


## Discard pre-teleport or previous-incarnation commands before changing revision.
func clear() -> void:
	_history.clear()


## Remembers this tick even when the caller drops the resulting datagram.
func packet(command: ActorCommand) -> PackedByteArray:
	var frame: PackedByteArray = (
		_history.pop_front() if _history.size() == REDUNDANCY else PackedByteArray()
	)
	_encode_frame(command, frame)
	_history.append(frame)
	var data := PackedByteArray()
	for item in _history:
		data.append(item.size())
		data.append_array(item)
	return data


## Freeze a private movement command with precisely the same wire representation.
static func freeze(
	command: ActorCommand, target: ActorCommand = null, frame := PackedByteArray()
) -> ActorCommand:
	_encode_frame(command, frame)
	if not target:
		target = ActorCommand.new()
	if not _read_frame(frame, 0, frame.size(), target):
		return null
	target.sequence = command.sequence
	return target


static func _encode_frame(command: ActorCommand, frame: PackedByteArray) -> void:
	var count := 0
	for edge in command.edges:
		if WIRE_MASK & (1 << (edge & ~ActorCommand.RELEASE)):
			count += 1
			if count == MAX_EDGES:
				break
	var intent: Intent = command.get_meta(Intent.META) if command.has_meta(Intent.META) else null
	var trailer := Intent.BYTES if intent else 0
	if command.fire_intent:
		trailer += VIEW_BYTES
	frame.resize(ActorCommand.HEADER_SIZE + count + GENERATION_BYTES + trailer)
	frame.encode_u32(0, command.sequence)
	frame.encode_float(4, command.move.x)
	frame.encode_float(8, command.move.y)
	frame.encode_float(12, wrapf(command.yaw, -PI, PI))
	frame.encode_float(16, command.pitch)
	frame.encode_float(20, command.neck_yaw)
	var flags := ActorCommand.TOGGLE_CROUCH | ActorCommand.SUPPRESSED
	var buttons := command.held & (WIRE_MASK | flags)
	if command.has_control and command.grip_mouse_look:
		buttons |= GRIP_MOUSE_LOOK
	if intent:
		buttons |= Intent.FLAG
	if command.fire_intent:
		buttons |= FIRE_INTENT
	if command.toggle_crouch:
		buttons |= ActorCommand.TOGGLE_CROUCH
	if not command.has_control:
		buttons |= ActorCommand.SUPPRESSED
	frame.encode_u32(24, buttons)
	var pos := ActorCommand.HEADER_SIZE
	for edge in command.edges:
		if WIRE_MASK & (1 << (edge & ~ActorCommand.RELEASE)):
			frame[pos] = edge
			pos += 1
			if pos == frame.size() - GENERATION_BYTES - trailer:
				break
	frame.encode_u32(pos, command.wield_generation)
	if intent:
		intent.write(frame, pos + GENERATION_BYTES)
	if command.fire_intent:
		frame.encode_double(frame.size() - VIEW_BYTES, command.fire_view_tick)


## Rejects malformed packets atomically and limits wire input to movement and wield actions.
static func decode(data: PackedByteArray, driving := false) -> Array[ActorCommand]:
	var result: Array[ActorCommand] = []
	if not decode_into(data, driving, result, []):
		result.clear()
	return result


## The receiver publishes the scratch array only after the entire datagram validates.
static func decode_into(
	data: PackedByteArray, driving: bool, result: Array[ActorCommand], pool: Array[ActorCommand]
) -> bool:
	result.clear()
	if data.size() > REDUNDANCY * (MAX_FRAME + 1):
		return false
	var offset := 0
	while offset < data.size():
		var size := int(data[offset])
		offset += 1
		if size < ActorCommand.HEADER_SIZE + GENERATION_BYTES or size > MAX_FRAME:
			return false
		if offset + size > data.size() or result.size() == REDUNDANCY:
			return false
		if driving:
			var axes := Vector2(data.decode_float(offset + 4), data.decode_float(offset + 8))
			if not axes.is_finite() or axes.length_squared() > 1.00001:
				return false
		var command := _available_command(pool)
		if not _read_frame(data, offset, size, command):
			return false
		result.append(command)
		offset += size
	return true


static func _available_command(pool: Array[ActorCommand]) -> ActorCommand:
	for candidate in pool:
		# Queued, consumed or externally retained commands have an additional reference.
		if candidate.get_reference_count() == 2:
			return candidate
	return ActorCommand.new()


static func _read_frame(data: PackedByteArray, pos: int, size: int, command: ActorCommand) -> bool:
	var axes := Vector2(data.decode_float(pos + 4), data.decode_float(pos + 8))
	var angles := Vector3(
		data.decode_float(pos + 12), data.decode_float(pos + 16), data.decode_float(pos + 20)
	)
	if not axes.is_finite() or not angles.is_finite():
		return false
	var buttons := data.decode_u32(pos + 24)
	command.has_control = (buttons & ActorCommand.SUPPRESSED) == 0
	command.toggle_crouch = (buttons & ActorCommand.TOGGLE_CROUCH) != 0
	command.grip_mouse_look = command.has_control and (buttons & GRIP_MOUSE_LOOK) != 0
	command.fire_intent = (buttons & FIRE_INTENT) != 0
	command.held = (
		buttons
		& ~(Intent.FLAG | FIRE_INTENT | ActorCommand.SUPPRESSED | ActorCommand.TOGGLE_CROUCH)
	)
	Intent.clear(command)
	var end := pos + size - GENERATION_BYTES
	command.fire_view_tick = -1.0
	if command.fire_intent:
		end -= VIEW_BYTES
		if not command.has_control or end < pos + ActorCommand.HEADER_SIZE:
			return false
		command.fire_view_tick = data.decode_double(end + GENERATION_BYTES)
		if not is_finite(command.fire_view_tick) or command.fire_view_tick < -1:
			return false
	if buttons & Intent.FLAG:
		end -= Intent.BYTES
		if not command.has_control or end < pos + ActorCommand.HEADER_SIZE:
			return false
		var intent: Intent = Intent.read(data, end + GENERATION_BYTES)
		if not intent:
			return false
		intent.apply_to(command)
	if end - pos - ActorCommand.HEADER_SIZE > MAX_EDGES:
		return false
	if not command.has_control and (command.held or axes or end != pos + ActorCommand.HEADER_SIZE):
		return false
	if command.held & ~LegacyActorInput.layout().action_mask:
		return false
	command.edges = PackedByteArray()
	for i in range(pos + ActorCommand.HEADER_SIZE, end):
		var action := data[i] & ~ActorCommand.RELEASE
		if not LegacyActorInput.layout().input_by_wire.has(action):
			return false
		if WIRE_MASK & (1 << action):
			command.edges.append(data[i])
	command.sequence = data.decode_u32(pos)
	command.move = axes
	command.yaw = angles.x
	command.pitch = angles.y
	command.neck_yaw = angles.z
	command.wield_generation = data.decode_u32(end)
	if _invalid_wield_aim(command):
		return false
	command.yaw = wrapf(command.yaw, -PI, PI)
	command.pitch = clampf(command.pitch, -PI / 2, PI / 2)
	command.neck_yaw = clampf(command.neck_yaw, -PI, PI)
	command.held &= WIRE_MASK
	return true


static func _invalid_wield_aim(command: ActorCommand) -> bool:
	# Allow for the nearest float32 representation of pi at the wire boundary.
	if absf(command.yaw) <= PI + 1e-6 and absf(command.pitch) <= PI / 2 + 1e-6:
		if absf(command.neck_yaw) <= PI + 1e-6:
			return false
	if command.held & WIELD_MASK:
		return true
	for edge in command.edges:
		if WIELD_MASK & (1 << (edge & ~ActorCommand.RELEASE)):
			return true
	return false
