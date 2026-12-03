extends Node

enum TravelStatus { SUCCESS, FAILURE, RUNNING, WAITING = 3 }

@export var move_animation: String = ""
@export var max_distance_from_host: float = 10.0

# These will be autofilled by the StateMachine
var host  # is our Character node (parent of StateMachine)
var states  # is the StateMachine itself

var current_travel_status: TravelStatus


func _state_enter():
	CogitoGlobals.debug_log(true, "npc_state_move_to_random_pos.gd", name + " state entered")
	host.navigation_agent_3d.target_position = pick_destination()
	current_travel_status = TravelStatus.RUNNING


func _state_exit():
	states.save_state_as_previous(self.name, null)


func _physics_process(_delta):
	host.update_animations(_delta)

	match current_travel_status:
		TravelStatus.WAITING:
			# Lerping down the velocity
			host.velocity.x = move_toward(host.velocity.x, 0, _delta * host.move_speed)
			host.velocity.z = move_toward(host.velocity.z, 0, _delta * host.move_speed)
			host.move_and_slide()
			if host.velocity.length_squared() == 0:
				current_travel_status = TravelStatus.SUCCESS
			return

		TravelStatus.RUNNING:
			_running(_delta)

		TravelStatus.SUCCESS:  # Ends this state.
			states.goto("idle")

		TravelStatus.FAILURE:
			host.navigation_agent_3d.target_position = pick_destination()
			current_travel_status = TravelStatus.RUNNING


func pick_destination():
	var current_position = host.get_global_position()
	var new_destination = current_position + random_position(random_direction())
	return new_destination


func _running(delta: float):
	if host.navigation_agent_3d.is_navigation_finished():
		current_travel_status = TravelStatus.WAITING

	if not host.navigation_agent_3d.is_target_reachable():
		current_travel_status = TravelStatus.FAILURE

	move_host_to_next_position(delta)


func move_host_to_next_position(_delta: float) -> void:
	var next_position = host.navigation_agent_3d.get_next_path_position()

	# Add the gravity.
	if not host.is_on_floor():
		host.velocity += host.get_gravity() * _delta

	var direction = host.global_position.direction_to(next_position)
	var face_direction := Vector3(
		host.global_position.x + host.velocity.x,
		host.global_position.y,
		host.global_position.z + host.velocity.z
	)

	if direction:
		host.face_direction(face_direction)
		host.velocity.x = direction.x * host.move_speed
		host.velocity.z = direction.z * host.move_speed
	else:
		host.velocity.x = move_toward(host.velocity.x, 0, host.move_speed)
		host.velocity.z = move_toward(host.velocity.z, 0, host.move_speed)

	host.move_and_slide()


func random_position(direction: Vector3) -> Vector3:
	var target_position: Vector3
	var radius := maxf(0, max_distance_from_host)
	var distance: float = randf_range(minf(1, radius), radius)
	target_position = direction * distance
	return target_position


func random_direction() -> Vector3:
	var dir_x = randf_range(-1, 1)
	var dir_z = randf_range(-1, 1)

	var directional_vector: Vector3 = Vector3(dir_x, 0, dir_z).normalized()
	return directional_vector
