@icon("res://addons/cogito/Assets/Graphics/Editor/Icon_CogitoObject.svg")
class_name CogitoKeypad

extends Node3D

## Emitted when the correct code has been entered.
signal correct_code_entered
## Emitted when the object status changes, used for UI prompts.
signal object_state_updated(interaction_text: String)
## Authoritative change observed by the bound level's replication endpoint.
signal net_changed(event: StringName)

enum PromptPositionMode {
	ORIGIN,  ## at the objects origin point. Recommended for smaller objects.
	## at the position of an assigned Marker3D node. Will throw an error if no marker is assigned.
	## Recommended for big objects/doors.
	MARKER,
	## at the center of the calculated AABoundingBox. Works well but has a slight performance impact.
	AABB_CENTER,
}

## Name that will displayed when interacting. Leave blank to hide
@export var display_name: String

## This sets where interaction prompt gets displayed on the object.
@export var prompt_pos_mode: PromptPositionMode = PromptPositionMode.ORIGIN
@export var prompt_marker: Marker3D

@export_group("Keypad Settings")
## The code that needs to be entered to unlock. Needs to be just numbers.
@export var passcode: String
## If on, code will be checked immediately once the right amount of digits is entered. if OFF, the
## player needs to press the E button first.
@export var check_when_entered: bool
## This prompt appears when the keypad is still locked.
@export var interaction_text_when_locked: String = "KEYPAD_enter_code"
## This prompt appears when the keypad has been unlocked.
@export var interaction_text_when_unlocked: String = "KEYPAD_access_granted"

## For UI purposes
@export var wrong_code_color: Color = Color.RED
## For UI purposes
@export var correct_code_color: Color = Color.GREEN
## This sets a slight delay before exiting out of the Keypad UI when entering the correct code.
@export var unlock_wait_time: float = 1.0

## Sound that plays in the UI when unlocked.
@export var correct_code_entered_sound: AudioStream
## Sound that playes when the wrong code is entered.
@export var wrong_code_entered_sound: AudioStream

@export_subgroup("Cogito specific settings")
## Cogito Doors that this Keypad unlocks. Can be left blank if used for other purposes.
@export var doors_to_unlock: Array[CogitoDoor]
## If checked, the Cogito Doors will also trigger to open when unlocked.
@export var open_when_unlocked: bool

## Bound by an online session to route code entry to the authority.
var net_component: InteractionComponent

var interaction_text: String
var is_locked: bool = true  #Used to check if unlocked or not.
var interaction_nodes: Array[Node]
var cogito_properties: CogitoProperties = null
var entered_code: String
var player: PlayerInteractionComponent
var can_interact: bool = true
var is_closed: bool

@onready var keypad_ui: Control = $KeypadUi
@onready var code_display: Label = get_node(
	^"KeypadUi/Bindings/ScrollContainer/VBoxContainer/HBoxContainer/Panel/CodeDisplay"
)
@onready
var grab_focus_button: Control = $"KeypadUi/Bindings/ScrollContainer/VBoxContainer/GridContainer/5"
@onready
var lock_color: Panel = $KeypadUi/Bindings/ScrollContainer/VBoxContainer/HBoxContainer/LockColor


func _ready():
	code_display.text = ""

	add_to_group("interactable")
	add_to_group("save_object_state")
	# Grabs all attached interaction components
	interaction_nodes = find_children("", "InteractionComponent", true)
	keypad_ui.hide()

	if !is_locked:
		interaction_text = interaction_text_when_unlocked
	else:
		interaction_text = interaction_text_when_locked

	if multiplayer.is_server():
		object_state_updated.emit(interaction_text)


func interact(_player: PlayerInteractionComponent):
	player = _player
	open(_player)


func open(_player: PlayerInteractionComponent):
	is_closed = false
	_player.open_interface(close)  #Connecting input action menu to close function.
	keypad_ui.show()
	grab_focus_button.grab_focus()
	InputRouter.push(on_input)
	can_interact = true

	if InputHelper.device_index == -1:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func close(_player: PlayerInteractionComponent):
	is_closed = true
	keypad_ui.hide()
	_player.close_interface(close)
	InputRouter.pop()
	CogitoSceneManager.restore_gameplay_mouse_mode()


