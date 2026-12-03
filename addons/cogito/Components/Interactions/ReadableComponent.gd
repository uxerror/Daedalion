class_name ReadableComponent

extends InteractionComponent

signal has_been_read

@export_group("Readable Settings")
@export var interact_sound: AudioStream
@export var readable_title: String
@export_multiline var readable_content: String
@export var rich_text: bool

var player: PlayerInteractionComponent

@onready var label_title: Label = $ReadableUi/Bindings/ScrollContainer/VBoxContainer/ReadableTitle
@onready var label_content: RichTextLabel = get_node(
	^"ReadableUi/Bindings/ScrollContainer/VBoxContainer/ReadableContent"
)
@onready var readable_ui: Control = $ReadableUi


func _ready():
	readable_ui.hide()
	label_title.text = readable_title
	if rich_text:
		label_content.bbcode_enabled = true
		label_content.bbcode_text = readable_content
	else:
		label_content.text = readable_content


func on_input(event: InputEvent) -> void:
	if event.is_action_pressed("interact") or event.is_action_pressed("ui_cancel"):
		close(player)


func interact(_player_interaction_component: PlayerInteractionComponent):
	CogitoAudio.play_sound_3d_in(self, interact_sound, self.global_position)

	if readable_ui.visible:
		close(_player_interaction_component)
	else:
		open(_player_interaction_component)


## Open the accepted reader's copy without emitting the world gameplay signal.
func open_net_interface(actor: PlayerInteractionComponent) -> void:
	if not readable_ui.visible:
		CogitoAudio.play_sound_3d_in(self, interact_sound, global_position)
		open(actor, false)


func open(_player: PlayerInteractionComponent, notify: bool = true):
	player = _player
	InputRouter.push(on_input)
	player.open_interface(close)  #Connecting input action menu to close function.
	readable_ui.show()
	if notify:
		has_been_read.emit()

	if InputHelper.device_index == -1:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func close(_player: PlayerInteractionComponent):
	readable_ui.hide()
	_player.close_interface(close)
	InputRouter.pop()
	CogitoSceneManager.restore_gameplay_mouse_mode()
