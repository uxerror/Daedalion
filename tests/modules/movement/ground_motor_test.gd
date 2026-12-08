class_name GroundMotorTest
extends "res://tests/modules/movement/ground_motor_fixture.gd"


func _runtime_world(role := "server") -> WorldContext:
	var world := Framework.start_session(_profile(["movement.stairs"]), role).create_world()
	world.set_physics_process(false)
	_add_floor(world)
	return world


func _driver(world: WorldContext, dispatch: String) -> CharacterMotor:
	var motor := (
		world.spawn("actor").service("movement.motor.step", world.session.role) as CharacterMotor
	)
	motor.source = MotorCommandQueue.new()
	if dispatch == "replay":
		var replay := StaticMotorReplaySpace.new()
		replay.bind(world, motor)
		replay.motor.state.copy_from(motor.state)
		return replay.motor
	return motor


func _step(world: WorldContext, motor: CharacterMotor, cmd: ActorCommand, dispatch: String) -> void:
	var commits := motor.commit_count
	cmd.sequence += 1
	match dispatch:
		"clock":
			(motor.source as MotorCommandQueue).push(cmd)
			world.clock.step()
		"direct":
			motor.tick(cmd, 1.0 / 60)
		"replay":
			var post := motor.state.duplicate() as MotorState
			assert_bool(motor.replay_tick(post, cmd, 1.0 / 60, cmd.sequence - 1)).is_true()
	assert_int(motor.commit_count).is_equal(commits + 1)


func test_roll_owns_takeoff_until_fixed_exit(
	dispatch: String, _test_parameters := [["clock"], ["direct"], ["replay"]]
) -> void:
	var world := _runtime_world()
	var motor := _driver(world, dispatch)
	await get_tree().physics_frame
	var cmd := ActorCommand.new()
	var jump: int = world.session.profile.action_wires.movement_jump
	cmd.move = Vector2.UP
	cmd.held = 1 << world.session.profile.action_wires.movement_sprint
	cmd.add_edge(jump)
	LandingRollRule.begin(motor.state, 60)
	motor.state.slide_remaining = 0.25
	motor.state.bunny_hop_speed += 1.0
	var hop := motor.state.bunny_hop_speed
	var peak_request := -INF
	for at in 60:
		_step(world, motor, cmd, dispatch)
		peak_request = maxf(peak_request, motor.state.requested_velocity.y)
		assert_int(motor.state.mode).is_equal(
			MotorState.Mode.ROLLING if at < 59 else MotorState.Mode.IDLE
		)
		assert_int(motor.state.roll_ticks).is_equal(59 - at)
		assert_float(motor.state.stamina).is_equal(60.0)
		assert_float(motor.state.bunny_hop_speed).is_equal(hop)
		assert_float(motor.state.slide_remaining).is_equal(0.25)
		assert_bool(motor.state.jumped_from_slide).is_false()
		cmd.edges.clear()
		cmd.held = 1 << jump
	assert_float(peak_request).is_less_equal(0.0)


func test_denied_held_takeoff_preserves_slide_and_hop(
	dispatch: String, _test_parameters := [["clock"], ["direct"], ["replay"]]
) -> void:
	var world := _runtime_world()
	var motor := _driver(world, dispatch)
	await get_tree().physics_frame
	var cmd := ActorCommand.new()
	cmd.move = Vector2.UP
	for id: String in ["movement_sprint", "movement_crouch", "movement_jump"]:
		cmd.held |= 1 << world.session.profile.action_wires[id]
	var s := motor.state
	s.mode = MotorState.Mode.SPRINTING
	s.stamina = 4
	s.current_speed = s.bunny_hop_speed
	var hop := s.bunny_hop_speed
	for at in 2:
		_step(world, motor, cmd, dispatch)
		assert_int(s.mode).is_equal(MotorState.Mode.SLIDING)
		assert_bool(s.jumped_from_slide).is_false()
		assert_float(s.jump_target_speed).is_zero()
		assert_float(s.stamina).is_equal(4.0)
		assert_float(s.slide_remaining).is_equal_approx(
			SlideSettings.new().slide_duration - at / 60.0, 0.000001
		)
		assert_float(s.bunny_hop_speed).is_equal(hop)
		assert_float(s.requested_velocity.y).is_less_equal(0)


