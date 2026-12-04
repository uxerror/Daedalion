extends Node
## Measures one steady window after every owner has installed the demo room and its baseline.

const Travel := preload("process_travel.gd")
const Schedule := preload("packet_schedule.gd")

const PropRoute := preload("res://tests/player/prop_route.gd")

const GripRoute := preload("res://tests/player/grip_route.gd")
const Samples := preload("measure_samples.gd")
const Grid := preload("res://addons/cogito/Networking/net_grid.gd")
const Census := preload("res://tools/census/composition.gd")

var args: Dictionary
var _actor: CogitoPlayerAdvanced
var _control := OS.get_environment("COGITO_TEST_CONTROL")
var _ready_roles := false
var _running := false
var _start := 0
var _tick_start := 0
var _previous_start := 0
var _worst_interval := 0
var _ticks := PackedInt64Array()
var _replay := PackedInt64Array()
var _corrections := PackedInt64Array()
var _depths := PackedInt32Array()
var _steps := PackedInt64Array()
var _errors := PackedFloat64Array()
var _ack_errors := PackedFloat64Array()
var _last_point: Vector3
var _walked := 0.0
var _bytes := Vector2i.ZERO
var _checkpoint_sizes := {}
var _driver := Route.new()
var _predicted_ticks := 0
var _engine_peak_us := 0
var _lift_origin := 0.0
var _lift_travel := 0.0
var _room: Node
var _starts: Array[Vector3] = []
var _staged := {}
var _events: Array[Dictionary] = []
var _authority_contacts := {}
var _first_sequence := 0
var _prop_driver := PropRoute.new()
var _target_name := ""
var _previous_eye := Vector3.ZERO
var _camera_step := 0.0
var _start_point := Vector3.ZERO
var _rise := 0.0
var _pressed := false
var _prop_start := Vector3.ZERO
var _samples := Samples.new()
var _flick_trace := []
var _pickup_posts: Array[Array] = []
var _release_trace := []
var _flick_peer := 0
var _grip_driver := GripRoute.new()
var _shots := []
var _rewinds: Array[Dictionary] = []
var _shield := preload("shield_oracle.gd").new()
var _hit := "miss"
var _prop_rise := 0.0
var _throws := 0
var _wall_ticks := 0
var _withheld_ticks := PackedInt64Array()
var _withholding := false
var _carry_clock := ""
var _carry_frame := 0
var _carry_frame_due := false
var _carry_stall_ms := 0
var _load := preload("qualification_load.gd").new()
var _live_us := PackedInt64Array()
var _forced_us := PackedInt64Array()
var _forced_depth := PackedInt32Array()
var _memory_start := 0
var _nonempty_cpu := PackedInt64Array()


class Route:
	extends ActorCommandSource

	var ticks := 0
	var wait_ticks := 0
	var anchor := Vector3.ZERO
	var bounded := true
	var firing := false

	func sample(node: Node, seq: int) -> ActorCommand:
		var actor := node as CogitoPlayer
		var cmd := super.sample(actor, seq)
		var t := ticks - wait_ticks
		ticks += 1
		if t < 0:
			cmd.yaw = PI / 2
			return cmd
		var phase := t % 120
		cmd.yaw = PI / 2 * (floori(t / 120.0) % 4) + minf(phase / 30.0, 1.0) * PI / 2
		cmd.move = Vector2.UP
		if bounded:
			# Steer back to authored floor instead of integrating turn error indefinitely.
			# The rider leaves the lift along its open side and returns to the landing.
			var side := 1 if int(t / 60.0) % 2 == 0 else -1
			var target := anchor + Vector3(0, 0, 1.8 * side)
			if wait_ticks:
				target = anchor + Vector3(-1.5, 0, -1.0 if side > 0 else 1.0)
			var offset := target - actor.global_position
			cmd.yaw = atan2(-offset.x, -offset.z)
			if Vector2(offset.x, offset.z).length() < 0.25:
				cmd.move = Vector2.ZERO
		cmd.toggle_crouch = false
		if phase < 40:
			cmd.held = 1 << LegacyActorInput.wire(&"movement_sprint")
		elif phase >= 80:
			cmd.held = 1 << LegacyActorInput.wire(&"movement_crouch")
		if firing:
			cmd.move = Vector2.ZERO
			cmd.held = 1 << LegacyActorInput.wire(&"input_secondary")
			if phase in [10, 28, 46]:
				cmd.add_edge(LegacyActorInput.wire(&"input_primary"))
			if phase == 70:
				cmd.add_edge(LegacyActorInput.wire(&"equipment_reload"))
		if phase == 40:
			cmd.held |= 1 << LegacyActorInput.wire(&"movement_jump")
			cmd.add_edge(LegacyActorInput.wire(&"movement_jump"))
		return cmd


