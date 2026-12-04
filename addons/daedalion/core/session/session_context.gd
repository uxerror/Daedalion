class_name SessionContext
extends Node

signal world_entered(world: WorldContext)
signal peer_admitted(peer: int)
signal peer_left(peer: int)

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
var _worlds: Array[WorldContext] = []
var _dispatching := false


class PhysicsDispatchEnd:
	extends Node
	var context: SessionContext

	func _physics_process(_delta: float) -> void:
		context._dispatching = false


func _init() -> void:
	# Keep the session's callbacks together, separate from other sessions and
	# SceneTree.physics_frame listeners. All module callbacks run on the main thread.
	process_thread_group = Node.PROCESS_THREAD_GROUP_MAIN_THREAD
	process_physics_priority = -2147483648
	var end := PhysicsDispatchEnd.new()
	end.context = self
	end.process_physics_priority = 2147483647
	add_child(end, false, Node.INTERNAL_MODE_BACK)


func _physics_process(_delta: float) -> void:
	_dispatching = true


func in_tick() -> bool:
	if _dispatching and Engine.is_in_physics_frame():
		return true
	for world in _worlds:
		if world.clock.is_stepping:
			return true
	return false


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
	if session_role in ["server", "listen"]:
		var missing := ProfileOnline.issues(resolved)
		if not missing.is_empty():
			diagnostics.append_array(missing)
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
	for world in _worlds:
		result.include(world.census(module))
	return result


func create_world(
	scene: PackedScene = null, diagnostics: Array[ProfileDiagnostic] = [], display := false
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
	_worlds.append(world)
	world.tree_exiting.connect(_worlds.erase.bind(world), CONNECT_ONE_SHOT)
	if display and _role in ["offline_authority", "listen", "client"]:
		var view := SubViewportContainer.new()
		view.stretch = true
		view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(view)
		view.add_child(world)
	else:
		add_child(world)
	return world
