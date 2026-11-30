extends GdUnitTestSuite

const Codec := preload("res://addons/cogito/Networking/net_owner_state.gd")


func _block() -> NetOwnerState:
	var block := Codec.new()
	block.binding = 13
	block.life = 5
	block.revision = 3
	block.generation = 19
	block.tick = 600
	block.ack = 0x100000004
	block.last_fresh_tick = 598
	block.disposition = Codec.Disposition.HELD
	block.discontinuities = 7
	block.rate = 120
	return block


func test_legacy_alignment_and_framing() -> void:
	var block := _block()
	block.dynamic_support = true
	var wire := Codec.encode(block)
	assert_int(wire.size()).is_equal(96)
	var copy := Codec.decode(wire)
	assert_object(copy).is_not_null()
	assert_object(copy.state).is_null()
	assert_bool(copy.dynamic_support).is_true()
	for field: String in Codec.ALIGNMENT + ["disposition", "rate"]:
		assert_int(copy.get(field)).is_equal(block.get(field))
	assert_object(Codec.decode(wire.slice(0, -1))).is_null()
	assert_object(Codec.decode(wire + PackedByteArray([0]))).is_null()
	wire[0] += 1
	assert_object(Codec.decode(wire)).is_null()


func _fill(s: CogitoMovementState, invert: bool) -> Array[String]:
	var fields: Array[String] = []
	for prop: Dictionary in s.get_property_list():
		if not (
			prop.usage & PROPERTY_USAGE_SCRIPT_VARIABLE and prop.usage & PROPERTY_USAGE_STORAGE
		):
			continue
		var key: String = prop.name
		fields.append(key)
		var n := fields.size()
		match prop.type:
			TYPE_BOOL:
				s.set(key, (n % 2 == 0) != invert)
			TYPE_INT:
				s.set(key, 2)
			TYPE_FLOAT:
				s.set(key, 0.147 * n)
			TYPE_VECTOR2:
				s.set(key, Vector2(n, -n))
			TYPE_VECTOR3:
				s.set(key, Vector3(n, 1.25, -n))
			TYPE_BASIS:
				s.set(key, Basis(Vector3.UP, 0.7))
			TYPE_TRANSFORM3D:
				s.set(key, Transform3D(Basis(Vector3.RIGHT, 0.3), Vector3(-123456.75, 12, n)))
			_:
				fail("Unhandled checkpoint field " + key)
	return fields


func test_every_stored_field_and_adapter_latch_round_trips() -> void:
	for invert: bool in [false, true]:
		var block := _block()
		block.state = CogitoMovementState.new()
		var fields := _fill(block.state, invert)
		block.modifier_generation = 0xffff0012
		block.teleported = invert
		block.stamina_locked = invert
		block.input_blocked = not invert
		block.use_floor_slope_for_run_exhaustion = not invert
		for i in Codec.STAMINA_TUNING.size():
			block.set(Codec.STAMINA_TUNING[i], 0.123 + i)
		var wire := Codec.encode(block)
		assert_int(wire.size()).is_equal(612)
		assert_int(wire[0]).is_equal(6)
		var copy := Codec.decode(wire)
		assert_object(copy).is_not_null()
		for key in fields:
			var expected: Variant = block.state.get(key)
			if expected is float:
				assert_float(copy.state.get(key)).is_equal_approx(expected, 1e-12)
			else:
				assert_that(copy.state.get(key)).is_equal(expected)
		assert_int(copy.modifier_generation).is_equal(block.modifier_generation)
		for key: String in Codec.STAMINA_TUNING:
			assert_float(copy.get(key)).is_equal(block.get(key))
		assert_bool(copy.input_blocked).is_equal(not invert)
		assert_bool(copy.stamina_locked).is_equal(invert)
		assert_bool(copy.use_floor_slope_for_run_exhaustion).is_equal(not invert)
		assert_bool(copy.teleported).is_equal(invert)
		assert_object(Codec.decode(wire.slice(0, -1))).is_null()
		assert_object(Codec.decode(wire + PackedByteArray([0]))).is_null()
		var bad_stage := wire.duplicate()
		bad_stage[130] = CogitoMovementState.LedgeStage.size()
		assert_object(Codec.decode(bad_stage)).is_null()
		var bad_target := wire.duplicate()
		bad_target.encode_float(135, INF)
		assert_object(Codec.decode(bad_target)).is_null()
		wire.encode_double(wire.size() - 8, NAN)
		assert_object(Codec.decode(wire)).is_null()