func _ready() -> void:
	_carry_clock = args.get("--carry-clock", "")
	if _carry_clock:
		Engine.max_physics_steps_per_frame = 1
	_prop_driver.route = args.get("--measure-route", "")
	_load.route = _prop_driver.route
	var stall_owner := OS.get_environment("COGITO_TEST_CARRY_STALL_OWNER") == "1"
	if _prop_driver.route == "carry" and CogitoNet.is_server() != stall_owner:
		_carry_stall_ms = OS.get_environment("COGITO_TEST_CARRY_STALL_MS").to_int()
	process_physics_priority = 2147483647
	process_priority = 2147483647
	if (
		_prop_driver.route in GripRoute.RELEASE_ROUTES
		or _prop_driver.route in GripRoute.PICKUPS
		or _prop_driver.route in ["shield", "flick", "flick_gui"]
	):
		_grip_driver.route = _prop_driver.route
		_grip_driver.body_path = NodePath(
			args.get("--barrel", GripRoute.PICKUPS.get(_prop_driver.route, ^"Crate"))
		)
	if _prop_driver.route in PropRoute.ROUTES:
		_target_name = "Host" if args.get("--topology") == "listen-host" else "P1"
	get_tree().physics_frame.connect(_frame_start)
	if CogitoNet.is_server():
		if args.has("--census-output"):
			seed(140)
		if int(args["--players"]) > 2:
			CogitoNet.player_world.spawn_policy = _admit_at_marker
		if CogitoNet.player_world.travel.start(args["--measure-scene"]) != OK:
			push_error("Cannot load measurement room")
			get_tree().quit(2)


func _frame_start() -> void:
	if _running and CogitoNet.is_server():
		_samples.before_authority(_room)
	_tick_start = Time.get_ticks_usec()


func _physics_process(_delta: float) -> void:
	if not _ready_roles:
		_prepare()
	elif not _running:
		if FileAccess.file_exists(_control.path_join("measure")):
			_carry_frame_due = not _carry_clock.is_empty()
			if not _carry_frame_due or _carry_frame + 1 == Engine.physics_ticks_per_second:
				_begin()
	else:
		_tick()


func _prepare() -> void:
	var travel := CogitoNet.player_world.travel
	_room = travel.levels.get(args["--measure-scene"])
	if not _room:
		return
	var server := CogitoNet.is_server()
	if server and int(args["--players"]) > 2:
		_stage_arrivals()
	var host := int(args.get("--topology", "dedicated") != "dedicated")
	if _room._avatars.size() != int(args["--players"]) + host:
		return
	var peer := multiplayer.multiplayer_peer
	if server:
		if _room.observers().size() != int(args["--players"]):
			return
		for record in CogitoNet.players():
			if record.peer_id != 1 and peer.has_method("configure"):
				_impair(peer, record.peer_id)
			if _target_name and record.display_name == _target_name:
				var player: CogitoPlayerAdvanced = _room.avatar_for(record.player_id).actor
				player.global_position = PropRoute.start(_room.active_level(), _prop_driver.route)
				player.velocity = Vector3.ZERO
				_room.mark_teleport(record.player_id)
				if record.peer_id == 1:
					_actor = player
			_load.room = _room
			_load.stage(record)
			if _prop_driver.route == "fire":
				_stage_fire(record)
			if _grip_driver.route:
				_stage_grip(record)
			if record.display_name == "P1" and _rider_room():
				var actor: CogitoPlayerAdvanced = _room.avatar_for(record.player_id).actor
				var lift: Node3D = _room.active_level().get_node("Platform")
				actor.global_position = lift.to_global(Vector3(0.85, 0.96, -1.15))
				actor.velocity = Vector3.ZERO
				_room.mark_teleport(record.player_id)
	else:
		_actor = CogitoNet.local_player()
		if not _actor or not _room.avatar_for(CogitoNet.local_player_id()).latest_owner_baseline():
			return
		if peer.has_method("configure"):
			_impair(peer, 1)
		if _rider():
			var lift: Node3D = _room.active_level().get_node("Platform")
			if _actor.global_position.distance_to(lift.to_global(Vector3(0.85, 0.96, -1.15))) > 0.5:
				return
	_ready_roles = true
	print("NET MEASURE READY")
	if server and args.has("--census-output"):
		_census.call_deferred()


