extends "memory_session_suite.gd"

const GripIntent := preload("res://addons/cogito/Networking/net_grip_intent.gd")
const CHANNEL := preload("res://addons/cogito/Networking/net_command_channel.gd")

var _server: Facade
var _a: Facade
var _b: Facade
var _level_root: Node3D
var _previous_scene: Node
var _scene: Node3D


class ThrowInput:
	extends ActorCommandSource
	var pressed := false
	var held := false
	var issued := -1

	func sample(node: Node, sequence: int) -> ActorCommand:
		var cmd := super.sample(node, sequence)
		if held:
			cmd.held = 1 << LegacyActorInput.wire(&"input_primary")
		if pressed:
			pressed = false
			issued = sequence
			cmd.add_edge(LegacyActorInput.wire(&"input_primary"))
			cmd.held = 1 << LegacyActorInput.wire(&"input_primary")
		return cmd


func before_test() -> void:
	_previous_scene = get_tree().current_scene
	_scene = Node3D.new()
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene
	_server = _branch(1, _scene)
	_server.start_server(
		{"save_dir": create_temp_dir("physics-actions-%d" % Time.get_ticks_usec())}
	)
	_level_root = _arena(_server)
	_a = _observer(2)
	_b = _observer(3)
	await _ticks(10)


func after_test() -> void:
	super.after_test()
	get_tree().current_scene = _previous_scene
	_scene.free()


func _stage(place: String) -> void:
	_level_root.stage_physics(_server.player_world, place, _a.local_player_id())
	await _ticks(8)


func _actor(branch: Facade) -> CogitoPlayerAdvanced:
	return _server.player_world.avatar_for(branch.local_player_id()).actor


func _grab(branch: Facade) -> void:
	_use(branch, "CarryBox/CarryableComponent", &"interact2")


func test_grab_race_bounded_rotation_and_single_charged_throw() -> void:
	await _stage("carry")
	var box: RigidBody3D = _level_root.get_node("CarryBox")
	var component: CogitoCarryableComponent = box.get_node("CarryableComponent")
	component.attribute_check = InteractionComponent.AttributeCheck.NONE
	component.enable_manual_rotating = true
	# Reverse peer order inside one authority poll, then commit the complete window.
	for branch in [_b, _a]:
		var obj: Node = branch.player_world.active_level().get_node("CarryBox/CarryableComponent")
		branch.player_world.interactions.submit(obj, &"interact2")
	_pump()
	assert_object(component.carrier).is_same(_actor(_a))
	assert_bool(_b.local_player().player_interaction_component.carrying.is_carrying).is_false()
	var api := _server.player_world.carry
	var token := _a.player_world.carry._local_token
	# The staging pose intersects the arena door. Test free rotation after clearing it.
	box.global_position += Vector3.UP * 4
	var initial_basis := box.global_basis
	api.apply_input(3, token, &"throw", Vector2.ZERO)
	api.apply_input(2, token, &"rotate", Vector2(100, 0))
	assert_that(box.global_basis).is_equal(initial_basis)
	api.apply_input(2, token, &"rotate", Vector2(10, 5))
	var rotated := box.global_basis
	assert_bool(initial_basis.is_equal_approx(rotated)).is_false()
	api.apply_input(2, token, &"rotate", Vector2(5, 10))
	assert_that(box.global_basis).is_equal(rotated)
	var pic := _actor(_a).player_interaction_component
	pic.stamina_attribute = _actor(_a).stamina_attribute
	pic.throw_stamina_threshold = 0
	var stamina := pic.stamina_attribute.value_current
	var impulses: Array[Vector3] = []
	component.thrown.connect(func(impulse: Vector3): impulses.append(impulse))
	var cmd := ActorCommand.new()
	cmd.sequence = _actor(_a).last_consumed_sequence + 1
	var intent := GripIntent.new()
	intent.token = token
	intent.operation = GripIntent.Operation.THROW
	intent.apply_to(cmd)
	var feedback := _server.player_world.avatar_for(_a.local_player_id()).feedback
	var watermark := feedback.issued
	api.consume(2, cmd)
	api.consume(2, cmd)
	assert_int(feedback.issued).is_equal(watermark + 1)
	assert_int(impulses.size()).is_equal(1)
	assert_float(pic.stamina_attribute.value_current).is_equal(stamina - pic.throw_stamina_drain)
	assert_bool(component.is_being_carried).is_false()


