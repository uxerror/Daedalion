extends "memory_session_suite.gd"

const PROFILE := "res://tests/profile/fixtures/base_stub.tres"
const EXTRA := "inventory.stock"


func _profile() -> GameProfile:
	return load(PROFILE).duplicate(true) as GameProfile


func _enable_stock(profile: GameProfile) -> void:
	var entry := ModuleEntry.new()
	entry.module_id = EXTRA
	profile.modules.append(entry)


func test_profile_handshake(
	change: String,
	expected: String,
	_test_parameters := [
		["same", ""],
		["presentation", ""],
		["simulation", "movement.motor: settings differ"],
		["missing", "inventory.stock: missing on client"],
		["extra", "inventory.stock: extra on client"],
		["version", "movement.motor: version differs"],
		["protocol", "Protocol version mismatch"]
	]
) -> void:
	var server_profile := _profile()
	var client_profile := _profile()
	match change:
		"presentation":
			client_profile.modules[0].settings_patch.camera_bob = true
		"simulation":
			client_profile.modules[0].settings_patch.speed_mps = 7.0
		"missing":
			_enable_stock(server_profile)
		"extra":
			_enable_stock(client_profile)
	var server := _branch(1)
	var client := _branch(2)
	assert_int(server.start_server({"save_dir": create_temp_dir("admission")})).is_equal(OK)
	assert_str(server._session.game_profile.id).is_equal("demo_full")
	server._session.game_profile = Framework.compile(server_profile)
	var reasons: Array[String] = []
	var differences: Array[String] = []
	client.session_failed.connect(func(reason: String): reasons.append(reason))
	assert_int(client.join("memory", 1961)).is_equal(OK)
	var endpoint := client._session
	var catalog := ModuleCatalog.discover(
		client_profile.module_roots, ResolvedProfile.new(), client_profile.standalone_catalog
	)
	if change == "version":
		var motor := catalog["movement.motor"].duplicate(true) as ModuleManifest
		motor.version = "1.1.0"
		catalog[motor.id] = motor
	endpoint.game_profile = ProfileCompiler.compile_catalog(client_profile, catalog)
	assert_bool(endpoint.game_profile.is_valid()).is_true()
	endpoint.admission_difference.connect(func(detail: String): differences.append(detail))
	if change == "protocol":
		client.multiplayer.connected_to_server.disconnect(endpoint._connected)
		client.multiplayer.connected_to_server.connect(
			func():
				endpoint._hello.rpc_id(
					1, 29, endpoint.config.content_version, "", endpoint._schema_digest()
				),
			CONNECT_ONE_SHOT
		)
	_pump()
	if expected.is_empty():
		assert_array(reasons).is_empty()
		assert_array(differences).is_empty()
		assert_int(server.players().size()).is_equal(1)
		assert_str(client.local_player_id()).is_not_empty()
	elif change == "protocol":
		assert_array(reasons).contains_exactly([expected])
		assert_array(differences).is_empty()
	else:
		assert_array(reasons).contains_exactly(["Simulation schema mismatch"])
		assert_array(differences).contains_exactly([expected])
		assert_array(server.players()).is_empty()


func test_manifest_bounds_keep_unknown_tail_out_of_diff() -> void:
	var profile := ResolvedProfile.new()
	for i in range(300, -1, -1):
		var id := "test.module_%03d" % i
		profile.simulation_modules.append(id)
		profile.versions[id] = "1.0.0"
		profile.simulation_settings[id] = {}
	var payload := AdmissionManifest.describe(profile)
	assert_bool(payload.complete).is_false()
	assert_int(payload.rows.size()).is_equal(256)
	assert_str(payload.rows[0]).starts_with("test.module_000@1.0.0 ")
	assert_array(Array(AdmissionManifest.differences(profile, payload))).contains_exactly(
		["server module list truncated"]
	)