func _census() -> void:
	var frames := str(args["--census-frames"]).to_int()
	for frame in frames:
		await get_tree().physics_frame
	await get_tree().process_frame
	var report := Census.report(_room.active_level(), frames, _room)
	var error := Census.write(report, args["--census-output"])
	if error == OK:
		print("NET CENSUS READY")
	else:
		push_error("Cannot write dedicated census: %s" % error_string(error))
		get_tree().quit(2)


func _impair(peer: MultiplayerPeer, source: int) -> void:
	var channels := [0, 1, 2] if _grip_driver.route or _prop_driver.route == "fire" else [1]
	for channel: int in channels:
		var options := Schedule.profile(int(args["--rtt"]))
		if _carry_clock:
			options.jitter_ms = 10
			options.physics_clock = true
		peer.configure(source, channel, options)


func _rider() -> bool:
	return _rider_room() and args["--name"] == "P1"


func _rider_room() -> bool:
	return (
		args["--measure-scene"] == Travel.LOBBY
		and _prop_driver.route not in ["sofa", "sofa_support"]
	)


func _stage_fire(record: Dictionary) -> void:
	var avatar = _room.avatar_for(record.player_id)
	avatar.actor.position = Vector3(3, 0.801, 0)
	_room.mark_teleport(record.player_id)
	avatar.feedback.committed.connect(_shot_result)
	for asset in ["LaserRifle", "LaserAmmo"]:
		var slot := InventorySlotPD.new()
		slot.inventory_item = load("res://addons/cogito/InventoryPD/Items/Cogito_%s.tres" % asset)
		Grid.insert(avatar.actor.inventory_data, slot, 2 if asset == "LaserAmmo" else 1, false)
		if asset == "LaserRifle":
			var rifle: InventorySlotPD = (
				avatar.actor.inventory_data.find_slots(slot.inventory_item.name)[0]
			)
			rifle.inventory_item.charge_current = 3
			avatar.wield.equip(rifle)
	_room.inventory.flush_actor(avatar.actor)


func _stage_grip(record: Dictionary) -> void:
	var avatar = _room.avatar_for(record.player_id)
	var actor: CogitoPlayerAdvanced = avatar.actor
	if record.peer_id == 1 and _grip_driver.route != "shield":
		actor.position = Vector3(6, 0.801, 0)
		_room.mark_teleport(record.player_id)
		return
	if record.display_name == "P1":
		_flick_peer = record.peer_id
	_grip_driver.configure_throw(actor)
	var shooter: bool = record.display_name == "P2"
	if args.has("--barrel"):
		_grip_driver.place_for_barrel(actor, _room.active_level())
	elif _grip_driver.route == "pickup_bar":
		actor.position = Vector3(0, 0.801, 6)
	else:
		actor.position = Vector3(0, 0.801, -4.35 if shooter else 0.0)
	actor.velocity = Vector3.ZERO
	actor.player_attributes.strength.value_current = 6
	_room.mark_teleport(record.player_id)
	if shooter:
		avatar.feedback.committed.connect(_shot_result)
		for item: String in ["LaserRifle", "LaserAmmo"]:
			var slot := InventorySlotPD.new()
			slot.inventory_item = load(
				"res://addons/cogito/InventoryPD/Items/Cogito_%s.tres" % item
			)
			Grid.insert(actor.inventory_data, slot, 1, false)
			if item == "LaserRifle":
				avatar.wield.equip(actor.inventory_data.find_slots(slot.inventory_item.name)[0])
		_room.inventory.flush_actor(actor)
	else:
		var crate: Node = _room.active_level().get_node(_grip_driver.body_path)
		crate.damage_received.connect(_crate_damage)
		crate.get_node("CarryableComponent").thrown.connect(func(_impulse): _throws += 1)
		actor.elemental_damage_received.connect(func(_amount, _kind, _source): _hit = "holder")


func _crate_damage(
	_amount: float, source: Node, _dir := Vector3.ZERO, _pos := Vector3.ZERO
) -> void:
	if source is CogitoPlayer:
		_hit = "crate"


