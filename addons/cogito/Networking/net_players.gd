extends Node
## Reliable level-ready baseline and spawn endpoint. Roster removal is the reliable despawn.
## Using the session path lets slow loaders receive their baseline after their level exists.

## The local controller has its initial pose, or has been removed.
signal local_changed(actor: CogitoPlayer)

const Attributes := preload("net_attributes.gd")
const COMBAT := preload("net_combat_events.gd")
const PROJECTILES := preload("net_projectiles.gd")
const PROFILE := preload("net_wield_profile.gd")
const STOCK := preload("net_stock.gd")
const INVENTORY := preload("net_inventory.gd")
const CONTAINERS := preload("net_containers.gd")
const SPAWNER := preload("net_spawner.gd")
const INTERACTIONS := preload("net_interactions.gd")
const Persistence := preload("net_persistence.gd")
const WORLD := preload("net_world_state.gd")
const SESSION := preload("net_session.gd")
const AVATAR := preload("net_avatar.gd")
const CHANNEL := preload("net_command_channel.gd")
const SNAPSHOT := preload("net_snapshot.gd")

## Optional game spawn transform selector, supplied by the facade.
var spawn_policy: Callable
## Owned only by a persistent server session.
var persistence: Persistence
## Shared default for NPCs without an authored policy.
var npc_target_policy := CogitoNpcTargetPolicy.new()
## Number of snapshot broadcasts per second.
var snapshot_hz := 25
## Sender-side packet policy. A custom channel can drop or delay packets for transport tests.
var command_channel := CHANNEL.new()
## Local network controller once ready. Dedicated sessions leave this empty.
var local_actor: CogitoPlayerAdvanced
## Replicated object registry and state for this online branch.
var world := WORLD.new()
## World and personal quest progression for this session.
var quests := preload("net_quests.gd").new()
## Reliable gameplay requests and private results for this session.
var actions := preload("net_action_stream.gd").new()
var interactions := INTERACTIONS.new()
## Private player inventories, viewer grants and level-local runtime objects.
var inventory := INVENTORY.new()
var containers := CONTAINERS.new()
var spawner := SPAWNER.new()
## Motion stream shared by authored and runtime bodies.
var bodies := preload("net_bodies.gd").new()
## Listener-specific NPC perception and presentation.
var npcs := preload("net_npc_listeners.gd").new()
## Public elemental state for world objects and avatars in observer interest.
var elements := preload("net_elements.gd").new()
## Owner-scoped carry input and release.
var carry := preload("net_carry.gd").new()
## Authoritative seat and driver claims.
var seats := preload("net_seats.gd").new()
## Server damage, life transitions and private respawn endpoint.
var death := preload("net_death.gd").new()
var combat := COMBAT.new()
var projectiles := PROJECTILES.new()
## Stable session coordinator shared by the live level endpoints.
var travel: Node
var _secondary := false
var _profiles := {}
var _bindings := {}
var _session: SESSION
var _prefab: PackedScene
var _level: Node
var _owns_root := false
var _level_key: String
var _start: Transform3D
var _avatars: Dictionary[String, AVATAR] = {}
var _ready_levels: Dictionary[int, String] = {}
var _peer_by_id: Dictionary[String, int] = {}
var _serial := 0
var _tick := 0
var _physics_frame := -1
var _elapsed := 0.0
var _reader: OwnerCheckpointReader
var _writer := StreamPeerBuffer.new()
var _eligible := OwnerCheckpointSnapshot.new()
var _fallback := OwnerCheckpointSnapshot.new()


func _ready() -> void:
	set_process(false)
	actions.name = "Actions"
	add_child(actions)
	if not _secondary:
		travel = preload("net_travel.gd").new()
		travel.name = "Travel"
		add_child(travel)
		quests.name = "Quests"
		add_child(quests)
	elements.name = "Elements"
	add_child(elements)
	npcs.name = "Npcs"
	add_child(npcs)
	death.name = "Death"
	add_child(death)
	combat.name = "Combat"
	add_child(combat)
	projectiles.name = "Projectiles"
	add_child(projectiles)
	if not _secondary:
		inventory.name = "Inventory"
		add_child(inventory)
	containers.name = "Containers"
	add_child(containers)
	carry.name = "Carry"
	add_child(carry)
	bodies.name = "Bodies"
	add_child(bodies)
	spawner.name = "Spawner"
	add_child(spawner)
	world.name = "World"
	add_child(world)
	interactions.name = "Interactions"
	interactions.world = world
	add_child(interactions)
	_session = get_parent()
	_reader = LegacyCheckpointRecords.for_profile(_session.game_profile).reader()
	process_physics_priority = 100
	if _secondary:
		_session.left.connect(_remove)
		return
	_session.joined.connect(travel.admit)
	_session.left.connect(_remove)
	_session.ready_for_play.connect(_announce_level)


