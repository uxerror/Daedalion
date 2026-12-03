class_name WorldContextTest
extends GdUnitTestSuite

const FIXTURES := "res://tests/world/fixtures/"
const JOURNAL := "quest.journal.entries"
const LEDGER := "inventory.stock.entries"
const VIEW := "view.indicator"
const WEST := "hall.west"
const EAST := "hall.east"


class PhysicsStop:
	extends Node
	var context: SessionContext
	var observations: Array[bool]

	func _physics_process(_delta: float) -> void:
		Framework.stop_session(context)
		observations.append(is_instance_valid(context) and context.is_queued_for_deletion())


func after_test() -> void:
	while Framework.session() != null:
		Framework.stop_session(Framework.session())


func _profile() -> GameProfile:
	return load(FIXTURES + "static_profile.tres").duplicate(true) as GameProfile


func _world(session: SessionContext) -> WorldContext:
	var issues: Array[ProfileDiagnostic]
	var world := session.create_world(load(FIXTURES + "static_world.tscn"), issues)
	assert_array(issues).is_empty()
	world.set_physics_process(false)
	return world


func _actor(world: WorldContext, key := WEST) -> EntityContext:
	return world.entity(WorldContext.placement_id(key, "root"))


func _ledger(world: WorldContext, role := "server") -> StubWorldLedger:
	return world.service(LEDGER, role) as StubWorldLedger


func _sampler(actor: EntityContext) -> StubTickFragment:
	return actor.get_node("sampler") as StubTickFragment


func _assert_zero(counts: ContextCensus) -> void:
	assert_int(counts.services).is_zero()
	assert_int(counts.fragments).is_zero()
	assert_int(counts.subscriptions).is_zero()
	assert_int(counts.timers).is_zero()
	for phase: String in ProfileSchedule.PHASES:
		assert_int(counts.handlers[phase]).is_zero()


func test_roles_bind_services_before_attachment() -> void:
	for role: String in ["server", "listen", "offline_authority"]:
		var session := Framework.start_session(_profile(), role)
		var world := _world(session)
		var execution_role := "offline_authority" if role == "offline_authority" else "server"
		var fragment := _sampler(_actor(world))
		assert_bool(fragment.bound_before_attachment).is_true()
		assert_object(fragment.ledger).is_same(_ledger(world, execution_role))
		assert_object(fragment.journal).is_same(session.service(JOURNAL, execution_role))
		assert_object(fragment.ledger.journal).is_same(fragment.journal)
		assert_int(_actor(world).settings.strength).is_equal(2)
		if role == "server":
			_assert_zero(session.census(VIEW))
			assert_bool(ResourceLoader.has_cached(FIXTURES + "indicator.tscn")).is_false()
		else:
			var counts := session.census(VIEW)
			assert_int(counts.services).is_equal(1)
			assert_int(counts.fragments).is_equal(2)
			assert_int(counts.handlers.present).is_equal(3)
			assert_int(counts.timers).is_equal(3)
			assert_int(counts.subscriptions).is_greater_equal(3)
		Framework.stop_session(session)


func test_client_selects_owner_or_observer_per_placement() -> void:
	var session := Framework.start_session(_profile(), "client")
	var world := _world(session)
	for key: String in [WEST, EAST]:
		var expected := "predicting_owner" if key == WEST else "observer"
		var fragment := _sampler(_actor(world, key))
		assert_str(fragment.role).is_equal(expected)
		assert_object(fragment.ledger).is_same(_ledger(world, expected))
		assert_int(_actor(world, key).census("movement.sampler").fragments).is_equal(1)
	assert_object(session.service(JOURNAL, "server")).is_null()
	var issues: Array[ProfileDiagnostic]
	assert_object(world.spawn("actor", "server", issues)).is_null()
	assert_str(issues[0].code).is_equal("invalid_placement")


