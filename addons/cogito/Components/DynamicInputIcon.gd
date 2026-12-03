class_name DynamicInputIcon

extends Sprite2D

enum InputIconType {
	DYNAMIC,
	DYNAMIC_GAMEPAD,
	KBM,
	XBOX,
	PS5,
	SWITCH,
}

## Name of action as called in the Input Map
const KEYCODE_FRAMES := {
	null: 0,
	"Mouse Left": 108,
	"Mouse Right": 109,
	"Mouse Middle": 110,
	"Mouse Wheel Up": 113,
	"Mouse Wheel Down": 114,
	"0": 1,
	"1": 2,
	"2": 3,
	"3": 4,
	"4": 5,
	"5": 6,
	"6": 7,
	"7": 8,
	"8": 9,
	"9": 10,
	"A": 12,
	"B": 13,
	"C": 14,
	"D": 15,
	"E": 16,
	"F": 17,
	"G": 18,
	"H": 19,
	"I": 20,
	"J": 21,
	"K": 22,
	"L": 23,
	"M": 24,
	"N": 25,
	"O": 26,
	"P": 27,
	"Q": 28,
	"R": 29,
	"S": 30,
	"T": 31,
	"U": 32,
	"V": 33,
	"W": 34,
	"X": 35,
	"Y": 36,
	"Z": 37,
	"~": 38,
	"'": 39,
	"<": 40,
	">": 41,
	"[": 42,
	"]": 43,
	".": 44,
	":": 45,
	",": 46,
	";": 47,
	"=": 48,
	"+": 49,
	"-": 50,
	"^": 51,
	'"': 52,
	"?": 53,
	"!": 54,
	"*": 55,
	"/": 56,
	"\\": 57,
	"Escape": 60,
	"Ctrl": 61,
	"Alt": 62,
	"Space": 63,
	"Tab": 64,
	"Enter": 65,
	"Shift": 66,
}

@export var action_name: String
## Spritesheet of gamepad icons, this is currently applied to all gamepads (no matter if PS, Xbox,
## Switch, generic)
@export var gamepad_icons: Texture2D
## Spritesheet of keyboard icons
@export var keyboard_icons: Texture2D
## Spritesheet for Xbox gamepad icons
@export var xbox_icons: Texture2D
## Spritesheet for Playstation gamepad icons
@export var playstation_icons: Texture2D
## Spritesheet for Steam Deck gamepad icons
@export var steam_deck_icons: Texture2D
## Spritesheet for Nintendo Switch gamepad icons
@export var switch_icons: Texture2D

@export var input_icon_type: InputIconType

var device
var device_index


func _ready():
	InputHelper.device_changed.connect(update_device)
	update_device(InputHelper.device, InputHelper.device_index)

	InputHelper.keyboard_input_changed.connect(check_for_input_change)
	InputHelper.joypad_input_changed.connect(check_for_input_change)


func update_device(_device, _device_index):
	device = _device
	device_index = _device_index
	# Rudimentary Steam Deck detection, treating it as an Xbox Controller
	if _is_steam_deck():
		device = "steam_deck"

	# Calling this deferred as there's been Input Icons that exist before the cfg is loaded.
	update_input_icon.call_deferred()


func update_input_icon():
	CogitoGlobals.debug_log(
		true, "DynamicInputIcon.gd", "update_input_icon() called. current device = " + str(device)
	)
	match input_icon_type:
		InputIconType.DYNAMIC:
			update_input_icon_dynamic()
		InputIconType.DYNAMIC_GAMEPAD:
			update_gamepad_icon()
		InputIconType.KBM:
			update_icon_kbm()
		InputIconType.XBOX:
			update_gamepad_icon(xbox_icons)
		InputIconType.PS5:
			update_gamepad_icon(playstation_icons)
		InputIconType.SWITCH:
			update_gamepad_icon(switch_icons)


func check_for_input_change(_action, _input):
	if _action == action_name:
		update_input_icon()


