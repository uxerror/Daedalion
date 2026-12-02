extends Node
## Exclusive server carry grants. Private input refers to a grant, never a supplied body or impulse.

const Grip := preload("net_contact_grip.gd")
const Intent := preload("net_grip_intent.gd")
const MAX_ROTATION_INPUT := Intent.MAX_ROTATION
const TRACE := preload("net_carry_trace.gd")

var _serial := 0
var _grants := {}
var _local_token := 0
var _motion := Vector2.ZERO
var _release_sequence := -1
var _release := -1
var _sampled := -1
var _throw_sequence := -1
var _throw_held := false


## Commit an already validated MP2 grab, including the authored pickup signal.
func grab(component: CogitoCarryableComponent, pic: PlayerInteractionComponent) -> Dictionary:
	var players := get_parent()
	var peer: int = players.peer_for_actor(pic.player)
	if pic.player.is_dead:
		return {"ok": false, "reason": "Player is dead"}
	if not multiplayer.is_server() or not peer:
		return {"ok": false, "reason": "Actor busy"}
	var body := component.get_parent()
	var address: Dictionary = players.world.entities.address(component)
	var entity: Node = players.world.entities.objects[address.entity_id]
	var refusal := pickup_refusal(component, pic, address.entity_id)
	if refusal:
		return {"ok": false, "reason": refusal}
	if entity.has_meta(&"net_carrier") or _grants.has(peer):
		return {"ok": false, "reason": "In use"}
	var wield: Variant = pic.player.get_meta(&"net_wield")
	var previous: InventorySlotPD
	if wield.stack and not component.is_carryable_while_wielding:
		previous = wield.stack
		wield.equip(previous)
	_serial = players.travel.next_serial()
	_grants[peer] = {
		"component": component,
		"token": _serial,
		"tick": -1,
		"sequence": -1,
		"stack": previous,
		"id": address.entity_id
	}
	component.player_interaction_component = pic
	entity.set_meta(&"net_carrier", peer)
	if body is PhysicalBone3D:
		PhysicsServer3D.body_set_state(body.get_rid(), PhysicsServer3D.BODY_STATE_SLEEPING, false)
	if (
		not (body is RigidBody3D and body.contact_monitor)
		and pic.player not in body.get_collision_exceptions()
	):
		body.add_collision_exception_with(pic.player)
		_grants[peer].exclude_carrier = true
	body.set_meta(&"net_damage_owner", wield.player_id)
	if body.has_meta(&"net_snap_slot"):
		body.get_meta(&"net_snap_slot").release_body(body)
	var spring: Grip
	if body.has_meta(&"cogito_contact") and pic.player.authority_movement:
		spring = Grip.new(body.get_meta(&"cogito_contact").key, _serial, component)
		spring.eye_offset = pic.player.eyes.position
		spring.cadence = pic.player.wiggle_index
		spring.intensity = pic.player.wiggle_current_intensity
		component.set_meta(&"net_contact_grip", spring)
	if body is RigidBody3D and not (spring and spring.locked_contact):
		_grants[peer].ccd = body.continuous_cd
		body.continuous_cd = true
	var token := _serial
	component.carry_state_changed.connect(_changed.bind(peer))
	players.world.publish_holder(address.entity_id, wield.player_id)
	component.hold()
	component.was_interacted_with.emit(component.interaction_text, component.input_map_action)
	if _grants.get(peer, {}).get("token") == token:
		_notify(peer, token, address)
	return {"ok": true}


## State visible on both the authority and the owner before starting a pickup.
func pickup_refusal(
	component: CogitoCarryableComponent, pic: PlayerInteractionComponent, id: String
) -> String:
	if pic.player.is_sitting or pic.carrying.is_carrying:
		return "Actor busy"
	if component.is_being_carried or get_parent().world.holders.has(id):
		return "In use"
	return ""


func _notify(peer: int, token: int, address: Dictionary) -> void:
	var entities: Variant = get_parent().world.entities
	if peer == 1:
		_local_token = maxi(token, 0)
		_motion = Vector2.ZERO
	elif get_parent().peer_in_level(peer):
		var players := get_parent()
		var avatar: Variant = players.avatar_for(players.get_parent().for_peer(peer).player_id)
		_owner.rpc_id(
			peer,
			entities.level_key,
			entities.epoch,
			players._bindings[peer],
			avatar.lifetime,
			token,
			address
		)


