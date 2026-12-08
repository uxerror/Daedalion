class_name MotorPostureRule
extends RefCounted


static func latch(previous: bool, toggle: bool, crouch_held: bool, pressed := false) -> bool:
	if toggle:
		return not previous if pressed else previous
	return crouch_held


static func crouch_requested(latched: bool, clearance_blocked: bool) -> bool:
	return latched or clearance_blocked


static func head_height(
	height: float, crouched: bool, depth: float, dt: float, rate: float
) -> float:
	return MotorStepRule.approach(height, depth if crouched else 0.0, dt, rate)


static func tall_shape_ready(height: float, crouching_depth: float) -> bool:
	return height > crouching_depth / 4


static func stand(s: MotorState, slide_enabled := true) -> void:
	s.posture = MotorState.Posture.STANDING
	if slide_enabled:
		s.slide_remaining = 0
		s.slide_stopped = true
	if s.mode == MotorState.Mode.SLIDING:
		s.mode = MotorState.Mode.IDLE
	elif s.mode == MotorState.Mode.SNEAKING:
		s.mode = MotorState.Mode.WALKING


static func select(s: MotorState, toggle: bool, held: bool, slide_enabled: bool) -> bool:
	if s.posture_locked:
		return false
	s.try_crouch = MotorPostureRule.latch(s.try_crouch, toggle, held)
	var crouch := MotorPostureRule.crouch_requested(s.try_crouch, s.cast_blocked)
	if crouch and s.posture != MotorState.Posture.CROUCHING:
		s.posture = MotorState.Posture.CROUCHING
		s.standing_shape = false
		s.crouching_shape = true
		if s.mode == MotorState.Mode.SPRINTING:
			if slide_enabled:
				return true
			s.mode = MotorState.Mode.SNEAKING
		elif s.mode == MotorState.Mode.WALKING:
			s.mode = MotorState.Mode.SNEAKING
	elif not crouch and s.posture == MotorState.Posture.CROUCHING:
		stand(s, slide_enabled)
	return false
