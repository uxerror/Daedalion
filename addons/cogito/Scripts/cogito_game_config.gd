extends Node

signal options_have_changed
signal options_loaded(skip_applying: bool)
signal windowed_resolution_has_changed
signal options_saved

const WINDOW_OPERATIONS_DELAY = 0.25
const MAX_GUI_SCALE_RATIO = 0.75

const SERIALIZED_DEFAULT_INPUTS: String = (
	'{"action_primary":{"joypad":["5|0.345098"],"keyboard":[],"mouse":[1]},"action_secondary":'
	+ '{"joypad":["4|0.223529"],"keyboard":[],"mouse":[2]},"back":{"joypad":["1|0.207062"],'
	+ '"keyboard":["S"],"mouse":[]},"crouch":{"joypad":[1],"keyboard":["C"],"mouse":[]},"forward":'
	+ '{"joypad":["1|-0.225074"],"keyboard":["W"],"mouse":[]},"free_look":{"joypad":[],"keyboard":'
	+ '["CapsLock"],"mouse":[]},"interact":{"joypad":[2],"keyboard":["F"],"mouse":[]},"interact2":'
	+ '{"joypad":[3],"keyboard":["E"],"mouse":[]},"inventory":{"joypad":[4],"keyboard":["Tab"],'
	+ '"mouse":[]},"inventory_drop_item":{"joypad":[3],"keyboard":["G"],"mouse":[]},'
	+ '"inventory_move_item":{"joypad":[0],"keyboard":[],"mouse":[1]},"inventory_use_item":'
	+ '{"joypad":[1],"keyboard":[],"mouse":[2]},"jump":{"joypad":[0],"keyboard":["Space"],"mouse":'
	+ '[]},"left":{"joypad":["0|-0.172882"],"keyboard":["A"],"mouse":[]},"menu":{"joypad":[6],'
	+ '"keyboard":["Escape"],"mouse":[]},"quickslot_1":{"joypad":[13],"keyboard":["1"],"mouse":[]},'
	+ '"quickslot_2":{"joypad":[11],"keyboard":["2"],"mouse":[]},"quickslot_3":{"joypad":[14],'
	+ '"keyboard":["3"],"mouse":[]},"quickslot_4":{"joypad":[12],"keyboard":["4"],"mouse":[]},'
	+ '"quickslot_wheel":{"joypad":[9],"keyboard":["X"],"mouse":[]},"change_ammo_type":{"joypad":'
	+ '[15],"keyboard":["T"],"mouse":[]},"reload":{"joypad":[2],"keyboard":["R"],"mouse":[]},'
	+ '"right":{"joypad":["0|0.136204"],"keyboard":["D"],"mouse":[]},"sprint":{"joypad":[7],'
	+ '"keyboard":["Shift"],"mouse":[]},"ui_accept":{"joypad":[0],"keyboard":["Enter","Kp Enter",'
	+ '"Space"],"mouse":[]},"ui_cancel":{"joypad":[1],"keyboard":["Escape"],"mouse":[]},"ui_copy":'
	+ '{"joypad":[],"keyboard":["C|ctrl","Insert|ctrl"],"mouse":[]},"ui_cut":{"joypad":[],'
	+ '"keyboard":["X|ctrl","Delete|shift"],"mouse":[]},"ui_down":{"joypad":[12,"1|1.000000"],'
	+ '"keyboard":["Down"],"mouse":[]},"ui_end":{"joypad":[],"keyboard":["End"],"mouse":[]},'
	+ '"ui_filedialog_refresh":{"joypad":[],"keyboard":["F5"],"mouse":[]},'
	+ '"ui_filedialog_show_hidden":{"joypad":[],"keyboard":["H"],"mouse":[]},'
	+ '"ui_filedialog_up_one_level":{"joypad":[],"keyboard":["Backspace"],"mouse":[]},'
	+ '"ui_focus_next":{"joypad":[],"keyboard":["Tab"],"mouse":[]},"ui_focus_prev":{"joypad":[],'
	+ '"keyboard":["Tab|shift"],"mouse":[]},"ui_graph_delete":{"joypad":[],"keyboard":["Delete"],'
	+ '"mouse":[]},"ui_graph_duplicate":{"joypad":[],"keyboard":["D|ctrl"],"mouse":[]},"ui_home":'
	+ '{"joypad":[],"keyboard":["Home"],"mouse":[]},"ui_left":{"joypad":[13,"0|-1.000000"],'
	+ '"keyboard":["Left"],"mouse":[]},"ui_menu":{"joypad":[],"keyboard":["Menu"],"mouse":[]},'
	+ '"ui_next_tab":{"joypad":[10],"keyboard":["E"],"mouse":[]},"ui_page_down":{"joypad":[],'
	+ '"keyboard":["PageDown"],"mouse":[]},"ui_page_up":{"joypad":[],"keyboard":["PageUp"],"mouse":'
	+ '[]},"ui_paste":{"joypad":[],"keyboard":["V|ctrl","Insert|shift"],"mouse":[]},"ui_prev_tab":'
	+ '{"joypad":[9],"keyboard":["Q"],"mouse":[]},"ui_redo":{"joypad":[],"keyboard":["Z|shift,ctrl",'
	+ '"Y|ctrl"],"mouse":[]},"ui_right":{"joypad":[14,"0|1.000000"],"keyboard":["Right"],"mouse":'
	+ '[]},"ui_select":{"joypad":[3],"keyboard":["Space"],"mouse":[]},"ui_swap_input_direction":'
	+ '{"joypad":[],"keyboard":["QuoteLeft|ctrl"],"mouse":[]},"ui_text_add_selection_for_next_occurr'
	+ 'ence":{"joypad":[],"keyboard":["D|ctrl"],"mouse":[]},"ui_text_backspace":{"joypad":[],'
	+ '"keyboard":["Backspace","Backspace|shift"],"mouse":[]},"ui_text_backspace_all_to_left":'
	+ '{"joypad":[],"keyboard":[],"mouse":[]},"ui_text_backspace_all_to_left.macos":{"joypad":[],'
	+ '"keyboard":["Backspace|ctrl"],"mouse":[]},"ui_text_backspace_word":{"joypad":[],"keyboard":'
	+ '["Backspace|ctrl"],"mouse":[]},"ui_text_backspace_word.macos":{"joypad":[],"keyboard":'
	+ '["Backspace|alt"],"mouse":[]},"ui_text_caret_add_above":{"joypad":[],"keyboard":["Up|shift,'
	+ 'ctrl"],"mouse":[]},"ui_text_caret_add_above.macos":{"joypad":[],"keyboard":["O|shift,ctrl"],'
	+ '"mouse":[]},"ui_text_caret_add_below":{"joypad":[],"keyboard":["Down|shift,ctrl"],"mouse":'
	+ '[]},"ui_text_caret_add_below.macos":{"joypad":[],"keyboard":["L|shift,ctrl"],"mouse":[]},'
	+ '"ui_text_caret_document_end":{"joypad":[],"keyboard":["End|ctrl"],"mouse":[]},'
	+ '"ui_text_caret_document_end.macos":{"joypad":[],"keyboard":["Down|ctrl","End|ctrl"],"mouse":'
	+ '[]},"ui_text_caret_document_start":{"joypad":[],"keyboard":["Home|ctrl"],"mouse":[]},'
	+ '"ui_text_caret_document_start.macos":{"joypad":[],"keyboard":["Up|ctrl","Home|ctrl"],"mouse":'
	+ '[]},"ui_text_caret_down":{"joypad":[],"keyboard":["Down"],"mouse":[]},"ui_text_caret_left":'
	+ '{"joypad":[],"keyboard":["Left"],"mouse":[]},"ui_text_caret_line_end":{"joypad":[],'
	+ '"keyboard":["End"],"mouse":[]},"ui_text_caret_line_end.macos":{"joypad":[],"keyboard":'
	+ '["E|ctrl","Right|ctrl","End"],"mouse":[]},"ui_text_caret_line_start":{"joypad":[],"keyboard":'
	+ '["Home"],"mouse":[]},"ui_text_caret_line_start.macos":{"joypad":[],"keyboard":["A|ctrl",'
	+ '"Left|ctrl","Home"],"mouse":[]},"ui_text_caret_page_down":{"joypad":[],"keyboard":'
	+ '["PageDown"],"mouse":[]},"ui_text_caret_page_up":{"joypad":[],"keyboard":["PageUp"],"mouse":'
	+ '[]},"ui_text_caret_right":{"joypad":[],"keyboard":["Right"],"mouse":[]},"ui_text_caret_up":'
	+ '{"joypad":[],"keyboard":["Up"],"mouse":[]},"ui_text_caret_word_left":{"joypad":[],"keyboard":'
	+ '["Left|ctrl"],"mouse":[]},"ui_text_caret_word_left.macos":{"joypad":[],"keyboard":'
	+ '["Left|alt"],"mouse":[]},"ui_text_caret_word_right":{"joypad":[],"keyboard":["Right|ctrl"],'
	+ '"mouse":[]},"ui_text_caret_word_right.macos":{"joypad":[],"keyboard":["Right|alt"],"mouse":'
	+ '[]},"ui_text_clear_carets_and_selection":{"joypad":[],"keyboard":["Escape"],"mouse":[]},'
	+ '"ui_text_completion_accept":{"joypad":[],"keyboard":["Enter","Kp Enter"],"mouse":[]},'
	+ '"ui_text_completion_query":{"joypad":[],"keyboard":["Space|ctrl"],"mouse":[]},'
	+ '"ui_text_completion_replace":{"joypad":[],"keyboard":["Tab"],"mouse":[]},"ui_text_dedent":'
	+ '{"joypad":[],"keyboard":["Tab|shift"],"mouse":[]},"ui_text_delete":{"joypad":[],"keyboard":'
	+ '["Delete"],"mouse":[]},"ui_text_delete_all_to_right":{"joypad":[],"keyboard":[],"mouse":[]},'
	+ '"ui_text_delete_all_to_right.macos":{"joypad":[],"keyboard":["Delete|ctrl"],"mouse":[]},'
	+ '"ui_text_delete_word":{"joypad":[],"keyboard":["Delete|ctrl"],"mouse":[]},'
	+ '"ui_text_delete_word.macos":{"joypad":[],"keyboard":["Delete|alt"],"mouse":[]},'
	+ '"ui_text_indent":{"joypad":[],"keyboard":["Tab"],"mouse":[]},"ui_text_newline":{"joypad":[],'
	+ '"keyboard":["Enter","Kp Enter"],"mouse":[]},"ui_text_newline_above":{"joypad":[],"keyboard":'
	+ '["Enter|shift,ctrl","Kp Enter|shift,ctrl"],"mouse":[]},"ui_text_newline_blank":{"joypad":[],'
	+ '"keyboard":["Enter|ctrl","Kp Enter|ctrl"],"mouse":[]},"ui_text_scroll_down":{"joypad":[],'
	+ '"keyboard":["Down|ctrl"],"mouse":[]},"ui_text_scroll_down.macos":{"joypad":[],"keyboard":'
	+ '["Down|alt,ctrl"],"mouse":[]},"ui_text_scroll_up":{"joypad":[],"keyboard":["Up|ctrl"],'
	+ '"mouse":[]},"ui_text_scroll_up.macos":{"joypad":[],"keyboard":["Up|alt,ctrl"],"mouse":[]},'
	+ '"ui_text_select_all":{"joypad":[],"keyboard":["A|ctrl"],"mouse":[]},'
	+ '"ui_text_select_word_under_caret":{"joypad":[],"keyboard":["G|alt"],"mouse":[]},'
	+ '"ui_text_select_word_under_caret.macos":{"joypad":[],"keyboard":["G|ctrl,meta"],"mouse":[]},'
	+ '"ui_text_skip_selection_for_next_occurrence":{"joypad":[],"keyboard":["D|alt,ctrl"],"mouse":'
	+ '[]},"ui_text_submit":{"joypad":[],"keyboard":["Enter","Kp Enter"],"mouse":[]},'
	+ '"ui_text_toggle_insert_mode":{"joypad":[],"keyboard":["Insert"],"mouse":[]},"ui_undo":'
	+ '{"joypad":[],"keyboard":["Z|ctrl"],"mouse":[]},"ui_up":{"joypad":[11,"1|-1.000000"],'
	+ '"keyboard":["Up"],"mouse":[]}}'
)

