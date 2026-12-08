extends GdUnitTestSuite

const DT := 1.0 / 60.0


func test_requested_motion_can_be_repeated_without_advancing_its_input() -> void:
	var state := MotorState.new()
	state.main_velocity = Vector3(1, 3, -2)
	state.direction = Vector3(0.6, 0, 0.8)
	state.current_speed = 6.0000000003
	state.current_lerp_speed = 12.0
	state.speed_multiplier = 0.7
	state.gravity_vec = Vector3(0, -0.125, 0)
	var original := state.main_velocity
	var a := MotorState.new()
	var b := MotorState.new()
	MotorStepRule.request_motion(state, true, DT, a)
	MotorStepRule.request_motion(state, true, DT, b)
	assert_vector(a.last_velocity).is_equal(b.last_velocity)
	assert_vector(a.main_velocity).is_equal(a.last_velocity)
	assert_vector(a.requested_velocity).is_equal(a.last_velocity + state.gravity_vec)
	assert_vector(b.requested_velocity).is_equal(a.requested_velocity)
	assert_vector(state.main_velocity).is_equal(original)
	assert_float(state.current_speed).is_equal(6.0000000003)
	MotorStepRule.request_motion(state, false, DT, b)
	assert_vector(b.main_velocity).is_equal(Vector3(0.8, 3, -1.6))


func test_runs_without_scene_tree() -> void:
	var output := []
	var args := [
		"--headless",
		"--path",
		ProjectSettings.globalize_path("res://"),
		"--script",
		"res://tests/player/movement_step_probe.gd",
	]
	var status := OS.execute(OS.get_executable_path(), args, output, true)
	var log_text := "\n".join(output)
	assert_int(status).is_zero()
	assert_bool("MOVEMENT MAINLOOP PASS" in log_text).override_failure_message(log_text).is_true()
	assert_bool("SCRIPT ERROR" in log_text).is_false()


func test_platform_takeoff_uses_authored_vertical_momentum() -> void:
	for speed: float in [-1.25, 0.0, 2.75]:
		var velocity := Vector3(4, speed, -2)
		for policy in [
			CharacterBody3D.PLATFORM_ON_LEAVE_ADD_VELOCITY,
			CharacterBody3D.PLATFORM_ON_LEAVE_ADD_UPWARD_VELOCITY
		]:
			assert_vector(MotorStepRule.platform_takeoff(velocity, policy)).is_equal(
				Vector3.UP * speed
			)
		var none := MotorStepRule.platform_takeoff(
			velocity, CharacterBody3D.PLATFORM_ON_LEAVE_DO_NOTHING
		)
		assert_vector(none).is_equal(Vector3.ZERO)


func test_rotating_segment_follows_authored_physics_callback(
	forced: bool, _test_parameters := [[false], [true]]
) -> void:
	var root := Node3D.new()
	get_tree().root.add_child(root)
	var native := AnimatableBody3D.new()
	native.set_script(preload("res://addons/cogito/CogitoObjects/cogito_door.gd"))
	var door := (native as Node3D) as CogitoDoor
	door.open_rotation = Vector3(-91, 0, 0) if forced else Vector3(0, 95, 0)
	door.door_speed = 3.6 if forced else 1.0
	if forced:
		door.forced_rotation_axis = CogitoDoor.ForcedRotationAxis.AXIS_X
	var other := native.duplicate() as Node3D
	root.add_child(native)
	root.add_child(other)
	var motion := preload("res://addons/cogito/Networking/net_support_motion.gd").new(other, 1)
	await get_tree().physics_frame
	door.open_door(null)
	motion.start(0, door.open_rotation, 1)
	var worst := 0.0
	for tick in range(1, 131):
		await get_tree().physics_frame
		var pose := motion.pose(tick)
		for axis in 3:
			worst = maxf(worst, pose.basis[axis].distance_to(native.basis[axis]))
	motion.close()
	root.free()
	print("PR8 ROTATION forced=", forced, " maximum basis column error=", worst)
	assert_float(worst).is_less(0.0002)


func test_sliding_segment_matches_offline_collision_on_both_physics_sync_modes() -> void:
	var output := []
	var args := [
		"--headless",
		"--path",
		ProjectSettings.globalize_path("res://"),
		"--fixed-fps",
		"60",
		"res://tests/player/sliding_support_probe.tscn",
	]
	var status := OS.execute(OS.get_executable_path(), args, output, true)
	var log_text := "\n".join(output)
	assert_int(status).override_failure_message(log_text).is_zero()
	assert_bool("PR8 SLIDING RID" in log_text).is_true()
	assert_bool("SCRIPT ERROR" in log_text).is_false()


func test_offline_lift_and_rider_at_fixed_render_rate(
	fps: int, _test_parameters := [[30], [60], [144]]
) -> void:
	var output := []
	var args := [
		"--headless",
		"--path",
		ProjectSettings.globalize_path("res://"),
		"--fixed-fps",
		str(fps),
		"res://tests/player/offline_lift_runner.tscn",
	]
	var status := OS.execute(OS.get_executable_path(), args, output, true)
	var log_text := "\n".join(output)
	assert_int(status).override_failure_message(log_text).is_zero()
	assert_int(log_text.count("SOLO LIFT")).is_equal(2)
	assert_bool("SCRIPT ERROR" in log_text).is_false()
