class_name MotorTrajectorySource
extends ActorCommandSource
var jump: int


func sample(_actor: Node, at: int) -> ActorCommand:
	var command := ActorCommand.new()
	command.sequence = at
	command.move = Vector2.UP
	if at == 12:
		command.add_edge(jump)
		command.add_edge(jump, false)
	return command
