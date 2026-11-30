extends RefCounted
## Spring memory at the sync boundary. Jolt integrates the velocity on the following tick.

const WIRE := 8
const Intent := preload("net_grip_intent.gd")
const SIZE := 50
const FLIGHT_TICKS := 12
const MODE := CogitoMovementState.Mode

var handle: int
var token: int
var component: CogitoCarryableComponent
var anchor := Vector3.ZERO
var eye_offset := Vector3.ZERO
var cadence := 0.0
var intensity := 0.0
var flight := 0
var last_sequence := 0
var operation := 0
var rotation := Vector2.ZERO
var release_tick := -1
var sampled := false
var size_offset := 0.0


func _init(key: int, generation: int, grip: CogitoCarryableComponent) -> void:
	handle = key
	token = generation
	component = grip
	var prop := component.get_parent()
	if prop.has_method("get_aabb"):
		var box: AABB = prop.get_aabb()
		size_offset = box.size[box.size.max_axis_index()] * 0.5


## The carry component samples the preceding chart pose and Jolt publishes the completed step.
## Keep the sampled target in the checkpoint so a correction resumes the same spring phase.
func drive(body_pose: Transform3D, next_target: Vector3) -> Vector3:
	var gain := component.carrying_velocity_multiplier
	var dt := 1.0 / Engine.physics_ticks_per_second
	# Midpoint estimate of the moving target during the spring response.
	var forward := (next_target - anchor) * (0.5 * (1.0 - exp(-gain * dt)))
	var residual := anchor + forward - body_pose.origin
	var velocity := (
		residual.limit_length(component.drop_distance) * component.carrying_velocity_multiplier
	)
	anchor = next_target
	if not sampled:
		sampled = true
		return Vector3.ZERO
	return velocity


func target(eye: Transform3D, marker: Vector3) -> Vector3:
	var forward := -eye.basis.z.normalized()
	var down := clampf(-asin(clampf(forward.y, -1, 1)) / (PI / 2), 0, 1)
	return eye * marker + forward * (component.carry_distance_offset + size_offset + down)


func sample_eye(
	actor: CogitoPlayerAdvanced, root: Transform3D, head: Vector3, command: CogitoPlayerCommand
) -> Transform3D:
	var body := Transform3D(Basis(Vector3.UP, command.yaw), actor.body.position)
	var neck := Transform3D(Basis(Vector3.UP, command.neck_yaw), actor.neck.position)
	var tilt := Transform3D(Basis(Vector3.RIGHT, command.pitch), head)
	return root * body * neck * tilt * Transform3D(Basis.IDENTITY, eye_offset)


## Grounded eye cadence belongs to the attachment. Sampling or replaying it invokes no effects.
func advance_eye(actor: CogitoPlayerAdvanced, mode: int, moving: bool, dt: float) -> void:
	var desired := Vector3.ZERO
	if moving and mode in [MODE.WALKING, MODE.SPRINTING, MODE.SNEAKING]:
		desired.x = (sin(cadence / 2) + 0.5) * intensity
		desired.y = sin(cadence) * intensity * 0.5
	eye_offset = eye_offset.lerp(desired, dt * actor.LERP_SPEED)
	match mode:
		MODE.WALKING:
			intensity = actor.WIGGLE_ON_WALKING_INTENSITY * actor.HEADBOBBLE
			cadence += actor.WIGGLE_ON_WALKING_SPEED * dt
		MODE.SPRINTING:
			intensity = actor.WIGGLE_ON_SPRINTING_INTENSITY * actor.HEADBOBBLE
			cadence += actor.WIGGLE_ON_SPRINTING_SPEED * dt
		MODE.SNEAKING:
			intensity = actor.WIGGLE_ON_CROUCHING_INTENSITY
			cadence += actor.WIGGLE_ON_CROUCHING_SPEED * dt
			eye_offset *= 1.0 - dt * actor.LERP_SPEED


func remember(command: CogitoPlayerCommand, intent: Intent) -> void:
	last_sequence = command.sequence & 0xffffffff
	operation = 1 + intent.operation
	rotation = intent.rotation


func encode() -> PackedByteArray:
	var data := (
		PackedFloat32Array(
			[
				anchor.x,
				anchor.y,
				anchor.z,
				eye_offset.x,
				eye_offset.y,
				eye_offset.z,
				cadence,
				intensity
			]
		)
		. to_byte_array()
	)
	data.resize(SIZE)
	data.encode_u32(32, (component.get_index() << 1) | int(sampled))
	data[36] = flight
	data.encode_u32(37, last_sequence)
	data[41] = operation
	data.encode_float(42, rotation.x)
	data.encode_float(46, rotation.y)
	return data


static func valid(data: PackedByteArray) -> bool:
	if data.size() != SIZE or data[36] > FLIGHT_TICKS:
		return false
	var motion := Vector2(data.decode_float(42), data.decode_float(46))
	if data[41] > 3 or not motion.is_finite() or motion.length() > Intent.MAX_ROTATION + 0.00001:
		return false
	if data[41] != 1 and motion != Vector2.ZERO:
		return false
	for pos in range(0, 32, 4):
		if not is_finite(data.decode_float(pos)):
			return false
	return true


func restore(data: PackedByteArray) -> void:
	anchor = Vector3(data.decode_float(0), data.decode_float(4), data.decode_float(8))
	eye_offset = Vector3(data.decode_float(12), data.decode_float(16), data.decode_float(20))
	cadence = data.decode_float(24)
	intensity = data.decode_float(28)
	sampled = bool(data.decode_u32(32) & 1)
	flight = data[36]
	last_sequence = data.decode_u32(37)
	operation = data[41]
	rotation = Vector2(data.decode_float(42), data.decode_float(46))
