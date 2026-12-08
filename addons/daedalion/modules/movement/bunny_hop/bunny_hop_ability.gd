class_name BunnyHopAbility
extends MotorAbility

var _base_speed: float
var _sprint_wire: int


func _init() -> void:
	module_id = &"movement.bunny_hop"
	parameters = BunnyHopSettings.new()


func bind_motor(layout: ResolvedProfile) -> void:
	_base_speed = layout.actor_settings(&"movement.sprint", motor.archetype_id).sprinting_speed
	_sprint_wire = layout.action_wires[&"movement_sprint"]
	motor.state.bunny_hop_speed = _base_speed


func tick_mode(_at: int, dt: float) -> void:
	var s := motor.state
	if motor.prior_mode == MotorState.Mode.ROLLING:
		return
	if (
		s.mode == MotorState.Mode.JUMPING
		and motor.prior_mode == MotorState.Mode.SPRINTING
		and s.posture != MotorState.Posture.CROUCHING
	):
		var settings := parameters as BunnyHopSettings
		BunnyHopRule.sprint_takeoff(
			s,
			_base_speed,
			settings.bunny_hop_acceleration,
			settings.max_speed,
			true,
			motor.settings.lerp_speed,
			dt,
			s
		)
		s.jump_target_speed = s.bunny_hop_speed
		motor.intent_speed = s.current_speed
	elif s.is_sprinting_in_airborne:
		motor.intent_speed = s.bunny_hop_speed


func tick_contacts(_at: int, _dt: float) -> void:
	if motor.prior_mode == MotorState.Mode.ROLLING:
		return
	var s := motor.state
	if (
		not motor.command.is_held(_sprint_wire)
		or (
			s.on_wall
			and JumpRule.hits_wall(
				s.direction,
				s.wall_normal,
				(parameters as BunnyHopSettings).bunny_hop_wall_slide_angle
			)
		)
	):
		s.bunny_hop_speed = _base_speed
