extends Node
## Level-scoped authoritative physics stream. Motion never advances an interaction revision.

const ReleasePresentation := preload("net_release_presentation.gd")
const SeatMotion := preload("net_seat_motion.gd")
const TIMELINE := preload("net_body_timeline.gd")
const TRACE := preload("net_carry_trace.gd")
const NEAR := 24.0
const INTEREST := 96.0

var _bodies: Dictionary[String, Node3D] = {}
var _previous_poses := {}
var _original := {}
var _visuals := {}
var _presented: Dictionary[String, Transform3D] = {}
## Node-side first-mesh transform and process frame of each presented submission.
var _presented_source: Dictionary[String, Array] = {}
var _private_poses: Dictionary[String, Transform3D] = {}
var _handover: Dictionary[String, Transform3D] = {}
var _releases: Dictionary[String, ReleasePresentation] = {}
var _observers := {}
var _timelines: Dictionary[String, TIMELINE] = {}
var _seed_frame := -1
var _seed_at := {}
var _tick := 0
var _elapsed := 0.0
var _batch_number := 0


## Freeze physical state independently of interest and observer interpolation.
func capture() -> Dictionary:
	var records := {}
	for id in _bodies:
		var body := _bodies[id]
		if body is CogitoDoor or CogitoPersistentId.is_disappearing(body):
			continue
		var row := {"transform": body.transform}
		if body is RigidBody3D:
			row.linear = body.linear_velocity
			row.angular = body.angular_velocity
			row.sleeping = body.sleeping
			row.frozen = body.freeze and not body.has_meta(&"net_carrier")
		if body is NetNpcCorpse:
			var root: Transform3D = body.frame_root()
			row.transform = body.get_parent_node_3d().global_transform.affine_inverse() * root
			row.bones = NetNpcCorpse.Codec.encode(body.bones, root)
			row.sleeping = true
		records[id] = row
	return records


## Restore after runtime bodies are registered, before physics advances.
func restore(records: Dictionary) -> void:
	for id: String in records:
		var body := _bodies.get(id) as Node3D
		if body and not CogitoPersistentId.is_disappearing(body):
			var row: Dictionary = records[id]
			body.transform = row.transform
			if body is NetNpcCorpse:
				if row.has("bones"):
					body.restore_frame(body.global_transform, row.bones)
				else:
					# Old MP4 saves store the box centre. Its skin had this local transform.
					body.transform *= Transform3D(
						Basis(Vector3.RIGHT, -PI / 2), Vector3.BACK * 0.85
					)
			if body is RigidBody3D and row.has("linear"):
				body.freeze = row.get("frozen", body.freeze)
				body.linear_velocity = row.linear
				body.angular_velocity = row.angular
				body.sleeping = row.sleeping
			body.reset_physics_interpolation()


## Register an authored or spawned body before its first observer baseline.
func track(id: String, body: Node3D) -> void:
	if _bodies.has(id):
		return
	_bodies[id] = body
	body.tree_exiting.connect(_untrack.bind(id), CONNECT_ONE_SHOT)
	if not multiplayer.is_server() and (body is RigidBody3D or body is CogitoDoor):
		_visuals[id] = body.find_children("*", "GeometryInstance3D", true, false)
	if not multiplayer.is_server() and body is RigidBody3D:
		_original[id] = [
			body.freeze, body.freeze_mode, body.contact_monitor, body.is_physics_processing()
		]
		body.set_meta(&"cogito_replica_moving", false)
		body.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		body.freeze = true
		body.contact_monitor = false
		body.set_physics_process(false)


