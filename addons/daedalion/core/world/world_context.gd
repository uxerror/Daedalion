class_name WorldContext
extends SubViewport

var session: SessionContext
var entry_point: Node3D
var local_actor: EntityContext
var clock: SimulationClock
var high_water_mark: int:
	get:
		return _high_water_mark

var _tick_fraction := 0.0
var _high_water_mark := 0
var _entities: Dictionary[String, EntityContext]
var _members: Dictionary[StringName, Array]
var _assembly := ContextAssembly.new()


func _build(context: SessionContext, diagnostics: Array[ProfileDiagnostic]) -> bool:
	session = context
	world_3d = World3D.new()
	if session.role == "server":
		render_target_update_mode = SubViewport.UPDATE_DISABLED
	clock = SimulationClock.new(context._profile)
	if not _assembly.build(
		self,
		context._profile,
		"world",
		context.execution_roles(),
		context._profile.modules,
		diagnostics,
		clock
	):
		return false
	return _build_placements(self, diagnostics)


func _build_placements(parent: Node, diagnostics: Array[ProfileDiagnostic]) -> bool:
	for child in parent.get_children():
		if child is EntityContext:
			if child.placement_key.is_empty() or child.local_id.is_empty():
				diagnostics.append(
					ProfileDiagnostic.error(
						session._profile.id,
						"invalid_placement",
						"",
						"placement_key/local_id",
						"Give both placement keys to " + String(child.name)
					)
				)
				return false
			if not child._build(
				self, placement_id(child.placement_key, child.local_id), diagnostics
			):
				return false
		elif not _build_placements(child, diagnostics):
			return false
	return true


func spawn(
	archetype: String,
	client_role := "observer",
	diagnostics: Array[ProfileDiagnostic] = [],
	local_view := true,
	pose := Transform3D.IDENTITY
) -> EntityContext:
	var member := EntityContext.new()
	member.local_view = local_view
	member.transform = pose
	member.archetype_id = archetype
	member.client_role = client_role
	if not member._build(self, allocate_id(), diagnostics):
		member.free()
		return null
	add_child(member)
	return member


func spawn_player(local: bool, diagnostics: Array[ProfileDiagnostic] = []) -> EntityContext:
	var archetype: String = session._profile.world_defaults.get("actor_archetype", "")
	var actor := spawn(
		archetype, "predicting_owner", diagnostics, local, entry_point.global_transform
	)
	if local:
		local_actor = actor
	return actor


func service(capability: String, execution_role: String) -> Node:
	return _assembly.service(capability, execution_role, "world")


func census(module := "") -> ContextCensus:
	var result := _assembly.census(module)
	for id in _entities:
		result.include(_entities[id].census(module))
	return result


static func placement_id(placement_key: String, local_id: String) -> String:
	return "a:" + JSON.stringify([placement_key, local_id])


func allocate_id() -> String:
	_high_water_mark += 1
	return "r:%d" % _high_water_mark


func entity(id: String) -> EntityContext:
	return _entities.get(id)


func members(tag: StringName) -> Array:
	return _members.get(tag, []).duplicate()


func _register(member: EntityContext) -> bool:
	var id := member.entity_id
	if _entities.has(id):
		return false
	_entities[id] = member
	for tag in member.membership:
		if not _members.has(tag):
			_members[tag] = []
		if member not in _members[tag]:
			_members[tag].append(member)
	return true


func _unregister(member: EntityContext) -> void:
	if _entities.get(member.entity_id) != member:
		return
	_entities.erase(member.entity_id)
	for tag in _members.keys():
		_members[tag].erase(member)
		if _members[tag].is_empty():
			_members.erase(tag)


func _physics_process(delta: float) -> void:
	if clock == null:
		return
	_tick_fraction += delta * clock.ticks_per_second
	var due := floori(_tick_fraction + 1e-9)
	_tick_fraction -= due
	for index in due:
		clock.step()
