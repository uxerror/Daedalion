class_name GroundRulesTest
extends GdUnitTestSuite

const DT := 1.0 / 60.0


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
	BunnyHopRule.sprint_takeoff(
		state,
		profile.sprinting_speed,
		profile.bunny_hop_acceleration,
		profile.max_speed,
		profile.can_bunnyhop,
		profile.lerp_speed,
		DT,
		output
	)
	assert_float(output.current_speed).is_equal(7.0 + profile.bunny_hop_acceleration)
	assert_float(output.bunny_hop_speed).is_equal(output.current_speed)
	assert_float(state.bunny_hop_speed).is_equal(7.0)
	BunnyHopRule.sprint_takeoff(
		output,
		profile.sprinting_speed,
		profile.bunny_hop_acceleration,
		profile.max_speed,
		profile.can_bunnyhop,
		profile.lerp_speed,
		DT,
		output
	)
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
	assert_int(LandingRollRule.classify(-8.5, -8.5, -6)).is_equal(LandingRollRule.Landing.HARD)
	assert_int(LandingRollRule.classify(-6, -8.5, -6)).is_equal(LandingRollRule.Landing.LAND)
	assert_int(LandingRollRule.classify(-5.9, -8.5, -6)).is_equal(LandingRollRule.Landing.NONE)