func _untrack(id: String) -> void:
	var body := _bodies[id]
	if body.tree_exiting.is_connected(_untrack.bind(id)):
		body.tree_exiting.disconnect(_untrack.bind(id))
	if _visuals.has(id):
		_present_rigid(id, body.global_transform)
		_visuals.erase(id)
		_presented.erase(id)
		_presented_source.erase(id)
	if _original.has(id):
		var rigid := body as RigidBody3D
		var old: Array = _original[id]
		rigid.remove_meta(&"cogito_replica_moving")
		rigid.freeze_mode = old[1]
		rigid.freeze = old[0]
		rigid.contact_monitor = old[2]
		rigid.set_physics_process(old[3])
		_original.erase(id)
	for seen: Dictionary in _observers.values():
		seen.erase(id)
	_private_poses.erase(id)
	_releases.erase(id)
	_handover.erase(id)
	_previous_poses.erase(id)
	_bodies.erase(id)
	_timelines.erase(id)


## Restore authored simulation settings if the level survives session shutdown.
func clear() -> void:
	for id: String in _bodies.keys():
		_untrack(id)
	_observers.clear()
	_seed_at.clear()
	_seed_frame = -1


## A new level subscription needs fresh interest baselines, even for sleeping bodies.
func forget(peer: int) -> void:
	_seed_at.erase(peer)
	_observers.erase(peer)


## Retry a missing nearby baseline from the ordinary live command loop.
func request_seeds(requests: Dictionary) -> void:
	var frame := Engine.get_physics_frames()
	if frame < _seed_frame:
		return
	var room := get_parent()
	var keys := requests.keys()
	keys.sort()
	keys.resize(mini(4, keys.size()))
	_request_seeds.rpc_id(1, room.world.binding(), PackedInt32Array(keys))
	requests.clear()
	_seed_frame = frame + 12


@rpc("any_peer", "call_remote", "unreliable_ordered", 1)
func _request_seeds(binding: int, handles: PackedInt32Array) -> void:
	var room := get_parent()
	var peer := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or handles.size() > 4 or not room.peer_in_level(peer):
		return
	if room._bindings.get(peer, -1) != binding or room._tick < int(_seed_at.get(peer, -1)):
		return
	_seed_at[peer] = room._tick + 12
	var actor: Node3D = room.avatar_for(room._session.for_peer(peer).player_id).actor
	var seen: Dictionary = _observers.get(peer, {})
	for key in handles:
		var proxy: Variant = room.world.contact_space.handles.get(key)
		if proxy and actor.global_position.distance_squared_to(proxy.source.global_position) <= 16:
			seen.erase(room.world.entities.id_for(proxy.source))


## Collect once per tick, then send one filtered batch per interested connection.
func advance(delta: float, players: Dictionary, peers: Array[int]) -> void:
	_tick = get_parent()._tick
	_elapsed += delta
	if _elapsed + 0.000001 < 0.05:
		return
	_elapsed = maxf(0, _elapsed - 0.05)
	_batch_number += 1
	if peers.is_empty():
		return
	var samples := {}
	for id in _bodies:
		var body := _bodies[id]
		var rigid := body as RigidBody3D
		var driven := body.has_meta(&"net_driver")
		var rest: bool = not driven and (rigid == null or rigid.freeze or rigid.sleeping)
		var pose := body.global_transform
		if body is NetNpcCorpse:
			pose = body.frame_root()
			rest = body.resting
		var nearby := false
		for point: Vector3 in players.values():
			if point.distance_squared_to(pose.origin) <= NEAR * NEAR:
				nearby = true
				break
		var linear := rigid.linear_velocity if rigid and not rest else Vector3.ZERO
		var angular := rigid.angular_velocity if rigid and not rest else Vector3.ZERO
		if driven:
			var driver: CogitoVehicle = body.get_meta(&"net_driver")
			if SeatMotion.predicts_vehicle(driver):
				linear = driver.velocity
				angular = CogitoVehicle.parent_basis(body).y.normalized() * driver.rotation_momentum
		if body is CogitoNPC or body is CogitoDoor:
			var previous: Transform3D = _previous_poses.get(id, pose)
			rest = pose.is_equal_approx(previous)
			if not rest:
				linear = (
					body.get_real_velocity()
					if body is CogitoNPC
					else ((pose.origin - previous.origin) / 0.05)
				)
			_previous_poses[id] = pose
		samples[id] = [pose, linear, angular, rest, nearby or driven]
	var entities: Variant = get_parent().world.entities
	for peer in peers:
		var session := get_parent().get_parent()
		get_parent().npcs.publish(peer, players[peer], session.for_peer(peer).player_id)
		var batch := batch_for(peer, players[peer], samples)
		if batch.rows.is_empty():
			continue
		if batch.reliable:
			_baselines.rpc_id(
				peer, entities.level_key, get_parent()._bindings[peer], _tick, batch.rows
			)
		else:
			_motion.rpc_id(
				peer, entities.level_key, get_parent()._bindings[peer], _tick, batch.rows
			)


