extends Node
## Reliable per-level object baselines, revisions and presentation events.

## Emitted on a replica after a live presentation event for this revision.
signal presented(entity: String, revision: int, event: StringName)

const ANIMATION := preload("net_animation.gd")
const ENTITIES := preload("net_entities.gd")
const Support := preload("net_support_motion.gd")
const ScriptedRoom := preload("net_scripted_room.gd")
const Push := preload("net_contact_push.gd")
const ContactSpace := preload("net_contact_space.gd")
const History := preload("net_hit_history.gd")
const Clock := preload("net_room_clock.gd")
const CHUNK_SIZE := 32

## Identity bindings for this level.
var entities := ENTITIES.new()
## Last applied authoritative revision per entity.
var revisions := {}
## Public carrier identities by body id. Empty hands have no map entry.
var holders: Dictionary[String, String] = {}
var supports: Dictionary[int, Support] = {}
var support_tick := 0
var pushes: Push
var contact_space: ContactSpace
var hit_history: History
var clock: Clock
var scripted := ScriptedRoom.new()
var _authored_contacts: Dictionary[String, int] = {}
var _ambiguous := {}
var _animations: Array[ANIMATION] = []
var _states := {}
var _subscribers := {}
var _pending := {}
var _generation := 0
var _client_binding := 0
var _awaiting_avatar := false


func _ready() -> void:
	process_physics_priority = -100
	set_physics_process(false)


func bind_support(node: Node3D, id: String) -> Support:
	var key := id.hash()
	if key == 0 or _ambiguous.has(key):
		return null
	if supports.has(key):
		var previous := supports[key]
		if previous.target_node == node:
			return previous
		_ambiguous[key] = true
		_remove_support(previous.target_node, key)
		return null
	var motion := Support.new(node, key)
	motion.world = self
	node.set_meta(&"cogito_motion", motion)
	node.tree_exiting.connect(_remove_support.bind(node, key), CONNECT_ONE_SHOT)
	supports[key] = motion
	set_physics_process(true)
	return motion


func _remove_support(node: Node3D, key: int) -> void:
	if not supports.has(key) or supports[key].target_node != node:
		return
	var remove := _remove_support.bind(node, key)
	if node.tree_exiting.is_connected(remove):
		node.tree_exiting.disconnect(remove)
	scripted.ordered.erase(supports[key])
	supports[key].close()
	node.remove_meta(&"cogito_motion")
	if node is CogitoDoor:
		node.net_support = null
	supports.erase(key)
	set_physics_process(contact_space != null or not supports.is_empty())


func _install_motion(motion: Support, data: Dictionary, snap: bool) -> void:
	var viewer: CogitoPlayerAdvanced = get_parent().local_actor
	if viewer and viewer.owner_prediction and motion.latest() != data.segment:
		var prediction := viewer.owner_prediction
		prediction.support_changed = true
		if prediction.presented_support_key and not prediction.queued:
			prediction.queued = prediction.baseline
	for row: Dictionary in data.get("history", []):
		motion.install(row)
	motion.install(data.segment)
	motion.follow_segment(not snap)
	motion.drive(data.get("sample_tick", support_tick))


func _with_history(state: Dictionary, motion: Support) -> Dictionary:
	var row := state.duplicate()
	row.history = motion.history(support_tick)
	row.segment = row.history.back()
	row.sample_tick = support_tick
	return row


func observe_tick(tick: int) -> void:
	clock.observe(tick)


func _physics_process(_dt: float) -> void:
	if not entities.root.can_process():
		return
	if multiplayer.is_server():
		if contact_space:
			contact_space.sample_authority(get_parent()._tick + 1)
		scripted.update_tracks(get_parent()._tick + 1)
		drive_supports(get_parent()._tick + 1)
	elif clock.latest >= 0:
		var viewer: CogitoPlayerAdvanced = get_parent().local_actor
		if viewer and viewer.owner_prediction and viewer.owner_prediction.active:
			var prediction := viewer.owner_prediction
			drive_supports(
				prediction.baseline.tick + prediction.newest - prediction.baseline.ack + 1
			)
		else:
			drive_supports(clock.latest + Engine.get_physics_frames() - clock.physics_frame)