func test_break_death_and_disconnect_release_once() -> void:
	await _stage("carry")
	var component: CogitoCarryableComponent = _level_root.get_node("CarryBox/CarryableComponent")
	component.attribute_check = InteractionComponent.AttributeCheck.NONE
	var changes: Array[bool] = []
	component.carry_state_changed.connect(func(held: bool): changes.append(held))
	_grab(_a)
	_actor(_a).position += Vector3.RIGHT * 10
	await _ticks(2)
	assert_array(changes).contains_exactly([true, false])
	await _stage("carry")
	_grab(_a)
	_actor(_a)._on_death()
	_actor(_a).player_interaction_component.on_death()
	_pump()
	assert_array(changes).contains_exactly([true, false, true, false])
	_grab(_b)
	_b.disconnect_session()
	_pump()
	assert_array(changes).contains_exactly([true, false, true, false, true, false])


func test_seat_race_swap_drive_exit_and_disconnect() -> void:
	await _stage("seat")
	var seat: CogitoSittable = _level_root.get_node("Seat")
	var vehicle: CogitoVehicle = _level_root.get_node("Vehicle")
	var hints := []
	var requester := _a.local_player().player_interaction_component
	requester.hint_prompt.connect(func(_icon: Texture2D, message: String): hints.append(message))
	_actor(_a).is_in_interaction_state = false
	var api := _a.player_world.interactions
	var component: Node = _a.player_world.active_level().get_node("Seat/BasicInteraction")
	var blocked := api.make_request(component, &"interact")
	api.dispatch(blocked)
	api.dispatch(blocked)
	_pump()
	assert_array(hints).contains_exactly(["Posture blocks interaction"])
	assert_bool(seat.is_occupied).is_false()
	_actor(_a).is_in_interaction_state = true
	_use(_a, "Seat/BasicInteraction")
	_use(_b, "Seat/BasicInteraction")
	assert_str(seat.occupant_id).is_equal(_a.local_player_id())
	assert_bool(_actor(_b).is_sitting).is_false()
	await _ticks(10)
	var replica := _a.local_player() as CogitoPlayerAdvanced
	assert_object(replica.current_seat).is_same(_a.player_world.active_level().get_node("Seat"))
	assert_str(replica.get_node("AnimationPlayer").current_animation).is_equal("Sitting_Idle")
	seat.vertical_look_angle = 15
	_actor(_a).head.rotation.x = 1.2
	_server.player_world.seats.clamp_look(_actor(_a))
	assert_float(_actor(_a).head.rotation.x).is_equal_approx(deg_to_rad(15), 0.001)
	_use(_a, "Vehicle/BasicInteraction")
	assert_bool(seat.is_occupied).is_false()
	assert_str(vehicle.occupant_id).is_equal(_a.local_player_id())
	var command := ActorCommand.new()
	var channel := CHANNEL.new()
	var forged := channel.packet(command)
	forged.encode_float(5, 2.0)
	assert_array(CHANNEL.decode(forged, true)).is_empty()
	var initial := vehicle.position
	_actor(_b).current_command.move = Vector2.UP
	vehicle._drive_command(0.1)
	assert_vector(vehicle.position).is_equal(initial)
	_actor(_a).current_command.move = Vector2.UP
	_actor(_a).current_command.has_control = true
	vehicle._drive_command(0.1)
	assert_bool(vehicle.position.is_equal_approx(initial)).is_false()
	await _owner_revision(_server, _a)
	_use(_a, "Vehicle/BasicInteraction")
	assert_bool(vehicle.is_occupied).is_false()
	_use(_b, "Seat/BasicInteraction")
	var exits: Array[bool] = []
	seat.player_stand_up.connect(func(): exits.append(true))
	_b.disconnect_session()
	_pump()
	assert_array(exits).contains_exactly([true])
	assert_str(seat.occupant_id).is_empty()


