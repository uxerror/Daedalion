class_name ActorCommandSource
extends RefCounted
## A source returns one numbered sample. A live rig can supply its current aim
## and reuse its own command pool. A headless source needs no scene rig.


func sample(actor: Node, sequence: int) -> ActorCommand:
	if actor and actor.has_method(&"neutral_command"):
		return actor.call(&"neutral_command", sequence) as ActorCommand
	var command := ActorCommand.new()
	command.sequence = sequence
	return command
