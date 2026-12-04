extends Node
## Drives real demo doors using test-only files. All travel and gameplay use normal endpoints.

const External := preload("process_external.gd")
const Contact := preload("process_contact.gd")
const Scripted := preload("process_scripted.gd")
const DemoPickups := preload("process_demo_pickups.gd")
const LOBBY := "res://addons/cogito/DemoScenes/COGITO_3_Lobby.tscn"
const LAB := "res://addons/cogito/DemoScenes/COGITO_4_Laboratory.tscn"
const TO_LAB := "MAIN_LOBBY/LAB_CONNECTOR/TransitionZone_LAB"
const TO_LOBBY := "CONNECTOR_TO_LOBBY/TransitionZone_LOBBY"

var _control := OS.get_environment("COGITO_TEST_CONTROL")
var _order := 0
var _sample_time := 0
var _baseline_time := 0
var _measurements: Array[float] = []
var _previous_tick := 0
var _max_gap := 0
var _watch_snapshots := false
var _last_snapshot := 0
var _snapshot_gap := 0
var _snapshot_count := 0
var _route: PredictionRoute
var _external: External
var _volume_driver: VolumeDriver
var _probe_lift: CogitoDoor
var _probe_last := 0.0
var _probe_tick := 0
var _probe_direction := 0
var _lift_probe := {}
var _soak: RefCounted


## Hold action-result delivery across both paths while the rest of the session keeps polling.
class HeldFeedback:
	extends "res://addons/cogito/Networking/net_feedback.gd"

	func receive(_rows: Array) -> void:
		pass


class VolumeDriver:
	extends ActorCommandSource
	var phase: String
	var lift_jump_ticks := 0

	func sample(node: Node, seq: int) -> ActorCommand:
		var cmd := super.sample(node, seq)
		cmd.yaw = PI / 2
		cmd.pitch = 0
		cmd.neck_yaw = 0
		cmd.toggle_crouch = phase == "drop"
		if phase == "lift_jump":
			lift_jump_ticks += 1
			cmd.held = 1 << LegacyActorInput.wire(&"movement_jump")
			if lift_jump_ticks == 1:
				cmd.add_edge(LegacyActorInput.wire(&"movement_jump"))
			if lift_jump_ticks >= 6:
				phase = "lift_exit"
		elif phase == "soak_carry":
			cmd.yaw += sin(seq * 0.035) * 0.2
		elif phase == "soak_fire":
			cmd.held = (
				(1 << LegacyActorInput.wire(&"input_primary"))
				| (1 << LegacyActorInput.wire(&"input_secondary"))
			)
		elif phase == "bank":
			cmd.yaw = 0
			cmd.move = Vector2.UP
			cmd.held = 1 << LegacyActorInput.wire(&"movement_jump")
		elif phase == "walk_panel":
			cmd.yaw = 0
			cmd.move = Vector2.UP
		elif phase == "lift_exit":
			cmd.move = Vector2.UP
		elif phase == "ledge":
			cmd.move = Vector2.UP
			cmd.held = 1 << LegacyActorInput.wire(&"movement_jump")
		elif phase == "climb":
			cmd.move = Vector2.UP
		elif phase == "dive":
			cmd.held = 1 << LegacyActorInput.wire(&"movement_crouch")
		elif phase == "rise":
			cmd.held = 1 << LegacyActorInput.wire(&"movement_jump")
		return cmd


