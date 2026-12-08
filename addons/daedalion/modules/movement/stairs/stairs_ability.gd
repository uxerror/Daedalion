class_name StairsAbility
extends MotorAbility

var _probe := StairSweepProbe.new()
var _step := MotorStepResult.new()
var _offset := Vector3.ZERO
var _normal := Vector3.UP


func _init() -> void:
	module_id = &"movement.stairs"
	parameters = StairsSettings.new()


func tick_integrate(_at: int, dt: float) -> void:
	_offset = Vector3.ZERO
	var s := motor.state
	var settings := parameters as StairsSettings
	var height := StairStepRule.search_height(
		not s.on_floor,
		s.air_steps_enabled,
		Vector3.UP * settings.step_height_m,
		Vector3.UP * settings.air_step_height_m
	)
	if _probe.sample(
		motor.body.get_rid(),
		motor.active_shape,
		motor.sweep_origin(),
		s.main_velocity * dt,
		height,
		s.on_floor and s.mode != MotorState.Mode.JUMPING,
		settings,
		_step
	):
		if not _step.is_step_up or s.on_floor or s.air_steps_enabled:
			_offset = _step.diff_position
			_normal = _step.normal
	if _offset != Vector3.ZERO:
		motor.carry_origin(_offset)


func tick_contacts(_at: int, dt: float) -> void:
	var settings := parameters as StairsSettings
	StairStepRule.finish(
		motor.state,
		_offset,
		_normal,
		_offset.y > 0,
		settings.step_height_camera_lerp,
		motor.settings.lerp_speed,
		settings.momentum_damping,
		dt
	)
