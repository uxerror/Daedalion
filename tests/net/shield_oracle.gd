extends RefCounted
## Independent reference for the two box hulls in the NS0 shield lane.
## process_measure runs after all gameplay endpoints have completed the authority tick.

var samples := {}


func record(room: Node) -> void:
	var box: CollisionShape3D = room.active_level().get_node("Crate/CollisionShape3D")
	var holder := (
		room.avatar_for(CogitoNet.player_for_peer(_peer("P1")).player_id).actor
		as CogitoPlayerAdvanced
	)
	var shape := holder.standing_collision_shape
	if shape.disabled:
		shape = holder.crouching_collision_shape
	samples[room._tick] = [
		shape.global_transform,
		(shape.shape as BoxShape3D).size,
		box.global_transform,
		(box.shape as BoxShape3D).size
	]
	if samples.size() > 32:
		samples.erase(samples.keys()[0])


func _peer(label: String) -> int:
	for player in CogitoNet.players():
		if player.display_name == label:
			return player.peer_id
	return 0


func first(room: Node, tick: float) -> String:
	var shooter := (
		room.avatar_for(CogitoNet.player_for_peer(_peer("P2")).player_id).actor
		as CogitoPlayerAdvanced
	)
	var aim := shooter.get_aim_transform()
	var start := aim.origin
	var end := start - aim.basis.z.normalized() * 100
	var lo: Array = samples.get(floori(tick), [])
	var hi: Array = samples.get(ceili(tick), [])
	if lo.is_empty() or hi.is_empty():
		return "missing"
	var nearest := INF
	var result := "miss"
	for i in [0, 2]:
		var a: Transform3D = lo[i]
		var frame := a.interpolate_with(hi[i], tick - floorf(tick))
		var inverse := frame.affine_inverse()
		var size: Vector3 = lo[i + 1]
		var point: Variant = AABB(-0.5 * size, size).intersects_segment(
			inverse * start, inverse * end
		)
		if point is Vector3:
			var distance := start.distance_to(frame * point)
			if distance < nearest:
				result = "holder" if i == 0 else "crate"
				nearest = distance
	return result
