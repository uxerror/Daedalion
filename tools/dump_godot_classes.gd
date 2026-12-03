extends SceneTree


func _initialize() -> void:
	var classes := ClassDB.get_class_list()
	classes.sort()
	var file := FileAccess.open("res://tools/godot_classes_4.7.txt", FileAccess.WRITE)
	if file == null:
		printerr("Cannot open ClassDB list: ", error_string(FileAccess.get_open_error()))
		quit(1)
		return
	file.store_line("\n".join(classes))
	print("ClassDB: ", classes.size(), " classes")
	quit()
