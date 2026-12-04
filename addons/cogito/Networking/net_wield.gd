extends RefCounted
## Equipment, timers and input for one incarnation. Only the authority holds a gameplay stack.

const PROFILE := preload("net_wield_profile.gd")
const STOCK := preload("net_stock.gd")
const GRID := preload("net_grid.gd")
const VIEW := preload("net_wield_view.gd")
const COMBAT := preload("net_combat_events.gd")
const Exchange := preload("net_ammo_exchange.gd")
const Phase := preload("net_wield_phase.gd")
const Feedback := preload("net_feedback.gd")

var actor: CogitoPlayerAdvanced
var players: Node
var player_id: String
var owner_peer: int
var life: int
var stack: InventorySlotPD
var generation := 0
var reload_left := 0.0
var public_item := ""
var light_on := false
var aiming := false
var profile: PROFILE
var hand: BoneAttachment3D
var feedback: Feedback
var cooldown_ticks := 0
var projected := PackedByteArray()
var sampled_sequence := -1
var _view := VIEW.new()
var _sequence := -1
var _suffix := {}
var _next_ammo := -1
var _seed_tick := -1
var _seed_ack := -1
var _owner_ads := false
var _pending_reload := ""
var _pending_seed := []
var _before_reload := PackedByteArray()
var _display_reserve := -1
var _display_source: WieldableItemPD
var _display_item: WieldableItemPD
var _wheel_view: VIEW
var _wheel_item := ""
var _wheel_key := ""
var _reload_resources := []
var _animation_key := ""


## Toggle the validated inventory stack. A switched or removed stack cancels pending reload.
func equip(next: InventorySlotPD) -> String:
	if actor.is_dead:
		return "Player is dead"
	if actor.is_sitting or actor.player_interaction_component.carrying.is_carrying:
		return "Actor busy"
	var item := next.inventory_item as WieldableItemPD
	if not item:
		return "Item cannot be wielded"
	var path := STOCK.definition(item).resource_path
	if path.is_empty() or players.wield_profile(path).kind == &"":
		return "Unsupported wieldable"
	_select(null if stack == next else next)
	return ""


func _select(next: InventorySlotPD) -> void:
	set_owner_item(null)
	stack = next
	generation += 1
	players.avatar_for(player_id).set_generation += 1
	reload_left = 0.0
	_next_ammo = -1
	var path := STOCK.definition(next.inventory_item).resource_path if next else ""
	apply_public(path, false, false)
	if next:
		if profile.kind == &"drink":
			cooldown_ticks = maxi(cooldown_ticks, Phase.ticks(profile.equip_seconds))
		set_owner_item(next.inventory_item)
	players.publish_wield(player_id)


## Wire-safe owner fields for the current MP3a inventory revision.
func private_fields(model: STOCK) -> Dictionary:
	if stack and stack not in model.data.inventory_slots:
		_select(null)
	var id := model.ensure_id(stack) if stack else 0
	return {"equipped": id, "generation": generation, "reloading": reload_left > 0}


## Bind HUD/quickslot presentation to the actual owner stack (including on listen).
func set_owner_item(item: WieldableItemPD) -> void:
	var handler := actor.player_interaction_component.wieldables
	if handler.equipped_wieldable_item and handler.equipped_wieldable_item != item:
		handler.equipped_wieldable_item.is_being_wielded = false
		handler.equipped_wieldable_item.player_interaction_component = null
	handler.equipped_wieldable_item = item
	if item:
		item.player_interaction_component = actor.player_interaction_component
		item.is_being_wielded = true
		if actor.is_local_presentation:
			item.update_wieldable_data(actor.player_interaction_component)
	elif actor.is_local_presentation:
		actor.player_interaction_component.updated_wieldable_data.emit(null, 0, null)


## A reliable current-state change, also used by spawn baselines.
func apply_public(path: String, on: bool, ads: bool) -> void:
	if public_item != path:
		var adopt := _wheel_view != null and _wheel_item == path
		cancel_prediction(_wheel_key if adopt else "")
		_view.clear()
		_owner_ads = false
		public_item = path
		profile = players.wield_profile(path) if path else null
		if adopt:
			_view = _wheel_view
			_wheel_view = null
		elif profile and (actor.is_local_presentation or hand):
			_view.equip(actor, STOCK.load_definition(path), profile, hand)
	light_on = on
	aiming = ads
	var owner_view := actor.is_local_presentation and not players.multiplayer.is_server()
	_view.state(on, _owner_ads if owner_view else ads, profile)


