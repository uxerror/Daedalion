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
			# The dispensed prop can roll to either side of the table. Stage a clear
			# standing pose and let the ordinary interaction re-check the server ray.
			var eye_height := actor.get_aim_transform().origin - actor.global_position
			var ray := PhysicsRayQueryParameters3D.new()
			ray.exclude = [actor.get_rid()]
			ray.collision_mask = (
				actor.player_interaction_component.interaction_raycast.collision_mask
				| actor.collision_mask
			)
			ray.collide_with_areas = (
				actor.player_interaction_component.interaction_raycast.collide_with_areas
			)
			ray.hit_from_inside = true
			var space := actor.get_world_3d().direct_space_state
			for radius: float in [1.2, 0.75, 1.5]:
				for angle in 16:
					var outward := machine.global_basis.z.rotated(Vector3.UP, TAU * angle / 16)
					var point := body.global_position + outward * radius
					point.y = machine.global_position.y + 0.805
					ray.from = point + eye_height
					ray.to = body.global_position
					var hit := space.intersect_ray(ray)
					var trial := Transform3D(actor.global_basis, point)
					if (
						hit.get("collider") == body
						and not actor.test_move(trial, Vector3.ZERO, null, 0.001, true)
					):
						actor.global_position = point
						return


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


static func use_component(arena: Node, order: Dictionary) -> void:
	var api := CogitoNet.player_world.interactions
	var component := arena.get_node(String(order.component)) as InteractionComponent
	var request := api.make_request(component, order.get("action", "interact"))
	if order.has("code"):
		request.payload = order.code
	api.dispatch(request)
	if order.get("measure_preview", false):
		_measure_pickup_preview(component)
	if order.get("retry", false):
		api.dispatch(request)


static func _measure_pickup_preview(component: InteractionComponent) -> void:
	var room := CogitoNet.player_world
	var prediction := room.actions.local_avatar().prediction
	var active := prediction != null and prediction.active
	var armed := active and prediction.solver.pending_grip == component
	var id := room.world.entities.address(component).entity_id as String
	var rest := room.bodies.displayed_rigid_pose(id).origin
	var excursion := 0.0
	for frame in 12:
		await component.get_tree().process_frame
		excursion = maxf(excursion, rest.distance_to(room.bodies.displayed_rigid_pose(id).origin))
	print("NET PICKUP ", JSON.stringify({"active": active, "armed": armed, "metres": excursion}))
