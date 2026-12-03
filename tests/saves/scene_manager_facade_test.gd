extends "res://tests/saves/slot_fixture.gd"
## Pins the autoload contract used by levels, menus and save resources.

const FACADE_METHODS := [
	"get_player",
	"restore_gameplay_mouse_mode",
	"register_player",
	"grab_screenshot",
	"send_player_hint",
	"_player_file",
	"_scene_file",
	"_legacy_player_file",
	"_legacy_scene_file",
	"_get_existing_player_state",
	"_prepare_slot",
	"_slot_error",
	"loading_saved_game",
	"_find_latest_loadable_slot",
	"restart_after_death",
	"_activate_saved_slot",
	"_apply_saved_game",
	"_load_player_state",
	"_write_state_resource",
	"_slot_screenshot",
	"load_scene_state",
	"save_scene_state",
	"_get_element_state_key",
	"_find_element_state_node",
	"_register_destroyed_node",
	"_is_part_of_player",
	"load_next_scene",
	"start_new_game",
	"_finish_transition",
	"transition_from_zone",
	"_activate_new_game",
	"_scene_load_failed",
	"delete_save",
	"_delete_temp_saves",
	"_find_object_from_uid",
	"_starting_a_new_game",
	"save_game",
	"save_temp_game",
	"_instantiate_fade_panel",
	"fade_in",
	"fade_out",
	"_save_last_saved_slot",
	"_delete_from_saved_slots",
	"get_last_saved_slot",
	"_is_saved_slots_empty",
	"_saved_slots_count",
	"_max_saved_slot_nubmer",
	"is_saved_slot_exist",
]

const FACADE_FIELDS := [
	"_active_slot",
	"_current_world_dict",
	"_current_player_node",
	"_player_state",
	"_screenshot_to_save",
	"_current_sittable_node",
	"current_scene_name",
	"current_scene_path",
	"_scene_state",
	"_current_scene_root_node",
	"storage",
	"last_slot_message",
	"scene_load_mode",
	"cogito_state_dir",
	"cogito_scene_state_prefix",
	"cogito_player_state_prefix",
	"default_fade_duration",
	"fade_panel",
	"saves_data_file_path",
	"is_currently_loading",
	"is_loaded_from_start_new_game",
	"is_starting_new_game",
	"previous_menu",
	"previous_menu_button_pressed",
	"pause_menu",
	"game_menu",
	"save_load_menu",
	"_destroyed_nodes",
	"_destroyed_nodes_level_id",
]

const FACADE_SIGNALS := [
	"fade_finished",
	"update_gui",
	"new_game_started",
	"sit_requested",
	"stand_requested",
	"seat_move_requested",
]


class LegacyPersistNode:
	extends Node3D
	var uid: int


func test_facade_api() -> void:
	for method: String in FACADE_METHODS:
		assert_bool(manager.has_method(method)).override_failure_message(method).is_true()
	for field: String in FACADE_FIELDS:
		assert_bool(field in manager).override_failure_message(field).is_true()
	for event: String in FACADE_SIGNALS:
		assert_bool(manager.has_signal(event)).override_failure_message(event).is_true()
	assert_int(CogitoSceneManager.CogitoSceneLoadMode.TEMP).is_equal(0)
	assert_int(CogitoSceneManager.CogitoSceneLoadMode.LOAD_SAVE).is_equal(1)
	assert_int(CogitoSceneManager.CogitoSceneLoadMode.RESET).is_equal(2)
	var prepared := CogitoSceneManager.PreparedSlot.new()
	assert_int(prepared.status).is_equal(CogitoSceneManager.SlotStatus.BROKEN)


func test_index_promotes_existing_slots_and_deletes_from_history() -> void:
	assert_bool(manager._is_saved_slots_empty()).is_true()
	assert_str(manager.get_last_saved_slot()).is_empty()
	assert_int(manager._max_saved_slot_nubmer()).is_zero()
	for slot: String in ["2", "10", "2"]:
		assert_int(manager._save_last_saved_slot(slot)).is_equal(OK)
	assert_int(manager._saved_slots_count()).is_equal(2)
	assert_str(manager.get_last_saved_slot()).is_equal("2")
	assert_int(manager._max_saved_slot_nubmer()).is_equal(10)
	assert_bool(manager.is_saved_slot_exist("10")).is_true()
	assert_int(manager._delete_from_saved_slots("10")).is_equal(OK)
	assert_bool(manager.is_saved_slot_exist("10")).is_false()
	assert_int(manager._max_saved_slot_nubmer()).is_equal(2)
	assert_int(manager._delete_from_saved_slots("2")).is_equal(OK)
	assert_bool(manager._is_saved_slots_empty()).is_true()