## Fire and equip use different channels. Only use the muzzle of the displayed weapon.
func observer_muzzle(item: String) -> Node3D:
	if hand and public_item == item and _view.muzzle and _view.muzzle.is_visible_in_tree():
		return _view.muzzle
	return null


func _visible_state(on: bool, ads: bool) -> void:
	if light_on != on or aiming != ads:
		apply_public(public_item, on, ads)
		players.publish_wield(player_id)


## Holster publicly and cancel firing without removing the equipped inventory stack.
func suspend() -> void:
	reload_left = 0
	_next_ammo = -1
	cooldown_ticks = 0
	generation += 1
	players.avatar_for(player_id).set_generation += 1
	apply_public("", false, false)
	players.publish_wield(player_id)


## Restore the retained public equipment after the incarnation changes.
func resume_equipped() -> void:
	if stack:
		apply_public(STOCK.definition(stack.inventory_item).resource_path, false, false)
		set_owner_item(stack.inventory_item)


## Release transient state before detaching the inventory and actor.
func clear() -> void:
	_view.clear()
	set_owner_item(null)
	stack = null


func _busy() -> bool:
	return (
		actor.is_dead
		or not actor.can_act()
		or actor.network_input_blocked
		or actor.is_sitting
		or actor.is_showing_ui
		or actor.player_interaction_component.carrying.is_carrying
		or players.interactions.has_view(owner_peer)
		or players.containers.has_view(owner_peer)
	)


## Advance even between packets. Only fresh commands supply edges, held input expires upstream.
func tick(delta: float) -> void:
	cooldown_ticks = maxi(0, cooldown_ticks - Phase.ticks(delta))
	var command := actor.current_command
	var fresh := command.sequence > _sequence
	_sequence = maxi(_sequence, command.sequence)
	if not stack or stack not in actor.inventory_data.inventory_slots:
		if stack:
			_select(null)
			players.inventory.flush_actor(actor)
		_actions(command, fresh, "No equipped item")
		return
	var blocked := _busy()
	if reload_left > 0:
		reload_left = maxf(0.0, reload_left - delta)
		if blocked or reload_left == 0:
			reload_left = 0
			if not blocked:
				_reload_ammo()
			_next_ammo = -1
			players.inventory.flush_actor(actor)
	if light_on:
		var item := stack.inventory_item as WieldableItemPD
		item.charge_current = maxf(0, item.charge_current - delta * profile.drain)
		if item.charge_current == 0:
			_visible_state(false, false)
	var guard := ""
	if blocked or not command.has_control:
		_visible_state(light_on, false)
		guard = "Actor busy"
	elif generation != command.wield_generation:
		guard = "Equipment changed"
	else:
		var gun := profile.kind in [&"rifle", &"pistol"]
		_visible_state(light_on, gun and command.is_held(LegacyActorInput.wire(&"input_secondary")))
	_actions(command, fresh, guard)


static func action_key(action: int, sequence: int, ordinal := 0) -> String:
	return "wield/%d/%d/%d" % [action, ordinal, sequence]