## Build current interest, including stationary transforms moved by scripts or snap slots.
func batch_for(peer: int, viewer: Vector3, samples: Dictionary) -> Dictionary:
	var seen: Dictionary = _observers.get_or_add(peer, {})
	var rows := []
	var reliable := false
	for id: String in samples:
		var sample: Array = samples[id]
		var pose: Transform3D = sample[0]
		if viewer.distance_squared_to(pose.origin) > INTEREST * INTEREST:
			seen.erase(id)
			continue
		var last: Array = seen.get(id, [])
		var rest: bool = sample[3]
		var reset := last.is_empty()
		var corpse := _bodies.get(id) as NetNpcCorpse
		var npc := _bodies.get(id) as CogitoNPC
		var hull_bits := 0
		if npc and npc.collision_layer and npc.has_meta(&"cogito_actor_profile"):
			hull_bits = preload("net_actor_hulls.gd").active_shapes(npc)
		if (
			not reset
			and rest
			and last[1]
			and pose.is_equal_approx(last[0])
			and last[3] == hull_bits
		):
			continue
		if not reset and not rest and not sample[4] and _batch_number % 4:
			if corpse:
				# Even a wake shorter than the far cadence needs a final joint pose.
				last[1] = false
			continue
		var entry_tick: int = _tick if reset else last[2]
		seen[id] = [pose, rest, entry_tick, hull_bits]
		reset = reset or rest
		reliable = reliable or reset
		var row := [id, pose, sample[1], sample[2], reset, entry_tick, rest]
		if corpse:
			if sample.size() == 5:
				sample.append(NetNpcCorpse.Codec.encode(corpse.bones, pose))
			row.append(sample[5])
		elif npc:
			row.append(hull_bits)
		rows.append(row)
	return {"rows": rows, "reliable": reliable}


@rpc("authority", "call_remote", "reliable", 2)
func _baselines(key: String, binding: int, tick: int, rows: Array) -> void:
	_receive(key, binding, tick, rows)


@rpc("authority", "call_remote", "unreliable", 1)
func _motion(key: String, binding: int, tick: int, rows: Array) -> void:
	_receive(key, binding, tick, rows)