## The level currently accepting spawns on this session branch.
func active_level() -> Node:
	return _level


## Binds the scene selected by the game on this branch, in level-local coordinates.
func bind_level(root: Node, start: Transform3D, key: String) -> void:
	if (
		_level == root
		or is_queued_for_deletion()
		or not is_inside_tree()
		or not root.is_inside_tree()
	):
		return
	if not _secondary and travel.loading:
		travel.adopt_key(root, key)
	if not _secondary and travel.primary_key.is_empty():
		travel.primary_key = key
	if persistence and persistence.levels.has(key):
		if persistence.levels[key].active_level() != root:
			push_error("A live level already owns key " + key)
		return
	if not _secondary and key != travel.primary_key:
		_bind_secondary(root, start, key)
		return
	if is_instance_valid(_level):
		return
	_level = root
	_level_key = key
	_start = start
	set_process(not multiplayer.is_server())
	set_physics_process(true)
	# An endpoint reused after its level was evicted keeps ballistics paused otherwise.
	projectiles.set_physics_process(true)
	projectiles.process_mode = Node.PROCESS_MODE_INHERIT
	_owns_root = CogitoLevel.mark_network_root(root)
	root.set_meta(&"cogito_net_players", self)
	travel.levels[key] = self
	if persistence:
		persistence.rebuild(key, root)
	spawner.bind(root)
	world.bind(root, key)
	for id in world.entities.objects:
		var node := world.entities.objects[id]
		elements.track(id, node)
		if node is CogitoNPC:
			npcs.track(node)
			bodies.track(id, node)
		if (
			node is RigidBody3D
			and not node.has_meta(&"cogito_motion")
			and not (node.get_parent() is BoneAttachment3D and node.owner is CogitoNPC)
		):
			bodies.track(id, node)
		if node is CogitoVehicle:
			var target: Node3D = node.vehicle_node if node.vehicle_node else node
			if not target is RigidBody3D and CogitoLevel.root_of(target) == root:
				bodies.track(CogitoPersistentId.of(target), target)
	spawner.track_authored()
	root.tree_exiting.connect(_level_exiting, CONNECT_ONE_SHOT)
	if persistence and not _restore_bound(root, key):
		return
	if _secondary or travel.loading:
		return
	if multiplayer.is_server():
		if not _session.local_id.is_empty():
			quests.baseline(1)
		for record in _session.records():
			travel.admit(record.player_id)
	else:
		_announce_level()


# Each room owns its simulation and observer sets. The party and private stock span rooms.


# Restore saved state into a freshly bound room. False stops the remaining admission.
func _restore_bound(root: Node, key: String) -> bool:
	persistence.restore_level(key, self)
	if persistence.restore_error != OK:
		if not _secondary and not travel.managed:
			multiplayer.multiplayer_peer.refuse_new_connections = true
			_session.get_parent()._failed_world.call_deferred(key, persistence.restore_error)
		return false
	if not _secondary and not travel.loading:
		if travel.finish_preload(root) != OK:
			return false
		if travel.managed and _session.config.level_residency != "stream":
			travel._track_empty(key)
	return true


func _bind_secondary(root: Node, start: Transform3D, key: String) -> void:
	var path := "Level_" + key.sha256_text()
	var endpoint := _session.get_node_or_null(NodePath(path))
	if endpoint:
		endpoint.bind_level(root, start, key)
		return
	endpoint = get_script().new()
	endpoint.name = path
	endpoint._secondary = true
	endpoint.travel = travel
	endpoint.spawn_policy = spawn_policy
	endpoint.snapshot_hz = snapshot_hz
	endpoint.npc_target_policy = npc_target_policy
	endpoint.death.policy = death.policy
	endpoint.death.damage_policy = death.damage_policy
	endpoint.death.screen_scene = death.screen_scene
	endpoint.local_changed.connect(local_changed.emit)
	endpoint.persistence = persistence
	endpoint.quests.free()
	endpoint.quests = quests
	endpoint.inventory.free()
	endpoint.inventory = inventory
	_session.add_child(endpoint)
	endpoint.bind_level(root, start, key)


func _exit_tree() -> void:
	if is_instance_valid(_level):
		_level.tree_exiting.disconnect(_level_exiting)
		_level_exiting()
	if persistence and not _secondary:
		persistence.close()


## Release network ownership immediately when a hosted room is queued for deletion.
func unbind_level() -> void:
	_level.tree_exiting.disconnect(_level_exiting)
	_level_exiting()