class PredictionRoute:
	extends ActorCommandSource

	const MODE := CogitoPlayerAdvanced.MovingState
	var ticks := 0
	var start_y: float
	var rise := 0.0
	var returned := false
	var sliding := false
	var slide_jump := false
	var requested_slide := false

	func sample(node: Node, seq: int) -> ActorCommand:
		var actor := node as CogitoPlayer
		var cmd := super.sample(actor, seq)
		var player := actor as CogitoPlayerAdvanced
		var mode := player.current_moving_state
		if ticks == 0:
			start_y = actor.position.y
		if rise < 0.55:
			rise = maxf(rise, actor.position.y - start_y)
			cmd.move = Vector2.UP
		elif not returned:
			cmd.move = Vector2.DOWN
			returned = actor.position.z > 0 and absf(actor.position.y - start_y) < 0.03
		elif not slide_jump:
			cmd.move = Vector2.DOWN
			cmd.held = 1 << LegacyActorInput.wire(&"movement_sprint")
			requested_slide = requested_slide or mode == MODE.SPRINTING
			if requested_slide:
				cmd.held |= 1 << LegacyActorInput.wire(&"movement_crouch")
			if mode == MODE.SLIDING and not sliding:
				sliding = true
				cmd.add_edge(LegacyActorInput.wire(&"movement_jump"))
			if sliding:
				cmd.held |= 1 << LegacyActorInput.wire(&"movement_jump")
				slide_jump = mode == MODE.JUMPING
		cmd.toggle_crouch = false
		cmd.yaw = 0
		cmd.pitch = 0
		ticks += 1
		return cmd


func _ready() -> void:
	if "ns9-soak" in OS.get_cmdline_user_args():
		_soak = preload("soak_probe.gd").new()
	process_priority = 100
	if CogitoNet.is_server():
		var lane := Scripted.LANE if "ns3" in OS.get_cmdline_user_args() else LOBBY
		if "ns4a" in OS.get_cmdline_user_args():
			lane = Contact.LANE
		if "ns4b" in OS.get_cmdline_user_args():
			lane = External.LANE
		var err: Error = CogitoNet.player_world.travel.start(CogitoNet.starting_level(lane))
		if err != OK:
			push_error("Cannot start travel fixture")
			get_tree().quit(2)


func _physics_process(_delta: float) -> void:
	if not CogitoNet.is_online():
		return
	var travel: Node = CogitoNet.player_world.travel
	if _watch_snapshots:
		var endpoint: Node = travel.endpoint_for(CogitoNet.local_player_id())
		var arrival: int = endpoint.avatar_for(CogitoNet.local_player_id()).timeline.arrival_usec
		if arrival > _last_snapshot:
			if _last_snapshot:
				_snapshot_gap = maxi(_snapshot_gap, arrival - _last_snapshot)
			_snapshot_count += 1
			_last_snapshot = arrival
	if _previous_tick:
		var tick := Time.get_ticks_usec()
		_max_gap = maxi(_max_gap, tick - _previous_tick)
		_previous_tick = tick
	var path := _control.path_join("order-%d" % (_order + 1))
	if FileAccess.file_exists(path):
		_order += 1
		var cmd: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		_apply(cmd, travel)
	if _external:
		_external.observe()
	var now := Time.get_ticks_msec()
	if _baseline_time and now >= _baseline_time:
		_measurements.append(1000.0 * Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS))
		_baseline_time = now + 1050 if _measurements.size() < 5 else 0
		if not _baseline_time:
			var report := {"physics_ms": _measurements, "cross_gap_ms": _max_gap / 1000.0}
			print("NET TICK ", JSON.stringify(report))
	if now >= _sample_time:
		_sample_time = now + 100
		_sample(travel)


