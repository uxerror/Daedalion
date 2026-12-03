extends RefCounted
## Optional command trailer, repeated in the same four frames as movement and aim.

enum Operation { ROTATE, DROP, THROW }

const FLAG := 1 << 28
const BYTES := 17
const MAX_ROTATION := 48.0
const META := &"net_grip_intent"

var token: int
var operation: Operation
var rotation: Vector2


static func read(data: PackedByteArray, at: int) -> RefCounted:
	var intent := new()
	intent.token = data.decode_s64(at)
	var code := int(data[at + 8])
	intent.rotation = Vector2(data.decode_float(at + 9), data.decode_float(at + 13))
	if intent.token <= 0 or code > Operation.THROW or not intent.rotation.is_finite():
		return null
	if intent.rotation.length() > MAX_ROTATION + 0.00001:
		return null
	if code != Operation.ROTATE and intent.rotation != Vector2.ZERO:
		return null
	intent.operation = code as Operation
	return intent


func write(data: PackedByteArray, at: int) -> void:
	data.encode_s64(at, token)
	data[at + 8] = operation
	data.encode_float(at + 9, rotation.x)
	data.encode_float(at + 13, rotation.y)


static func clear(command: CogitoPlayerCommand) -> void:
	if command.has_meta(META):
		command.remove_meta(META)


func apply_to(command: CogitoPlayerCommand) -> void:
	command.set_meta(META, self)


func key(sequence: int) -> String:
	return "carry/%d/%d" % [token, sequence]


func spin(aim: Basis, speed: float) -> Vector3:
	var axis := (aim * Vector3(rotation.y, rotation.x, 0)).normalized()
	return axis * deg_to_rad(speed * rotation.length())
