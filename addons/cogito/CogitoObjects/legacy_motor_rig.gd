class_name LegacyMotorRig
extends LegacyLocomotion
## Adapts the authored chart to the single motor commit.

var _moving: StateChartState
var _ground_chart: StateChartState
var _airborne: StateChartState


## Disconnect authored callbacks before the chart binds its runtime listeners.
## The state node can remain a valid reference for the legacy scene and debugger.
static func disable_state(rig: CogitoPlayerAdvanced, path: NodePath) -> void:
	var state := rig.get_node(path) as StateChartState
	for callback: Signal in [
		state.state_entered, state.state_exited, state.state_physics_processing
	]:
		for connection in callback.get_connections():
			callback.disconnect(connection.callable)
	rig.no_pause_menu_states.erase(path)
	rig.no_interaction_states.erase(path)


func bind_rig(rig: CogitoPlayerAdvanced) -> void:
	_rig = rig
	_moving = rig.state_chart.get_node("Root/Moving")
	_ground_chart = _moving.get_node("Grounded")
	_airborne = _moving.get_node("Airborne")


func probe(_motor: CharacterMotor, _command: ActorCommand, dt: float) -> bool:
	if _rig.authority_movement:
		_rig.authority_movement.integrate_authority(_rig, dt)
	return true


func select_mode(_motor: CharacterMotor, _command: ActorCommand, _dt: float) -> MotorState.Mode:
	if not _moving.can_process() or _rig.is_sitting:
		return MODE.SITTING
	if _ground_chart.active or _airborne.active:
		return MODE.UNDEFINED
	return (
		_rig.current_moving_state as MotorState.Mode
		if _rig.current_moving_state != MODE.UNDEFINED
		else MODE.GROUNDED
	)


func prepare_standing(s: MotorState, command: ActorCommand, _dt: float) -> bool:
	_rig.input_direction = command.move
	_rig.current_speed = clampf(_rig.current_speed, _rig.min_speed, _rig.max_speed)
	s.current_speed = _rig.current_speed
	s.speed_multiplier = _rig.get_element_speed_multiplier()
	s.direction = _rig.direction
	s.main_velocity = _rig.main_velocity
	s.current_lerp_speed = _rig.current_lerp_speed
	s.gravity_vec = _rig.gravity_vec
	return true


func resolve_standing(motor: CharacterMotor, _command: ActorCommand, dt: float) -> void:
	_rig.main_velocity = motor.state.main_velocity
	_rig.last_velocity = motor.state.last_velocity
	var request_velocity := motor.state.requested_velocity
	_rig._stair_handling(dt)
	_rig.main_velocity = MotorStepRule.with_gravity(_rig.main_velocity, _rig.gravity_vec)
	_rig.velocity = request_velocity
	_rig._move_body()
	if _ground_chart.active:
		_rig.finish_ground(dt)
	else:
		_rig.finish_air(dt)


func integrate(_motor: CharacterMotor, _command: ActorCommand, dt: float) -> void:
	if not _moving.can_process():
		return
	match _rig.current_moving_state:
		MODE.SITTING:
			if _rig.is_sitting:
				_process_on_sittable(dt)
		MODE.LADDER_CLIMBING:
			integrate_ladder(dt)
		MODE.SWIMMING:
			integrate_swim(dt)
		MODE.LEDGE_CLIMBING:
			integrate_ledge(dt)


func _process_on_sittable(_delta):
	if _rig.network_movement_only and not _rig.current_seat:
		return
	var sittable = _rig.current_seat
	#avoids instantly moving to seat before tween is finished
	if not _rig.currently_tweening:
		_rig.motor.commit_pose(sittable.sit_position_node.global_transform)
	#Check if the player should be ejected, is_ejected is flag to prevent multiple calls
	if sittable.eject_on_fall == true and not _rig.is_ejected:
		var chair_up_vector = sittable.global_transform.basis.y
		var global_up_vector = Vector3(0, 1, 0)
		# Calculate angle between chair's up vector and the global up vector
		var angle_to_up = rad_to_deg(chair_up_vector.angle_to(global_up_vector))
		# If the angle is greater than a threshold of 45 degrees, the chair has fallen over
		if angle_to_up > sittable.eject_angle:
			_rig.is_ejected = true  # Set the flag to avoid repeated ejections
			# Interact with sittable to reset state and eject
			_rig.current_seat.interact(_rig.player_interaction_component)
