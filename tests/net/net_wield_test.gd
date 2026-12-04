extends "wield_session_suite.gd"


func test_hitscan_rate_empty_private_ammo_and_reload(_timeout := 20000) -> void:
	_open()
	var rifle := _grant("LaserRifle")
	var ammo := _grant("LaserAmmo", 2)
	var item := rifle.inventory_item as WieldableItemPD
	item.charge_current = 3
	_server.player_world.inventory.flush_actor(_actor)
	_pump()
	_equip(rifle, true)
	var wield := _server.player_world.avatar_for(_owner.local_player_id()).wield
	assert_object(wield.stack).is_null()
	_tick(LegacyActorInput.wire(&"input_primary"))
	assert_float(item.charge_current).is_equal(3.0)
	_equip(rifle)
	assert_object(wield.stack).is_same(rifle)
	var observer := _other.player_world.avatar_for(_owner.local_player_id())
	assert_str(observer.wield.public_item.get_file()).is_equal("Cogito_LaserRifle.tres")
	assert_array(observer.actor.inventory_data.find_slots(item.name)).is_empty()
	var own := _owner.player_world.inventory.local
	var private_item := own.equipped_stack().inventory_item as WieldableItemPD
	assert_object(private_item).is_not_same(item)
	var hits: Array[Node3D] = []
	var target := _server.player_world.active_level().get_node("West")
	target.get_node("Hitbox").got_hit.connect(func(who: Node3D): hits.append(who))
	await _ticks(3)
	_tick(LegacyActorInput.wire(&"input_primary"), 0.01, 0, true)
	assert_array(hits).is_empty()
	_tick(-1, 0.01, 1 << LegacyActorInput.wire(&"input_secondary"))
	assert_bool(observer.wield.aiming).is_true()
	_tick(LegacyActorInput.wire(&"input_primary"), 0.01, 0, true)
	assert_bool(observer.wield.aiming).is_true()
	var hp: float = _actor.player_attributes.health.value_current
	for i in 10:
		_tick(LegacyActorInput.wire(&"input_primary"), 0.01)
	assert_int(hits.size()).is_equal(1)
	assert_float(private_item.charge_current).is_equal(2.0)
	for i in 50:
		_tick(-1, 0.02, 1 << LegacyActorInput.wire(&"input_primary"))
	assert_array(hits).contains_exactly([_actor, _actor, _actor])
	assert_float(target.get_node("Health").value_current).is_equal(97.0)
	assert_float(_actor.player_attributes.health.value_current).is_equal(hp)
	assert_float(private_item.charge_current).is_zero()
	_tick(LegacyActorInput.wire(&"equipment_reload"))
	assert_bool(own.snapshot.reloading).is_true()
	_tick(-1, wield.profile.reload_seconds * 0.5)
	assert_int(ammo.quantity).is_equal(2)
	assert_float(private_item.charge_current).is_zero()
	_equip(rifle)
	_tick(-1, 5)
	assert_bool(own.snapshot.reloading).is_false()
	assert_int(ammo.quantity).is_equal(2)
	_equip(rifle)
	_tick(LegacyActorInput.wire(&"equipment_reload"))
	_tick(-1, wield.profile.reload_seconds + 0.01)
	assert_int(ammo.quantity).is_zero()
	assert_float(private_item.charge_current).is_equal(100.0)


