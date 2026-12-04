extends GdUnitTestSuite

const ROOT := "res://tests/profile/fixtures/"
const MOTOR := "movement.motor"
const SWIM := "movement.swim"
const GRID := "inventory.grid"
const STOCK := "inventory.stock"


func _profile(ids: Array[String]) -> GameProfile:
	var profile := GameProfile.new()
	profile.id = "test"
	profile.standalone_catalog = true
	profile.module_roots = [ROOT + "modules/"]
	for id in ids:
		var entry := ModuleEntry.new()
		entry.module_id = id
		profile.modules.append(entry)
	return profile


func _issue(result: ResolvedProfile, code: String) -> ProfileDiagnostic:
	for diagnostic in result.diagnostics:
		if diagnostic.code == code:
			return diagnostic
	fail("Expected diagnostic %s in %s" % [code, result.diagnostics])
	return ProfileDiagnostic.new()


func test_profiles_include_only_their_dependencies() -> void:
	var corridor := Framework.compile(load(ROOT + "corridor_horror_stub.tres"))
	var outdoors := Framework.compile(load(ROOT + "open_world_stub.tres"))
	assert_bool(corridor.is_valid()).is_true()
	assert_bool(outdoors.is_valid()).is_true()
	assert_array(Array(corridor.modules)).contains_exactly([GRID, MOTOR, "survival.safe_room"])
	assert_array(Array(outdoors.modules)).contains(["economy.trade", SWIM, STOCK, MOTOR])
	assert_dict(corridor.archetype_catalog).contains_keys(["safe_room"])
	assert_str(outdoors.world_defaults.entry_id).is_equal("outdoors")
	assert_array(Array(outdoors.phases_by_role.server.movement)).is_equal([MOTOR])
	assert_array(Array(outdoors.reasons[MOTOR])).contains(["dependency of " + SWIM])


func test_inheritance_patches_defaults_then_base_then_child() -> void:
	var child := load(ROOT + "corridor_horror_stub.tres") as GameProfile
	var base := Framework.compile(child.base_profile)
	var result := Framework.compile(child)
	assert_dict(base.resolved_settings[MOTOR]).is_equal({"speed_mps": 5.0, "camera_bob": false})
	assert_dict(result.resolved_settings[MOTOR]).is_equal({"speed_mps": 3.0, "camera_bob": false})
	assert_dict(Framework.compile(_profile([MOTOR])).resolved_settings[MOTOR]).is_equal(
		{"speed_mps": 4.0, "camera_bob": true}
	)


func test_base_profile_cycle_reports_path() -> void:
	var parent := _profile([])
	var child := _profile([])
	parent.id = "parent"
	child.id = "child"
	child.base_profile = parent
	parent.base_profile = child
	var issue := _issue(Framework.compile(child), "profile_cycle")
	parent.base_profile = null
	assert_str(issue.message).contains("child -> parent -> child")


func test_module_cycle_reports_path() -> void:
	var profile := _profile([SWIM])
	var catalog := ModuleCatalog.discover(profile.module_roots, ResolvedProfile.new(), true)
	catalog[MOTOR] = catalog[MOTOR].duplicate(true)
	catalog[MOTOR].depends[SWIM] = "*"
	var issue := _issue(ProfileCompiler.compile_catalog(profile, catalog), "module_cycle")
	assert_str(issue.message).contains("movement.motor -> movement.swim -> movement.motor")


func test_conflicting_modules_report_both_ids() -> void:
	var issue := _issue(Framework.compile(load(ROOT + "conflicting_modules.tres")), "conflict")
	assert_str(issue.message).contains("survival.safe_room")
	assert_str(issue.message).contains("economy.trade")


func test_single_provider_must_be_unambiguous_within_scope_and_role() -> void:
	var profile := _profile([GRID, STOCK, "survival.safe_room"])
	var issue := _issue(Framework.compile(profile), "double_provider")
	assert_str(issue.message).contains("world/inventory.stock.holdings")
	var choice := ProviderChoice.new()
	choice.scope = "world"
	choice.capability_id = "inventory.stock.holdings"
	choice.implementation_id = GRID
	profile.providers.append(choice)
	var result := Framework.compile(profile)
	assert_bool(result.is_valid()).is_true()
	assert_str(result.providers_by_role.server["world/inventory.stock.holdings"]).is_equal(GRID)


