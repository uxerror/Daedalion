extends "wield_session_suite.gd"

const History := preload("res://addons/cogito/Networking/net_hit_history.gd")
const START := Vector3(80, 20, 20)
const END := START + Vector3.FORWARD * 10
const MID := START + Vector3.FORWARD * 4
const COVER := START + Vector3.FORWARD * 2


func test_static_cover_keeps_old_geometry_until_ring_expiry() -> void:
	_open(false, {"lag_compensation": true})
	var room := _server.player_world
	var history: History = room.world.hit_history
	var wall := StaticBody3D.new()
	wall.name = "HistoryWall"
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	wall.add_child(shape)
	_level_root.add_child(wall)
	wall.global_position = COVER
	room.world.entities.simulation.bind_tree(wall)
	var tick := history.newest + 1
	history.seal(tick, room._avatars)
	history.seal(tick + 1, room._avatars)
	var owner_id := wall.get_shape_owners()[0]
	wall.shape_owner_set_disabled(owner_id, true)
	history.seal(tick + 2, room._avatars)
	wall.shape_owner_set_disabled(owner_id, false)
	wall.shape_owner_set_transform(owner_id, Transform3D(Basis.IDENTITY, Vector3.RIGHT * 8))
	history.seal(tick + 3, room._avatars)
	for offset in 4:
		var hit := history.trace(_actor, START, END, tick + offset, room._avatars, false)
		assert_bool(hit.get("first_blocker") == "HistoryWall").is_equal(offset <= 1)
	wall.free()
	var retired := history.trace(_actor, START, END, tick, room._avatars, false)
	assert_str(retired.first_blocker).is_equal("HistoryWall")
	assert_object(retired.collider).is_null()


func test_geometry_at_accepted_view_tick(rtt: int, _test_parameters := [[16], [150]]) -> void:
	_open(false, {"lag_compensation": true})
	var room := _server.player_world
	var target := room.avatar_for(_other.local_player_id()).actor
	var shooter := room.avatar_for(_owner.local_player_id())
	var box := _level_root.get_node("CarryBox") as RigidBody3D
	var door := _level_root.get_node("Door") as CogitoDoor
	var vehicle := _level_root.get_node("Vehicle") as CogitoVehicle
	var link := {"delay_ms": rtt * 0.5, "jitter_ms": 10, "seed": 523}
	for peer in [1, 2]:
		_network[peer].configure(3 - peer, 1, link)
	await _ticks(40)
	box.freeze = true
	box.set_meta(&"net_carrier", room.peer_for_actor(target))
	for route in ["strafe", "crouch", "stand", "closing", "opening", "raised", "lowered", "seat"]:
		var now := room._tick + 34
		var queue := shooter.source.queue_age
		var link_delay: Vector2 = room.get_parent().shot_delay(shooter.wield.owner_peer)
		var expected := History.view_time(
			now, 60, -1, link_delay.x, queue, link_delay.y, false, now
		)
		# The reported view is a quarter tick off the estimate. At 150 ms the real view is
		# older than the 200 ms cap, so the accepted tick is the clamped one.
		var hint: float = expected.tick + 0.25
		var stamp: float = (
			History.view_time(now, 60, hint, link_delay.x, queue, link_delay.y, false, now).tick
		)
		for tick in range(now - 33, now):
			var offset := tick - stamp
			var x := offset * 0.22
			target.global_position = MID + Vector3.RIGHT * x if route == "strafe" else MID
			target.standing_collision_shape.disabled = (
				route == "crouch" or (route == "stand" and offset > 2)
			)
			target.crouching_collision_shape.disabled = not target.standing_collision_shape.disabled
			door.global_position = COVER + Vector3.RIGHT * 5
			box.global_position = COVER + Vector3.DOWN * 5
			if route in ["closing", "opening"]:
				var closed: bool = (offset <= 2) == (route == "opening")
				door.global_position = COVER if closed else COVER + Vector3.RIGHT * 5
			if route in ["raised", "lowered"]:
				var up: bool = (offset <= 2) == (route == "lowered")
				box.global_position = COVER if up else COVER + Vector3.DOWN * 5
			if route == "seat":
				target.current_seat = vehicle
				vehicle.global_position = MID + Vector3.DOWN * 3 + Vector3.RIGHT * x
				target.global_position = vehicle.global_position + Vector3.UP * 3
			room.world.hit_history.seal(tick, room._avatars)
		room._tick = now
		shooter.view_sent = now - 1
		var cmd := ActorCommand.new()
		cmd.fire_view_tick = hint
		_actor.current_command = cmd
		var poses := [target.global_transform, door.global_transform, box.global_transform]
		var row := {}
		var hit := room.combat.player_trace(_actor, START, END, false, false, row)
		assert_float(row.view_tick).is_equal_approx(stamp, 0.00001)
		var expected_target: Node = target
		var expected_z := MID.z + 0.3
		if route == "opening":
			expected_target = door
			expected_z = (
				COVER.z + (_level_root.get_node("Door/Shape").shape as BoxShape3D).size.z / 2
			)
		elif route == "lowered":
			expected_target = box
			var hull := (
				box.find_children("*", "CollisionShape3D", false, false)[0] as CollisionShape3D
			)
			expected_z = COVER.z + (hull.shape as BoxShape3D).size.z / 2
		elif route == "crouch":
			expected_target = null
		assert_object(hit.get("collider")).is_same(expected_target)
		var error := absf(hit.position.z - expected_z) if hit.has("position") else 0.0
		assert_float(error).is_less(0.001)
		(
			assert_array([target.global_transform, door.global_transform, box.global_transform])
			. is_equal(poses)
		)
		print("NS8 GEOMETRY ", rtt, " ", route, " error_m=", error, " ", JSON.stringify(row))
	target.current_seat = null


