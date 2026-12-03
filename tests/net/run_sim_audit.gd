extends Node

const Audit := preload("sim_scene_audit.gd")


func _ready() -> void:
	var result := Audit.run()
	for location: String in result.errors:
		printerr("UNDECLARED ", location)
	print(
		"NS1 AUDIT scenes=",
		result.scenes,
		" classes=",
		result.counts,
		" undeclared=",
		result.errors.size()
	)
	if result.errors.is_empty():
		var file := FileAccess.open(Audit.REPORT, FileAccess.WRITE)
		if not file:
			get_tree().quit(1)
			return
		file.store_string(result.table)
		file.close()
	get_tree().quit(int(not result.errors.is_empty()))
