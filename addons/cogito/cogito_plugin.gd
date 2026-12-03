@tool
extends EditorPlugin
const COGITO_PLUGIN_ICON: Texture2D = preload("./Cogito.svg")
const DEFAULT_COGITO_SETTINGS_FILEPATH := "res://addons/cogito/CogitoSettings.tres"
const COGITO_SETTINGS_PROJECT_SETTING := "cogito/settings/settings_file"

var dedicated_export := preload("Networking/dedicated_export.gd").new()
var parser_plugin: EditorTranslationParserPlugin
var inspector_plugin: EditorInspectorPlugin
var profile_inspector := ProfileInspector.new()


func _enter_tree():
	add_export_plugin(dedicated_export)
	_register_project_settings()
	preload("res://addons/daedalion/core/framework.gd").register_settings()
	add_autoload_singleton("Framework", "res://addons/daedalion/core/framework.gd")
	add_autoload_singleton("CogitoGlobals", "/cogito_globals.gd")
	add_autoload_singleton("CogitoNet", "res://addons/cogito/Networking/cogito_net.gd")
	add_autoload_singleton("CogitoGameConfig", "/Scripts/cogito_game_config.gd")
	add_autoload_singleton("CogitoAudio", "/Scripts/cogito_audio.gd")
	add_autoload_singleton("CogitoSceneManager", "/SceneManagement/cogito_scene_manager.gd")
	add_autoload_singleton("CogitoQuestManager", "/QuestSystem/cogito_quest_manager.gd")
	add_autoload_singleton("MenuTemplateManager", "/EasyMenus/Nodes/menu_template_manager.tscn")
	add_autoload_singleton("InputRouter", "/Scripts/input_router.gd")

	add_custom_type(
		"FluidArea3D",
		"RigidBody3D",
		preload("res://addons/cogito/FloatableBody/fluid_area_3d.gd"),
		null
	)
	add_custom_type(
		"FloatableBody3D",
		"RigidBody3D",
		preload("res://addons/cogito/FloatableBody/floatable_body_3d.gd"),
		null
	)

	# Initialization of the plugin goes here.
	parser_plugin = load("res://addons/cogito/Localization/scripts/loc_resource_parser.gd").new()
	add_translation_parser_plugin(parser_plugin)

	inspector_plugin = (
		preload("res://addons/cogito/QuestSystem/FlagInspector/flag_inspector_plugin.gd").new()
	)
	add_inspector_plugin(inspector_plugin)
	add_inspector_plugin(profile_inspector)
	resource_saved.connect(inspector_plugin.on_resource_saved)


func _exit_tree():
	remove_export_plugin(dedicated_export)
	remove_custom_type("FloatableBody3D")
	remove_custom_type("FluidArea3D")

	remove_autoload_singleton("InputRouter")
	remove_autoload_singleton("Framework")
	remove_autoload_singleton("CogitoQuestManager")
	remove_autoload_singleton("MenuTemplateManager")
	remove_autoload_singleton("CogitoSceneManager")
	remove_autoload_singleton("CogitoAudio")
	remove_autoload_singleton("CogitoGameConfig")
	remove_autoload_singleton("CogitoNet")
	remove_autoload_singleton("CogitoGlobals")

	remove_translation_parser_plugin(parser_plugin)

	remove_inspector_plugin(inspector_plugin)
	remove_inspector_plugin(profile_inspector)


func _register_project_settings() -> void:
	if ProjectSettings.has_setting(COGITO_SETTINGS_PROJECT_SETTING):
		return

	ProjectSettings.set_setting(COGITO_SETTINGS_PROJECT_SETTING, DEFAULT_COGITO_SETTINGS_FILEPATH)

	ProjectSettings.set_initial_value(
		COGITO_SETTINGS_PROJECT_SETTING, DEFAULT_COGITO_SETTINGS_FILEPATH
	)

	ProjectSettings.add_property_info(
		{
			"name": COGITO_SETTINGS_PROJECT_SETTING,
			"type": TYPE_STRING,
			"hint": PROPERTY_HINT_FILE,
			"hint_string": "*.tres,*.res"
		}
	)

	ProjectSettings.save()


func _get_plugin_name():
	return "Cogito for Godot"


func _get_plugin_icon():
	return COGITO_PLUGIN_ICON
