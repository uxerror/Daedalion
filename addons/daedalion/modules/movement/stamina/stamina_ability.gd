class_name StaminaAbility
extends MotorAbility

var stamina_locked := false
var use_floor_slope_for_run_exhaustion := true


func _init() -> void:
	module_id = &"movement.stamina"
	parameters = StaminaSettings.new()


func bind_motor(_layout: ResolvedProfile) -> void:
	motor.stamina_budget = available_budget
	motor.jump_affordable = can_afford_jump
	motor.state.has_stamina = true
	motor.state.stamina = (parameters as StaminaSettings).value_max
	motor.state.regen_stopped = true


func available_budget() -> float:
	return motor.state.stamina


func can_afford_jump() -> bool:
	return SprintStaminaRule.jump_affordable(
		true, motor.state.stamina, (parameters as StaminaSettings).jump_cost
	)


func capture_checkpoint(block: OwnerCheckpointSnapshot) -> void:
	var value := StaminaRecord.capture(block)
	value.settings = parameters.duplicate() as StaminaSettings
	value.stamina_locked = stamina_locked
	value.use_floor_slope_for_run_exhaustion = use_floor_slope_for_run_exhaustion


func apply_checkpoint(block: OwnerCheckpointSnapshot) -> void:
	var value := StaminaRecord.tuning(block)
	parameters = value.settings.duplicate() as StaminaSettings
	stamina_locked = value.stamina_locked
	use_floor_slope_for_run_exhaustion = value.use_floor_slope_for_run_exhaustion


func tick_commit(_at: int, dt: float) -> void:
	var s := motor.state
	StaminaReplayRule.advance(
		s,
		parameters as StaminaSettings,
		stamina_locked,
		use_floor_slope_for_run_exhaustion,
		motor.settings.walking_speed,
		motor.took_off,
		s.transform.origin.y,
		dt
	)