func test_two_sessions_have_independent_worlds_and_primary_session() -> void:
	var resolved := Framework.compile(_profile())
	var first := Framework.start_session(resolved, "server")
	var second := Framework.start_session(resolved, "server")
	var a := _world(first)
	var b := _world(second)
	var same_session := _world(first)
	assert_object(a.world_3d).is_not_same(b.world_3d)
	assert_object(a.world_3d).is_not_same(same_session.world_3d)
	assert_object(_ledger(a)).is_not_same(_ledger(b))
	assert_object(_ledger(a)).is_not_same(_ledger(same_session))
	assert_object(_ledger(a).journal).is_same(_ledger(same_session).journal)
	assert_object(_ledger(a).journal).is_not_same(_ledger(b).journal)
	assert_object(Framework.session()).is_same(first)
	assert_object(Framework.world_of(_sampler(_actor(a)))).is_same(a)
	assert_object(Framework.world_of(_sampler(_actor(b)))).is_same(b)
	assert_array(a.members(&"interaction_target")).contains_exactly([_actor(a), _actor(a, EAST)])
	assert_object(_actor(a)).is_not_same(_actor(b))
	a.clock.step()
	assert_int(a.clock.tick).is_equal(1)
	assert_int(b.clock.tick).is_zero()
	assert_int(_ledger(a).commits).is_equal(2)
	assert_int(_sampler(_actor(a)).confirmed).is_equal(2)
	assert_int(_ledger(b).commits).is_zero()
	assert_array(_ledger(b).events).is_empty()
	assert_array(_ledger(a).events).is_not_empty()
	Framework.stop_session(first)
	assert_object(Framework.session()).is_same(second)
	assert_int(b.members(&"interaction_target").size()).is_equal(2)
	Framework.stop_session(second)
	assert_object(Framework.session()).is_null()


func test_profile_is_frozen_for_later_world_builds() -> void:
	var resolved := Framework.compile(_profile())
	var session := Framework.start_session(resolved, "server")
	resolved.ticks_per_second = 15
	resolved.scoped_factories.entity.clear()
	resolved.archetype_plans.actor.fragments.clear()
	session.profile.scoped_factories.world.clear()
	session.profile.archetype_plans.actor.settings.strength = 99
	var world := _world(session)
	assert_int(world.clock.ticks_per_second).is_equal(30)
	assert_int(_actor(world).settings.strength).is_equal(2)
	assert_bool(_sampler(_actor(world)).bound_before_attachment).is_true()


func test_authored_identity_and_runtime_high_water_mark() -> void:
	var previous := ""
	for build in 2:
		var session := Framework.start_session(_profile(), "server")
		var world := _world(session)
		var west := _actor(world)
		assert_str(west.entity_id).is_not_equal(_actor(world, EAST).entity_id)
		if build > 0:
			assert_str(west.entity_id).is_equal(previous)
		previous = west.entity_id
		west.name = "Renamed"
		west.placement_key = EAST
		assert_str(west.placement_key).is_equal(WEST)
		assert_object(world.entity(previous)).is_same(west)
		assert_int(world.high_water_mark).is_zero()
		var runtime := world.spawn("actor")
		var retired := runtime.entity_id
		runtime.free()
		assert_object(world.entity(retired)).is_null()
		assert_str(world.spawn("actor").entity_id).is_equal("r:2")
		assert_int(world.high_water_mark).is_equal(2)
		assert_int(world.census("movement.sampler").handlers.input).is_equal(3)
		Framework.stop_session(session)
	assert_str(WorldContext.placement_id("a/b", "c")).is_not_equal(
		WorldContext.placement_id("a", "b/c")
	)


func test_phase_schedule_is_invariant_under_permutation() -> void:
	var expected: Array[String] = []
	for phase: String in ProfileSchedule.PHASES:
		var labels := ["sampler"] if phase == "input" else ["actuator"]
		if phase == "probes":
			labels = ["sampler", "actuator"]
		for label: String in labels:
			for key: String in [WEST, EAST]:
				expected.append("/".join([phase, label, WorldContext.placement_id(key, "root")]))
	var profile := _profile()
	for attempt in 2:
		profile.modules.reverse()
		var session := Framework.start_session(profile, "server")
		var world := _world(session)
		world.clock.step()
		assert_array(_ledger(world).events).is_equal(expected)
		assert_float(_sampler(_actor(world)).last_delta).is_equal(1.0 / 30)
		Framework.stop_session(session)


func test_fixed_rate_on_world_physics_frames() -> void:
	var session := Framework.start_session(_profile(), "server")
	var world := _world(session)
	await get_tree().physics_frame
	world.set_physics_process(true)
	for frame in Engine.physics_ticks_per_second:
		await get_tree().physics_frame
	assert_int(world.clock.tick).is_equal(30)