func _apply(cmd: Dictionary, travel: Node) -> void:
	if cmd.op == "soak_audit":
		print("NET SOAK PROFILES ", JSON.stringify(_soak.profile_census(travel)))
	elif cmd.op == "soak_desync":
		_soak.inject_desync = true
	elif cmd.op == "external_measure":
		if not _external:
			_external = External.new()
		_external.start(CogitoNet.local_player())
	elif cmd.op == "external":
		External.stage(
			travel.levels[External.LANE], cmd.action, External.target_id(cmd.get("who", "Ada"))
		)
	elif cmd.op == "impair":
		var peer := multiplayer.multiplayer_peer
		if peer.has_method("configure"):
			var sender: int = CogitoNet.players()[0].peer_id if CogitoNet.is_server() else 1
			for channel in [0, 1, 2, 3]:
				peer.configure(sender, channel, preload("packet_schedule.gd").profile(int(cmd.rtt)))
	elif cmd.op == "contact":
		Contact.stage(travel.levels[Contact.LANE], cmd.action, CogitoNet.players()[0].player_id)
	elif cmd.op == "scripted":
		Scripted.stage(travel.levels[Scripted.LANE], cmd.action, cmd.get("who", ""))
	elif cmd.op == "lane":
		var root: Node3D = travel.levels[LOBBY].active_level()
		var lane := preload("../player/golden_level.tscn").instantiate() as Node3D
		# Give the delayed server-pose path a landing before it turns to descend.
		var top: CollisionShape3D = lane.get_node("Obstacles/Step3")
		var landing := top.shape.duplicate() as BoxShape3D
		landing.size.z += 4
		top.shape = landing
		top.position.z -= 2
		lane.position.y = 50
		root.add_child(lane)
		travel.levels[LOBBY].world.contact_space.bind(lane)
		var chair: CogitoSittable = root.get_node("CogitoSittable2")
		chair.position = Vector3(4, 50.1, 0)
		chair.sit_area_behaviour = CogitoSittable.SitAreaBehaviour.NONE
	elif cmd.op == "route":
		_route = PredictionRoute.new()
		CogitoNet.local_player().input_source = _route
	elif cmd.op == "pending_ui":
		var endpoint: Node = travel.endpoint_for(CogitoNet.local_player_id())
		var avatar: Variant = endpoint.actions.local_avatar()
		var held := HeldFeedback.new()
		held.delivered = avatar.feedback.delivered
		avatar.feedback = held
		avatar.wield.feedback = held
		held.cancelled.connect(_pending_cancelled)
		var request: Dictionary = endpoint.inventory.make_request("unbind", [999])
		endpoint.inventory.dispatch(request)
		avatar.actor.player_hud.set_inventory_visibility(true)
		print(
			"NET NS2 UI ",
			avatar.actor.player_hud.is_inventory_visible(),
			" pending=",
			held.pending.size()
		)
	elif cmd.op == "volume_input":
		if not _volume_driver:
			_volume_driver = VolumeDriver.new()
		CogitoNet.local_player().input_source = _volume_driver
		_volume_driver.phase = cmd.phase
		_volume_driver.lift_jump_ticks = 0
	elif cmd.op == "lift_watch":
		_probe_lift = travel.levels[LOBBY].active_level().get_node("Platform")
		_probe_direction = cmd.direction
		_probe_tick = Engine.get_physics_frames()
		_probe_last = _lift_height(_probe_lift)
		_lift_probe = {"distance": 0.0, "peak": 0.0, "back": 0.0, "frames": 0}
	elif cmd.op == "lift_switch":
		var endpoint: Node = travel.endpoint_for(CogitoNet.local_player_id())
		var switch := (
			endpoint.active_level().get_node("Platform/GenericSwitch/BasicInteraction") as Node
		)
		endpoint.interactions.submit(switch, &"interact")
	elif cmd.op == "use":
		var endpoint: Node = travel.endpoint_for(CogitoNet.local_player_id())
		var component: Node = endpoint.active_level().get_node(cmd.component)
		endpoint.interactions.result_received.connect(_result, CONNECT_ONE_SHOT)
		endpoint.interactions.submit(component, StringName(cmd.get("action", "interact")))
	elif cmd.op == "watch":
		_watch_snapshots = true
	elif cmd.op == "report":
		_watch_snapshots = false
		print("NET SNAPSHOTS ", _snapshot_count, " gap_ms=", _snapshot_gap / 1000.0)
	elif cmd.op == "measure":
		_measurements.clear()
		_previous_tick = 0
		_baseline_time = Time.get_ticks_msec() + 3100
	elif cmd.op == "interact":
		var endpoint: Node = travel.endpoint_for(CogitoNet.local_player_id())
		var component: Node = endpoint.active_level().get_node("GenericSwitch/BasicInteraction")
		endpoint.interactions.submit(component, &"interact")
	else:
		for record in CogitoNet.players():
			if record.display_name != cmd.who:
				continue
			var endpoint: Node = travel.endpoint_for(record.player_id)
			var root: Node3D = endpoint.active_level()
			var actor: CogitoPlayerAdvanced = endpoint.avatar_for(record.player_id).actor
			if cmd.op in ["soak_fire", "soak_prop", "soak_carry"]:
				_soak.stage(endpoint, actor, cmd.op)
				return
			if cmd.op in ["cross", "cross_pending"]:
				_previous_tick = Time.get_ticks_usec()
				_max_gap = 0
				var zone := root.get_node(TO_LAB if root.scene_file_path == LOBBY else TO_LOBBY)
				actor.global_position = zone.global_position
			elif cmd.op == "demo_start":
				DemoPickups.stage(endpoint, actor, cmd.path)
			elif cmd.op == "lift_start":
				var lift := root.get_node("Platform") as Node3D
				var spot := (
					Vector3(1.55, 0.96, -1.55)
					if cmd.get("passenger")
					else Vector3(0.85, 0.96, -1.15)
				)
				actor.global_position = lift.to_global(spot)
				actor.main_velocity = Vector3.ZERO
				actor.gravity_vec = Vector3.ZERO
			elif cmd.op == "lane_start":
				actor.position = Vector3(-4, 51, 0)
			elif cmd.op == "ladder_start":
				var ladder: Ladder = root.get_node("NavigationRegion3D/MOVEMENT/Ladder")
				var shape: CollisionShape3D = ladder.get_node("ladderArea")
				var outward := ladder.outward(shape)
				actor.body.rotation.y = atan2(outward.x, outward.z)
				actor.neck.rotation.y = 0
				actor.head.rotation.x = 0
				actor.global_position = shape.global_position + outward * 0.29
			elif cmd.op == "water_start":
				var shape: CollisionShape3D = root.get_node(
					"SwimmingTest/WaterPool/CollisionShape3D"
				)
				actor.global_position = shape.global_position + Vector3.UP * 0.35
			elif cmd.op == "drop_start":
				actor.position = Vector3(0, 56, 0)
				actor.main_velocity = Vector3.ZERO
				actor.gravity_vec = Vector3.ZERO
			elif cmd.op == "ledge_start":
				var stack: Node3D = root.get_node("LedgeClimbingTests/ClimbingTest3")
				actor.global_position = stack.global_position + Vector3(0.92, -0.69, 0)
				actor.main_velocity = Vector3.ZERO
				actor.gravity_vec = Vector3.ZERO
			elif cmd.op == "chair_start":
				actor.position = Vector3(4, 51, 1.1)
			elif cmd.op == "stage":
				actor.global_position = root.get_node("GenericSwitch").global_position
				actor.global_position += Vector3(0, -0.8, 0.75)
			actor.velocity = Vector3.ZERO
			# Cross the zone with the live action scope for the pending-input scenario.
			if cmd.op != "cross_pending":
				endpoint.mark_teleport(record.player_id)


