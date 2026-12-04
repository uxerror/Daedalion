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


func test_sprint_takeoff_keeps_scalar_precision_and_hop_cap() -> void:
	var state := MotorState.new()
	var profile := LegacyLocomotionSettings.new()
	var output := MotorState.new()
	state.bunny_hop_speed = 7.0
	state.current_speed = 6.9
	profile.can_bunnyhop = true
	profile.sprinting_speed = 7.0
	profile.bunny_hop_acceleration = 0.1000000001
	profile.max_speed = 7.15
	LegacyGroundRule.sprint_takeoff(state, profile, DT, output)
	assert_float(output.current_speed).is_equal(7.0 + profile.bunny_hop_acceleration)
	assert_float(output.bunny_hop_speed).is_equal(output.current_speed)
	assert_float(state.bunny_hop_speed).is_equal(7.0)
	LegacyGroundRule.sprint_takeoff(output, profile, DT, output)
	assert_float(output.current_speed).is_equal(profile.max_speed)


func test_jump_and_sprint_stamina_boundaries() -> void:
	assert_bool(SprintStaminaRule.jump_affordable(false, 0.0, 5.0)).is_true()
	assert_bool(SprintStaminaRule.jump_affordable(true, 5.0, 5.0)).is_true()
	assert_bool(SprintStaminaRule.jump_affordable(true, 4.99, 5.0)).is_false()
	assert_bool(SprintStaminaRule.can_start_sprint(false, true, false, 20.0)).is_false()
	assert_bool(SprintStaminaRule.can_start_sprint(false, true, true, 5.0)).is_false()
	assert_bool(SprintStaminaRule.can_start_sprint(false, true, true, 5.01)).is_true()
	assert_int(SprintStaminaRule.sprint(true, 0.2)).is_equal(SprintStaminaRule.Sprint.LOW)
	assert_int(SprintStaminaRule.sprint(true, 0.0)).is_equal(SprintStaminaRule.Sprint.EMPTY)
	assert_int(SprintStaminaRule.sprint(false, 0.0)).is_equal(SprintStaminaRule.Sprint.ACTIVE)
	var blocked := JumpRule.eligibility(false, false, true, false, true)
	assert_int(blocked).is_equal(JumpRule.Eligibility.BLOCKED)
	var crouched := JumpRule.eligibility(false, true, true, true, false)
	assert_int(crouched).is_equal(JumpRule.Eligibility.BLOCKED)


func test_stamina_on_flat_floor_slope_and_steps() -> void:
	var flat := SprintStaminaRule.run_rate(Vector3.UP, Vector3.FORWARD, 2, 2, 4, 3, 7, 1)
	var up_step := SprintStaminaRule.run_rate(Vector3.UP, Vector3.FORWARD, 2.125, 2, 4, 3, 7, 1)
	var down_step := SprintStaminaRule.run_rate(Vector3.UP, Vector3.FORWARD, 1.5, 2, 4, 3, 7, 1)
	var slope := SprintStaminaRule.run_rate(Vector3.UP, Vector3(0, -3, 4), 1, 1, 4, 3, 7, 1)
	assert_float(flat).is_equal(3.0)
	assert_float(up_step).is_equal(5.0)
	assert_float(down_step).is_equal(1.0)
	assert_float(slope).is_equal_approx(5.4, 0.000001)
	assert_float(SprintStaminaRule.amount(up_step, DT)).is_equal(5.0 * DT)


func test_stair_candidates_observe_slope_height_and_wall() -> void:
	var height := StairStepRule.search_height(true, true, Vector3.UP, Vector3.UP * 0.25)
	assert_vector(StairStepRule.candidate(height, 0, 2)).is_equal(height)
	assert_vector(StairStepRule.candidate(height, 1, 2)).is_equal(Vector3.UP * 0.125)
	assert_float(StairStepRule.rise(Vector3.UP, Vector3.DOWN * 0.25, 0)).is_equal(0.25)
	assert_bool(is_nan(StairStepRule.rise(Vector3.RIGHT, Vector3.DOWN, 1))).is_true()
	var descent := StairStepRule.descent(Vector3.UP, Vector3.DOWN * 0.25, 0.125, 1)
	assert_float(descent).is_equal(-0.25)
	var at_margin := StairStepRule.descent(Vector3.UP, Vector3.DOWN * 0.125, 0.125, 1)
	assert_bool(is_nan(at_margin)).is_true()
	var along := StairStepRule.along_wall(Vector3(3, 0, 6), 0.5, Vector3.RIGHT)
	assert_vector(along).is_equal(Vector3(0, 0, 3))


func test_slide_entry_resume_and_timeout() -> void:
	var state := MotorState.new()
	var next := MotorState.new()
	SlideRule.enter(state, Vector2.UP, 1.5, next)
	assert_vector(next.slide_vector).is_equal(Vector2.UP)
	assert_float(next.slide_remaining).is_equal(1.5)
	next.was_sliding = true
	next.slide_remaining = DT
	SlideRule.enter(next, Vector2.LEFT, 1.5, next)
	assert_vector(next.slide_vector).is_equal(Vector2.UP)
	assert_float(next.slide_remaining).is_equal(DT)
	var sliding := SlideRule.action(Vector2.UP, true, false, false)
	assert_int(sliding).is_equal(SlideRule.Action.CONTINUE)
	assert_int(SlideRule.action(Vector2.UP, true, true, false)).is_equal(SlideRule.Action.SNEAK)
	assert_float(JumpRule.slide_velocity(4, 1.3)).is_equal(5.2)


func test_crouch_clearance_shape_threshold_and_landing() -> void:
	assert_bool(MotorPostureRule.latch(true, true, false)).is_true()
	assert_bool(MotorPostureRule.latch(true, true, false, true)).is_false()
	assert_bool(MotorPostureRule.latch(true, false, false)).is_false()
	assert_bool(MotorPostureRule.crouch_requested(false, true)).is_true()
	assert_bool(MotorPostureRule.tall_shape_ready(-0.25, -1)).is_false()
	assert_bool(MotorPostureRule.tall_shape_ready(-0.249, -1)).is_true()
	assert_int(MotorStepRule.landing(-8.5, -8.5, -6)).is_equal(MotorStepRule.Landing.HARD)
	assert_int(MotorStepRule.landing(-6, -8.5, -6)).is_equal(MotorStepRule.Landing.LAND)
	assert_int(MotorStepRule.landing(-5.9, -8.5, -6)).is_equal(MotorStepRule.Landing.NONE)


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
