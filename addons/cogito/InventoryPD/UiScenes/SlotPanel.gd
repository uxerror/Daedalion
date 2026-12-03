class_name SlotPanel extends PanelContainer

@export var sound_highlight: AudioStream
@onready var selection_panel = $Selected


func get_item() -> InventoryItemPD:
	return


func set_slot_data(_slot_data: InventorySlotPD, _index: int, _moving: bool, _x_size: int):
	pass
