class_name LegacyActorControls
extends ActorCommandSampler
## Applies sampled device input to the authored look rig, carry and HUD.


func _init() -> void:
	super(LegacyActorInput.layout())


func on_input(actor: CogitoPlayerAdvanced, event: InputEvent) -> void:
	if not active:
		return
	if event is InputEventMouseMotion:
		if _rotating(actor):
			var api := actor.player_interaction_component.network_interactions
			api.get_parent().carry.rotate_input(event.relative)
		elif actor.is_mouselook_active:
			collect(event)
			_mouse_look(actor, event)
	elif not event is InputEventJoypadMotion or actor.is_mouselook_active:
		if collect(event, _accept_press.bind(actor)):
			if actor.player_interaction_component.handles_action_event(event):
				actor.get_viewport().set_input_as_handled()
			return
	actor.handle_quickslot_input(event)


func _accept_press(binding: StringName, actor: CogitoPlayerAdvanced) -> bool:
	return (
		binding != &"reload"
		or InputHelper.device_index == -1
		or actor.player_interaction_component.targeting.interactable == null
	)


func sample(node: Node, sequence: int) -> ActorCommand:
	var actor := node as CogitoPlayerAdvanced
	set_active(actor != null and actor.is_local_presentation and InputRouter.is_input_active(actor))
	var command := super.sample(actor, sequence)
	if not command.has_control:
		return command
	if _rotating(actor):
		var pic := actor.player_interaction_component
		pic.network_interactions.get_parent().carry.rotate_input(
			stick * pic.carrying.carried_object.gamepad_sensitivity
		)
	else:
		_stick_look(actor, 90.0, 120.0)
	if not actor.free_look_requested(command):
		actor.body.rotation.y += actor.neck.rotation.y
		actor.neck.rotation.y = 0.0
	# These chart states historically applied a second stick step after free look.
	if actor.current_moving_state == CogitoPlayerAdvanced.MovingState.LADDER_CLIMBING:
		_stick_look(actor, 90.0, 120.0)
	elif actor.is_sitting and actor.current_seat:
		_stick_look(actor, actor.current_seat.horizontal_look_angle, 180.0)
	command.yaw = actor.body.rotation.y
	command.pitch = actor.head.rotation.x
	command.neck_yaw = actor.neck.rotation.y
	return command


func _stick_look(actor: CogitoPlayerAdvanced, pitch_limit: float, yaw_limit: float) -> void:
	if absf(stick.y) > actor.joy_deadzone:
		var pitch := deg_to_rad(stick.y * actor.joy_h_sens)
		actor.head.rotate_x(pitch if actor.invert_y_axis else -pitch)
		var limit := deg_to_rad(pitch_limit)
		actor.head.rotation.x = clampf(actor.head.rotation.x, -limit, limit)
	if absf(stick.x) > actor.joy_deadzone:
		actor.neck.rotate_y(deg_to_rad(-stick.x * actor.joy_v_sens))
		var limit := deg_to_rad(yaw_limit)
		actor.neck.rotation.y = clampf(actor.neck.rotation.y, -limit, limit)


func _mouse_look(actor: CogitoPlayerAdvanced, event: InputEventMouseMotion) -> void:
	var movement := Vector2.ZERO
	if actor.is_sitting and actor.current_seat and actor.current_seat.look_marker_node:
		apply_seated_look(actor, event.relative)
	else:
		var yaw := deg_to_rad(-event.relative.x * actor.mouse_sens)
		if actor.is_free_looking:
			actor.neck.rotate_y(yaw)
			actor.neck.rotation.y = clampf(actor.neck.rotation.y, deg_to_rad(-120), deg_to_rad(120))
		else:
			actor.body.rotate_y(yaw)
			movement.x = -event.relative.x
		movement.y = -event.relative.y if actor.invert_y_axis else event.relative.y
		actor.head.rotate_x(deg_to_rad(-movement.y * actor.mouse_sens))
		actor.head.rotation.x = clampf(actor.head.rotation.x, -PI / 2.0, PI / 2.0)
	actor.report_mouse_movement(movement)


## Rotates around the authored look marker within the seat's horizontal and vertical limits.
func apply_seated_look(actor: CogitoPlayerAdvanced, relative: Vector2) -> void:
	var to_marker := actor.sittable_look_marker - actor.neck.global_position
	var target := Vector2(to_marker.x, to_marker.z).normalized()
	var turn := deg_to_rad(-relative.x * actor.mouse_sens)
	actor.neck.rotate_y(turn)
	var forward := actor.neck.global_basis.z
	var facing := Vector2(forward.x, forward.z).normalized()
	var angle := wrapf(rad_to_deg(facing.angle_to(target)), 0.0, 360.0)
	if absf(angle - 180.0) >= actor.sittable_look_angle:
		actor.neck.rotation.y -= turn
	var pitch := deg_to_rad(relative.y * actor.mouse_sens)
	actor.head.rotate_x(pitch if actor.invert_y_axis else -pitch)
	var limit := deg_to_rad(actor.current_seat.vertical_look_angle)
	actor.head.rotation.x = clampf(actor.head.rotation.x, -limit, limit)


func _rotating(actor: CogitoPlayerAdvanced) -> bool:
	var pic := actor.player_interaction_component
	return (
		actor.network_movement_only
		and pic.carrying.is_carrying
		and pic.carrying.carried_object.enable_manual_rotating
		and Input.is_action_pressed("action_secondary")
	)
