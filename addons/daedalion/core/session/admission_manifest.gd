class_name AdmissionManifest
extends RefCounted

const MAX_ROWS := 256
const MAX_BYTES := 48 * 1024
const MAX_DIFFERENCES := 8


## Sorted, bounded prefix. Complete=false prevents false "extra" reports beyond it.
static func describe(profile: ResolvedProfile) -> Dictionary:
	var rows := PackedStringArray()
	var used := 0
	for id: String in ProfileFormat.sorted_keys(profile.simulation_settings):
		var settings := JSON.stringify(profile.simulation_settings[id], "", true, true)
		var row := "%s@%s %s" % [id, profile.versions[id], settings.sha256_text()]
		used += row.to_utf8_buffer().size() + 1
		if rows.size() == MAX_ROWS or used > MAX_BYTES:
			return {"rows": rows, "complete": false}
		rows.append(row)
	return {"rows": rows, "complete": true}


static func differences(profile: ResolvedProfile, remote: Dictionary) -> PackedStringArray:
	var result := PackedStringArray()
	var rows: Variant = remote.get("rows")
	if not rows is PackedStringArray or rows.size() > MAX_ROWS:
		return result
	var server := {}
	var last := ""
	var size := 0
	for row: String in rows:
		size += row.to_utf8_buffer().size() + 1
		var fields := row.split(" ")
		var parts := fields[0].split("@")
		if size > MAX_BYTES or parts.size() != 2 or fields.size() != 2 or parts[0] <= last:
			return PackedStringArray()
		last = parts[0]
		server[last] = [parts[1], fields[1]]
	var ids := server.duplicate()
	for id in profile.simulation_modules:
		if remote.get("complete") == true or id <= last:
			ids[id] = true
	for id: String in ProfileFormat.sorted_keys(ids):
		var reason := ""
		if not profile.simulation_settings.has(id):
			reason = "missing on client"
		elif not server.has(id):
			reason = "extra on client"
		elif profile.versions[id] != server[id][0]:
			reason = "version differs"
		elif (
			JSON.stringify(profile.simulation_settings[id], "", true, true).sha256_text()
			!= server[id][1]
		):
			reason = "settings differ"
		if not reason.is_empty():
			result.append(id + ": " + reason)
			if result.size() == MAX_DIFFERENCES:
				break
	if remote.get("complete") == false:
		result.append("server module list truncated")
	return result