func test_project_ground_choices_survive_listen_and_client_attachment() -> void:
	var profile := GameProfile.new()
	profile.id = "runner_project"
	var slide := ModuleEntry.new()
	slide.module_id = "movement.slide"
	slide.enabled = false
	var sprint := ModuleEntry.new()
	sprint.module_id = "movement.sprint"
	sprint.settings_patch.sprinting_speed = 10.25
	profile.modules.assign([sprint, slide])
	var child := GameProfile.new()
	child.base_profile = profile
	child.id = "runner_child"
	var path := create_temp_dir("profile").path_join("runner.tres")
	assert_int(ResourceSaver.save(child, path)).is_equal(OK)
	var original: Variant = ProjectSettings.get_setting(Framework.PROFILE_SETTING)
	ProjectSettings.set_setting(Framework.PROFILE_SETTING, path)
	var server := _branch(1)
	var client := _branch(2)
	assert_int(server.host({"save_dir": create_temp_dir("runner_host")})).is_equal(OK)
	assert_int(client.join("memory", 1961)).is_equal(OK)
	ProjectSettings.set_setting(Framework.PROFILE_SETTING, original)
	_pump()
	assert_str(client.local_player_id()).is_not_empty()
	for branch in [server, client]:
		var layout: ResolvedProfile = branch._session.game_profile
		assert_str(layout.id).is_equal(child.id)
		assert_bool(layout.is_valid()).is_true()
		assert_bool(layout.modules.has("movement.slide")).is_false()
		assert_bool(layout.checkpoint_schema.has(13)).is_false()
		assert_bool(layout.modules.has("movement.legacy_locomotion")).is_true()
		assert_bool(layout.modules.has("movement.landing")).is_true()
		assert_float(layout.actor_settings(&"movement.sprint", "").sprinting_speed).is_equal(10.25)
	assert_str(server._session.game_profile.admission_digest()).is_equal(
		client._session.game_profile.admission_digest()
	)
	assert_str(server._session.game_profile.simulation_digest).is_equal(
		client._session.game_profile.simulation_digest
	)


func _roll_profile(location: String, clip: String, duration: int) -> String:
	var profile := GameProfile.new()
	profile.id = "runner"
	var entry := ModuleEntry.new()
	entry.module_id = "movement.landing"
	profile.modules.append(entry)
	var base := ArchetypeEntry.new()
	base.archetype_id = "base"
	base.fragments = PackedStringArray(["input.actor", "movement.motor", "movement.landing"])
	var child := ArchetypeEntry.new()
	child.archetype_id = "runner"
	child.base_id = base.archetype_id
	profile.archetypes.assign([base, child])
	var patch := entry.settings_patch
	if location == "archetype":
		patch = child.settings_patch
	elif location == "inherited":
		patch = base.settings_patch
	patch.roll_animation_player = clip
	patch.roll_duration_ticks = duration
	var path := create_temp_dir("roll_" + clip).path_join("runner.tres")
	assert_int(ResourceSaver.save(profile, path)).is_equal(OK)
	return path


func test_roll_settings_in_peer_admission(
	location: String,
	duration: int,
	_test_parameters := [
		["module", 60],
		["module", 61],
		["archetype", 60],
		["archetype", 61],
		["inherited", 60],
		["inherited", 61]
	]
) -> void:
	var server := _branch(1)
	var client := _branch(2)
	var reasons: Array[String] = []
	client.session_failed.connect(reasons.append)
	var original: Variant = ProjectSettings.get_setting(Framework.PROFILE_SETTING)
	ProjectSettings.set_setting(Framework.PROFILE_SETTING, _roll_profile(location, "Clips", 60))
	assert_int(server.start_server({"save_dir": create_temp_dir("roll_host")})).is_equal(OK)
	ProjectSettings.set_setting(
		Framework.PROFILE_SETTING, _roll_profile(location, "Animations", duration)
	)
	assert_int(client.join("memory", 1961)).is_equal(OK)
	ProjectSettings.set_setting(Framework.PROFILE_SETTING, original)
	var host_layout := server._session.game_profile
	var peer_layout := client._session.game_profile
	assert_bool(host_layout.is_valid() and peer_layout.is_valid()).is_true()
	(
		assert_str(host_layout.actor_settings(&"movement.landing", "runner").roll_animation_player)
		. is_equal("Clips")
	)
	(
		assert_str(peer_layout.actor_settings(&"movement.landing", "runner").roll_animation_player)
		. is_equal("Animations")
	)
	var admit := duration == 60
	assert_bool(host_layout.admission_digest() == peer_layout.admission_digest()).is_equal(admit)
	_pump()
	assert_int(server.players().size()).is_equal(1 if admit else 0)
	if admit:
		assert_str(client.local_player_id()).is_not_empty()
		assert_array(reasons).is_empty()
	else:
		assert_array(reasons).contains_exactly(["Simulation schema mismatch"])