func test_denied_standing_sprint_takeoff_cannot_gain_hop() -> void:
	var world := _runtime_world()
	var motor := _driver(world, "direct")
	await get_tree().physics_frame
	var cmd := ActorCommand.new()
	cmd.move = Vector2.UP
	cmd.held = (
		(1 << world.session.profile.action_wires.movement_sprint)
		| (1 << world.session.profile.action_wires.movement_jump)
	)
	motor.state.mode = MotorState.Mode.SPRINTING
	motor.state.stamina = 4
	motor.state.current_speed = motor.state.bunny_hop_speed
	var hop := motor.state.bunny_hop_speed
	_step(world, motor, cmd, "direct")
	assert_float(motor.state.bunny_hop_speed).is_equal(hop)
	assert_float(motor.state.jump_target_speed).is_zero()


func test_crouch_gate_precedes_slide_takeoff() -> void:
	var world := _runtime_world()
	var actor := world.spawn("actor")
	var motor: CharacterMotor = actor.service("movement.motor.step", "server")
	var posture: PostureAbility = actor.service("movement.posture.clearance", "server")
	(posture.parameters as PostureSettings).can_crouch_jump = false
	await get_tree().physics_frame
	var cmd := ActorCommand.new()
	cmd.move = Vector2.UP
	for id: String in ["movement_sprint", "movement_crouch", "movement_jump"]:
		cmd.held |= 1 << world.session.profile.action_wires[id]
	motor.state.mode = MotorState.Mode.SPRINTING
	_step(world, motor, cmd, "direct")
	assert_int(motor.state.mode).is_equal(MotorState.Mode.SLIDING)
	assert_bool(motor.state.jumped_from_slide).is_false()
	assert_float(motor.state.stamina).is_equal(60.0)


func test_slide_exit_commits_rule_outcome(
	axes: Vector2,
	held: bool,
	low: bool,
	remaining: float,
	expected: int,
	_test_parameters := [
		[Vector2.ZERO, true, true, 1.0, MotorState.Mode.IDLE],
		[Vector2.UP, false, false, 1.0, MotorState.Mode.WALKING],
		[Vector2.UP, false, true, 1.0, MotorState.Mode.SNEAKING],
		[Vector2.UP, true, false, 0.001, MotorState.Mode.WALKING],
		[Vector2.UP, true, true, 1.0, MotorState.Mode.SLIDING]
	]
) -> void:
	var world := _runtime_world()
	var motor := _driver(world, "direct")
	await get_tree().physics_frame
	var cmd := ActorCommand.new()
	cmd.move = axes
	if held:
		cmd.held |= 1 << world.session.profile.action_wires.movement_sprint
	if low:
		cmd.held |= 1 << world.session.profile.action_wires.movement_crouch
	motor.state.mode = (
		MotorState.Mode.SPRINTING if axes == Vector2.ZERO else MotorState.Mode.SLIDING
	)
	motor.state.slide_vector = Vector2.UP
	motor.state.slide_remaining = remaining
	_step(world, motor, cmd, "direct")
	assert_int(motor.state.mode).is_equal(expected)
	assert_bool(motor.state.slide_stopped).is_equal(expected != MotorState.Mode.SLIDING)


func _obstacle(world: WorldContext, size: Vector3, center: Vector3) -> void:
	var obstacle := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	obstacle.add_child(shape)
	obstacle.position = center
	world.add_child(obstacle)


func test_wall_hop_uses_each_air_solve() -> void:
	var world := _runtime_world()
	_obstacle(world, Vector3(4, 10, 1), Vector3(0, 3, -0.83))
	var motor := _driver(world, "direct")
	motor.body.position.y = 3
	await get_tree().physics_frame
	var cmd := ActorCommand.new()
	cmd.move = Vector2.UP
	cmd.held = 1 << world.session.profile.action_wires.movement_sprint
	var base := motor.state.bunny_hop_speed
	motor.state.main_velocity.z = -5
	for at in 2:
		motor.state.bunny_hop_speed = base + 1
		_step(world, motor, cmd, "direct")
		assert_bool(motor.state.on_wall).is_true()
		assert_vector(motor.state.wall_normal).is_equal_approx(Vector3.BACK, Vector3.ONE * 0.001)
		assert_float(motor.state.bunny_hop_speed).is_equal(base)
	cmd.move = Vector2.DOWN
	_step(world, motor, cmd, "direct")
	assert_bool(motor.state.on_wall).is_false()
	assert_vector(motor.state.wall_normal).is_equal(Vector3.ZERO)