func _receive(key: String, binding: int, tick: int, rows: Array) -> void:
	var world: Node = get_parent().world
	if binding != world.binding() or world.entities.epoch <= 0 or key != world.entities.level_key:
		return
	for row: Array in rows:
		var id: String = row[0]
		if not _bodies.has(id):
			var door := world.entities.live_object(id) as CogitoDoor
			if not door or door.net_support:
				continue
			track(id, door)
		if not _timelines.has(id):
			_timelines[id] = TIMELINE.new()
		if _bodies[id] is CogitoNPC:
			if row.size() != 8 or not row[7] is int or tick <= _timelines[id].tick:
				continue
			_bodies[id].network_state.motion(row[2])
		var corpse := _bodies[id] as NetNpcCorpse
		if corpse:
			if tick <= _timelines[id].tick or row.size() != 8:
				continue
			var bytes: PackedByteArray = row[7]
			if bytes.size() != corpse.bones.size() * NetNpcCorpse.Codec.STRIDE:
				continue
		if tick <= _timelines[id].tick:
			continue
		world.observe_tick(tick)
		if _bodies[id] is CogitoNPC:
			var npc := _bodies[id] as CogitoNPC
			world.contact_space.actors.observe(
				npc, tick, row[1], row[2], row[7], row[5] != _timelines[id]._entry_tick
			)
		if _original.has(id):
			world.contact_space.observe(
				_bodies[id],
				tick,
				row[1],
				row[2],
				row[3],
				row[6],
				row[5] != _timelines[id]._entry_tick
			)
			var moving: bool = (
				not row[6]
				and (row[2].length_squared() > 0.0001 or row[3].length_squared() > 0.0001)
			)
			_bodies[id].set_meta(&"cogito_replica_moving", moving)
			_bodies[id].global_transform = row[1]
		if row[5] != _timelines[id]._entry_tick:
			_releases.erase(id)
		var snap := _timelines[id].push(tick, row)
		if corpse:
			var joints: Array = _timelines[id]._frames.back()[4]
			for index in corpse.bones.size():
				var bone := corpse.bones[index]
				if bone.has_meta(&"cogito_contact"):
					world.contact_space.observe(
						bone, tick, row[1] * joints[index], Vector3.ZERO, Vector3.ZERO, row[6], snap
					)
		if TRACE.is_focused(id):
			TRACE.event(
				"receive",
				{
					"id": id,
					"tick": tick,
					"pos": TRACE.vec(row[1].origin),
					"vel": TRACE.vec(row[2]),
					"snap": snap,
					"rest": row[6]
				}
			)
		if snap:
			_handover.erase(id)
			if corpse:
				_timelines[id].snap_corpse(corpse)
				corpse.reset_physics_interpolation()
				continue
			if not _bodies[id] is CogitoDoor:
				_bodies[id].global_transform = row[1]
				_bodies[id].reset_physics_interpolation()
			if _visuals.has(id):
				_present_rigid(id, _private_poses.get(id, row[1]))


## Apply client presentation only. Gameplay collisions keep their server geometry.
func present(render_tick: float, delta := 1.0 / 60) -> void:
	for id in _timelines:
		if TRACE.enabled and TRACE.pending_body == _bodies[id]:
			TRACE.focus(id)
			TRACE.pending_body = null
		var dragged := _bodies[id] as NetNpcCorpse
		var was_dragged := dragged and dragged.corrected_bone >= 0
		if was_dragged:
			dragged.corrected_bone = -1
		if _present_owner_drive(id) or _present_owner_grip(id):
			if TRACE.enabled:
				TRACE.focus(id)
				_trace(
					id, "owner", _private_poses.get(id, _bodies[id].global_transform), render_tick
				)
			if dragged:
				dragged.lead = _owner_lead(render_tick)
				_timelines[id].pose(render_tick, Engine.physics_ticks_per_second, dragged)
			continue
		if _releases.has(id) and _present_release(id, render_tick, delta):
			continue
		if dragged and _timelines[id].resting and (was_dragged or dragged.shift != Vector3.ZERO):
			_timelines[id].snap_corpse(dragged)
		if _timelines[id].resting and _private_poses.erase(id) and _visuals.has(id):
			_present_rigid(id, _bodies[id].global_transform)
		if TRACE.enabled and _timelines[id].resting:
			_trace(id, "timeline", _bodies[id].global_transform, render_tick)
		if _timelines[id].tick >= 0 and not _timelines[id].resting:
			var corpse := _bodies[id] as NetNpcCorpse
			var pose := _timelines[id].pose(render_tick, Engine.physics_ticks_per_second, corpse)
			if _visuals.has(id):
				if _private_poses.has(id):
					_handover[id] = pose.affine_inverse() * _private_poses[id]
					_private_poses.erase(id)
					if TRACE.enabled:
						TRACE.event(
							"handover_start",
							{"id": id, "offset": TRACE.vec(_handover[id].origin), "rt": render_tick}
						)
				var source := "handover" if _handover.has(id) else "timeline"
				if _handover.has(id):
					var offset := _handover[id]
					pose *= offset
					_handover[id] = Transform3D.IDENTITY.interpolate_with(offset, exp(-delta * 24))
					if _handover[id].is_equal_approx(Transform3D.IDENTITY):
						_handover.erase(id)
				_present_rigid(id, pose)
				if TRACE.enabled:
					_trace(id, source, pose, render_tick)
			elif not corpse:
				_bodies[id].global_transform = pose


