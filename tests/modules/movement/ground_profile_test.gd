class_name GroundProfileTest
extends "res://tests/modules/movement/ground_motor_fixture.gd"


func _start_offline(profile: GameProfile) -> SessionContext:
	# These ground profiles spawn bare actors without an authored roll player.
	for entry in profile.modules:
		if entry.module_id == "movement.landing":
			entry.settings_patch.roll_enabled = false
	return Framework.start_session(profile, "offline_authority")


func test_required_provider_must_be_on_this_actor(
	requester: String,
	fragments: PackedStringArray,
	missing: String,
	_test_parameters := [
		["movement.posture", PackedStringArray(["movement.posture"]), "movement.motor"],
		[
			"movement.slide",
			PackedStringArray(
				["movement.motor", "movement.slide", "movement.sprint", "movement.stamina"]
			),
			"movement.posture"
		],
		[
			"movement.slide",
			PackedStringArray(["movement.motor", "movement.slide", "movement.posture"]),
			"movement.sprint"
		],
	]
) -> void:
	var profile := _profile([])
	var stripped := ArchetypeEntry.new()
	stripped.archetype_id = "stripped"
	stripped.fragments = fragments
	profile.archetypes.append(stripped)
	var resolved := Framework.compile(profile)
	(
		assert_bool(resolved.is_valid())
		. override_failure_message("Admitted stripped %s without %s" % [requester, missing])
		. is_false()
	)
	assert_bool(_has_issue(resolved, requester, "stripped", missing)).is_true()


func _has_issue(profile: ResolvedProfile, module: String, actor: String, detail: String) -> bool:
	for issue in profile.diagnostics:
		if issue.module == module and actor in str(issue) and detail in str(issue):
			return true
	return false


func test_motor_uses_session_input_without_an_input_fragment() -> void:
	var profile := _profile([])
	var motor_only := ArchetypeEntry.new()
	motor_only.archetype_id = "motor_only"
	motor_only.fragments = PackedStringArray(["movement.motor"])
	profile.archetypes.append(motor_only)
	var resolved := Framework.compile(profile)
	assert_bool(resolved.is_valid()).is_true()
	assert_that(resolved.archetype_plans.motor_only.fragments).is_equal(motor_only.fragments)


func test_disabled_abilities_have_no_fragments_handlers_timers_or_wire() -> void:
	var profile := _profile([])
	var stripped := ArchetypeEntry.new()
	stripped.archetype_id = "stripped"
	for module in profile.archetypes[0].fragments:
		if module not in ["movement.bunny_hop", "movement.slide"]:
			stripped.fragments.append(module)
	profile.archetypes.append(stripped)
	var session := _start_offline(profile)
	var world := session.create_world()
	world.set_physics_process(false)
	var full := world.spawn("actor")
	var bare := world.spawn("stripped")
	var block := OwnerCheckpointSnapshot.new()
	block.binding = 1
	block.life = 1
	block.generation = 1
	MotorMotionRecord.capture(block, MotorState.new())
	var codec := OwnerCheckpointCodec.new(session.profile, {}, "actor")
	var bare_codec := OwnerCheckpointCodec.new(session.profile, {}, "stripped")
	var decoded := bare_codec.decode(bare_codec.encode(block))
	assert_object(decoded).is_not_null()
	assert_object(codec.decode(bare_codec.encode(block))).is_null()
	assert_object(bare_codec.decode(codec.encode(block))).is_null()
	for id: String in ["movement.bunny_hop", "movement.slide"]:
		var census := bare.census(id)
		assert_int(census.fragments).is_zero()
		assert_int(census.services).is_zero()
		assert_int(census.timers).is_zero()
		for count: int in census.handlers.values():
			assert_int(count).is_zero()
		assert_bool(decoded.module_values.has(id + ".state")).is_false()
		assert_int(full.census(id).handlers.mode).is_equal(1)
		assert_bool(codec.decode(codec.encode(block)).module_values.has(id + ".state")).is_true()


