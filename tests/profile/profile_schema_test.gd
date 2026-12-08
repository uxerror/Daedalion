extends GdUnitTestSuite

const ROOT := "res://tests/profile/fixtures/"
const MOTOR := "movement.motor"
const MOTION := "movement.motor.step"


func _base() -> GameProfile:
	return load(ROOT + "base_stub.tres").duplicate(true) as GameProfile


func _catalog(profile: GameProfile) -> Dictionary[String, ModuleManifest]:
	var manifests := ModuleCatalog.discover(profile.module_roots, ResolvedProfile.new(), true)
	for id in manifests:
		manifests[id] = manifests[id].duplicate(true)
	return manifests


func test_digest_filters_presentation_settings_and_local_bindings() -> void:
	var profile := _base()
	var initial := Framework.compile(profile)
	var patch := profile.modules[0].settings_patch
	patch.camera_bob = true
	var action := ActionOverride.new()
	action.id = "movement_walk"
	action.context = "actor"
	action.default_bindings = ["Up"]
	profile.actions.append(action)
	var presentation := Framework.compile(profile)
	assert_bool(presentation.is_valid()).is_true()
	assert_array(presentation.action_schema.movement_walk.default_bindings).is_equal(["Up"])
	assert_str(presentation.simulation_digest).is_equal(initial.simulation_digest)
	patch.speed_mps = 6.0
	assert_str(Framework.compile(profile).simulation_digest).is_not_equal(initial.simulation_digest)


func test_schema_identity_content_and_archetypes_participate_in_digest() -> void:
	var profile := _base()
	var manifests := _catalog(profile)
	var original := ProfileCompiler.compile_catalog(profile, manifests).simulation_digest
	var module := manifests[MOTOR]
	module.wire_schemas["movement.motor.command"] = 2
	var wire := ProfileCompiler.compile_catalog(profile, manifests).simulation_digest
	assert_str(wire).is_not_empty().is_not_equal(original)
	module.actions[0].kind = "held"
	var action := ProfileCompiler.compile_catalog(profile, manifests).simulation_digest
	assert_str(action).is_not_empty().is_not_equal(wire)
	module.save = SaveSchema.new()
	module.save.component_key = "movement.motor.state"
	var save := ProfileCompiler.compile_catalog(profile, manifests).simulation_digest
	assert_str(save).is_not_empty().is_not_equal(action)
	profile.content_revision = "stub_2"
	var revision := ProfileCompiler.compile_catalog(profile, manifests).simulation_digest
	assert_str(revision).is_not_empty().is_not_equal(save)
	var archetype := ArchetypeEntry.new()
	archetype.archetype_id = "player"
	archetype.fragments = [MOTOR]
	profile.archetypes.append(archetype)
	(
		assert_str(ProfileCompiler.compile_catalog(profile, manifests).simulation_digest)
		. is_not_empty()
		. is_not_equal(revision)
	)


func test_action_id_clash_blocks_digest() -> void:
	var profile := _base()
	var manifests := _catalog(profile)
	manifests[MOTOR].actions.append(manifests[MOTOR].actions[0])
	var result := ProfileCompiler.compile_catalog(profile, manifests)
	assert_str(result.diagnostics[0].code).is_equal("action_clash")
	assert_str(result.simulation_digest).is_empty()


func test_input_and_contact_need_owner_and_server_for_this_capability() -> void:
	var profile := _base()
	profile.online_policy = OnlinePolicy.new()
	var manifests := _catalog(profile)
	var module := manifests[MOTOR]
	for mode: String in ["Input", "Contact"]:
		module.simulation[MOTION] = mode
		for role: String in ["server", "predicting_owner"]:
			module.provides[0].roles = [
				"offline_authority", "predicting_owner" if role == "server" else "server"
			]
			assert_bool(ProfileCompiler.compile_catalog(profile, manifests).is_valid()).is_true()
			var result := ProfileCompiler.compile_catalog(profile, manifests, "server")
			assert_str(result.diagnostics[0].code).is_equal("online_implementation")
			assert_str(result.diagnostics[0].message).contains("/".join([MOTOR, MOTION, role]))
	module.provides[0].roles = ["offline_authority", "server", "predicting_owner"]
	module.factories.erase("predicting_owner")
	profile.online_policy.required_modes = ["listen"]
	assert_str(ProfileCompiler.compile_catalog(profile, manifests).diagnostics[0].message).contains(
		MOTION + "/predicting_owner"
	)


func test_authority_only_needs_explicit_admission() -> void:
	var profile := _base()
	var manifests := _catalog(profile)
	manifests[MOTOR].simulation[MOTION] = "Commit"
	profile.online_policy = OnlinePolicy.new()
	profile.online_policy.required_modes = ["dedicated"]
	var rejected := ProfileCompiler.compile_catalog(profile, manifests)
	assert_str(rejected.diagnostics[0].code).is_equal("online_policy")
	profile.online_policy.admitted_authority_only_capabilities = [MOTION]
	assert_bool(ProfileCompiler.compile_catalog(profile, manifests).is_valid()).is_true()


func test_constraints_use_semantic_precedence_and_zero_major_caret() -> void:
	assert_bool(ProfileFormat.accepts("1.2.3-rc.2", "<1.2.3-rc.11")).is_true()
	assert_bool(ProfileFormat.accepts("0.3.9", "^0.3.1")).is_true()
	assert_bool(ProfileFormat.accepts("0.4.0", "^0.3.1")).is_false()
	assert_bool(ProfileFormat.accepts("1.2.3+build", "=1.2.3")).is_true()
	assert_bool(ProfileFormat.accepts("1.2.3-01", "*")).is_false()
	assert_bool(ProfileFormat.valid_constraint("~bad")).is_false()


func test_inherited_patch_with_shared_simulation_consumer_and_unknown_key() -> void:
	var profile := _base()
	var manifests := _catalog(profile)
	var stock := ModuleEntry.new()
	stock.module_id = "inventory.stock"
	profile.modules.append(stock)
	var stock_manifest := manifests[stock.module_id]
	stock_manifest.settings_type = manifests[MOTOR].settings_type
	stock_manifest.settings_schema = manifests[MOTOR].settings_schema.duplicate()
	stock_manifest.settings_schema.camera_bob = "simulation"
	var base := ArchetypeEntry.new()
	base.archetype_id = "base"
	base.fragments = [MOTOR]
	base.settings_patch.camera_bob = false
	var child := ArchetypeEntry.new()
	child.archetype_id = "runner"
	child.base_id = base.archetype_id
	child.fragments = [stock.module_id]
	profile.archetypes.assign([base, child])
	var initial := ProfileCompiler.compile_catalog(profile, manifests)
	base.settings_patch.camera_bob = true
	var shared := ProfileCompiler.compile_catalog(profile, manifests)
	base.settings_patch.project_key = "custom"
	var unknown := ProfileCompiler.compile_catalog(profile, manifests)
	for layout in [initial, shared, unknown]:
		assert_bool(layout.is_valid()).is_true()
	assert_str(shared.admission_digest()).is_not_equal(initial.admission_digest())
	assert_str(unknown.admission_digest()).is_not_equal(shared.admission_digest())