## Owner travel between its authority frame at the presented tick and its predicted pose.
func _owner_lead(render_tick: float) -> Vector3:
	var room := get_parent()
	var actor: CogitoPlayerAdvanced = room.local_actor
	var avatar: Variant = room.avatar_for(actor.get_meta(&"net_player_id", ""))
	if not avatar or not avatar.timeline or avatar.timeline.latest().is_empty():
		return Vector3.ZERO
	var frame: Dictionary = avatar.timeline.at_tick(render_tick, Engine.physics_ticks_per_second)
	var travel: Vector3 = actor.position - frame.position
	var parent := actor.get_parent_node_3d()
	return parent.global_basis * travel if parent and not actor.top_level else travel


## The private grant can end between render frames, including a server-side distance drop.
func released_owner(id: String, stamp: int) -> void:
	if _private_poses.has(id) and _bodies[id] is RigidBody3D and _timelines.has(id):
		if not _releases.has(id):
			_releases[id] = ReleasePresentation.new()
		_releases[id].release_tick = stamp


func _present_release(id: String, render_tick: float, delta: float) -> bool:
	var line := _timelines[id]
	var actor: CogitoPlayerAdvanced = get_parent().local_actor
	var body := _bodies[id] as RigidBody3D
	var holder: String = get_parent().world.holders.get(id, "")
	if (
		not actor
		or not actor.owner_prediction
		or (holder and holder != actor.get_meta(&"net_player_id"))
	):
		_releases.erase(id)
		return false
	var prediction := actor.owner_prediction
	var view := _releases[id]
	var last: Transform3D = _private_poses.get(id, body.global_transform)
	# A reliable final pose may share the release tick. Motion at that tick can still
	# contain the held velocity, before Jolt integrates the impulse.
	var waiting := (
		line.tick <= view.release_tick and not (line.resting and line.tick == view.release_tick)
	)
	if not view.flight and waiting:
		_present_rigid(id, last)
		if TRACE.enabled:
			_trace(id, "release", last, render_tick)
		return true
	if (line.resting and not waiting) or not prediction.baseline:
		_releases.erase(id)
		_private_poses.erase(id)
		_present_rigid(id, body.global_transform)
		if TRACE.enabled:
			_trace(id, "timeline", body.global_transform, render_tick)
		return true
	var owner_tick := float(prediction.baseline.tick + prediction.newest - prediction.baseline.ack)
	owner_tick = float(view.flight.current_tick()) if view.flight else owner_tick - 1.0
	owner_tick += Engine.get_physics_interpolation_fraction()
	if view.last_private_tick < 0:
		view.last_private_tick = owner_tick - 1
	_private_poses.erase(id)
	var proxy: RID = get_parent().world.contact_space.proxy_rid(body.get_rid())
	var pose := view.pose(line, body, proxy, owner_tick, render_tick, delta, last)
	if view.finished(render_tick):
		_releases.erase(id)
		return false
	_present_rigid(id, pose)
	if TRACE.enabled:
		_trace(id, "release", pose, render_tick)
	return true