func test_index_rejects_invalid_slot_names_and_stays_readable() -> void:
	assert_int(manager._save_last_saved_slot("1")).is_equal(OK)
	for slot: String in ["../invalid", "", ".hidden", "saves.data", "a/b"]:
		assert_int(manager._save_last_saved_slot(slot)).override_failure_message(slot).is_equal(
			ERR_INVALID_PARAMETER
		)
		assert_int(manager._delete_from_saved_slots(slot)).override_failure_message(slot).is_equal(
			ERR_INVALID_PARAMETER
		)
	assert_str(manager.get_last_saved_slot()).is_equal("1")
	assert_int(manager._saved_slots_count()).is_equal(1)


func test_delete_temp_and_named_slot_preserves_other_slots_and_history() -> void:
	make_slot("temp")
	make_slot("1")
	make_slot("2")
	var filename := manager.cogito_player_state_prefix + "1.png"
	var screenshot := manager.cogito_state_dir.path_join(filename)
	write_text(screenshot, "legacy screenshot")
	assert_int(manager._save_last_saved_slot("1")).is_equal(OK)
	assert_int(manager._delete_temp_saves()).is_equal(OK)
	var temp_dir := manager.cogito_state_dir.path_join("temp")
	assert_bool(DirAccess.dir_exists_absolute(temp_dir)).is_false()
	assert_bool(FileAccess.file_exists(manager._legacy_player_file("1"))).is_true()
	assert_int(manager.delete_save("1")).is_equal(OK)
	assert_bool(DirAccess.dir_exists_absolute(manager.cogito_state_dir.path_join("1"))).is_false()
	assert_bool(FileAccess.file_exists(screenshot)).is_false()
	assert_bool(FileAccess.file_exists(manager._legacy_player_file("2"))).is_true()
	assert_bool(manager.is_saved_slot_exist("1")).is_true()


func test_busy_guard_rejects_delete_and_scene_save() -> void:
	make_slot("1")
	manager.is_currently_loading = true
	assert_int(manager.delete_save("1")).is_equal(ERR_BUSY)
	assert_int(manager.save_scene_state("RunningLevel", "1")).is_equal(ERR_BUSY)
	assert_str(manager.last_slot_message).is_equal("Level transition in progress.")
	assert_bool(manager.is_currently_loading).is_true()
	assert_bool(FileAccess.file_exists(manager._legacy_player_file("1"))).is_true()
	assert_bool(FileAccess.file_exists(manager._scene_file("1", "RunningLevel"))).is_false()
	manager._finish_transition()
	assert_bool(manager.is_currently_loading).is_false()


func test_fades_emit_once_at_their_final_colour_before_returning() -> void:
	# Other save fixtures can leave a player-load fade running on the autoload.
	var facade := preload("res://addons/cogito/SceneManagement/cogito_scene_manager.gd").new()
	facade.cogito_state_dir = manager.cogito_state_dir
	facade.saves_data_file_path = manager.saves_data_file_path
	add_child(auto_free(facade))
	var colours: Array[Color] = []
	facade.fade_finished.connect(func(): colours.append(facade.fade_panel.modulate))
	await facade.fade_out(0.01)
	assert_array(colours).contains_exactly([Color.BLACK])
	await facade.fade_in(0.01)
	assert_array(colours).contains_exactly([Color.BLACK, Color.TRANSPARENT])


func test_legacy_uid_lookup_only_searches_persist_group() -> void:
	var node := LegacyPersistNode.new()
	node.uid = 375
	get_tree().current_scene.add_child(node)
	assert_object(manager._find_object_from_uid(375)).is_null()
	node.add_to_group("Persist")
	assert_object(manager._find_object_from_uid(375)).is_same(node)
	assert_object(manager._find_object_from_uid(376)).is_null()


func test_destroyed_node_round_trip() -> void:
	var level := get_tree().current_scene
	manager._current_scene_root_node = level
	var node := Node3D.new()
	node.name = "Breakable"
	level.add_child(node)
	manager._register_destroyed_node(node)
	var key := {"cogito_id": "Breakable", "path": "."}
	assert_array(manager._get_destroyed_nodes()).contains_exactly([key])
	assert_int(manager.save_scene_state(level.name, "roundtrip")).is_equal(OK)
	manager._destroyed_nodes = []
	manager.load_scene_state(level.name, "roundtrip")
	assert_array(manager._get_destroyed_nodes()).contains_exactly([key])
	assert_bool(node.is_queued_for_deletion()).is_true()
	await node.tree_exited
	await get_tree().process_frame
	assert_bool(level.has_node("Breakable")).is_false()


func test_slot_screenshot_returns_supplied_placeholder() -> void:
	var placeholder := GradientTexture1D.new()
	var state := CogitoPlayerAdvancedState.new()
	assert_object(manager._slot_screenshot(null, placeholder)).is_same(placeholder)
	assert_object(manager._slot_screenshot(state, placeholder)).is_same(placeholder)
	state.player_state_screenshot_file = manager.cogito_state_dir.path_join("missing.png")
	assert_object(manager._slot_screenshot(state, placeholder)).is_same(placeholder)
