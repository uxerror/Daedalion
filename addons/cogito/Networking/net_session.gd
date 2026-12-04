extends SessionEndpoint
## Online-only endpoint. All control messages use reliable channel zero on both branches.

signal joined(player_id: String)
signal left(player_id: String)
const NetConfig := preload("net_config.gd")
const Identity := preload("net_identity.gd")
var identity: Identity
var scope: String
var local_id := ""
var _by_peer := {}
var _by_id := {}


## Applies the same provider and roster rules to the listen host's local connection.
func admit_host() -> Error:
	var nonce := Crypto.new().generate_random_bytes(32)
	var claim: String = profile.player_id
	var reply := identity.respond(profile, nonce, not identity.is_known(claim))
	local_id = identity.authenticate(claim, nonce, reply)
	if local_id.is_empty() or identity.save_client(scope, profile, local_id) != OK:
		return ERR_CANT_CREATE
	_client_deadline = 0
	_watchdog.stop()
	_add_player(local_id, 1, config.display_name)
	return OK


## Returns detached records so callers cannot mutate admission state.
func records() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for record: Dictionary in _by_peer.values():
		result.append(record.duplicate())
	return result


## Looks up the identity bound to this live connection.
func for_peer(peer_id: int) -> Dictionary:
	return _by_peer.get(peer_id, {}).duplicate()


## Looks up the current connection for a durable identity.
func for_id(player_id: String) -> Dictionary:
	return _by_id.get(player_id, {}).duplicate()


func _schema_digest() -> String:
	return (
		JSON
		. stringify(
			[
				game_profile.simulation_digest,
				DemoActorInput.layout().simulation_digest,
				NetOwnerState.VERSION,
				NetOwnerState.Profile.SCHEMA,
				NetOwnerState.Profile.WIRE_IDS
			]
		)
		. sha256_text()
	)


func _accept_hello(peer_id: int, claim: String) -> void:
	var pending: Dictionary = _pending[peer_id]
	pending.claim = claim
	pending.nonce = Crypto.new().generate_random_bytes(32)
	_challenge.rpc_id(peer_id, pending.nonce, not identity.is_known(claim))


@rpc("authority", "call_remote", "reliable", 0)
func _challenge(nonce: PackedByteArray, enrolling: bool) -> void:
	if local_id.is_empty() and nonce.size() == 32:
		_answer.rpc_id(1, identity.respond(profile, nonce, enrolling), config.display_name)


@rpc("any_peer", "call_remote", "reliable", 0)
func _answer(reply: Dictionary, display_name: String) -> void:
	var sender := _api.get_remote_sender_id()
	var pending: Dictionary = _pending.get(sender, {})
	if not _api.is_server() or not pending.has("nonce") or pending.has("rejected"):
		return
	if not NetConfig.valid_display_name(display_name):
		_reject(sender, "Name rejected")
		return
	var id := identity.authenticate(pending.claim, pending.nonce, reply)
	if id.is_empty():
		_reject(sender, "Identity verification failed")
		return
	if _by_id.has(id):
		# The host's own identity never moves to a remote peer.
		if _by_id[id].peer_id == 1:
			_reject(sender, "Identity already connected")
			return
		_replace(_by_id[id].peer_id)
	if _by_peer.size() >= config.max_players:
		_reject(sender, "Server full")
		return
	_pending.erase(sender)
	var record := {"player_id": id, "peer_id": sender, "display_name": display_name.left(64)}
	for peer_id: int in _by_peer:
		if peer_id != 1:
			_player_added.rpc_id(peer_id, record)
	var snapshot := records()
	snapshot.append(record)
	_welcome.rpc_id(sender, id, snapshot)
	_add_player(id, sender, record.display_name)


@rpc("authority", "call_remote", "reliable", 0)
func _welcome(id: String, snapshot: Array[Dictionary]) -> void:
	if not local_id.is_empty():
		return
	if identity.save_client(scope, profile, id) != OK:
		failed.emit("Cannot save client identity")
		return
	local_id = id
	for record: Dictionary in snapshot:
		_add_player(record.player_id, record.peer_id, record.display_name)
	_admission_ready()


@rpc("authority", "call_remote", "reliable", 0)
func _player_added(record: Dictionary) -> void:
	_add_player(record.player_id, record.peer_id, record.display_name)


func _add_player(id: String, peer_id: int, display_name: String) -> void:
	var record := {"player_id": id, "peer_id": peer_id, "display_name": display_name.left(64)}
	_by_peer[peer_id] = record
	_by_id[id] = record
	joined.emit(id)


func _peer_disconnected(peer_id: int) -> void:
	_pending.erase(peer_id)
	if not _api.is_server() or not _by_peer.has(peer_id):
		return
	var id: String = _by_peer[peer_id].player_id
	for other: int in _by_peer:
		if other != 1 and other != peer_id and _is_connected(other):
			_player_removed.rpc_id(other, id)
	_player_removed(id)


## A login that proved the same key replaces the older session. After a client crash the
## transport keeps the old peer until its timeout, which would otherwise lock the player out.
## The old peer leaves the roster at once; like a rejection, its transport closes after the
## reason has had time to arrive (an immediate ENet disconnect drops the queued RPC).
func _replace(stale: int) -> void:
	expire_peer(stale, "Signed in from another session")


## Remove an admitted connection through the ordinary reconnect/takeover path.
func expire_peer(stale: int, reason: String) -> void:
	_peer_disconnected(stale)
	_reject(stale, reason)
	_watchdog.start()


## RTT and one-way jitter in seconds, from the server transport.
func shot_delay(peer_id: int) -> Vector2:
	var peer := _api.multiplayer_peer
	if peer_id == 1:
		return Vector2.ZERO
	if peer.has_method("shot_delay"):
		return peer.call("shot_delay", peer_id)
	if peer is ENetMultiplayerPeer:
		var link: ENetPacketPeer = peer.get_peer(peer_id)
		if link:
			return Vector2(
				link.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME) * 0.001,
				link.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME_VARIANCE) * 0.0005
			)
	return Vector2.ZERO


# Peers leaving at the same moment may still be listed while their transport is closing.
func _is_connected(peer_id: int) -> bool:
	if not peer_id in _api.get_peers():
		return false
	var enet := _api.multiplayer_peer as ENetMultiplayerPeer
	if enet:
		var packet_peer := enet.get_peer(peer_id)
		return packet_peer != null and packet_peer.get_state() == ENetPacketPeer.STATE_CONNECTED
	return true


@rpc("authority", "call_remote", "reliable", 0)
func _player_removed(id: String) -> void:
	if _by_id.has(id):
		_by_peer.erase(_by_id[id].peer_id)
		_by_id.erase(id)
		left.emit(id)