func _level_exiting() -> void:
	if not travel.loading and multiplayer.has_multiplayer_peer() and 1 in multiplayer.get_peers():
		_level_left.rpc_id(1, _level_key, world.binding())
	projectiles.clear()
	clear()
	interactions.clear()
	npcs.clear()
	bodies.clear()
	elements.clear()
	world.clear()
	_bindings.clear()
	if _owns_root:
		CogitoLevel.unmark_network_root(_level)
		_owns_root = false
	travel.levels.erase(_level_key)
	if persistence:
		persistence.levels.erase(_level_key)
	# Keep the RPC path for late datagrams. No scene or subscriptions remain on it.
	spawner.clear()
	if _secondary:
		set_physics_process(false)
	set_process(false)
	_level.remove_meta(&"cogito_net_players")
	_level = null
	_ready_levels.clear()


func _announce_level() -> void:
	if (
		is_instance_valid(_level)
		and not _session.local_id.is_empty()
		and not multiplayer.is_server()
	):
		_level_ready.rpc_id(1, _level_key, world.binding())


@rpc("any_peer", "call_remote", "reliable", 0)
func _level_left(key: String, nonce: int) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and _bindings.get(peer) == nonce and _ready_levels.get(peer) == key:
		_release_subscription(peer)


func _release_subscription(peer: int) -> void:
	_ready_levels.erase(peer)
	carry.release(peer, false)
	var avatar := avatar_for(_session.for_peer(peer).get("player_id", ""))
	if avatar:
		seats.release(avatar.actor)
	actions.forget(peer)
	interactions.forget(peer)
	containers.forget(peer)
	world.forget(peer)
	npcs.forget(peer)
	bodies.forget(peer)
	elements.forget(peer)


@rpc("any_peer", "call_remote", "reliable", 0)
func _level_ready(key: String, nonce: int) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or _session.for_peer(peer).is_empty() or key.length() > 512:
		return
	if travel.managed or travel.pending.has(_session.for_peer(peer).player_id):
		return
	if nonce <= int(_bindings.get(peer, 0)):
		return
	accept_ready(peer, key, nonce)


## Install only this observer after admission or a validated travel acknowledgement.
func accept_ready(peer: int, key: String, nonce: int) -> void:
	var owner_id: String = _session.for_peer(peer).player_id
	if key != _level_key or not _avatars.has(owner_id):
		return
	_peer_by_id[owner_id] = peer
	if _bindings.has(peer):
		actions.forget(peer)
		_avatars[owner_id].feedback.clear("Binding replaced")
		_release_subscription(peer)
	_bindings[peer] = nonce
	_avatars[owner_id].view_since = _tick
	_avatars[owner_id].mode_generation = travel.next_serial()
	_ready_levels[peer] = key
	quests.baseline(peer)
	for id in _avatars:
		if _visible(peer, id):
			_send_spawn(peer, id)

	_subscribe(peer)


func _subscribe(peer: int) -> void:
	var id: String = _session.for_peer(peer).get("player_id", "")
	if _avatars.has(id) and _visible(peer, id):
		world.subscribe(peer, _bindings[peer])


## True for the listen player or an admitted observer bound to this live root.
func peer_in_level(peer: int) -> bool:
	var id: String = _session.for_peer(peer).get("player_id", "")
	var avatar := avatar_for(id)
	if not avatar or CogitoLevel.root_of(avatar.actor) != _level:
		return false
	return peer == 1 or _ready_levels.get(peer) == _level_key


func _visible(peer: int, id: String) -> bool:
	if peer == 1 or _ready_levels.get(peer) != _level_key:
		return false
	var viewer := _session.for_peer(peer)
	if viewer.is_empty() or not _avatars.has(viewer.player_id):
		return false
	var viewer_root := CogitoLevel.root_of(_avatars[viewer.player_id].actor)
	return viewer_root == CogitoLevel.root_of(_avatars[id].actor)


func _joined(id: String, placement: Variant = null, attached := {}) -> void:
	if not multiplayer.is_server() or not is_instance_valid(_level) or _avatars.has(id):
		return
	_serial = travel.next_serial()
	var start := join_transform(id)
	_create(id, _serial, start)
	if placement is Transform3D:
		var actor := _avatars[id].actor
		actor.position = placement.origin
		actor.body.rotation.y = placement.basis.get_euler().y
		travel.rules().arrived(actor, attached, self)
		mark_teleport(id)
		actor.reset_physics_interpolation()
	for peer: int in _ready_levels:
		if _visible(peer, id):
			_send_spawn(peer, id)
		# A level can finish loading after several of its clients have signalled ready.
		if peer == _peer_by_id[id]:
			_subscribe(peer)
			for other in _avatars:
				if other != id and _visible(peer, other):
					_send_spawn(peer, other)