func test_landing_from_jump_resolves_ground_and_slide_on_contact(
	low: bool, _test_parameters := [[true], [false]]
) -> void:
	var world := _runtime_world()
	var motor := _driver(world, "direct")
	motor.body.position.y = 0.02
	motor.state.main_velocity.y = -1.5
	motor.state.mode = MotorState.Mode.JUMPING
	motor.state.was_jumping = true
	motor.state.was_sprinting = true
	await get_tree().physics_frame
	var cmd := ActorCommand.new()
	cmd.move = Vector2.UP
	cmd.held = 1 << world.session.profile.action_wires.movement_sprint
	if low:
		cmd.held |= 1 << world.session.profile.action_wires.movement_crouch
	_step(world, motor, cmd, "direct")
	assert_bool(motor.state.on_floor).is_true()
	assert_int(motor.state.mode).is_equal(MotorState.Mode.SLIDING if low else MotorState.Mode.IDLE)
	assert_float(motor.state.main_velocity.y).is_zero()


class TunnelProbe:
	extends LocomotionModePort
	var blocked: bool
	var low: bool

	func probe(motor: CharacterMotor, _cmd: ActorCommand, _dt: float) -> bool:
		low = motor.active_shape != motor.standing_hull and motor.standing_hull.disabled
		blocked = motor.body.test_move(motor.sweep_origin(), Vector3.FORWARD * 0.6)
		return false


func test_private_first_query_restores_authoritative_capsule() -> void:
	var world := _runtime_world()
	_obstacle(world, Vector3(3, 0.2, 1), Vector3(0, 1.15, -0.75))
	var motor := _driver(world, "replay")
	var probe := TunnelProbe.new()
	motor.extension = probe
	await get_tree().physics_frame
	var post := motor.state.duplicate() as MotorState
	var cmd := ActorCommand.new()
	for low: bool in [true, false, true]:
		post.transform.origin = Vector3.UP * 0.01
		post.crouching_shape = low
		post.standing_shape = not low
		post.posture = MotorState.Posture.CROUCHING if low else MotorState.Posture.STANDING
		cmd.held = (1 << world.session.profile.action_wires.movement_crouch) if low else 0
		cmd.sequence += 1
		assert_bool(motor.replay_tick(post, cmd, 1.0 / 60, cmd.sequence - 1)).is_true()
		assert_bool(probe.low).is_equal(low)
		assert_bool(probe.blocked).is_equal(not low)
		assert_int(motor.commit_count).is_equal(cmd.sequence)


func _roll_scene(source: String) -> PackedScene:
	var placement := WorldContext.new()
	var entry := Node3D.new()
	entry.name = "Entry"
	placement.add_child(entry)
	entry.owner = placement
	if source != "spawn":
		var actor := EntityContext.new()
		actor.name = "Runner"
		actor.archetype_id = "actor"
		actor.placement_key = "spawn"
		actor.local_id = "runner"
		placement.add_child(actor)
		actor.owner = placement
		if source != "missing":
			var node := Node.new() if source == "wrong_type" else AnimationPlayer.new()
			node.name = "Clips"
			actor.add_child(node)
			node.owner = placement
			if node is AnimationPlayer and source != "no_clip":
				var library := AnimationLibrary.new()
				var roll := Animation.new()
				roll.length = 0.25
				if source == "looping":
					roll.loop_mode = Animation.LOOP_LINEAR
				library.add_animation(&"roll", roll)
				node.add_animation_library(&"", library)
				node.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	var scene := PackedScene.new()
	assert_int(scene.pack(placement)).is_equal(OK)
	placement.free()
	return scene


func _roll_request(source: String, enabled := true) -> BootRequest:
	var profile := _profile(["movement.stairs"])
	if source == "spawn":
		profile.world_defaults.actor_archetype = "actor"
	else:
		profile.archetypes[0].settings_patch.roll_animation_player = "Clips"
	if not enabled:
		profile.archetypes[0].settings_patch.roll_enabled = false
	var request := BootRequest.new()
	request.profile = Framework.compile(profile)
	request.definition = WorldDefinition.new()
	request.definition.placements = _roll_scene(source)
	request.entry = "entry"
	request.definition.entries[request.entry] = ^"Entry"
	return request


