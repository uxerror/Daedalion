class_name ContextCensus
extends RefCounted
## On-demand measurement of live factory instances in a context and its children.

var services := 0
var fragments := 0
var subscriptions := 0
var timers := 0
var handlers: Dictionary[String, int]


func _init() -> void:
	for phase: String in ProfileSchedule.PHASES:
		handlers[phase] = 0


func include(other: ContextCensus) -> void:
	services += other.services
	fragments += other.fragments
	subscriptions += other.subscriptions
	timers += other.timers
	for phase in handlers:
		handlers[phase] += other.handlers[phase]


func inspect_node(root: Node) -> void:
	subscriptions += root.get_incoming_connections().size()
	if root is Timer:
		timers += 1
	for child in root.get_children(true):
		inspect_node(child)