func test_phase_cycle_and_invalid_profile_create_no_nodes() -> void:
	var profile := _profile()
	var catalog := ModuleCatalog.discover(profile.module_roots, ResolvedProfile.new())
	var sampler := catalog["movement.sampler"].duplicate(true) as ModuleManifest
	catalog[sampler.id] = sampler
	sampler.order = ["movement.actuator"]
	var count := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	var result := ProfileCompiler.compile_catalog(profile, catalog)
	var issues: Array[ProfileDiagnostic]
	assert_object(Framework.start_session(result, "server", issues)).is_null()
	assert_str(issues[0].code).is_equal("module_cycle")
	assert_str(issues[0].message).contains(
		"movement.actuator -> movement.sampler -> movement.actuator"
	)
	assert_array(issues).is_equal(result.diagnostics)
	assert_int(Framework.get_child_count()).is_zero()
	assert_float(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)).is_equal(count)


func test_phase_reads_and_writes_define_dependency_and_cycle() -> void:
	var profile := _profile()
	var catalog := ModuleCatalog.discover(profile.module_roots, ResolvedProfile.new())
	for id: String in ["movement.actuator", "movement.sampler"]:
		catalog[id] = catalog[id].duplicate(true)
	var actuator := catalog["movement.actuator"]
	var sampler := catalog["movement.sampler"]
	actuator.order.clear()
	sampler.writes = ["floor"]
	actuator.reads = ["floor"]
	var result := ProfileCompiler.compile_catalog(profile, catalog)
	assert_bool(result.is_valid()).is_true()
	assert_array(Array(result.phase_order.probes)).is_equal([sampler.id, actuator.id])
	sampler.reads = ["stance"]
	actuator.writes = ["stance"]
	result = ProfileCompiler.compile_catalog(profile, catalog)
	assert_bool(result.is_valid()).is_false()
	assert_str(result.diagnostics[0].field).is_equal("phases/probes")
	assert_str(result.diagnostics[0].message).contains(
		"movement.actuator -> movement.sampler -> movement.actuator"
	)


func test_disabled_module_has_no_resources_or_registrations() -> void:
	var profile := _profile()
	profile.modules[-1].enabled = false
	profile.archetypes[-1].fragments = ["movement.actuator"]
	var session := Framework.start_session(profile, "listen")
	var world := _world(session)
	world.clock.step()
	_assert_zero(session.census(VIEW))
	_assert_zero(world.census(VIEW))
	_assert_zero(_actor(world).census(VIEW))
	assert_bool(ResourceLoader.has_cached(FIXTURES + "indicator.tscn")).is_false()
	assert_int(world.census("movement.sampler").handlers.probes).is_equal(2)


func test_teardown_releases_subscriptions_timers_bodies_and_space() -> void:
	var orphans := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	var session := Framework.start_session(_profile(), "listen")
	var world := _world(session)
	var clock := world.clock
	var west := _actor(world)
	var body := west.get_node("actuator/Body") as StaticBody3D
	var collision := body.get_node("Shape") as CollisionShape3D
	var shape_ref: WeakRef = weakref(collision.shape)
	var space_ref: WeakRef = weakref(world.world_3d)
	var indicator := west.get_node("Indicator") as StubViewIndicator
	assert_bool(indicator.is_stopped()).is_false()
	assert_bool(indicator.timeout.is_connected(indicator._on_timer_timeout)).is_true()
	await get_tree().physics_frame
	var query := PhysicsRayQueryParameters3D.create(Vector3(-2, 2, 0), Vector3(-2, -2, 0))
	var hit := world.world_3d.direct_space_state.intersect_ray(query)
	assert_that(hit.get("rid")).is_equal(body.get_rid())
	var space := world.world_3d
	Framework.stop_session(session)
	assert_bool(is_instance_valid(body)).is_false()
	assert_bool(is_instance_valid(indicator)).is_false()
	assert_object(shape_ref.get_ref()).is_null()
	assert_dict(space.direct_space_state.intersect_ray(query)).is_empty()
	space = null
	assert_object(space_ref.get_ref()).is_null()
	clock.step()
	assert_float(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)).is_equal(orphans)


