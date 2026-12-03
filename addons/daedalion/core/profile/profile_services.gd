@tool
class_name ProfileServices
extends RefCounted

var _result: ResolvedProfile
var _policy: OnlinePolicy
var _choices: Dictionary[String, String]
var _offers := {}
var _writers := {}
var _action_origins := {}
var _wire_origins := {}


func _init(
	result: ResolvedProfile, policy: OnlinePolicy, choices: Dictionary[String, String]
) -> void:
	_result = result
	_policy = policy
	_choices = choices
	for scope: String in ModuleManifest.SCOPES:
		_result.scoped_factories[scope] = []
	for role: String in ModuleManifest.ROLES:
		_offers[role] = {}
		_result.factories_by_role[role] = PackedStringArray()
		_result.providers_by_role[role] = {}
		_result.phases_by_role[role] = {}
		_result.presentation_modules_by_role[role] = PackedStringArray()


func collect(manifest: ModuleManifest) -> void:
	for role in manifest.roles:
		if role not in ModuleManifest.ROLES:
			continue
		var paths: PackedStringArray = manifest.factories.get(role, PackedStringArray()).duplicate()
		if role == "local_presentation":
			paths.append_array(manifest.presentation)
			_result.presentation_modules_by_role[role].append(manifest.id)
		_result.factories_by_role[role].append_array(paths)
		_collect_factories(manifest, role, paths)
		for phase in manifest.phases:
			var handlers: PackedStringArray = _result.phases_by_role[role].get(
				phase, PackedStringArray()
			)
			handlers.append(manifest.id)
			_result.phases_by_role[role][phase] = handlers
			for field in manifest.writes:
				var address := "/".join([role, phase, field])
				if _writers.has(address):
					_result.reject(
						"duplicate_writer",
						manifest.id,
						"writes",
						(
							"Assign one writer to %s (also written by %s)."
							% [address, _writers[address]]
						)
					)
				_writers[address] = manifest.id
	for cap in manifest.provides:
		if cap == null:
			continue
		var key := cap.scope + "/" + cap.id
		var roles := cap.roles.duplicate()
		roles.sort()
		_result.capability_schemas[manifest.id + "/" + key] = {
			"version": cap.version,
			"visibility": cap.visibility,
			"roles": Array(roles),
			"class": manifest.simulation.get(cap.id, "")
		}
		for role in roles:
			if not _offers.has(role):
				continue
			if not _offers[role].has(key):
				_offers[role][key] = {}
			_offers[role][key][manifest.id] = cap.version
	for action in manifest.actions:
		if action == null:
			continue
		if _action_origins.has(action.id):
			_result.reject(
				"action_clash",
				manifest.id,
				"actions",
				"Rename %s, already declared by %s." % [action.id, _action_origins[action.id]]
			)
		_action_origins[action.id] = manifest.id
		_result.action_schema[action.id] = {
			"kind": action.kind,
			"context": action.context,
			"default_bindings": Array(action.default_bindings)
		}
	if manifest.save != null:
		var schema := manifest.save
		if _result.save_schemas.has(schema.component_key):
			_result.reject(
				"schema_clash",
				manifest.id,
				"save",
				"Assign a distinct component key: " + schema.component_key
			)
		_result.save_schemas[schema.component_key] = {
			"module": manifest.id, "scope": schema.scope, "version": schema.field_version
		}
	for id in manifest.wire_schemas:
		if _result.wire_schemas.has(id):
			_result.reject(
				"schema_clash",
				manifest.id,
				"wire_schemas",
				"Assign a distinct wire schema ID: " + id
			)
		_result.wire_schemas[id] = manifest.wire_schemas[id]
		_wire_origins[id] = manifest.id


func _collect_factories(manifest: ModuleManifest, role: String, paths: PackedStringArray) -> void:
	var scopes := {}
	for cap in manifest.provides:
		if cap != null and role in cap.roles:
			if not scopes.has(cap.scope):
				scopes[cap.scope] = []
			scopes[cap.scope].append(cap.id)
	for path in paths:
		var scope := manifest.factory_scopes.get(path, "") as String
		if scope.is_empty():
			if scopes.size() > 1:
				_result.reject(
					"invalid_manifest", manifest.id, "factory_scopes", "Assign a scope to " + path
				)
				continue
			scope = "entity" if scopes.is_empty() else scopes.keys()[0]
		if scope == "local_view" and role != "local_presentation":
			_result.reject(
				"invalid_manifest",
				manifest.id,
				"factory_scopes",
				"Use local_presentation for local_view factory " + path
			)
			continue
		if not _result.scoped_factories.has(scope):
			_result.reject(
				"invalid_manifest", manifest.id, "factory_scopes", "Unknown scope for " + path
			)
			continue
		_result.scoped_factories[scope].append(
			{
				"scope": scope,
				"module": manifest.id,
				"role": role,
				"path": path,
				"capabilities": scopes.get(scope, [])
			}
		)