func _pending_cancelled(key: String, reason: String) -> void:
	print("NET NS2 CANCEL ", key, " ", reason)


func _lift_height(lift: CogitoDoor) -> float:
	if lift.net_support and not CogitoNet.is_server():
		return lift.get_parent_node_3d().to_local(lift.net_support.shown.origin).y
	return lift.position.y


func _process(delta: float) -> void:
	if not _probe_direction or not is_instance_valid(_probe_lift):
		return
	var height := _lift_height(_probe_lift)
	var step := (height - _probe_last) * _probe_direction
	var tick := Engine.get_physics_frames()
	var elapsed := delta
	if CogitoNet.is_server() or not _probe_lift.net_support:
		elapsed = float(maxi(1, tick - _probe_tick)) / Engine.physics_ticks_per_second
	var ratio := step / (2.614 / 3.0 * maxf(0.00001, elapsed))
	_lift_probe.peak = maxf(_lift_probe.peak, ratio)
	_lift_probe.back = minf(_lift_probe.back, ratio)
	_lift_probe.frames += int(step > 0.00001)
	_lift_probe.distance += step
	_probe_last = height
	_probe_tick = tick
	if _lift_probe.distance > 0.35:
		_probe_direction = 0


func _result(reply: Dictionary) -> void:
	print("NET RESULT ", JSON.stringify(reply))


