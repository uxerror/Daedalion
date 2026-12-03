extends Node
## Authority sweeps each ballistic step. Views sample the launch on the room clock.

## A new or baselined flight. Dedicated authority supplies a null visual.
signal launched(id: int, visual: Node3D)
## A live flight ended on impact, expiry or loss of its shooter.
signal ended(id: int, impact: bool)

const Ballistic := preload("net_ballistic_path.gd")
const STOCK := preload("net_stock.gd")
const PROFILE := preload("net_wield_profile.gd")
const COMBAT := preload("net_combat_events.gd")

## Optional authority policy for weapon exposure: (target, instigator, damage_allowed) -> bool.
## The default suppresses both direct damage and status on a protected player target.
var element_contact_policy: Callable

var _serial := 0
var _flights := {}
var _tentative := {}


func _ready() -> void:
	# Seal the segment after Players advances the room clock and commits launches.
	process_physics_priority = 101


## Launch only from the equipped server definition and its current ammo selection.
func launch(
	shooter: String,
	life: int,
	stack: InventorySlotPD,
	profile: PROFILE,
	aim: Transform3D,
	key := ""
) -> bool:
	var item := stack.inventory_item as WieldableItemPD
	var index := item.current_ammo_type
	if not multiplayer.is_server() or index < 0 or index >= profile.projectiles.size():
		return false
	var scene := profile.projectiles[index]
	if not scene:
		return false
	var row := {
		"shooter": shooter,
		"life": life,
		"key": key,
		"revision": get_parent().avatar_for(shooter).revision,
		"item": STOCK.definition(item).resource_path,
		"index": index,
		"pos": aim.origin,
		"velocity": -aim.basis.z.normalized() * profile.speed,
		"muzzle": aim.basis.orthonormalized() * profile.muzzle_basis,
		"carry_template": profile.kind == &"throw",
	}
	var recoverable := stack if profile.kind == &"throw" else STOCK.pickup_template(scene)
	return _launch(row, scene, item.wieldable_damage, recoverable)


## Use the configured NPC weapon and its registered owner as the projectile archetype.
func launch_npc(npc: CogitoNPC, start: Vector3, direction: Vector3) -> bool:
	if not multiplayer.is_server() or not npc.weapon or not npc.weapon.projectile_prefab:
		return false
	var scene := npc.weapon.projectile_prefab
	var row := {
		"npc": get_parent().world.entities.id_for(npc),
		"pos": start,
		"velocity": direction * npc.weapon.projectile_velocity,
	}
	# Offline NPC shots take the Bullet_Point basis as the projectile's whole orientation.
	var point := npc.weapon.get_node_or_null("%Bullet_Point") as Node3D
	if point and point.is_inside_tree():
		row.basis = point.global_basis.orthonormalized()
	return _launch(row, scene, npc.weapon.npc_wieldable_damage, STOCK.pickup_template(scene))


func _launch(row: Dictionary, scene: PackedScene, damage: float, pickup: InventorySlotPD) -> bool:
	var instance := scene.instantiate()
	var template := instance as CogitoProjectile
	if not template:
		instance.free()
		return false
	# Offline: pistols replace the root basis with Bullet_Point's; throwables are parented
	# under Bullet_Point and keep their own root rotation on top of it.
	if row.has("muzzle"):
		var muzzle: Basis = row.muzzle
		row.basis = muzzle * template.basis if row.carry_template else muzzle
		row.erase("muzzle")
		row.erase("carry_template")
	var lifespan := template.get_node_or_null("Lifespan") as Timer
	row.launch_tick = get_parent()._tick
	row.rate = Engine.physics_ticks_per_second
	var gravity: Vector3 = ProjectSettings.get_setting("physics/3d/default_gravity_vector")
	gravity *= float(ProjectSettings.get_setting("physics/3d/default_gravity"))
	row.gravity = gravity * template.gravity_scale
	_serial += 1
	row.id = _serial
	var flight := _create(row, template)
	flight.damage = damage
	flight.remaining = lifespan.wait_time if lifespan and lifespan.autostart else 30.0
	flight.element = template.impact_element
	flight.buildup = template.impact_element_amount
	flight.element_damage = template.impact_damage
	var props := template.get_node_or_null("CogitoProperties") as CogitoProperties
	# Absence of properties and the unflagged material are distinct in CogitoProjectile.
	flight.material = props.material_properties if props else -1
	flight.burning = props != null and props.ignite_on_ready
	var wet_flag := CogitoProperties.ElementalProperties.WET
	flight.wet = props != null and (props.elemental_properties & wet_flag) != 0
	if not template.destroy_on_impact and pickup:
		flight.pickup = STOCK.copy_stack(pickup, 1)
	template.free()
	for peer: int in get_parent().observers():
		var public_row := row.duplicate()
		if row.has("shooter") and get_parent().avatar_for(row.shooter).wield.owner_peer != peer:
			public_row.erase("key")
		_spawn.rpc_id(peer, get_parent().world.entities.epoch, public_row)
	return true