## Admit at the authored safe marker. Assign separate floor positions on the next physics tick.
func _admit_at_marker(_level: Node, _id: String, marker: Transform3D) -> Transform3D:
	return marker


func _stage_arrivals() -> void:
	for id: String in _room._avatars:
		if _staged.has(id):
			continue
		var actor: CogitoPlayerAdvanced = _room.avatar_for(id).actor
		actor.global_position = _route_start(actor)
		_starts.append(actor.global_position)
		_staged[id] = true
		actor.velocity = Vector3.ZERO
		_room.mark_teleport(id)


func _route_start(actor: CogitoPlayerAdvanced) -> Vector3:
	var level: Node3D = _room.active_level()
	var marker: Transform3D = level.get_meta(&"network_start")
	var origin := level.to_global(marker.origin)
	var space := actor.get_world_3d().direct_space_state
	var shape := PhysicsShapeQueryParameters3D.new()
	shape.shape = actor.standing_collision_shape.shape
	shape.collision_mask = actor.collision_mask
	for ring in 5:
		for z in range(-ring, ring + 1):
			for x in range(-ring, ring + 1):
				if maxi(absi(x), absi(z)) != ring:
					continue
				var point := origin + Vector3(2 * x, 0, 2 * z)
				var ray := PhysicsRayQueryParameters3D.create(
					point + Vector3.UP * 0.7, point + Vector3.DOWN * 2, actor.collision_mask
				)
				var hit := space.intersect_ray(ray)
				if hit.is_empty() or not hit.collider is StaticBody3D or hit.normal.y < 0.95:
					continue
				point = hit.position + Vector3.UP * (actor.standing_height / 2 + 0.05)
				shape.transform = Transform3D(actor.global_basis, point)
				shape.transform *= actor.standing_collision_shape.transform
				if space.intersect_shape(shape, 1).is_empty() and not point in _starts:
					return point
	push_error("No clear static floor for measurement route")
	get_tree().quit(2)
	return actor.global_position


func _traffic() -> Vector2i:
	var peer := multiplayer.multiplayer_peer
	return (
		Vector2i(peer.sent_bytes, peer.received_bytes)
		if peer.has_method("configure")
		else Vector2i.ZERO
	)


func _begin() -> void:
	var peer := multiplayer.multiplayer_peer
	if peer.has_method("configure") and peer.schedule:
		peer.schedule.reset_stats()
	if CogitoNet.is_server():
		_room.combat.shot_resolved.connect(_on_rewind)
		if _load.route == "drive":
			var actor: CogitoPlayerAdvanced = _room._avatars.values()[0].actor
			var seat: CogitoVehicle = _room.active_level().get_node("Vehicle")
			var grant: Dictionary = _room.seats.use(seat, actor.player_interaction_component)
			if not grant.ok:
				push_error("Drive qualification grant failed: %s" % grant)
	_running = true
	_load.room = _room
	_memory_start = OS.get_static_memory_usage()
	_start = Time.get_ticks_usec()
	_bytes = _traffic()
	if _target_name:
		var target := PropRoute.target(_room.active_level(), _prop_driver.route)
		_prop_start = target.global_position
		if CogitoNet.is_server() and _prop_driver.route.begins_with("barrel"):
			for component: CogitoCarryableComponent in target.find_children(
				"*", "CogitoCarryableComponent", true, false
			):
				component.thrown.connect(func(_impulse): _throws += 1)
	if not _actor:
		return
	if _rider():
		var lift: Node3D = _room.active_level().get_node("Platform")
		_lift_origin = lift.position.y
		_driver.wait_ticks = 90
		_room.interactions.submit(lift.get_node("GenericSwitch/BasicInteraction"), &"interact")
	_start_point = _actor.global_position
	_previous_eye = _actor.camera.global_position
	_last_point = _actor.global_position
	_driver.firing = _prop_driver.route == "fire"
	_driver.anchor = _actor.global_position
	_driver.bounded = args.get("--measure-route", "steady") == "steady"
	_first_sequence = _actor.last_consumed_sequence + 1
	if _grip_driver.route:
		_grip_driver.configure_throw(_actor)
		_grip_driver.room = _room
		_grip_driver.shooter = args["--name"] == "P2"
		if _grip_driver.shooter:
			for record in CogitoNet.players():
				if record.display_name == "P1":
					_grip_driver.target = _room.avatar_for(record.player_id).actor
		_actor.input_source = _grip_driver
	elif _load.route in ["dense", "drive", "grip", "contested", "push", "sofa_support", "platform"]:
		_actor.input_source = _load
	elif _target_name:
		if args["--name"] == _target_name:
			_actor.input_source = _prop_driver
	else:
		_actor.input_source = _driver
	var prediction := _actor.owner_prediction
	if prediction:
		prediction.measurement_event.connect(_record_event)
		prediction.measure_replay = true
		if _grip_driver.route == "flick":
			prediction.force_measurement = _replay_flick
		elif _grip_driver.route in GripRoute.PICKUPS:
			prediction.force_measurement = _sample_pickup_post
		elif args.get("--qualify") == "forced":
			prediction.force_measurement = _force_sample