func _sample(travel: Node) -> void:
	var actors := {}
	var modes := {}
	var grounded := {}
	var scopes := {}
	var local_name := ""
	for record in CogitoNet.players():
		var endpoint: Node = travel.endpoint_for(record.player_id)
		if not endpoint:
			continue
		var avatar: CogitoPlayerAdvanced = endpoint.avatar_for(record.player_id).actor
		var entry: Variant = endpoint.avatar_for(record.player_id)
		scopes[record.display_name] = [entry.lifetime, entry.revision]
		if record.player_id == CogitoNet.local_player_id():
			local_name = record.display_name
		if _soak and _soak.inject_desync and record.display_name == "Ben":
			avatar.position.x += 1.0
		var p := avatar.position
		modes[record.display_name] = MotorState.Mode.keys()[avatar.current_moving_state]
		actors[record.display_name] = [endpoint.world.entities.level_key, p.x, p.y, p.z]
		if CogitoNet.is_server():
			# Floor contact can precede clearing the airborne flag checked by seats.
			grounded[record.display_name] = avatar.movement_grounded() and not avatar.is_in_air
	var surface := ""
	var local := CogitoNet.local_player()
	if local:
		surface = CogitoLevel.root_of(local).scene_file_path
	var switch_on := false
	var lobby: Node = travel.levels.get(LOBBY)
	if lobby:
		switch_on = lobby.active_level().get_node("GenericSwitch").is_on
	var data := {
		"actors": actors,
		"modes": modes,
		"grounded": grounded,
		"pose_scopes": scopes,
		"owner_name": local_name,
		"local": surface,
		"levels": travel.levels.size(),
		"lab_frozen": travel.residency.frozen(LAB),
		"order": _order,
		"switch": switch_on,
	}
	if lobby:
		var lift: CogitoDoor = lobby.active_level().get_node("Platform")
		data.lift_probe = _lift_probe
		data.lift = lift.position.y
		if lift.net_support and not CogitoNet.is_server() and lobby.world.clock.displayed >= 0:
			var visual: Transform3D = lobby.world.visual_pose(
				lift.net_support.key, lobby.world.clock.displayed
			)
			data.lift = lift.get_parent_node_3d().to_local(visual.origin).y
		if "--travel" in OS.get_cmdline_user_args() and "ns1" in OS.get_cmdline_user_args():
			var mesh: Node3D = lift.get_node("floorFull(Clone)")
			var marker: Node3D = lift.get_node("GenericSwitch")
			var mesh_pose := mesh.global_transform
			var marker_pose := marker.global_transform
			if lift.net_support:
				mesh_pose = lift.net_support.displayed_attachment(mesh)
				marker_pose = lift.net_support.displayed_attachment(marker)
			var id: String = lobby.world.entities.id_for(lift)
			if not lift.net_support and lobby.bodies._timelines.has(id):
				mesh_pose = lobby.bodies.displayed_rigid_pose(id, mesh)
				marker_pose = lobby.bodies.displayed_rigid_pose(id, marker)
			data.mesh_y = mesh_pose.origin.y
			data.marker_y = marker_pose.origin.y
			data.binding = lobby.world.binding()
			data.observation = lobby.world.clock.displayed
	if travel.levels.has(External.LANE) and not actors.is_empty():
		External.sample(travel.levels[External.LANE], data)
		if _external:
			data.external = _external.metrics()
	if travel.levels.has(Contact.LANE):
		Contact.sample(travel.levels[Contact.LANE], data)
	if travel.levels.has(Scripted.LANE):
		Scripted.sample(travel.levels[Scripted.LANE], data)
	DemoPickups.sample(data, travel, LAB, LOBBY)
	var player := local as CogitoPlayerAdvanced
	data.seated = player != null and player.is_sitting
	data.predicting = (
		player != null and player.owner_prediction != null and player.owner_prediction.active
	)
	data.controller = player != null and player.owner_prediction != null
	if _route:
		data.route = [_route.ticks, _route.rise, _route.returned, _route.sliding, _route.slide_jump]
		data.route_rest = (
			player != null
			and player.current_moving_state == CogitoPlayerAdvanced.MovingState.IDLE
			and player.velocity.length() < 0.01
		)
	if _soak:
		data.soak = _soak.sample(travel, player)
		data.route_rest = data.soak.rest
	if player and player.owner_prediction:
		data.suspensions = player.owner_prediction.reasons
	print("NET POS ", JSON.stringify(data))