func test_seat_result_allows_immediate_exit_with_delayed_owner_poses() -> void:
	await _stage("seat")
	var replica := _b.player_world.actions.local_avatar()
	var seated_revision := replica.revision + 1
	var api := _b.player_world.interactions
	var component: InteractionComponent = _b.player_world.active_level().get_node(
		"Seat/BasicInteraction"
	)
	var replies: Array[Dictionary] = []
	var scopes: Array[int] = []
	var seated: Array[bool] = []
	api.result_received.connect(
		func(reply: Dictionary) -> void:
			replies.append(reply)
			scopes.append(replica.revision)
			seated.append(replica.actor.is_sitting)
			if replies.size() == 1 and reply.ok:
				if _actor(_b).authority_movement:
					(
						assert_bool(
							MotorMotionRecord.state(replica.latest_owner_baseline()).is_sitting
						)
						. is_true()
					)
				else:
					(
						assert_object(MotorMotionRecord.state(replica.latest_owner_baseline()))
						. is_null()
					)
				api.submit(component, &"interact")
	)
	_network[3].configure(1, 1, {"delay_ms": 150})
	_use(_b, "Seat/BasicInteraction")
	await _ticks(36)
	assert_int(replies.size()).is_equal(2)
	assert_bool(replies[0].ok).is_true()
	assert_str(replies[1].get("reason", "")).is_empty()
	assert_bool(replies[1].ok).is_true()
	assert_array(scopes).contains_exactly([seated_revision, seated_revision + 1])
	assert_array(seated).contains_exactly([true, false])
	assert_bool(_actor(_b).is_sitting).is_false()


func test_snap_one_result_and_late_join() -> void:
	await _stage("slot")
	var box: RigidBody3D = _level_root.get_node("CarryBox")
	var component: CogitoCarryableComponent = box.get_node("CarryableComponent")
	component.attribute_check = InteractionComponent.AttributeCheck.NONE
	_grab(_a)
	var slot: CogitoSnapSlot = _level_root.get_node("Slot")
	var placed: Array[bool] = []
	slot.object_placed.connect(func(): placed.append(true))
	slot.place_carryable(box)
	slot.place_carryable(box)
	assert_array(placed).contains_exactly([true])
	assert_bool(component.is_being_carried).is_false()
	var late := _observer(4)
	await _ticks(8)
	for branch in [_a, _b, late]:
		var root: Node = branch.player_world.active_level()
		assert_str(root.get_node("Slot").snapped_id).is_equal("physics:box")
		assert_vector(root.get_node("CarryBox").global_position).is_equal(box.global_position)


func test_authored_rigid_drag_and_wall_clamp() -> void:
	await _stage("carry")
	var body: RigidBody3D = _level_root.get_node("Draggable")
	var drag: CogitoCarryableComponent = body.get_node("CarryableComponent")
	var actor := _actor(_a)
	_level_root.get_node("CarryBox").position.x += 8
	body.global_position = actor.get_aim_transform().origin + Vector3.FORWARD
	await _ticks(3)
	var pic := actor.player_interaction_component
	_use(_a, "Draggable/CarryableComponent", &"interact2")
	assert_object(pic.carrying.carried_object).is_same(drag)
	var eye := actor.get_aim_transform().origin
	var end := eye + Vector3.FORWARD * 5
	var clamped: Vector3 = _server.player_world.carry.clamp_anchor(pic, body, end)
	assert_float(eye.distance_to(clamped)).is_less(eye.distance_to(end))
	_actor(_a).position += Vector3.RIGHT * 12
	await _ticks(2)
	assert_bool(drag.is_being_carried).is_false()