## Level-local spawn used on admission and as the respawn fallback.
func join_transform(id: String) -> Transform3D:
	var slot := 0
	var start := _start
	if spawn_policy.is_valid():
		start = spawn_policy.call(_level, id, _start)
	else:
		while not _clear_position(start.origin, id):
			slot += 1
			start.origin = _start.origin + _start.basis.x * (1.5 * slot)
	return start


func _clear_position(point: Vector3, id: String) -> bool:
	for avatar in _avatars.values():
		if (
			avatar != avatar_for(id)
			and avatar.actor.position.distance_squared_to(point) < 1.4 * 1.4
		):
			return false
	return true


func _create(
	id: String,
	life: int,
	start: Transform3D,
	initial_pose: Dictionary = {},
	checkpoint: OwnerCheckpointSnapshot = null
) -> void:
	var avatar := AVATAR.new()
	avatar.lifetime = life
	avatar.mode_generation = life
	avatar.view_since = _tick
	_avatars[id] = avatar
	_peer_by_id[id] = _session.for_id(id).peer_id
	var local := id == _session.local_id
	_prefab = _prefab if _prefab else load(AVATAR.PREFAB)
	avatar.movement_layout = _session.game_profile
	avatar.spawn(
		_prefab,
		_level,
		id,
		start,
		local,
		multiplayer.is_server(),
		travel.host.dedicated,
		initial_pose.get("authority_movement", false),
		world.entities.simulation,
		(
			bool(_session.config.get("solid_players", false))
			if multiplayer.is_server()
			else bool(initial_pose.get("solid_players", false))
		)
	)
	if not multiplayer.is_server() and not local and initial_pose.get("solid_players", false):
		world.contact_space.actors.bind(avatar.actor, world.contact_space.world.space)
	elements.track("avatar:" + id, avatar.actor)
	avatar.actor.player_interaction_component.network_interactions = interactions
	if avatar.prediction or avatar.actor.authority_movement:
		avatar.contact_set = AVATAR.ContactSet.new(world.contact_space)
	if avatar.prediction:
		avatar.prediction.record_history.steps[AVATAR.WIELD.Phase.KEY.y] = (
			AVATAR.WIELD.Phase.advance
		)
		avatar.prediction.solver.room.use_query_space(world.contact_space)
		avatar.prediction.solver.room.contact_set = avatar.contact_set
	avatar.wield.bind_feedback(avatar.feedback)
	avatar.wield.actor = avatar.actor
	avatar.wield.players = self
	avatar.wield.player_id = id
	avatar.wield.life = life
	avatar.wield.owner_peer = _peer_by_id[id]
	avatar.actor.set_meta(&"net_wield", avatar.wield)
	if avatar.source:
		avatar.source.next_server_tick = _tick + 1
	if persistence:
		avatar.actor.set_meta(&"profile_name", _session.for_id(id).display_name)
		persistence.mark_dirty(_level_key)
	inventory.attach(avatar.actor, id, _peer_by_id[id], life)
	if not initial_pose.is_empty():
		if checkpoint and avatar.prediction:
			# Recovery can reinstall a source room whose server actor survived the load.
			avatar.actor.last_consumed_sequence = checkpoint.ack
		if avatar.receive(initial_pose, checkpoint):
			if not local:
				avatar.observe_hull(world, _level, initial_pose, true)
			world.observe_tick(initial_pose.tick)
	if local:
		command_channel.clear()
		carry.reset_input()
		local_actor = avatar.actor
		local_changed.emit(local_actor)
		world.acknowledge_local_avatar()
	if multiplayer.is_server():
		if persistence:
			persistence.lives.attach(id, avatar.actor, self, persistence.placement)
		death.attach(id, avatar.actor)
		avatar.health_fraction = Attributes.health_fraction(avatar.actor)


## Check every simulated tick, including handoffs between two 25 Hz publications.
func _observe_mode(avatar: AVATAR, tick: int) -> void:
	var kernel := avatar.actor.authority_movement
	if kernel:
		kernel.observe_modifiers(avatar.actor)
	var seated := avatar.actor.is_sitting and is_instance_valid(avatar.actor.current_seat)
	var eligible := kernel != null and (kernel.owns_checkpoint(avatar.actor, tick) or seated)
	if eligible and not seated:
		var previous := avatar.contact_set.generation
		avatar.contact_set.sample_actor(avatar.actor, _tick)
		if avatar.contact_set.generation != previous:
			avatar.set_generation += 1
	elif avatar.contact_set:
		avatar.contact_set.clear()
		var held: Variant = avatar.actor.player_interaction_component.carrying.carried_object
		if held and held.has_meta(&"net_contact_grip"):
			carry.follow_authority(held)
	if eligible != avatar.checkpoint_eligible:
		avatar.mode_generation = travel.next_serial()
		avatar.checkpoint_eligible = eligible
		avatar.set_generation += 1


