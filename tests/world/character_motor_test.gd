class_name CharacterMotorTest
extends GdUnitTestSuite

const FIXTURE := "res://tests/world/fixtures/static_world.tscn"
const MODULE := "movement.motor"


func _open(enabled: bool) -> WorldContext:
	var profile := GameProfile.new()
	profile.id = "test_motor"
	var actor := ArchetypeEntry.new()
	actor.archetype_id = "actor"
	profile.archetypes.append(actor)
	var entry := ModuleEntry.new()
	entry.module_id = MODULE
	entry.enabled = enabled
	profile.modules.append(entry)
	if enabled:
		actor.fragments.append(MODULE)
	var session := Framework.start_session(profile, "offline_authority")
	var world := session.create_world(load(FIXTURE), [])
	world.set_physics_process(false)
	return world


func after_test() -> void:
	while Framework.session():
		Framework.stop_session(Framework.session())


func test_disabled_motor_has_zero_fragments_and_handlers() -> void:
	var world := _open(false)
	var counts := world.census(MODULE)
	assert_int(counts.fragments).is_zero()
	for phase in counts.handlers:
		assert_int(counts.handlers[phase]).is_zero()


func test_clock_and_explicit_ticks_walk_and_jump_with_one_commit() -> void:
	var world := _open(true)
	var counts := world.census(MODULE)
	assert_int(counts.fragments).is_equal(2)
	for phase in ProfileSchedule.PHASES:
		assert_int(counts.handlers[phase]).is_equal(2)
	var placements := world.members(&"interaction_target")
	var clocked := (
		placements[0].service("movement.motor.step", "offline_authority") as CharacterMotor
	)
	var other := placements[1].service("movement.motor.step", "offline_authority") as CharacterMotor
	assert_object(clocked.state).is_not_same(other.state)
	assert_object(clocked.settings).is_not_same(other.settings)
	other.settings.walking_speed = 2.0
	assert_float(clocked.settings.walking_speed).is_equal(5.0)
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(80, 1, 80)
	shape.shape = box
	floor_body.add_child(shape)
	floor_body.position.y = -0.5
	world.add_child(floor_body)
	var driver := MotorTrajectorySource.new()
	driver.jump = world.session.profile.action_wires[&"movement_jump"]
	clocked.source = driver
	var explicit := CharacterMotor.new()
	var body := CharacterBody3D.new()
	var hull := clocked.active_shape.duplicate() as CollisionShape3D
	body.add_child(hull)
	body.position.x = 8.0
	world.add_child(body)
	body.add_child(explicit)
	explicit.bind_body(body, hull, clocked.settings, world.session.profile)
	await get_tree().physics_frame
	var offset := body.global_position - clocked.body.global_position
	var peak := 0.0
	for at in range(1, 100):
		world.clock.step()
		explicit.tick(driver.sample(null, at), 1.0 / world.clock.ticks_per_second)
		assert_vector(body.global_position - offset).is_equal_approx(
			clocked.body.global_position, Vector3.ONE * 0.0001
		)
		assert_int(clocked.commit_count).is_equal(at)
		assert_int(explicit.commit_count).is_equal(at)
		peak = maxf(peak, clocked.body.position.y)
	assert_float(peak).is_greater(0.5)
	assert_float(clocked.body.position.z).is_less(-4.0)
	assert_float(clocked.body.position.y).is_less(0.01)
	assert_vector(other.body.position).is_equal_approx(Vector3.ZERO, Vector3.ONE * 0.01)