# INPUT BINDING
@export var rebind_dictionary: Dictionary

### Game Config File
var config = ConfigFile.new()
var have_cfg: bool

# GAMEPLAY
var invert_y: bool
var toggle_crouching: bool
var gp_looksens: float
var mouse_sens: float
var headbob_strength: int

var headbob_dictionary: Dictionary = {
	"1": 1,
	"3": 3,
	"7": 7,
}

# AUDIO
var master_bus_index
var sfx_bus_index
var music_bus_index
var master_volume
var sfx_volume
var music_volume

# GRAPHICS
var windowed_resolution: Vector2i
var prev_windowed_resolution: Vector2i
var fullscreen_mode: bool
var fullscreen_resolution_scale_val := 1.0
var gui_scale: float
var resolutions_min_y := 540.0
var current_resolution_index
var resolution_index
var vsync: bool

var msaa_2d: int
var msaa_3d: int

var resolution_dictionary: Dictionary = {
	"800x600 (4:3)": Vector2i(800, 600),
	"960x540 (16:9)": Vector2i(960, 540),
	"1024x576 (16:9)": Vector2i(1024, 576),
	"1024x640 (16:10)": Vector2i(1024, 640),
	"1024x768 (4:3)": Vector2i(1024, 768),
	"1152x648 (16:9)": Vector2i(1152, 648),
	"1280x720 (16:9)": Vector2i(1280, 720),
	"1280x800 (16:10)": Vector2i(1280, 800),
	"1366x768 (16:9)": Vector2i(1366, 768),
	"1440x900 (16:10)": Vector2i(1440, 900),
	"1600x1200 (4:3)": Vector2i(1600, 1200),
	"1600x900 (16:9)": Vector2i(1600, 900),
	"1680x720 (21:9)": Vector2i(1680, 720),
	"1920x1080 (16:9)": Vector2i(1920, 1080),
	"1920x1200 (16:10)": Vector2i(1920, 1200),
	"2560x1080 (21:9)": Vector2i(2560, 1080),
	"2560x1440 (16:9)": Vector2i(2560, 1440),
	"3440x1440 (21:9)": Vector2i(3440, 1440),
	"3840x2160 (16:9)": Vector2i(3840, 2160),
}