func _actions(command: ActorCommand, fresh: bool, guard: String) -> void:
	var counts := {}
	if fresh:
		for edge in command.edges:
			if (
				edge
				not in [
					LegacyActorInput.wire(&"equipment_cycle_ammo"),
					LegacyActorInput.wire(&"equipment_reload"),
					LegacyActorInput.wire(&"input_primary")
				]
			):
				continue
			var ordinal: int = counts.get(edge, 0)
			counts[edge] = ordinal + 1
			var key := action_key(edge, command.sequence, ordinal)
			if feedback.has_result(key):
				continue
			var reason := guard
			if reason.is_empty():
				if edge == LegacyActorInput.wire(&"equipment_reload"):
					reason = start_reload(key)
				elif edge == LegacyActorInput.wire(&"equipment_cycle_ammo"):
					reason = _change_ammo(key)
				else:
					reason = (
						_primary(key) if command.fire_intent and ordinal == 0 else "No fire intent"
					)
			_publish(key, command.sequence, reason)
	# A held sample advances timers only. Each automatic shot has its own fresh command.
	if fresh and command.fire_intent and not counts.has(LegacyActorInput.wire(&"input_primary")):
		var key := action_key(LegacyActorInput.wire(&"input_primary"), command.sequence, 32)
		var reason := guard
		if reason.is_empty():
			var automatic := (
				profile.kind == &"rifle"
				and command.is_held(LegacyActorInput.wire(&"input_primary"))
			)
			reason = _primary(key, true) if automatic else "Trigger released"
		_publish(key, command.sequence, reason)
	elif stack and profile.kind == &"drink" and guard.is_empty():
		_primary()


func _publish(key: String, sequence: int, reason: String) -> void:
	players.actions.publish(
		owner_peer,
		key,
		reason,
		sequence,
		players.avatar_for(player_id).revision,
		_phase_record() if reason and stack and profile else PackedByteArray()
	)


func _primary(key := "", automatic := false) -> String:
	if not stack or cooldown_ticks > 0 or reload_left > 0:
		return "Weapon unavailable"
	var item := stack.inventory_item as WieldableItemPD
	var aim := actor.get_aim_transform()
	var dir := -aim.basis.z.normalized()
	var point := aim.origin
	var accepted := true
	match profile.kind:
		&"rifle", &"pistol":
			accepted = item.charge_current >= 1
		&"light":
			accepted = light_on or item.charge_current > 0
		&"melee":
			var stamina := actor.stamina_attribute
			accepted = not profile.stamina or (stamina and stamina.value_current >= profile.stamina)
	if not accepted:
		return "Weapon unavailable"
	if profile.kind in [&"pistol", &"throw"]:
		if not players.projectiles.launch(player_id, life, stack, profile, aim, key):
			return "Weapon unavailable"
	cooldown_ticks = Phase.ticks(profile.interval)
	var combat: COMBAT = players.combat
	var collision := {}
	var shot := {}
	var end := Vector3.ZERO
	if profile.kind in [&"rifle", &"melee"]:
		end = point + dir * item.wieldable_range
		collision = combat.player_trace(
			actor, point, end, profile.kind == &"melee", automatic, shot
		)
		if not collision.is_empty():
			end = collision.position
	combat.broadcast(player_id, life, public_item, &"fire", point, Vector3.ZERO, end)
	match profile.kind:
		&"rifle", &"melee":
			if not collision.is_empty():
				if is_instance_valid(collision.collider):
					shot.outcome = combat.hit(
						collision.collider, item.wieldable_damage, actor, dir, collision.position
					)
				combat.broadcast(
					player_id, life, public_item, &"impact", collision.position, collision.normal
				)
			combat.report_shot(shot, actor)
			if profile.stamina:
				actor.stamina_attribute.subtract(profile.stamina)
		&"light":
			_visible_state(not light_on, false)
		&"drink":
			for effect in profile.effects:
				effect.use(actor)
			players.flush_attributes(player_id)
	if profile.kind in [&"pistol", &"rifle"]:
		item.charge_current -= 1
	elif profile.kind in [&"drink", &"throw"]:
		GRID.spend(actor.inventory_data, stack, 1)
		if profile.kind == &"drink" or stack.quantity <= 0:
			_select(null)
	players.inventory.flush_actor(actor)
	return ""


## Number of authored ammo units that can fit, respecting charge per unit.
func ammo_needed(ammo: AmmoItemPD) -> int:
	if not stack or reload_left or cooldown_ticks or _busy():
		return 0
	var item := stack.inventory_item as WieldableItemPD
	if item.no_reload or item.ammo_types.is_empty() or item.get_current_ammo().name != ammo.name:
		return 0
	return ceili((item.charge_max - item.charge_current) / maxi(1, ammo.reload_amount))