func drive_supports(tick: int) -> void:
	support_tick = tick
	for motion in scripted.ordered:
		motion.drive(tick)


func present_supports(delta := 1.0 / 60) -> float:
	var render_tick := clock.sample(Engine.physics_ticks_per_second)
	if render_tick >= 0:
		for motion in scripted.ordered:
			motion.present(_support_target(motion.key, render_tick), delta)
	return render_tick


## Riders and the platform mesh share the pose submitted on this render frame.
func visual_pose(key: int, _remote_tick: float) -> Transform3D:
	if not supports.has(key):
		var body: Node3D = contact_space.handles[key].source
		var id := entities.id_for(body)
		return get_parent().bodies.displayed_rigid_pose(id)
	return supports[key].shown


func _support_target(key: int, remote_tick: float) -> Transform3D:
	var viewer: CogitoPlayerAdvanced = get_parent().local_actor
	if viewer and viewer.owner_prediction and viewer.owner_prediction.active:
		if viewer.owner_prediction.presented_support_key == key:
			return viewer.owner_prediction.presented_support_pose
	var motion := supports[key]
	if motion.ancestor:
		return motion.ancestor.shown * motion.parent_frame * motion.pose(remote_tick)
	return motion.world_pose(remote_tick)


## Capture each adapter in its own coordinate space, including unobserved tombstones.
func capture() -> Dictionary:
	var records := _states.duplicate(true)
	for id: String in records:
		var node := entities.live_object(id)
		var motion: Support = scripted.by_address.get(id)
		if motion:
			records[id] = _with_history({}, motion)
			records[id].saved_tick = support_tick
		if not node:
			continue
		if node.has_method("net_state"):
			records[id] = node.net_state()
			if node is CogitoDoor and node.net_support:
				records[id] = _with_history(records[id], node.net_support)
				records[id].saved_tick = support_tick
		if node is CogitoPressureplate and node.plate_node.has_meta(&"cogito_motion"):
			records[id] = _with_history(records[id], node.plate_node.get_meta(&"cogito_motion"))
			records[id].saved_tick = support_tick
		if node is CogitoSittable:
			records[id].occupant = ""
		if node is CogitoNPC:
			records[id].swing = -1
		if id.begins_with("runtime:") and get_parent().spawner.owns(id):
			records[id].pose = node.frame_root() if node is NetNpcCorpse else node.global_transform
	return records


## Install durable records before the first subscription. Runtime ids remain reserved.
func restore(records: Dictionary) -> Error:
	var restored_motion := false
	for id: String in records:
		if id.begins_with("runtime:"):
			get_parent().spawner.reserve_id(id)
		var row: Dictionary = records[id]
		var door := entities.live_object(id) as CogitoDoor
		if row.has("segment"):
			restored_motion = true
			row = row.duplicate(true)
			var shift := support_tick - int(row.get("saved_tick", support_tick))
			row.segment = row.segment.duplicate()
			row.segment.tick += shift
			for prior: Dictionary in row.get("history", []):
				prior.tick += shift
			row.sample_tick = support_tick
			row.erase("saved_tick")
		apply_state(id, 1, row, true)
		if door:
			_states[id] = door.net_state()
		if id.begins_with("runtime:") and not row.get("removed", false):
			if not entities.live_object(id):
				return ERR_CANT_CREATE
	for id: String in records:
		var node := entities.live_object(id)
		if node is CogitoNPC and node.network_state.dead:
			node.network_state.disable_simulation()
		if node is CogitoSnapSlot:
			node.restore_network_binding(entities.live_object(node.snapped_id))
			_states[id] = node.net_state()
	if restored_motion:
		scripted.restore_playback(support_tick)
	return OK


