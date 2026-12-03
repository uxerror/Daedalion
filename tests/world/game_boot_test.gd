extends GdUnitTestSuite

const FIXTURES := "res://tests/world/fixtures"
const PROFILE := FIXTURES + "/static_profile.tres"
const MemoryPeer := preload("res://tests/net/memory_peer.gd")

var _roots: Variant
var _network := {}


func before_test() -> void:
	_roots = ProjectSettings.get_setting(BootRequest.PROFILE_ROOTS)
	ProjectSettings.set_setting(BootRequest.PROFILE_ROOTS, PackedStringArray([FIXTURES]))


func after_test() -> void:
	while Framework.session() != null:
		Framework.stop_session(Framework.session())
	ProjectSettings.set_setting(BootRequest.PROFILE_ROOTS, _roots)
	_network.clear()


func _peer(id: int) -> MemoryPeer:
	var peer := MemoryPeer.new()
	peer.id = id
	peer.network = _network
	_network[id] = peer
	return peer


func _listen(session: SessionContext, _request: BootRequest) -> Error:
	WorldAdmission.install(session, _peer(1))
	return OK


func test_static_world_in_each_boot_role(
	flag: String,
	role: String,
	_test_parameters := [
		["", "offline_authority"], ["--game-host", "listen"], ["--game-server", "server"]
	]
) -> void:
	var args := PackedStringArray(
		[
			"--game-profile",
			"static_world",
			"--world-definition",
			"hall",
			"--entry",
			"east",
			"--world",
			"saved_run"
		]
	)
	if not flag.is_empty():
		args.append(flag)
	var request := BootRequest.resolve(args)
	assert_int(request.exit_code).is_zero()
	var boot := auto_free(GameBoot.new()) as GameBoot
	assert_int(boot.start(request, _listen)).is_equal(OK)
	assert_str(boot.session.role).is_equal(role)
	assert_str(boot.world.entry_point.placement_key).is_equal("hall.east")
	assert_int(boot.world.members(&"interaction_target").size()).is_equal(2)
	assert_bool(boot.session.has_node("Control")).is_equal(role != "offline_authority")
	var view_count := boot.session.census("view.indicator")
	if role == "server":
		assert_int(view_count.services + view_count.fragments).is_zero()
		assert_array(boot.session.find_children("*", "Camera3D", true, false)).is_empty()
		assert_array(boot.session.find_children("*", "Control", true, false)).is_empty()
		assert_int(boot.world.render_target_update_mode).is_equal(SubViewport.UPDATE_DISABLED)
	else:
		assert_int(view_count.fragments).is_equal(2)
		assert_bool(boot.world.get_parent() is SubViewportContainer).is_true()
		var camera := boot.world.get_camera_3d()
		assert_object(camera.get_viewport()).is_same(boot.world)
		assert_object(camera.get_world_3d()).is_same(boot.world.world_3d)
		assert_object(camera.get_parent()).is_same(boot.world.entry_point)


func test_two_local_views_keep_their_own_camera_space() -> void:
	var root_space := get_viewport().find_world_3d()
	var first := auto_free(GameBoot.new()) as GameBoot
	var second := auto_free(GameBoot.new()) as GameBoot
	var request := BootRequest.resolve(["--game-profile", PROFILE])
	assert_int(first.start(request, Callable())).is_equal(OK)
	assert_int(second.start(request, Callable())).is_equal(OK)
	assert_object(first.world.get_camera_3d().get_world_3d()).is_not_same(second.world.world_3d)
	assert_object(get_viewport().find_world_3d()).is_same(root_space)


func test_bad_selection_returns_an_actionable_exit_status(
	flag: String,
	value: String,
	_test_parameters := [
		["--game-profile", "res://tests/world/absent.tres"],
		["--world-definition", "absent_world"],
		["--entry", "absent_entry"]
	]
) -> void:
	var args := PackedStringArray(["--game-profile", PROFILE])
	if flag == "--game-profile":
		args[1] = value
	else:
		args.append_array([flag, value])
	var request := BootRequest.resolve(args)
	assert_int(request.exit_code).is_equal(1)
	assert_str(request.diagnostics[0].field).is_equal(flag)
	assert_str(request.diagnostics[0].message).contains(value)
	assert_object(Framework.session()).is_null()