func _private_frame(avatar: AVATAR, public_frame: Dictionary, peer: int) -> Dictionary:
	var frame := public_frame.duplicate()
	var block := _eligible if avatar.checkpoint_eligible else _fallback
	block.dynamic_support = false
	block.epoch = world.entities.epoch
	block.set_generation = avatar.set_generation
	avatar.capture_members(block, frame.tick)
	block.binding = _bindings[peer]
	block.watermark = avatar.feedback.issued
	if not avatar.feedback.journal.is_empty():
		frame.action_results = avatar.feedback.journal.duplicate()
	block.life = avatar.lifetime
	block.revision = avatar.revision
	block.tick = frame.tick
	block.rate = Engine.physics_ticks_per_second
	var source := avatar.source
	block.ack = source.last_fresh_sequence
	block.last_fresh_tick = source.last_fresh_tick
	block.discontinuities = source.discontinuities
	block.disposition = source.disposition
	block.generation = avatar.mode_generation
	if avatar.checkpoint_eligible:
		avatar.actor.authority_movement.capture_checkpoint(avatar.actor, block)
		if not seats.capture(avatar.actor, block):
			block.records.merge(avatar.contact_set.records(block.tick, true))
	elif avatar.actor.authority_movement:
		block.dynamic_support = avatar.actor.authority_movement.dynamic_support
	frame.ack = block.ack
	frame.owner_state = _reader.codec.encode(block, _writer)
	return frame


func _owner_checkpoint(frame: Dictionary, life: int) -> OwnerCheckpointSnapshot:
	var wire: Variant = frame.get("owner_state")
	if not wire is PackedByteArray:
		return null
	var block := _reader.read(wire)
	if block and world.entities.epoch and block.epoch != world.entities.epoch:
		return null
	if block and block.binding == world.binding() and block.life == life:
		if block.revision == frame.revision and block.tick == frame.tick and block.ack == frame.ack:
			return block
	return null


func _send_spawn(peer: int, id: String) -> void:
	var avatar := _avatars[id]
	var tick := maxi(_tick, avatar.source.sample_tick) if avatar.source else _tick
	var frame := SNAPSHOT.capture(avatar.actor, tick, avatar.revision)
	if peer == _peer_by_id[id]:
		_observe_mode(avatar, Engine.get_physics_frames() if tick > _tick else _physics_frame)
		frame = _private_frame(avatar, frame, peer)
		avatar.view_sent = tick
		frame.authority_movement = avatar.actor.authority_movement != null
	var wield := avatar.wield
	frame.solid_players = _session.config.get("solid_players", false)
	frame.wield = [wield.public_item, wield.light_on, wield.aiming]
	var private := Attributes.capture(avatar.actor) if peer == _peer_by_id[id] else {}
	frame.vitals = _vitals(id, peer, private)
	_spawn.rpc_id(peer, _level_key, _bindings[peer], id, avatar.lifetime, frame)


@rpc("authority", "call_remote", "reliable", 0)
func _spawn(key: String, binding: int, id: String, life: int, frame: Dictionary) -> void:
	if binding != world.binding() or not is_instance_valid(_level):
		return
	if _level_key != key or _session.for_id(id).is_empty():
		return
	var checkpoint: OwnerCheckpointSnapshot
	if id == _session.local_id:
		checkpoint = _owner_checkpoint(frame, life)
		if not checkpoint:
			return
	var avatar := avatar_for(id)
	if avatar:
		if life <= avatar.lifetime:
			return
		_install_life(avatar, life)
		avatar.timeline = SNAPSHOT.new()
		avatar.revision = 0
		if avatar.receive(frame, checkpoint):
			world.observe_tick(frame.tick)
			if avatar.actor != local_actor:
				avatar.observe_hull(world, _level, frame, true)
		if avatar.actor == local_actor:
			_life_ready.rpc_id(1, life)
	else:
		_create(id, life, Transform3D(Basis.IDENTITY, frame.position), frame, checkpoint)
	_apply_vitals(id, life, frame.vitals)
	_wield_state(id, life, frame.wield[0], frame.wield[1], frame.wield[2])


