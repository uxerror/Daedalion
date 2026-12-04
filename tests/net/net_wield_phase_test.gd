extends "wield_session_suite.gd"


func test_reused_trigger_command_cannot_commit_another_shot() -> void:
	_open()
	var rifle := _grant("LaserRifle")
	_equip(rifle)
	_tick(
		LegacyActorInput.wire(&"input_primary"), 1.0, 1 << LegacyActorInput.wire(&"input_primary")
	)
	var wield := _server.player_world.avatar_for(_owner.local_player_id()).wield
	for tick in 16:
		wield.tick(0.1)
	assert_float(rifle.inventory_item.charge_current).is_equal(99.0)


func test_ammo_switch_exchanges_reserve_in_full_bag_at_completion() -> void:
	_open()
	var pistol := _grant("Pistol")
	var stone := _grant("StoneBullets", 3)
	_equip(pistol)
	var inv := _actor.inventory_data
	var filler := InventorySlotPD.new()
	filler.inventory_item = preload("res://addons/cogito/InventoryPD/Items/Cogito_Dart.tres")
	GRID.insert(inv, filler, inv.inventory_slots.size() * 99, true)
	assert_bool(null in inv.inventory_slots).is_false()
	_server.player_world.inventory.flush_actor(_actor)
	_tick(LegacyActorInput.wire(&"equipment_cycle_ammo"))
	var wield := _server.player_world.avatar_for(_owner.local_player_id()).wield
	assert_float(wield.reload_left).is_greater(0.0)
	assert_int(stone.quantity).is_equal(3)
	_tick(-1, 5)
	assert_int(stone.quantity).is_zero()
	assert_int(pistol.inventory_item.current_ammo_type).is_equal(1)
	assert_float(pistol.inventory_item.charge_current).is_equal(3.0)
	assert_int(inv.find_slots("Foam Bullets")[0].quantity).is_equal(10)


func test_tentative_dart_binds_same_mesh_and_only_authority_recovers() -> void:
	_open()
	var darts := _grant("Dart", 2)
	_equip(darts)
	await _ticks(3)
	var own := _owner.player_world.actions.local_avatar()
	var cmd := ActorCommand.new()
	cmd.sequence = _sequence + 1
	cmd.wield_generation = own.wield.players.inventory.local.snapshot.generation
	cmd.add_edge(LegacyActorInput.wire(&"input_primary"))
	var shots := _owner.player_world.projectiles
	var level := _owner.player_world.active_level()
	var nodes := level.get_children()
	own.wield.predict(cmd, 1.0)
	var mesh: Node3D
	for child in level.get_children():
		if child is Node3D and child not in nodes and not child is AudioStreamPlayer3D:
			mesh = child
	assert_object(mesh).is_not_null()
	var official := []
	shots.launched.connect(func(_id: int, visual: Node3D): official.append(visual))
	_tick(LegacyActorInput.wire(&"input_primary"))
	assert_array(official).contains_exactly([mesh])
	await _ticks(12)
	assert_int(_server.player_world.projectiles.capture().size()).is_zero()
	assert_object(_server.player_world.world.entities.live_object("runtime:1")).is_not_null()
	assert_object(_server.player_world.world.entities.live_object("runtime:2")).is_null()


