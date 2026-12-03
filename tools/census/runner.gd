extends Node

const Census := preload("composition.gd")


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var scene := load(args[0]) as PackedScene
	if not scene:
		get_tree().quit(1)
		return
	seed(140)
	var level := scene.instantiate()
	get_tree().root.add_child(level)
	get_tree().current_scene = level
	seed(140)  # The standalone player randomizes the global seed in _ready().
	var frames := args[2].to_int()
	for frame in frames:
		await get_tree().physics_frame
	await get_tree().process_frame
	var error := Census.write(Census.report(level, frames), args[1])
	if error != OK:
		push_error("Cannot write census: %s" % error_string(error))
	get_tree().quit(int(error != OK))