func test_sprint_without_meter_requires_admission_and_crouch_sneaks() -> void:
	var without := ["movement.slide", "movement.stamina", "movement.bunny_hop"]
	assert_bool(Framework.compile(_profile(without)).is_valid()).is_false()
	var session := _start_offline(_profile(without, true))
	assert_object(session).is_not_null()
	var world := session.create_world()
	world.set_physics_process(false)
	_add_floor(world)
	var actor := world.spawn("actor")
	await get_tree().physics_frame
	var motor := actor.service("movement.motor.step", "offline_authority") as CharacterMotor
	var command := ActorCommand.new()
	command.move = Vector2.UP
	command.held = 1 << session.profile.action_wires[&"movement_sprint"]
	motor.state.on_floor = true
	motor.tick(command, 1.0 / 60)
	assert_int(motor.state.mode).is_equal(MotorState.Mode.SPRINTING)
	assert_bool(motor.state.has_stamina).is_false()
	assert_bool(motor.stamina_budget.is_valid()).is_false()
	motor.state.on_floor = true
	command.sequence += 1
	command.held |= 1 << session.profile.action_wires[&"movement_crouch"]
	motor.tick(command, 1.0 / 60)
	assert_int(motor.state.mode).is_equal(MotorState.Mode.SNEAKING)
	assert_bool(SprintStaminaRule.jump_affordable(false, 0, 5)).is_true()


func test_slide_duration_must_be_positive(
	duration: float,
	on_actor: bool,
	_test_parameters := [[0.0, false], [-1.0, false], [0.0, true], [-1.0, true]]
) -> void:
	var profile := _profile([])
	if on_actor:
		profile.archetypes[0].settings_patch.slide_duration = duration
	else:
		for entry in profile.modules:
			if entry.module_id == "movement.slide":
				entry.settings_patch.slide_duration = duration
	var resolved := Framework.compile(profile)
	var message := "Admitted slide_duration %s (actor override %s)" % [duration, on_actor]
	assert_bool(resolved.is_valid()).override_failure_message(message).is_false()
	assert_bool(_has_issue(resolved, "movement.slide", "actor", "slide_duration")).is_true()


func test_sprint_override_uses_declared_bool_after_inheritance() -> void:
	var profile := _profile(["movement.stamina"], true)
	var child := ArchetypeEntry.new()
	child.archetype_id = "runner"
	child.base_id = "actor"
	profile.archetypes.append(child)
	assert_bool(Framework.compile(profile).is_valid()).is_true()
	child.settings_patch.admit_without_spend = "false"
	var resolved := Framework.compile(profile)
	(
		assert_bool(resolved.is_valid())
		. override_failure_message("Admitted string as bool on runner")
		. is_false()
	)
	assert_bool(_has_issue(resolved, "movement.sprint", "runner", "admit_without_spend")).is_true()
	child.settings_patch.admit_without_spend = false
	assert_bool(Framework.compile(profile).is_valid()).is_false()


func test_value_limit_is_applied_to_the_bound_actor_plan() -> void:
	var profile: GameProfile = (
		load("res://tests/world/fixtures/minimal_actor_profile.tres").duplicate(true)
	)
	var catalog := ModuleCatalog.discover([], ResolvedProfile.new())
	var template := catalog["movement.sprint"].checkpoint_records["movement.sprint.state"]
	var other := ArchetypeEntry.new()
	other.archetype_id = "other"
	other.fragments.append("movement.motor")
	profile.archetypes.append(other)
	for fixture_module_id: String in ["fixture.extras", "fixture.last", "combat.equipment"]:
		var entry := ModuleEntry.new()
		entry.module_id = fixture_module_id
		profile.modules.append(entry)
		if fixture_module_id == "combat.equipment":
			profile.archetypes[0].fragments.append(fixture_module_id)
			continue
		var manifest := ModuleManifest.new()
		manifest.id = fixture_module_id
		catalog[fixture_module_id] = manifest
		var first := fixture_module_id == "fixture.extras"
		var actor := profile.archetypes[0] if first else other
		actor.fragments.append(fixture_module_id)
		for index in 15 if first else 1:
			var row := template.duplicate()
			row.wire = 40 + index if first else 60
			manifest.checkpoint_records[fixture_module_id + ".value%d" % index] = row
	var resolved := ProfileCompiler.compile_catalog(profile, catalog)
	assert_bool(resolved.is_valid()).is_true()
	var block := OwnerCheckpointSnapshot.new()
	block.binding = 1
	block.life = 1
	block.generation = 1
	MotorMotionRecord.capture(block, MotorState.new())
	for actor in profile.archetypes:
		var codec := OwnerCheckpointCodec.new(resolved, {}, actor.archetype_id)
		var wire := codec.encode(block)
		assert_int(wire[92]).is_equal(16 if actor.archetype_id == "actor" else 2)
		assert_object(codec.reader().read(wire)).is_not_null()
	profile.world_defaults.erase("actor_archetype")
	resolved = ProfileCompiler.compile_catalog(profile, catalog)
	(
		assert_bool(resolved.is_valid())
		. override_failure_message("Admitted implicit default plan with 17 values and named actors")
		. is_false()
	)
	assert_bool(_has_issue(resolved, "fixture.last", "default", "16")).is_true()
	var last_records := catalog["fixture.last"].checkpoint_records.duplicate()
	catalog["fixture.last"].checkpoint_records.clear()
	resolved = ProfileCompiler.compile_catalog(profile, catalog)
	assert_bool(resolved.is_valid()).is_true()
	var default_codec := LegacyCheckpointRecords.for_profile(resolved)
	var default_wire := default_codec.encode(block)
	assert_int(default_wire[92]).is_equal(16)
	assert_object(default_codec.reader().read(default_wire)).is_not_null()
	catalog["fixture.last"].checkpoint_records = last_records
	profile.world_defaults.actor_archetype = "actor"
	profile.archetypes[0].fragments.append("fixture.last")
	resolved = ProfileCompiler.compile_catalog(profile, catalog)
	(
		assert_bool(resolved.is_valid())
		. override_failure_message("Admitted actor with 17 values")
		. is_false()
	)
	assert_bool(_has_issue(resolved, "fixture.last", "actor", "16")).is_true()
	profile.archetypes.clear()
	profile.world_defaults.erase("actor_archetype")
	resolved = ProfileCompiler.compile_catalog(profile, catalog)
	(
		assert_bool(resolved.is_valid())
		. override_failure_message("Admitted default plan with 17 values")
		. is_false()
	)
	assert_bool(_has_issue(resolved, "fixture.last", "default", "16")).is_true()


