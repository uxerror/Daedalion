extends GdUnitTestSuite

var _codec := DemoCheckpointRecords.codec()


func _block() -> OwnerCheckpointSnapshot:
	var block := OwnerCheckpointSnapshot.new()
	block.binding = 13
	block.life = 5
	block.revision = 3
	block.generation = 19
	block.tick = 600
	block.ack = 0x100000004
	block.last_fresh_tick = 598
	block.disposition = OwnerCheckpointSnapshot.Disposition.HELD
	block.discontinuities = 7
	block.rate = 120
	return block


func test_legacy_alignment_and_framing() -> void:
	var block := _block()
	block.dynamic_support = true
	var wire := _codec.encode(block)
	assert_int(wire.size()).is_equal(96)
	var copy := _codec.decode(wire)
	assert_object(copy).is_not_null()
	assert_object(copy.state).is_null()
	assert_bool(copy.dynamic_support).is_true()
	for field: String in OwnerCheckpointSnapshot.ALIGNMENT + ["disposition", "rate"]:
		assert_int(copy.get(field)).is_equal(block.get(field))
	assert_object(_codec.decode(wire.slice(0, -1))).is_null()
	assert_object(_codec.decode(wire + PackedByteArray([0]))).is_null()
	wire[0] += 1
	assert_object(_codec.decode(wire)).is_null()


func _fill(s: MotorState, invert: bool) -> Array[String]:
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
		block.state = MotorState.new()
		var fields := _fill(block.state, invert)
		block.modifier_generation = 0xffff0012
		block.teleported = invert
		var adapter := DemoLocomotionRecord.tuning(block)
		adapter.stamina_locked = invert
		block.input_blocked = not invert
		adapter.use_floor_slope_for_run_exhaustion = not invert
		for i in DemoLocomotionRecord.ADAPTER_TUNING.size():
			adapter.set(DemoLocomotionRecord.ADAPTER_TUNING[i], 0.123 + i)
		var wire := _codec.encode(block)
		assert_int(wire.size()).is_equal(594)
		assert_int(wire[0]).is_equal(7)
		var copy := _codec.decode(wire)
		assert_object(copy).is_not_null()
		for key in fields:
			var expected: Variant = block.state.get(key)
			if expected is float:
				assert_float(copy.state.get(key)).is_equal_approx(expected, 1e-12)
			else:
				assert_that(copy.state.get(key)).is_equal(expected)
		assert_int(copy.modifier_generation).is_equal(block.modifier_generation)
		for key: String in DemoLocomotionRecord.ADAPTER_TUNING:
			assert_float(DemoLocomotionRecord.tuning(copy).get(key)).is_equal(adapter.get(key))
		assert_bool(copy.input_blocked).is_equal(not invert)
		assert_bool(DemoLocomotionRecord.tuning(copy).stamina_locked).is_equal(invert)
		assert_bool(DemoLocomotionRecord.tuning(copy).use_floor_slope_for_run_exhaustion).is_equal(
			not invert
		)
		assert_bool(copy.teleported).is_equal(invert)
		assert_object(_codec.decode(wire.slice(0, -1))).is_null()
		assert_object(_codec.decode(wire + PackedByteArray([0]))).is_null()
		var bad_stage := wire.duplicate()
		bad_stage[396] = MotorState.LedgeStage.size()
		assert_object(_codec.decode(bad_stage)).is_null()
		var bad_target := wire.duplicate()
		bad_target.encode_float(413, INF)
		assert_object(_codec.decode(bad_target)).is_null()
		wire.encode_double(wire.size() - 8, NAN)
		assert_object(_codec.decode(wire)).is_null()


func test_codec_reuse_preserves_retained_state_and_wire_bytes() -> void:
	var reader := _codec.reader()
	var writer := StreamPeerBuffer.new()
	var block := _block()
	block.state = MotorState.new()
	var original := _codec.encode(block, writer)
	var held := reader.read(original).state
	var position := Vector3(3, 2, 1)
	block.state.transform.origin = position
	var changed := _codec.encode(block, writer)
	var next := reader.read(changed)
	assert_vector(held.transform.origin).is_equal(Vector3.ZERO)
	assert_vector(next.state.transform.origin).is_equal(position)
	block.state = null
	var fallback := _codec.encode(block, writer)
	assert_int(fallback.size()).is_equal(OwnerCheckpointCodec.HEADER_BYTES)
	assert_object(reader.read(fallback).state).is_null()
	assert_vector(reader.read(original).state.transform.origin).is_equal(Vector3.ZERO)
	assert_vector(next.state.transform.origin).is_equal(position)


func _advance_counter(payload: PackedByteArray, cmd: ActorCommand, tick: int) -> PackedByteArray:
	payload.encode_s64(0, payload.decode_s64(0) + int(cmd.move.x) * tick)
	return payload


