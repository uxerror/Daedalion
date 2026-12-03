class_name HoldInteraction

extends InteractionComponent

@warning_ignore("unused_signal")
signal is_being_held(time_left: float, delta_time: float)

@export var hold_time: float = 3.0

var player_interaction_component

@onready var parent_node = get_parent()  #Grabbing reference to door


# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	if parent_node.has_signal("object_state_updated"):
		parent_node.object_state_updated.connect(_on_object_state_change)


func interact(_player_interaction_component):
	was_interacted_with.emit(interaction_text, input_map_action)
	player_interaction_component = _player_interaction_component

	var hud = _player_interaction_component.get_hud()
	if !hud.is_holding():
		hud.start_hold(self)


func _on_object_state_change(_interaction_text: String):
	interaction_text = _interaction_text


## Runs when the hold is let go before it completes. Nothing for a plain hold.
func perform_quick_action(_player_interaction_component: PlayerInteractionComponent) -> void:
	pass


## Runs when the hold completes.
func perform_hold_action(_player_interaction_component: PlayerInteractionComponent) -> void:
	parent_node.interact(_player_interaction_component)


func get_actions(
	_player_interaction_component: PlayerInteractionComponent
) -> Array[CogitoInteractionAction]:
	return [CogitoInteractionAction.new(interaction_text, self, perform_hold_action, !is_disabled)]
