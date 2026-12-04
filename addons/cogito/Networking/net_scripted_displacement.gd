class_name ScriptedDisplacementState
extends RefCounted
## A command-independent ride on a declared NS3 provider, including while airborne.

const Support := preload("net_support_motion.gd")
const SIZE := 32


static func capture(
	motion: Support, world_point: Vector3, first: int, last: int
) -> PackedByteArray:
	var bytes := PackedByteArray()
	if not motion or not motion.available or first < 1 or last < first:
		return bytes
	var local := motion.world_pose(first - 1).affine_inverse() * world_point
	bytes.resize(SIZE)
	bytes.encode_u32(0, motion.key)
	bytes.encode_s64(4, first)
	bytes.encode_s64(12, last)
	bytes.encode_float(20, local.x)
	bytes.encode_float(24, local.y)
	bytes.encode_float(28, local.z)
	return bytes


static func valid(bytes: PackedByteArray) -> bool:
	return (
		bytes.size() == SIZE
		and bytes.decode_u32(0) != 0
		and bytes.decode_s64(4) > 0
		and bytes.decode_s64(12) >= bytes.decode_s64(4)
		and point(bytes).is_finite()
	)


static func point(bytes: PackedByteArray) -> Vector3:
	return Vector3(bytes.decode_float(20), bytes.decode_float(24), bytes.decode_float(28))


static func displacement(bytes: PackedByteArray, world: Node, tick: int, footing: int) -> Vector3:
	var key := bytes.decode_u32(0)
	if key == footing or tick < bytes.decode_s64(4) or tick > bytes.decode_s64(12):
		return Vector3.ZERO
	var motion: Support = world.supports.get(key)
	return motion.displacement(tick, point(bytes)) if motion and motion.available else Vector3.ZERO