## Bind once per live instance. The client learns the authority epoch from its baseline.
func bind(root: Node, key: String) -> void:
	clock = Clock.new()
	_generation = get_parent().travel.next_serial()
	_client_binding = _generation
	entities.registered.connect(_runtime_registered)
	entities.bind(root, key, _generation if multiplayer.is_server() else 0)
	for id in entities.objects:
		var node := entities.objects[id]
		if node is CogitoDoor:
			node.solo_slide = null
		node.set_meta(&"cogito_net_world", self)
		if node is CogitoDoor and node is AnimatableBody3D:
			node.net_support = bind_support(node, id)
		revisions[id] = 0
		_watch_area(id, node)
		if node.has_method("net_state"):
			_states[id] = node.net_state()
			if multiplayer.is_server():
				node.connect("net_changed", _changed.bind(id))
				if node.has_method("net_bind_authority"):
					node.net_bind_authority()
			else:
				var animation: AnimationPlayer
				if node is CogitoDoor:
					animation = node.anim_player
				elif node is CogitoSwitch:
					animation = node.animation_player
				if animation:
					var presentation := ANIMATION.new()
					presentation.bind(animation)
					_animations.append(presentation)
				if node.has_method("net_bind_replica"):
					node.net_bind_replica()

	var server_config: Dictionary = get_parent().get_parent().config
	if multiplayer.is_server() and server_config.get("lag_compensation", true):
		hit_history = History.new(root, server_config.get("max_rewind_ms", 200) / 1000.0)
		entities.simulation.bind_hit_history(hit_history)
	scripted.bind(self, root)
	pushes = Push.new()
	contact_space = ContactSpace.new()
	if multiplayer.is_server():
		# Authority contact queries reposition static RIDs synchronously. Only the
		# live room needs a scheduled solver step.
		PhysicsServer3D.space_set_active(contact_space.world.space, false)
	contact_space.bind(root)
	if not multiplayer.is_server():
		for npc in root.find_children("*", "CharacterBody3D", true, false):
			if npc is CogitoNPC:
				contact_space.actors.bind(npc, contact_space.world.space)
	var ids := entities.objects.keys()
	ids.sort()
	for i in ids.size():
		var id: String = ids[i]
		if multiplayer.is_server() or id.begins_with("runtime:"):
			_register_contact(id, entities.objects[id], 2 + i)
	set_physics_process(true)


func _register_contact(id: String, node: Node, handle: int) -> void:
	if node is NetNpcCorpse and id.begins_with("runtime:"):
		var serial := id.trim_prefix("runtime:").to_int()
		if serial > 0 and serial < (1 << 23):
			for index in mini(64, node.bones.size()):
				var bone: PhysicalBone3D = node.bones[index]
				if contact_space.proxies.has(bone):
					contact_space.register_body(self, bone, 0x20000000 | (serial << 6) | index)
	if node is RigidBody3D:
		var rules := entities.simulation.capabilities(node)
		for rule: ENTITIES.Registry.Profile in rules:
			if rule.simulation == ENTITIES.Registry.SIM.CONTACT and not rule.blocking.is_empty():
				if id.begins_with("runtime:"):
					handle = 0x40000000 + id.trim_prefix("runtime:").to_int()
				contact_space.register_body(self, node, handle)
				if not id.begins_with("runtime:") and node.has_meta(&"cogito_contact"):
					_authored_contacts[id] = handle
				break


func _runtime_registered(id: String, node: Node) -> void:
	node.set_meta(&"cogito_net_world", self)
	revisions.get_or_add(id, 0)
	_watch_area(id, node)
	get_parent().elements.track(id, node)
	scripted.bind_spawn(node, id)
	if contact_space:
		contact_space.bind(node, id + "/")
		if node is CogitoNPC and not multiplayer.is_server():
			contact_space.actors.bind(node, contact_space.world.space)
		if id.begins_with("runtime:") or _authored_contacts.has(id):
			_register_contact(id, node, _authored_contacts.get(id, 0))
	if (node is RigidBody3D or node is NetNpcCorpse) and not node.has_meta(&"cogito_motion"):
		get_parent().bodies.track(id, node)


