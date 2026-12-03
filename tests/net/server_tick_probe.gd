extends Node
## Dedicated server benchmark. All profiling code lives outside the shipped simulation.

const Facade := preload("res://addons/cogito/Networking/cogito_net.gd")
const Link := preload("file_transport.gd")

var _clients := 0
var _seconds := 60
var _ready_since := 0
var _begin := 0
var _finished := false
var _start := 0
var _script_end := 0
var _tree_us := PackedInt64Array()
var _step_us := PackedInt64Array()
var _total_us := PackedInt64Array()
var _monitor_peak_us := 0
var _nav_peak_us := 0
var _initial_memory := 0
var _delay_ms := OS.get_environment("COGITO_TEST_TICK_DELAY_MS").to_int()


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 4 or args[0] not in ["server", "clients"]:
		push_error("Expected server|clients, scene path, player count and window seconds")
		get_tree().quit(2)
		return
	_clients = args[2].to_int()
	_seconds = args[3].to_int()
	if args[0] == "clients":
		set_physics_process(false)
		_open_clients()
		return
	CogitoNet.transport_factory = func(): return Link.new()
	var config := {"level_grace_seconds": _seconds + 120}
	if CogitoNet.start_server(config) != OK or CogitoNet.player_world.travel.start(args[1]) != OK:
		get_tree().quit(1)
		return
	# One rendered frame per tick makes local debugger frame samples representative.
	Engine.max_fps = Engine.physics_ticks_per_second
	process_physics_priority = 2147483647
	get_tree().physics_frame.connect(_tick_start)
	get_tree().process_frame.connect(_tick_end)


func _open_clients() -> void:
	# Run real peers outside the timed server process. Branches share assets and use
	# separate MultiplayerAPI roots, file peer IDs and identity scopes.
	for i in _clients:
		var root := Node.new()
		add_child(root)
		var api := SceneMultiplayer.new()
		get_tree().set_multiplayer(api, root.get_path())
		var client := Facade.new()
		client.name = "CogitoNet"
		root.add_child(client)
		client.transport_factory = func(): return Link.new()
		if client.join("file", 1801 + i, {"display_name": "P%d" % i}) != OK:
			get_tree().quit(1)
			return


func _tick_start() -> void:
	_tick_end()  # Consecutive catch-up steps have no intervening process_frame.
	if _finished:
		return
	if not _begin:
		var room := CogitoNet.player_world
		if room.observers().size() != _clients:
			_ready_since = 0
			return
		var now := Time.get_ticks_msec()
		if not _ready_since:
			_ready_since = now
		if now - _ready_since < 3000:
			return
		_begin = now
		_initial_memory = OS.get_static_memory_usage()
		print("PROFILE BEGIN")
	_start = Time.get_ticks_usec()


func _physics_process(_delta: float) -> void:
	if _delay_ms > 0 and _begin:
		OS.delay_msec(_delay_ms)
	_script_end = Time.get_ticks_usec()


func _tick_end() -> void:
	if not _start:
		return
	var end := Time.get_ticks_usec()
	_tree_us.append(_script_end - _start)
	_step_us.append(end - _script_end)
	_total_us.append(end - _start)
	_start = 0
	_monitor_peak_us = maxi(
		_monitor_peak_us, roundi(1e6 * Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS))
	)
	_nav_peak_us = maxi(
		_nav_peak_us, roundi(1e6 * Performance.get_monitor(Performance.TIME_NAVIGATION_PROCESS))
	)
	if Time.get_ticks_msec() - _begin >= _seconds * 1000:
		_finished = true
		get_tree().physics_frame.disconnect(_tick_start)
		var room := CogitoNet.player_world
		var level := room.active_level()
		var rigids := level.find_children("*", "RigidBody3D", true, false)
		var awake := 0
		for body: RigidBody3D in rigids:
			awake += int(not body.sleeping and not body.freeze)
		var space = room.world.contact_space
		var report := {
			"cpu": OS.get_processor_name(),
			"logical_cpus": OS.get_processor_count(),
			"godot": Engine.get_version_info().string,
			"seconds": (Time.get_ticks_msec() - _begin) / 1000.0,
			"ticks": _total_us.size(),
			"tree_us": _stats(_tree_us),
			"step_tail_us": _stats(_step_us),
			"total_us": _stats(_total_us),
			"engine_peak_us": _monitor_peak_us,
			"navigation_peak_us": _nav_peak_us,
			"memory_delta_bytes": OS.get_static_memory_usage() - _initial_memory,
			"last_persistence_capture_us": room.persistence.capture_usec,
			"physics_active_objects":
			PhysicsServer3D.get_process_info(PhysicsServer3D.INFO_ACTIVE_OBJECTS),
			"rigid": rigids.size(),
			"awake": awake,
			"contact_proxies": space.proxies.size(),
			"actor_proxies": space.actors._actors.size(),
			"rewind_proxies":
			room.world.hit_history._proxies.size() if room.world.hit_history else 0,
			"contact_space_active": PhysicsServer3D.space_is_active(space.world.space),
			"areas": level.find_children("*", "Area3D", true, false).size(),
			"npcs": level.find_children("*", "CogitoNPC", true, false).size(),
			"observers": room.observers().size(),
		}
		print("PROFILE RESULT ", JSON.stringify(report))
		get_tree().quit()


func _stats(values: PackedInt64Array) -> Dictionary:
	values.sort()
	var total := 0
	for value in values:
		total += value
	return {
		"mean": float(total) / values.size(),
		"p50": values[ceili(0.50 * values.size()) - 1],
		"p95": values[ceili(0.95 * values.size()) - 1],
		"p99": values[ceili(0.99 * values.size()) - 1],
	}