@rpc("authority", "call_remote", "reliable", 2)
func _owner(
	key: String, epoch: int, binding: int, life: int, token: int, address: Dictionary
) -> void:
	var players := get_parent()
	if not players.world.entities.matches(key, epoch) or not players.local_actor:
		return
	var pic: PlayerInteractionComponent = players.local_actor.player_interaction_component
	if players.world.binding() != binding or pic.player.get_meta(&"inventory_life") != life:
		return
	if token < 0 and _local_token != -token:
		return
	if TRACE.enabled:
		TRACE.focus(address.get("entity_id", ""))
		TRACE.event("owner_grant", {"token": token, "id": address.get("entity_id", "")})
	if token < 0:
		var id: String = address.get("entity_id", "")
		if id.is_empty() and is_instance_valid(pic.carrying.carried_object):
			id = players.world.entities.id_for(pic.carrying.carried_object.get_parent())
		players.bodies.released_owner(id, address.get("tick", -1))
	if token <= 0 or _local_token:
		clear_owner(pic)
	if token > 0 and not pic.player.is_dead:
		var component: InteractionComponent = players.world.entities.resolve(
			address.entity_id, address.component_key
		)
		if component:
			_local_token = token
			var prediction := (pic.player as CogitoPlayerAdvanced).owner_prediction
			if prediction and prediction.solver.pending_grip == component:
				prediction.solver.grip_token = token
				var contacts := prediction.solver.room.contact_set
				if contacts.grip and contacts.grip.component == component:
					contacts.grip.token = token
			pic.targeting.add_exception(component.get_parent())
			pic.carrying.start_carrying(component)


## Stack to resume when a saved carry grant expires on restart.
func holstered_stack(peer: int) -> InventorySlotPD:
	return _grants.get(peer, {}).get("stack")


## Remove local presentation without running the replica's physical leave/throw hooks.
func clear_owner(pic: PlayerInteractionComponent) -> void:
	_local_token = 0
	_release_sequence = -1
	var prediction := (pic.player as CogitoPlayerAdvanced).owner_prediction
	if prediction:
		prediction.solver.pending_grip = null
		prediction.solver.grip_sequence = -1
	_motion = Vector2.ZERO
	_release = -1
	var component: Variant = pic.carrying.carried_object
	if is_instance_valid(component):
		pic.targeting.remove_exception(component.get_parent())
		pic.carrying.stop_carrying()


func _changed(held: bool, peer: int) -> void:
	if held or not _grants.has(peer):
		return
	var grant: Dictionary = _grants[peer]
	_grants.erase(peer)
	var component: CogitoCarryableComponent = grant.component
	if grant.has("ccd"):
		component.parent_object.continuous_cd = grant.ccd
	if grant.get("exclude_carrier", false):
		component.parent_object.remove_collision_exception_with(
			component.player_interaction_component.player
		)
	var world: Node = get_parent().world
	var entity: Node = world.entities.objects.get(grant.id)
	if is_instance_valid(entity):
		entity.remove_meta(&"net_carrier")
	if component.has_meta(&"net_contact_grip"):
		component.remove_meta(&"net_contact_grip")
	component.carry_state_changed.disconnect(_changed.bind(peer))
	world.publish_holder(grant.id, "")
	var actor := component.player_interaction_component.player
	if grant.stack and grant.stack in actor.inventory_data.inventory_slots:
		var wield: Variant = actor.get_meta(&"net_wield")
		if actor.is_dead:
			# Keep the selection that was holstered for this grant until respawn.
			wield.stack = grant.stack
		else:
			wield.equip(grant.stack)
	_notify(peer, -grant.token, {"tick": get_parent()._tick, "entity_id": grant.id})


## Release once on avatar removal, level exit, seat entry or death.
func release(peer: int, restore_wield := true) -> void:
	if _grants.has(peer):
		if not restore_wield:
			_grants[peer].stack = null
		_grants[peer].component.leave()


## Collect local mouse or stick movement until the next physics input sample.
func rotate_input(motion: Vector2) -> void:
	_motion = (_motion + motion).limit_length(MAX_ROTATION_INPUT)


