extends Node
## Its global name is registered by the Framework autoload.

const PROFILE_SETTING := "framework/default_profile"
const DEFAULT_PROFILE := "res://addons/daedalion/demo/profiles/empty.tres"

var _resolved: ResolvedProfile
var _sessions: Array[SessionContext] = []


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


func start_session(
	profile_or_resolved: Variant, role: String, diagnostics: Array[ProfileDiagnostic] = []
) -> SessionContext:
	var resolved := profile_or_resolved as ResolvedProfile
	if resolved == null:
		resolved = compile(profile_or_resolved as GameProfile)
	var context := SessionContext.start(resolved, role, diagnostics)
	if context != null:
		_sessions.append(context)
		context.tree_exiting.connect(_on_session_tree_exiting.bind(context), CONNECT_ONE_SHOT)
		add_child(context)
	return context


func stop_session(context: SessionContext) -> void:
	if context in _sessions:
		context.free()


func _on_session_tree_exiting(context: SessionContext) -> void:
	_sessions.erase(context)


func session() -> SessionContext:
	return null if _sessions.is_empty() else _sessions[0]


## Build-time and tool lookup. Tick handlers use the references supplied at attachment.
func world_of(node: Node) -> WorldContext:
	while node != null:
		if node is WorldContext and node.session in _sessions:
			return node
		node = node.get_parent()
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
