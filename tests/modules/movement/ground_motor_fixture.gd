class_name GroundMotorFixture
extends GdUnitTestSuite

const MODULES := [
	"movement.motor",
	"movement.posture",
	"movement.sprint",
	"movement.stamina",
	"movement.bunny_hop",
	"movement.slide",
	"movement.stairs",
	"movement.landing"
]


func _profile(disabled: Array, admit_without_spend := false) -> GameProfile:
	var profile := GameProfile.new()
	profile.id = "ground_rules"
	var actor := ArchetypeEntry.new()
	actor.archetype_id = "actor"
	actor.fragments.append("input.actor")
	for module: String in MODULES:
		var entry := ModuleEntry.new()
		entry.module_id = module
		entry.enabled = module not in disabled
		if module == "movement.sprint":
			entry.settings_patch["admit_without_spend"] = admit_without_spend
		profile.modules.append(entry)
		if entry.enabled:
			actor.fragments.append(module)
	profile.archetypes.append(actor)
	return profile


func after_test() -> void:
	while Framework.session():
		Framework.stop_session(Framework.session())


func _add_floor(world: WorldContext) -> void:
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(20, 1, 20)
	shape.shape = box
	floor_body.add_child(shape)
	floor_body.position.y = -0.5
	world.add_child(floor_body)
