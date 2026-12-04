extends RefCounted
## Private value-state history for the non-avatar members of one owner's replay set.

const ContactSet := preload("net_contact_set.gd")
const Seat := preload("net_seat_motion.gd")
const CAPACITY := 128

## Each step(payload, command, room_tick) returns the new payload without side effects.
var steps: Dictionary[int, Callable] = {}
var current: Dictionary[Vector2i, Dictionary] = {}
var _posts: Dictionary[Vector2i, Dictionary] = {}


func supports(block: OwnerCheckpointSnapshot) -> bool:
	for key in block.records:
		if (
			key.y
			in [
				ContactSet.WIRE,
				ContactSet.Grip.WIRE,
				DemoCheckpointRecords.Profile.IMPULSE,
				DemoCheckpointRecords.Profile.DISPLACEMENT.y
			]
		):
			continue
		if not steps.has(key.y) or not steps[key.y].is_valid():
			return false
	return true


func restore(block: OwnerCheckpointSnapshot) -> void:
	_posts.clear()
	current = block.records.duplicate_deep(Resource.DEEP_DUPLICATE_NONE)
	for key: Vector2i in current.keys():
		if key.y in [ContactSet.WIRE, ContactSet.Grip.WIRE]:
			current.erase(key)
		else:
			_posts[key] = {block.ack: current[key].payload}


func post_at(key: Vector2i, sequence: int) -> PackedByteArray:
	return _posts.get(key, {}).get(sequence, PackedByteArray())


func matches(block: OwnerCheckpointSnapshot) -> bool:
	var count := 0
	for key in block.records:
		if key.y in [ContactSet.WIRE, ContactSet.Grip.WIRE]:
			continue
		count += 1
		if not current.has(key) or current[key].life != block.records[key].life:
			return false
		var post: Variant = _posts[key].get(block.ack)
		if key == Seat.KEY and post != null:
			var seat := Seat.new()
			seat.read(post)
			if not seat.matches(block.records[key].payload):
				return false
		elif post != block.records[key].payload:
			return false
	return count == current.size()


func advance(command: ActorCommand, tick: int) -> void:
	for key in current:
		var payload: PackedByteArray = current[key].payload.duplicate()
		var post := payload
		if (
			key.y
			not in [
				DemoCheckpointRecords.Profile.IMPULSE, DemoCheckpointRecords.Profile.DISPLACEMENT.y
			]
		):
			post = steps[key.y].call(payload, command, tick)
		current[key].payload = post
		var history := _posts[key]
		history[command.sequence] = post
		if history.size() > CAPACITY:
			history.erase(history.keys()[0])


func clear() -> void:
	current.clear()
	_posts.clear()
