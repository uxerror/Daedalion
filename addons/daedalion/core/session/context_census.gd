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
	# Attribute subscriptions to the receiver. Framework lifecycle callbacks target
	# ContextAssembly outside this subtree, including when the emitter is root.
	for link in root.get_incoming_connections():
		var receiver: Callable = link.callable
		# Native method-pointer connections (e.g. BoxMesh.changed -> MeshInstance3D)
		# have a qualified C++ method name. They are engine bookkeeping.
		if not receiver.is_custom() or not "::" in String(receiver.get_method()):
			subscriptions += 1
	if root is Timer:
		timers += 1
	for child in root.get_children(true):
		inspect_node(child)