func test_mixed_set_replays_records_from_one_tick_and_replaces_membership() -> void:
	var history := preload("res://addons/cogito/Networking/net_record_history.gd").new()
	var block := _block()
	block.state = MotorState.new()
	var counter := PackedByteArray()
	counter.resize(8)
	var key := Vector2i(29, 2)
	block.records[key] = {"life": 4, "payload": counter}
	var wire := _codec.encode(block)
	var received := _codec.decode(wire)
	assert_object(received).is_not_null()
	assert_object(_codec.decode(wire.slice(0, -1))).is_null()
	history.steps[key.y] = _advance_counter
	history.restore(received)
	var cmd := ActorCommand.new()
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
	block.state = MotorState.new()
	block.state.mode = MotorState.Mode.SITTING
	block.state.is_sitting = true
	var seat := DemoCheckpointRecords.SeatMotion.new()
	seat.driver_generation = 31
	seat.driving = true
	seat.drive.pose.origin = Vector3(4, 1, -2)
	seat.attachment.origin = Vector3(0.75, 0.8, 0)
	seat.drive.turn = -0.13
	var row := {"life": 31, "payload": seat.encode()}
	block.records[DemoCheckpointRecords.SeatMotion.KEY] = row
	var wire := _codec.encode(block)
	var check := _codec.decode(wire)
	assert_object(check).is_not_null()
	assert_bool(seat.matches(check.records[DemoCheckpointRecords.SeatMotion.KEY].payload)).is_true()
	wire.encode_double(wire.size() - 17, NAN)
	assert_object(_codec.decode(wire)).is_null()
	block.records.clear()
	assert_object(_codec.decode(_codec.encode(block))).is_null()
	block.records[Vector2i(2, 4)] = row
	assert_object(_codec.decode(_codec.encode(block))).is_null()
	block.records.clear()
	block.records[DemoCheckpointRecords.SeatMotion.KEY] = row
	block.state = null
	assert_object(_codec.decode(_codec.encode(block))).is_null()


func test_demo_checkpoint_size_by_mode() -> void:
	var output := []
	var status := OS.execute(
		OS.get_executable_path(),
		[
			"--headless",
			"--path",
			ProjectSettings.globalize_path("res://"),
			"--fixed-fps",
			"60",
			"--quit-after",
			"2000",
			"res://tests/net/authority_trace_runner.tscn",
			"--",
			"--checkpoint-sizes"
		],
		output,
		true
	)
	var log_text := "\n".join(output)
	assert_int(status).is_zero()
	assert_bool("SCRIPT ERROR" in log_text).is_false()
	var rows := {}
	print("mode | protocol 29 | protocol 30")
	for line in log_text.split("\n"):
		if line.begins_with("CHECKPOINT_BYTES "):
			var fields := line.split(" ")
			var size := fields[2].to_int()
			rows[fields[1]] = size
			print("%s | 612 | %d" % [fields[1], size])
			assert_int(size).is_greater(OwnerCheckpointCodec.HEADER_BYTES)
			assert_int(size).is_less_equal(612)
	assert_array(rows.keys()).contains_exactly_in_any_order(
		["ground", "air", "crouch", "slide", "ladder", "swim", "ledge"]
	)


func test_owner_record_keys_and_versions_follow_admitted_profile() -> void:
	var profile := DemoActorInput.layout().snapshot()
	var block := _block()
	block.state = MotorState.new()
	var original := _codec.encode(block)
	var digest := profile.admission_digest()
	profile.checkpoint_schema[27] = profile.checkpoint_schema[1]
	profile.checkpoint_schema.erase(1)
	var codec := OwnerCheckpointCodec.new(profile)
	assert_str(profile.admission_digest()).is_not_equal(digest)
	var remapped := codec.encode(block)
	assert_int(remapped[96]).is_equal(9)
	assert_int(remapped[96 + 4 + 198]).is_equal(27)
	assert_object(codec.decode(remapped)).is_not_null()
	assert_object(codec.decode(original)).is_null()
	remapped[97] += 1
	assert_object(codec.decode(remapped)).is_null()


func test_malformed_tail_never_changes_a_published_snapshot() -> void:
	var block := _block()
	block.state = MotorState.new()
	var reader := _codec.reader()
	var wire := _codec.encode(block)
	var published := reader.read(wire)
	var held_state := published.state
	var held_tuning := DemoLocomotionRecord.tuning(published)
	block.state.transform.origin = Vector3.RIGHT
	DemoLocomotionRecord.tuning(block).jump_cost = 17
	var corrupt := _codec.encode(block)
	corrupt.encode_double(corrupt.size() - 8, NAN)
	assert_object(reader.read(corrupt)).is_null()
	assert_vector(held_state.transform.origin).is_equal(Vector3.ZERO)
	assert_float(held_tuning.jump_cost).is_zero()
	assert_that(_codec.encode(published)).is_equal(wire)
	for offset: int in [96, 392]:
		var invalid := wire.duplicate()
		invalid[offset] = 0
		assert_object(reader.read(invalid)).is_null()
	var duplicate_key := wire.duplicate()
	duplicate_key[392] = duplicate_key[96]
	assert_object(reader.read(duplicate_key)).is_null()
	var wrong_kind := wire.duplicate()
	wrong_kind.resize(wire.size() + OwnerCheckpointCodec.MEMBER_HEADER + 1)
	wrong_kind.encode_u16(94, 1)
	wrong_kind.encode_u32(wire.size(), 2)
	wrong_kind.encode_s64(wire.size() + 4, block.life)
	wrong_kind[wire.size() + 12] = wire[96]
	wrong_kind[wire.size() + 13] = wire[97]
	wrong_kind.encode_u16(wire.size() + 14, 1)
	assert_object(reader.read(wrong_kind)).is_null()
