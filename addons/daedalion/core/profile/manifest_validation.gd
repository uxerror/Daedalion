@tool
class_name ManifestValidation
extends RefCounted

var _manifest: ModuleManifest
var _result: ResolvedProfile


func _init(manifest: ModuleManifest, result: ResolvedProfile) -> void:
	_manifest = manifest
	_result = result


func _invalid(field: String, expected: String, value: Variant) -> void:
	_result.reject(
		"invalid_manifest", _manifest.id, field, "Expected %s. Check %s." % [expected, str(value)]
	)


func validate() -> void:
	if not ProfileFormat.module_id(_manifest.id):
		_invalid("id", "<domain>.<module>", _manifest.id)
	if not ProfileFormat.semver(_manifest.version):
		_invalid("version", "a semantic version", _manifest.version)
	for dep in _manifest.depends:
		if (
			not ProfileFormat.module_id(dep)
			or not ProfileFormat.valid_constraint(_manifest.depends[dep])
		):
			_invalid("depends", "module ID and semantic version constraint", dep)
	for field: String in ["conflicts", "order"]:
		for item: String in _manifest.get(field):
			if not ProfileFormat.module_id(item):
				_invalid(field, "<domain>.<module>", item)
	for field: String in ["attach", "phases", "reads", "writes"]:
		_names(field, _manifest.get(field))
	for role in _manifest.roles:
		if role not in ModuleManifest.ROLES or _manifest.roles.count(role) != 1:
			_invalid("roles", "distinct known roles", role)
	for category in _manifest.authoring:
		if (
			category
			not in ["component_keys", "shapes", "sockets", "required_refs", "spawn_archetypes"]
		):
			_invalid("authoring", "a known authoring category", category)
		_names("authoring." + category, _manifest.authoring[category])
	_factories()
	_capabilities()
	_schemas()


func _names(field: String, values: PackedStringArray) -> void:
	for value in values:
		if not ProfileFormat.key(value):
			_invalid(field, "a snake_case identifier", value)


func _factories() -> void:
	for role in _manifest.factories:
		if role not in _manifest.roles:
			_invalid("factories", "a declared module role", role)
		for path in _manifest.factories[role]:
			_factory_path(path)
	if not _manifest.presentation.is_empty() and "local_presentation" not in _manifest.roles:
		_invalid("presentation", "the local_presentation role", _manifest.roles)
	for path in _manifest.presentation:
		_factory_path(path)


func _factory_path(path: String) -> void:
	if not ProfileFormat.path(path) or not ResourceLoader.exists(path):
		_invalid("factories", "an existing resource path or UID", path)


func _capabilities() -> void:
	for field: String in ["provides", "requires"]:
		var seen := {}
		for cap: ModuleCapability in _manifest.get(field):
			if cap == null:
				_invalid(field, "a capability declaration", null)
				continue
			var key := cap.scope + "/" + cap.id
			if (
				seen.has(key)
				or not ProfileFormat.contract(cap.id)
				or cap.scope not in ModuleManifest.SCOPES
				or cap.visibility not in ["public", "owner", "authority", "local"]
				or not ProfileFormat.semver(cap.version)
			):
				_invalid(field, "a distinct scoped, versioned capability", key)
			seen[key] = true
			if cap.roles.is_empty():
				_invalid(field, "at least one role for " + cap.id, cap.roles)
			for role in cap.roles:
				if role not in _manifest.roles or cap.roles.count(role) != 1:
					_invalid(field, "distinct declared module roles for " + cap.id, role)
			if (
				field == "provides"
				and _manifest.simulation.get(cap.id, "") not in ModuleManifest.ONLINE_CLASSES
			):
				_invalid(
					"simulation",
					"an explicit online class for " + cap.id,
					_manifest.simulation.get(cap.id)
				)
	for id in _manifest.simulation:
		if not _manifest.provides.any(
			func(cap: ModuleCapability) -> bool: return cap != null and cap.id == id
		):
			_invalid("simulation", "a provided capability", id)


func _schemas() -> void:
	for action in _manifest.actions:
		if not valid_action(action):
			_invalid("actions", "a context, qualified action ID and axis/held/edge kind", action)
	if _manifest.save != null:
		var schema := _manifest.save
		if (
			not ProfileFormat.contract(schema.component_key)
			or schema.scope not in ["world", "sector", "entity", "player_identity"]
			or schema.field_version < 1
		):
			_invalid(
				"save", "scope, component_key and positive field_version", schema.component_key
			)
	for key in _manifest.wire_schemas:
		if not ProfileFormat.contract(key) or _manifest.wire_schemas[key] < 1:
			_invalid("wire_schemas", "schema ID and positive version", key)


static func valid_action(action: ActionSchema) -> bool:
	return (
		action != null
		and valid_bindings(action.id, action.context, action.default_bindings)
		and action.kind in ["axis", "held", "edge"]
	)


static func valid_bindings(id: String, context: String, bindings: PackedStringArray) -> bool:
	return ProfileFormat.action_id(id) and ProfileFormat.key(context) and "" not in bindings


func settings(patch: Dictionary) -> Dictionary:
	var values := {}
	if _manifest.settings_type != null:
		for prop in _manifest.settings_type.get_property_list():
			if (
				(int(prop.usage) & (PROPERTY_USAGE_SCRIPT_VARIABLE | PROPERTY_USAGE_EDITOR))
				!= (PROPERTY_USAGE_SCRIPT_VARIABLE | PROPERTY_USAGE_EDITOR)
			):
				continue
			var key := String(prop.name)
			var value: Variant = _manifest.settings_type.get(key)
			if (
				not ProfileFormat.key(key)
				or not ProfileFormat.scalar(value)
				or _manifest.settings_schema.get(key, "") not in ["simulation", "presentation"]
			):
				_invalid("settings_schema", "a classified exported scalar", key)
			values[key] = value
	for key in _manifest.settings_schema:
		if not values.has(key):
			_invalid("settings_schema", "an exported settings property", key)
	return apply_settings(values, patch)


func apply_settings(values: Dictionary, patch: Dictionary, archetype := "") -> Dictionary:
	var context := " Archetype " + archetype + "." if not archetype.is_empty() else ""
	for key: String in ProfileFormat.sorted_keys(patch):
		# Archetype settings are shared by all fragments, each validates its own keys.
		if not archetype.is_empty() and not values.has(key):
			continue
		if not values.has(key):
			_result.reject(
				"unknown_setting",
				_manifest.id,
				key,
				"Use a declared settings key from %s." % [values.keys()]
			)
		elif typeof(values[key]) != typeof(patch[key]) or not ProfileFormat.scalar(patch[key]):
			_result.reject(
				"setting_type",
				_manifest.id,
				key,
				"Set %s to a finite %s value." % [key, type_string(typeof(values[key]))] + context
			)
		else:
			values[key] = patch[key]
	for key: String in values:
		var message := _manifest.settings_type.setting_error(key, values[key])
		if not message.is_empty():
			_result.reject("setting_range", _manifest.id, key, message + context)
	return values
