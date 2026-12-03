extends Node
## Its global name is registered by the Framework autoload.

const PROFILE_SETTING := "framework/default_profile"
const DEFAULT_PROFILE := "res://addons/daedalion/demo/profiles/empty.tres"

var _resolved: ResolvedProfile


func resolved_profile() -> ResolvedProfile:
	if _resolved == null:
		var path: String = ProjectSettings.get_setting(PROFILE_SETTING, DEFAULT_PROFILE)
		var profile: GameProfile
		if not path.is_empty() and ResourceLoader.exists(path):
			profile = ResourceLoader.load(path) as GameProfile
		_resolved = compile(profile)
		if profile == null:
			_resolved.diagnostics[0].field = PROFILE_SETTING
			_resolved.diagnostics[0].message = (
				"Select an existing GameProfile in %s (current path: %s)." % [PROFILE_SETTING, path]
			)
	return _resolved


func compile(profile: GameProfile) -> ResolvedProfile:
	return ProfileCompiler.compile(profile)


func session() -> Node:
	# TODO M2: return the session owning the resolved profile.
	return null


func world_of(_node: Node) -> Node:
	# TODO M2: resolve the node's WorldHost within its session.
	return null


static func register_settings() -> void:
	if not ProjectSettings.has_setting(PROFILE_SETTING):
		ProjectSettings.set_setting(PROFILE_SETTING, DEFAULT_PROFILE)
	ProjectSettings.set_initial_value(PROFILE_SETTING, DEFAULT_PROFILE)
	ProjectSettings.add_property_info(
		{
			"name": PROFILE_SETTING,
			"type": TYPE_STRING,
			"hint": PROPERTY_HINT_FILE,
			"hint_string": "*.tres,*.res"
		}
	)
	if not ProjectSettings.has_setting(ModuleCatalog.ROOT_SETTING):
		ProjectSettings.set_setting(ModuleCatalog.ROOT_SETTING, PackedStringArray())
	ProjectSettings.set_initial_value(ModuleCatalog.ROOT_SETTING, PackedStringArray())
	ProjectSettings.add_property_info(
		{"name": ModuleCatalog.ROOT_SETTING, "type": TYPE_PACKED_STRING_ARRAY}
	)
