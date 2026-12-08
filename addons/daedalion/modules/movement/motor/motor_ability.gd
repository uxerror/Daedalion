class_name MotorAbility
extends Node
## Entity clocks dispatch phase methods. Private replay invokes the same bound order.

var module_id: StringName
var motor: CharacterMotor
var parameters: ModuleSettings


func bind_context(entity: EntityContext, role: String) -> void:
	motor = entity.service("movement.motor.step", role)
	var layout := entity.session.profile
	var values := layout.actor_settings(module_id, entity.archetype_id)
	for key: String in values:
		parameters.set(key, values[key])
	bind_motor(layout)
	_register(layout, role)


func _register(layout: ResolvedProfile, role: String) -> void:
	motor.abilities.append(self)
	var phases: Dictionary = layout.phases_by_role[role]
	for phase: String in phases:
		var order: PackedStringArray = phases[phase]
		var index := order.find(module_id)
		if index < 0:
			continue
		var method := StringName("tick_" + phase)
		if not has_method(method):
			continue
		if not motor.ability_phases.has(phase):
			motor.ability_phases[phase] = []
		var handlers := motor.ability_phases[phase]
		var position := handlers.size()
		for i in handlers.size():
			var callback: Callable = handlers[i]
			var other := callback.get_object() as MotorAbility
			if order.find(other.module_id) > index:
				position = i
				break
		handlers.insert(position, Callable(self, method))


func bind_motor(_layout: ResolvedProfile) -> void:
	pass


func capture_checkpoint(_block: OwnerCheckpointSnapshot) -> void:
	pass


func apply_checkpoint(_block: OwnerCheckpointSnapshot) -> void:
	pass


func copy_to(target: CharacterMotor, layout: ResolvedProfile) -> void:
	var copy := get_script().new() as MotorAbility
	copy.motor = target
	copy.parameters = parameters.duplicate()
	copy.bind_motor(layout)
	target.add_child(copy)
	copy._register(layout, "predicting_owner")
