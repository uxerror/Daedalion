extends RefCounted
## Seat claims and exits are synchronous with the MP2 commit on the authoritative actor.

const SeatMotion := preload("net_seat_motion.gd")


## Called after normal MP2 checks, or by an authored auto-seat's server overlap.
func use(seat: CogitoSittable, pic: PlayerInteractionComponent, key := "") -> Dictionary:
	var actor := pic.player as CogitoPlayerAdvanced
	var players: Node = pic.network_interactions.get_parent()
	var peer: int = players.peer_for_actor(actor)
	if actor.is_dead:
		return {"ok": false, "reason": "Player is dead"}
	if not peer or not players.multiplayer.is_server():
		return {"ok": false, "reason": "Unavailable"}
	if actor.current_seat == seat:
		var poses := seat.exit_candidates(actor)
		if poses.is_empty():
			return {"ok": false, "reason": "Exit blocked"}
		release(actor, false, poses, key)
		return {"ok": true}
	var reason := _blocked(seat, actor)
	if reason:
		return {"ok": false, "reason": reason}
	players.carry.release(peer)
	var approach := actor.global_position
	if actor.current_seat:
		approach = actor.current_seat.global_position - actor.displacement_position
		_vacate(actor.current_seat)
	else:
		actor.original_position = actor.global_transform
		actor.original_neck_basis = actor.neck.global_basis
	actor.displacement_position = seat.global_position - approach
	if actor.has_meta(&"travel_seated_posture"):
		actor.remove_meta(&"travel_seated_posture")
	actor.current_seat = seat
	actor.is_sitting = true
	actor.is_ejected = false
	actor.velocity = Vector3.ZERO
	actor.current_command = actor.neutral_command(actor.last_consumed_sequence)
	actor.collision_mask = 0
	actor.global_transform = seat.sit_position_node.global_transform
	if (
		actor.authority_movement
		and (
			actor.current_moving_state
			in [MotorState.Mode.LADDER_CLIMBING, MotorState.Mode.SWIMMING]
		)
	):
		# The authored sit transition starts in Grounded.
		actor.state_chart.send_event("grounded")
	actor.state_chart.send_event("sit")
	seat.grant_generation = players.travel.next_serial()
	seat.player_node = actor
	seat.occupant_id = actor.get_meta(&"net_wield").player_id
	if seat is CogitoVehicle:
		var target: Node = seat.vehicle_node if seat.vehicle_node else seat
		target.set_meta(&"net_driver", seat)
	seat.tree_exiting.connect(release.bind(actor, true), CONNECT_ONE_SHOT)
	seat._sit_down()
	actor.body.rotation.y = 0
	actor.neck.rotation.y = SeatMotion.center_yaw(actor, seat)
	clamp_look(actor)
	players.mark_teleport(seat.occupant_id, key)
	return {"ok": true}


func _blocked(seat: CogitoSittable, actor: CogitoPlayerAdvanced) -> String:
	if seat.is_occupied or not seat.sit_position_node or seat.has_meta(&"net_carrier"):
		return "In use"
	if seat is CogitoVehicle:
		var target: Node = seat.vehicle_node if seat.vehicle_node else seat
		if target.has_meta(&"net_driver"):
			return "In use"
	if seat._is_fallen() or (seat.disable_on_crouch and actor.is_in_crouching_state()):
		return "Posture blocks interaction"
	if seat.disable_on_jump and actor.is_in_air:
		return "Posture blocks interaction"
	if seat.sit_area_behaviour != CogitoSittable.SitAreaBehaviour.NONE:
		var area := seat.get_node_or_null(seat.sit_area_node_path) as Area3D
		if not area or not area.overlaps_body(actor):
			return "Out of reach"
	return ""


## Free the occupied seat exactly once, including on death or level shutdown.
func release(
	actor: CogitoPlayerAdvanced, seat_exiting := false, poses: Array[Transform3D] = [], key := ""
) -> void:
	var seat := actor.current_seat
	if not seat and actor.has_meta(&"travel_seated_posture"):
		actor.remove_meta(&"travel_seated_posture")
		actor._stand_up_finished()
		return
	if not is_instance_valid(seat) or seat.player_node != actor:
		return
	var id := seat.occupant_id
	actor.current_seat = null
	if actor.neck.is_inside_tree():
		actor.global_transform = actor.original_position if poses.is_empty() else poses[0]
		actor._stand_up_finished()
	else:
		actor.is_sitting = false
	actor.velocity = Vector3.ZERO
	_vacate(seat, not seat_exiting and seat.is_inside_tree())
	actor.player_interaction_component.network_interactions.get_parent().mark_teleport(id, key)


