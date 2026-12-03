@tool
class_name ProfileInspector
extends EditorInspectorPlugin


func _can_handle(object: Object) -> bool:
	return object is GameProfile


func _parse_begin(object: Object) -> void:
	var profile := object as GameProfile
	var panel := VBoxContainer.new()
	var refresh := Button.new()
	refresh.text = "Resolve profile"
	panel.add_child(refresh)
	var output := RichTextLabel.new()
	output.fit_content = true
	output.scroll_active = false
	output.selection_enabled = true
	panel.add_child(output)
	refresh.pressed.connect(
		func() -> void: output.text = describe(ProfileCompiler.compile(profile))
	)
	output.text = describe(ProfileCompiler.compile(profile))
	add_custom_control(panel)


static func describe(result: ResolvedProfile) -> String:
	var lines := PackedStringArray(["Profile %s @ %s" % [result.id, result.version]])
	for id in result.modules:
		lines.append("%s @ %s — %s" % [id, result.versions[id], ", ".join(result.reasons[id])])
		lines.append("  Settings: " + JSON.stringify(result.resolved_settings[id]))
	for role in result.providers_by_role:
		for key: String in ProfileFormat.sorted_keys(result.providers_by_role[role]):
			lines.append("%s · %s → %s" % [role, key, result.providers_by_role[role][key]])
	for issue in result.diagnostics:
		lines.append(str(issue))
	if result.is_valid():
		lines.append("Simulation digest: " + result.simulation_digest)
	return "\n".join(lines)
