class_name WorldAdmission
extends SessionEndpoint
## Static-world rendezvous. Gameplay replication and player identities belong to later modules.

signal peer_admitted(peer_id: int)

var _admitted := {}


static func open_server(context: SessionContext, request: BootRequest) -> Error:
	var peer := ENetMultiplayerPeer.new()
	peer.set_bind_ip(request.bind)
	var err := peer.create_server(request.port)
	if err == OK:
		install(context, peer)
		print("[network.session] ready port=%d role=%s" % [request.port, request.role])
	return err


static func install(context: SessionContext, peer: MultiplayerPeer) -> WorldAdmission:
	var control := WorldAdmission.new()
	control.name = "Control"
	control.peer_admitted.connect(context.peer_admitted.emit)
	control.game_profile = context._profile
	control.config = {"content_version": context._profile.content_revision}
	if context.role == "client":
		control.profile = {"player_id": ""}
	var api := SceneMultiplayer.new()
	api.server_relay = false
	context.get_tree().set_multiplayer(api, context.get_path())
	context.add_child(control)
	control.attach(api)
	api.multiplayer_peer = peer
	return control


func _accept_hello(peer_id: int, _claim: String) -> void:
	_pending.erase(peer_id)
	_admitted[peer_id] = true
	_receive_admitted.rpc_id(peer_id)
	peer_admitted.emit(peer_id)


@rpc("authority", "call_remote", "reliable", 0)
func _receive_admitted() -> void:
	_admission_ready()


func _peer_disconnected(peer_id: int) -> void:
	_pending.erase(peer_id)
	if _admitted.erase(peer_id):
		(get_parent() as SessionContext).peer_left.emit(peer_id)


func is_admitted(peer_id: int) -> bool:
	return _admitted.has(peer_id)


func _exit_tree() -> void:
	detach()
	_api.multiplayer_peer.close()
	_api.multiplayer_peer = null
	get_tree().set_multiplayer(null, get_parent().get_path())
