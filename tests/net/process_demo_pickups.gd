extends RefCounted
## Real scene controls for the file/ENet travel scenario.

const STONE := "NavigationRegion3D/SHOOTING_RANGE/pickup_stone_bullet"
const VENDOR := "BREAK_ROOM/VendingMachine/GenericButton"
const DISPENSER := "VendingMachine/GenericButton"


static func runtime_pickup(endpoint: Node, filename: String) -> Node3D:
	for id: String in endpoint.world.entities.objects:
		if id.begins_with("runtime:"):
			var body := endpoint.world.entities.live_object(id) as Node3D
			if body and body.scene_file_path.get_file() == filename:
				return body
	return null


static func sample_potion(data: Dictionary, endpoint: Node) -> void:
	var potion := runtime_pickup(endpoint, "pickup_health_potion.tscn") as RigidBody3D
	data.potion = ""
	data.potion_settled = potion != null and potion.sleeping
	if potion:
		var component := potion.get_node("ExtendedPickupInteraction")
		data.potion = str(endpoint.active_level().get_path_to(component))


static func stage(endpoint: Node, actor: CogitoPlayer, path: String) -> void:
	var root: Node = endpoint.active_level()
	var target := root.get_node_or_null(path) as Node3D
	match path:
		VENDOR:
			var machine := target.get_parent() as Node3D
			actor.global_position = (
				target.global_position + machine.global_basis * Vector3(0, -0.5, 1)
			)
			actor.player_currencies.credits.value_current = 20
		STONE:
			actor.global_position = target.global_position + Vector3(0, -0.15, 0.65)
		DISPENSER:
			actor.global_position = target.global_position + Vector3(-1.65, -0.1, 0)
		"ammo":
			var body := runtime_pickup(endpoint, "pickup_laser_ammo.tscn")
			actor.global_position = body.global_position + Vector3(-0.2, 0, 0)
		"potion":
			var body := runtime_pickup(endpoint, "pickup_health_potion.tscn")
			var machine := root.get_node(VENDOR).get_parent() as Node3D
			var point := body.global_position + machine.global_basis.z * 1.2
			point.y = machine.global_position.y + 0.8
			actor.global_position = point


static func sample(data: Dictionary, travel: Node, lab_key: String, lobby_key: String) -> void:
	var endpoint: Node = travel.levels.get(lab_key)
	if endpoint:
		data.stone = endpoint.world.entities.live_object("level:" + STONE) != null
		data.ammo = runtime_pickup(endpoint, "pickup_laser_ammo.tscn") != null
	var lobby: Node = travel.levels.get(lobby_key)
	if lobby:
		sample_potion(data, lobby)
	var player := CogitoNet.local_player()
	if player and player.player_hud:
		var ui: InventoryUI = player.player_hud.inventory_interface.inventory_ui
		var items := {}
		for slot in ui.slot_array:
			if slot.item_data:
				items[slot.item_data.name] = true
		data.hud_items = items
