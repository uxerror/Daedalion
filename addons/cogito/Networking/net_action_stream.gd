extends Node
## Sender-bound reliable action results. The public avatar stream never calls this endpoint.

const Avatar := preload("net_avatar.gd")
const Source := preload("net_input_source.gd")
const Wield := preload("net_wield.gd")
const Channel := preload("net_command_channel.gd")

var _waiting: Dictionary[int, Array] = {}
var _future := {}
var _claimed := -1


func local_avatar() -> Avatar:
	var actor: CogitoPlayerAdvanced = get_parent().local_actor
	return get_parent().avatar_for(actor.get_meta(&"net_player_id")) if actor else null


func stamp(request: Dictionary) -> Dictionary:
	var avatar := local_avatar()
	if avatar:
		var sequence := avatar.actor.network_action_sequence
		request.sequence = sequence & 0xffffffff if sequence >= 0 else -1
		request.pose_revision = avatar.revision
		request.binding = get_parent().world.binding()
	return request


## UI callbacks between samples have no command dependency (-1).
func schedule(peer: int, request: Dictionary, commit: Callable) -> void:
	var avatar := _for_peer(peer)
	if not avatar or not request.get("sequence") is int or not request.get("pose_revision") is int:
		return
	if not _bound(peer, request):
		return
	var queue: Array = _waiting.get_or_add(peer, [])
	if queue.size() >= Source.WINDOW:
		commit.call(peer, request, "Action queue full")
		return
	queue.append([request, commit, Engine.get_physics_frames()])
	drain(peer, avatar)


func _bound(peer: int, request: Dictionary) -> bool:
	var binding: int = (
		get_parent().world.binding() if peer == 1 else get_parent()._bindings.get(peer, -1)
	)
	return request.get("binding") == binding and get_parent().peer_in_level(peer)


func drain(peer: int, avatar: Avatar) -> void:
	var queue: Array = _waiting.get(peer, [])
	while not queue.is_empty():
		var item: Array = queue.front()
		var req: Dictionary = item[0]
		var reason := ""
		var ack := avatar.actor.last_consumed_sequence
		var seq := Source.unwrap(req.sequence, ack + 1) if req.sequence >= 0 else -1
		if req.get("life") != avatar.lifetime:
			reason = "Stale life"
		elif get_parent().travel.pending.has(avatar.actor.get_meta(&"net_player_id")):
			reason = "Travel"
		elif req.pose_revision != avatar.revision:
			reason = "Stale pose revision"
		elif req.sequence < -1 or req.sequence > 0xffffffff or (req.sequence >= 0 and seq < 0):
			reason = "Invalid action sequence"
		elif seq > ack:
			if Engine.get_physics_frames() - item[2] < Source.WINDOW:
				break
			reason = "Command expired"
		elif avatar.source and seq >= 0 and not avatar.source.consumed(seq):
			reason = "Command expired"
		queue.pop_front()
		item[1].call(peer, req, reason)


## A reliable claim cannot execute a weapon edge. It obtains an explicit superseded
## result if every redundant command copy was lost or the actor stopped sampling.
func claim_command(avatar: Avatar, command: ActorCommand) -> void:
	if command.sequence <= _claimed:
		return
	_claimed = command.sequence
	var edges := PackedByteArray()
	for edge in command.edges:
		if (
			edge
			in [
				LegacyActorInput.wire(&"input_primary"),
				LegacyActorInput.wire(&"equipment_reload"),
				LegacyActorInput.wire(&"equipment_cycle_ammo")
			]
		):
			edges.append(edge)
			if edges.size() == Channel.MAX_EDGES:
				break
	if command.fire_intent and LegacyActorInput.wire(&"input_primary") not in edges:
		edges.append(128 | LegacyActorInput.wire(&"input_primary"))
	if not edges.is_empty():
		_claim.rpc_id(
			1,
			get_parent().world.binding(),
			avatar.lifetime,
			avatar.revision,
			command.sequence & 0xffffffff,
			edges
		)