func _create(row: Dictionary, template: Node3D) -> Dictionary:
	var visual: Node3D
	var owner_view := {}
	if not multiplayer.is_server() or get_parent().local_actor:
		var key: String = row.get("key", "")
		var trial: Dictionary = _tentative.get(key, {})
		if not trial.is_empty() and trial.life == row.life and trial.revision == row.revision:
			visual = trial.visual
			_tentative.erase(key)
			visual.global_basis = row.basis
			if not multiplayer.is_server():
				owner_view = trial
				owner_view.row = row
				owner_view.stopped = false
				_present_owner(owner_view)
		else:
			visual = _visual(row, template)
	var flight := {"row": row, "visual": visual, "clear_tick": row.launch_tick}
	if not owner_view.is_empty():
		flight.owner_view = owner_view
	get_parent().world.entities.simulation.bind_flight(row.id, row)
	_flights[row.id] = flight
	launched.emit(row.id, visual)
	return flight


func _visual(row: Dictionary, template: Node3D) -> Node3D:
	var visual := Node3D.new()
	# Copy only renderable geometry, including its transform relative to the authored root.
	for source: Node3D in template.find_children("*", "GeometryInstance3D", true, false):
		if not (source is MeshInstance3D or source is CSGShape3D):
			continue
		var part := source.duplicate(0) as Node3D
		for child in part.get_children():
			child.free()
		part.set_script(null)
		if part is CSGShape3D:
			part.use_collision = false
		var xf := source.transform
		var ancestor := source.get_parent()
		while ancestor is Node3D and ancestor != template:
			xf = ancestor.transform * xf
			ancestor = ancestor.get_parent()
		part.transform = xf
		visual.add_child(part)
	get_parent().active_level().add_child(visual)
	visual.global_position = row.pos
	var direction: Vector3 = row.velocity.normalized()
	if row.get("basis") is Basis:
		visual.global_basis = row.basis
	elif not direction.is_zero_approx():
		var up := Vector3.RIGHT if absf(direction.y) > 0.99 else Vector3.UP
		visual.global_basis = Basis.looking_at(direction, up) * template.basis
	return visual


## Owner mesh exists before delivery. Its ray may stop the visual, never apply a hit.
func preview(
	key: String, actor: CogitoPlayerAdvanced, item: WieldableItemPD, profile: PROFILE
) -> void:
	var index := item.current_ammo_type
	if index < 0 or index >= profile.projectiles.size() or not profile.projectiles[index]:
		return
	var template := profile.projectiles[index].instantiate() as CogitoProjectile
	if not template:
		return
	var aim := actor.get_aim_transform()
	var gravity: Vector3 = ProjectSettings.get_setting("physics/3d/default_gravity_vector")
	var frame := Engine.get_physics_frames()
	var clock: RefCounted = get_parent().world.clock
	var tick: int = maxi(0, clock.latest + frame - clock.physics_frame)
	var predictor := actor.owner_prediction
	if predictor and predictor.active:
		tick = predictor.baseline.tick + actor.current_command.sequence - predictor.baseline.ack
	var row := {
		"launch_tick": tick,
		"rate": Engine.physics_ticks_per_second,
		"pos": aim.origin,
		"velocity": -aim.basis.z.normalized() * profile.speed,
		"gravity":
		(
			gravity
			* float(ProjectSettings.get_setting("physics/3d/default_gravity"))
			* template.gravity_scale
		),
		"basis": aim.basis.orthonormalized() * profile.muzzle_basis
	}
	if profile.kind == &"throw":
		row.basis *= template.basis
	var avatar: Variant = get_parent().actions.local_avatar()
	_tentative[key] = {
		"visual": _visual(row, template),
		"actor": actor,
		"row": row,
		"life": avatar.lifetime,
		"revision": avatar.revision,
		"stopped": false,
		"start_frame": frame,
		"shown_tick": tick
	}
	template.free()