func test_fire_reject_restores_magazine_and_retires_one_effect(
	reason: String, _test_parameters := [["empty"], ["dead"], ["carry"], ["blocked"]]
) -> void:
	_open()
	var rifle := _grant("LaserRifle")
	_equip(rifle)
	var own := _owner.player_world.actions.local_avatar()
	var view := own.wield
	var events := []
	var cancelled := []
	view.feedback.cancelled.connect(func(key: String, _why: String): cancelled.append(key))
	_owner.player_world.combat.presented.connect(func(_a, event, _p): events.append(event))
	var cmd := ActorCommand.new()
	cmd.sequence = _sequence + 1
	cmd.wield_generation = _owner.player_world.inventory.local.snapshot.generation
	cmd.add_edge(LegacyActorInput.wire(&"input_primary"))
	view.predict(cmd, 1.0 / 60)
	assert_float(Phase.charge(view.projected)).is_equal(99.0)
	assert_array(events).contains_exactly([&"fire"])
	match reason:
		"empty":
			rifle.inventory_item.charge_current = 0
		"dead":
			_actor.is_dead = true
		"carry":
			_actor.player_interaction_component.carrying.carried_object = _level_root.get_node(
				"CarryBox/CarryableComponent"
			)
		"blocked":
			_actor.network_input_blocked = true
	_tick(LegacyActorInput.wire(&"input_primary"))
	assert_array(cancelled).contains_exactly(
		[
			preload("res://addons/cogito/Networking/net_wield.gd").action_key(
				LegacyActorInput.wire(&"input_primary"), cmd.sequence
			)
		]
	)
	_actor.is_dead = false
	_actor.network_input_blocked = false
	_actor.player_interaction_component.carrying.carried_object = null
	# Deliver a normal complete checkpoint for the command consumed by the fixture.
	var room := _server.player_world
	var authority := room.avatar_for(_owner.local_player_id())
	var frame := preload("res://addons/cogito/Networking/net_snapshot.gd").capture(
		_actor, room._tick + 1, authority.revision
	)
	authority.source.last_fresh_sequence = cmd.sequence
	frame = room._private_frame(authority, frame, view.owner_peer)
	view.players._receive_pose(view.player_id, view.life, frame)
	await get_tree().process_frame
	assert_array(_rays(_owner)).is_empty()
	assert_bool(view._view.animation.is_playing()).is_false()
	assert_float(Phase.charge(view.projected)).is_equal(rifle.inventory_item.charge_current)
	assert_array(events).contains_exactly([&"fire"])


func test_reload_interrupt_preserves_magazine_and_reserve(
	reason: String, _test_parameters := [["switch"], ["death"], ["carry"]]
) -> void:
	_open()
	var rifle := _grant("LaserRifle")
	rifle.inventory_item.charge_current = 2
	var ammo := _grant("LaserAmmo", 2)
	_equip(rifle)
	var own := _owner.player_world.actions.local_avatar()
	var sounds := []
	_owner.player_world.combat.presented.connect(func(_a, event, _p): sounds.append(event))
	var cmd := ActorCommand.new()
	cmd.sequence = _sequence + 1
	cmd.wield_generation = own.wield.players.inventory.local.snapshot.generation
	cmd.add_edge(LegacyActorInput.wire(&"equipment_reload"))
	own.wield.predict(cmd, 1.0 / 60)
	assert_array(sounds).contains_exactly([&"reload"])
	_tick(LegacyActorInput.wire(&"equipment_reload"))
	var room := _server.player_world
	var avatar := room.avatar_for(_owner.local_player_id())
	match reason:
		"switch":
			_equip(rifle)
		"death":
			_actor.player_attributes.health.subtract(9999)
		"carry":
			var comp := (
				_level_root.get_node("CarryBox/CarryableComponent") as CogitoCarryableComponent
			)
			room.carry.grab(comp, _actor.player_interaction_component)
	_pump()
	assert_float(avatar.wield.reload_left).is_zero()
	assert_array(sounds).contains_exactly([&"reload"])
	assert_dict(own.feedback.pending).is_empty()
	assert_int(ammo.quantity).is_equal(2)
	assert_float(rifle.inventory_item.charge_current).is_equal(2.0)


class WieldDriver:
	extends ActorCommandSource
	var edge := -1
	var sampled_tick := -1
	var sampled_seq := -1

	func sample(node: Node, seq: int) -> ActorCommand:
		var cmd := super.sample(node, seq)
		cmd.yaw = 0
		cmd.pitch = 0
		cmd.neck_yaw = 0
		cmd.held = 1 << LegacyActorInput.wire(&"input_secondary")
		if edge >= 0:
			cmd.add_edge(edge)
			sampled_tick = Engine.get_physics_frames()
			sampled_seq = seq
			edge = -1
		return cmd


func _impair(rtt: int) -> void:
	var schedule := {"delay_ms": 0.5 * rtt, "jitter_ms": 10, "seed": 140}
	for channel in [0, 1, 2]:
		_network[1].configure(2, channel, schedule)
		_network[2].configure(1, channel, schedule)
		_network[3].configure(1, channel, schedule)