## Start a server-timed reload. Debit reserve ammo only at completion.
func start_reload(key := "") -> String:
	if not stack:
		return "Reload unavailable"
	var item := stack.inventory_item as WieldableItemPD
	var ammo := item.get_current_ammo()
	if ammo_needed(ammo) <= 0 or actor.inventory_data.find_slots(ammo.name).is_empty():
		return "Reload unavailable"
	return _begin_reload(key)


func _begin_reload(key: String) -> String:
	reload_left = profile.reload_seconds
	if key.is_empty():
		key = "reload/%d" % players.travel.next_serial()
	players.combat.reload_started(
		player_id, life, public_item, actor.get_aim_transform().origin, key
	)
	players.inventory.flush_actor(actor)
	return ""


func _reload_ammo() -> void:
	var item := stack.inventory_item as WieldableItemPD
	if _next_ammo >= 0:
		Exchange.exchange(actor.inventory_data, item, _next_ammo)
		return
	var ammo := item.get_current_ammo()
	for reserve in actor.inventory_data.find_slots(ammo.name):
		var needed := ceili((item.charge_max - item.charge_current) / maxi(1, ammo.reload_amount))
		var spent := mini(reserve.quantity, needed)
		GRID.spend(actor.inventory_data, reserve, spent)
		item.charge_current = minf(
			item.charge_max, item.charge_current + spent * ammo.reload_amount
		)
		if item.charge_current >= item.charge_max:
			break


func _change_ammo(key: String) -> String:
	if not stack:
		return "No equipped item"
	var item := stack.inventory_item as WieldableItemPD
	for step in range(1, item.ammo_types.size()):
		var index := (item.current_ammo_type + step) % item.ammo_types.size()
		if select_ammo(stack, index, key).is_empty():
			return ""
	return "No available ammo type"


## Select the exact server-authored ammo index from the item's quickslot submenu.
func select_ammo(slot: InventorySlotPD, index: int, key := "") -> String:
	var error := _selection_error(slot, index)
	if error:
		return error
	if stack != slot:
		_select(slot)
	if slot.inventory_item.current_ammo_type != index:
		_next_ammo = index
		return _begin_reload(key)
	return ""


func _selection_error(slot: InventorySlotPD, index: int) -> String:
	var item := slot.inventory_item as WieldableItemPD
	if not item or index < 0 or index >= item.ammo_types.size():
		return "Invalid payload"
	if cooldown_ticks or reload_left or _busy():
		return "Actor busy"
	var path := STOCK.definition(item).resource_path
	if path.is_empty() or players.wield_profile(path).kind != &"pistol":
		return "Unsupported wieldable"
	var same := item.current_ammo_type == index
	if not same and actor.inventory_data.find_slots(item.ammo_types[index].name).is_empty():
		return "No reserve ammo"
	if not same:
		var trial := STOCK.private_copy(actor.inventory_data)
		if not Exchange.exchange(
			trial, trial.inventory_slots[slot.origin_index].inventory_item, index
		):
			return "Inventory full"
	return ""


## Capture from the same inventory and timers that Commit validates.
func _phase_record() -> PackedByteArray:
	var data := Phase.seed(
		stack.inventory_item,
		profile,
		generation,
		cooldown_ticks,
		Phase.ticks(reload_left),
		actor.inventory_data
	)
	if _next_ammo >= 0:
		Phase.select(data, stack.inventory_item, _next_ammo, actor.inventory_data)
	return data


## Install sealed state even when the owner uses server movement. Replay the remaining
## sampled occurrences as values only. The action ledger resolves presentation separately.
func restore_phase(block: OwnerCheckpointSnapshot) -> void:
	var row: Dictionary = block.records.get(Phase.KEY, {})
	if not row.is_empty():
		_install_phase(row.payload, block.tick, block.ack)