var _display_initialized := false


func _ready() -> void:
	if CogitoNet.dedicated_boot:
		return
	remove_unsupported_resolutions()
	resolutions_min_y = get_resolutions_min_y()

	# AUDIO
	master_bus_index = AudioServer.get_bus_index(OptionsConstants.MASTER_BUS_NAME)
	sfx_bus_index = AudioServer.get_bus_index(OptionsConstants.SFX_BUS_NAME)
	music_bus_index = AudioServer.get_bus_index(OptionsConstants.MUSIC_BUS_NAME)

	load_options()
	load_keybindings_from_config()


func set_headbob_strength(value: int) -> void:
	headbob_strength = value


func set_mouse_sens_value(value):
	mouse_sens = value


func set_gamepad_looksens_value(value):
	gp_looksens = value


func get_resolution_index_for_window_size(size: Vector2i) -> int:
	var resolution_values = resolution_dictionary.values()
	for i in resolution_values.size():
		var v := Vector2i(resolution_values[i])
		if v == size:
			return i
	return -1


func toggle_fullscreen(fullscreen: bool) -> void:
	if fullscreen:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)
		apply_content_scale_factor(gui_scale)
		fullscreen_mode = true
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
		apply_content_scale_factor(gui_scale)
		fullscreen_mode = false

		await get_tree().create_timer(WINDOW_OPERATIONS_DELAY).timeout
		apply_windowed_size(windowed_resolution)


