extends RefCounted
## Staging and independent physics observations for the dedicated NS3 lane.

const LANE := "res://tests/net/scripted_lane.tscn"


static func stage(endpoint: Node, op: String, who: String) -> void:
	var root: Node3D = endpoint.active_level()
	var plate := root.get_node("Plate") as CogitoPressureplate
	var lift := root.get_node("Lift") as CogitoDoor
	match op:
		"panel_open":
			root.get_node("Panel").open_door(null)
		"weight":
			var weight := root.get_node("Weight") as RigidBody3D
			weight.global_position = plate.to_global(Vector3(0.42, 0.25, 0))
			weight.sleeping = false
		"lift_up":
			lift.open_door(null)
		"lift_down":
			lift.close_door(null)
		"board", "start":
			for record in CogitoNet.players():
				if record.display_name == who:
					var actor: CogitoPlayerAdvanced = endpoint.avatar_for(record.player_id).actor
					actor.global_position = (
						lift.to_global(Vector3(-0.6 if who == "Ada" else 0.6, 1.05, 0))
						if op == "board"
						else root.to_global(Vector3(8, 0.81, 9.1))
					)
					actor.main_velocity = Vector3.ZERO
					actor.velocity = Vector3.ZERO
					endpoint.mark_teleport(record.player_id)


static func sample(endpoint: Node, data: Dictionary) -> void:
	var root: Node = endpoint.active_level()
	var lift := root.get_node("Lift") as CogitoDoor
	var panel := root.get_node("Panel") as CogitoDoor
	var plate := root.get_node("Plate") as CogitoPressureplate
	var cap := plate.plate_node.get_node("MeshInstance3D") as Node3D
	data.panel_x = panel.position.x
	data.lift_y = lift.position.y
	data.pressed = plate.is_activated
	data.occupants = plate._occupants.size()
	data.cap_gap = cap.global_position.distance_to(plate.plate_node.global_position)
	var row := lift.net_support.latest()
	data.boundary = row.tick
	var heights := []
	for tick in range(row.tick - 1, row.tick + 2):
		heights.append(lift.net_support.pose(tick).origin.y)
	data.heights = heights