func _vacate(seat: CogitoSittable, play_sound := true) -> void:
	var cleanup := release.bind(seat.player_node, true)
	if seat.tree_exiting.is_connected(cleanup):
		seat.tree_exiting.disconnect(cleanup)
	if seat is CogitoVehicle:
		var target: Node = seat.vehicle_node if seat.vehicle_node else seat
		target.remove_meta(&"net_driver")
		seat.velocity = Vector3.ZERO
		seat.rotation_momentum = 0
		seat.acceleration = Vector3.ZERO
		if target is RigidBody3D:
			target.linear_velocity = Vector3.ZERO
			target.angular_velocity = Vector3.ZERO
	seat.player_node = null
	seat.occupant_id = ""
	seat._stand_up(play_sound)


## Seal the marker and its point velocity after every driver has advanced.
func attach(actor: CogitoPlayerAdvanced) -> void:
	var seat := actor.current_seat
	actor.global_transform = seat.sit_position_node.global_transform
	var target := SeatMotion.target(seat)
	var driver: CogitoVehicle
	if target.has_meta(&"net_driver"):
		driver = target.get_meta(&"net_driver")
	var linear := Vector3.ZERO
	var spin := Vector3.ZERO
	if driver and SeatMotion.predicts_vehicle(driver):
		linear = driver.velocity
		spin = CogitoVehicle.parent_basis(target).y.normalized() * driver.rotation_momentum
	elif target is RigidBody3D:
		linear = target.linear_velocity
		spin = target.angular_velocity
	actor.velocity = linear + spin.cross(actor.global_position - target.global_position)


## Clamp composed yaw as well as pitch, including input with forged body/neck decomposition.
func clamp_look(actor: CogitoPlayerAdvanced) -> void:
	var seat := actor.current_seat
	if not seat:
		return
	var center := SeatMotion.center_yaw(actor, seat)
	var offset := wrapf(actor.body.rotation.y + actor.neck.rotation.y - center, -PI, PI)
	var limit := deg_to_rad(seat.horizontal_look_angle)
	actor.body.rotation.y = 0
	actor.neck.rotation.y = center + clampf(offset, -limit, limit)
	limit = deg_to_rad(seat.vertical_look_angle)
	actor.head.rotation.x = clampf(actor.head.rotation.x, -limit, limit)
	actor.sittable_look_angle = seat.horizontal_look_angle
	if seat.look_marker_node:
		actor.sittable_look_marker = seat.look_marker_node.global_position


func capture(actor: CogitoPlayerAdvanced, block: OwnerCheckpointSnapshot) -> bool:
	var seat := actor.current_seat
	if not actor.is_sitting or not seat:
		return false
	block.records[SeatMotion.KEY] = {
		"life": seat.grant_generation, "payload": SeatMotion.new().capture(seat)
	}
	MotorMotionRecord.state(block).mode = MotorState.Mode.SITTING
	MotorMotionRecord.state(block).support_key = 0
	MotorMotionRecord.motion(block).teleported = false
	return true


func advance(avatars: Array, delta: float) -> void:
	for avatar in avatars:
		var vehicle := avatar.actor.current_seat as CogitoVehicle
		if vehicle and vehicle.player_node == avatar.actor and SeatMotion.predicts_vehicle(vehicle):
			vehicle._drive_command(delta)
	for avatar in avatars:
		if avatar.actor.is_sitting and avatar.actor.current_seat:
			attach(avatar.actor)


## Sample the submitted vehicle mesh once for each rider after body playback.
func present(avatars: Array, bodies: Node) -> void:
	for avatar in avatars:
		var actor := avatar.actor as CogitoPlayerAdvanced
		var seat := actor.current_seat
		if actor.is_sitting and seat:
			actor.global_transform = bodies.seat_pose(seat)
			if seat.look_marker_node:
				var local := seat.sit_position_node.to_local(seat.look_marker_node.global_position)
				actor.sittable_look_marker = actor.to_global(local)