func _install_phase(data: PackedByteArray, room_tick: int, ack: int) -> void:
	if room_tick < _seed_tick or (room_tick == _seed_tick and ack < _seed_ack):
		return
	if data.size() != Phase.BYTES or not players.inventory.local:
		return
	if data.decode_s32(0) != int(players.inventory.local.snapshot.get("generation", -1)):
		return
	if _pending_reload:
		if _pending_seed.is_empty() or room_tick >= int(_pending_seed[1]):
			_pending_seed = [data, room_tick, ack]
		return
	_seed_tick = room_tick
	_seed_ack = ack
	projected = data.duplicate()
	var prediction := actor.owner_prediction
	if prediction and prediction.active:
		var first := maxi(ack + 1, prediction.newest - prediction.CAPACITY + 1)
		for seq in range(first, prediction.newest + 1):
			var command := prediction.command_at(seq)
			if command:
				projected = Phase.advance(projected, command, room_tick + seq - ack)
				_suffix.erase(seq)
	for seq: int in _suffix.keys():
		if seq <= ack:
			_suffix.erase(seq)
		else:
			projected = Phase.advance(projected, _suffix[seq], room_tick + seq - ack)
	_display_item = null
	_display_charge()


## A reliable inventory transaction can change the magazine or reserve between poses.
func _inventory_seed() -> Array:
	return [_phase_record(), players._tick, _sequence] if profile and stack else []


func _display_charge(item: WieldableItemPD = null) -> void:
	if not item:
		item = actor.player_interaction_component.wieldables.equipped_wieldable_item
	if not item or projected.is_empty() or not projected.decode_s32(Phase.Field.GUN * 4):
		return
	if _display_source != item:
		_display_source = item
		_display_item = null
	var charge := Phase.charge(projected)
	var index := projected.decode_s32(Phase.Field.INDEX * 4)
	if index < 0 or index >= item.ammo_types.size():
		return
	if (
		_display_item
		and _display_item.charge_current == charge
		and _display_item.current_ammo_type == index
		and _display_reserve == projected.decode_s32(Phase.Field.RESERVE * 4)
	):
		return
	if not _display_item:
		_display_item = item.duplicate()
		_display_item.player_interaction_component = actor.player_interaction_component
		_display_item.is_being_wielded = true
	_display_item.charge_current = charge
	_display_item.current_ammo_type = index
	_display_reserve = projected.decode_s32(Phase.Field.RESERVE * 4)
	var ammo := item.ammo_types[index]
	actor.player_interaction_component.updated_wieldable_data.emit(
		_display_item, _display_reserve, ammo if _display_reserve else null
	)


## Sample once after carry has consumed primary and before freezing the movement command.
func predict(command: ActorCommand, delta: float) -> void:
	if command.sequence <= sampled_sequence:
		return
	sampled_sequence = command.sequence
	var item := actor.player_interaction_component.wieldables.equipped_wieldable_item
	if not profile or not item or STOCK.definition(item).resource_path != public_item:
		return
	var local_generation: int = players.inventory.local.snapshot.get("generation", 0)
	var can_use := command.has_control and not _busy() and _pending_reload.is_empty()
	var gun := profile.kind in [&"rifle", &"pistol"]
	_owner_ads = can_use and gun and command.is_held(LegacyActorInput.wire(&"input_secondary"))
	_view.state(light_on, _owner_ads, profile)
	if _pending_reload:
		return
	var prediction := actor.owner_prediction
	if prediction and prediction.active and prediction.baseline.tick >= _seed_tick:
		var row: Dictionary = prediction.record_history.current.get(Phase.KEY, {})
		if not row.is_empty() and row.payload.decode_s32(0) == local_generation:
			projected = row.payload.duplicate()
	if players.multiplayer.is_server() and stack:
		projected = _phase_record()
	elif projected.is_empty() or projected.decode_s32(0) != local_generation:
		projected = Phase.seed(item, profile, local_generation, 0, 0, actor.inventory_data)
	var elapsed := Phase.ticks(delta)
	var ready := can_use and Phase.ready(projected, elapsed)
	var reload_pressed := LegacyActorInput.wire(&"equipment_reload") in command.edges
	var trigger := LegacyActorInput.wire(&"input_primary") in command.edges
	trigger = (
		trigger
		or (profile.kind == &"rifle" and command.is_held(LegacyActorInput.wire(&"input_primary")))
	)
	if (
		ready
		and LegacyActorInput.wire(&"equipment_cycle_ammo") in command.edges
		and profile.kind == &"pistol"
	):
		for offset in range(1, item.ammo_types.size()):
			var index := (item.current_ammo_type + offset) % item.ammo_types.size()
			if preview_selection(
				action_key(LegacyActorInput.wire(&"equipment_cycle_ammo"), command.sequence),
				item,
				index
			):
				break
	elif ready and reload_pressed and Phase.can_reload(projected, elapsed):
		var key := action_key(LegacyActorInput.wire(&"equipment_reload"), command.sequence)
		_preview_reload(key)
	elif ready and trigger and (not gun or Phase.charge(projected) >= 1):
		var ordinal := 0 if LegacyActorInput.wire(&"input_primary") in command.edges else 32
		var key := action_key(LegacyActorInput.wire(&"input_primary"), command.sequence, ordinal)
		var resources := []
		var play := _play_fire.bind(key, item, resources)
		var stop := _cancel_effect.bind(key, resources)
		command.fire_view_tick = players.world.clock.displayed
		command.fire_intent = feedback.start(key, Feedback.Policy.TENTATIVE, play, stop)
	if players.multiplayer.is_server():
		return
	if not prediction or not prediction.active:
		var frozen := preload("net_command_channel.gd").freeze(command)
		if not frozen:
			return
		_suffix[command.sequence] = frozen
		if _suffix.size() > Feedback.LIMIT:
			_suffix.erase(_suffix.keys()[0])
	projected = Phase.advance(projected, command, 0, elapsed)
	_display_charge()