## Read the uncorrected contact history before the predictor retires or rewrites it.
func _sample_pickup_post(block: OwnerCheckpointSnapshot) -> bool:
	var contacts := _actor.owner_prediction.solver.room.contact_set
	var posts: Dictionary = contacts._posts.get(block.ack, {})
	for key: Vector2i in block.records:
		if key.y != contacts.Grip.WIRE:
			continue
		var body_key := Vector2i(key.x, contacts.WIRE)
		if posts.has(body_key):
			var post: PackedByteArray = posts[body_key].payload
			var sealed: PackedByteArray = block.records[body_key].payload
			_pickup_posts.append(
				[
					block.ack - _grip_driver.first_sequence,
					Array(post.slice(0, 12).to_float32_array()),
					Array(sealed.slice(0, 12).to_float32_array())
				]
			)
	return false


func _replay_flick(block: OwnerCheckpointSnapshot) -> bool:
	var tick := block.ack - _grip_driver.first_sequence
	if tick < 60 or tick >= 396 or tick % 5 != 0:
		return false
	for key: Vector2i in block.records:
		if key.y == preload("res://addons/cogito/Networking/net_contact_grip.gd").WIRE:
			return true
	return false


func _force_sample(block: OwnerCheckpointSnapshot) -> bool:
	if _ticks.size() < 60 or _forced_us.size() >= 200:
		return false
	return _load.representative(_actor, block)


func _collider(id: int) -> String:
	var node := instance_from_id(id) if id else null
	if is_instance_valid(node) and node is CollisionObject3D:
		return (
			"%s (%s, layer %d)"
			% [_room.active_level().get_path_to(node), node.get_class(), node.collision_layer]
		)
	return ""


func _record_event(kind: String, detail: String, seq: int, collider_id: int) -> void:
	var prediction := _actor.owner_prediction
	var t := seq - _first_sequence - _driver.wait_ticks
	var phase := posmod(t, 120)
	var action := "sprint"
	if _grip_driver.route:
		action = _grip_driver.actions[t] if t >= 0 and t < _grip_driver.actions.size() else "idle"
	elif _target_name:
		action = _prop_driver.action_at(t)
	elif t < 0:
		action = "ride"
	elif phase == 40:
		action = "jump"
	elif phase >= 80:
		action = "crouch"
	elif phase > 40:
		action = "walk"
	(
		_events
		. append(
			{
				"kind": kind,
				"reason": detail,
				"seq": seq,
				"route_tick": t,
				"action": action,
				"tick": prediction.baseline.tick if prediction.baseline else -1,
				"position": str(_actor.global_position),
				"collider": _collider(collider_id),
				"active": prediction.active,
			}
		)
	)


func _on_rewind(row: Dictionary) -> void:
	if row.reason in ["server_time", "initial"]:
		return
	if _grip_driver.route == "shield":
		row.reference = _shield.first(_room, row.view_tick)
	_rewinds.append(row)


func _record_authority() -> void:
	if _grip_driver.route == "shield":
		_shield.record(_room)
	for record in CogitoNet.players():
		var avatar = _room.avatar_for(record.player_id)
		var kernel = avatar.actor.authority_movement
		if not kernel or not kernel.room or avatar.checkpoint_eligible:
			continue
		var contacts: Array = _authority_contacts.get_or_add(record.display_name, [])
		var body := _collider(kernel.room.boundary_collider_id)
		var tick: int = _room._tick
		if contacts and contacts.back().end == tick - 1 and contacts.back().collider == body:
			contacts.back().end = tick
		else:
			contacts.append({"start": tick, "end": tick, "collider": body})


