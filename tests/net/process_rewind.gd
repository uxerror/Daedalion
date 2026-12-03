extends RefCounted

const Grid := preload("res://addons/cogito/Networking/net_grid.gd")

var opponent: CogitoPlayerAdvanced
var lane_ticks := 0
var pvp_fire := false


func aim(actor: CogitoPlayer, command: CogitoPlayerCommand) -> void:
	if not is_instance_valid(opponent):
		return
	var dir := actor.get_aim_transform().origin.direction_to(
		opponent.global_position + Vector3.UP * 0.25
	)
	command.yaw = atan2(-dir.x, -dir.z)
	command.neck_yaw = 0
	command.pitch = asin(dir.y)
	command.move.x = 0.35 if lane_ticks % 6 < 3 else -0.35
	lane_ticks += 1
	if pvp_fire:
		command.add_edge(CogitoPlayerCommand.Action.PRIMARY)
		pvp_fire = false


static func stage(level: Node, order: Dictionary) -> void:
	var players := CogitoNet.player_world
	if order.place == "start":
		for record in CogitoNet.players():
			var avatar := players.avatar_for(record.player_id)
			var actor := avatar.actor
			actor.position = Vector3(-19, 0.91, 18 if record.display_name == order.first else 14)
			actor.velocity = Vector3.ZERO
			players.mark_teleport(record.player_id)
			var stack := InventorySlotPD.new()
			stack.inventory_item = preload(
				"res://addons/cogito/InventoryPD/Items/Cogito_LaserRifle.tres"
			)
			Grid.insert(actor.inventory_data, stack, 1, false)
			avatar.wield.equip(actor.inventory_data.find_slots("Laser Rifle")[0])
			players.inventory.flush_actor(actor)
		players.combat.shot_resolved.connect(_rewind_result)
	var crate: RigidBody3D = level.get_node("CarryBox")
	crate.freeze = true
	crate.position = Vector3(-19 if order.place == "box" else -14, 1.3, 16)
	var door := level.get_node("Door") as CogitoDoor
	var target := Transform3D(
		Basis.IDENTITY, Vector3(-19 if order.place == "door" else -14, 1.3, 16)
	)
	door.net_support.transition(players._tick, target, 8)


static func _rewind_result(row: Dictionary) -> void:
	print("NET REWIND ", JSON.stringify(row))