func _remove(id: String) -> void:
	if not _avatars.has(id):
		return
	if persistence:
		persistence.departing(id, _avatars[id].actor, self)
	var peer := int(_peer_by_id.get(id, 0))
	carry.release(peer, false)
	if multiplayer.is_server() and _avatars.has(id):
		seats.release(_avatars[id].actor)
		npcs.release_actor(_avatars[id].actor, id)
	npcs.forget(peer)
	bodies.forget(peer)
	elements.forget(peer)
	world.forget(peer)
	actions.forget(peer)
	interactions.forget(peer)
	_bindings.erase(peer)
	_ready_levels.erase(peer)
	_peer_by_id.erase(id)
	if not _avatars.has(id):
		return
	var avatar := _avatars[id]
	death.detach(id, avatar.actor)
	_avatars.erase(id)
	var local := avatar.actor == local_actor
	if local:
		interactions.close_view(avatar.actor.player_interaction_component)
		if avatar.actor.player_hud.is_inventory_visible():
			avatar.actor.player_hud.set_inventory_visibility(false)
	containers.forget(peer)
	avatar.feedback.clear("Despawn")
	avatar.wield.clear()
	inventory.detach(peer, avatar.actor)
	if persistence:
		inventory.restore(id, persistence.lives.pending[id].stock)
		death.forget(id)
	avatar.despawn()
	if local:
		local_actor = null
		local_changed.emit(null)


## Removes session actors while their controller and level are still valid.
func clear() -> void:
	for id: String in _avatars.keys():
		_remove(id)


## Look up one live incarnation, including a replica's latest acknowledged input sequence.
func avatar_for(id: String) -> AVATAR:
	return _avatars.get(id)


## Resolve a live server-side body to its admitted connection.
func peer_for_actor(actor: CogitoPlayer) -> int:
	for id in _avatars:
		if _avatars[id].actor == actor:
			return _peer_by_id[id]
	return 0


## Increment after a server-forced look, seat change, teleport or respawn in place.
func mark_teleport(id: String, confirmed_key := "") -> void:
	if multiplayer.is_server() and _avatars.has(id):
		var avatar := _avatars[id]
		if avatar.actor.authority_movement:
			avatar.actor.authority_movement.invalidate()
		if avatar.movement_audio:
			avatar.movement_audio.reset()
		avatar.feedback.replace_pose(confirmed_key)
		avatar.revision += 1
		avatar.view_since = _tick
		avatar.mode_generation = travel.next_serial()
		avatar.checkpoint_eligible = false
		avatar.set_generation += 1
		if avatar.source:
			avatar.source.clear()


## Load an authored simulation profile once per definition per session.
func wield_profile(path: String) -> PROFILE:
	if not _profiles.has(path):
		var profile := PROFILE.new()
		profile.configure(STOCK.load_definition(path) as WieldableItemPD)
		_profiles[path] = profile
	return _profiles[path]


## Admitted remote peers that have installed this level's event baseline.
func observers() -> Array[int]:
	var peers: Array[int] = []
	for peer: int in _ready_levels:
		if peer_in_level(peer) and world.ready_for_events(peer):
			peers.append(peer)
	return peers


## Equip state shares ordered channel 0 with avatar spawns.
func publish_wield(id: String) -> void:
	var avatar := avatar_for(id)
	if not avatar:
		return
	var w := avatar.wield
	for peer: int in _ready_levels:
		if _visible(peer, id):
			_wield_state.rpc_id(peer, id, avatar.lifetime, w.public_item, w.light_on, w.aiming)


@rpc("authority", "call_remote", "reliable", 0)
func _wield_state(id: String, life: int, path: String, on: bool, ads: bool) -> void:
	var avatar := avatar_for(id)
	if avatar and avatar.lifetime == life:
		avatar.wield.apply_public(path, on, ads)


## Capture all state on the server main thread at one physics frame.
func save_world() -> Error:
	return persistence.save(self, Engine.get_physics_frames()) if persistence else ERR_UNAUTHORIZED


## Signal a durable change to the authority writer when this level belongs to a world.
func mark_world_dirty(shared_only := false) -> void:
	if persistence:
		persistence.mark_dirty("" if shared_only else _level_key)


