@icon("res://addons/cogito/Assets/Graphics/Editor/Icon_CogitoObject.svg")
class_name CogitoStaticInteractable

extends Node3D

@warning_ignore("unused_signal")
signal damage_received(damage_value: float)

enum PromptPositionMode {
	ORIGIN,
	MARKER,
	AABB_CENTER,
}

## Name that will displayed when interacting. Leave blank to hide
@export var display_name: String

## This sets where interaction prompt gets displayed on the object. ORIGIN = at the objects origin
## point. Recommended for smaller objects. MARKER = at the position of an assigned Marker3D node.
## Recommended for big objects/doors. AABB_CENTER = at the center of the calculated AABoundingBox.
## Works well but has a slight performance impact.
@export var prompt_pos_mode: PromptPositionMode = PromptPositionMode.ORIGIN
@export var prompt_marker: Marker3D

var interaction_nodes: Array[Node]
var cogito_properties: CogitoProperties = null
var properties: int


func _ready():
	self.add_to_group("interactable")
	find_interaction_nodes()
	find_cogito_properties()


func find_interaction_nodes():
	# Grabs all attached interaction components
	interaction_nodes = find_children("", "InteractionComponent", true)


func find_cogito_properties():
	# Grabs all attached property components
	var property_nodes = find_children("", "CogitoProperties", true)
	if property_nodes:
		cogito_properties = property_nodes[0]


# Future method to set object state when a scene state file is loaded.
func set_state():
	find_cogito_properties()


func _on_body_entered(body: Node) -> void:
	# Using this check to only call interactions on other Cogito Objects. #TODO: could be a better
	# check...
	if body.has_method("save") and cogito_properties:
		cogito_properties.start_reaction_threshold_timer(body)


func _on_body_exited(body: Node) -> void:
	# Using this check to only call interactions on other Cogito Objects. #TODO: could be a better
	# check...
	if body.has_method("save") and cogito_properties:
		cogito_properties.check_for_reaction_timer_interrupt(body)