func test_selected_provider_is_the_only_session_service() -> void:
	var profile := _profile()
	var catalog := ModuleCatalog.discover(profile.module_roots, ResolvedProfile.new())
	var alternate := catalog["quest.journal"].duplicate(true) as ModuleManifest
	alternate.id = "quest.archive"
	catalog[alternate.id] = alternate
	var entry := ModuleEntry.new()
	entry.module_id = alternate.id
	profile.modules.append(entry)
	var choice := ProviderChoice.new()
	choice.scope = "session"
	choice.capability_id = JOURNAL
	choice.implementation_id = alternate.id
	profile.providers.append(choice)
	var session := Framework.start_session(
		ProfileCompiler.compile_catalog(profile, catalog), "server"
	)
	var world := _world(session)
	assert_int(session.census(alternate.id).services).is_equal(1)
	_assert_zero(session.census("quest.journal"))
	assert_object(_sampler(_actor(world)).journal).is_same(session.service(JOURNAL, "server"))


func test_failed_world_build_rolls_back_factories_and_placements() -> void:
	var session := Framework.start_session(_profile(), "listen")
	var orphans := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	var source := (load(FIXTURES + "static_world.tscn") as PackedScene).instantiate()
	var east := source.get_node("Hall/East") as EntityContext
	east.placement_key = WEST
	var duplicate_scene := PackedScene.new()
	assert_int(duplicate_scene.pack(source)).is_equal(OK)
	source.free()
	var issues: Array[ProfileDiagnostic]
	assert_object(session.create_world(duplicate_scene, issues)).is_null()
	assert_str(issues[0].field).is_equal("entity_id")
	assert_int(session.census().services).is_equal(1)
	assert_int(session.census().fragments).is_zero()
	assert_float(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)).is_equal(orphans)
	assert_int(_world(session).members(&"interaction_target").size()).is_equal(2)


func test_clock_rate_inherits_and_participates_in_digest() -> void:
	var profile := _profile()
	var child := GameProfile.new()
	child.id = "variant"
	child.base_profile = profile
	var inherited := Framework.compile(child)
	assert_int(inherited.ticks_per_second).is_equal(30)
	child.ticks_per_second = 60
	var changed := Framework.compile(child)
	assert_str(changed.simulation_digest).is_not_equal(inherited.simulation_digest)
	profile.ticks_per_second = 0
	child.ticks_per_second = 0
	assert_str(Framework.compile(child).simulation_digest).is_equal(changed.simulation_digest)
	child.ticks_per_second = -1
	var issues: Array[ProfileDiagnostic]
	assert_object(Framework.start_session(child, "server", issues)).is_null()
	assert_str(issues[0].field).is_equal("ticks_per_second")


func test_stop_inside_manual_step_defers_until_handlers_return() -> void:
	var session := Framework.start_session(_profile(), "server")
	var world := _world(session)
	var observed: Array[bool] = []
	var handler := func(_tick: int, _delta: float) -> void:
		Framework.stop_session(session)
		observed.append(is_instance_valid(session) and session.is_queued_for_deletion())
	world.clock.bind_handler(0, "movement.sampler", handler)
	world.clock.step()
	assert_array(observed).contains_exactly([true])
	assert_int(_ledger(world).commits).is_equal(2)
	await session.tree_exited
	await get_tree().process_frame
	assert_bool(is_instance_valid(world)).is_false()
	var other := Framework.start_session(_profile(), "server")
	Framework.stop_session(other)
	assert_bool(is_instance_valid(other)).is_false()


func test_stop_from_world_physics_callback_defers() -> void:
	var session := Framework.start_session(_profile(), "server")
	var world := _world(session)
	var probe := PhysicsStop.new()
	var observations: Array[bool] = []
	probe.context = session
	probe.observations = observations
	world.add_child(probe)
	await session.tree_exited
	assert_array(observations).contains_exactly([true])


func test_census_attributes_connections_to_the_module_receiver() -> void:
	var session := Framework.start_session(_profile(), "listen")
	var world := _world(session)
	var journal := session.service(JOURNAL, "server") as StubSessionJournal
	assert_int(journal.tree_exiting.get_connections().size()).is_equal(1)
	assert_int(session.census("quest.journal").subscriptions).is_zero()
	var ledger := _ledger(world)
	ledger.entry_committed.connect(journal.commit_entry)
	assert_int(session.census("quest.journal").subscriptions).is_equal(1)
	ledger.entry_committed.disconnect(journal.commit_entry)
	assert_int(session.census("quest.journal").subscriptions).is_zero()
	assert_int(session.census(VIEW).subscriptions).is_equal(3)
