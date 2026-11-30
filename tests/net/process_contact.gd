extends RefCounted
## Commands stage real rigid bodies and a rider on the dedicated server.

const LANE := "res://tests/net/contact_lane.tscn"


static func stage(endpoint: Node, op: String, id: String) -> void:
	var root := endpoint.active_level() as Node3D
	var actor: CogitoPlayerAdvanced = endpoint.avatar_for(id).actor
	match op:
		"single", "overflow", "stack":
			var target: RigidBody3D = root.get_node(
				{"single": "Single", "overflow": "Bridge", "stack": "Upper"}[op]
			)
			actor.global_position = target.global_position + Vector3.UP * 1.06
			actor.velocity = Vector3.ZERO
			actor.main_velocity = Vector3.ZERO
			endpoint.mark_teleport(id)
		"push":
			root.get_node("Single").apply_central_impulse(Vector3.RIGHT * 1.4)
		"lift":
			root.get_node("Lift").open_door(null)
			root.get_node("Lower").apply_central_impulse(Vector3.RIGHT * 0.8)


static func sample(endpoint: Node, data: Dictionary) -> void:
	var root := endpoint.active_level() as Node3D
	for label: String in ["Single", "Upper", "Lower", "Bridge"]:
		var prop: RigidBody3D = root.get_node(label)
		data[label] = [prop.position.x, prop.position.y, prop.position.z]
	for record in CogitoNet.players():
		var avatar: Variant = endpoint.avatar_for(record.player_id)
		if avatar and avatar.contact_set:
			data.members = avatar.contact_set.members.keys()
			data.overflow = avatar.contact_set.overflow