func apply_content_scale_factor(value: float) -> void:
	gui_scale = value
	get_viewport().content_scale_factor = gui_scale


func is_fullscreen() -> bool:
	return DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN


func refresh_render():
	var window = get_window()
	print(
		"CogitoGameConfig: refresh_render() : Current resolution index is ",
		current_resolution_index
	)
	windowed_resolution = resolution_dictionary.values()[current_resolution_index]

	toggle_fullscreen(fullscreen_mode)

	if fullscreen_mode:
		window.scaling_3d_scale = fullscreen_resolution_scale_val
	else:
		window.size = fit_windowed(
			windowed_resolution, _usable_rect(), _decorations(), resolution_dictionary.values()
		)
		window.content_scale_size = Vector2i.ZERO
		window.scaling_3d_scale = 1.0

	msaa_2d = config.get_value(OptionsConstants.SECTION_NAME, OptionsConstants.MSAA_2D_KEY, 0)
	msaa_3d = config.get_value(OptionsConstants.SECTION_NAME, OptionsConstants.MSAA_3D_KEY, 0)
	set_msaa("msaa_2d", msaa_2d)
	set_msaa("msaa_3d", msaa_3d)
	set_vsync(vsync)


# Function to change resolution. Hooked up to the windowed_resolution_option_button.
func _on_resolution_selected(index: int) -> void:
	# Setting the current_resolution index to the passed index from the drop down button.
	current_resolution_index = index

	prev_windowed_resolution = windowed_resolution
	windowed_resolution = resolution_dictionary.values()[current_resolution_index]

	# gui_scale_slider.max_value = get_gui_scale_max_value(windowed_resolution.y)
	apply_content_scale_factor(gui_scale)

	if prev_windowed_resolution != windowed_resolution:
		apply_windowed_size(windowed_resolution)

		options_have_changed.emit()
		windowed_resolution_has_changed.emit()