func test_codec_reuse_preserves_retained_state_and_wire_bytes() -> void:
	var reader := Codec.Reader.new()
	var writer := StreamPeerBuffer.new()
	var block := _block()
	block.state = CogitoMovementState.new()
	var original := Codec.encode(block, writer)
	var held := reader.read(original).state
	var position := Vector3(3, 2, 1)
	block.state.transform.origin = position
	var changed := Codec.encode(block, writer)
	var next := reader.read(changed)
	assert_vector(held.transform.origin).is_equal(Vector3.ZERO)
	assert_vector(next.state.transform.origin).is_equal(position)
	block.state = null
	var fallback := Codec.encode(block, writer)
	assert_int(fallback.size()).is_equal(Codec.HEADER_BYTES)
	assert_object(reader.read(fallback).state).is_null()
	assert_vector(reader.read(original).state.transform.origin).is_equal(Vector3.ZERO)
	assert_vector(next.state.transform.origin).is_equal(position)


func _advance_counter(
	payload: PackedByteArray, cmd: CogitoPlayerCommand, tick: int
) -> PackedByteArray:
	payload.encode_s64(0, payload.decode_s64(0) + int(cmd.move.x) * tick)
	return payload


func test_mixed_set_replays_records_from_one_tick_and_replaces_membership() -> void:
	var history := preload("res://addons/cogito/Networking/net_record_history.gd").new()
	var block := _block()
	block.state = CogitoMovementState.new()
	var counter := PackedByteArray()
	counter.resize(8)
	var key := Vector2i(29, 2)
	block.records[key] = {"life": 4, "payload": counter}
	var wire := Codec.encode(block)
	var received := Codec.decode(wire)
	assert_object(received).is_not_null()
	assert_object(Codec.decode(wire.slice(0, -1))).is_null()
	history.steps[key.y] = _advance_counter
	history.restore(received)
	var cmd := CogitoPlayerCommand.new()
	cmd.move = Vector2.RIGHT
	for i in range(1, 5):
		cmd.sequence = block.ack + i
		history.advance(cmd, block.tick + i)
	var expected := (block.tick * 4) + 10
	assert_int(history.current[key].payload.decode_s64(0)).is_equal(expected)
	assert_int(received.records[key].payload.decode_s64(0)).is_zero()
	block.records[key].payload = history.current[key].payload.duplicate()
	block.ack += 4
	assert_bool(history.matches(block)).is_true()
	block.records[key].life += 1
	assert_bool(history.matches(block)).is_false()
	block.records.clear()
	history.restore(block)
	assert_dict(history.current).is_empty()


func test_seat_record_requires_avatar_and_bound_grant() -> void:
	var block := _block()
	block.state = CogitoMovementState.new()
	block.state.mode = CogitoMovementState.Mode.SITTING
	block.state.is_sitting = true
	var seat := Codec.SeatMotion.new()
	seat.driver_generation = 31
	seat.driving = true
	seat.drive.pose.origin = Vector3(4, 1, -2)
	seat.attachment.origin = Vector3(0.75, 0.8, 0)
	seat.drive.turn = -0.13
	var row := {"life": 31, "payload": seat.encode()}
	block.records[Codec.SeatMotion.KEY] = row
	var wire := Codec.encode(block)
	var check := Codec.decode(wire)
	assert_object(check).is_not_null()
	assert_bool(seat.matches(check.records[Codec.SeatMotion.KEY].payload)).is_true()
	wire.encode_double(wire.size() - 17, NAN)
	assert_object(Codec.decode(wire)).is_null()
	block.records.clear()
	assert_object(Codec.decode(Codec.encode(block))).is_null()
	block.records[Vector2i(2, 4)] = row
	assert_object(Codec.decode(Codec.encode(block))).is_null()
	block.records.clear()
	block.records[Codec.SeatMotion.KEY] = row
	block.state = null
	assert_object(Codec.decode(Codec.encode(block))).is_null()