func test_leaving_level_releases_carry_and_seat_once() -> void:
	await _stage("seat")
	var seat: CogitoSittable = _level_root.get_node("Seat")
	var exits: Array[bool] = []
	seat.player_stand_up.connect(func(): exits.append(true))
	_use(_a, "Seat/BasicInteraction")
	await _stage("carry")
	var body: CogitoCarryableComponent = _level_root.get_node("CarryBox/CarryableComponent")
	var changes: Array[bool] = []
	body.carry_state_changed.connect(func(held: bool): changes.append(held))
	_grab(_b)
	var retired := _b.player_world.avatar_for(_b.local_player_id()).prediction
	var host := _b.player_world.active_level().get_parent().get_parent() as CogitoLevelHost
	host.unload_level(&"arena")
	await _ticks(5)
	if retired:
		assert_bool(retired.active).is_false()
		assert_object(retired.queued).is_null()
		assert_object(retired.baseline).is_null()
		assert_vector(retired.render_offset).is_equal(Vector3.ZERO)
		assert_bool(is_instance_valid(retired._simulation_eye)).is_false()
	assert_array(changes).contains_exactly([true, false])
	assert_bool(seat.is_occupied).is_true()
	host = _level_root.get_parent().get_parent() as CogitoLevelHost
	host.unload_level(&"arena")
	await _ticks(5)
	assert_array(exits).contains_exactly([true])


func test_one_live_impact_and_silent_late_join() -> void:
	await _stage("carry")
	var body: RigidBody3D = _level_root.get_node("CarryBox")
	var sound: ImpactSounds = body.get_node("ImpactSounds")
	sound.audio_stream_player_3d.stop()
	sound.is_delaying = false
	body.freeze = false
	body.linear_velocity = Vector3.RIGHT
	var transport: MemoryPeer = _network[1]
	transport.capture = true
	sound._on_parent_node_collision(null)
	var packets := transport.sent.size()
	assert_int(packets).is_greater(0)
	sound._on_parent_node_collision(null)
	assert_int(transport.sent.size()).is_equal(packets)
	_pump()
	var copy: ImpactSounds = _a.player_world.active_level().get_node("CarryBox/ImpactSounds")
	assert_bool(copy.audio_stream_player_3d.playing).is_true()
	var late := _observer(4)
	copy = late.player_world.active_level().get_node("CarryBox/ImpactSounds")
	assert_bool(copy.audio_stream_player_3d.playing).is_false()


func test_live_throw_under_duplicated_inputs_and_lost_poses() -> void:
	await _stage("carry")
	var component: CogitoCarryableComponent = _level_root.get_node("CarryBox/CarryableComponent")
	component.attribute_check = InteractionComponent.AttributeCheck.NONE
	var actor := _a.local_player() as CogitoPlayerAdvanced
	var driver := ThrowInput.new()
	actor.input_source = driver
	InputRouter.push(actor.on_input)
	_grab(_a)
	var impulses: Array[Vector3] = []
	component.thrown.connect(impulses.append)
	_network[1].configure(2, 1, {"dup": 1.0, "delay_ms": 35, "seed": 14})
	_network[2].configure(1, 1, {"loss": 1.0})
	driver.pressed = true
	await _ticks(1)
	assert_bool(actor.current_command.is_held(LegacyActorInput.wire(&"input_primary"))).is_false()
	assert_int(driver.issued).is_greater_equal(0)
	assert_bool(LegacyActorInput.wire(&"input_primary") in actor.current_command.edges).is_false()
	await _ticks(8)
	_network[2].configure(1, 1, {"loss": 0.0, "dup": 1.0})
	await _ticks(16)
	assert_int(impulses.size()).is_equal(1)
	assert_bool(actor.player_interaction_component.carrying.is_carrying).is_false()
	if actor.owner_prediction and _actor(_a).authority_movement:
		var prediction := actor.owner_prediction
		assert_bool(prediction.active).is_true()
		assert_int(prediction.baseline.ack).is_greater(driver.issued)


