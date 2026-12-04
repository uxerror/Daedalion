class_name SeatMotionState
extends RefCounted
## The avatar seat record is private and scoped by room, actor life and seat grant.

const Profile := preload("net_sim_profile.gd")
const Drive := preload("net_vehicle_drive.gd")
const KEY := Vector2i(1, 4)
const BYTES := 125
const ANGLE_EPSILON := 0.001
const SPEED_EPSILON := 0.10

var drive := Drive.new()
var attachment := Transform3D.IDENTITY
var driver_generation := 0
var driving := false


static func target(seat: CogitoSittable) -> Node3D:
	var node: Node = seat.sit_position_node
	var body: Node3D = seat
	while node:
		if node is CogitoVehicle:
			return node.drive_target()
		if node.has_meta(&"net_driver"):
			return node
		if node is RigidBody3D and body == seat:
			body = node
		node = node.get_parent()
	return body


static func predicts_vehicle(vehicle: CogitoVehicle) -> bool:
	var world: Node = vehicle.get_meta(&"cogito_net_world")
	for rule: Profile in world.entities.simulation.capabilities(vehicle):
		if rule.capability == &"motion":
			return rule.simulation == Profile.Simulation.INPUT
	return false


static func center_yaw(actor: CogitoPlayerAdvanced, seat: CogitoSittable) -> float:
	if not seat.look_marker_node:
		return 0
	var look := seat.sit_position_node.to_local(seat.look_marker_node.global_position)
	look -= actor.body.position + actor.neck.position
	return atan2(-look.x, -look.z)


func capture(seat: CogitoSittable) -> PackedByteArray:
	var body := target(seat)
	var driver := (
		body.get_meta(&"net_driver", null) as CogitoVehicle
		if body.has_meta(&"net_driver")
		else null
	)
	driving = driver == seat and driver != null and predicts_vehicle(driver)
	drive.pose = body.global_transform
	attachment = drive.pose.affine_inverse() * seat.sit_position_node.global_transform
	if driver:
		driver_generation = driver.grant_generation
	if driver and predicts_vehicle(driver):
		drive.velocity = driver.velocity
		drive.turn = driver.rotation_momentum
	elif body is RigidBody3D:
		drive.velocity = body.linear_velocity
		drive.turn = body.angular_velocity.dot(CogitoVehicle.parent_basis(body).y.normalized())
	return encode()


func encode() -> PackedByteArray:
	var a := drive.pose
	var b := attachment
	var vectors := PackedVector3Array(
		[
			a.basis.x,
			a.basis.y,
			a.basis.z,
			a.origin,
			b.basis.x,
			b.basis.y,
			b.basis.z,
			b.origin,
			drive.velocity,
		]
	)
	var data := vectors.to_byte_array()
	data.resize(BYTES)
	data.encode_double(108, drive.turn)
	data.encode_s64(116, driver_generation)
	data[124] = int(driving)
	return data


func read(data: PackedByteArray) -> void:
	var v := data.slice(0, 108).to_vector3_array()
	drive.pose = Transform3D(Basis(v[0], v[1], v[2]), v[3])
	attachment = Transform3D(Basis(v[4], v[5], v[6]), v[7])
	drive.velocity = v[8]
	drive.turn = data.decode_double(108)
	driver_generation = data.decode_s64(116)
	driving = data[124] == 1


static func valid(data: PackedByteArray) -> bool:
	if data.size() != BYTES or data[124] > 1 or data.decode_s64(116) < int(data[124]):
		return false
	for vector: Vector3 in data.slice(0, 108).to_vector3_array():
		if not vector.is_finite():
			return false
	return is_finite(data.decode_double(108))


static func basis_error(a: Basis, b: Basis) -> float:
	# Basis axis chords also capture a change of scale.
	return maxf(a.x.distance_to(b.x), maxf(a.y.distance_to(b.y), a.z.distance_to(b.z)))


func matches(data: PackedByteArray) -> bool:
	var other := get_script().new() as RefCounted
	other.read(data)
	return (
		driver_generation == other.driver_generation
		and driving == other.driving
		and attachment.origin.distance_to(other.attachment.origin) <= 0.01
		and attachment.basis.is_equal_approx(other.attachment.basis)
		and drive.pose.origin.distance_to(other.drive.pose.origin) <= 0.02
		and basis_error(drive.pose.basis, other.drive.pose.basis) <= ANGLE_EPSILON
		and drive.velocity.distance_to(other.drive.velocity) <= SPEED_EPSILON
		and absf(drive.turn - other.drive.turn) <= SPEED_EPSILON
	)
