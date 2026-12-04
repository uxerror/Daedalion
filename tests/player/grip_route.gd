extends ActorCommandSource
## Fixed-command routes for the grip and historical shield fixtures.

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

const PICKUPS := {"pickup_rod": ^"StandWaterShock/ChargedRod", "pickup_bar": ^"Metalbar"}
const RELEASE_ROUTES := ["carry", "flick_release", "throw_barrel", "throw_battery"]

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
var _mouse := LegacyActorControls.new()
var _previous_yaw := 0.0
var _gui_frames: Array
var _gui_tick := -1
var _gui_frame := 0


func sample(node: Node, seq: int) -> ActorCommand:
	var actor := node as CogitoPlayer
	if ticks == 0:
		first_sequence = seq
	var mouse_look := route.begins_with("flick") or route in PICKUPS
	var cmd := _mouse.sample(actor, seq) if mouse_look else super.sample(actor, seq)
	cmd.neck_yaw = 0
	cmd.pitch = actor.head.rotation.x if mouse_look else 0.0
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
		if route in PICKUPS:
			cmd.yaw = actor.body.rotation.y
			if ticks >= 34 and ticks < 61:
				cmd.move = Vector2.DOWN
		elif route.begins_with("flick"):
			if ticks > 1:
				cmd.yaw = actor.body.rotation.y
			if route == "flick_gui":
				if ticks >= 34 and ticks < 57:
					cmd.move = Vector2.DOWN
			elif ticks >= 148 and ticks < 173:
				cmd.move = Vector2.UP
		elif route == "shield":
			_shield(actor, cmd)
		elif route == "carry":
			_carry(cmd)
	if (
		(route.begins_with("throw_") and ticks == 100)
		or (route == "flick_release" and ticks == 450)
	):
		cmd.add_edge(LegacyActorInput.wire(&"input_primary"))
		cmd.held = 1 << LegacyActorInput.wire(&"input_primary")
	var action := "walk" if cmd.move != Vector2.ZERO else "idle"
	if ticks == 25 and not shooter:
		action = "grab"
	elif cmd.is_held(LegacyActorInput.wire(&"movement_crouch")):
		action = "crouch"
	elif LegacyActorInput.wire(&"input_primary") in cmd.edges:
		action = "fire" if shooter else "throw"
	elif LegacyActorInput.wire(&"equipment_reload") in cmd.edges:
		action = "reload"
	phases.append(_phase(cmd))
	_previous_yaw = cmd.yaw
	actions.append(action)
	ticks += 1
	return cmd


## Use the same authored throw path with a 13 m/s launch on either test mass.
func configure_throw(actor: CogitoPlayerAdvanced) -> void:
	if route.begins_with("throw_"):
		actor.player_interaction_component.max_throw_power = 130.0
		actor.player_interaction_component.throw_power_mass_multiplier = 13.0


func place_for_barrel(actor: CogitoPlayerAdvanced, level: Node) -> void:
	var barrel := level.get_node(body_path) as RigidBody3D
	if route == "flick_gui":
		# Side-lying cylinder at grant +11. The trace records its axis of travel and height.
		var axis := Vector3(-0.35, 0.00005, 1).normalized()
		barrel.transform = Transform3D(
			Basis(Quaternion(Vector3.UP, axis)), Vector3(-1.9406, 0.3758, 0.7425)
		)
		barrel.freeze = true
		actor.transform = Transform3D(Basis.IDENTITY, Vector3(-1.828, 0.801, -0.3469))
		return
	actor.transform = Transform3D(Basis.IDENTITY, barrel.position + Vector3(-1.5, 0.30, 0))


## Deliver look after the physics sample, while the owner can still render the new yaw.
func flick_mouse(actor: CogitoPlayerAdvanced) -> void:
	if not route.begins_with("flick") or route == "flick_gui":
		return
	# Level turns cross the break-distance boundary on the old spring. At a steep
	# pitch the shorter horizontal radius also permits full-speed revolutions in solo.
	var motion := Vector2.ZERO
	for turn: Array in FLICKS:
		if ticks >= turn[0] and ticks < int(turn[0]) + int(turn[1]):
			motion.x = -float(turn[2]) / int(turn[1])
	if ticks >= 216 and ticks < 236:
		motion.y = 4.0 if actor.invert_y_axis else -4.0
	if route == "flick_release" and ticks >= 405 and ticks < 425:
		motion.y = -4.0 if actor.invert_y_axis else 4.0
	if motion != Vector2.ZERO:
		var event := InputEventMouseMotion.new()
		event.relative = motion / actor.mouse_sens
		_mouse.on_input(actor, event)