func test_melee_guards_light_and_consumable_are_actor_relative(_timeout := 20000) -> void:
	_open()
	var axe := _grant("Pickaxe")
	var light := _grant("Flashlight")
	var drink := _grant("HealthExtension")
	_equip(axe)
	await _ticks(3)
	var target := _server.player_world.active_level().get_node("West/Health")
	_actor.network_input_blocked = true
	_tick(LegacyActorInput.wire(&"input_primary"))
	_actor.network_input_blocked = false
	_actor.is_sitting = true
	_tick(LegacyActorInput.wire(&"input_primary"))
	_actor.is_sitting = false
	_actor.is_showing_ui = true
	_tick(LegacyActorInput.wire(&"input_primary"))
	_actor.is_showing_ui = false
	_actor.is_dead = true
	_tick(LegacyActorInput.wire(&"input_primary"))
	_actor.is_dead = false
	_actor.player_interaction_component.carrying.carried_object = target.get_parent()
	_tick(LegacyActorInput.wire(&"input_primary"))
	_actor.player_interaction_component.carrying.carried_object = null
	assert_float(target.value_current).is_equal(100.0)
	_tick(LegacyActorInput.wire(&"input_primary"))
	assert_float(target.value_current).is_equal(97.0)
	_equip(light)
	_tick(LegacyActorInput.wire(&"input_primary"), 5.0)
	var observer := _other.player_world.avatar_for(_owner.local_player_id())
	assert_bool(observer.wield.light_on).is_true()
	_tick(-1, 1)
	assert_float(light.inventory_item.charge_current).is_equal(96.0)
	var other := _server.player_world.avatar_for(_other.local_player_id()).actor
	var previous_max: float = _actor.player_attributes.health.value_max
	var untouched: float = other.player_attributes.health.value_max
	_actor.player_attributes.health.value_current = 20.0
	_equip(drink)
	_tick(LegacyActorInput.wire(&"input_primary"), 5.0)
	assert_float(_actor.player_attributes.health.value_max).is_equal(previous_max + 50)
	assert_float(_owner.local_player().player_attributes.health.value_max).is_equal(
		previous_max + 50
	)
	assert_float(other.player_attributes.health.value_max).is_equal(untouched)
	assert_float(_owner.local_player().player_attributes.health.value_current).is_equal(70.0)
	assert_int(drink.quantity).is_zero()


func test_projectiles_are_cosmetic_on_replica_and_pickups_are_unique(_timeout := 20000) -> void:
	_open()
	var darts := _grant("Dart", 2)
	var pistol := _grant("Pistol")
	var ids: Array[int] = []
	var impacts: Array[int] = []
	var shots := _other.player_world.projectiles
	shots.launched.connect(
		func(id: int, visual: Node3D):
			ids.append(id)
			assert_bool(visual is CollisionObject3D).is_false()
			assert_array(visual.find_children("*", "CollisionObject3D", true, false)).is_empty()
	)
	shots.ended.connect(
		func(id: int, hit: bool):
			if hit:
				impacts.append(id)
	)
	var level := _server.player_world.active_level()
	var hits: Array[Node3D] = []
	level.get_node("West/Hitbox").got_hit.connect(func(who: Node3D): hits.append(who))
	_equip(darts)
	await _ticks(3)
	for i in 2:
		_tick(LegacyActorInput.wire(&"input_primary"), 5.0)
		if i == 0:
			var late := _observer(4)
			assert_int(late.player_world.projectiles._flights.size()).is_equal(1)
		await _ticks(12)
		assert_int(hits.size()).is_equal(i + 1)
		var object := _server.player_world.world.entities.live_object("runtime:%d" % (i + 1))
		assert_object(object).is_not_null()
		if object:
			var pickup := object.get_node("PickupComponent")
			var pic := _actor.player_interaction_component
			assert_bool(_server.player_world.spawner.collect(pickup, pic, false).ok).is_true()
			assert_bool(_server.player_world.spawner.collect(pickup, pic, false).ok).is_false()
	assert_array(impacts).contains_exactly(ids)
	assert_int(ids.size()).is_equal(2)
	assert_int(ids[0]).is_not_equal(ids[1])
	_equip(pistol)
	var forward: Array[float] = []
	shots.launched.connect(
		func(id: int, visual: Node3D):
			var heading: Vector3 = shots._flights[id].row.velocity.normalized()
			forward.append(-visual.global_basis.z.normalized().dot(heading))
	)
	_tick(LegacyActorInput.wire(&"input_primary"), 5.0)
	await _ticks(12)
	assert_array(hits).contains_exactly([_actor, _actor, _actor])
	# Offline the foam bullet takes Bullet_Point's basis: its length points along the shot.
	assert_int(forward.size()).is_equal(1)
	assert_float(forward[0]).is_greater(0.95)
	assert_int(ids.size()).is_equal(3)
	assert_float(pistol.inventory_item.charge_current).is_equal(9.0)