func cancel_preview(key: String) -> void:
	if _tentative.has(key):
		_tentative[key].visual.queue_free()
		_tentative.erase(key)


## Capture ballistic simulation without a view node. Record whether a recoverable pickup exists.
func capture() -> Array[Dictionary]:
	var records: Array[Dictionary] = []
	for flight: Dictionary in _flights.values():
		var fields := flight.duplicate()
		fields.row = flight.row.duplicate()
		fields.row.pos = Ballistic.position(flight.row, flight.clear_tick)
		fields.row.velocity = Ballistic.velocity(flight.row, flight.clear_tick)
		for field: String in ["key", "revision", "launch_tick", "rate"]:
			fields.row.erase(field)
		fields.erase("clear_tick")
		fields.erase("visual")
		fields.pickup = flight.has("pickup")
		records.append(fields)
	return records


## An old player life expires on disconnect. NPCs can resume a flight in their restored world.
func restore(records: Array) -> Error:
	for fields: Dictionary in records:
		var row: Dictionary = fields.row.duplicate()
		row.launch_tick = get_parent()._tick
		row.rate = Engine.physics_ticks_per_second
		_serial = maxi(_serial, row.id)
		if not row.has("npc"):
			continue
		var npc := get_parent().world.entities.live_object(row.npc) as CogitoNPC
		if not npc:
			continue
		if not npc.weapon or not npc.weapon.projectile_prefab:
			return ERR_CANT_CREATE
		var scene := npc.weapon.projectile_prefab
		var flight := fields.duplicate(true)
		flight.erase("pickup")
		if fields.pickup:
			var template := STOCK.pickup_template(scene)
			if not template:
				return ERR_CANT_CREATE
			flight.pickup = STOCK.copy_stack(template, 1)
		flight.row = row
		flight.clear_tick = row.launch_tick
		flight.visual = null
		if get_parent().get_parent().local_id != "":
			var model := scene.instantiate() as Node3D
			flight.visual = _visual(row, model)
			model.free()
		get_parent().world.entities.simulation.bind_flight(row.id, row)
		_flights[row.id] = flight
	return OK


## Late joiners receive each active launch and its latest collision-cleared room tick.
func baseline(peer: int) -> void:
	for flight: Dictionary in _flights.values():
		var row: Dictionary = flight.row.duplicate()
		row.erase("key")
		_spawn.rpc_id(peer, get_parent().world.entities.epoch, row, flight.clear_tick)


@rpc("authority", "call_remote", "reliable", 2)
func _spawn(epoch: int, row: Dictionary, cleared := -1) -> void:
	if get_parent().world.entities.epoch != epoch or _flights.has(row.id):
		return
	var scene: PackedScene
	if row.has("npc"):
		var npc := get_parent().world.entities.live_object(row.npc) as CogitoNPC
		if not npc or not npc.weapon:
			return
		scene = npc.weapon.projectile_prefab
	else:
		var profile: PROFILE = get_parent().wield_profile(row.item)
		scene = profile.projectiles[row.index]
	var template := scene.instantiate() as Node3D
	var flight := _create(row, template)
	flight.clear_tick = maxi(row.launch_tick, cleared)
	template.free()


func _physics_process(delta: float) -> void:
	for trial: Dictionary in _tentative.values():
		_present_owner(trial)
	if not multiplayer.is_server():
		for flight: Dictionary in _flights.values():
			if flight.has("owner_view"):
				_present_owner(flight.owner_view)
		return
	var tick: int = get_parent()._tick
	for id: int in _flights.keys():
		var flight: Dictionary = _flights[id]
		if tick > flight.clear_tick:
			_step(id, flight, tick, delta)
	if tick % 3 == 0 and not _flights.is_empty():
		var ids := PackedInt64Array(_flights.keys())
		for peer: int in get_parent().observers():
			_cleared.rpc_id(peer, get_parent().world.entities.epoch, tick, ids)


func _present_owner(view: Dictionary) -> void:
	if view.stopped or not is_instance_valid(view.actor):
		return
	var visual: Node3D = view.visual
	view.shown_tick = view.row.launch_tick + Engine.get_physics_frames() - view.start_frame
	var point := Ballistic.position(view.row, view.shown_tick)
	if not point.is_equal_approx(visual.global_position):
		var hit := COMBAT.trace(view.actor, visual.global_position, point)
		view.stopped = not hit.is_empty()
		visual.global_position = hit.get("position", point)