func bind(
	catalog: Dictionary[String, ModuleManifest],
	overrides: Dictionary[String, ActionOverride],
	request_role: String
) -> void:
	var online := request_role in ["server", "predicting_owner", "observer"]
	for mode in _policy.required_modes:
		if mode in ["listen", "dedicated"]:
			online = true
		elif mode != "offline":
			_result.reject(
				"invalid_profile",
				"",
				"online_policy",
				"Choose offline, listen or dedicated instead of " + mode
			)
	for id in _policy.admitted_authority_only_capabilities:
		if not ProfileFormat.contract(id):
			_result.reject(
				"invalid_profile", "", "online_policy", "Use a capability ID instead of " + id
			)
	var matched_choices := {}
	for role: String in ModuleManifest.ROLES:
		for key: String in _offers[role]:
			var candidates: Dictionary = _offers[role][key]
			var selected: String = _choices.get(key, "")
			if selected in candidates:
				matched_choices[key] = true
			elif not selected.is_empty() or candidates.size() != 1:
				continue
			else:
				selected = candidates.keys()[0]
			_result.providers_by_role[role][key] = selected
	for key in _choices:
		if not matched_choices.has(key):
			_result.reject(
				"missing_provider",
				_choices[key],
				"providers",
				"Enable the selected provider of " + key
			)
	for id in _result.modules:
		var manifest := catalog[id]
		for cap in manifest.requires:
			if cap != null:
				_require(id, cap)
		if online:
			_check_online(manifest)
	for id in overrides:
		var action := overrides[id]
		if not _result.action_schema.has(id) or _result.action_schema[id].context != action.context:
			_result.reject(
				"invalid_override",
				"",
				"actions",
				"Override bindings of an enabled action with matching context: " + id
			)
		else:
			_result.action_schema[id].default_bindings = Array(action.default_bindings)


func _require(id: String, cap: ModuleCapability) -> void:
	var key := cap.scope + "/" + cap.id
	for role in cap.roles:
		if not _offers.has(role):
			continue
		var candidates: Dictionary = _offers[role].get(key, {})
		var selected: String = _result.providers_by_role[role].get(key, "")
		if candidates.size() > 1 and not _choices.has(key):
			_result.reject(
				"double_provider",
				id,
				"providers",
				(
					"Select one provider for %s/%s from %s."
					% [key, role, ProfileFormat.sorted_keys(candidates)]
				)
			)
		elif candidates.get(selected, "") != cap.version:
			_result.reject(
				"missing_provider",
				id,
				"requires",
				"Enable a provider for %s@%s/%s." % [key, cap.version, role]
			)


func _check_online(manifest: ModuleManifest) -> void:
	for cap in manifest.provides:
		if cap == null:
			continue
		var mode: String = manifest.simulation.get(cap.id, "")
		var required: Array = []
		if mode in ["Input", "Contact"]:
			required = ["server", "predicting_owner"]
		elif mode in ["Commit", "Observed"]:
			if cap.id not in _policy.admitted_authority_only_capabilities:
				_result.reject(
					"online_policy",
					manifest.id,
					"online_policy",
					"Admit the declared %s capability %s explicitly." % [mode, cap.id]
				)
			required = ["server"]
		for role: String in required:
			var paths: PackedStringArray = manifest.factories.get(role, PackedStringArray())
			var implemented := (
				not paths.is_empty()
				and Array(paths).all(func(path: String) -> bool: return ResourceLoader.exists(path))
			)
			if role not in cap.roles or not implemented:
				_result.reject(
					"online_implementation",
					manifest.id,
					"factories",
					"Implement %s/%s/%s for %s." % [manifest.id, cap.id, role, mode]
				)


func digest(settings: Dictionary) -> String:
	var actions := {}
	for id in _result.action_schema:
		if _action_origins[id] in settings:
			actions[id] = [
				_action_origins[id],
				_result.action_schema[id].kind,
				_result.action_schema[id].context
			]
	var wire := {}
	for id in _result.wire_schemas:
		wire[id] = [_wire_origins[id], _result.wire_schemas[id]]
	var capabilities := {}
	for key in _result.capability_schemas:
		var schema := _result.capability_schemas[key]
		if schema["class"] not in ["local_only", "transient"]:
			capabilities[key] = schema
	var providers := {}
	for role in _result.providers_by_role:
		if role != "local_presentation":
			for key: String in _result.providers_by_role[role]:
				var id: String = _result.providers_by_role[role][key]
				if capabilities.has(id + "/" + key):
					providers[role + "/" + key] = id
	var handshake := {
		"format": 1,
		"modules": settings,
		"actions": actions,
		"save": _result.save_schemas,
		"wire": wire,
		"capabilities": capabilities,
		"providers": providers,
		"archetypes": _result.archetype_catalog,
		"content_revision": _result.content_revision,
		"world_defaults": _result.world_defaults,
		"collision_rules": _result.collision_rules,
	}
	if _result.ticks_per_second != ResolvedProfile.DEFAULT_TICKS_PER_SECOND:
		handshake["ticks_per_second"] = _result.ticks_per_second
	return JSON.stringify(handshake, "", true, true).sha256_text()