# Sets the volume for the given audio bus
func set_volume(bus_index, value):
	AudioServer.set_bus_volume_db(bus_index, linear_to_db(value))
	match bus_index:
		master_bus_index:
			master_volume = value
		music_bus_index:
			music_volume = value
		sfx_bus_index:
			sfx_volume = value

	options_have_changed.emit()


# Saves the options
func save_options():
	config.set_value(
		OptionsConstants.SECTION_NAME, OptionsConstants.INVERT_VERTICAL_AXIS_KEY, invert_y
	)
	config.set_value(
		OptionsConstants.SECTION_NAME, OptionsConstants.TOGGLE_CROUCHING_KEY, toggle_crouching
	)
	config.set_value(
		OptionsConstants.SECTION_NAME, OptionsConstants.HEAD_BOBBLE_KEY, headbob_strength
	)
	config.set_value(OptionsConstants.SECTION_NAME, OptionsConstants.MOUSE_SENS_KEY, mouse_sens)
	config.set_value(OptionsConstants.SECTION_NAME, OptionsConstants.GP_LOOKSENS_KEY, gp_looksens)
	config.set_value(
		OptionsConstants.SECTION_NAME, OptionsConstants.FULLSCREEN_MODE_KEY_NAME, is_fullscreen()
	)
	config.set_value(
		OptionsConstants.SECTION_NAME,
		OptionsConstants.RESOLUTION_INDEX_KEY_NAME,
		current_resolution_index
	)
	config.set_value(
		OptionsConstants.SECTION_NAME,
		OptionsConstants.FULLSCREEN_RESOLUTION_SCALE_KEY,
		fullscreen_resolution_scale_val
	)
	config.set_value(OptionsConstants.SECTION_NAME, OptionsConstants.GUI_SCALE_KEY, gui_scale)
	config.set_value(OptionsConstants.SECTION_NAME, OptionsConstants.VSYNC_KEY, vsync)
	config.set_value(OptionsConstants.SECTION_NAME, OptionsConstants.MSAA_2D_KEY, msaa_2d)
	config.set_value(OptionsConstants.SECTION_NAME, OptionsConstants.MSAA_3D_KEY, msaa_3d)

	# We previously removed the legacy `render_scale` key – clean it if present
	if config.has_section_key(OptionsConstants.SECTION_NAME, "render_scale"):
		config.erase_section_key(OptionsConstants.SECTION_NAME, "render_scale")

	config.set_value(
		OptionsConstants.SECTION_NAME, OptionsConstants.MASTER_VOLUME_KEY_NAME, master_volume
	)
	config.set_value(
		OptionsConstants.SECTION_NAME, OptionsConstants.SFX_VOLUME_KEY_NAME, sfx_volume
	)
	config.set_value(
		OptionsConstants.SECTION_NAME, OptionsConstants.MUSIC_VOLUME_KEY_NAME, music_volume
	)

	# SAVING INPUT MAP
	var serialized_inputs = InputHelper.serialize_inputs_for_actions()
	config.set_value(
		OptionsConstants.KEY_BINDS, OptionsConstants.INPUT_HELPER_STRING, serialized_inputs
	)

	if config.save(OptionsConstants.CONFIG_FILE_NAME) != OK:
		CogitoGlobals.debug_log(true, "OptionsTabMenu.gd", "Saving config file failed.")
	else:
		CogitoGlobals.debug_log(true, "OptionsTabMenu.gd", "Saving config file OK")

	options_saved.emit()