func test_pistol_ammo_quickslot_and_predicted_rejection(_timeout := 15000) -> void:
	_open()
	var pistol := _grant("Pistol")
	var stones := _grant("StoneBullets", 3)
	var own := _owner.player_world.inventory.local
	var local_item := (
		own.data.inventory_slots[pistol.origin_index].inventory_item as WieldableItemPD
	)
	var actor := _owner.local_player() as CogitoPlayerAdvanced
	var submenu := local_item.get_quickslot_set(actor.player_interaction_component)
	assert_bool(submenu.activate(1, actor)).is_true()
	_pump()
	var preview := _owner.player_world.actions.local_avatar().wield.projected
	assert_int(preview.decode_s32(Phase.Field.INDEX * 4)).is_equal(1)
	assert_float(Phase.charge(preview)).is_zero()
	assert_int(local_item.current_ammo_type).is_zero()
	assert_bool(own.snapshot.reloading).is_true()
	_tick(-1, 5.0)
	assert_float(local_item.charge_current).is_equal(3.0)
	assert_int(stones.quantity).is_zero()
	assert_int(own.data.find_slots(local_item.ammo_types[0].name)[0].quantity).is_equal(10)
	# The owner predicts before finding out that the server has blocked this actor.
	var remote := _owner.player_world.avatar_for(_owner.local_player_id()).wield
	var cmd := ActorCommand.new()
	cmd.sequence = _sequence + 1
	cmd.add_edge(LegacyActorInput.wire(&"input_primary"))
	cmd.wield_generation = _owner.player_world.inventory.local.snapshot.generation
	remote.predict(cmd, 1.0)
	var key := preload("res://addons/cogito/Networking/net_wield.gd").action_key(
		LegacyActorInput.wire(&"input_primary"), cmd.sequence
	)
	assert_bool(remote.feedback.pending.has(key)).is_true()
	assert_float(local_item.charge_current).is_equal(3.0)
	_actor.network_input_blocked = true
	_tick(LegacyActorInput.wire(&"input_primary"))
	assert_bool(remote.feedback.pending.has(key)).is_false()
	assert_bool(remote._view.animation.is_playing()).is_false()
	assert_float(pistol.inventory_item.charge_current).is_equal(3.0)


func test_rifle_activates_mp2_button_with_shooter_on_authority(_timeout := 15000) -> void:
	_open()
	var level := _server.player_world.active_level()
	var button := level.get_node("Button") as CogitoButton
	# The shipped generic_button scene wires this exact signal to its MP2 adapter.
	button.damage_received.connect(button._on_damage_received)
	var rifle := _grant("LaserRifle")
	_equip(rifle)
	await _ticks(3)
	var aim := _actor.get_aim_transform()
	button.global_position = aim.origin - aim.basis.z * 1.5
	# Let this test placement enter the entire accepted view window.
	await _ticks(14)
	_tick(LegacyActorInput.wire(&"input_primary"))
	assert_bool(button.has_been_used).is_true()
	var observed := _other.player_world.active_level().get_node("Button") as CogitoButton
	assert_bool(observed.has_been_used).is_true()
	assert_float(rifle.inventory_item.charge_current).is_equal(99.0)


func test_poison_dart_applies_element_only_to_authoritative_target(_timeout := 15000) -> void:
	_open()
	var level := _server.player_world.active_level()
	var target := level.get_node("West") as CogitoStaticInteractable
	target.cogito_properties.material_properties = 0
	var replica := _other.player_world.active_level().get_node("West") as CogitoStaticInteractable
	_equip(_grant("Dart_Poison"))
	await _ticks(2)
	_tick(LegacyActorInput.wire(&"input_primary"))
	await _ticks(9)
	assert_float(target.get_node("Health").value_current).is_equal(100.0)
	assert_bool(target.cogito_properties.is_poisoned).is_true()
	await _ticks(8)
	assert_bool(replica.cogito_properties.is_poisoned).is_true()
	assert_bool(replica.cogito_properties.is_processing()).is_false()
	assert_float(replica.get_node("Health").value_current).is_equal(100.0)


func test_owner_viewmodel_stays_visible_when_firing_after_equip(_timeout := 15000) -> void:
	_open()
	var slot := _grant("LaserRifle")
	_equip(slot)
	var view: Variant = _owner.player_world.avatar_for(_owner.local_player_id()).wield._view
	var mesh: Node3D = view.model.get_node("LaserRifleMesh")
	for frame in 120:
		if not view.animation.is_playing():
			break
		await get_tree().process_frame
	assert_bool(view.animation.is_playing()).is_false()
	assert_bool(mesh.visible).is_true()
	var profile: Variant = _owner.player_world.avatar_for(_owner.local_player_id()).wield.profile
	view.play(profile.fire_clip)
	await get_tree().process_frame
	assert_bool(mesh.visible).is_true()
	view.cancel()
	assert_bool(mesh.visible).is_true()