func _trace(id: String, source: String, pose: Transform3D, render_tick: float) -> void:
	var timeline := _timelines[id]
	var detail := {
		"rt": snappedf(render_tick, 0.01),
		"disp": TRACE.vec(pose.origin),
		"body": TRACE.vec(_bodies[id].global_position),
		"tl": timeline.tick,
		"rest": timeline.resting,
		"tl_disp": snappedf(timeline.displayed_tick, 0.01),
		"ho": snappedf(_handover[id].origin.length(), 0.0001) if _handover.has(id) else 0.0,
	}
	var actor: CogitoPlayerAdvanced = get_parent().local_actor
	if actor and actor.camera:
		detail.cam = TRACE.vec(actor.camera.global_position)
		detail.look = TRACE.vec(-actor.camera.global_basis.z)
		var prediction := actor.owner_prediction
		if prediction and prediction.solver.room.contact_set:
			var grip: Variant = prediction.solver.room.contact_set.grip
			if grip:
				detail.flight = grip.flight
				detail.token = grip.token
	TRACE.frame(id, source, detail)


func seat_pose(seat: CogitoSittable) -> Transform3D:
	var target := SeatMotion.target(seat)
	var id: String = get_parent().world.entities.id_for(target)
	if _bodies.has(id):
		return displayed_rigid_pose(id, seat.sit_position_node)
	return seat.sit_position_node.global_transform


func _present_owner_drive(id: String) -> bool:
	var actor: CogitoPlayerAdvanced = get_parent().local_actor
	if not actor or not actor.owner_prediction or not actor.current_seat is CogitoVehicle:
		return false
	var pose: Variant = actor.owner_prediction.driven_pose(_bodies[id])
	if pose == null:
		return false
	if _visuals.has(id):
		_releases.erase(id)
		_handover.erase(id)
		_private_poses[id] = pose
		_present_rigid(id, pose)
	else:
		_bodies[id].global_transform = pose
	return true


func _present_owner_grip(id: String) -> bool:
	var room := get_parent()
	var actor: CogitoPlayerAdvanced = room.local_actor
	if not actor or not actor.owner_prediction or not actor.owner_prediction.active:
		return false
	var contacts := actor.owner_prediction.solver.room.contact_set
	if not contacts or not contacts.grip or not is_instance_valid(contacts.grip.component):
		return false
	var grip := contacts.grip
	# A checkpoint can assign this preview its token before the reliable grant arrives.
	var pending := actor.owner_prediction.solver.pending_grip
	var awaiting_grant: bool = not room.carry._local_token and grip.component == pending
	if (
		(not grip.flight and grip.token != room.carry._local_token and not awaiting_grant)
		or (not grip.token and grip.component != pending)
	):
		return false
	var prop := grip.component.get_parent()
	var corpse := _bodies[id] as NetNpcCorpse
	var bone := corpse.bones.find(prop) if corpse and prop is PhysicalBone3D else -1
	var holder: String = room.world.holders.get(id, "")
	if (
		(prop != _bodies[id] and bone < 0)
		or (holder and holder != actor.get_meta(&"net_player_id"))
	):
		return false
	var state := contacts.members[grip.handle]
	var pose := state.pose
	if not grip.flight:
		var sampled := actor.owner_prediction.solver.sampled_eye
		# The camera can turn between physics ticks. The body only turns towards that
		# new marker when the spring next runs. Keep camera translation on restore.
		var shift := actor.camera.global_position - sampled.origin
		pose.origin = state.display_origin(contacts.space.handles[grip.handle].rid, shift)
	if corpse:
		corpse.corrected_bone = bone
	else:
		if grip.flight:
			if not _releases.has(id):
				_releases[id] = ReleasePresentation.new()
			var prediction := actor.owner_prediction
			if prediction.baseline:
				var at := prediction.baseline.tick + prediction.newest - prediction.baseline.ack
				var view := _releases[id]
				var proxy := contacts.space.handles[grip.handle].rid
				if not view.flight and proxy.is_valid():
					view.flight = ReleasePresentation.Flight.new(prop, proxy, at, state)
				view.last_private_tick = at
				if view.release_tick < 0:
					view.release_tick = at - (grip.FLIGHT_TICKS - grip.flight)
				# A released body can start inside Jolt's resting-contact slop. The free
				# sweep stops there. Its running private flight can resolve the contact.
				if view.flight and (state.blocked or view.tick >= 0):
					return false
		else:
			_releases.erase(id)
		_handover.erase(id)
		_private_poses[id] = pose
		_present_rigid(id, pose)
	return true