func test_retired_life_missing_cover_melee_and_binding() -> void:
	_open(false, {"lag_compensation": true, "respawn_delay": 0.0})
	var room := _server.player_world
	var target := room.avatar_for(_other.local_player_id())
	target.actor.global_position = MID
	var history := room.world.hit_history
	history.seal(60, room._avatars)
	history.seal(61, room._avatars)
	var line := START + Vector3.RIGHT * 0.35
	var miss := history.trace(_actor, line, line + Vector3.FORWARD * 5, 60.5, room._avatars, false)
	assert_str(miss.outcome).is_equal("miss")
	var swept := history.trace(_actor, line, line + Vector3.FORWARD * 5, 60.5, room._avatars, true)
	assert_object(swept.get("collider")).is_same(target.actor)
	target.actor.player_attributes.health.subtract(9999)
	assert_str(room.death.try_respawn(_other.local_player_id(), target.lifetime)).is_empty()
	var retired := history.trace(_actor, START, END, 60.5, room._avatars, false)
	assert_str(retired.outcome).is_equal("retired")
	assert_object(retired.collider).is_null()
	var blocker := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	blocker.add_child(shape)
	blocker.position = START
	_level_root.add_child(blocker)
	await _ticks(2)
	var blocked := history.trace(_actor, START, END, 60.5, room._avatars, false)
	assert_str(blocked.outcome).is_equal("cover")
	assert_float(blocked.distance).is_zero()
	history.seal(62, room._avatars)
	history.seal(63, room._avatars)
	blocker.free()
	var missing := history.trace(_actor, START, END, 62.5, room._avatars, false)
	assert_str(missing.outcome).is_equal("missing_cover")
	room.unbind_level()
	assert_object(room.world.hit_history).is_null()
	assert_int(history.newest).is_equal(-1)


## Regression: every query used to add and free Jolt bodies in the private space; the
## leaked broad-phase nodes aborted the dedicated server after about 20 Laboratory shots.
func test_repeated_queries_reuse_proxies() -> void:
	_open(false, {"lag_compensation": true})
	var room := _server.player_world
	var target := room.avatar_for(_other.local_player_id())
	target.actor.global_position = MID
	var history := room.world.hit_history
	history.seal(60, room._avatars)
	history.seal(61, room._avatars)
	var first := history.trace(_actor, START, END, 60.5, room._avatars, false)
	var proxies: Dictionary = history._proxies.duplicate(true)
	assert_bool(proxies.is_empty()).is_false()
	for shot in 3000:
		var hit := history.trace(_actor, START, END, 60.5, room._avatars, shot % 2 == 1)
		assert_str(hit.outcome).is_equal("intersection")
	assert_object(first.collider).is_same(target.actor)
	assert_int(history._proxies.size()).is_equal(proxies.size())
	for hull: Variant in proxies:
		assert_bool(history._proxies[hull].rid == proxies[hull].rid).is_true()


