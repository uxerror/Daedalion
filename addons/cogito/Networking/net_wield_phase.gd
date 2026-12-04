extends RefCounted
## Owner-only Input record. All times are measured in physics ticks. Advancing a
## command changes only these values, including during a movement correction.

enum Field {
	GENERATION,
	COOLDOWN,
	LOADING,
	INTERVAL,
	DURATION,
	INDEX,
	GUN,
	CHARGE,
	RESERVE,
	CAPACITY,
	UNIT,
	ALTERNATE,
	ALT_UNITS,
	ALT_UNIT_SIZE,
	COUNT
}
const KEY := Vector2i(1, 3)

const BYTES := Field.COUNT * 4


static func ticks(seconds: float) -> int:
	return ceili(seconds * Engine.physics_ticks_per_second - 0.00001)


static func seed(
	item: WieldableItemPD,
	profile: RefCounted,
	generation: int,
	cooldown: int,
	loading: int,
	inventory: CogitoInventory
) -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(BYTES)
	data.encode_s32(Field.GENERATION * 4, generation)
	data.encode_s32(Field.COOLDOWN * 4, cooldown)
	data.encode_s32(Field.LOADING * 4, loading)
	data.encode_s32(Field.INTERVAL * 4, ticks(profile.interval))
	data.encode_s32(Field.DURATION * 4, ticks(profile.reload_seconds))
	data.encode_s32(Field.GUN * 4, int(profile.kind in [&"pistol", &"rifle"]))
	data.encode_float(Field.CAPACITY * 4, item.charge_max)
	data.encode_s32(Field.ALTERNATE * 4, -1)
	if not item.no_reload and not item.ammo_types.is_empty():
		select(data, item, item.current_ammo_type, inventory)
		for offset in range(1, item.ammo_types.size()):
			var index := (item.current_ammo_type + offset) % item.ammo_types.size()
			var ammo := item.ammo_types[index]
			var count := _units(inventory, ammo)
			if count > 0:
				data.encode_s32(Field.ALTERNATE * 4, index)
				data.encode_s32(Field.ALT_UNITS * 4, count)
				data.encode_s32(Field.ALT_UNIT_SIZE * 4, maxi(1, ammo.reload_amount))
				break
	data.encode_float(Field.CHARGE * 4, item.charge_current)
	return data


static func _units(inventory: CogitoInventory, ammo: AmmoItemPD) -> int:
	var units := 0
	for slot in inventory.find_slots(ammo.name):
		units += slot.quantity
	return units


static func ready(data: PackedByteArray, elapsed: int) -> bool:
	return (
		data.decode_s32(Field.COOLDOWN * 4) <= elapsed
		and data.decode_s32(Field.LOADING * 4) <= elapsed
	)


static func can_reload(data: PackedByteArray, elapsed: int) -> bool:
	return (
		ready(data, elapsed)
		and data.decode_s32(Field.RESERVE * 4) > 0
		and charge(data) < data.decode_float(Field.CAPACITY * 4)
	)


static func charge(data: PackedByteArray) -> float:
	return data.decode_float(Field.CHARGE * 4)


static func advance(
	data: PackedByteArray, command: ActorCommand, _tick: int, elapsed := 1
) -> PackedByteArray:
	var cooldown := maxi(0, data.decode_s32(Field.COOLDOWN * 4) - elapsed)
	var loading := data.decode_s32(Field.LOADING * 4)
	if loading > 0:
		loading = maxi(0, loading - elapsed)
		if loading == 0:
			var unit := maxi(1, data.decode_s32(Field.UNIT * 4))
			var capacity := data.decode_float(Field.CAPACITY * 4)
			var reserve := data.decode_s32(Field.RESERVE * 4)
			var used := mini(reserve, ceili((capacity - charge(data)) / unit))
			data.encode_float(Field.CHARGE * 4, minf(capacity, charge(data) + used * unit))
			data.encode_s32(Field.RESERVE * 4, reserve - used)
	data.encode_s32(Field.LOADING * 4, loading)
	data.encode_s32(Field.COOLDOWN * 4, cooldown)
	if not command.has_control or command.wield_generation != data.decode_s32(0):
		return data
	if (
		LegacyActorInput.wire(&"equipment_cycle_ammo") in command.edges
		and ready(data, 0)
		and data.decode_s32(Field.ALTERNATE * 4) >= 0
	):
		data.encode_s32(Field.INDEX * 4, data.decode_s32(Field.ALTERNATE * 4))
		data.encode_s32(Field.RESERVE * 4, data.decode_s32(Field.ALT_UNITS * 4))
		data.encode_s32(Field.UNIT * 4, data.decode_s32(Field.ALT_UNIT_SIZE * 4))
		data.encode_s32(Field.ALTERNATE * 4, -1)
		data.encode_float(Field.CHARGE * 4, 0)
		data.encode_s32(Field.LOADING * 4, data.decode_s32(Field.DURATION * 4))
	elif command.fire_intent and ready(data, 0):
		if not data.decode_s32(Field.GUN * 4) or charge(data) >= 1:
			data.encode_s32(Field.COOLDOWN * 4, data.decode_s32(Field.INTERVAL * 4))
			if data.decode_s32(Field.GUN * 4):
				data.encode_float(Field.CHARGE * 4, charge(data) - 1)
	elif LegacyActorInput.wire(&"equipment_reload") in command.edges and can_reload(data, 0):
		data.encode_s32(Field.LOADING * 4, data.decode_s32(Field.DURATION * 4))
	return data


static func select(
	data: PackedByteArray, item: WieldableItemPD, index: int, inventory: CogitoInventory
) -> void:
	var ammo := item.ammo_types[index]
	data.encode_float(Field.CHARGE * 4, 0)
	data.encode_s32(Field.INDEX * 4, index)
	data.encode_s32(Field.RESERVE * 4, _units(inventory, ammo))
	data.encode_s32(Field.UNIT * 4, maxi(1, ammo.reload_amount))
