class_name EntityContext
extends Node3D

@export var placement_key: String:
	set(value):
		if _entity_id.is_empty():
			placement_key = value
@export var local_id: String:
	set(value):
		if _entity_id.is_empty():
			local_id = value
@export var archetype_id: String
@export var membership: Array[StringName]
@export_enum("observer", "predicting_owner") var client_role := "observer"

var chart: StateChart
var local_view := true
var world: WorldContext
var session: SessionContext
var entity_id: String:
	get:
		return _entity_id

var settings: Dictionary

var _entity_id: String
var _assembly := ContextAssembly.new()


func _build(context: WorldContext, id: String, diagnostics: Array[ProfileDiagnostic]) -> bool:
	world = context
	session = world.session
	_entity_id = id
	var profile := session._profile
	if session.role == "client" and client_role not in ["observer", "predicting_owner"]:
		diagnostics.append(
			ProfileDiagnostic.error(
				profile.id,
				"invalid_placement",
				"",
				"client_role",
				"Choose observer or predicting_owner for " + id
			)
		)
		return false
	if not profile.archetype_plans.has(archetype_id):
		diagnostics.append(
			ProfileDiagnostic.error(
				profile.id,
				"invalid_placement",
				"",
				"archetype_id",
				"Unknown archetype: " + archetype_id
			)
		)
		return false
	if not world._register(self):
		diagnostics.append(
			ProfileDiagnostic.error(
				profile.id, "invalid_placement", "", "entity_id", "Duplicate placement: " + id
			)
		)
		return false
	var plan := profile.archetype_plans[archetype_id]
	settings = plan.settings.duplicate(true)
	var roles := session.execution_roles()
	if session.role == "client":
		roles = PackedStringArray([client_role, "local_presentation"])
	if not local_view and "local_presentation" in roles:
		roles.remove_at(roles.find("local_presentation"))
	if not plan.chart.is_empty():
		chart = ChartComposer.build(plan.chart)
		add_child(chart)
	if not _assembly.build(
		self, profile, "entity", roles, plan.fragments, diagnostics, world.clock
	):
		world._unregister(self)
		return false
	return true


func service(capability: String, execution_role: String, scope := "entity") -> Node:
	return _assembly.service(capability, execution_role, scope)


func census(module := "") -> ContextCensus:
	return _assembly.census(module, true)


func _exit_tree() -> void:
	if is_instance_valid(world):
		world._unregister(self)