func test_policy_and_duplicate_at_commit(
	friendly: bool, _test_parameters := [[true], [false]]
) -> void:
	_open(false, {"lag_compensation": true, "friendly_fire": friendly})
	var room := _server.player_world
	var target := room.avatar_for(_other.local_player_id()).actor
	var shooter := room.avatar_for(_owner.local_player_id())
	var rifle := _grant("LaserRifle")
	_equip(rifle)
	await _ticks(2)
	var aim := _actor.get_aim_transform()
	target.global_position = aim.origin - aim.basis.z * 1.4
	var stamp := room._tick + 1
	for tick in range(stamp, stamp + 12):
		room.world.hit_history.seal(tick, room._avatars)
	room._tick = stamp + 12
	shooter.view_sent = room._tick - 1
	target.global_position += Vector3.RIGHT * 3
	var initial: float = target.player_attributes.health.value_current
	var ammo: float = rifle.inventory_item.charge_current
	var records: Array[Dictionary] = []
	room.combat.shot_resolved.connect(records.append)
	_tick(LegacyActorInput.wire(&"input_primary"))
	shooter.wield.tick(1.0)
	assert_int(records.size()).is_equal(1)
	assert_str(records[0].outcome).is_equal("damaged" if friendly else "protected")
	assert_float(target.player_attributes.health.value_current).is_equal(initial - int(friendly))
	assert_float(rifle.inventory_item.charge_current).is_equal(ammo - 1)


func test_history_footprint_and_lifetime_boundaries() -> void:
	_open(false, {"lag_compensation": true})
	var room := _server.player_world
	var registry := room.world.entities.simulation
	var memory := OS.get_static_memory_usage()
	var history := History.new(_level_root)
	registry.bind_hit_history(history)
	var target := room.avatar_for(_other.local_player_id())
	target.actor.position = MID
	for tick in 32:
		history.seal(tick, room._avatars)
	print("NS8 arena 32 frames bytes=", OS.get_static_memory_usage() - memory)
	var previous := target.actor.global_transform
	room.mark_teleport(_other.local_player_id())
	target.actor.position = MID + Vector3.RIGHT * 4
	history.seal(32, room._avatars)
	var between := START + Vector3.RIGHT * 2
	var no_bridge := history.trace(
		_actor, between, between + Vector3.FORWARD * 10, 31.5, room._avatars, false
	)
	assert_str(no_bridge.outcome).is_equal("miss")
	var expired := history.trace(_actor, START, END, 19.5, room._avatars, false)
	assert_str(expired.outcome).is_equal("missing_frame")
	var foreign_actor := _owner.local_player()
	var foreign_shot := history.trace(foreign_actor, START, END, 31.5, room._avatars, false)
	assert_str(foreign_shot.outcome).is_equal("wrong_room")
	var box := _level_root.get_node("CarryBox") as RigidBody3D
	box.global_position = COVER
	history.seal(33, room._avatars)
	box.get_parent().remove_child(box)
	var removed := history.trace(_actor, START, END, 33, room._avatars, false)
	assert_str(removed.first_blocker).is_equal("CarryBox")
	assert_object(removed.collider).is_null()
	_level_root.add_child(box)
	registry.bind_tree(box)
	box.global_position = COVER + Vector3.RIGHT * 5
	history.seal(34, room._avatars)
	var current := history.trace(_actor, START, END, 34, room._avatars, false)
	assert_str(current.outcome).is_equal("miss")
	var shape := box.find_children("*", "CollisionShape3D", false, false)[0] as CollisionShape3D
	var original := shape.shape
	shape.shape = original.duplicate()
	box.global_position = COVER
	history.seal(35, room._avatars)
	var midway := START + Vector3.RIGHT * 2.5
	var replaced := history.trace(
		_actor, midway, midway + Vector3.FORWARD * 10, 34.5, room._avatars, false
	)
	assert_str(replaced.outcome).is_equal("miss")
	var wide := shape.shape as BoxShape3D
	wide.size.x = 8.0
	history.seal(36, room._avatars)
	var frozen := history.trace(
		_actor, midway, midway + Vector3.FORWARD * 10, 35, room._avatars, false
	)
	assert_str(frozen.outcome).is_equal("miss")
	var widened := history.trace(
		_actor, midway, midway + Vector3.FORWARD * 10, 36, room._avatars, false
	)
	assert_str(widened.first_blocker).is_equal("CarryBox")
	shape.shape = original
	var owner_node := shape.get_parent()
	owner_node.remove_child(shape)
	history.seal(37, room._avatars)
	owner_node.add_child(shape)
	target.actor.global_transform = previous
	history.close()