func _process(_delta: float) -> void:
	if _carry_stall_ms > 0 and _ticks.size() >= 84:
		OS.delay_msec(_carry_stall_ms)
		_carry_stall_ms = 0
	if _running and _actor:
		if not CogitoNet.is_server():
			_samples.frame(_room, _actor, _grip_driver.route != "" and not _grip_driver.shooter)
			if _grip_driver.route in GripRoute.RELEASE_ROUTES:
				_record_release(false)
			if (
				_grip_driver.route in ["flick", "flick_gui"]
				or _grip_driver.route in GripRoute.PICKUPS
			):
				_record_flick(false)
				_grip_driver.replay_gui_frame(_actor)
			if _grip_driver.route == "carry" and _actor.owner_prediction:
				_withhold_turn(_grip_driver.ticks - 1)
		var eye := _actor.camera.global_position
		_camera_step = maxf(_camera_step, eye.distance_to(_previous_eye))
		_previous_eye = eye
	if _carry_frame_due:
		_carry_frame_due = false
		_finish_carry_frame()


## Complete presentation and the ordinary transport poll before releasing the next tick.
func _finish_carry_frame() -> void:
	_carry_frame += 1
	print("NET CARRY FRAME ", _carry_frame)
	var path := _carry_clock.path_join("%s-%d" % [args["--name"], _carry_frame])
	var deadline := Time.get_ticks_msec() + 10000
	while not FileAccess.file_exists(path):
		if Time.get_ticks_msec() >= deadline:
			push_error("Missing carry frame %d" % _carry_frame)
			get_tree().quit(2)
			return
		OS.delay_usec(500)
	if _ticks.size() == int(args["--seconds"]) * Engine.physics_ticks_per_second:
		_finish()


func _withhold_turn(tick: int) -> void:
	var pause := tick >= 52 and tick < 79
	if pause != _withholding:
		_withholding = pause
		var peer := multiplayer.multiplayer_peer
		var path := _control.path_join("withhold-downstream")
		if peer.has_method("configure"):
			if pause:
				peer.configure(1, 1, {"loss": 1.0})
			else:
				_impair(peer, 1)
		elif pause:
			FileAccess.open(path, FileAccess.WRITE).close()
		else:
			DirAccess.remove_absolute(path)
	if pause and tick >= 68:
		var id: String = _room.world.entities.id_for(
			_room.active_level().get_node(_grip_driver.body_path)
		)
		_withheld_ticks.append(_room.bodies._timelines[id].tick)


func _tick() -> void:
	_ticks.append(Time.get_ticks_usec() - _tick_start)
	var physics_us := roundi(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1e6)
	_engine_peak_us = maxi(physics_us, _engine_peak_us)
	if _previous_start:
		_worst_interval = maxi(_worst_interval, _tick_start - _previous_start)
	_previous_start = _tick_start
	if CogitoNet.is_server():
		_load.authority_tick(_ticks.size())
		if _prop_driver.route == "fire" and not args.has("--qualify") and _ticks.size() % 60 == 28:
			_room._avatars.values()[0].actor.position.x += 0.30
		_samples.authority(_room, _grip_driver.route != "")
		_record_grip_outcome()
		if _grip_driver.route in GripRoute.RELEASE_ROUTES:
			_record_release(true)
		if _grip_driver.route in ["flick", "flick_gui"] or _grip_driver.route in GripRoute.PICKUPS:
			_record_flick(true)
	if _target_name and _prop_driver.route.begins_with("barrel"):
		var prop := PropRoute.target(_room.active_level(), _prop_driver.route)
		_prop_rise = maxf(_prop_rise, prop.global_position.y - _prop_start.y)
	if _target_name and _prop_driver.route != "sofa":
		var plate := _room.active_level().get_node("Cogito_Pressureplate") as CogitoPressureplate
		_pressed = _pressed or plate.is_activated
	if _actor:
		var point := _actor.global_position
		_rise = maxf(_rise, point.y - _start_point.y)
		_walked += Vector2(point.x - _last_point.x, point.z - _last_point.z).length()
		_last_point = point
		var prediction := _actor.owner_prediction
		var sampled: bool = (
			prediction != null and prediction.measurement_frame == Engine.get_physics_frames()
		)
		_replay.append(prediction.correction_usec if sampled else 0)
		if sampled and prediction.live_usec > 0:
			_live_us.append(prediction.live_usec)
		_predicted_ticks += int(prediction != null and prediction.active)
		if sampled and prediction.compared_post:
			_ack_errors.append(prediction.last_position_error * 100)
		if sampled and prediction.replay_steps >= 0:
			_corrections.append(prediction.replay_usec)
			if prediction.replay_steps > 0:
				if prediction.measured_forced:
					_forced_us.append(prediction.correction_usec)
					_forced_depth.append(prediction.replay_steps)
				else:
					_nonempty_cpu.append(prediction.correction_usec)
			_steps.append_array(prediction.replay_step_times)
			_depths.append(prediction.replay_steps)
			_errors.append(prediction.last_position_error * 100)
		var block: OwnerCheckpointSnapshot = (
			_room.avatar_for(CogitoNet.local_player_id()).latest_owner_baseline()
		)
		if block and prediction and _load.representative(_actor, block):
			_load.active_ticks += 1
		if block:
			var size := block.wire_size
			_checkpoint_sizes[size] = true
		if _rider() and _driver.ticks < _driver.wait_ticks:
			var lift: Node3D = _room.active_level().get_node("Platform")
			if absf(_actor.global_position.y - lift.global_position.y - 0.9) < 0.2:
				_lift_travel = maxf(_lift_travel, absf(lift.position.y - _lift_origin))
	else:
		_record_authority()
	if _actor:
		_grip_driver.flick_mouse(_actor)
	if _carry_clock:
		_carry_frame_due = true
	elif Time.get_ticks_usec() - _start >= int(args["--seconds"]) * 1000000:
		_finish()