func test_command_tick_fire_and_reload_over_impaired_transport(
	rtt: int, _test_parameters := [[16], [150]]
) -> void:
	_open()
	var rifle := _grant("LaserRifle")
	rifle.inventory_item.charge_current = 3
	var ammo := _grant("LaserAmmo", 1)
	_equip(rifle)
	var driver := WieldDriver.new()
	InputRouter.push(_owner.local_player().on_input)
	_owner.local_player().input_source = driver
	_server.player_world.mark_teleport(_owner.local_player_id())
	await _ticks(30)
	_impair(rtt)
	var own_events := []
	var commits := []
	var server_wield := _server.player_world.avatar_for(_owner.local_player_id()).wield
	server_wield.feedback.committed.connect(func(row: Dictionary): commits.append(row))
	_owner.player_world.combat.presented.connect(
		func(_actor_view, event, _point):
			if event in [&"fire", &"reload"]:
				own_events.append([event, Engine.get_physics_frames(), driver.sampled_seq])
	)
	for edge in [
		LegacyActorInput.wire(&"input_primary"), LegacyActorInput.wire(&"equipment_reload")
	]:
		driver.edge = edge
		await _ticks(2)
		var label := &"fire" if edge == LegacyActorInput.wire(&"input_primary") else &"reload"
		assert_array(own_events).is_not_empty()
		if own_events.is_empty():
			return
		assert_array(own_events.back()).contains_exactly(
			[label, driver.sampled_tick, driver.sampled_seq]
		)
		assert_float(_owner.local_player().camera.fov).is_equal(server_wield.profile.ads_fov)
		await _ticks(35)
	await _ticks(100)
	assert_int(own_events.size()).is_equal(2)
	assert_int(commits.size()).is_equal(2)
	if commits.size() != 2:
		return
	assert_str(commits[0].status).is_equal("accepted")
	assert_str(commits[1].status).is_equal("accepted")
	assert_float(_level_root.get_node("West/Health").value_current).is_equal(99.0)
	assert_float(rifle.inventory_item.charge_current).is_equal(52.0)
	assert_int(ammo.quantity).is_zero()
	print("NS6 RTT ", rtt, " owner fire/reload ticks 0/0; hits 1, magazine 52, reserve 0")


func test_flight_presentation_at_each_cleared_room_tick(
	rtt: int, _test_parameters := [[16], [150]]
) -> void:
	_open(true)
	var dart := _grant("Dart")
	_equip(dart)
	var driver := WieldDriver.new()
	InputRouter.push(_owner.local_player().on_input)
	_owner.local_player().input_source = driver
	_server.player_world.mark_teleport(_owner.local_player_id())
	for branch in _branches:
		branch.player_world.active_level().get_node("West").position.z = -17
	await _ticks(30)
	_impair(rtt)
	var trace := {}
	var errors: Array[float] = []
	var tentative := {}
	var launch_tick := -1
	var shown := {}
	var impacts := []
	_other.player_world.projectiles.ended.connect(func(_id, hit): impacts.append(hit))
	driver.edge = LegacyActorInput.wire(&"input_primary")
	for step in 75:
		await _ticks(1)
		var authority := _server.player_world.projectiles
		if not authority._flights.is_empty():
			var server: Dictionary = authority._flights.values()[0]
			trace[server.clear_tick] = server.visual.global_position
			launch_tick = server.row.launch_tick
		var owner_flights := _owner.player_world.projectiles
		if not owner_flights._tentative.is_empty():
			var trial: Dictionary = owner_flights._tentative.values()[0]
			var age: int = trial.shown_tick - trial.row.launch_tick
			tentative[age] = trial.visual.global_position
		if not owner_flights._flights.is_empty():
			var flight: Dictionary = owner_flights._flights.values()[0]
			if flight.has("owner_view") and not flight.owner_view.stopped:
				shown[flight.owner_view.shown_tick] = flight.visual.global_position
		var observers := _other.player_world.projectiles
		if not observers._flights.is_empty():
			var remote: Dictionary = observers._flights.values()[0]
			if trace.has(remote.clear_tick):
				observers.present(remote.clear_tick + 100)
				assert_vector(remote.visual.global_position).is_equal_approx(
					trace[remote.clear_tick], Vector3.ONE * 0.0001
				)
	for tick: int in shown:
		if trace.has(tick):
			errors.append(shown[tick].distance_to(trace[tick]))
	var offsets: Array[float] = []
	for age: int in tentative:
		if trace.has(launch_tick + age):
			offsets.append(tentative[age].distance_to(trace[launch_tick + age]))
	offsets.sort()
	assert_int(offsets.size()).is_greater(0)
	if not offsets.is_empty():
		assert_float(offsets.back()).is_less(0.02)
		print(
			"NS6 tentative RTT ",
			rtt,
			" ticks ",
			offsets.size(),
			" p95/max m ",
			offsets[ceili(0.95 * offsets.size()) - 1],
			"/",
			offsets.back()
		)
	errors.sort()
	assert_int(errors.size()).is_greater(8)
	assert_array(impacts).contains_exactly([true])
	assert_object(_server.player_world.world.entities.live_object("runtime:1")).is_not_null()
	assert_object(_server.player_world.world.entities.live_object("runtime:2")).is_null()
	if not errors.is_empty():
		assert_float(errors.back()).is_less(0.0001)
		print(
			"NS6 flight RTT ",
			rtt,
			" ticks ",
			errors.size(),
			" p95/max m ",
			errors[ceili(0.95 * errors.size()) - 1],
			"/",
			errors.back()
		)