func on_input(event: InputEvent) -> void:
	if event.is_action_pressed("menu") or event.is_action_pressed("ui_cancel") and can_interact:
		if is_closed:
			return
		close(player)


func _on_button_received(_passed_string: String):
	if !is_locked:
		CogitoGlobals.debug_log(true, "cogito_keypad.gd", "Already unlocked!")
		return

	match _passed_string:
		"C":
			clear_entered_code()
		"E":
			check_entered_code()
		_:
			append_to_entered_code(_passed_string)


func append_to_entered_code(_code_digit: String):
	if entered_code.length() < passcode.length():
		entered_code = entered_code + _code_digit
		update_code_display()
		if entered_code.length() == passcode.length():
			check_entered_code()
	else:
		CogitoGlobals.debug_log(true, "cogito_keypad.gd", "Maximum code length reached")


func update_code_display():
	code_display.text = entered_code


func check_entered_code():
	if net_component and player and player.network_interactions:
		player.network_interactions.submit_code(net_component, entered_code)
		return
	if entered_code == passcode and is_locked:
		unlock_keypad()
	else:
		CogitoAudio.play_sound(wrong_code_entered_sound)
		lock_color.modulate = wrong_code_color
		await get_tree().create_timer(unlock_wait_time).timeout
		clear_entered_code()


func unlock_keypad():
	if has_meta(&"cogito_net_world"):
		net_unlock(null)
		return
	CogitoAudio.play_sound(correct_code_entered_sound)
	is_locked = false
	lock_color.modulate = correct_code_color
	interaction_text = interaction_text_when_unlocked
	object_state_updated.emit(interaction_text)
	can_interact = false

	await get_tree().create_timer(unlock_wait_time).timeout

	correct_code_entered.emit()  #Emitting signal for potential other connections.

	# Unlocking/opening Cogito Doors
	if doors_to_unlock:
		for door in doors_to_unlock:
			door.unlock_door()
			if open_when_unlocked:
				door.open_door(player)

	if is_closed:
		return
	close(player)


func clear_entered_code():
	entered_code = ""
	code_display.text = ""


func set_state():
	clear_entered_code()
	code_display.text = entered_code

	if is_locked:
		interaction_text = interaction_text_when_locked
		lock_color.modulate = Color.WHITE
	else:
		interaction_text = interaction_text_when_unlocked
		lock_color.modulate = correct_code_color
	object_state_updated.emit(interaction_text)


func save():
	var state_dict = {
		"node_path": self.get_path(),
		"is_locked": is_locked,
		"pos_x": position.x,
		"pos_y": position.y,
		"pos_z": position.z,
		"rot_x": rotation.x,
		"rot_y": rotation.y,
		"rot_z": rotation.z,
		"entered_code": entered_code
	}
	return state_dict


## Private UI entry point on the requesting peer.
func open_net_interface(actor: PlayerInteractionComponent, component: InteractionComponent) -> void:
	net_component = component
	clear_entered_code()
	if not keypad_ui.visible:
		interact(actor)


## Commit a previously validated code on the server, even when there is no local HUD.
func net_unlock(actor: PlayerInteractionComponent) -> void:
	if not multiplayer.is_server() or not is_locked:
		return
	is_locked = false
	can_interact = false
	lock_color.modulate = correct_code_color
	interaction_text = interaction_text_when_unlocked
	object_state_updated.emit(interaction_text)
	net_changed.emit(&"unlock")
	present_net_event(&"unlock")
	correct_code_entered.emit()
	for door in doors_to_unlock:
		door.unlock_door()
		if open_when_unlocked:
			door.open_door(actor)


## World state excludes private typed digits.
func net_state() -> Dictionary:
	return {"locked": is_locked}


## Update lock presentation without replaying unlock or sending gameplay signals.
func apply_net_state(state: Dictionary, _silent: bool) -> void:
	is_locked = state.locked
	interaction_text = interaction_text_when_locked if is_locked else interaction_text_when_unlocked
	lock_color.modulate = Color.WHITE if is_locked else correct_code_color
	for component: InteractionComponent in interaction_nodes:
		component.interaction_text = interaction_text


## Play the keypad beep spatially for a live unlock.
func present_net_event(_event: StringName) -> void:
	CogitoAudio.play_sound_3d_in(self, correct_code_entered_sound, global_position)
