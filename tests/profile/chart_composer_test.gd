class_name ChartComposerTest
extends GdUnitTestSuite


func _fragment(branch: String, initial: String, states: PackedStringArray) -> ChartFragment:
	var fragment := ChartFragment.new()
	fragment.branch = branch
	fragment.initial = initial
	fragment.states = states
	return fragment


func _compile(fragments: Array[ChartFragment]) -> ResolvedProfile:
	var module := ModuleManifest.new()
	module.id = "movement.test"
	module.chart_fragments = fragments
	var entry := ModuleEntry.new()
	entry.module_id = module.id
	var actor := ArchetypeEntry.new()
	actor.archetype_id = "actor"
	actor.fragments = PackedStringArray([module.id])
	var profile := GameProfile.new()
	profile.id = "chart_test"
	profile.modules.append(entry)
	profile.archetypes.append(actor)
	var catalog: Dictionary[String, ModuleManifest] = {module.id: module}
	return ProfileCompiler.compile_catalog(profile, catalog)


func test_one_root_with_exclusive_locomotion_and_parallel_branches() -> void:
	var ground := _fragment("locomotion", "ground", ["ground"])
	var air := _fragment("locomotion", "", ["air"])
	air.transitions["motor_jump"] = PackedStringArray(["ground", "air"])
	var posture := _fragment("posture", "standing", ["standing"])
	var effect := _fragment("effects", "dry", ["dry"])
	var profile := _compile([ground, air, posture, effect])
	assert_bool(profile.is_valid()).is_true()
	var chart := auto_free(ChartComposer.build(profile.archetype_plans.actor.chart)) as StateChart
	assert_int(chart.get_child_count()).is_equal(1)
	assert_int(chart.get_child(0).get_child_count()).is_equal(3)
	add_child(chart)
	await get_tree().process_frame
	chart.send_event(&"motor_jump")
	assert_bool(chart.get_node("Root/locomotion/air").active).is_true()
	assert_bool(chart.get_node("Root/locomotion/ground").active).is_false()
	assert_bool(chart.get_node("Root/posture/standing").active).is_true()
	assert_bool(chart.get_node("Root/effects/dry").active).is_true()
	var smaller := _compile([ground])
	assert_int(smaller.archetype_plans.actor.chart.size()).is_equal(1)
	assert_int(smaller.archetype_plans.actor.chart.locomotion.states.size()).is_equal(1)


func test_invalid_chart_reports_profile_module_and_branch(
	problem: String,
	_test_parameters := [["chart_initial"], ["chart_target"], ["chart_unreachable"]]
) -> void:
	var fragment := _fragment("locomotion", "ground", ["ground"])
	match problem:
		"chart_initial":
			fragment.initial = "absent"
		"chart_target":
			fragment.transitions["motor_jump"] = PackedStringArray(["ground", "air"])
		"chart_unreachable":
			fragment.states.append("air")
	var profile := _compile([fragment])
	assert_bool(profile.is_valid()).is_false()
	var issue := profile.diagnostics[0]
	assert_str(issue.profile).is_equal("chart_test")
	assert_str(issue.module).is_equal("movement.test")
	assert_str(issue.field).is_equal("chart/actor/locomotion")
	assert_str(issue.code).is_equal(problem)
