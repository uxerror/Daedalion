class_name DedicatedServerBoot
extends SceneTree
## Select this main loop before Godot instantiates the transitional project's autoloads.


func _init() -> void:
	for property in ProjectSettings.get_property_list():
		var key := String(property.name)
		if key.begins_with("autoload/") and key != "autoload/Framework":
			ProjectSettings.set_setting(key, null)


func _initialize() -> void:
	var framework := root.get_node("Framework")
	framework.dedicated_entry = true
	if "--game-profile" not in OS.get_cmdline_user_args():
		framework.select_game_boot.call_deferred()
