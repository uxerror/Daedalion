class_name KeyItemPD

extends InventoryItemPD

@export_group("Key settings")
## If this is checked, the key item will be removed from the inventory after it's been used on the
## target object. CAUTION: If you set this to true, make sure there are enough keys in your game to
## open all doors that require them. Otherwise you might softlock your player.
@export var discard_after_use: bool = false


func use(target) -> bool:
	# Target should always be player? Null check to override using the CogitoSceneManager, which stores
	# a reference to current player node
	if CogitoNet.is_online() and (not target is CogitoPlayer or not target.multiplayer.is_server()):
		return false
	if target == null or target.is_in_group("external_inventory"):
		CogitoGlobals.debug_log(
			true,
			"KeyItemPD",
			"Bad target pass. Setting target to" + str(CogitoSceneManager.get_player())
		)
		target = CogitoSceneManager.get_player()

	if hint_text_on_use != "":
		target.player_interaction_component.send_hint(hint_icon_on_use, hint_text_on_use)
	return true