func preview_selection(key: String, item: WieldableItemPD, index: int) -> bool:
	if not item or index < 0 or index >= item.ammo_types.size() or index == item.current_ammo_type:
		return false
	var inv := actor.inventory_data
	if inv.find_slots(item.ammo_types[index].name).is_empty() or _busy():
		return false
	var path := STOCK.definition(item).resource_path
	var selected: PROFILE = players.wield_profile(path)
	if selected.kind != &"pistol" or (not projected.is_empty() and not Phase.ready(projected, 0)):
		return false
	var resources := []
	var play := _play_selection.bind(key, item, path, selected, index, resources)
	return feedback.start(key, Feedback.Policy.TENTATIVE, play, _cancel_effect.bind(key, resources))


func _play_selection(
	key: String,
	item: WieldableItemPD,
	path: String,
	selected: PROFILE,
	index: int,
	resources: Array
) -> void:
	if key.begins_with("wield/inventory/"):
		_before_reload = projected.duplicate()
		_pending_reload = key
		var gen: int = players.inventory.local.snapshot.get("generation", 0)
		projected = Phase.seed(
			item, selected, gen, 0, Phase.ticks(selected.reload_seconds), actor.inventory_data
		)
		Phase.select(projected, item, index, actor.inventory_data)
		_display_charge(item)
	if path == public_item:
		_play_reload(path, key, resources)
	else:
		_clear_wheel()
		_wheel_key = key
		_wheel_item = path
		_wheel_view = VIEW.new()
		_wheel_view.equip(actor, item, selected)
		if _view.model:
			_view.model.hide()
		_wheel_view.play(selected.reload_clip)
		_animation_key = key
		_reload_resources = resources
		resources.append(
			players.combat.present(
				actor, selected, &"reload", actor.get_aim_transform().origin, Vector3.ZERO
			)
		)


func _clear_wheel() -> void:
	if _wheel_view:
		_wheel_view.clear()
		_wheel_view = null
		if _view.model:
			_view.model.show()
	_wheel_key = ""
	_wheel_item = ""


func preview_top_up(key: String, ammo: AmmoItemPD, units: int) -> void:
	var item := actor.player_interaction_component.wieldables.equipped_wieldable_item
	if item and profile and not item.no_reload and item.get_current_ammo().name == ammo.name:
		if item.charge_current < item.charge_max and not _busy():
			if _pending_reload.is_empty() and (projected.is_empty() or Phase.ready(projected, 0)):
				_before_reload = projected.duplicate()
				_pending_reload = key
				var gen: int = players.inventory.local.snapshot.get("generation", 0)
				projected = Phase.seed(
					item, profile, gen, 0, Phase.ticks(profile.reload_seconds), actor.inventory_data
				)
				var reserve := projected.decode_s32(Phase.Field.RESERVE * 4)
				projected.encode_s32(Phase.Field.RESERVE * 4, reserve + units)
				_display_charge()
				_preview_reload(key)


