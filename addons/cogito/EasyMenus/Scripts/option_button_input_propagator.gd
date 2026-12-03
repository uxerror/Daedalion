extends OptionButton


# Called when the node enters the scene tree for the first time.
func _ready():
	get_popup().connect("window_input", propagate_input)
	# Replace with function body.


func propagate_input(event):
	if MenuTemplateManager.controller_echo_input_generator:
		MenuTemplateManager.controller_echo_input_generator._input(event)
