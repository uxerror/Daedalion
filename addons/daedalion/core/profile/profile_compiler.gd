@tool
class_name ProfileCompiler
extends RefCounted

var _result := ResolvedProfile.new()
var _catalog: Dictionary[String, ModuleManifest]
var _standalone_catalog := false
var _roots: PackedStringArray
var _entries: Dictionary[String, ModuleEntry]
var _entry_sources: Dictionary[String, String]
var _patches: Dictionary[String, Dictionary]
var _choices: Dictionary[String, String]
var _overrides: Dictionary[String, ActionOverride]
var _policy := OnlinePolicy.new()
var _selected := {}
var _request_role: String


static func compile(profile: GameProfile, role := "offline_authority") -> ResolvedProfile:
	var compiler := ProfileCompiler.new()
	compiler._inherit(profile, role)
	compiler._catalog = ModuleCatalog.discover(
		compiler._roots, compiler._result, compiler._standalone_catalog
	)
	return compiler._resolve()


## Pure resolution against an explicit catalog, e.g. for an unsaved editor preview.
static func compile_catalog(
	profile: GameProfile, catalog: Dictionary[String, ModuleManifest], role := "offline_authority"
) -> ResolvedProfile:
	var compiler := ProfileCompiler.new()
	compiler._inherit(profile, role)
	compiler._catalog = catalog
	return compiler._resolve()


func _inherit(profile: GameProfile, role: String) -> void:
	if profile == null:
		_result.reject("invalid_profile", "", "profile", "Assign a GameProfile resource.")
		return
	_result.id = profile.id
	_result.version = profile.version
	_request_role = role
	if role not in ModuleManifest.ROLES:
		_result.reject("invalid_profile", "", "role", "Choose a declared execution role: " + role)
	for layer in _layers(profile):
		_merge(layer)


func _resolve() -> ResolvedProfile:
	for id: String in ProfileFormat.sorted_keys(_entries):
		var entry := _entries[id]
		if entry.enabled:
			_select(id, "profile " + _entry_sources[id], entry.version_constraint)
		elif _catalog.has(id) and not _patches[id].is_empty():
			ManifestValidation.new(_catalog[id], _result).settings(_patches[id])
	var schedule := ProfileSchedule.new(_catalog, _selected, _result)
	var services := ProfileServices.new(_result, _policy, _choices)
	var digest_settings := {}
	for id in _result.modules:
		var manifest := _catalog[id]
		var validation := ManifestValidation.new(manifest, _result)
		validation.validate()
		_result.versions[id] = manifest.version
		for other in manifest.conflicts:
			if _selected.has(other):
				_result.reject(
					"conflict", id, "conflicts", "Disable either %s or %s." % [id, other]
				)
		var values := validation.settings(_patches.get(id, {}))
		_validate_settings_modules(manifest, values, _result.modules)
		_result.resolved_settings[id] = values
		if manifest.roles != PackedStringArray(["local_presentation"]):
			_result.simulation_modules.append(id)
			var relevant := {}
			for key in values:
				if manifest.settings_schema.get(key) == "simulation":
					relevant[key] = values[key]
			digest_settings[id] = [manifest.version, relevant]
			_result.simulation_settings[id] = relevant
		services.collect(manifest)
	services.compile_actions()
	services.bind(_catalog, _overrides, _request_role)
	schedule.compile_phases()
	_validate_archetypes()
	var player: String = _result.world_defaults.get("actor_archetype", "")
	if player.is_empty():
		_validate_value_count("default", _result.modules)
	elif not _result.archetype_plans.has(player):
		_result.reject(
			"invalid_profile", "", "actor_archetype", "Declare the player archetype " + player
		)
	if _result.archetype_catalog.is_empty():
		ChartComposer.compile(_result.id, _result.modules, _catalog, _result)
	if _result.is_valid():
		_result.simulation_digest = services.digest(digest_settings, _digest_archetypes())
	_result.diagnostics.sort_custom(
		func(a: ProfileDiagnostic, b: ProfileDiagnostic) -> bool: return str(a) < str(b)
	)
	return _result


## A patch can be inherited by a descendant with different fragment owners.
## Remove an authored key only when all its actual consumers classify it as presentation.
func _digest_archetypes() -> Dictionary:
	var catalog := _result.archetype_catalog.duplicate(true)
	var presentation_only := {}
	for id in _result.archetype_plans:
		var plan := _result.archetype_plans[id]
		for key: String in plan.settings:
			var source := id
			while not catalog[source].settings.has(key):
				source = catalog[source].base
			if not presentation_only.has(source):
				presentation_only[source] = {}
			var flags: Dictionary = presentation_only[source]
			for fragment: String in plan.fragments:
				var schema := _catalog[fragment].settings_schema
				if schema.has(key):
					flags[key] = flags.get(key, true) and schema[key] == "presentation"
	for source: String in presentation_only:
		for key: String in presentation_only[source]:
			if presentation_only[source][key]:
				catalog[source].settings.erase(key)
	return catalog


