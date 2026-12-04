class_name FirstPersonMotorView
extends Camera3D

var sampler: ActorCommandSampler
var _motor: CharacterMotor
var _yaw := 0.0
var _pitch := 0.0


func bind_context(entity: EntityContext, _role: String) -> void:
	for role in entity.session.execution_roles():
		_motor = entity.service("movement.motor.step", role)
		if _motor:
			break
	sampler = ActorCommandSampler.new(entity.session.profile)
	sampler.aim_source = self
	sampler.mouse_motion.connect(_look)
	_motor.source = sampler
	_motor.presented.connect(_present)
	name = "ViewCamera"


func _ready() -> void:
	make_current()
	global_transform = _motor.simulation_eye


func _unhandled_input(event: InputEvent) -> void:
	sampler.collect(event)


func _look(relative: Vector2) -> void:
	_yaw = wrapf(_yaw - relative.x * 0.002, -PI, PI)
	_pitch = clampf(_pitch - relative.y * 0.002, -PI * 0.49, PI * 0.49)
	global_basis = _motor.global_basis * Basis(Vector3.UP, _yaw) * Basis(Vector3.RIGHT, _pitch)


func neutral_command(sequence: int) -> ActorCommand:
	var command := ActorCommand.new()
	command.sequence = sequence
	command.yaw = _yaw
	command.pitch = _pitch
	return command


func _present(_pose: Transform3D, eye: Transform3D) -> void:
	global_transform = eye