@rpc("any_peer", "call_remote", "reliable", 2)
func _claim(binding: int, life: int, revision: int, sequence: int, edges: PackedByteArray) -> void:
	if not multiplayer.is_server() or edges.size() > Channel.MAX_EDGES + 1:
		return
	for edge in edges:
		if (
			edge
			not in [
				LegacyActorInput.wire(&"input_primary"),
				LegacyActorInput.wire(&"equipment_reload"),
				LegacyActorInput.wire(&"equipment_cycle_ammo"),
				128 | LegacyActorInput.wire(&"input_primary")
			]
		):
			return
	var req := {
		"binding": binding,
		"life": life,
		"pose_revision": revision,
		"sequence": sequence,
		"edges": edges
	}
	schedule(multiplayer.get_remote_sender_id(), req, _finish_claim)


func _finish_claim(peer: int, req: Dictionary, reason: String) -> void:
	var avatar := _for_peer(peer)
	if not avatar or avatar.lifetime != req.life or avatar.revision != req.pose_revision:
		return
	var sequence := Source.unwrap(req.sequence, avatar.actor.last_consumed_sequence + 1)
	var counts := {}
	for edge: int in req.edges:
		var ordinal: int = counts.get(edge, 32 if edge & 128 else 0)
		counts[edge] = ordinal + 1
		var key := Wield.action_key(edge & 127, sequence, ordinal)
		if not avatar.feedback.has_result(key):
			publish(peer, key, reason if reason else "Command expired", sequence, avatar.revision)


func _for_peer(peer: int) -> Avatar:
	var players := get_parent()
	var record: Dictionary = players.get_parent().for_peer(peer)
	return players.avatar_for(record.get("player_id", ""))


func publish(
	peer: int, key: String, reason: String, sequence: int, revision: int, phase := PackedByteArray()
) -> Dictionary:
	var avatar := _for_peer(peer)
	if (
		not avatar
		or avatar.revision != revision
		or (peer != 1 and not get_parent()._bindings.has(peer))
	):
		return {}
	var status := "accepted" if reason.is_empty() else "rejected"
	if reason in ["Stale life", "Stale pose revision", "Command expired", "Old request", "Travel"]:
		status = "superseded"
	var row := avatar.feedback.seal(key, sequence, get_parent()._tick, status, reason)
	if not phase.is_empty() and not row.has("phase"):
		row.phase = phase
	if peer == 1:
		avatar.feedback.receive([row])
		avatar.feedback.acknowledge(row.serial)
	else:
		_results.rpc_id(peer, get_parent()._bindings[peer], avatar.lifetime, revision, [row])
	return row


@rpc("authority", "call_remote", "reliable", 2)
func _results(binding: int, life: int, revision: int, rows: Array) -> void:
	if binding != get_parent().world.binding():
		return
	var avatar := local_avatar()
	if not avatar or life != avatar.lifetime or revision < avatar.revision:
		return
	if revision > avatar.revision:
		_future.get_or_add(revision, []).append_array(rows)
	else:
		receive(avatar, rows)


func receive(avatar: Avatar, rows: Array) -> void:
	var start := avatar.feedback.delivered
	if _future.has(avatar.revision):
		avatar.feedback.receive(_future[avatar.revision])
	for rev: int in _future.keys():
		if rev <= avatar.revision:
			_future.erase(rev)
	avatar.feedback.receive(rows)
	if start != avatar.feedback.delivered:
		_receipt.rpc_id(1, avatar.lifetime, avatar.revision, avatar.feedback.delivered)


@rpc("any_peer", "call_remote", "reliable", 2)
func _receipt(life: int, revision: int, serial: int) -> void:
	if not multiplayer.is_server():
		return
	var peer := multiplayer.get_remote_sender_id()
	var avatar := _for_peer(peer)
	if avatar and avatar.lifetime == life and avatar.revision == revision:
		if serial <= avatar.feedback.issued:
			avatar.feedback.acknowledge(serial)


func forget(peer: int) -> void:
	_waiting.erase(peer)
	if not multiplayer.is_server():
		_future.clear()
		_claimed = -1