func _layers(profile: GameProfile) -> Array[GameProfile]:
	var layers: Array[GameProfile] = []
	var ids := PackedStringArray()
	while profile != null:
		if profile in layers:
			var cycle := ids.slice(layers.find(profile))
			cycle.append(profile.id)
			_result.reject(
				"profile_cycle",
				"",
				"base_profile",
				"Break the inheritance cycle: " + " -> ".join(cycle)
			)
			return []
		layers.append(profile)
		ids.append(profile.id)
		profile = profile.base_profile
	layers.reverse()
	return layers


func _merge(layer: GameProfile) -> void:
	if layer.ticks_per_second < 0:
		_result.reject(
			"invalid_profile", "", "ticks_per_second", "Use a positive rate or zero to inherit."
		)
	elif layer.ticks_per_second > 0:
		_result.ticks_per_second = layer.ticks_per_second
	if not ProfileFormat.key(layer.id) or not ProfileFormat.semver(layer.version):
		_result.reject(
			"invalid_profile",
			"",
			"id/version",
			"Give layer %s a snake_case ID and semantic version." % layer.id
		)
	var seen := {}
	for entry in layer.modules:
		if (
			entry == null
			or not ProfileFormat.module_id(entry.module_id)
			or not ProfileFormat.valid_constraint(entry.version_constraint)
		):
			_result.reject(
				"invalid_profile",
				"",
				"modules",
				"Set a module ID and version constraint in " + layer.id
			)
			continue
		var id := entry.module_id
		if not _unique(seen, "modules", id):
			continue
		_entries[id] = entry
		_entry_sources[id] = layer.id
		if not _patches.has(id):
			_patches[id] = {}
		_patches[id].merge(entry.settings_patch, true)
	for choice in layer.providers:
		if (
			choice == null
			or choice.scope not in ModuleManifest.SCOPES
			or not ProfileFormat.contract(choice.capability_id)
			or not ProfileFormat.module_id(choice.implementation_id)
		):
			_result.reject(
				"invalid_profile",
				"",
				"providers",
				"Specify scope, capability and implementation in " + layer.id
			)
		elif _unique(seen, "providers", choice.scope + "/" + choice.capability_id):
			_choices[choice.scope + "/" + choice.capability_id] = choice.implementation_id
	for action in layer.actions:
		if (
			action == null
			or not ManifestValidation.valid_bindings(
				action.id, action.context, action.default_bindings
			)
		):
			_result.reject(
				"invalid_profile", "", "actions", "Set a valid action override in " + layer.id
			)
		elif _unique(seen, "actions", action.id):
			_overrides[action.id] = action
	for entry in layer.archetypes:
		_merge_archetype(entry, seen)
	for key in layer.world_defaults:
		if (
			key not in ["world_definition_id", "entry_id", "residency_policy_id", "actor_archetype"]
			or not ProfileFormat.key(layer.world_defaults[key])
		):
			_result.reject("invalid_profile", "", "world_defaults", "Check world default " + key)
	_result.world_defaults.merge(layer.world_defaults, true)
	for key in layer.collision_rules:
		if not ProfileFormat.key(key) or not ProfileFormat.key(layer.collision_rules[key]):
			_result.reject(
				"invalid_profile",
				"",
				"collision_rules",
				"Use stable identifiers for collision rule " + key
			)
	_result.collision_rules.merge(layer.collision_rules, true)
	if not layer.content_revision.is_empty():
		_result.content_revision = layer.content_revision
	if layer.online_policy != null:
		_policy = layer.online_policy
	_standalone_catalog = _standalone_catalog or layer.standalone_catalog
	_roots.append_array(layer.module_roots)


func _unique(seen: Dictionary, field: String, key: String) -> bool:
	var qualified := field + "/" + key
	if seen.has(qualified):
		_result.reject("duplicate_entry", "", field, "Keep one entry per layer for " + key)
		return false
	seen[qualified] = true
	return true


func _merge_archetype(entry: ArchetypeEntry, seen: Dictionary) -> void:
	if entry == null or not ProfileFormat.key(entry.archetype_id):
		_result.reject("invalid_profile", "", "archetypes", "Give the archetype a snake_case ID.")
		return
	if not _unique(seen, "archetypes", entry.archetype_id):
		return
	var fragments := entry.fragments.duplicate()
	fragments.sort()
	for id in fragments:
		if not ProfileFormat.module_id(id):
			_result.reject(
				"invalid_profile",
				id,
				"fragments",
				"Use a module ID for archetype " + entry.archetype_id
			)
	for key in entry.settings_patch:
		if not ProfileFormat.key(key) or not ProfileFormat.scalar(entry.settings_patch[key]):
			_result.reject(
				"invalid_profile",
				"",
				"archetypes",
				"Use a named scalar setting for " + entry.archetype_id
			)
	_result.archetype_catalog[entry.archetype_id] = {
		"base": entry.base_id,
		"fragments": Array(fragments),
		"settings": entry.settings_patch.duplicate(true)
	}


