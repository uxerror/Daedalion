@icon("res://addons/cogito/Assets/Graphics/Editor/Icon_CogitoButton.svg")
class_name CogitoButton

extends Node3D

## Authoritative change observed by the bound level's replication endpoint.
signal net_changed(event: StringName)
signal object_state_updated(interaction_text: String)  #used to display correct interaction prompts
signal pressed
signal pressed_ref(button: CogitoButton)  #same as pressed but passes pressed button instance
@warning_ignore("unused_signal")
signal damage_received(damage_value: float)

enum PromptPositionMode {
	ORIGIN,  ## at the objects origin point. Recommended for smaller objects.
	## at the position of an assigned Marker3D node. Will throw an error if no marker is assigned.
	## Recommended for big objects/doors.
	MARKER,
	## at the center of the calculated AABoundingBox. Works well but has a slight performance impact.
	AABB_CENTER,
}

@export var display_name: String

## This sets where interaction prompt gets displayed on the object.
@export var prompt_pos_mode: PromptPositionMode = PromptPositionMode.ORIGIN
@export var prompt_marker: Marker3D

@export_group("Cogito Button Settings")
## Sound that plays when pressed.
@export var press_sound: AudioStream
## Default prompt text when button can be pressed
@export var usable_interaction_text: String = "Press"
## Toggle if button can be interacted with repeatedly or not.
@export var allows_repeated_interaction: bool = true
## Forced time until button can be pressed again
@export var press_cooldown_time: float
## Hint that displays after this has been used.
@export var has_been_used_hint: String
## Prompt text when button has been pressed and can't be used repeatedly.
@export var unusable_interaction_text: String = "Unavailable"
## Check this if player needs to have an item in the inventory to switch.
@export var needs_item_to_operate: bool
## The item that the player needs to have in their inventory.
@export var required_item: InventoryItemPD
## Hint that gets displayed if the switch requires an item that the player currently doesn't have.
@export var item_hint: String

## Nodes that will have their interact function called when this switch is used.
@export var objects_call_interact: Array[NodePath]
@export var objects_call_delay: float = 0

var has_been_used: bool = false
var interaction_text: String
var player_interaction_component: PlayerInteractionComponent
var interaction_nodes: Array[Node]
var cogito_properties: CogitoProperties = null
var currency_check: CurrencyCheck = null
var cooldown: float

var _net_pressed := false


func _ready() -> void:
	self.add_to_group("interactable")
	add_to_group("save_object_state")
	# Grabs all attached interaction components
	interaction_nodes = find_children("", "InteractionComponent", true)
	cooldown = 0  #Enabling button to be pressed right away.
	currency_check = find_child("CurrencyCheck", true, true)
	if currency_check:
		interaction_text = (
			usable_interaction_text
			+ (currency_check.currency_text if currency_check.currency_cost != 0 else "")
		)
	else:
		interaction_text = usable_interaction_text
	if multiplayer.is_server():
		object_state_updated.emit(interaction_text)
	find_cogito_properties()


func find_cogito_properties():
	# Grabs all attached property components
	var property_nodes = find_children("", "CogitoProperties", true)
	if property_nodes:
		cogito_properties = property_nodes[0]


func _physics_process(delta: float) -> void:
	if cooldown > 0:
		cooldown -= delta


func interact(_player_interaction_component: PlayerInteractionComponent):
	if is_inside_tree() and not multiplayer.is_server():
		return
	if cooldown > 0:
		return

	player_interaction_component = _player_interaction_component

	# moved to press(), as currency should only be charged when press is valid
	#if currency_check and currency_check.currency_cost != 0:
	#if not currency_check.check_for_currency(player_interaction_component.get_parent()):
	#player_interaction_component.send_hint(null, currency_check.not_enough_currency_hint)
	#return

	if !allows_repeated_interaction and has_been_used:
		player_interaction_component.send_hint(null, has_been_used_hint)
		return
	if needs_item_to_operate:
		if check_for_item() == true:
			press()
	else:
		press()