func test_rifle_draws_laser_ray_for_owner_and_observers(_timeout := 15000) -> void:
	_open()
	var rifle := _grant("LaserRifle")
	_equip(rifle)
	await _ticks(3)
	var id := _owner.local_player_id()
	var remote := _owner.player_world.avatar_for(id).wield
	var cmd := ActorCommand.new()
	cmd.sequence = _sequence + 1
	cmd.add_edge(LegacyActorInput.wire(&"input_primary"))
	cmd.wield_generation = _owner.player_world.inventory.local.snapshot.generation
	remote.predict(cmd, 1.0)
	# Offline the rifle draws its laser_ray_prefab from the muzzle on every shot.
	assert_int(_rays(_owner).size()).is_equal(1)
	_tick(LegacyActorInput.wire(&"input_primary"))
	await _ticks(2)
	assert_int(_rays(_other).size()).is_equal(1)
	# The shooter keeps its predicted ray and gets no second one from the server.
	assert_int(_rays(_owner).size()).is_equal(1)
	assert_float(rifle.inventory_item.charge_current).is_equal(99.0)


func test_accepted_top_up_plays_spatial_sound_once(
	asset: String,
	reserve: String,
	listen: bool,
	_test_parameters := [
		["Pistol", "FoamBullets", false],
		["Pistol", "FoamBullets", true],
		["LaserRifle", "LaserAmmo", true],
		["Flashlight", "Battery", false]
	]
) -> void:
	_open(listen)
	var slot := _grant(asset)
	slot.inventory_item.charge_current = 2
	_grant(reserve, 1)
	_equip(slot)
	var sounds: Array = []
	var viewers: Array[Facade] = [_owner, _other]
	if listen:
		viewers.append(_server)
	for branch: Facade in viewers:
		var level := branch.player_world.active_level()
		level.child_entered_tree.connect(
			func(node: Node):
				if node is AudioStreamPlayer3D:
					sounds.append([level.get_instance_id(), node.stream.resource_path.get_file()])
		)
	var remote := _owner.player_world.avatar_for(_owner.local_player_id()).wield
	var command := ActorCommand.new()
	command.sequence = _sequence + 1
	command.add_edge(LegacyActorInput.wire(&"equipment_reload"))
	command.wield_generation = _owner.player_world.inventory.local.snapshot.generation
	remote.predict(command, 1.0)
	assert_int(sounds.size()).is_equal(1)
	_tick(LegacyActorInput.wire(&"equipment_reload"))
	command.wield_generation = _owner.player_world.inventory.local.snapshot.generation
	remote.predict(command, 1.0)
	var expected := []
	for branch: Facade in viewers:
		expected.append([branch.player_world.active_level().get_instance_id(), "metalClick.ogg"])
	assert_array(sounds).contains_exactly_in_any_order(expected)


func test_stone_switch_presents_one_live_reload_to_both_views() -> void:
	_open()
	var pistol := _grant("Pistol")
	_grant("StoneBullets", 3)
	var id := _owner.local_player_id()
	var local := _owner.player_world.inventory.local
	var item := local.data.inventory_slots[pistol.origin_index].inventory_item as WieldableItemPD
	var actor := _owner.local_player()
	var own_events: Array = []
	var other_events: Array = []
	_owner.player_world.combat.presented.connect(func(_a, event, _p): own_events.append(event))
	_other.player_world.combat.presented.connect(func(_a, event, _p): other_events.append(event))
	var observer := _other.player_world.avatar_for(id).actor
	var animator := observer.get_node("AnimationPlayer") as AnimationPlayer
	var clips: Array = []
	animator.animation_started.connect(func(clip): clips.append(clip))
	var submenu := item.get_quickslot_set(actor.player_interaction_component)
	assert_bool(submenu.activate(1, actor)).is_true()
	assert_array(own_events).contains_exactly([&"reload"])
	assert_array(other_events).is_empty()
	_pump()
	var wield := _owner.player_world.avatar_for(id).wield
	assert_str(wield._view.animation.current_animation).is_equal(wield.profile.reload_clip)
	assert_float(Phase.charge(wield.projected)).is_zero()
	_tick(-1, wield.profile.reload_seconds / 2)
	assert_float(Phase.charge(wield.projected)).is_zero()
	_tick(-1, wield.profile.reload_seconds)
	assert_float(item.charge_current).is_equal(3.0)
	assert_array(own_events).contains_exactly([&"reload"])
	assert_array(other_events).contains_exactly([&"reload"])
	assert_array(clips).contains_exactly([&"Pistol_Reload"])