func test_invalid_solo_roll_rejects_boot_before_world_entered(
	source: String,
	_test_parameters := [["spawn"], ["missing"], ["wrong_type"], ["no_clip"], ["looping"]]
) -> void:
	var boot := auto_free(GameBoot.new()) as GameBoot
	var entered: Array[StringName] = []
	var watch := func(session: SessionContext):
		session.world_entered.connect(func(world: WorldContext): entered.append(world.name))
	Framework.child_entered_tree.connect(watch)
	var request := _roll_request(source)
	var children := Framework.get_child_count()
	var status := boot.start(request, Callable())
	var children_after := Framework.get_child_count()
	var rolled_back := not is_instance_valid(boot.world) and not is_instance_valid(boot.session)
	var empty := Framework.session() == null
	var count := entered.size()
	var valid := _roll_request("valid")
	var retry := boot.start(valid, Callable())
	Framework.child_entered_tree.disconnect(watch)
	assert_int(status).is_equal(ERR_INVALID_DATA)
	assert_int(count).is_zero()
	assert_int(children_after).is_equal(children)
	assert_bool(rolled_back and empty).is_true()
	assert_int(retry).is_equal(OK)
	assert_int(entered.size()).is_equal(1)
	assert_int(request.diagnostics.size()).is_equal(1)
	if request.diagnostics.size() == 1:
		var issue := request.diagnostics[0]
		assert_str(issue.module).is_equal("movement.landing")
		assert_str(issue.field).is_equal("roll_animation_player")
		assert_str(issue.message).contains("actor")
		assert_str(issue.message).contains("AnimationPlayer")
		assert_str(issue.message).contains("roll")
		if source != "spawn":
			assert_str(issue.message).contains("Clips")


func test_disabled_solo_roll_boots_without_animation() -> void:
	var boot := auto_free(GameBoot.new()) as GameBoot
	assert_int(boot.start(_roll_request("spawn", false), Callable())).is_equal(OK)
	var world := boot.world
	world.set_physics_process(false)
	_add_floor(world)
	var actor := world.local_actor
	var motor: CharacterMotor = actor.service("movement.motor.step", "offline_authority")
	assert_object(actor.service("movement.landing.impact", "offline_authority")).is_not_null()
	motor.body.position.y = 0.05
	motor.state.main_velocity.y = -10
	await get_tree().physics_frame
	world.clock.step()
	assert_bool(motor.state.on_floor).is_true()
	assert_int(motor.state.mode).is_not_equal(MotorState.Mode.ROLLING)


func test_authored_roll_clip_and_simulation_clock(
	role: String, _test_parameters := [["offline_authority"], ["server"]]
) -> void:
	var request := _roll_request("valid")
	var session := Framework.start_session(request.profile, role)
	var world := session.create_world(request.definition.placements)
	world.set_physics_process(false)
	_add_floor(world)
	var actor := world.get_node("Runner") as EntityContext
	var clips := actor.get_node("Clips") as AnimationPlayer
	var motor: CharacterMotor = actor.service("movement.motor.step", role)
	motor.body.position.y = 0.05
	motor.state.main_velocity.y = -10
	await get_tree().physics_frame
	world.clock.step()
	assert_int(motor.state.mode).is_equal(MotorState.Mode.ROLLING)
	var finished: Array[StringName] = []
	clips.animation_finished.connect(finished.append)
	if role == "server":
		clips.play(&"roll")
	else:
		assert_str(clips.current_animation).is_equal("roll")
	for at in 60:
		world.clock.step()
	if role == "server":
		assert_int(motor.state.mode).is_equal(MotorState.Mode.IDLE)
		assert_array(finished).is_empty()
	else:
		assert_int(motor.state.mode).is_equal(MotorState.Mode.ROLLING)
		clips.advance(0.3)
		assert_array(finished).contains_exactly([&"roll"])
		world.clock.step()
		assert_int(motor.state.mode).is_equal(MotorState.Mode.IDLE)


func test_rising_jump_near_floor_cannot_reenter_ground_on_held_input() -> void:
	var world := _runtime_world()
	var motor := _driver(world, "direct")
	motor.body.position.y = 0.003
	motor.state.mode = MotorState.Mode.JUMPING
	motor.state.main_velocity.y = 1.0
	motor.state.stamina = 20.0
	await get_tree().physics_frame
	var cmd := ActorCommand.new()
	cmd.held = 1 << world.session.profile.action_wires.movement_jump
	_step(world, motor, cmd, "direct")
	assert_float(motor.state.stamina).is_equal(20.0)
	assert_float(motor.state.main_velocity.y).is_between(0.0, 1.0)
	assert_bool(motor.state.on_floor).is_false()


