extends "memory_session_suite.gd"

var _steps: int
var _fps: int


func before_test() -> void:
	_steps = Engine.max_physics_steps_per_frame
	_fps = Engine.max_fps
	Engine.max_physics_steps_per_frame = 7
	Engine.max_fps = 240


func after_test() -> void:
	super.after_test()
	Engine.max_physics_steps_per_frame = _steps
	Engine.max_fps = _fps


func test_caps_follow_server_lifetime() -> void:
	var server := _branch(1)
	var config := {"save_dir": create_temp_dir("budget")}
	assert_int(server.start_server(config)).is_equal(OK)
	assert_int(Engine.max_physics_steps_per_frame).is_equal(2)
	var cap := (
		2 * Engine.physics_ticks_per_second if DisplayServer.get_name() == "headless" else 240
	)
	assert_int(Engine.max_fps).is_equal(cap)
	server.disconnect_session()
	assert_int(Engine.max_physics_steps_per_frame).is_equal(7)
	assert_int(Engine.max_fps).is_equal(240)
	assert_int(server.host(config)).is_equal(OK)
	assert_int(Engine.max_physics_steps_per_frame).is_equal(2)
	assert_int(Engine.max_fps).is_equal(240)
	server.disconnect_session()
	assert_int(Engine.max_physics_steps_per_frame).is_equal(7)
	assert_int(Engine.max_fps).is_equal(240)


func test_offline_and_client_keep_engine_settings() -> void:
	var client := _branch(2)
	assert_bool(client.is_online()).is_false()
	assert_int(Engine.max_physics_steps_per_frame).is_equal(7)
	assert_int(Engine.max_fps).is_equal(240)
	_network[1] = MemoryPeer.new()
	assert_int(client.join("memory", 1881)).is_equal(OK)
	assert_int(Engine.max_physics_steps_per_frame).is_equal(7)
	assert_int(Engine.max_fps).is_equal(240)
	client.disconnect_session()
	assert_int(Engine.max_physics_steps_per_frame).is_equal(7)
	assert_int(Engine.max_fps).is_equal(240)
