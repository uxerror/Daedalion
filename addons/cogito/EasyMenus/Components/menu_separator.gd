extends HBoxContainer

var separator_text: String = "Section":
	set(value):
		separator_text = value
		label.text = separator_text

@onready var label: Label = $Label