# Loads options and sets the controls values to loaded values. Uses default values if config file
# does not exist
func load_options(skip_applying: bool = false):
	var err = config.load(OptionsConstants.CONFIG_FILE_NAME)
	# If the config file does not yet exist, we will NOT immediately
	# apply (emit) resolution/window size changes. This prevents the first launch
	# from overriding the ProjectSettings default resolution (e.g. 1920x1080) with
	# our menu's first resolution entry. We still populate UI controls so the user
	# can see/change them, but we only perform window/content_scale modifications
	# once a valid config exists (subsequent launches) or when the user explicitly
	# applies changes.
	have_cfg = (err == OK)
	if !have_cfg:
		(
			CogitoGlobals
			. debug_log(
				true,
				"OptionsTabMenu.gd",
				(
					"Loading options config failed (likely first run). Using project defaults until user "
					+ "applies settings."
				)
			)
		)

	invert_y = config.get_value(
		OptionsConstants.SECTION_NAME, OptionsConstants.INVERT_VERTICAL_AXIS_KEY, true
	)
	toggle_crouching = config.get_value(
		OptionsConstants.SECTION_NAME, OptionsConstants.TOGGLE_CROUCHING_KEY, true
	)
	mouse_sens = config.get_value(
		OptionsConstants.SECTION_NAME, OptionsConstants.MOUSE_SENS_KEY, 0.25
	)
	gp_looksens = config.get_value(
		OptionsConstants.SECTION_NAME, OptionsConstants.GP_LOOKSENS_KEY, 2
	)
	headbob_strength = config.get_value(
		OptionsConstants.SECTION_NAME, OptionsConstants.HEAD_BOBBLE_KEY, 2
	)
	fullscreen_mode = config.get_value(
		OptionsConstants.SECTION_NAME, OptionsConstants.FULLSCREEN_MODE_KEY_NAME, is_fullscreen()
	)
	# current_resolution_index := windowed_resolution_option_button.selected
	var window_resolution_index := get_resolution_index_for_window_size(get_window().size)
	if window_resolution_index == -1:
		window_resolution_index = 0
	current_resolution_index = config.get_value(
		OptionsConstants.SECTION_NAME,
		OptionsConstants.RESOLUTION_INDEX_KEY_NAME,
		window_resolution_index
	)
	fullscreen_resolution_scale_val = config.get_value(
		OptionsConstants.SECTION_NAME, OptionsConstants.FULLSCREEN_RESOLUTION_SCALE_KEY, 1.0
	)
	gui_scale = config.get_value(OptionsConstants.SECTION_NAME, OptionsConstants.GUI_SCALE_KEY, 1)
	vsync = config.get_value(OptionsConstants.SECTION_NAME, OptionsConstants.VSYNC_KEY, true)

	msaa_2d = config.get_value(OptionsConstants.SECTION_NAME, OptionsConstants.MSAA_2D_KEY, 0)
	msaa_3d = config.get_value(OptionsConstants.SECTION_NAME, OptionsConstants.MSAA_3D_KEY, 0)

	master_volume = config.get_value(
		OptionsConstants.SECTION_NAME, OptionsConstants.MASTER_VOLUME_KEY_NAME, 1
	)
	sfx_volume = config.get_value(
		OptionsConstants.SECTION_NAME, OptionsConstants.SFX_VOLUME_KEY_NAME, 1
	)
	music_volume = config.get_value(
		OptionsConstants.SECTION_NAME, OptionsConstants.MUSIC_VOLUME_KEY_NAME, 1
	)
	# Applying volumes here instead of relying on the options menu sliders: a slider only emits
	# value_changed if the loaded value differs from its current one, and it might not exist at all.
	AudioServer.set_bus_volume_db(master_bus_index, linear_to_db(master_volume))
	AudioServer.set_bus_volume_db(sfx_bus_index, linear_to_db(sfx_volume))
	AudioServer.set_bus_volume_db(music_bus_index, linear_to_db(music_volume))

	if have_cfg:
		windowed_resolution = resolution_dictionary.values()[current_resolution_index]
		prev_windowed_resolution = windowed_resolution

	# Sending signal so any post options-loaded actions can be taken.
	options_loaded.emit(skip_applying)

	# Only apply window mode + resolution + refresh when a config actually exists,
	# and when we're not skipping applying. Only the first load at startup touches the
	# window: menus reload options on every open and close, and re-applying then snapped a
	# hand-resized window back to the saved size. An options menu reverts its own changes.
	if !skip_applying and have_cfg and not _display_initialized:
		_display_initialized = true
		refresh_render()