func test_boot_preflight_lists_all_missing_roles_before_transport(
	flag: String, _test_parameters := [["--game-host"], ["--game-server"]]
) -> void:
	var request := BootRequest.resolve(["--game-profile", PROFILE, flag])
	var profile := load(PROFILE).duplicate(true) as GameProfile
	var catalog := ModuleCatalog.discover(profile.module_roots, ResolvedProfile.new())
	var module := catalog["quest.journal"].duplicate(true) as ModuleManifest
	catalog[module.id] = module
	module.simulation["quest.journal.entries"] = "Input"
	module.factories.erase("predicting_owner")
	module.factories.erase("server")
	request.profile = ProfileCompiler.compile_catalog(profile, catalog)
	assert_bool(request.profile.is_valid()).is_true()
	var boot := auto_free(GameBoot.new()) as GameBoot
	assert_int(boot.start(request, _listen)).is_not_equal(OK)
	assert_int(request.diagnostics.size()).is_equal(2)
	assert_str(request.diagnostics[0].message).contains(
		"quest.journal/quest.journal.entries/server"
	)
	assert_str(request.diagnostics[1].message).contains(
		"quest.journal/quest.journal.entries/predicting_owner"
	)
	assert_dict(_network).is_empty()
	assert_object(Framework.session()).is_null()


func test_world_endpoint_uses_the_boot_profile_in_real_rpcs() -> void:
	var request := BootRequest.resolve(["--game-profile", PROFILE, "--game-server"])
	var boot := auto_free(GameBoot.new()) as GameBoot
	assert_int(boot.start(request, _listen)).is_equal(OK)
	var control := boot.session.get_node("Control") as WorldAdmission
	var variant := load(PROFILE).duplicate(true) as GameProfile
	variant.ticks_per_second += 1
	for id in [2, 3]:
		var chosen := request.profile if id == 2 else Framework.compile(variant)
		var client := Framework.start_session(chosen, "client")
		var endpoint := WorldAdmission.install(client, _peer(id))
		var events: Array = []
		endpoint.ready_for_play.connect(func(): events.append("admitted"))
		endpoint.failed.connect(func(reason: String): events.append(reason))
		_network[1].arrivals.append(id)
		_network[id].arrivals.append(1)
		for pass_index in 12:
			control.multiplayer.poll()
			endpoint.multiplayer.poll()
		assert_array(events).contains_exactly(
			["admitted" if id == 2 else "Simulation schema mismatch"]
		)
		assert_bool(control.is_admitted(id)).is_equal(id == 2)
		Framework.stop_session(client)


func test_authority_only_requires_the_module_class_and_profile_opt_in(
	kind: String, _test_parameters := [["Commit"], ["Observed"]]
) -> void:
	var profile := load(PROFILE).duplicate(true) as GameProfile
	var catalog := ModuleCatalog.discover(profile.module_roots, ResolvedProfile.new())
	var journal := catalog["quest.journal"].duplicate(true) as ModuleManifest
	var capability := "quest.journal.entries"
	catalog[journal.id] = journal
	journal.simulation[capability] = kind
	journal.factories.erase("predicting_owner")
	profile.online_policy = OnlinePolicy.new()
	var issues := ProfileOnline.issues(ProfileCompiler.compile_catalog(profile, catalog))
	assert_int(issues.size()).is_equal(1)
	assert_str(issues[0].code).is_equal("online_policy")
	profile.online_policy.admitted_authority_only_capabilities = [capability]
	assert_array(ProfileOnline.issues(ProfileCompiler.compile_catalog(profile, catalog))).is_empty()
	journal.simulation[capability] = "Input"
	issues = ProfileOnline.issues(ProfileCompiler.compile_catalog(profile, catalog))
	assert_str(issues[0].message).contains("quest.journal/quest.journal.entries/predicting_owner")
	journal.simulation.erase(capability)
	assert_bool(ProfileCompiler.compile_catalog(profile, catalog).is_valid()).is_false()
