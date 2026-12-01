extends CogitoPlayerInputSource
## Fixed-command routes for the grip and historical shield fixtures.

const ACTION := CogitoPlayerCommand.Action
const FLICKS := [
	[60, 16, 90],
	[99, 16, -90],
	[148, 14, -90],
	[192, 12, 90],
	[250, 10, 90],
	[270, 10, -90],
	[292, 6, 180],
	[317, 3, -180],
	[348, 8, 360],
	[384, 8, -360],
]

var route: String
var body_path := NodePath("Crate")
var shooter := false
var ticks := 0
var room: Node
var offline_level: Node
var first_sequence := -1
var phases := PackedStringArray()
var target: CogitoPlayerAdvanced
var viewed_point := Vector3.ZERO
var view_stamp := -1.0
var body_stamp := -1.0
var shots := []
var actions := PackedStringArray()
var view_blocker := ""
var _mouse := CogitoLocalInputSource.new()
var _previous_yaw := 0.0


func sample(actor: CogitoPlayer, seq: int) -> CogitoPlayerCommand:
	if ticks == 0:
		first_sequence = seq
	var cmd := _mouse.sample(actor, seq) if route == "flick" else super.sample(actor, seq)
	cmd.neck_yaw = 0
	cmd.pitch = actor.head.rotation.x if route == "flick" else 0.0
	cmd.toggle_crouch = false
	cmd.yaw = -PI / 2
	if shooter:
		_shoot(actor, cmd)
	else:
		if ticks == 25:
			if offline_level:
				var crate := offline_level.get_node(body_path).get_node("CarryableComponent")
				crate.interact(actor.player_interaction_component)
			else:
				actor.network_action_sequence = seq
				room.interactions.submit(
					room.active_level().get_node(body_path).get_node("CarryableComponent"),
					&"interact2"
				)
				actor.network_action_sequence = -1
		if route == "flick":
			if ticks > 1:
				cmd.yaw = actor.body.rotation.y
			if ticks >= 148 and ticks < 173:
				cmd.move = Vector2.UP
		elif route == "shield":
			_shield(actor, cmd)
		else:
			_carry(cmd)
	var action := "walk" if cmd.move != Vector2.ZERO else "idle"
	if ticks == 25 and not shooter:
		action = "grab"
	elif cmd.is_held(ACTION.CROUCH):
		action = "crouch"
	elif ACTION.PRIMARY in cmd.edges:
		action = "fire" if shooter else "throw"
	elif ACTION.RELOAD in cmd.edges:
		action = "reload"
	phases.append(_phase(cmd))
	_previous_yaw = cmd.yaw
	actions.append(action)
	ticks += 1
	return cmd


func place_for_barrel(actor: CogitoPlayerAdvanced, level: Node) -> void:
	var barrel := level.get_node(body_path) as RigidBody3D
	actor.transform = Transform3D(Basis.IDENTITY, barrel.position + Vector3(-1.5, 0.30, 0))


## Deliver look after the physics sample, while the owner can still render the new yaw.
func flick_mouse(actor: CogitoPlayerAdvanced) -> void:
	if route != "flick":
		return
	# Level turns cross the break-distance boundary on the old spring. At a steep
	# pitch the shorter horizontal radius also permits full-speed revolutions in solo.
	var motion := Vector2.ZERO
	for turn: Array in FLICKS:
		if ticks >= turn[0] and ticks < int(turn[0]) + int(turn[1]):
			motion.x = -float(turn[2]) / int(turn[1])
	if ticks >= 216 and ticks < 236:
		motion.y = 4.0 if actor.INVERT_Y_AXIS else -4.0
	if motion != Vector2.ZERO:
		var event := InputEventMouseMotion.new()
		event.relative = motion / actor.MOUSE_SENS
		_mouse.on_input(actor, event)


func _phase(cmd: CogitoPlayerCommand) -> String:
	var phase := "rest"
	if route == "carry" and ticks >= 300:
		phase = "release"
	elif route == "carry" and ticks >= 180:
		phase = "wall"
	elif ticks < 48:
		phase = "pickup"
	elif cmd.is_held(ACTION.CROUCH):
		phase = "crouch"
	elif route == "flick" and ticks >= 216 and ticks < 236:
		phase = "pitch"
	elif (
		route == "flick"
		and cmd.move != Vector2.ZERO
		and not is_equal_approx(cmd.yaw, _previous_yaw)
	):
		phase = "walking_turn"
	elif not is_equal_approx(cmd.yaw, _previous_yaw):
		phase = "turn"
	elif cmd.move != Vector2.ZERO:
		phase = "walk"
	return phase


