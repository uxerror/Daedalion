@tool
class_name ChartComposer
extends RefCounted
## Compile value descriptions for an archetype, then build the plugin tree off-tree.


static func compile(
	archetype: String,
	modules: PackedStringArray,
	catalog: Dictionary[String, ModuleManifest],
	profile: ResolvedProfile
) -> Dictionary:
	var branches := {}
	var field := "chart/" + archetype
	for module in modules:
		for fragment in catalog[module].chart_fragments:
			if fragment == null or not ProfileFormat.key(fragment.branch):
				profile.reject("chart_branch", module, field, "Declare a named chart branch.")
				continue
			if not branches.has(fragment.branch):
				branches[fragment.branch] = {
					"states": {}, "edges": {}, "initial": "", "module": module
				}
			var branch: Dictionary = branches[fragment.branch]
			if not fragment.initial.is_empty():
				if not String(branch.initial).is_empty():
					profile.reject(
						"chart_initial",
						module,
						field,
						"Choose one initial state in " + fragment.branch
					)
				branch.initial = fragment.initial
			for id in fragment.states:
				if not ProfileFormat.key(id) or branch.states.has(id):
					profile.reject("chart_state", module, field, "Duplicate or invalid state " + id)
				branch.states[id] = module
			for id in fragment.transitions:
				if not ProfileFormat.key(id) or branch.edges.has(id):
					profile.reject(
						"chart_transition",
						module,
						field,
						"Declare a distinct semantic event ID: " + id
					)
				branch.edges[id] = {"ends": fragment.transitions[id], "module": module}
	for name: String in branches:
		_validate(branches[name], profile, field + "/" + name)
	return branches


static func _validate(branch: Dictionary, profile: ResolvedProfile, field: String) -> void:
	var outgoing := {}
	for state: String in branch.states:
		outgoing[state] = []
	for event: String in branch.edges:
		var edge: Dictionary = branch.edges[event]
		var ends: PackedStringArray = edge.ends
		if ends.size() != 2 or not outgoing.has(ends[0]) or not outgoing.has(ends[1]):
			profile.reject(
				"chart_target",
				edge.module,
				field,
				"Resolve both endpoints of %s %s." % [event, ends]
			)
		else:
			outgoing[ends[0]].append(ends[1])
	if not outgoing.has(branch.initial):
		profile.reject(
			"chart_initial", branch.module, field, "Enable the initial state '%s'." % branch.initial
		)
		return
	var pending: Array = [branch.initial]
	var reached := {}
	while not pending.is_empty():
		var state: String = pending.pop_back()
		if not reached.has(state):
			reached[state] = true
			pending.append_array(outgoing[state])
	for id: String in outgoing:
		if not reached.has(id):
			profile.reject(
				"chart_unreachable",
				branch.states[id],
				field,
				"Connect '%s' to initial state '%s'." % [id, branch.initial]
			)


static func build(branches: Dictionary) -> StateChart:
	var chart := StateChart.new()
	chart.name = "StateChart"
	var root := ParallelState.new()
	root.name = "Root"
	chart.add_child(root)
	for branch_id: String in ProfileFormat.sorted_keys(branches):
		var plan: Dictionary = branches[branch_id]
		var branch := CompoundState.new()
		branch.name = branch_id
		branch.initial_state = NodePath(plan.initial)
		root.add_child(branch)
		for state_id: String in ProfileFormat.sorted_keys(plan.states):
			var leaf := AtomicState.new()
			leaf.name = state_id
			branch.add_child(leaf)
		for event: String in ProfileFormat.sorted_keys(plan.edges):
			var ends: PackedStringArray = plan.edges[event].ends
			var transition := Transition.new()
			transition.name = event
			transition.event = event
			branch.get_node(NodePath(ends[0])).add_child(transition)
			transition.to = transition.get_path_to(branch.get_node(NodePath(ends[1])))
	return chart
