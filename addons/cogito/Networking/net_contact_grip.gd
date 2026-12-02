extends RefCounted
## Spring memory at the sync boundary. Jolt integrates the velocity on the following tick.

const WIRE := 8
const ContactSpace := preload("net_contact_space.gd")
const Intent := preload("net_grip_intent.gd")
const SIZE := 50
const FLIGHT_TICKS := 12
const MODE := CogitoMovementState.Mode

var handle: int
var token: int
var component: CogitoCarryableComponent
var anchor := Vector3.ZERO
var eye_offset := Vector3.ZERO
var previous_look := Vector3.ZERO
var cadence := 0.0
var intensity := 0.0
var flight := 0
var last_sequence := 0
var operation := 0
var rotation := Vector2.ZERO
var release_tick := -1
var sampled := false
var after_player := false
var native_ccd := false
var locked_contact := false
var drive_target := Vector3.ZERO
var size_offset := 0.0


## Solo runs each carryable before or after the authored player by physics priority, then
## tree order. A network room records that order before it removes its player marker.
static func record_solo_order(marker: Node) -> void:
	var room := marker.get_parent()
	# A plain spawn marker (test rooms) never sampled a command.
	if not room or marker is not CogitoPlayerAdvanced:
		return
	for branch: Node in room.get_children():
		for grip: Node in branch.find_children("*", "CogitoCarryableComponent", true, false):
			var after := grip.process_physics_priority > marker.process_physics_priority
			if grip.process_physics_priority == marker.process_physics_priority:
				after = branch.get_index() > marker.get_index()
			grip.set_meta(&"net_grip_after_player", after)


func _init(key: int, generation: int, grip: CogitoCarryableComponent) -> void:
	handle = key
	token = generation
	component = grip
	after_player = component.get_meta(&"net_grip_after_player", false)
	var prop := component.get_parent()
	native_ccd = prop is RigidBody3D and prop.continuous_cd
	if (
		prop is RigidBody3D
		and component.lock_rotation_when_carried
		and prop.has_meta(&"cogito_contact")
	):
		var proxy: ContactSpace.Proxy = prop.get_meta(&"cogito_contact").proxy
		locked_contact = (
			ProjectSettings.get_setting("physics/3d/physics_engine") == "Jolt Physics"
			and proxy.shapes.size() == 1
			and (proxy.shapes[0] is BoxShape3D or proxy.shapes[0] is CylinderShape3D)
			and not prop.is_shape_owner_disabled(prop.shape_find_owner(0))
			and (not proxy.material or proxy.material.bounce <= 0)
		)
	if prop.has_method("get_aabb"):
		var box: AABB = prop.get_aabb()
		size_offset = box.size[box.size.max_axis_index()] * 0.5


## Jolt integrates the velocity on the next step. The checkpoint retains the geometric
## marker separately from the point the sampled interaction ray could reach.
func drive(body_pose: Transform3D, point: Vector3) -> Vector3:
	drive_target = point
	var residual := point - body_pose.origin
	if not sampled:
		sampled = true
		if not after_player:
			return Vector3.ZERO
	return residual * component.carrying_velocity_multiplier


func response_target(next_target: Vector3) -> Vector3:
	var dt := 1.0 / Engine.physics_ticks_per_second
	var gain := component.carrying_velocity_multiplier
	var point := next_target
	if sampled and not after_player:
		point = anchor.lerp(next_target, 0.5 * (1.0 - exp(-gain * dt)))
	anchor = next_target
	return point


func target(eye: Transform3D, marker: Vector3) -> Vector3:
	var forward := -eye.basis.z.normalized()
	var down := clampf(-asin(clampf(forward.y, -1, 1)) / (PI / 2), 0, 1)
	return eye * marker + forward * (component.carry_distance_offset + size_offset + down)


func sample_eye(
	actor: CogitoPlayerAdvanced, root: Transform3D, head: Vector3, command: CogitoPlayerCommand
) -> Transform3D:
	return _eye_at(actor, root, head, Vector3(command.yaw, command.neck_yaw, command.pitch))


func sample_anchor(
	actor: CogitoPlayerAdvanced,
	root: Transform3D,
	head: Vector3,
	command: CogitoPlayerCommand,
	eye: Transform3D,
	space: PhysicsDirectSpaceState3D,
	exclude: Array[RID]
) -> Vector3:
	var pic := actor.player_interaction_component
	var marker := pic.carryable_position.position
	var dest := target(eye, marker)
	var ray_eye := eye
	if sampled:
		var before := _eye_at(actor, root, head, previous_look)
		var previous_marker := target(before, marker)
		if after_player:
			# The native RayCast caches the hit before the chart moves the carrier.
			ray_eye.origin += anchor - previous_marker
		else:
			ray_eye = before
			if command.grip_mouse_look:
				anchor += dest - previous_marker
	previous_look = Vector3(command.yaw, command.neck_yaw, command.pitch)
	var point := response_target(dest)
	# The interaction ray has updated if the authored player ran before the carry component.
	var ray := pic.interaction_raycast
	var from := ray_eye * ray.position
	var query := PhysicsRayQueryParameters3D.create(
		from, ray_eye * (ray.transform * ray.target_position), ray.collision_mask, exclude
	)
	var hit := space.intersect_ray(query)
	if hit and from.distance_squared_to(hit.position) < from.distance_squared_to(point):
		return hit.position
	return point


func _eye_at(
	actor: CogitoPlayerAdvanced, root: Transform3D, head: Vector3, look: Vector3
) -> Transform3D:
	var body := Transform3D(Basis(Vector3.UP, look.x), actor.body.position)
	var neck := Transform3D(Basis(Vector3.UP, look.y), actor.neck.position)
	var tilt := Transform3D(Basis(Vector3.RIGHT, look.z), head)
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
