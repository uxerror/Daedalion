class_name GameBoot
extends Node

const SCENE := "res://addons/daedalion/core/boot/game_boot.tscn"

var session: SessionContext
var world: WorldContext


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var request := BootRequest.resolve(
		args, OS.has_feature("dedicated_server") or Framework.dedicated_entry
	)
	if start(request, WorldAdmission.open_server) != OK:
		for issue in request.diagnostics:
			printerr(
				(
					"[framework] boot_failed field=%s reason=%s"
					% [issue.field, JSON.stringify(issue.message)]
				)
			)
		get_tree().quit(1)
		return
	print(
		(
			"[framework] ready role=%s profile=%s world=%s entry=%s"
			% [request.role, request.profile.id, request.definition.id, request.entry]
		)
	)


func start(request: BootRequest, open_server: Callable) -> Error:
	if request.exit_code != 0:
		return ERR_INVALID_PARAMETER
	if is_instance_valid(session):
		request._error("session", "Stop the current boot session before starting another.")
		return ERR_ALREADY_IN_USE
	session = Framework.start_session(request.profile, request.role, request.diagnostics)
	if session == null:
		return ERR_CANT_CREATE
	world = session.create_world(request.definition.placements, request.diagnostics, true)
	if world != null:
		world.entry_point = (
			world.get_node_or_null(request.definition.entries[request.entry]) as Node3D
		)
		if world.entry_point == null:
			request._error(
				"--entry",
				(
					"Point entry '%s' at an authored Node3D in %s."
					% [request.entry, request.definition.id]
				)
			)
		elif request.profile.world_defaults.has("actor_archetype"):
			if request.role in ["offline_authority", "listen"]:
				world.spawn_player(true, request.diagnostics)
		elif request.role != "server" and world.get_camera_3d() == null:
			var camera := Camera3D.new()
			world.entry_point.add_child(camera)
			camera.make_current()
	var err := OK if request.exit_code == 0 else ERR_INVALID_DATA
	if err == OK:
		session.world_entered.emit(world)
	if err == OK and request.role in ["server", "listen"]:
		err = open_server.call(session, request) if open_server.is_valid() else ERR_UNCONFIGURED
		if err != OK:
			request._error(
				"transport",
				(
					"Cannot start admission at %s:%d (%s)."
					% [request.bind, request.port, error_string(err)]
				)
			)
	if err != OK:
		Framework.stop_session(session)
	return err


func _exit_tree() -> void:
	if is_instance_valid(session):
		Framework.stop_session(session)