func _watch_area(id: String, node: Node) -> void:
	if node is CogitoElementArea and multiplayer.is_server() and entities.has_actions(id):
		node.enabled_changed.connect(_area_enabled.bind(id))


func _area_enabled(_enabled: bool, id: String) -> void:
	# An interactable area's MP2 guard changes immediately. MP7 supplies its visible state.
	publish(id, {})


## Replace an authored stand object under its original id after RESET.
func restore_element_object(node: Node) -> void:
	var id := CogitoPersistentId.of(node)
	_states[id] = {}
	holders.erase(id)
	revisions[id] = revisions.get(id, 0) + 1
	entities.register_runtime(id, node)


## Tombstone kept for late joiners and contested pickup replies.
func is_removed(id: String) -> bool:
	return _states.get(id, {}).get("removed", false)


## Client load nonce echoed by the baseline, including when reloading the same key.
func binding() -> int:
	return _client_binding


## Release subscriptions before another level reuses these authored ids.
func clear() -> void:
	if hit_history:
		hit_history.close()
		hit_history = null
	pushes = null
	if contact_space:
		contact_space.close()
		contact_space = null
	scripted.clear()
	for key: int in supports.keys():
		_remove_support(supports[key].target_node, key)
	for animation in _animations:
		animation.restore()
	_animations.clear()
	for id in entities.objects:
		var node: Variant = entities.objects[id]
		if not is_instance_valid(node):
			continue
		if node is CogitoElementArea and node.enabled_changed.is_connected(_area_enabled.bind(id)):
			node.enabled_changed.disconnect(_area_enabled.bind(id))
		if node.has_method("net_unbind"):
			node.net_unbind()
		node.remove_meta(&"cogito_net_world")
		if node.has_signal(&"net_changed") and node.is_connected(&"net_changed", _changed.bind(id)):
			node.disconnect(&"net_changed", _changed.bind(id))
	supports.clear()
	_authored_contacts.clear()
	_ambiguous.clear()
	set_physics_process(false)
	support_tick = 0
	clock = null
	_awaiting_avatar = false
	entities = ENTITIES.new()
	revisions.clear()
	holders.clear()
	_states.clear()
	_subscribers.clear()
	_pending.clear()


## Activate an authored link in this level, preserving its original instigator across delays.
func activate_link(target: Node, actor: PlayerInteractionComponent) -> void:
	if not multiplayer.is_server() or entities.id_for(target).is_empty():
		return
	if target is CogitoDoor:
		if not target.is_locked:
			target.interact(actor)
	elif target is CogitoElementArea:
		target.interact(actor)
	elif target is CogitoButton or target is CogitoSwitch:
		if is_instance_valid(actor):
			target.interact(actor)
		elif not target.needs_item_to_operate:
			target.player_interaction_component = null
			if not target.allows_repeated_interaction:
				if target is CogitoSwitch and target.is_on:
					return
				if target is CogitoButton and target.has_been_used:
					return
			if target is CogitoSwitch:
				target.switch()
			elif not target.currency_check and target.cooldown <= 0:
				target.press()


## Private area events may start once this observer has installed its baseline.
func ready_for_events(peer: int) -> bool:
	if peer == 1:
		return get_parent().peer_in_level(peer)
	return _subscribers.has(peer) and not _pending.has(peer)


## Remove a departed observer and any deltas waiting for its baseline acknowledgement.
func forget(peer: int) -> void:
	_subscribers.erase(peer)
	_pending.erase(peer)


