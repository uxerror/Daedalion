class_name MotorCommandQueue
extends ActorCommandSource

const CAPACITY := 128
var consumed := -1
var received := -1
var _queue: Array[ActorCommand] = []


func push(command: ActorCommand) -> void:
	if command.sequence <= received or _queue.size() >= CAPACITY:
		return
	received = command.sequence
	_queue.append(command)


func sample(_actor: Node, _sequence: int) -> ActorCommand:
	if _queue.is_empty():
		return null
	var command: ActorCommand = _queue.pop_front()
	consumed = command.sequence
	return command