func test_roll_duration_uses_role_and_offline_animation_event() -> void:
	var remaining := LandingSettings.new().roll_duration_ticks
	assert_int(remaining).is_equal(60)
	for tick in 60:
		assert_bool(LandingRollRule.finished(true, remaining, true)).is_false()
		remaining = LandingRollRule.remaining(remaining)
	assert_bool(LandingRollRule.finished(true, remaining, false)).is_true()
	assert_bool(LandingRollRule.finished(false, 0, false)).is_false()
	assert_bool(LandingRollRule.finished(false, 60, true)).is_true()


func test_archetype_speed_is_bound_for_live_and_replay() -> void:
	var profile := _profile([])
	var fast := ArchetypeEntry.new()
	fast.archetype_id = "fast"
	fast.base_id = "actor"
	fast.settings_patch = {"sprinting_speed": 11.25, "walking_speed": 6.5}
	profile.archetypes.append(fast)
	var session := _start_offline(profile)
	var world := session.create_world()
	world.set_physics_process(false)
	for id: String in ["actor", "fast"]:
		var actor := world.spawn(id)
		var motor := actor.service("movement.motor.step", "offline_authority") as CharacterMotor
		var replay := StaticMotorReplaySpace.new()
		replay.bind(world, motor)
		for instance: CharacterMotor in [motor, replay.motor]:
			assert_float(instance.settings.walking_speed).is_equal(6.5 if id == "fast" else 5.0)
			assert_float(instance.state.bunny_hop_speed).is_equal(11.25 if id == "fast" else 7.0)


func test_sprint_crouch_jump_uses_slide_takeoff_on_the_same_tick() -> void:
	var session := _start_offline(_profile([]))
	var world := session.create_world()
	world.set_physics_process(false)
	_add_floor(world)
	var actor := world.spawn("actor")
	await get_tree().physics_frame
	var motor := actor.service("movement.motor.step", "offline_authority") as CharacterMotor
	var command := ActorCommand.new()
	command.move = Vector2.UP
	for id: StringName in [&"movement_sprint", &"movement_crouch", &"movement_jump"]:
		command.held |= 1 << session.profile.action_wires[id]
	motor.state.mode = MotorState.Mode.SPRINTING
	motor.state.on_floor = true
	var hop_speed := motor.state.bunny_hop_speed
	var count := motor.commit_count
	motor.tick(command, 1.0 / 60)
	assert_bool(motor.state.jumped_from_slide).is_true()
	assert_float(motor.state.slide_remaining).is_zero()
	assert_float(motor.state.jump_target_speed).is_equal(7.5)
	assert_float(motor.state.bunny_hop_speed).is_equal(hop_speed)
	assert_int(motor.commit_count).is_equal(count + 1)