func test_missing_provider_lists_consumer_and_scope() -> void:
	var issue := _issue(Framework.compile(load(ROOT + "missing_provider.tres")), "missing_provider")
	assert_str(issue.module).is_equal("survival.safe_room")
	assert_str(issue.message).contains("world/inventory.stock.holdings")


func test_dependency_version_and_disabled_dependency_are_errors() -> void:
	var profile := _profile([SWIM, MOTOR])
	profile.modules[1].enabled = false
	assert_str(_issue(Framework.compile(profile), "disabled_dependency").module).is_equal(MOTOR)
	profile.modules[1].enabled = true
	profile.modules[1].version_constraint = ">=2.0.0"
	assert_str(_issue(Framework.compile(profile), "version_mismatch").message).contains(">=2.0.0")
	var catalog := ModuleCatalog.discover(profile.module_roots, ResolvedProfile.new(), true)
	catalog[SWIM] = catalog[SWIM].duplicate(true)
	catalog[SWIM].depends[MOTOR] = "<1.0.0"
	profile.modules[1].version_constraint = "*"
	(
		assert_str(
			_issue(ProfileCompiler.compile_catalog(profile, catalog), "version_mismatch").message
		)
		. contains("dependency of movement.swim")
	)


func test_unknown_key_and_wrong_setting_type_name_the_field() -> void:
	var profile := _profile([MOTOR])
	profile.modules[0].settings_patch = {"bad_key": 0, "camera_bob": 1}
	var result := Framework.compile(profile)
	assert_str(_issue(result, "unknown_setting").field).is_equal("bad_key")
	assert_str(_issue(result, "setting_type").field).is_equal("camera_bob")
	assert_str(result.simulation_digest).is_empty()


func test_permutations_preserve_resolved_output_and_digest() -> void:
	var profile := _profile([SWIM, GRID, "survival.safe_room"])
	var first := Framework.compile(profile)
	profile.modules.reverse()
	var second := Framework.compile(profile)
	assert_bool(first.is_valid()).is_true()
	for field: String in [
		"modules",
		"versions",
		"simulation_modules",
		"reasons",
		"resolved_settings",
		"factories_by_role",
		"providers_by_role",
		"capability_schemas",
		"action_schema",
		"save_schemas",
		"wire_schemas",
		"phases_by_role",
		"simulation_digest"
	]:
		assert_that(second.get(field)).is_equal(first.get(field))


func test_disabled_factory_stays_out_of_loader_cache_and_server_excludes_view() -> void:
	var path := ROOT + "swim_stub.tscn"
	assert_bool(ResourceLoader.has_cached(path)).is_false()
	var result := Framework.compile(load(ROOT + "corridor_horror_stub.tres"))
	assert_bool(result.is_valid()).is_true()
	assert_bool(ResourceLoader.has_cached(path)).is_false()
	for paths: PackedStringArray in result.factories_by_role.values():
		assert_bool(path in paths).is_false()
	assert_bool(ROOT + "view_stub.tscn" in result.factories_by_role.server).is_false()
	assert_bool(ROOT + "view_stub.tscn" in result.factories_by_role.local_presentation).is_true()


func test_framework_default_is_lazy_cached_and_explicit_compile_is_independent() -> void:
	var first := Framework.resolved_profile()
	assert_bool(first.is_valid()).is_true()
	assert_bool(first.modules.is_empty()).is_true()
	assert_int(Framework.get_child_count()).is_zero()
	assert_bool(Framework.compile(_profile([MOTOR])) != first).is_true()
	assert_bool(Framework.resolved_profile() == first).is_true()
	assert_object(Framework.session()).is_null()
	assert_object(Framework.world_of(self)).is_null()
