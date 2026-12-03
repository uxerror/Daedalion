extends Node
## Lives with an open server session. Measure through the solver, including catch-up steps.

const WINDOW_US := 1000000
const SUSTAIN_US := 3000000
const WARN_INTERVAL_US := 30000000

# Engine limits are process-wide, even when separate MultiplayerAPI branches host worlds.
static var _servers := 0
static var _headless_servers := 0
static var _old_steps := 0
static var _old_fps := 0

var p95_us := 0
var overloaded := false
var _dedicated_headless := false
var _start := 0
var _next_check := 0
var _high_since := -1
var _last_warning := -WARN_INTERVAL_US
var _samples := PackedInt64Array()
var _stamps := PackedInt64Array()


func _ready() -> void:
	var facade := get_parent().get_parent()
	if _servers == 0:
		_old_steps = Engine.max_physics_steps_per_frame
		Engine.max_physics_steps_per_frame = mini(_old_steps, 2)
	_servers += 1
	_dedicated_headless = facade.is_dedicated() and DisplayServer.get_name() == "headless"
	if _dedicated_headless:
		if _headless_servers == 0:
			_old_fps = Engine.max_fps
			var cap := Engine.physics_ticks_per_second * 2
			Engine.max_fps = mini(cap, _old_fps) if _old_fps > 0 else cap
		_headless_servers += 1
	get_tree().physics_frame.connect(_tick_start)
	get_tree().process_frame.connect(_tick_end)


func _exit_tree() -> void:
	get_tree().physics_frame.disconnect(_tick_start)
	get_tree().process_frame.disconnect(_tick_end)
	_servers -= 1
	if _servers == 0:
		Engine.max_physics_steps_per_frame = _old_steps
	if _dedicated_headless:
		_headless_servers -= 1
		if _headless_servers == 0:
			Engine.max_fps = _old_fps


func _tick_start() -> void:
	var now := Time.get_ticks_usec()
	if _start:
		_record(now)
	_start = now
	if not _next_check:
		_next_check = now + WINDOW_US


func _tick_end() -> void:
	if _start:
		_record(Time.get_ticks_usec())
		_start = 0


func _record(now: int) -> void:
	_samples.append(now - _start)
	_stamps.append(now)
	if now < _next_check:
		return
	_next_check = now + 250000
	var first := _stamps.bsearch(now - WINDOW_US)
	_stamps = _stamps.slice(first)
	_samples = _samples.slice(first)
	var sorted := _samples.duplicate()
	sorted.sort()
	p95_us = sorted[ceili(0.95 * sorted.size()) - 1]
	if p95_us > 1e6 / Engine.physics_ticks_per_second:
		if _high_since < 0:
			_high_since = now
		overloaded = now - _high_since >= SUSTAIN_US
		if overloaded and now - _last_warning >= WARN_INTERVAL_US:
			print("NET OVERLOAD ", status())
			_last_warning = now
	else:
		_high_since = -1
		overloaded = false


func status() -> String:
	var players: Node = get_parent().get_node("Players")
	var rooms := PackedStringArray()
	for key: String in players.travel.levels:
		var root: Node = players.travel.levels[key].active_level()
		if root and root.can_process():
			rooms.append(root.scene_file_path.get_file().get_basename())
	return (
		"tick_p95_ms=%.2f budget_ms=%.2f room=%s"
		% [p95_us / 1000.0, 1000.0 / Engine.physics_ticks_per_second, ",".join(rooms)]
	)