## The local attachment ends when the simulated release takes effect. Commit still owns the grant.
func attachment_token(actor: CogitoPlayerAdvanced) -> int:
	var prediction := actor.owner_prediction
	if not _local_token or not prediction or not prediction.active:
		return _local_token
	var contacts := prediction.solver.room.contact_set
	var grip := contacts.grip if contacts else null
	if grip and grip.token == _local_token and grip.flight:
		return 0
	return _local_token if _release_sequence < 0 or (grip and grip.token == _local_token) else 0


## Freeze the carry decision before movement history, wield prediction and transport.
func sample(command: CogitoPlayerCommand) -> void:
	if command.sequence <= _sampled:
		return
	_sampled = command.sequence
	Intent.clear(command)
	var actor: CogitoPlayerAdvanced = get_parent().local_actor
	var preview := (
		not _local_token
		and actor.owner_prediction
		and is_instance_valid(actor.owner_prediction.solver.pending_grip)
	)
	var attached := attachment_token(actor)
	if _local_token and not attached and _release_sequence < 0:
		# A physical break may outlast private flight while the acknowledgement travels.
		_release_sequence = command.sequence
	if attached or preview:
		if command.is_held(CogitoPlayerCommand.Action.PRIMARY):
			_throw_held = true
		if CogitoPlayerCommand.Action.PRIMARY in command.edges:
			primary_pressed(command.sequence)
	filter_trigger(command)
	if attached and command.has_control and (_release >= 0 or _motion != Vector2.ZERO):
		var intent := Intent.new()
		intent.token = _local_token
		intent.operation = (
			_release as Intent.Operation if _release >= 0 else Intent.Operation.ROTATE
		)
		intent.rotation = _motion if _release < 0 else Vector2.ZERO
		intent.apply_to(command)
		if _release >= 0:
			_release_sequence = command.sequence
			if TRACE.enabled:
				TRACE.event("release_sent", {"op": _release, "seq": command.sequence})
			var avatar: Variant = get_parent().actions.local_avatar()
			avatar.feedback.start(
				intent.key(command.sequence),
				avatar.feedback.Policy.TENTATIVE,
				Callable(),
				_reject_release.bind(_local_token, command.sequence)
			)
	_release = -1
	_motion = Vector2.ZERO


## Consume the primary press as a throw, including the held frames of an automatic weapon.
func primary_pressed(sequence: int) -> void:
	_throw_sequence = sequence
	_throw_held = true
	_release = Intent.Operation.THROW


## Remove the consumed trigger before owner prediction, weapon simulation or command encoding.
func filter_trigger(command: CogitoPlayerCommand) -> void:
	if not _throw_held and command.sequence != _throw_sequence:
		return
	var primary := CogitoPlayerCommand.Action.PRIMARY
	_throw_held = command.is_held(primary)
	command.held &= ~(1 << primary)
	var filtered := PackedByteArray()
	for edge in command.edges:
		if (edge & ~CogitoPlayerCommand.RELEASE) != primary:
			filtered.append(edge)
	command.edges = filtered


func _reject_release(_reason: String, token: int, sequence: int) -> void:
	if TRACE.enabled:
		TRACE.event("release_rejected", {"reason": _reason, "seq": sequence, "token": token})
	if _local_token == token and sequence == _release_sequence:
		_release_sequence = -1


## If all four input copies vanished, a later coherent held checkpoint restores the hold.
func observe_grip(block: NetOwnerState) -> void:
	if _release_sequence < 0 or block.ack < _release_sequence:
		return
	for key in block.records:
		var row := block.records[key]
		if key.y == Grip.WIRE and row.life == _local_token:
			if row.payload[36] == 0:
				_reject_release("Held checkpoint", row.life, _release_sequence)


func reset_input() -> void:
	_sampled = -1
	_throw_sequence = -1
	_throw_held = false
	_release = -1
	_motion = Vector2.ZERO


func drop_input() -> void:
	if _local_token:
		_release = Intent.Operation.DROP


