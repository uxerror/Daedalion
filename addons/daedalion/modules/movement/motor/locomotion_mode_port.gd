class_name LocomotionModePort
extends RefCounted
## UNDEFINED leaves the standing integrator in control. A selected mode can
## perform sweeps and submit its resolved pose or request one native slide.


func select_mode(_motor: CharacterMotor, _command: ActorCommand, _dt: float) -> MotorState.Mode:
	return MotorState.Mode.UNDEFINED


func integrate(_motor: CharacterMotor, _command: ActorCommand, _dt: float) -> void:
	pass


## Optional environment query, including a solver that can hand back a native-body tick.
func probe(_motor: CharacterMotor, _command: ActorCommand, _dt: float) -> bool:
	return false


## A rig may provide the ground/air intent already selected by its chart.
func prepare_standing(_state: MotorState, _command: ActorCommand, _dt: float) -> bool:
	return false


## Resolve a prepared motion against the rig's authored geometry.
func resolve_standing(_motor: CharacterMotor, _command: ActorCommand, _dt: float) -> void:
	pass


func resolve_mode(_motor: CharacterMotor, _command: ActorCommand, _dt: float) -> void:
	pass