@rpc("authority", "call_remote", "unreliable", 1)
func _cleared(epoch: int, tick: int, ids: PackedInt64Array) -> void:
	if get_parent().world.entities.epoch != epoch:
		return
	for id in ids:
		if _flights.has(id):
			_flights[id].clear_tick = maxi(_flights[id].clear_tick, tick)


func present(tick: float) -> void:
	for flight: Dictionary in _flights.values():
		if flight.visual and not flight.has("owner_view"):
			flight.visual.global_position = Ballistic.position(
				flight.row, minf(tick, flight.clear_tick)
			)


func _step(id: int, flight: Dictionary, tick: int, delta: float) -> void:
	var row: Dictionary = flight.row
	var start := Ballistic.position(row, flight.clear_tick)
	var next := Ballistic.position(row, tick)
	var actor: CollisionObject3D
	if row.has("npc"):
		actor = get_parent().world.entities.live_object(row.npc) as CogitoNPC
	else:
		var avatar: Variant = get_parent().avatar_for(row.shooter)
		if avatar and avatar.lifetime == row.life:
			actor = avatar.actor
	if not actor:
		_finish(id, false)
		return
	var hit := COMBAT.trace(actor, start, next)
	flight.remaining -= delta
	if hit.is_empty():
		flight.clear_tick = tick
		if flight.visual:
			flight.visual.global_position = next
		if flight.remaining <= 0:
			_finish(id, false)
		return
	var point: Vector3 = hit.position
	var dir := Ballistic.velocity(row, tick).normalized()
	_finish(id, true)
	var combat: COMBAT = get_parent().combat
	var props := CogitoProperties.get_properties_of(hit.collider)
	var soft := CogitoProperties.MaterialProperties.SOFT
	var soft_contact: bool = props and flight.material == soft and props.material_properties == soft
	var allowed := true
	if hit.collider is CogitoPlayer:
		allowed = get_parent().death.allows_damage(hit.collider, actor)
	if allowed and (row.has("npc") or flight.material < 0 or soft_contact):
		combat.hit(hit.collider, flight.damage, actor, dir, point)
	# These are the contact reactions from the shipped burning and wet dart scenes.
	var expose := allowed
	if element_contact_policy.is_valid():
		expose = element_contact_policy.call(hit.collider, actor, allowed)
	if expose and props:
		var flammable := CogitoProperties.ElementalProperties.FLAMMABLE
		if flight.burning and props.elemental_properties & flammable:
			props.set_on_fire()
		if flight.wet:
			props.make_wet()
	if expose and flight.element != CogitoProperties.Element.PHYSICAL:
		CogitoProperties.apply_element_to(hit.collider, flight.element, flight.buildup, actor)
	if allowed and flight.element != CogitoProperties.Element.PHYSICAL:
		CogitoProperties.deal_elemental_damage(
			hit.collider, flight.element_damage, flight.element, actor, dir, point
		)
	if not row.has("npc"):
		combat.broadcast(row.shooter, row.life, row.item, &"impact", point, hit.normal)
	if flight.has("pickup"):
		get_parent().spawner.spawn_item(flight.pickup, 1, point - dir * 0.12)


func _finish(id: int, impact: bool) -> void:
	var epoch: int = get_parent().world.entities.epoch
	_remove(epoch, id, impact)
	for peer: int in get_parent().observers():
		_remove.rpc_id(peer, epoch, id, impact)


@rpc("authority", "call_remote", "reliable", 2)
func _remove(epoch: int, id: int, impact: bool) -> void:
	if get_parent().world.entities.epoch == epoch and _flights.has(id):
		if _flights[id].visual:
			_flights[id].visual.queue_free()
		get_parent().world.entities.simulation.flights.erase(id)
		_flights.erase(id)
		ended.emit(id, impact)


## Discard all flights before unloading the level. Serial numbers survive rebinding.
func clear() -> void:
	for key: String in _tentative.keys():
		cancel_preview(key)
	if get_parent().world.entities.simulation:
		get_parent().world.entities.simulation.flights.clear()
	for flight: Dictionary in _flights.values():
		if is_instance_valid(flight.visual):
			flight.visual.queue_free()
	_flights.clear()