## Commit at the accepted command boundary. Repeated held commands share one outcome.
func consume(peer: int, command: CogitoPlayerCommand) -> void:
	if not command.has_meta(Intent.META):
		return
	var intent: Intent = command.get_meta(Intent.META)
	var avatar: Variant = get_parent().avatar_for(
		get_parent().get_parent().for_peer(peer).player_id
	)
	var key := intent.key(command.sequence)
	if avatar.feedback.has_result(key):
		return
	var grant: Dictionary = _grants.get(peer, {})
	var why := "Grant expired"
	if intent.token == grant.get("token", -1) and command.sequence > int(grant.sequence):
		grant.sequence = command.sequence
		var op: StringName = [&"rotate", &"drop", &"throw"][intent.operation]
		var comp: CogitoCarryableComponent = grant.component
		var spring: Grip
		if comp.has_meta(&"net_contact_grip"):
			spring = comp.get_meta(&"net_contact_grip")
		why = apply_input(peer, intent.token, op, intent.rotation)
		if spring and why.is_empty():
			spring.remember(command, intent)
	get_parent().actions.publish(peer, key, why, command.sequence, avatar.revision)


## Validate ownership and input again at consumption. A consumed grant cannot throw twice.
func apply_input(peer: int, token: int, op: StringName, motion: Vector2) -> String:
	if not multiplayer.is_server() or get_parent().death.reject_dead_input(peer):
		return "Input blocked"
	var grant: Dictionary = _grants.get(peer, {})
	if grant.get("token") != token:
		return "Grant expired"
	var component: CogitoCarryableComponent = grant.component
	var pic := component.player_interaction_component
	if pic.player.is_dead or not pic.player.can_act() or pic.player.network_input_blocked:
		return "Input blocked"
	if op == &"rotate":
		return _rotate(grant, component, pic, motion)
	var why := "Release rejected"
	if motion == Vector2.ZERO and op in [&"throw", &"drop"]:
		var spring: Variant = (
			component.get_meta(&"net_contact_grip")
			if component.has_meta(&"net_contact_grip")
			else null
		)
		if op == &"throw":
			pic.carrying.attempt_throw()
		else:
			pic.carrying.drop_carried_object()
		if spring and not component.is_being_carried:
			spring.flight = Grip.FLIGHT_TICKS
			spring.release_tick = get_parent()._tick
		get_parent().inventory.flush_actor(pic.player)
		if not component.is_being_carried:
			why = ""
	return why


func _rotate(
	grant: Dictionary,
	component: CogitoCarryableComponent,
	pic: PlayerInteractionComponent,
	motion: Vector2
) -> String:
	if (
		not component.enable_manual_rotating
		or not motion.is_finite()
		or motion.length() > MAX_ROTATION_INPUT + 0.00001
	):
		return "Rotation rejected"
	var tick := Engine.get_physics_frames()
	if grant.tick == tick or motion.is_zero_approx():
		return "Rotation already consumed"
	grant.tick = tick
	var intent := Intent.new()
	intent.rotation = motion
	var body: PhysicsBody3D = component.parent_object
	var trial := preload("net_contact_body.gd").new()
	trial.pose = body.global_transform
	trial.turn(
		body.get_rid(), intent.spin(pic.player.get_aim_transform().basis, component.rotation_speed)
	)
	body.global_basis = trial.pose.basis
	return ""


## A movement fallback still advances the validated authority grip.
func follow_authority(component: CogitoCarryableComponent) -> void:
	var spring: Grip = component.get_meta(&"net_contact_grip")
	var pic := component.player_interaction_component
	var actor := pic.player as CogitoPlayerAdvanced
	var exclude: Array[RID] = [actor.get_rid(), component.parent_object.get_rid()]
	component.carry_position = spring.sample_anchor(
		actor,
		actor.global_transform,
		actor.head.position,
		actor.current_command,
		actor.get_aim_transform(),
		actor.get_world_3d().direct_space_state,
		exclude
	)
	if pic.player.is_dead or pic.player.is_sitting:
		component.leave()
		return
	component.parent_object.linear_velocity = spring.drive(
		component.parent_object.global_transform, component.carry_position
	)
	var stretch := component.carry_position.distance_to(component.parent_object.global_position)
	if stretch >= component.drop_distance:
		component.leave()


## Server collision query also works for headless avatars with a disabled targeting ray.
func clamp_anchor(pic: PlayerInteractionComponent, body: PhysicsBody3D, end: Vector3) -> Vector3:
	var eye := pic.player.get_aim_transform().origin
	var query := PhysicsRayQueryParameters3D.create(eye, end)
	query.exclude = [pic.player.get_rid(), body.get_rid()]
	query.collision_mask = pic.interaction_raycast.collision_mask | pic.player.collision_mask
	var hit := pic.get_world_3d().direct_space_state.intersect_ray(query)
	return hit.get("position", end)