# Centers the window in the middle of the user's current screen
func center_window() -> void:
	await get_tree().create_timer(WINDOW_OPERATIONS_DELAY).timeout
	var window := get_window()
	window.position = centered_position(window.size, _usable_rect(), _decorations())


## Resize the windowed game to [param size], shrunk to fit the current screen, and centre it.
func apply_windowed_size(size: Vector2i) -> void:
	var window := get_window()
	window.size = fit_windowed(size, _usable_rect(), _decorations(), resolution_dictionary.values())
	window.content_scale_size = Vector2i.ZERO
	window.scaling_3d_scale = 1.0
	center_window()


## [param size] if its decorated window fits inside [param usable] with room to spare,
## otherwise the largest of [param presets] that does. A screen-sized window plus its
## frame fills the whole work area: the title bar presses against the panel and every
## resize edge sits on the screen boundary.
static func fit_windowed(
	size: Vector2i, usable: Rect2i, decorations: Vector2i, presets: Array = []
) -> Vector2i:
	if usable.size.x <= 0 or usable.size.y <= 0 or _fits(size, usable, decorations):
		return size
	var best := Vector2i.ZERO
	for preset in presets:
		var candidate := Vector2i(preset)
		if _fits(candidate, usable, decorations) and candidate.x * candidate.y > best.x * best.y:
			best = candidate
	if best != Vector2i.ZERO:
		return best
	return size.min((usable.size - decorations).max(Vector2i.ONE))


