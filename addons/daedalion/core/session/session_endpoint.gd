@abstract class_name SessionEndpoint
extends Node
## Reliable admission control shared by the static world and the legacy identity endpoint.

signal ready_for_play
signal failed(reason: String)
signal rejected(peer_id: int, reason: String)
signal admission_difference(detail: String)

const PROTOCOL_VERSION := 30
const HANDSHAKE_MS := 10000
const THROTTLE_INTERVAL_MS := 5000

var game_profile: ResolvedProfile
var config: Dictionary
var profile: Dictionary
var _api: SceneMultiplayer
var _pending := {}
var _watchdog: Timer
var _client_deadline := 0


## Connects to the branch's API before its transport starts emitting events.
func attach(api: SceneMultiplayer) -> void:
	_api = api
	_api.peer_connected.connect(_peer_connected)
	_api.peer_disconnected.connect(_peer_disconnected)
	_api.connected_to_server.connect(_connected)
	_api.connection_failed.connect(_connection_failed)
	_api.server_disconnected.connect(_server_disconnected)
	_watchdog = Timer.new()
	_watchdog.wait_time = 0.25
	add_child(_watchdog)
	_watchdog.timeout.connect(_check_deadlines)
	if not profile.is_empty():
		_client_deadline = Time.get_ticks_msec() + HANDSHAKE_MS
		_watchdog.start()


## Detaches callbacks before replacing the peer, including on a failed handshake.
func detach() -> void:
	_api.peer_connected.disconnect(_peer_connected)
	_api.peer_disconnected.disconnect(_peer_disconnected)
	if _api.connected_to_server.is_connected(_connected):
		_api.connected_to_server.disconnect(_connected)
	_api.connection_failed.disconnect(_connection_failed)
	_api.server_disconnected.disconnect(_server_disconnected)
	_watchdog.stop()


func _peer_connected(peer_id: int) -> void:
	if _api.is_server():
		_disable_throttle(peer_id)
		_pending[peer_id] = {"deadline": Time.get_ticks_msec() + HANDSHAKE_MS}
		_watchdog.start()


func _connected() -> void:
	_disable_throttle(1)
	_hello.rpc_id(
		1, PROTOCOL_VERSION, config.content_version, profile.get("player_id", ""), _schema_digest()
	)


func _schema_digest() -> String:
	return game_profile.admission_digest()


func _admission_ready() -> void:
	_watchdog.stop()
	ready_for_play.emit()


static func version_error(protocol: int, content: String, expected: String) -> String:
	if protocol != PROTOCOL_VERSION:
		return "Protocol version mismatch"
	if content != expected:
		return "Content version mismatch"
	return ""


@rpc("any_peer", "call_remote", "reliable", 0)
func _hello(protocol: int, content: String, claim: String, schema := "") -> void:
	var sender := _api.get_remote_sender_id()
	if not _api.is_server() or not _pending.has(sender):
		return
	var pending: Dictionary = _pending[sender]
	if pending.has("nonce") or pending.has("rejected"):
		return
	var reason := version_error(protocol, content, config.content_version)
	if not reason.is_empty():
		_reject(sender, reason)
	elif not game_profile.is_valid() or schema != _schema_digest():
		_reject(sender, "Simulation schema mismatch", AdmissionManifest.describe(game_profile))
	elif claim.length() > 256:
		_reject(sender, "Invalid identity")
	else:
		_accept_hello(sender, claim)


@abstract func _accept_hello(peer_id: int, claim: String) -> void

@abstract func _peer_disconnected(peer_id: int) -> void


# ENet's default packet throttle randomly discards unreliable sends while RTT
# jitters, dropping whole runs of commands and snapshots that redundancy and
# interpolation cannot recover. Pacing is the game's job: never throttle.
func _disable_throttle(peer_id: int) -> void:
	var enet := _api.multiplayer_peer as ENetMultiplayerPeer
	var packet_peer := enet.get_peer(peer_id) if enet else null
	if packet_peer:
		packet_peer.throttle_configure(
			THROTTLE_INTERVAL_MS, ENetPacketPeer.PACKET_THROTTLE_SCALE, 0
		)


func _reject(peer_id: int, reason: String, manifest := {}) -> void:
	_pending[peer_id] = {"rejected": true, "deadline": Time.get_ticks_msec() + 2000}
	if manifest.is_empty():
		_denied.rpc_id(peer_id, reason)
	else:
		_denied.rpc_id(peer_id, reason, manifest)
	rejected.emit(peer_id, reason)


@rpc("authority", "call_remote", "reliable", 0)
func _denied(reason: String, manifest := {}) -> void:
	_watchdog.stop()
	print("[network.session] admission_denied reason=", JSON.stringify(reason))
	for difference in AdmissionManifest.differences(game_profile, manifest):
		print("[network.session] admission_difference detail=", JSON.stringify(difference))
		admission_difference.emit(difference)
	failed.emit(reason)


func _check_deadlines() -> void:
	var now := Time.get_ticks_msec()
	if not _api.is_server():
		if now >= _client_deadline:
			failed.emit("Handshake timed out")
		return
	for peer_id: int in _pending.keys():
		var pending: Dictionary = _pending[peer_id]
		if now < pending.deadline:
			continue
		if pending.has("rejected"):
			_pending.erase(peer_id)
			_api.disconnect_peer(peer_id)
		else:
			_reject(peer_id, "Handshake timed out")
	if _pending.is_empty():
		_watchdog.stop()


func _connection_failed() -> void:
	failed.emit("Connection failed")


func _server_disconnected() -> void:
	failed.emit("Server disconnected")