## Recorded render frames grouped by physics tick. LAN capture 070619, physics frame
## 2317 is the pickup. At 180 Hz, repeat the final look in groups with two samples.
func replay_gui_frame(actor: CogitoPlayerAdvanced) -> void:
	if (route != "flick_gui" and route not in PICKUPS) or not ticks:
		return
	if _gui_frames.is_empty() and route in PICKUPS:
		# Per-render looks from GUI 091751 command 377 and 091501 command 3957.
		var captures: Dictionary = JSON.parse_string(
			FileAccess.get_file_as_string("res://tests/player/gui_pickup_look.json")
		)
		_gui_frames = captures[route]
	if _gui_frames.is_empty():
		_gui_frames = JSON.parse_string(
			FileAccess.get_file_as_string("res://tests/player/gui_flick_look.json")
		)
	if _gui_tick != ticks:
		_gui_tick = ticks
		_gui_frame = 0
	var first := 26 if route in PICKUPS else 23
	var group: Array = _gui_frames[clampi(ticks - first, 0, _gui_frames.size() - 1)]
	var look: Array = group[mini(_gui_frame, group.size() - 1)]
	_gui_frame += 1
	var yaw := wrapf(float(look[0]) - rad_to_deg(actor.body.rotation.y), -180, 180)
	var pitch := float(look[1]) - rad_to_deg(actor.head.rotation.x)
	if absf(yaw) + absf(pitch) > 0.01:
		var event := InputEventMouseMotion.new()
		event.relative = Vector2(-yaw, pitch if actor.invert_y_axis else -pitch) / actor.mouse_sens
		_mouse.on_input(actor, event)


func _phase(cmd: ActorCommand) -> String:
	var phase := "rest"
	if route == "carry" and ticks >= 300:
		phase = "release"
	elif route == "carry" and ticks >= 180:
		phase = "wall"
	elif ticks < 48:
		phase = "pickup"
	elif cmd.is_held(LegacyActorInput.wire(&"movement_crouch")):
		phase = "crouch"
	elif route.begins_with("flick") and ticks >= 216 and ticks < 236:
		phase = "pitch"
	elif (
		route.begins_with("flick")
		and cmd.move != Vector2.ZERO
		and not is_equal_approx(cmd.yaw, _previous_yaw)
	):
		phase = "walking_turn"
	elif not is_equal_approx(cmd.yaw, _previous_yaw):
		phase = "turn"
	elif cmd.move != Vector2.ZERO:
		phase = "walk"
	return phase


func _carry(cmd: ActorCommand) -> void:
	# Walk, turn left 90 degrees, crouch, turn back and stop. Then approach the wall.
	var first := clampf((ticks - 72) / 24.0, 0, 1)
	var second := clampf((ticks - 112) / 24.0, 0, 1)
	var third := clampf((ticks - 155) / 24.0, 0, 1)
	cmd.yaw += PI / 2 * (first - second + third)
	if (ticks >= 48 and ticks < 137) or (ticks >= 180 and ticks < 213):
		cmd.move = Vector2.UP
	if ticks >= 94 and ticks < 128:
		cmd.held = 1 << LegacyActorInput.wire(&"movement_crouch")
	if ticks == 300:
		cmd.add_edge(LegacyActorInput.wire(&"input_primary"))
		cmd.held = 1 << LegacyActorInput.wire(&"input_primary")


func _shield(actor: CogitoPlayer, cmd: ActorCommand) -> void:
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


func _shoot(actor: CogitoPlayer, cmd: ActorCommand) -> void:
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
		cmd.add_edge(LegacyActorInput.wire(&"input_primary"))
	if ticks in [355, 366]:
		cmd.add_edge(LegacyActorInput.wire(&"equipment_reload"))