func test_release_crouch_exits_active_slide_even_with_sprint_held(
	jump: bool, _test_parameters := [[true], [false]]
) -> void:
	var world := _runtime_world()
	var motor := _driver(world, "direct")
	await get_tree().physics_frame
	var cmd := ActorCommand.new()
	cmd.move = Vector2.UP
	var sprint := 1 << int(world.session.profile.action_wires.movement_sprint)
	cmd.held = sprint | (1 << world.session.profile.action_wires.movement_crouch)
	motor.state.mode = MotorState.Mode.SPRINTING
	_step(world, motor, cmd, "direct")
	assert_int(motor.state.mode).is_equal(MotorState.Mode.SLIDING)
	cmd.held = sprint
	if jump:
		cmd.held |= 1 << world.session.profile.action_wires.movement_jump
	_step(world, motor, cmd, "direct")
	assert_float(motor.state.slide_remaining).is_zero()
	assert_bool(motor.state.slide_stopped).is_true()
	assert_bool(motor.state.jumped_from_slide).is_false()
	assert_int(motor.state.mode).is_equal(
		MotorState.Mode.JUMPING if jump else MotorState.Mode.WALKING
	)
	if jump:
		assert_float(motor.intent_jump).is_equal(motor.settings.jump_velocity)


func test_roll_impact_publishes_owner_hull_before_next_probe(
	posture: bool, _test_parameters := [[true], [false]]
) -> void:
	var profile := _profile(["movement.slide", "movement.bunny_hop", "movement.stairs"])
	if not posture:
		profile.archetypes[0].fragments.remove_at(
			profile.archetypes[0].fragments.find("movement.posture")
		)
	var session := Framework.start_session(profile, "server")
	var world := session.create_world()
	world.set_physics_process(false)
	_add_floor(world)
	_obstacle(world, Vector3(3, 0.2, 1), Vector3(0, 1.15, -0.95))
	var motor := _driver(world, "clock")
	var space := StaticMotorReplaySpace.new()
	space.bind(world, motor)
	var live_probe := TunnelProbe.new()
	var private_probe := TunnelProbe.new()
	motor.extension = live_probe
	space.motor.extension = private_probe
	motor.body.position.y = 0.05
	motor.state.main_velocity.y = -10
	await get_tree().physics_frame
	var cmd := ActorCommand.new()
	_step(world, motor, cmd, "clock")
	assert_int(motor.state.mode).is_equal(MotorState.Mode.ROLLING)
	assert_bool(motor.state.try_crouch).is_equal(posture)
	assert_bool(motor.state.crouching_shape).is_equal(posture)
	assert_bool(motor.state.standing_shape).is_equal(not posture)
	assert_bool(motor.active_shape != motor.standing_hull).is_equal(posture)
	assert_bool(motor.standing_hull.disabled).is_equal(posture)
	var endpoint := MotorSessionEndpoint.new()
	world.add_child(endpoint)
	endpoint._world = world
	var block := endpoint._capture(motor)
	block.binding = 1
	block.life = 1
	block.generation = 1
	var codec := OwnerCheckpointCodec.new(session.profile, {}, "actor")
	var decoded := codec.decode(codec.encode(block))
	assert_bool(decoded.module_values.has(&"movement.posture.state")).is_equal(posture)
	var post := MotorMotionRecord.state(decoded)
	assert_int(post.posture).is_equal(
		MotorState.Posture.CROUCHING if posture else MotorState.Posture.STANDING
	)
	_step(world, motor, cmd, "clock")
	assert_bool(space.motor.replay_tick(post, cmd, 1.0 / 60, cmd.sequence - 1)).is_true()
	for probe in [live_probe, private_probe]:
		assert_bool(probe.low).is_equal(posture)
		assert_bool(probe.blocked).is_equal(not posture)
	assert_int(space.motor.commit_count).is_equal(1)
	for at in 59:
		_step(world, motor, cmd, "clock")
	assert_int(motor.state.mode).is_equal(MotorState.Mode.IDLE)
	cmd.move = Vector2.RIGHT
	cmd.held = 1 << session.profile.action_wires.movement_sprint
	_step(world, motor, cmd, "clock")
	assert_int(motor.state.mode).is_equal(MotorState.Mode.SPRINTING)


