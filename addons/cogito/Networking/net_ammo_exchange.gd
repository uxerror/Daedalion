extends RefCounted
## Exchange at reload completion. The incoming reserve can free the only slot
## available for the old magazine. A failed placement restores every grid alias.

const Grid := preload("net_grid.gd")


static func exchange(inv: CogitoInventory, item: WieldableItemPD, index: int) -> bool:
	var incoming := item.ammo_types[index]
	var unit := maxi(1, incoming.reload_amount)
	var needed := ceili(item.charge_max / unit)
	var cells := inv.inventory_slots.duplicate()
	var spent := {}
	var loaded := 0
	for source in inv.find_slots(incoming.name):
		var count := mini(source.quantity, needed - loaded)
		spent[source] = source.quantity
		Grid.spend(inv, source, count)
		loaded += count
		if loaded == needed:
			break
	if loaded == 0:
		return false
	var old := InventorySlotPD.new()
	old.inventory_item = item.get_current_ammo()
	var amount := floori(item.charge_current / maxi(1, item.get_current_ammo().reload_amount))
	if amount and not Grid.insert(inv, old, amount, false):
		inv.inventory_slots.assign(cells)
		for source: InventorySlotPD in spent:
			source.quantity = spent[source]
		return false
	item.current_ammo_type = index
	item.charge_current = minf(item.charge_max, loaded * unit)
	return true