func bind_feedback(ledger: Feedback) -> void:
	feedback = ledger
	feedback.cancelled.connect(_cancel_transaction)
	feedback.resolved.connect(_resolved)


func _resolved(row: Dictionary) -> void:
	if row.has("phase"):
		_install_phase(row.phase, row.tick, row.sequence)


func _cancel_transaction(key: String, reason: String) -> void:
	if key.begins_with("inventory/") or key.begins_with("interact/"):
		feedback.cancel("wield/" + key, reason)


func _preview_reload(key: String) -> void:
	var resources := []
	var play := _play_reload.bind(public_item, key, resources)
	feedback.start(key, Feedback.Policy.TENTATIVE, play, _cancel_effect.bind(key, resources))


func _play_fire(key: String, owner_item: WieldableItemPD, resources: Array) -> void:
	_animation_key = key
	_view.play(profile.fire_clip)
	var eye := actor.get_aim_transform().origin
	resources.append(players.combat.present(actor, profile, &"fire", eye, Vector3.ZERO, resources))
	resources.append(_predict_beam(owner_item))
	if profile.kind in [&"pistol", &"throw"]:
		players.projectiles.preview(key, actor, owner_item, profile)


func _cancel_effect(_reason: String, key: String, resources: Array) -> void:
	if key == _pending_reload and key:
		_pending_reload = ""
		projected = _before_reload
		_display_item = null
		if not _pending_seed.is_empty():
			_install_phase(_pending_seed[0], _pending_seed[1], _pending_seed[2])
		else:
			set_owner_item(actor.player_interaction_component.wieldables.equipped_wieldable_item)
			_display_charge()
		_pending_seed.clear()
		_before_reload = PackedByteArray()
	players.projectiles.cancel_preview(key)
	if key == _wheel_key and _wheel_view:
		_clear_wheel()
	if not key.is_empty() and _animation_key == key:
		_animation_key = ""
		_view.cancel()
	for node: Variant in resources:
		if is_instance_valid(node):
			node.queue_free()


## A confirmed server-originated top-up and an input reload use the same presentation key.
func present_reload(key: String) -> void:
	if key == _pending_reload:
		_pending_reload = ""
		if not _pending_seed.is_empty():
			var confirmed: PackedByteArray = _pending_seed[0]
			if confirmed.decode_s32(Phase.Field.LOADING * 4) > 0:
				_install_phase(confirmed, _pending_seed[1], _pending_seed[2])
		_pending_seed.clear()
		_before_reload = PackedByteArray()
	feedback.start(key, Feedback.Policy.WAIT, _play_reload.bind(public_item, key, []))
	feedback.confirm(key)


func _play_reload(item: String, key: String, resources: Array) -> void:
	if item == public_item and profile:
		_reload_resources = resources
		_animation_key = key
		_view.play(profile.reload_clip)
		resources.append(
			players.combat.present(
				actor, profile, &"reload", actor.get_aim_transform().origin, Vector3.ZERO
			)
		)


## The owner's ray runs from the viewmodel muzzle to its own camera hit, like offline.
func _predict_beam(owner_item: WieldableItemPD) -> Node:
	if not profile.tracer:
		return null
	var aim := actor.get_aim_transform()
	var end := aim.origin - aim.basis.z.normalized() * owner_item.wieldable_range
	var collision := COMBAT.trace(actor, aim.origin, end)
	if not collision.is_empty():
		end = collision.position
	var start := _view.muzzle.global_position if _view.muzzle else aim.origin
	return players.combat.beam(actor, profile, start, end)


func cancel_prediction(keep := "") -> void:
	if feedback:
		for key: String in feedback.pending.keys():
			if key != keep and key.begins_with("wield/"):
				feedback.cancel(key, "Equipment changed")
	if keep.is_empty():
		_pending_reload = ""
		_pending_seed.clear()
		_before_reload = PackedByteArray()
		_clear_wheel()
		_cancel_effect("Interrupted", _animation_key, _reload_resources)
		_reload_resources = []
	projected.clear()
	_suffix.clear()
	_display_item = null