static func _fits(size: Vector2i, usable: Rect2i, decorations: Vector2i) -> bool:
	var outer := size + decorations
	return outer.x < usable.size.x and outer.y < usable.size.y


## Client-area position that centres the decorated window inside [param usable].
static func centered_position(size: Vector2i, usable: Rect2i, decorations: Vector2i) -> Vector2i:
	var outer := size + decorations
	var spare := usable.size - outer
	var offset := Vector2i(spare.x >> 1, spare.y >> 1).max(Vector2i.ZERO)
	# The title bar sits above the client area; the side borders are equal.
	var side := decorations.x >> 1
	return usable.position + offset + Vector2i(side, decorations.y - side)


func _usable_rect() -> Rect2i:
	return DisplayServer.screen_get_usable_rect(get_window().current_screen)


func _decorations() -> Vector2i:
	var window := get_window()
	return (window.get_size_with_decorations() - window.size).max(Vector2i.ZERO)


func set_vsync(is_enabled: bool):
	# There are multiple V-Sync Methods supported by Godot
	# For now we just use the simple ones could be worth a consideration to add the others
	# Just sets V-Sync for the first window. So no support for multi window games
	if is_enabled:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	else:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	vsync = is_enabled


func set_msaa(mode, index):
	if mode == "msaa_2d":
		msaa_2d = index
	elif mode == "msaa_3d":
		msaa_3d = index

	match index:
		0:
			get_viewport().set(mode, Viewport.MSAA_DISABLED)
		1:
			get_viewport().set(mode, Viewport.MSAA_2X)
		2:
			get_viewport().set(mode, Viewport.MSAA_4X)
		3:
			get_viewport().set(mode, Viewport.MSAA_8X)


func load_keybindings_from_config():
	var err = config.load(OptionsConstants.CONFIG_FILE_NAME)
	if err != 0:
		CogitoGlobals.debug_log(
			true, "OptionsTabMenu.gd", "Keybindings: Loading options config failed."
		)
		#save_keybindings_to_config()

	var serialized_inputs = config.get_value(
		OptionsConstants.KEY_BINDS, OptionsConstants.INPUT_HELPER_STRING, SERIALIZED_DEFAULT_INPUTS
	)
	if serialized_inputs:
		InputHelper.deserialize_inputs_for_actions(serialized_inputs)
	else:
		CogitoGlobals.debug_log(true, "OptionsTabMenu.gd", "Keybindings: No saved bindings found.")


func save_keybindings_to_config():
	var serialized_inputs = InputHelper.serialize_inputs_for_actions()
	config.set_value(
		OptionsConstants.KEY_BINDS, OptionsConstants.INPUT_HELPER_STRING, serialized_inputs
	)
	config.save(OptionsConstants.CONFIG_FILE_NAME)


func remove_unsupported_resolutions():
	var screen_size = DisplayServer.screen_get_size()
	for resolution_key in resolution_dictionary:
		var resolution = resolution_dictionary[resolution_key]
		if resolution.x > screen_size.x or resolution.y > screen_size.y:
			resolution_dictionary.erase(resolution_key)


func get_resolutions_min_y():
	var screen_size = DisplayServer.screen_get_size()
	var min_y = screen_size.y
	for resolution_key in resolution_dictionary:
		var resolution = resolution_dictionary[resolution_key]
		if resolution.y < min_y:
			min_y = resolution.y

	return min_y