func test_ineligible_reload_is_silent_and_server_rejection_stops_tentative_clip() -> void:
	_open()
	var pistol := _grant("Pistol")
	_equip(pistol)
	var id := _owner.local_player_id()
	var remote := _owner.player_world.avatar_for(id).wield
	var events: Array = []
	_owner.player_world.combat.presented.connect(func(_a, event, _p): events.append(event))
	# With an empty magazine only incompatible ammo is present. With a full
	# magazine, or a server-only input block, compatible rounds are available.
	_grant("StoneBullets", 2)
	for attempt in 3:
		if attempt == 1:
			_grant("FoamBullets", 1)
		_actor.network_input_blocked = attempt == 2
		pistol.inventory_item.charge_current = 10.0 if attempt == 1 else 0.0
		_server.player_world.inventory.flush_actor(_actor)
		_pump()
		var command := ActorCommand.new()
		command.sequence = _sequence + 1
		command.wield_generation = _owner.player_world.inventory.local.snapshot.generation
		command.add_edge(LegacyActorInput.wire(&"equipment_reload"))
		remote.predict(command, 5.0)
		var previewing: bool = (
			remote._view.animation.current_animation == remote.profile.reload_clip
		)
		assert_bool(previewing).is_equal(attempt == 2)
		_tick(LegacyActorInput.wire(&"equipment_reload"))
		assert_bool(_owner.player_world.inventory.local.snapshot.reloading).is_false()
	assert_array(events).contains_exactly([&"reload"])
	assert_bool(remote._view.animation.is_playing()).is_false()


func test_reload_interrupting_equip_shows_the_pistol_mesh() -> void:
	_open()
	var pistol := _grant("Pistol")
	_grant("StoneBullets", 3)
	_equip(pistol)
	var wield := _owner.player_world.avatar_for(_owner.local_player_id()).wield
	var mesh := wield._view.model.get_node("ToyPistol_mesh") as Node3D
	wield._view.animation.advance(0.04)
	assert_bool(mesh.visible).is_false()
	_tick(LegacyActorInput.wire(&"equipment_cycle_ammo"))
	wield._view.animation.advance(0.01)
	assert_str(wield._view.animation.current_animation).is_equal(wield.profile.reload_clip)
	assert_bool(mesh.visible).is_true()


func test_observer_hand_follows_equip_switch_and_holster() -> void:
	_open(true)
	var id := _owner.local_player_id()
	var observer := _other.player_world.avatar_for(id)
	var host_view := _server.player_world.avatar_for(id)
	var skeleton := observer.actor.get_node("Rig/Skeleton3D") as Skeleton3D
	var hand := skeleton.get_node("WieldHand") as BoneAttachment3D
	assert_int(hand.bone_idx).is_equal(skeleton.find_bone("DEF-hand.R"))
	assert_bool(_owner.local_player().has_node("Rig/Skeleton3D/WieldHand")).is_false()
	var rifle := _grant("LaserRifle")
	var lamp := _grant("Flashlight")
	var axe := _grant("Pickaxe")
	_equip(rifle)
	await _ticks(2)
	var barrel := hand.find_child("blasterA", true, false) as MeshInstance3D
	assert_bool(barrel.is_visible_in_tree()).is_true()
	assert_bool(host_view.wield._view.model.is_visible_in_tree()).is_true()
	assert_object(barrel.get_parent().get_parent()).is_same(hand)
	assert_vector(hand.position).is_equal_approx(
		skeleton.get_bone_global_pose(hand.bone_idx).origin, Vector3.ONE * 0.001
	)
	var muzzle := observer.wield.observer_muzzle(observer.wield.public_item)
	var shots: Array[Vector3] = []
	_other.player_world.combat.presented.connect(
		func(_actor_node, event, point):
			if event == &"fire":
				shots.append(point)
	)
	_tick(LegacyActorInput.wire(&"input_primary"))
	assert_array(shots).contains_exactly([muzzle.global_position])
	_equip(lamp)
	assert_bool(barrel.is_visible_in_tree()).is_false()
	assert_object(observer.wield.observer_muzzle(rifle.inventory_item.resource_path)).is_null()
	var light := observer.wield._view.light
	assert_object(light.get_parent()).is_same(observer.actor.head)
	var lens := hand.find_child("CSGCylinder3D3", true, false) as CSGShape3D
	assert_bool(lens.is_visible_in_tree()).is_true()
	assert_bool(lens.use_collision).is_false()
	_tick(LegacyActorInput.wire(&"input_primary"), 5)
	assert_bool(light.is_visible_in_tree()).is_true()
	_equip(axe)
	assert_bool(light.is_visible_in_tree()).is_false()
	var pick := hand.find_child("toolPickaxe", true, false) as MeshInstance3D
	assert_bool(pick.is_visible_in_tree()).is_true()
	assert_array(hand.find_children("*", "CollisionObject3D", true, false)).is_empty()
	for part in observer.wield._view.model.find_children("*", "", true, false):
		assert_object(part.get_script()).is_null()
	_equip(axe)
	assert_bool(pick.is_visible_in_tree()).is_false()
	assert_object(observer.wield._view.model).is_null()