func _validate_archetypes() -> void:
	for id in _result.archetype_catalog:
		for module: String in _result.archetype_catalog[id].fragments:
			if not _selected.has(module):
				_result.reject(
					"invalid_profile", module, "fragments", "Enable the fragment used by " + id
				)
		var visited := PackedStringArray()
		var base := id
		while not base.is_empty():
			if base in visited:
				visited.append(base)
				_result.reject(
					"archetype_cycle",
					"",
					"base_id",
					"Break the archetype cycle: " + " -> ".join(visited)
				)
				break
			if not _result.archetype_catalog.has(base):
				_result.reject(
					"invalid_profile",
					"",
					"base_id",
					"Declare base archetype " + base + " for " + id
				)
				break
			visited.append(base)
			base = _result.archetype_catalog[base].base
		if base.is_empty():
			_compile_archetype(id, visited)


func _compile_archetype(id: String, lineage: PackedStringArray) -> void:
	lineage.reverse()
	var settings := {}
	var requested := PackedStringArray()
	for ancestor in lineage:
		var entry := _result.archetype_catalog[ancestor]
		settings.merge(entry.settings, true)
		requested.append_array(entry.fragments)
	var fragments := PackedStringArray()
	for module in _result.modules:
		if module not in requested:
			continue
		var attach := _catalog[module].attach
		if (
			not attach.is_empty()
			and not Array(lineage).any(func(key: String) -> bool: return key in attach)
		):
			_result.reject(
				"invalid_attachment", module, "attach", "Allow attachment to archetype " + id
			)
		fragments.append(module)
	for module in fragments:
		_validate_fragment_services(id, _catalog[module], fragments)
		var values := _result.resolved_settings[module].duplicate()
		ManifestValidation.new(_catalog[module], _result).apply_settings(values, settings, id)
		_validate_settings_modules(_catalog[module], values, fragments, id)
	_validate_value_count(id, fragments)
	var chart := ChartComposer.compile(id, fragments, _catalog, _result)
	_result.archetype_plans[id] = {"fragments": fragments, "settings": settings, "chart": chart}


func _validate_value_count(archetype: String, fragments: PackedStringArray) -> void:
	var count := 0
	for wire: int in ProfileFormat.sorted_keys(_result.checkpoint_schema):
		var row := _result.checkpoint_schema[wire]
		if row.kind != "value" or row.module not in fragments:
			continue
		count += 1
		if count > OwnerCheckpointCodec.MAX_RECORDS:
			_result.reject(
				"checkpoint_owner",
				row.module,
				"checkpoint_records",
				(
					"Archetype %s exceeds %d value records at %s."
					% [archetype, OwnerCheckpointCodec.MAX_RECORDS, row.id]
				)
			)
			return


func _validate_fragment_services(
	archetype: String, manifest: ModuleManifest, fragments: PackedStringArray
) -> void:
	for requirement in manifest.requires:
		if requirement == null or requirement.scope not in ["entity", "local_view"]:
			continue
		var key := requirement.scope + "/" + requirement.id
		for role in requirement.roles:
			var providers: Dictionary = _result.providers_by_role.get(role, {})
			var provider: String = providers.get(key, "")
			if not provider.is_empty() and provider not in fragments:
				_result.reject(
					"missing_provider",
					manifest.id,
					"fragments",
					"Archetype %s requires %s from %s for %s." % [archetype, key, provider, role]
				)


func _select(id: String, reason: String, constraint: String) -> void:
	if not _catalog.has(id):
		_result.reject(
			"missing_module",
			id,
			"modules",
			"Install the module required by " + reason + " or correct its root."
		)
		return
	if _entries.has(id) and not _entries[id].enabled:
		_result.reject(
			"disabled_dependency", id, "enabled", "Enable the dependency required by " + reason
		)
		return
	var manifest := _catalog[id]
	if not ProfileFormat.accepts(manifest.version, constraint):
		_result.reject(
			"version_mismatch",
			id,
			"version",
			"%s requires %s. Installed version is %s." % [reason, constraint, manifest.version]
		)
	var reasons: PackedStringArray = _result.reasons.get(id, PackedStringArray())
	if reason not in reasons:
		reasons.append(reason)
		reasons.sort()
		_result.reasons[id] = reasons
	if _selected.has(id):
		return
	_selected[id] = true
	for dep: String in ProfileFormat.sorted_keys(manifest.depends):
		_select(dep, "dependency of " + id, manifest.depends[dep])


func _validate_settings_modules(
	manifest: ModuleManifest, values: Dictionary, modules: PackedStringArray, archetype := ""
) -> void:
	if manifest.settings_type:
		for required in manifest.settings_type.required_modules(values):
			if required not in modules:
				_result.reject(
					"missing_module",
					manifest.id,
					"settings",
					(
						"Enable %s for the selected settings%s."
						% [required, " on " + archetype if archetype else ""]
					)
				)
