class_name SlideRule
extends RefCounted

enum Action { IDLE, WALK, SNEAK, CONTINUE }


## A chart resume keeps both direction and Timer phase.
static func enter(state: MotorState, axes: Vector2, duration: float, out_state: MotorState) -> void:
	out_state.slide_vector = state.slide_vector if state.was_sliding else axes
	out_state.slide_remaining = state.slide_remaining if state.was_sliding else duration
	out_state.was_sliding = false


static func action(axes: Vector2, sprint: bool, stopped: bool, standing: bool) -> Action:
	if axes == Vector2.ZERO:
		return Action.IDLE
	if not sprint or stopped:
		return Action.WALK if standing else Action.SNEAK
	return Action.CONTINUE


static func from_jump(
	jumping: bool,
	from_slide: bool,
	sprint: bool,
	air_sprint: bool,
	crouching: bool,
	from_crouch: bool
) -> bool:
	return jumping and not from_slide and sprint and air_sprint and crouching and not from_crouch


static func speed(remaining: float, duration: float, sliding_speed: float) -> float:
	return (remaining / duration + 0.5) * sliding_speed


static func start(s: MotorState, duration: float) -> void:
	s.mode = MotorState.Mode.SLIDING
	enter(s, s.input_direction, duration, s)
	s.slide_stopped = false