func test_remote_prop_at_seat_roll_death_respawn_and_late_join() -> void:
	_open(false, {"respawn_delay": 0.0})
	var id := _owner.local_player_id()
	var observer := _other.player_world.avatar_for(id)
	_equip(_grant("Pistol"))
	assert_object(_server.player_world.avatar_for(id).wield._view.model).is_null()
	var pistol := observer.wield._view.model
	assert_bool(pistol.is_visible_in_tree()).is_true()
	var players := _server.player_world
	var vehicle := players.active_level().get_node("Vehicle") as CogitoVehicle
	assert_bool(players.seats.use(vehicle, _actor.player_interaction_component).ok).is_true()
	await _ticks(14)
	assert_bool(observer.actor.is_sitting).is_true()
	assert_bool(pistol.is_visible_in_tree()).is_false()
	var late := _observer(4).player_world.avatar_for(id)
	var late_pistol := late.wield._view.model
	assert_object(late_pistol.get_parent()).is_same(late.wield.hand)
	assert_bool(late_pistol.is_visible_in_tree()).is_false()
	players.seats.release(_actor)
	await _ticks(14)
	assert_bool(late_pistol.is_visible_in_tree()).is_true()
	var frame := observer.timeline.latest().duplicate()
	frame.roll_phase = 0.3
	observer.apply_pose(frame, 1.0, false)
	assert_bool(pistol.is_visible_in_tree()).is_false()
	frame.erase("roll_phase")
	observer.apply_pose(frame, 1.0, false)
	assert_bool(pistol.is_visible_in_tree()).is_true()
	var life := observer.lifetime
	_actor.decrease_attribute("health", 1000)
	_pump()
	assert_bool(observer.actor.is_dead).is_true()
	assert_bool(pistol.is_visible_in_tree()).is_false()
	assert_object(late.wield._view.model).is_null()
	_owner.player_world.death.request_respawn()
	_pump()
	assert_int(observer.lifetime).is_greater(life)
	assert_bool(observer.wield._view.model.is_visible_in_tree()).is_true()
	assert_bool(late.wield._view.model.is_visible_in_tree()).is_true()


func test_drop_and_wield_from_world_replaces_remote_prop() -> void:
	_open()
	var observer := _other.player_world.avatar_for(_owner.local_player_id())
	var axe := _grant("Pickaxe")
	_equip(axe)
	var original := observer.wield._view.model
	var inventory := _owner.player_world.inventory
	var idx: int = axe.origin_index
	var stack_id := inventory.local.id_of(inventory.local.data.inventory_slots[idx])
	inventory.dispatch(inventory.make_request("drop", [idx, stack_id, 1]))
	_pump()
	assert_bool(original.is_visible_in_tree()).is_false()
	assert_object(observer.wield._view.model).is_null()
	var world := _server.player_world
	var pickup := world.world.entities.live_object("runtime:1").get_node("PickupComponent")
	var result := world.spawner.collect(pickup, _actor.player_interaction_component, true)
	assert_bool(result.ok).is_true()
	_pump()
	var recovered := observer.wield._view.model
	assert_object(recovered.get_parent()).is_same(observer.wield.hand)
	assert_bool(recovered.is_visible_in_tree()).is_true()
	assert_object(recovered).is_not_same(original)
