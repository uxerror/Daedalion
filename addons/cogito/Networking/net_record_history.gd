extends RefCounted
## Private value-state history for the non-avatar members of one owner's replay set.

const CAPACITY := 128

## Each step(payload, command, room_tick) returns the new payload without side effects.
var steps: Dictionary[int, Callable] = {}
var current: Dictionary[Vector2i, Dictionary] = {}
var _posts: Dictionary[Vector2i, Dictionary] = {}


func supports(block: NetOwnerState) -> bool:
	for key in block.records:
		if not steps.has(key.y) or not steps[key.y].is_valid():
			return false
	return true


func restore(block: NetOwnerState) -> void:
	_posts.clear()
	current = block.records.duplicate_deep(Resource.DEEP_DUPLICATE_NONE)
	for key in current:
		_posts[key] = {block.ack: current[key].payload}


func matches(block: NetOwnerState) -> bool:
	if block.records.size() != current.size():
		return false
	for key in block.records:
		if not current.has(key) or current[key].life != block.records[key].life:
			return false
		if _posts[key].get(block.ack) != block.records[key].payload:
			return false
	return true


func advance(command: CogitoPlayerCommand, tick: int) -> void:
	for key in current:
		var payload: PackedByteArray = current[key].payload.duplicate()
		var post: PackedByteArray = steps[key.y].call(payload, command, tick)
		current[key].payload = post
		var history := _posts[key]
		history[command.sequence] = post
		if history.size() > CAPACITY:
			history.erase(history.keys()[0])


func clear() -> void:
	current.clear()
	_posts.clear()