## Capture a consistent baseline. Queue subsequent changes until channel 3 has caught up.
func subscribe(peer: int, nonce: int) -> void:
	if _subscribers.has(peer):
		return
	_subscribers[peer] = nonce
	_pending[peer] = []
	var players := get_parent()
	var viewer: CogitoPlayer = (
		players.avatar_for(players.get_parent().for_peer(peer).player_id).actor
	)
	var chunk := []
	# Only the authority allocates authored handles. A restored room and a freshly
	# loaded replica can have different sets of live IDs before the baseline arrives.
	for id in _authored_contacts:
		chunk.append([id, _authored_contacts[id]])
		if chunk.size() == CHUNK_SIZE:
			_baseline.rpc_id(peer, entities.level_key, entities.epoch, nonce, chunk, false)
			chunk = []
	for id: String in _states:
		var node := entities.live_object(id)
		var state: Dictionary = _states[id]
		if node is CogitoNPC:
			if (
				not node.network_state.dead
				and not node.network_state.in_interest(viewer.global_position)
			):
				continue
			state = node.network_state.at_send_time(node.net_state())
		if scripted.by_address.has(id):
			state = _with_history({}, scripted.by_address[id])
		elif not node and not state.get("removed", false):
			continue
		# Spawner specs carry a global pose; refresh it for objects that moved since spawn.
		# Authored adapters (the spinner's local knob pose) keep their own meaning.
		if node is Node3D and state.has("pose") and get_parent().spawner.owns(id):
			state = state.duplicate()
			state.pose = node.frame_root() if node is NetNpcCorpse else node.global_transform
		if node is CogitoDoor and node.net_support:
			state = _with_history(node.net_state(), node.net_support)
		if node is CogitoPressureplate and node.plate_node.has_meta(&"cogito_motion"):
			state = _with_history(node.net_state(), node.plate_node.get_meta(&"cogito_motion"))
		var row := [id, revisions[id], state]
		if holders.has(id):
			row.append(holders[id])
		chunk.append(row)
		if chunk.size() == CHUNK_SIZE:
			_baseline.rpc_id(peer, entities.level_key, entities.epoch, nonce, chunk, false)
			chunk = []
	_baseline.rpc_id(peer, entities.level_key, entities.epoch, nonce, chunk, true)


@rpc("authority", "call_remote", "reliable", 3)
func _baseline(key: String, epoch: int, nonce: int, rows: Array, last: bool) -> void:
	if not entities.root or key != entities.level_key or nonce != _client_binding:
		return
	if entities.epoch != 0 and entities.epoch != epoch:
		return
	for row: Array in rows:
		if row.size() == 2:
			_authored_contacts[row[0]] = row[1]
			var node := entities.live_object(row[0])
			if node:
				_register_contact(row[0], node, row[1])
			continue
		apply_state(row[0], row[1], row[2], true)
		if row.size() > 3:
			holders[row[0]] = row[3]
	if last:
		entities.epoch = epoch
		scripted.link_parents()
		_awaiting_avatar = true
		acknowledge_local_avatar()


## Spawn uses a different channel. Release private events only when the owner also exists.
func acknowledge_local_avatar() -> void:
	if _awaiting_avatar and get_parent().local_actor:
		_awaiting_avatar = false
		_ack.rpc_id(1, entities.level_key, entities.epoch, _client_binding)


@rpc("any_peer", "call_remote", "reliable", 2)
func _ack(key: String, epoch: int, nonce: int) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or not entities.matches(key, epoch):
		return
	if _subscribers.get(peer) != nonce or not _pending.has(peer):
		return
	for change: Array in _pending[peer]:
		_send_change(peer, change)
	_pending.erase(peer)
	get_parent().inventory.baseline(peer)
	get_parent().projectiles.baseline(peer)


