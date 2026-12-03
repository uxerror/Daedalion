extends RefCounted

const Rifle := preload("res://addons/cogito/InventoryPD/Items/Cogito_LaserRifle.tres")

var shots := 0
var last_blocker := ""
var suspensions := {}
var inject_desync := false


func stage(room: Node, actor: CogitoPlayerAdvanced, op: String) -> void:
	var avatar = room.avatar_for(actor.get_meta(&"net_player_id"))
	if op in ["soak_prop", "soak_carry"]:
		var barrel: RigidBody3D = room.active_level().get_node("barrel2")
		var grip: CogitoCarryableComponent = barrel.get_node("CarryableComponent")
		var pic := actor.player_interaction_component
		if op == "soak_prop":
			barrel.freeze = true
			barrel.global_position = pic.carryable_position.global_position
			barrel.global_position += (
				pic.targeting.get_look_direction() * grip.carry_distance_offset
			)
			barrel.force_update_transform()
		else:
			var grant: Dictionary = room.carry.grab(grip, pic)
			print("NET SOAK GRANT ", JSON.stringify(grant))
	else:
		if not room.combat.shot_resolved.is_connected(_shot):
			room.combat.shot_resolved.connect(_shot)
		var slots := actor.inventory_data.find_slots(Rifle.name)
		if slots.is_empty():
			var slot := InventorySlotPD.new()
			slot.inventory_item = Rifle
			preload("res://addons/cogito/Networking/net_grid.gd").insert(
				actor.inventory_data, slot, 1, false
			)
			slots = actor.inventory_data.find_slots(Rifle.name)
		var stack: InventorySlotPD = slots[0]
		stack.inventory_item.charge_current = 3
		if avatar.wield.stack != stack:
			avatar.wield.equip(stack)
		room.inventory.flush_actor(actor)


func _shot(row: Dictionary) -> void:
	shots += 1
	last_blocker = row.first_blocker


func sample(travel: Node, actor: CogitoPlayerAdvanced) -> Dictionary:
	if actor and actor.owner_prediction:
		var prediction := actor.owner_prediction
		if not prediction.measurement_event.is_connected(_event):
			prediction.measure_replay = true
			prediction.measurement_event.connect(_event)
	var counts := {"avatars": 0, "grants": 0, "handles": 0, "hit_bodies": 0, "profiles": 0}
	for room: Node in travel.levels.values():
		counts.avatars += room._avatars.size()
		counts.grants += room.carry._grants.size()
		counts.handles += room.world.entities.objects.size()
		counts.profiles += room.world.entities.simulation._profiles.size()
		if room.world.hit_history:
			counts.hit_bodies += room.world.hit_history._bodies.size()
	return {
		"counts": counts,
		"bytes": OS.get_static_memory_usage(),
		"suspensions": suspensions,
		"shots": shots,
		"last_blocker": last_blocker,
		"armed": actor != null and actor.get_meta(&"net_wield").public_item != "",
		"carrying": actor != null and actor.player_interaction_component.carrying.is_carrying,
		"rest": actor != null and actor.velocity.length() < 0.01,
	}


func profile_census(travel: Node) -> Dictionary:
	var counts := {}
	for room: Node in travel.levels.values():
		for node in room.world.entities.simulation._profiles:
			var kind := "freed"
			if is_instance_valid(node):
				kind = node.get_class() if node.is_inside_tree() else "detached"
			counts[kind] = int(counts.get(kind, 0)) + 1
	return counts


func _event(kind: String, reason: String, _seq: int, _collider: int) -> void:
	if kind == "suspend":
		suspensions[reason] = int(suspensions.get(reason, 0)) + 1