func _carry(cmd: CogitoPlayerCommand) -> void:
	# Walk, turn left 90 degrees, crouch, turn back and stop. Then approach the wall.
	var first := clampf((ticks - 72) / 24.0, 0, 1)
	var second := clampf((ticks - 112) / 24.0, 0, 1)
	var third := clampf((ticks - 155) / 24.0, 0, 1)
	cmd.yaw += PI / 2 * (first - second + third)
	if (ticks >= 48 and ticks < 137) or (ticks >= 180 and ticks < 213):
		cmd.move = Vector2.UP
	if ticks >= 94 and ticks < 128:
		cmd.held = 1 << ACTION.CROUCH
	if ticks == 300:
		cmd.add_edge(ACTION.PRIMARY)
		cmd.held = 1 << ACTION.PRIMARY


func _shield(actor: CogitoPlayer, cmd: CogitoPlayerCommand) -> void:
	if ticks >= 75 and ticks < 129:
		cmd.move = Vector2.UP
	elif ticks >= 135 and ticks < 189:
		cmd.move = Vector2.DOWN
	# Point cover down the sightline even if the return walk ends off centre.
	var to_shooter := Vector3(0, 0.801, -4.35) - actor.position
	var facing := atan2(-to_shooter.x, -to_shooter.z)
	var raise_fraction := clampf((ticks - 207) / 25.0, 0, 1)
	var lower_fraction := clampf((ticks - 300) / 25.0, 0, 1)
	cmd.yaw = lerp_angle(-PI / 2, facing, raise_fraction - lower_fraction)


func _shoot(actor: CogitoPlayer, cmd: CogitoPlayerCommand) -> void:
	var eye := actor.get_aim_transform().origin
	var crate: RigidBody3D = room.active_level().get_node("Crate")
	var id: String = room.world.entities.id_for(crate)
	var displayed: Transform3D = room.bodies.displayed_rigid_pose(id)
	# Fire once the trailing edge of the *displayed* shield approaches the sightline.
	var sight := eye.lerp(
		target.global_position, inverse_lerp(eye.z, target.global_position.z, displayed.origin.z)
	)
	var raised := ticks >= 244 and shots.size() == 2 and absf(displayed.origin.x - sight.x) < 0.10
	var leaving := ticks >= 300 and shots.size() == 3 and displayed.origin.x - sight.x > 0.20
	# NS0 deliberately froze aim before the trigger to expose the server-time miss.
	# In the rewind fixture the sightline and reported observation belong to the fire command.
	var sample_ticks := (
		[31, 102] if OS.get_environment("COGITO_LAG_COMPENSATION") == "0" else [33, 110]
	)
	if ticks in sample_ticks or raised or leaving:
		viewed_point = target.global_position
		viewed_point.y = eye.y - 0.15
		view_stamp = room.avatar_for(target.get_meta(&"net_player_id")).timeline.displayed_tick
		body_stamp = room.bodies._timelines[id].displayed_tick
		var shape: CollisionShape3D = crate.get_node("CollisionShape3D")
		var size := (shape.shape as BoxShape3D).size
		var local := (displayed * shape.transform).affine_inverse()
		var box := AABB(-size / 2, size)
		var intercept: Variant = box.intersects_segment(local * eye, local * viewed_point)
		view_blocker = "crate" if intercept != null else "holder"
	var dir := eye.direction_to(viewed_point)
	cmd.yaw = atan2(-dir.x, -dir.z)
	cmd.pitch = asin(clampf(dir.y, -1, 1))
	if ticks in [33, 110] or raised or leaving:
		shots.append(
			{
				"sequence": cmd.sequence,
				"view_tick": view_stamp,
				"box_view_tick": body_stamp,
				"blocker": view_blocker,
				"aim_point": [viewed_point.x, viewed_point.y, viewed_point.z]
			}
		)
		cmd.add_edge(ACTION.PRIMARY)
	if ticks in [355, 366]:
		cmd.add_edge(ACTION.RELOAD)
