class_name ExternalImpulseHistory
extends RefCounted
## One target's authoritative impulses. The record lifetime is the target's lifetime.

const Profile := preload("net_sim_profile.gd")
const STRIDE := 28
const RETAIN := 8

var events: Array[Dictionary] = []


func add(tick: int, impulse: Vector3, source: Node = null) -> void:
	if impulse.is_finite() and impulse != Vector3.ZERO:
		var id := source.get_instance_id() if source else 0
		events.append({"tick": tick, "source": id, "impulse": impulse})


func at(tick: int) -> Vector3:
	var sum := Vector3.ZERO
	for row in events:
		if row.tick == tick:
			sum += Vector3(row.impulse)
	return sum


func prune(tick: int) -> void:
	for i in range(events.size() - 1, -1, -1):
		if events[i].tick < tick - RETAIN:
			events.remove_at(i)


func record(rows: Dictionary, handle: int, life: int) -> void:
	if events.is_empty():
		return
	# The sealed motion state still contains every committed impulse on overflow.
	var data := PackedByteArray()
	var start := maxi(0, events.size() - int(4096.0 / STRIDE))
	data.resize((events.size() - start) * STRIDE)
	for i in range(start, events.size()):
		var offset := (i - start) * STRIDE
		var row := events[i]
		var impulse: Vector3 = row.impulse
		data.encode_s64(offset, row.tick)
		data.encode_u64(offset + 8, row.source)
		data.encode_float(offset + 16, impulse.x)
		data.encode_float(offset + 20, impulse.y)
		data.encode_float(offset + 24, impulse.z)
	rows[Vector2i(handle, Profile.IMPULSE)] = {"life": life, "payload": data}


static func vector(data: PackedByteArray, offset: int) -> Vector3:
	return Vector3(
		data.decode_float(offset + 16),
		data.decode_float(offset + 20),
		data.decode_float(offset + 24)
	)


static func valid(data: PackedByteArray) -> bool:
	if data.is_empty() or data.size() % STRIDE:
		return false
	for i in range(0, data.size(), STRIDE):
		if data.decode_s64(i) < 0 or not vector(data, i).is_finite():
			return false
	return true


static func replay(rows: Dictionary, handle: int, tick: int) -> Vector3:
	var sum := Vector3.ZERO
	var key := Vector2i(handle, Profile.IMPULSE)
	if rows.has(key):
		var data: PackedByteArray = rows[key].payload
		for i in range(0, data.size(), STRIDE):
			if data.decode_s64(i) == tick:
				sum += vector(data, i)
	return sum


## Contact targets expose their room-bound proxy. Solo and undeclared bodies use Jolt directly.
static func apply_body(body: RigidBody3D, impulse: Vector3, source: Node) -> void:
	if CogitoProperties.is_client_copy(body):
		return
	if not body.has_meta(&"cogito_contact"):
		body.apply_central_impulse(impulse)
		return
	var footing: Variant = body.get_meta(&"cogito_contact")
	if not footing.proxy.impulses:
		footing.proxy.impulses = new()
		footing.world.contact_space.pending_impulses[footing.proxy] = true
	footing.proxy.impulses.add(footing.world.support_tick + 2, impulse, source)
