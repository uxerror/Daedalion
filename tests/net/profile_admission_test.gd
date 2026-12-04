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
					1, 28, endpoint.config.content_version, "", endpoint._schema_digest()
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