func _physics_process(delta: float) -> void:
	if persistence and not _secondary:
		travel.advance()
		persistence.poll(self, Engine.get_physics_frames())
		if not is_inside_tree():
			return
	if _avatars.is_empty():
		if _level and multiplayer.is_server() and _level.can_process():
			_tick += 1
			combat.seal_tick(_tick, _avatars)
		return
	if local_actor:
		_avatars[_session.local_id].feedback.expire(Time.get_ticks_msec())
		carry.sample(local_actor.current_command)
	if local_actor and inventory.local:
		local_actor.current_command.wield_generation = inventory.local.snapshot.get("generation", 0)
	if local_actor and local_actor.owner_prediction and not local_actor.is_dead:
		if local_actor.current_command.sequence <= local_actor.owner_prediction.newest:
			return
	if (
		local_actor
		and inventory.local
		and not (local_actor.owner_prediction and local_actor.is_dead)
	):
		var own := _avatars[_session.local_id].wield
		own.predict(local_actor.current_command, delta)
	if local_actor and local_actor.owner_prediction and not local_actor.is_dead:
		local_actor.owner_prediction.live(local_actor.current_command)
	if not multiplayer.is_server():
		if local_actor and not local_actor.is_dead and local_actor.last_consumed_sequence >= 0:
			var avatar := _avatars[_session.local_id]
			actions.claim_command(avatar, local_actor.current_command)
			if avatar.contact_set and not avatar.contact_set.seed_requests.is_empty():
				bodies.request_seeds(avatar.contact_set.seed_requests)
			var packet := command_channel.packet(local_actor.current_command)
			if not packet.is_empty():
				_commands.rpc_id(1, avatar.lifetime, avatar.revision, packet)
		return
	_tick += 1
	_physics_frame = Engine.get_physics_frames()
	world.pushes.flush()
	seats.advance(_avatars.values(), delta)
	for id in _avatars:
		var avatar := _avatars[id]
		if avatar.source:
			avatar.source.finish_tick(_tick)
		flush_attributes(id)
		if avatar.actor.is_dead:
			actions.drain(_peer_by_id[id], avatar)
			death.check_automatic(id, avatar.lifetime)
			continue
		if local_actor:
			avatar.present_mode(avatar.actor.is_sitting, SNAPSHOT.roll_phase(avatar.actor))
		carry.consume(_peer_by_id[id], avatar.actor.current_command)
		avatar.wield.tick(delta)
		actions.drain(_peer_by_id[id], avatar)

	interactions.flush_grabs()
	var positions := {}
	for id in _avatars:
		var avatar := _avatars[id]
		if avatar.source or avatar.actor.authority_movement:
			_observe_mode(avatar, _physics_frame)
		positions[_peer_by_id[id]] = avatar.actor.global_position
	var peers := observers()
	combat.seal_tick(_tick, _avatars)
	bodies.advance(delta, positions, peers)
	elements.advance(delta, positions, peers)
	_elapsed += delta
	var interval := 1.0 / clampi(snapshot_hz, 1, Engine.physics_ticks_per_second)
	if _elapsed < interval:
		world.contact_space.flush_impulses(_tick)
		return
	_elapsed = fmod(_elapsed, interval)
	var poses := {}
	for id in _avatars:
		var avatar := _avatars[id]
		var frame := SNAPSHOT.capture(avatar.actor, _tick, avatar.revision)
		poses[id] = [id, avatar.lifetime, frame]
		if avatar.movement_audio:
			var view := avatar.actor.get_viewport()
			if local_actor and (not view is SubViewport or view.audio_listener_enable_3d):
				avatar.movement_audio.observe(frame)
			else:
				avatar.movement_audio.reset()
	for peer: int in _ready_levels:
		var batch := []
		for id in _avatars:
			if _visible(peer, id):
				var pose: Array = poses[id]
				if _peer_by_id[id] == peer:
					var avatar := _avatars[id]
					avatar.view_sent = _tick
					pose = [id, avatar.lifetime, _private_frame(avatar, pose[2], peer)]
				batch.append(pose)
		if not batch.is_empty():
			_poses.rpc_id(peer, batch)
	world.contact_space.flush_impulses(_tick)


@rpc("any_peer", "call_remote", "unreliable_ordered", 1)
func _commands(life: int, revision: int, data: PackedByteArray) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	var record := _session.for_peer(sender)
	var avatar := avatar_for(record.get("player_id", ""))
	if not peer_in_level(sender) or travel.pending.has(record.get("player_id", "")):
		return
	if avatar and avatar.lifetime == life and avatar.revision == revision and avatar.source:
		if not death.reject_dead_input(sender):
			avatar.source.receive(data, avatar.actor.current_seat is CogitoVehicle)


@rpc("authority", "call_remote", "unreliable", 1)
func _poses(batch: Array) -> void:
	for pose: Array in batch:
		_receive_pose(pose[0], pose[1], pose[2])


func _receive_pose(id: String, life: int, frame: Dictionary, _accepted := -1) -> void:
	var avatar := avatar_for(id)
	if avatar and avatar.timeline and avatar.lifetime == life:
		var checkpoint: OwnerCheckpointSnapshot
		var measure := avatar.prediction != null and avatar.prediction.measure_replay
		var started := Time.get_ticks_usec() if measure else 0
		if avatar.actor == local_actor:
			checkpoint = _owner_checkpoint(frame, life)
			if not checkpoint or (avatar.actor.is_dead and MotorMotionRecord.state(checkpoint)):
				return
		var previous_revision := avatar.revision
		if not avatar.receive(frame, checkpoint):
			return
		world.observe_tick(frame.tick)
		if avatar.actor != local_actor:
			avatar.observe_hull(world, _level, frame, avatar.revision != previous_revision)
		if avatar.actor == local_actor:
			actions.receive(avatar, frame.get("action_results", []))
			if avatar.revision != previous_revision:
				command_channel.clear()
			interactions.flush_results(avatar)
		if measure:
			avatar.prediction.measured_receive_tick = checkpoint.tick
			avatar.prediction.measured_receive_usec = Time.get_ticks_usec() - started