func _stripped_profile_path(disable_slide: bool) -> String:
	var project := GameProfile.new()
	project.id = "stripped"
	for id: String in ["movement.posture", "movement.slide"]:
		if id == "movement.slide" and not disable_slide:
			continue
		var entry := ModuleEntry.new()
		entry.module_id = id
		entry.enabled = false
		project.modules.append(entry)
	var path := create_temp_dir("stripped_" + str(disable_slide)).path_join("profile.tres")
	assert_int(ResourceSaver.save(project, path)).is_equal(OK)
	return path


func test_invalid_ground_composition_fails_before_publication(
	listen: bool, _test_parameters := [[true], [false]]
) -> void:
	var original: Variant = ProjectSettings.get_setting(Framework.PROFILE_SETTING)
	var invalid := _stripped_profile_path(false)
	var valid := _stripped_profile_path(true)
	var server := _branch(1)
	var client := _branch(2)
	var session_ready_events: Array[bool] = []
	var reasons: Array[String] = []
	server.session_ready.connect(func(): session_ready_events.append(true))
	server.session_failed.connect(reasons.append)
	var config := {"save_dir": create_temp_dir("retry_world"), "level_residency": "stream"}
	var previous_peer := server.multiplayer.multiplayer_peer
	var previous_session := Framework.session()
	ProjectSettings.set_setting(Framework.PROFILE_SETTING, invalid)
	var err := server.host(config) if listen else server.start_server(config)
	ProjectSettings.set_setting(Framework.PROFILE_SETTING, original)
	assert_int(err).is_equal(ERR_INVALID_DATA)
	assert_array(session_ready_events).is_empty()
	assert_str(" ".join(reasons)).contains("disabled_dependency").contains("movement.slide")
	assert_object(server._session).is_null()
	assert_object(server.player_world).is_null()
	assert_bool(server.multiplayer.multiplayer_peer == previous_peer).is_true()
	assert_bool(Framework.session() == previous_session).is_true()
	assert_bool(_network.has(1)).is_false()
	if err == OK:
		return
	ProjectSettings.set_setting(Framework.PROFILE_SETTING, valid)
	err = server.host(config) if listen else server.start_server(config)
	assert_int(err).is_equal(OK)
	var running := server._session
	ProjectSettings.set_setting(Framework.PROFILE_SETTING, invalid)
	assert_int(server.start_server(config)).is_equal(ERR_ALREADY_IN_USE)
	assert_bool(server._session == running).is_true()
	var rejected: Array[String] = []
	client.session_failed.connect(rejected.append)
	assert_int(client.join("memory", 1961)).is_equal(ERR_INVALID_DATA)
	assert_str(" ".join(rejected)).contains("disabled_dependency")
	assert_object(client._session).is_null()
	assert_bool(_network.has(2)).is_false()
	ProjectSettings.set_setting(Framework.PROFILE_SETTING, valid)
	assert_int(client.join("memory", 1961)).is_equal(OK)
	ProjectSettings.set_setting(Framework.PROFILE_SETTING, original)
	_pump()
	assert_array(session_ready_events).contains_exactly([true])
	assert_str(client.local_player_id()).is_not_empty()
	assert_int(server.players().size()).is_equal(2 if listen else 1)