func test_stationary_sprint_jump_lands_idle(
	dispatch: String, _test_parameters := [["direct"], ["clock"], ["replay"]]
) -> void:
	var world := _runtime_world()
	var motor := _driver(world, dispatch)
	await get_tree().physics_frame
	var cmd := ActorCommand.new()
	cmd.move = Vector2.UP
	var sprint := 1 << int(world.session.profile.action_wires.movement_sprint)
	cmd.held = sprint
	_step(world, motor, cmd, dispatch)
	assert_int(motor.state.mode).is_equal(MotorState.Mode.SPRINTING)
	cmd.held |= 1 << world.session.profile.action_wires.movement_jump
	_step(world, motor, cmd, dispatch)
	assert_bool(motor.took_off).is_true()
	cmd.move = Vector2.ZERO
	cmd.held = sprint | (1 << world.session.profile.action_wires.movement_crouch)
	for tick in 90:
		_step(world, motor, cmd, dispatch)
		if motor.state.on_floor:
			break
	assert_bool(motor.state.on_floor).is_true()
	assert_int(motor.state.mode).is_equal(MotorState.Mode.IDLE)
	assert_float(motor.state.slide_remaining).is_zero()
	assert_bool(motor.state.slide_stopped).is_true()


func test_slide_falling_from_platform(
	dispatch: String,
	scenario: String,
	_test_parameters := [
		["clock", "release"],
		["direct", "release"],
		["replay", "release"],
		["clock", "roll"],
		["direct", "roll"],
		["replay", "roll"],
		["clock", "resume"],
		["direct", "resume"],
		["replay", "resume"],
		["clock", "expired"],
		["direct", "expired"],
		["replay", "expired"]
	]
) -> void:
	var world := _runtime_world()
	var height := 4.5 if scenario == "roll" else 0.75
	_obstacle(world, Vector3(4, 0.4, 3), Vector3(0, height - 0.2, 1))
	var motor := _driver(world, dispatch)
	motor.body.position.y = height
	motor.state.transform.origin.y = height
	await get_tree().physics_frame
	var cmd := ActorCommand.new()
	cmd.move = Vector2.UP
	var sprint := 1 << int(world.session.profile.action_wires.movement_sprint)
	cmd.held = sprint
	_step(world, motor, cmd, dispatch)
	cmd.held |= 1 << world.session.profile.action_wires.movement_crouch
	_step(world, motor, cmd, dispatch)
	assert_int(motor.state.mode).is_equal(MotorState.Mode.SLIDING)
	var departing := 0.0
	for tick in 120:
		_step(world, motor, cmd, dispatch)
		if departing == 0 and motor.state.was_sliding:
			departing = motor.state.slide_remaining
			if scenario == "release":
				cmd.held = sprint
			elif scenario == "expired":
				motor.state.slide_remaining = 0.01
		elif departing > 0 and motor.state.on_floor:
			break
	assert_bool(motor.state.on_floor).is_true()
	assert_float(departing).is_greater(0.0)
	match scenario:
		"roll":
			assert_int(motor.state.mode).is_equal(MotorState.Mode.ROLLING)
			for tick in 60:
				_step(world, motor, cmd, dispatch)
			assert_int(motor.state.mode).is_equal(MotorState.Mode.IDLE)
		"release":
			assert_int(motor.state.mode).is_equal(MotorState.Mode.WALKING)
		"expired":
			assert_int(motor.state.mode).is_equal(MotorState.Mode.SNEAKING)
		"resume":
			assert_int(motor.state.mode).is_equal(MotorState.Mode.SLIDING)
			assert_float(motor.state.slide_remaining).is_between(0.000001, departing - 1.0 / 60)
	assert_bool(motor.state.was_sliding).is_false()
	if scenario != "resume":
		assert_float(motor.state.slide_remaining).is_zero()
		assert_bool(motor.state.slide_stopped).is_true()


func test_stationary_contact_with_sprint_jump_memory(
	dispatch: String, _test_parameters := [["direct"], ["clock"], ["replay"]]
) -> void:
	var world := _runtime_world()
	var motor := _driver(world, dispatch)
	motor.body.position.y = 0.02
	motor.state.transform.origin.y = 0.02
	motor.state.main_velocity.y = -1.5
	motor.state.mode = MotorState.Mode.JUMPING
	motor.state.was_jumping = true
	motor.state.was_sprinting = true
	await get_tree().physics_frame
	var cmd := ActorCommand.new()
	cmd.held = (
		(1 << world.session.profile.action_wires.movement_sprint)
		| (1 << world.session.profile.action_wires.movement_crouch)
	)
	_step(world, motor, cmd, dispatch)
	assert_bool(motor.state.on_floor).is_true()
	assert_int(motor.state.mode).is_equal(MotorState.Mode.IDLE)
	assert_float(motor.state.slide_remaining).is_zero()
