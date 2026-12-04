class_name LegacyActorInput
extends RefCounted
## Command layout for the 1.x demo rig until it is assembled in a WorldContext.
static var _profile: ResolvedProfile


static func layout() -> ResolvedProfile:
	if _profile == null:
		_profile = ProfileCompiler.compile(
			load("res://addons/daedalion/demo/profiles/demo_actor.tres")
		)
	return _profile


static func wire(id: StringName) -> int:
	return layout().action_wires[id]
