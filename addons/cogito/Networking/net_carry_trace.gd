extends RefCounted
## Diagnostic trace of what a client displays for carried and thrown bodies.
##
## Enable with COGITO_CARRY_TRACE=1 or an absolute directory. Each process writes JSON lines
## to user://carry_trace/<process id>.jsonl, or into that directory: one "frame" row per
## rendered frame for every body the local player holds, has just released or still blends,
## plus carry and correction events.

const WINDOW_USEC := 3000000

static var enabled := OS.get_environment("COGITO_CARRY_TRACE") not in ["", "0"]
static var _file: FileAccess
static var _recent: Dictionary[String, int] = {}
## Body of an owner pickup preview, focused before the server grants it.
static var pending_body: Object


static func event(kind: String, detail: Dictionary = {}) -> void:
	if not enabled:
		return
	var row := {"t": "event", "kind": kind}
	row.merge(_clock())
	row.merge(detail)
	_write(row)


## Mark a body as relevant for the next few seconds of frame rows.
static func focus(id: String) -> void:
	if enabled:
		_recent[id] = Time.get_ticks_usec()


static func is_focused(id: String) -> bool:
	return enabled and Time.get_ticks_usec() - _recent.get(id, -WINDOW_USEC) < WINDOW_USEC


static func frame(id: String, source: String, detail: Dictionary) -> void:
	if not is_focused(id):
		return
	var row := {"t": "frame", "id": id, "src": source}
	row.merge(_clock())
	row.merge(detail)
	_write(row)


static func vec(v: Vector3) -> Array:
	return [snappedf(v.x, 0.0001), snappedf(v.y, 0.0001), snappedf(v.z, 0.0001)]


static func _clock() -> Dictionary:
	return {
		"us": Time.get_ticks_usec(),
		"f": Engine.get_process_frames(),
		"pf": Engine.get_physics_frames(),
	}


static func _write(row: Dictionary) -> void:
	if not _file:
		var directory := OS.get_environment("COGITO_CARRY_TRACE")
		if not directory.is_absolute_path():
			directory = "user://carry_trace"
		DirAccess.make_dir_recursive_absolute(directory)
		var path := directory.path_join("%d.jsonl" % OS.get_process_id())
		_file = FileAccess.open(path, FileAccess.WRITE)
		if not _file:
			enabled = false
			return
		print("COGITO_CARRY_TRACE -> ", ProjectSettings.globalize_path(path))
	# A diagnostic process is often killed: flush every row.
	_file.store_line(JSON.stringify(row))
	_file.flush()
