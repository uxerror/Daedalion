extends ActorCommandSource
## Straight approaches from the clear floor on the north side of the Laboratory props.

const ROUTES := ["plate_walk", "plate_jump", "barrel_push", "barrel_graze", "barrel_sprint", "sofa"]
var route: String
var ticks := 0


static func target(level: Node, lane: String) -> Node3D:
	if lane == "sofa":
		return level.get_node("ENTRANCE_AREA/loungeDesignSofa2")
	return level.get_node("Cogito_Pressureplate" if lane.begins_with("plate") else "barrel2")


static func start(level: Node, lane: String) -> Vector3:
	if lane == "sofa":
		return target(level, lane).to_global(Vector3(-1.15, 0.801, -0.35))
	var point := target(level, lane).global_position
	var offset := 0.58 if lane in ["barrel_graze", "barrel_sprint"] else 0.0
	var distance := 0.801 if lane == "plate_jump" else 1.5
	return Vector3(point.x + offset, level.global_position.y + 0.801, point.z - distance)


func action_at(tick: int) -> String:
	if tick < 0:
		return "idle"
	if route == "sofa":
		return "jump" if tick in [34, 83] else ("walk" if tick < 155 else "idle")
	if route == "plate_jump":
		if tick == 4:
			return "jump"
		return "walk" if tick > 4 and tick < 19 else "idle"
	if tick >= 41:
		return "idle"
	return "sprint" if route == "barrel_sprint" else "walk"


func sample(node: Node, seq: int) -> ActorCommand:
	var actor := node as CogitoPlayer
	var cmd := super.sample(actor, seq)
	cmd.yaw = PI - actor.global_basis.get_euler().y
	cmd.pitch = 0
	cmd.neck_yaw = 0
	var action := action_at(ticks)
	if action != "idle":
		cmd.move = Vector2.UP
		if action == "sprint":
			cmd.held = 1 << LegacyActorInput.wire(&"movement_sprint")
		if action == "jump":
			cmd.held = 1 << LegacyActorInput.wire(&"movement_jump")
			cmd.add_edge(LegacyActorInput.wire(&"movement_jump"))
	ticks += 1
	return cmd