## Recover the grip frame from the first mesh's submitted rendering transform.
## Its Node3D transform still follows the snapped collider.
func displayed_rigid_pose(id: String, attachment: Node3D = null) -> Transform3D:
	var body := _bodies[id]
	var point := attachment if attachment else body
	if not _presented.has(id):
		return point.global_transform
	var mesh: GeometryInstance3D = _visuals[id][0]
	return _presented[id] * (mesh.global_transform.affine_inverse() * point.global_transform)


## [frame, world correction] from the collider to the mesh pose last submitted, or null.
## A collider move since submission made Godot resubmit the node pose, so it voids the pair.
func display_offset(id: String) -> Variant:
	if not _presented_source.has(id) or not _visuals.has(id):
		return null
	var mesh: GeometryInstance3D = _visuals[id][0]
	if not is_instance_valid(mesh) or not mesh.is_inside_tree():
		return null
	var source: Transform3D = _presented_source[id][0]
	if not mesh.global_transform.is_equal_approx(source):
		return null
	return [_presented_source[id][1], _presented[id] * source.affine_inverse()]


## Observed spring offset in the remote holder's presented marker frame.
## A missing or local holder has no remote attachment in this room.
func observed_grip(id: String, attachment: Node3D = null) -> Variant:
	var room := get_parent()
	var holder_id: String = room.world.holders.get(id, "")
	var holder: Variant = room.avatar_for(holder_id)
	if not holder or not holder.timeline or holder.actor.is_local_presentation:
		return null
	if not _timelines.has(id) or not _visuals.has(id):
		return null
	var marker: Node3D = holder.actor.player_interaction_component.carryable_position
	if not marker:
		return null
	return marker.global_transform.affine_inverse() * displayed_rigid_pose(id, attachment)


func _present_rigid(id: String, pose: Transform3D) -> void:
	var offset := pose * _bodies[id].global_transform.affine_inverse()
	for mesh: GeometryInstance3D in _visuals[id]:
		if is_instance_valid(mesh) and mesh.is_inside_tree():
			mesh.force_update_transform()
			var displayed := offset * mesh.global_transform
			_submit_mesh(mesh, displayed)
			if mesh == _visuals[id][0]:
				_presented[id] = displayed
				_presented_source[id] = [mesh.global_transform, Engine.get_process_frames()]


func _submit_mesh(mesh: GeometryInstance3D, displayed: Transform3D) -> void:
	RenderingServer.instance_set_transform(mesh.get_instance(), displayed)


## Publish a live sound selected by the registered body's authored ImpactSounds component.
func impact(body: Node3D, sound: ImpactSounds) -> void:
	var entities: Variant = get_parent().world.entities
	var id: String = entities.id_for(body)
	for peer: int in get_parent().observers():
		if _observers.get(peer, {}).has(id):
			_sound.rpc_id(peer, entities.level_key, entities.epoch, id, body.get_path_to(sound))


@rpc("authority", "call_remote", "reliable", 2)
func _sound(key: String, epoch: int, id: String, path: NodePath) -> void:
	if get_parent().world.entities.matches(key, epoch) and _bodies.has(id):
		var sound := _bodies[id].get_node_or_null(path) as ImpactSounds
		if sound and sound.audio_stream_player_3d:
			sound.audio_stream_player_3d.play()
