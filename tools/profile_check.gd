extends SceneTree

var _index := ResourceScriptIndex.new(&"GameProfile")
var _seen := {}
var _valid := true
var _count := 0


func _initialize() -> void:
	call_deferred("_check")


func _check() -> void:
	var expected := {}
	var fixture_path := "res://tests/profile/fixtures/expected_errors.json"
	if FileAccess.file_exists(fixture_path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(fixture_path))
		if not parsed is Dictionary:
			printerr("Invalid fixture expectations: ", fixture_path)
			quit(1)
			return
		expected = parsed
	_scan("res://", expected)
	for path: String in expected:
		if not _seen.has(path):
			printerr("Missing negative profile fixture: ", path)
			_valid = false
	print("PROFILE CHECK: %d resources, %s" % [_count, "PASS" if _valid and _count > 0 else "FAIL"])
	quit(0 if _valid and _count > 0 else 1)


func _scan(folder: String, expected: Dictionary) -> void:
	var entries := ResourceLoader.list_directory(folder)
	entries.sort()
	for entry in entries:
		var path := folder.path_join(entry)
		if entry.ends_with("/"):
			if entry.begins_with(".") or FileAccess.file_exists(path.path_join(".gdignore")):
				continue
			_scan(path, expected)
		elif entry.get_extension() in ["tres", "res"] and _index.is_candidate(path, true):
			var resource := ResourceLoader.load(path)
			if resource == null:
				printerr("Cannot read ", path)
				_valid = false
			elif resource is GameProfile:
				_check_profile(resource, path, expected)


func _check_profile(profile: GameProfile, path: String, expected: Dictionary) -> void:
	_count += 1
	_seen[path] = true
	var result := ProfileCompiler.compile(profile)
	var codes: Array[String] = []
	for issue in result.diagnostics:
		print(path, " ", issue)
		if issue.severity == ProfileDiagnostic.Severity.ERROR:
			codes.append(issue.code)
	codes.sort()
	var wanted: Array = expected.get(path, []).duplicate()
	wanted.sort()
	if codes != wanted:
		printerr("%s: expected %s, got %s" % [path, wanted, codes])
		_valid = false
	else:
		print(path, " ", result.simulation_digest if codes.is_empty() else str(codes))
