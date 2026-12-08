class_name SprintAbility
extends MotorAbility

var _wire: int


func _init() -> void:
	module_id = &"movement.sprint"
	parameters = SprintSettings.new()


func bind_motor(layout: ResolvedProfile) -> void:
	_wire = layout.action_wires[&"movement_sprint"]


func tick_mode(_at: int, _dt: float) -> void:
	var s := motor.state
	if motor.prior_mode == MotorState.Mode.ROLLING:
		return
	var settings := parameters as SprintSettings
	var held := motor.command.is_held(_wire)
	s.is_sprinting_in_airborne = s.was_sprinting and held and not s.on_floor
	if s.mode == MotorState.Mode.JUMPING:
		s.was_sprinting = motor.prior_mode == MotorState.Mode.SPRINTING and held
	if s.mode != MotorState.Mode.WALKING or s.posture == MotorState.Posture.CROUCHING:
		return
	var present := motor.stamina_budget.is_valid()
	var budget: float = motor.stamina_budget.call() if present else 0.0
	var running := SprintStaminaRule.can_start_sprint(
		s.on_ladder, held, present, budget, settings.admit_without_spend
	)
	if motor.prior_mode == MotorState.Mode.SPRINTING and held:
		running = (
			SprintStaminaRule.sprint(present, budget) == SprintStaminaRule.Sprint.ACTIVE
			and (present or settings.admit_without_spend)
		)
	if running:
		s.mode = MotorState.Mode.SPRINTING
		motor.intent_speed = settings.sprinting_speed
