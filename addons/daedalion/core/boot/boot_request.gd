class_name BootRequest
extends RefCounted

const PROFILE_ROOTS := "framework/profile_roots"
const DEMO_ROOT := "res://addons/daedalion/demo/profiles"

var role := "offline_authority"
var profile: ResolvedProfile
var definition: WorldDefinition
var entry: String
var port := 7777
var bind := "*"
var diagnostics: Array[ProfileDiagnostic]

var exit_code: int:
	get:
		return int(not diagnostics.is_empty())


static func resolve(args: PackedStringArray, dedicated := false) -> BootRequest:
	var request := BootRequest.new()
	var options := request._parse(args, dedicated)
	if request.exit_code == 0:
		request._resolve_resources(options)
	return request


func _parse(args: PackedStringArray, dedicated: bool) -> Dictionary:
	var options := {}
	var index := 0
	if dedicated:
		role = "server"
	while index < args.size():
		var flag := args[index]
		index += 1
		if flag in ["--game-server", "--game-host", "--server"]:
			var selected := "listen" if flag == "--game-host" else "server"
			if role != "offline_authority" and role != selected:
				_error("role", "Choose one server role.")
			role = selected
			continue
		if (
			flag
			not in [
				"--game-profile",
				"--world-definition",
				"--entry",
				"--game-port",
				"--game-bind",
				"--world"
			]
		):
			_error("cli", "Unknown boot option: " + flag)
			break
		if index == args.size() or args[index].begins_with("--"):
			_error(flag, "Supply a value for " + flag)
			break
		options[flag] = args[index]
		index += 1
	if options.has("--game-port"):
		var value: String = options["--game-port"]
		port = value.to_int()
		if not value.is_valid_int() or port < 1 or port > 65535:
			_error("--game-port", "Choose a port from 1 to 65535.")
	bind = options.get("--game-bind", bind)
	if bind != "*" and not bind.is_valid_ip_address():
		_error("--game-bind", "Supply a bind IP address or *.")
	return options


func _resolve_resources(options: Dictionary) -> void:
	var configured: Variant = ProjectSettings.get_setting(
		PROFILE_ROOTS, PackedStringArray([DEMO_ROOT])
	)
	if not configured is PackedStringArray:
		_error(PROFILE_ROOTS, "Set profile roots to a PackedStringArray of res:// directories.")
		return
	var roots: PackedStringArray = configured.duplicate()
	var selector: String = options.get(
		"--game-profile",
		ProjectSettings.get_setting(Framework.PROFILE_SETTING, Framework.DEFAULT_PROFILE)
	)
	var source: GameProfile
	if selector.is_absolute_path() and not selector.contains("://"):
		selector = ProjectSettings.localize_path(selector)
	elif not selector.contains("://") and selector.get_extension() in ["tres", "res"]:
		selector = "res://".path_join(selector).simplify_path()
	if selector.begins_with("res://") or selector.begins_with("uid://"):
		if ResourceLoader.exists(selector):
			source = ResourceLoader.load(selector) as GameProfile
		if source == null:
			_error("--game-profile", "Select an existing GameProfile resource: " + selector)
	else:
		source = _find(&"GameProfile", selector, roots, "--game-profile") as GameProfile
	if source == null:
		return
	var execution_role := "server" if role in ["listen", "server"] else "offline_authority"
	profile = ProfileCompiler.compile(source, execution_role)
	diagnostics.append_array(profile.diagnostics)
	if not profile.is_valid():
		return
	roots.append(source.resource_path.get_base_dir())
	var world_id: String = options.get(
		"--world-definition", profile.world_defaults.get("world_definition_id", "")
	)
	definition = _find(&"WorldDefinition", world_id, roots, "--world-definition") as WorldDefinition
	if definition == null:
		return
	if (
		definition.profile_id != profile.id
		or definition.content_revision.is_empty()
		or definition.content_revision != profile.content_revision
	):
		_error(
			"--world-definition",
			(
				"Match profile_id and content_revision of %s to profile %s (%s)."
				% [world_id, profile.id, profile.content_revision]
			)
		)
	if not definition.world_overrides.is_empty() or definition.placements == null:
		_error(
			"--world-definition",
			(
				"Assign a WorldContext scene to placements and leave world_overrides empty in "
				+ world_id
			)
		)
	entry = options.get("--entry", profile.world_defaults.get("entry_id", ""))
	var path: NodePath = definition.entries.get(entry, NodePath())
	if path.is_empty() or path.is_absolute() or ".." in String(path).split("/"):
		_error(
			"--entry",
			(
				"Choose an entry with a relative placement in %s: %s (got '%s')."
				% [world_id, definition.entries.keys(), entry]
			)
		)
	if exit_code == 0 and world_id != profile.world_defaults.get("world_definition_id", ""):
		# An explicit world selection is part of the frozen simulation contract.
		var layer := GameProfile.new()
		layer.id = source.id
		layer.version = source.version
		layer.base_profile = source
		layer.world_defaults["world_definition_id"] = world_id
		profile = ProfileCompiler.compile(layer, execution_role)
		diagnostics.append_array(profile.diagnostics)


func _find(kind: StringName, id: String, roots: PackedStringArray, flag: String) -> Resource:
	var matches: Array[Resource] = []
	var index := ResourceScriptIndex.new(kind)
	for path in index.resources_in(roots):
		var candidate := ResourceLoader.load(path)
		var expected := (
			candidate is GameProfile if kind == &"GameProfile" else candidate is WorldDefinition
		)
		if expected and candidate.get("id") == id:
			matches.append(candidate)
	if matches.size() == 1:
		return matches[0]
	_error(
		flag, "Expected one %s with id '%s' in %s, found %d." % [kind, id, roots, matches.size()]
	)
	return null


func _error(field: String, message: String) -> void:
	diagnostics.append(ProfileDiagnostic.error("", "invalid_boot", "", field, message))
