class_name LandingAbility
extends MotorAbility

var _fixed := true
var _has_posture := false
var _animation_finished := false
var _solo_player: AnimationPlayer


func _init() -> void:
	module_id = &"movement.landing"
	parameters = LandingSettings.new()


func validate_context(entity: EntityContext, role: String) -> ProfileDiagnostic:
	if role != "offline_authority":
		return null
	var layout := entity.session.profile
	var values := layout.actor_settings(module_id, entity.archetype_id)
	if not values.roll_enabled:
		return null
	var path := NodePath(values.roll_animation_player)
	if not path.is_empty() and not path.is_absolute():
		_solo_player = entity.get_node_or_null(path) as AnimationPlayer
	if _solo_player and _solo_player.has_animation(&"roll"):
		var clip := _solo_player.get_animation(&"roll")
		if clip.loop_mode == Animation.LOOP_NONE and is_finite(clip.length):
			return null
	var detail := "Actor '%s' (%s), path '%s'. " % [entity.archetype_id, entity.entity_id, path]
	detail += "Choose an actor-relative AnimationPlayer with a finite, non-looping 'roll' clip "
	detail += "or set roll_enabled to false."
	return ProfileDiagnostic.error(
		layout.id, "invalid_placement", module_id, "roll_animation_player", detail
	)


func bind_context(entity: EntityContext, role: String) -> void:
	_fixed = role != "offline_authority"
	super.bind_context(entity, role)
	if _solo_player:
		_solo_player.animation_finished.connect(animation_finished)


func bind_motor(layout: ResolvedProfile) -> void:
	_has_posture = &"movement.posture" in layout.archetype_plans[motor.archetype_id].fragments


func animation_finished(clip: StringName) -> void:
	if clip == &"roll" and motor.state.mode == MotorState.Mode.ROLLING:
		_animation_finished = true


func tick_contacts(_at: int, _dt: float) -> void:
	var s := motor.state
	var settings := parameters as LandingSettings
	if motor.prior_mode == MotorState.Mode.ROLLING:
		s.mode = MotorState.Mode.ROLLING
		if _fixed:
			s.roll_ticks = LandingRollRule.remaining(s.roll_ticks)
		if LandingRollRule.finished(_fixed, s.roll_ticks, _animation_finished):
			s.mode = MotorState.Mode.IDLE
			if s.was_standing and not s.cast_blocked:
				s.try_crouch = false
			_animation_finished = false
	elif s.on_floor:
		var impact := LandingRollRule.classify(
			s.last_velocity.y, settings.landing_min_roll_velocity, settings.landing_min_velocity
		)
		if LandingRollRule.starts(impact, not settings.roll_enabled):
			LandingRollRule.begin(s, settings.roll_duration_ticks, _has_posture)
			if _solo_player:
				_solo_player.play(&"roll")