func _process(delta: float) -> void:
	var render_tick := world.present_supports(delta)
	for avatar in _avatars.values():
		if avatar.timeline:
			avatar.present(delta, render_tick)
	bodies.present(render_tick, delta)
	if not multiplayer.is_server():
		seats.present(_avatars.values(), bodies)
		projectiles.present(render_tick)


func _install_life(avatar: AVATAR, life: int) -> void:
	avatar.clear_baseline()
	avatar.feedback.clear("Life replaced")
	avatar.checkpoint_members.clear()
	if avatar == actions.local_avatar():
		actions.forget(0)
	if avatar.source:
		avatar.source.renew_life()
	avatar.lifetime = life
	avatar.wield.life = life
	avatar.actor.set_meta(&"inventory_life", life)
	if avatar.actor == local_actor:
		command_channel.clear()


## Start a new incarnation in place, preserving inventory, equipment and game-owned quest state.
func renew_life(id: String) -> void:
	var avatar := _avatars[id]
	_serial = travel.next_serial()
	_install_life(avatar, _serial)
	mark_teleport(id)
	avatar.health_fraction = Attributes.health_fraction(avatar.actor)
	avatar.wield.resume_equipped()
	inventory.flush_actor(avatar.actor)
	for peer: int in _ready_levels:
		if _visible(peer, id):
			_send_spawn(peer, id)
	if _peer_by_id[id] == 1:
		inventory.baseline(1)


@rpc("any_peer", "call_remote", "reliable", 0)
func _life_ready(life: int) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and peer_in_level(peer):
		var avatar := avatar_for(_session.for_peer(peer).player_id)
		if avatar.lifetime == life:
			inventory.baseline(peer)


func _vitals(id: String, peer: int, changes: Dictionary) -> Dictionary:
	var avatar := _avatars[id]
	var fields := {
		"dead": avatar.actor.is_dead,
		"health_fraction": Attributes.health_fraction(avatar.actor),
	}
	if peer == _peer_by_id[id]:
		fields.attributes = changes
		if avatar.actor.is_dead:
			fields.remaining = death.remaining(id)
			fields.revision = avatar.revision
	return fields


## Flush due meters at the end of a synchronous transaction or server physics tick.
func flush_attributes(id: String, hit := false) -> void:
	var avatar := _avatars[id]
	var changes := avatar.attributes.changes(avatar.actor, Time.get_ticks_msec(), hit)
	if not changes.is_empty():
		publish_vitals(id, changes)


## Send private values only to the owner. Other observers need only health and death transitions.
func publish_vitals(id: String, changes: Dictionary) -> void:
	var avatar := _avatars[id]
	avatar.health_fraction = Attributes.health_fraction(avatar.actor)
	for peer: int in _ready_levels:
		if _visible(peer, id) and (peer == _peer_by_id[id] or changes.has("health")):
			_apply_vitals.rpc_id(peer, id, avatar.lifetime, _vitals(id, peer, changes))


@rpc("authority", "call_remote", "reliable", 0)
func _apply_vitals(id: String, life: int, fields: Dictionary) -> void:
	var avatar := avatar_for(id)
	if not avatar or avatar.lifetime != life:
		return
	avatar.health_fraction = fields.health_fraction
	if avatar.actor.is_local_presentation:
		Attributes.apply(avatar.actor, fields.get("attributes", {}))
		if fields.dead and fields.get("revision", 0) > avatar.revision:
			avatar.clear_baseline()
			avatar.feedback.clear("Pose replaced")
			avatar.revision = fields.revision
			command_channel.clear()
	if fields.dead and avatar.prediction:
		if not avatar.actor.is_dead:
			avatar.actor.player_interaction_component.release_held_actions()
			avatar.actor.current_command = avatar.actor.neutral_command(
				avatar.actor.last_consumed_sequence
			)
			avatar.actor.current_command.has_control = false
		avatar.clear_baseline()
	if fields.dead and avatar.movement_audio:
		avatar.movement_audio.reset()
	death.present(avatar.actor, fields.dead, fields.get("remaining", 0.0))
	if avatar.actor == local_actor:
		interactions.flush_results(avatar)