func _record_release(authority: bool) -> void:
	var body := _room.active_level().get_node(_grip_driver.body_path) as RigidBody3D
	var actor := _actor
	var pose := body.global_transform
	var token: int
	var resting := body.sleeping
	var plain := false
	if authority:
		var record := CogitoNet.player_for_peer(_flick_peer)
		actor = _room.avatar_for(record.player_id).actor
		token = _room.carry._grants.get(_flick_peer, {}).get("token", 0)
	else:
		var id: String = _room.world.entities.id_for(body)
		pose = _room.bodies.displayed_rigid_pose(id)
		token = _room.carry._local_token
		var stream = _room.bodies
		# These routes carry and release one named prop. A second private pose moves
		# another visible object even if the public trajectory of this one is correct.
		for shown: String in stream._private_poses:
			assert(shown == id, "Unexpected carried body %s (expected %s)" % [shown, id])
		for shown: String in stream._releases:
			assert(shown == id, "Unexpected released body %s (expected %s)" % [shown, id])
		resting = stream._timelines[id].resting
		plain = (
			not stream._private_poses.has(id)
			and not stream._handover.has(id)
			and not stream._releases.has(id)
		)
	var row := Samples.release_sample(actor, pose, token, resting)
	row.append(plain)
	_release_trace.append(row)


func _record_flick(authority: bool) -> void:
	var barrel := _room.active_level().get_node(_grip_driver.body_path) as RigidBody3D
	var component := barrel.get_node("CarryableComponent") as CogitoCarryableComponent
	var actor := _actor
	var pose := barrel.global_transform
	var token: int
	var target: Variant
	if authority:
		var record := CogitoNet.player_for_peer(_flick_peer)
		actor = _room.avatar_for(record.player_id).actor
		token = _room.carry._grants.get(_flick_peer, {}).get("token", 0)
		if token:
			target = component.carry_position
	else:
		token = _room.carry.attachment_token(actor)
		pose = _room.bodies.displayed_rigid_pose(_room.world.entities.id_for(barrel))
		if actor.owner_prediction and actor.owner_prediction.active:
			var grip := actor.owner_prediction.solver.room.contact_set.grip
			if _grip_driver.route in GripRoute.PICKUPS:
				token = int(grip and grip.component == component and not grip.flight)
			if token and grip:
				target = grip.drive_target
	var row := Samples.flick_sample(actor, pose, token, target)
	if (
		not authority
		and (_grip_driver.route == "flick_gui" or _grip_driver.route in GripRoute.PICKUPS)
	):
		row.append(_room.carry._local_token)
	_flick_trace.append(row)


func _record_grip_outcome() -> void:
	if not _grip_driver.route:
		return
	var crate: RigidBody3D = _room.active_level().get_node(_grip_driver.body_path)
	if _grip_driver.route == "carry":
		var wall := _room.active_level().get_node("Wall") as StaticBody3D
		if crate.has_meta(&"net_carrier") and wall in crate.get_colliding_bodies():
			_wall_ticks += 1


