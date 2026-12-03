class_name SessionContext
extends Node

const EXECUTION_ROLES := {
	"offline_authority": ["offline_authority", "local_presentation"],
	"server": ["server"],
	"listen": ["server", "local_presentation"],
	"client": ["predicting_owner", "observer", "local_presentation"],
}

var profile: ResolvedProfile:
	get:
		return _profile.snapshot()
var role: String:
	get:
		return _role

var _role: String
var _profile: ResolvedProfile
var _assembly := ContextAssembly.new()


static func start(
	resolved: ResolvedProfile, session_role: String, diagnostics: Array[ProfileDiagnostic] = []
) -> SessionContext:
	if resolved == null:
		diagnostics.append(
			ProfileDiagnostic.error(
				"", "invalid_profile", "", "profile", "Assign a resolved profile."
			)
		)
		return null
	diagnostics.append_array(resolved.diagnostics)
	if not resolved.is_valid():
		return null
	if not EXECUTION_ROLES.has(session_role):
		diagnostics.append(
			ProfileDiagnostic.error(
				resolved.id,
				"invalid_role",
				"",
				"role",
				"Choose a session role from %s." % [EXECUTION_ROLES.keys()]
			)
		)
		return null
	var context := SessionContext.new()
	context._profile = resolved.snapshot()
	context._role = session_role
	if not context._assembly.build(
		context,
		context._profile,
		"session",
		context.execution_roles(),
		resolved.modules,
		diagnostics
	):
		context.free()
		return null
	return context


func execution_roles() -> PackedStringArray:
	return PackedStringArray(EXECUTION_ROLES[_role])


func service(capability: String, execution_role: String) -> Node:
	return _assembly.service(capability, execution_role, "session")


func census(module := "") -> ContextCensus:
	var result := _assembly.census(module)
	for child in get_children():
		if child is WorldContext:
			result.include(child.census(module))
	return result


func create_world(
	scene: PackedScene = null, diagnostics: Array[ProfileDiagnostic] = []
) -> WorldContext:
	var root := scene.instantiate() if scene != null else WorldContext.new()
	var world := root as WorldContext
	if world == null:
		diagnostics.append(
			ProfileDiagnostic.error(
				_profile.id, "invalid_world", "", "scene", "Use a scene rooted at WorldContext."
			)
		)
	if world == null or not world._build(self, diagnostics):
		if root != null:
			root.free()
		return null
	add_child(world)
	return world
