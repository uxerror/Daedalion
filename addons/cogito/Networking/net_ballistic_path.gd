extends RefCounted
## Immutable room-tick trajectory. Evaluating a pose has no collision or gameplay callbacks.

var launch: Dictionary


func _init(row: Dictionary) -> void:
	launch = row


func world_pose(tick: float) -> Transform3D:
	return Transform3D(launch.get("basis", Basis.IDENTITY), position(launch, tick))


static func position(row: Dictionary, tick: float) -> Vector3:
	var time := maxf(0.0, tick - row.launch_tick) / float(row.rate)
	return row.pos + row.velocity * time + row.gravity * (0.5 * time * time)


static func velocity(row: Dictionary, tick: float) -> Vector3:
	var time := maxf(0.0, tick - row.launch_tick) / float(row.rate)
	return row.velocity + row.gravity * time