func _shot_result(row: Dictionary) -> void:
	var prefix := "wield/%d/" % LegacyActorInput.wire(&"input_primary")
	if row.status == "accepted" and row.id.begins_with(prefix):
		_shots.append({"tick": row.tick, "sequence": row.sequence, "hit": _hit})
		_hit = "miss"


func _link_delay() -> Dictionary:
	var delays := {}
	var peer := multiplayer.multiplayer_peer
	if peer.has_method("configure") and peer.schedule:
		for record in CogitoNet.players():
			if record.peer_id != 1 and CogitoNet.is_server():
				delays[record.display_name] = peer.schedule.mean_delay_ms(
					record.peer_id, 1, MultiplayerPeer.TRANSFER_MODE_UNRELIABLE_ORDERED
				)
		if not CogitoNet.is_server():
			delays["server"] = peer.schedule.mean_delay_ms(
				1, 1, MultiplayerPeer.TRANSFER_MODE_UNRELIABLE
			)
	return delays


func _finish() -> void:
	set_process(false)
	set_physics_process(false)
	var elapsed := (Time.get_ticks_usec() - _start) * 0.000001
	var traffic := _traffic() - _bytes
	var data := {
		"seconds": elapsed,
		"clock": _samples.clock,
		"link_ms": _link_delay(),
		"phases": _grip_driver.phases,
		"first_sequence": _grip_driver.first_sequence,
		"grip": _samples.grip,
		"flick": _flick_trace,
		"pickup_posts": _pickup_posts,
		"release": _release_trace,
		"observations": _samples.observations,
		"membership": _samples.membership,
		"reloads": _samples.reloads,
		"shots": _shots,
		"rewinds": _rewinds,
		"view_shots": _grip_driver.shots,
		"throws": _throws,
		"wall_ticks": _wall_ticks,
		"withheld_ticks": _withheld_ticks,
		"nonempty_us": _nonempty_cpu,
		"live_us": _live_us,
		"forced_us": _forced_us,
		"forced_depth": _forced_depth,
		"load_ticks": _load.active_ticks,
		"attempts": _load.attempts,
		"traffic_bytes": [traffic.x, traffic.y],
		"admission_bytes": [_bytes.x, _bytes.y],
		"memory_bytes":
		[_memory_start, OS.get_static_memory_usage(), OS.get_static_memory_peak_usage()],
		"contacts": _authority_contacts,
		"ticks_us": _ticks,
		"worst_interval_us": _worst_interval,
		"engine_peak_us": _engine_peak_us,
		"entities": _room.world.entities.objects.size() + _room._avatars.size(),
		"sent_Bps": traffic.x / elapsed,
		"received_Bps": traffic.y / elapsed,
		"cpu": OS.get_processor_name(),
		"logical_cpus": OS.get_processor_count(),
		"godot": Engine.get_version_info().string,
	}
	if _actor:
		data.merge(
			{
				"replay_us": _replay,
				"corrections_us": _corrections,
				"depth": _depths,
				"error_cm": _errors,
				"ack_cm": _ack_errors,
				"walked_m": _walked,
				"checkpoint_bytes": _checkpoint_sizes.keys(),
				"hard_resets": 0,
				"resumes": 0,
				"events": _events,
				"causes": {},
				"suspensions": {},
				"rider_travel_m": _lift_travel
			}
		)
		data.camera_max_cm = _camera_step * 100
		data.travel_z = _actor.global_position.z - _start_point.z
		data.rise = _rise
		var prediction := _actor.owner_prediction
		if prediction:
			var contacts := prediction.solver.room.contact_set
			data.contact_set = {
				"overflow": contacts.overflow,
				"missing_seeds": contacts.missing_seeds,
				"proxy_age_max": contacts.proxy_age,
				"history_loss": contacts.history_loss,
				"replayed_ticks": contacts.replays
			}
			data.causes = prediction.restore_samples
			data.resumes = prediction.measured_resumes
			data.hard_resets = prediction.measured_resets
			data.suspensions = prediction.measured_reasons
		data.predictor_installed = prediction != null
		data.predicted_ticks = _predicted_ticks
		data.step_us = _steps
	if _target_name:
		var prop := PropRoute.target(_room.active_level(), _prop_driver.route)
		data.prop_rise = _prop_rise
		data.prop_travel = prop.global_position.distance_to(_prop_start)
		data.pressed = _pressed
	print("NET MEASURE RESULT ", JSON.stringify(data))