func update_input_icon_dynamic():
	match device:
		"steam_deck":
			update_gamepad_icon(steam_deck_icons)
		InputHelper.DEVICE_KEYBOARD:
			update_icon_kbm()
		InputHelper.DEVICE_XBOX_CONTROLLER:
			update_gamepad_icon(xbox_icons)
		InputHelper.DEVICE_PLAYSTATION_CONTROLLER:
			update_gamepad_icon(playstation_icons)
		InputHelper.DEVICE_SWITCH_CONTROLLER:
			update_gamepad_icon(switch_icons)
		"generic":
			update_gamepad_icon(xbox_icons)


func update_gamepad_icon(icon_textures: Texture2D = gamepad_icons):
	hframes = 12
	vframes = 12
	set_texture(icon_textures)

	var joypad_input = InputHelper.get_joypad_input_for_action(action_name)
	if joypad_input is InputEventJoypadButton:
		frame = joypad_input.button_index
	elif joypad_input is InputEventJoypadMotion:
		frame = gamepad_motion_to_frame_index(joypad_input)
	else:
		CogitoGlobals.debug_log(
			true,
			"DynamicInputIcon.gd",
			"Action " + action_name + ": No gamepad input map assigned."
		)
		frame = 140
		return


func update_icon_kbm():  # Sets the bound action to keyboard and mouse icon
	set_texture(keyboard_icons)

	var keyboard_input = InputHelper.get_keyboard_input_for_action(action_name)
	if keyboard_input is InputEventKey:
		var keycode: int = maxi(keyboard_input.physical_keycode, keyboard_input.keycode)
		if keycode_to_frame_index(OS.get_keycode_string(keycode)) == -1:
			return
		frame = keycode_to_frame_index(OS.get_keycode_string(keycode))
	elif keyboard_input is InputEventMouseButton:
		if keyboard_input.get_button_index() == MOUSE_BUTTON_RIGHT:
			frame = keycode_to_frame_index("Mouse Right")
		if keyboard_input.get_button_index() == MOUSE_BUTTON_LEFT:
			frame = keycode_to_frame_index("Mouse Left")
		if keyboard_input.get_button_index() == MOUSE_BUTTON_MIDDLE:
			frame = keycode_to_frame_index("Mouse Middle")
		if keyboard_input.get_button_index() == MOUSE_BUTTON_WHEEL_UP:
			frame = keycode_to_frame_index("Mouse Wheel Up")
		if keyboard_input.get_button_index() == MOUSE_BUTTON_WHEEL_DOWN:
			frame = keycode_to_frame_index("Mouse Wheel Down")

	else:
		CogitoGlobals.debug_log(
			true,
			"DynamicInputIcon.gd",
			"Action " + action_name + ": No primary keyboard/mouse input map assigned."
		)
		frame = 0
		return


func _is_steam_deck() -> bool:
	if RenderingServer.get_rendering_device() == null:
		print("DynamicInputIcon: ISSUE: No rendering device detected.")
		return false
	if (
		RenderingServer.get_rendering_device().get_device_name().contains("RADV VANGOGH")
		or OS.get_processor_name().contains("AMD CUSTOM APU 0405")
	):
		return true
	return false


func gamepad_motion_to_frame_index(joypad_input_motion: InputEventJoypadMotion):
	var frame_index: int
	match joypad_input_motion.axis:
		0:  # LEFT STICK H AXIS
			frame_index = 38 if joypad_input_motion.axis_value > 0 else 37
		1:  # LEFT STICK V AXIS
			frame_index = 39 if joypad_input_motion.axis_value < 0 else 40
		2:  # RIGHT STICK H AXIS
			frame_index = 49 if joypad_input_motion.axis_value > 0 else 50
		3:  # RIGHT STICK V AXIS
			frame_index = 51 if joypad_input_motion.axis_value < 0 else 52
		5:  # RIGHT TRIGGER
			frame_index = 34
		4:  # LEFT TRIGGER
			frame_index = 35
		null:
			frame_index = 10
		_:
			frame_index = -1
	return frame_index


func keycode_to_frame_index(key_code_string: String) -> int:
	return KEYCODE_FRAMES.get(key_code_string, -1)