func test_held_ammo_pickup_starts_owner_reload_on_release() -> void:
	_open()
	var rifle := _grant("LaserRifle")
	rifle.inventory_item.charge_current = 2
	_equip(rifle)
	var loose := InventorySlotPD.new()
	loose.inventory_item = preload("res://addons/cogito/InventoryPD/Items/Cogito_LaserAmmo.tres")
	var point := _actor.get_aim_transform().origin + Vector3.FORWARD
	var body := _server.player_world.spawner.spawn_item(loose, 1, point)
	var component := body.get_node("ExtendedPickupInteraction") as ExtendedPickupInteraction
	component.hold_time = 0.001
	_pump()
	var id := _server.player_world.world.entities.id_for(body)
	var node := _owner.player_world.world.entities.live_object(id)
	var local := node.get_node("ExtendedPickupInteraction") as ExtendedPickupInteraction
	local.hold_time = 0.001
	var events := []
	_owner.player_world.combat.presented.connect(func(_a, event, _p): events.append(event))
	var actions := _owner.player_world.interactions
	actions._begin_hold(local.get_actions(_owner.local_player().player_interaction_component)[0])
	_pump()
	actions._hold_start_ms -= 5
	_server.player_world.interactions._holds[2].time -= 5
	assert_array(events).is_empty()
	actions.release(local.input_map_action)
	assert_array(events).contains_exactly([&"reload"])
	assert_float(rifle.inventory_item.charge_current).is_equal(2.0)
	_pump()
	var wield := _server.player_world.avatar_for(_owner.local_player_id()).wield
	assert_float(wield.reload_left).is_greater(0)
	_tick(-1, wield.profile.reload_seconds)
	assert_float(rifle.inventory_item.charge_current).is_equal(52.0)
	assert_array(events).contains_exactly([&"reload"])


func test_trigger_edge_without_fire_intent_cannot_spend_ammo() -> void:
	_open()
	var rifle := _grant("LaserRifle")
	_equip(rifle)
	var wield := _server.player_world.avatar_for(_owner.local_player_id()).wield
	var cmd := ActorCommand.new()
	cmd.sequence = _sequence
	cmd.wield_generation = wield.generation
	cmd.add_edge(LegacyActorInput.wire(&"input_primary"))
	var mag: float = rifle.inventory_item.charge_current
	_actor.current_command = cmd
	wield.tick(1.0 / 60)
	assert_float(rifle.inventory_item.charge_current).is_equal(mag)


func test_rejected_dart_retires_mesh_without_impact_or_recovery() -> void:
	_open()
	_equip(_grant("Dart"))
	var own := _owner.player_world.actions.local_avatar()
	var command := ActorCommand.new()
	command.sequence = _sequence + 1
	command.add_edge(LegacyActorInput.wire(&"input_primary"))
	command.wield_generation = _owner.player_world.inventory.local.snapshot.generation
	var projectiles := _owner.player_world.projectiles
	var impacts := []
	projectiles.ended.connect(func(_id, hit): impacts.append(hit))
	own.wield.predict(command, 1.0 / 60)
	assert_int(projectiles._tentative.size()).is_equal(1)
	var mesh: Node3D = projectiles._tentative.values()[0].visual
	_actor.network_input_blocked = true
	_tick(LegacyActorInput.wire(&"input_primary"))
	assert_dict(projectiles._tentative).is_empty()
	assert_bool(mesh.is_queued_for_deletion()).is_true()
	assert_dict(projectiles._flights).is_empty()
	assert_array(impacts).is_empty()
	assert_object(_server.player_world.world.entities.live_object("runtime:1")).is_null()