func _changed(event: StringName, id: String) -> void:
	var node := entities.live_object(id)
	if not node:
		return
	var state: Dictionary = node.net_state()
	if node is CogitoNPC:
		var old: Dictionary = _states.get(id, {})
		if old.get("health") != state.health or old.get("dead") != state.dead:
			get_parent().mark_world_dirty()
		# Active observers receive NPC state on the interest stream after baseline acknowledgement.
		revisions[id] = revisions.get(id, 0) + 1
		_states[id] = state
	else:
		publish(id, state, event)


## Publish server-owned lifecycle records using the same baseline and acknowledgement as devices.
func publish(id: String, state: Dictionary, event: StringName = &"") -> void:
	get_parent().mark_world_dirty()
	revisions[id] = revisions.get(id, 0) + 1
	_states[id] = state
	if state.get("removed", false):
		holders.erase(id)
	_broadcast([id, revisions[id], state, event])


## Invalidate requests observed before an exclusive grab or release, retaining the item's state.
func publish_holder(id: String, player_id: String) -> void:
	if id.is_empty() or is_removed(id):
		return
	_states.get_or_add(id, {})
	revisions[id] = revisions.get(id, 0) + 1
	_set_holder(id, player_id)
	_broadcast([id, revisions[id], player_id])


func _set_holder(id: String, player_id: String) -> void:
	if player_id.is_empty():
		holders.erase(id)
	else:
		holders[id] = player_id


func _broadcast(change: Array) -> void:
	for peer: int in _subscribers:
		if not get_parent().peer_in_level(peer):
			continue
		if _pending.has(peer):
			_pending[peer].append(change)
		else:
			_send_change(peer, change)


func _send_change(peer: int, change: Array) -> void:
	_delta.rpc_id(peer, entities.level_key, entities.epoch, change)


@rpc("authority", "call_remote", "reliable", 2)
func _delta(key: String, epoch: int, change: Array) -> void:
	if not entities.matches(key, epoch):
		return
	var observed: int = revisions.get(change[0], -1)
	if change[1] <= observed:
		return
	if change[2] is String:
		_set_holder(change[0], change[2])
		revisions[change[0]] = change[1]
		return
	# A destroyed object's death effects play on its copy before the copy is removed.
	var dying: Node = entities.live_object(change[0]) if change[3] == &"death" else null
	if is_instance_valid(dying):
		for health in dying.find_children("*", "CogitoHealthAttribute", false, false):
			health.present_net_death(get_parent().spawner)
	if apply_state(change[0], change[1], change[2], false):
		var node := entities.objects[String(change[0])]
		if node.has_method("present_net_event"):
			node.present_net_event(change[3])
		presented.emit(change[0], change[1], change[3])


## Install authoritative fields. Return true for devices that accept a live presentation event.
func apply_state(id: String, revision: int, state: Dictionary, silent: bool) -> bool:
	if scripted.by_address.has(id) and state.has("segment"):
		_install_motion(scripted.by_address[id], state, silent)
		revisions[id] = revision
		_states[id] = state
		return false
	if state.is_empty():
		# A carry-only entity still needs its restored revision in join baselines.
		_states[id] = state
		revisions[id] = revision
		return false
	var tombstone: bool = state.size() == 1 and state.get("removed", false)
	if tombstone:
		holders.erase(id)
	if state.has("quantity") or tombstone or id.begins_with("runtime:"):
		if get_parent().spawner.apply(id, state):
			revisions[id] = revision
			_states[id] = state
		return false
	var node := entities.live_object(id)
	if not node:
		return false
	node.apply_net_state(state, silent)
	revisions[id] = revision
	_states[id] = state
	if node is CogitoNPC:
		return false
	var actor: CogitoPlayer = get_parent().local_actor
	if actor:
		var targeting := actor.player_interaction_component.targeting
		var pick_prompt: bool = (
			node is LockpickInteraction and targeting.interactable == node.get_parent()
		)
		if targeting.interactable == node or pick_prompt:
			targeting.rebuild_interaction_prompts()
	return true
