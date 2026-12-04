@tool
class_name ChartFragment
extends Resource

@export var branch: String
@export var states: PackedStringArray
## Only the module providing the branch's initial state sets this.
@export var initial: String
## Semantic event ID -> [source state, target state] in the same exclusive branch.
@export var transitions: Dictionary[String, PackedStringArray]
