@tool
class_name ProfileOnline
extends RefCounted


## Inspect the frozen scope/role plans. No factory is loaded during preflight.
static func issues(profile: ResolvedProfile) -> Array[ProfileDiagnostic]:
	var result: Array[ProfileDiagnostic] = []
	for address: String in ProfileFormat.sorted_keys(profile.capability_schemas):
		var parts := address.split("/")
		var module := parts[0]
		var scope := parts[1]
		var id := parts[2]
		var kind: String = profile.capability_schemas[address]["class"]
		var roles: Array = []
		match kind:
			"Input", "Contact":
				roles = ["server", "predicting_owner"]
			"Commit", "Observed":
				roles = ["server"]
				if id not in profile.admitted_authority_only_capabilities:
					result.append(
						ProfileDiagnostic.error(
							profile.id,
							"online_policy",
							module,
							"online_policy",
							"Admit %s/%s/server (%s) in online_policy." % [module, id, kind]
						)
					)
			"Scripted":
				roles = ["server"]
		for role: String in roles:
			if not _implemented(profile, module, scope, id, role):
				result.append(
					ProfileDiagnostic.error(
						profile.id,
						"online_implementation",
						module,
						"factories",
						"Implement %s/%s/%s for %s." % [module, id, role, kind]
					)
				)
	return result


static func _implemented(
	profile: ResolvedProfile, module: String, scope: String, id: String, role: String
) -> bool:
	if not profile.providers_by_role[role].has(scope + "/" + id):
		return false
	for factory: Dictionary in profile.scoped_factories.get(scope, []):
		if factory.module == module and factory.role == role and id in factory.capabilities:
			return true
	return false