func test_two_owners_exchange_the_driver_grant() -> void:
	await _stage("vehicle")
	var vehicle: CogitoVehicle = _level_root.get_node("Vehicle")
	var target: Node = vehicle.vehicle_node if vehicle.vehicle_node else vehicle
	for driver in [_a, _b]:
		_use(driver, "Vehicle/BasicInteraction")
		await _ticks(12)
		assert_str(vehicle.occupant_id).is_equal(driver.local_player_id())
		assert_object(target.get_meta(&"net_driver")).is_same(vehicle)
		var actor := driver.local_player() as CogitoPlayerAdvanced
		assert_bool(actor.is_sitting).is_true()
		if actor.owner_prediction:
			assert_bool(actor.owner_prediction.active).is_true()
			assert_vector(actor.owner_prediction.render_offset).is_equal(Vector3.ZERO)
		_use(driver, "Vehicle/BasicInteraction")
		await _ticks(20)
		assert_str(vehicle.occupant_id).is_empty()
		assert_bool(target.has_meta(&"net_driver")).is_false()
		for peer in [_a, _b]:
			var view := peer.local_player() as CogitoPlayerAdvanced
			assert_bool(view.is_sitting).is_false()
			if view.owner_prediction and _actor(peer).authority_movement:
				assert_bool(view.owner_prediction.active).is_true()
				assert_bool(view.owner_prediction.state.is_sitting).is_false()


func test_granted_rigid_body_is_in_private_contact_checkpoint() -> void:
	await _stage("carry")
	_grab(_a)
	await _ticks(5)
	var avatar := _server.player_world.avatar_for(_a.local_player_id())
	if not avatar.checkpoint_eligible:
		assert_bool(avatar.actor.authority_movement == null).is_true()
		return
	var box: RigidBody3D = _level_root.get_node("CarryBox")
	var handle: int = box.get_meta(&"cogito_contact").key
	var rows := avatar.contact_set.records(_server.player_world._tick)
	assert_bool(rows.has(Vector2i(handle, SimulationCapability.CONTACT))).is_true()


func test_release_with_all_command_batches_held_waits_for_the_bound_command() -> void:
	await _stage("carry")
	_grab(_a)
	var actor := _a.local_player() as CogitoPlayerAdvanced
	var driver := ThrowInput.new()
	actor.input_source = driver
	InputRouter.push(actor.on_input)
	_network[1].configure(2, 1, {"loss": 1.0})
	driver.pressed = true
	await _ticks(2)
	var held: bool = _actor(_a).player_interaction_component.carrying.is_carrying
	assert_bool(held).is_true()
	_network[1].configure(2, 1, {"loss": 0.0})
	await _ticks(12)
	assert_bool(_actor(_a).player_interaction_component.carrying.is_carrying).is_false()


func test_expired_release_and_held_primary_after_grant_loss() -> void:
	await _stage("carry")
	_grab(_a)
	var carry := _server.player_world.carry
	var old_token := _a.player_world.carry._local_token
	var actor := _a.local_player() as CogitoPlayerAdvanced
	var driver := ThrowInput.new()
	actor.input_source = driver
	InputRouter.push(actor.on_input)
	driver.held = true
	await _ticks(1)
	carry.release(2)
	_pump()
	await _ticks(3)
	assert_bool(actor.current_command.is_held(LegacyActorInput.wire(&"input_primary"))).is_false()
	(
		assert_bool(_actor(_a).current_command.is_held(LegacyActorInput.wire(&"input_primary")))
		. is_false()
	)
	await _stage("carry")
	_grab(_a)
	var new_token := _a.player_world.carry._local_token
	assert_int(new_token).is_greater(old_token)
	var stale := ActorCommand.new()
	stale.sequence = actor.last_consumed_sequence
	var intent := GripIntent.new()
	intent.operation = GripIntent.Operation.THROW
	intent.token = old_token
	intent.apply_to(stale)
	carry.consume(2, stale)
	var grant: Dictionary = carry._grants[2]
	assert_int(grant.token).is_equal(new_token)
	assert_bool(_actor(_a).player_interaction_component.carrying.is_carrying).is_true()