func press():
	if is_inside_tree() and not multiplayer.is_server():
		return
	if has_meta(&"cogito_net_world") and get_parent().has_method("net_trade"):
		var actor := player_interaction_component
		if actor and get_parent().net_trade(actor, false).ok:
			net_vended(actor)
		return
	# only run the currency check once the press is validated and triggered
	# otherwise you can charge for a transaction and still not press the button
	if currency_check and currency_check.currency_cost != 0:
		if not currency_check.check_for_currency(player_interaction_component.get_parent()):
			player_interaction_component.send_hint(null, currency_check.not_enough_currency_hint)
			return

	pressed.emit()
	pressed_ref.emit(self)
	CogitoAudio.play_sound_3d_in(self, press_sound, global_position)

	if !allows_repeated_interaction:
		has_been_used = true
		interaction_text = unusable_interaction_text
		object_state_updated.emit(interaction_text)
	else:
		cooldown = press_cooldown_time

	if has_meta(&"cogito_net_world"):
		_net_pressed = true
		net_changed.emit(&"press")
	if !objects_call_interact:
		return
	var instigator := player_interaction_component
	var needs_actor := is_instance_valid(instigator)
	var online := has_meta(&"cogito_net_world")
	var world: Node = get_meta(&"cogito_net_world") if online else null
	for nodepath in objects_call_interact:
		await CogitoLevel.delay(self, objects_call_delay)
		if nodepath != null:
			var object = get_node(nodepath)
			if not online:
				object.interact(player_interaction_component)
			elif is_instance_valid(world) and (not needs_actor or is_instance_valid(instigator)):
				world.activate_link(object, instigator)


# Accepts every form of damage_received: (amount), (amount, source) and (amount, source, hit
# direction, hit position).
func _on_damage_received(
	_damage, source = null, _hit_direction := Vector3.ZERO, _hit_position := Vector3.ZERO
):
	if has_meta(&"cogito_net_world"):
		if multiplayer.is_server() and source is CogitoPlayer:
			interact(source.player_interaction_component)
		return
	if source == self:
		return  # Damage ticks of its own burning don't press it.
	interact(CogitoSceneManager.get_player().player_interaction_component)


func check_for_item() -> bool:
	var inventory = player_interaction_component.get_inventory()
	for slot_data in inventory.inventory_slots:
		if (
			slot_data
			and player_interaction_component.matches_item(slot_data.inventory_item, required_item)
		):
			# Sends a hint with the key item name.
			player_interaction_component.send_hint(null, required_item.name + " used.")
			if slot_data.inventory_item.get("discard_after_use"):
				inventory.remove_item_from_stack(slot_data)
				# inventory.remove_slot_data(slot_data) (removed on 20240913, leaving line just in case there's
				# bugs.
			return true

	if item_hint != "":
		# Sends the key hint with the default hint icon.
		player_interaction_component.send_hint(null, item_hint)
	return false


func set_state():
	if has_been_used:
		interaction_text = unusable_interaction_text
	elif currency_check:
		interaction_text = (
			usable_interaction_text
			+ (currency_check.currency_text if currency_check.currency_cost != 0 else "")
		)
	else:
		interaction_text = usable_interaction_text

	object_state_updated.emit(interaction_text)


func save():
	var state_dict = {
		"node_path": self.get_path(),
		"has_been_used": has_been_used,
		"pos_x": position.x,
		"pos_y": position.y,
		"pos_z": position.z,
		"rot_x": rotation.x,
		"rot_y": rotation.y,
		"rot_z": rotation.z,
	}
	return state_dict


## Record a successful online vendor operation after its wallet and stock commit.
func net_vended(pic: PlayerInteractionComponent) -> void:
	player_interaction_component = pic
	_net_pressed = true
	cooldown = press_cooldown_time
	pressed.emit()
	pressed_ref.emit(self)
	net_changed.emit(&"press")


## Current press and one-use latch for this level instance.
func net_state() -> Dictionary:
	return {"pressed": _net_pressed, "used": has_been_used}


## Update the prompt without invoking the linked objects.
func apply_net_state(state: Dictionary, _silent: bool) -> void:
	_net_pressed = state.pressed
	has_been_used = state.used
	if has_been_used:
		interaction_text = unusable_interaction_text
	for component: InteractionComponent in interaction_nodes:
		component.interaction_text = interaction_text


## Play a press only for live updates.
func present_net_event(_event: StringName) -> void:
	CogitoAudio.play_sound_3d_in(self, press_sound, global_position)
