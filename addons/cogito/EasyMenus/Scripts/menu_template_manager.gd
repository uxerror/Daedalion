extends Node

const InputMapUpdater = preload("./input_map_updater.gd")

@onready var controller_echo_input_generator = $ControllerEchoInputGenerator
@onready var startup_loader = $StartupLoader


# Called when the node enters the scene tree for the first time.
func _ready():
	if CogitoNet.dedicated_boot:
		process_mode = Node.PROCESS_MODE_DISABLED
		return
	#InputMapUpdater.new()._ready()

	var updater = InputMapUpdater.new()
	add_child(updater)  # Let scene tree manage lifecycle
	updater._ready()
