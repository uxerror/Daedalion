class_name OwnerCheckpointCodecTest
extends GdUnitTestSuite

var _codec := OwnerCheckpointFixture.codec()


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
	assert_int(wire.size()).is_equal(94)
	var copy := _codec.decode(wire)
	assert_object(copy).is_not_null()
	assert_object(MotorMotionRecord.state(copy)).is_null()
	assert_bool(copy.dynamic_support).is_true()
	for field: String in OwnerCheckpointSnapshot.ALIGNMENT + ["disposition", "rate"]:
		assert_int(copy.get(field)).is_equal(block.get(field))
	assert_object(_codec.decode(wire.slice(0, -1))).is_null()
	assert_object(_codec.decode(wire + PackedByteArray([0]))).is_null()
	wire.resize(96)  # v7 fallback used two u16 counts.
	wire[0] = 7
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
		MotorMotionRecord.capture(block, MotorState.new())
		var fields := _fill(MotorMotionRecord.state(block), invert)
		MotorMotionRecord.motion(block).modifier_generation = 0xffff0012
		MotorMotionRecord.motion(block).teleported = invert
		var adapter := StaminaRecord.capture(block)
		adapter.stamina_locked = invert
		MotorMotionRecord.motion(block).input_blocked = not invert
		adapter.use_floor_slope_for_run_exhaustion = not invert
		for i in StaminaRecord.ADAPTER_TUNING.size():
			adapter.settings.set(StaminaRecord.ADAPTER_TUNING[i], 0.123 + i)
		var profile := LegacyActorInput.layout().snapshot()
		for key: String in StaminaRecord.ADAPTER_TUNING:
			profile.resolved_settings["movement.stamina"][key] = adapter.settings.get(key)
		var codec := LegacyCheckpointRecords.for_profile(profile)
		var wire := codec.encode(block)
		assert_int(wire.size()).is_equal(548)
		assert_int(wire[0]).is_equal(8)
		var copy := codec.decode(wire)
		assert_object(copy).is_not_null()
		for key in fields:
			var expected: Variant = MotorMotionRecord.state(block).get(key)
			if expected is float:
				assert_float(MotorMotionRecord.state(copy).get(key)).is_equal_approx(
					expected, 1e-12
				)
			else:
				assert_that(MotorMotionRecord.state(copy).get(key)).is_equal(expected)
		assert_int(MotorMotionRecord.motion(copy).modifier_generation).is_equal(
			MotorMotionRecord.motion(block).modifier_generation
		)
		for key: String in StaminaRecord.ADAPTER_TUNING:
			assert_float(StaminaRecord.tuning(copy).settings.get(key)).is_equal(
				adapter.settings.get(key)
			)
		assert_bool(MotorMotionRecord.motion(copy).input_blocked).is_equal(not invert)
		assert_bool(StaminaRecord.tuning(copy).stamina_locked).is_equal(invert)
		assert_bool(StaminaRecord.tuning(copy).use_floor_slope_for_run_exhaustion).is_equal(
			not invert
		)
		assert_bool(MotorMotionRecord.motion(copy).teleported).is_equal(invert)
		assert_object(codec.decode(wire.slice(0, -1))).is_null()
		assert_object(codec.decode(wire + PackedByteArray([0]))).is_null()
		var bad_stage := wire.duplicate()
		var residual := _offset(wire, 9) + 3
		bad_stage[residual] = MotorState.LedgeStage.size() << 4
		assert_object(codec.decode(bad_stage)).is_null()
		var bad_target := wire.duplicate()
		bad_target.encode_float(residual + 13, INF)
		assert_object(codec.decode(bad_target)).is_null()
		wire.encode_double(wire.size() - 8, NAN)
		assert_object(codec.decode(wire)).is_null()


func test_codec_reuse_preserves_retained_state_and_wire_bytes() -> void:
	var reader := _codec.reader()
	var writer := StreamPeerBuffer.new()
	var block := _block()
	MotorMotionRecord.capture(block, MotorState.new())
	var original := _codec.encode(block, writer)
	var held := MotorMotionRecord.state(reader.read(original))
	var position := Vector3(3, 2, 1)
	MotorMotionRecord.state(block).transform.origin = position
	var changed := _codec.encode(block, writer)
	var next := reader.read(changed)
	assert_vector(held.transform.origin).is_equal(Vector3.ZERO)
	assert_vector(MotorMotionRecord.state(next).transform.origin).is_equal(position)
	MotorMotionRecord.capture(block, null)
	var fallback := _codec.encode(block, writer)
	assert_int(fallback.size()).is_equal(OwnerCheckpointCodec.HEADER_BYTES)
	assert_object(MotorMotionRecord.state(reader.read(fallback))).is_null()
	assert_vector(MotorMotionRecord.state(reader.read(original)).transform.origin).is_equal(
		Vector3.ZERO
	)
	assert_vector(MotorMotionRecord.state(next).transform.origin).is_equal(position)


func _advance_counter(payload: PackedByteArray, cmd: ActorCommand, tick: int) -> PackedByteArray:
	payload.encode_s64(0, payload.decode_s64(0) + int(cmd.move.x) * tick)
	return payload


func test_mixed_set_replays_records_from_one_tick_and_replaces_membership() -> void:
	var history := preload("res://addons/cogito/Networking/net_record_history.gd").new()
	var block := _block()
	MotorMotionRecord.capture(block, MotorState.new())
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
	MotorMotionRecord.capture(block, MotorState.new())
	MotorMotionRecord.state(block).mode = MotorState.Mode.SITTING
	MotorMotionRecord.state(block).is_sitting = true
	var seat := SeatMotionState.new()
	seat.driver_generation = 31
	seat.driving = true
	seat.drive.pose.origin = Vector3(4, 1, -2)
	seat.attachment.origin = Vector3(0.75, 0.8, 0)
	seat.drive.turn = -0.13
	var row := {"life": 31, "payload": seat.encode()}
	block.records[SeatMotionState.KEY] = row
	var wire := _codec.encode(block)
	var check := _codec.decode(wire)
	assert_object(check).is_not_null()
	assert_bool(seat.matches(check.records[SeatMotionState.KEY].payload)).is_true()
	wire.encode_double(wire.size() - 17, NAN)
	assert_object(_codec.decode(wire)).is_null()
	block.records.clear()
	assert_object(_codec.decode(_codec.encode(block))).is_null()
	block.records[Vector2i(2, 4)] = row
	assert_object(_codec.decode(_codec.encode(block))).is_null()
	block.records.clear()
	block.records[SeatMotionState.KEY] = row
	MotorMotionRecord.capture(block, null)
	assert_object(_codec.decode(_codec.encode(block))).is_null()


func test_motor_only_read_checks_mode_owners_before_publication() -> void:
	var profile := Framework.compile(load("res://tests/world/fixtures/minimal_actor_profile.tres"))
	assert_bool(profile.is_valid()).is_true()
	var codec := OwnerCheckpointCodec.new(profile, {}, "actor")
	var reader := codec.reader()
	var block := _block()
	var state := MotorState.new()
	MotorMotionRecord.capture(block, state)
	for mode: MotorState.Mode in [
		MotorState.Mode.IDLE,
		MotorState.Mode.WALKING,
		MotorState.Mode.AIRBORNE,
		MotorState.Mode.AIR_CONTROL,
		MotorState.Mode.FREE_FALL,
		MotorState.Mode.JUMPING
	]:
		state.mode = mode
		var copy := reader.read(codec.encode(block))
		assert_object(copy).is_not_null()
		assert_int(MotorMotionRecord.state(copy).mode).is_equal(mode)
	state.mode = MotorState.Mode.IDLE
	var original := codec.encode(block)
	var held := reader.read(original)
	assert_int(original[92]).is_equal(1)
	assert_int(original[93]).is_zero()
	assert_int(original[94]).is_equal(1)
	var payload := 94 + 3
	for mode: MotorState.Mode in [
		MotorState.Mode.SITTING,
		MotorState.Mode.SLIDING,
		MotorState.Mode.SPRINTING,
		MotorState.Mode.SNEAKING,
		MotorState.Mode.ROLLING,
		MotorState.Mode.IDLE
	]:
		var invalid := original.duplicate()
		invalid[payload] = mode
		if mode in [MotorState.Mode.IDLE, MotorState.Mode.SITTING]:
			invalid.encode_u16(payload + 1, invalid.decode_u16(payload + 1) | (1 << 11))
		(
			assert_object(reader.read(invalid))
			. override_failure_message(
				(
					"Published motor-only mode %s, flags %d"
					% [MotorState.Mode.keys()[mode], invalid.decode_u16(payload + 1)]
				)
			)
			. is_null()
		)
		assert_that(codec.encode(held)).is_equal(original)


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
	print("mode | protocol 30 | protocol 31")
	for line in log_text.split("\n"):
		if line.begins_with("CHECKPOINT_BYTES "):
			var fields := line.split(" ")
			var size := fields[2].to_int()
			rows[fields[1]] = size
			print("%s | %d | %d" % [fields[1], 392 if fields[1] == "motor_only" else 594, size])
			assert_int(size).is_greater(OwnerCheckpointCodec.HEADER_BYTES)
			assert_int(size).is_less_equal(612)
	assert_array(rows.keys()).contains_exactly_in_any_order(
		[
			"ground",
			"air",
			"crouch",
			"slide",
			"ladder",
			"swim",
			"ledge",
			"sprint",
			"roll",
			"motor_only",
			"without_slide"
		]
	)


func _offset(wire: PackedByteArray, id: int) -> int:
	var pos := OwnerCheckpointCodec.HEADER_BYTES
	for i in wire[92]:
		if wire[pos] == id:
			return pos
		var header := wire.decode_u16(pos + 1)
		pos += 4 + (header & 0x0fff) + int(header >> 12 == 15)
	return -1


func test_owner_record_keys_and_versions_follow_admitted_profile() -> void:
	var profile := LegacyActorInput.layout().snapshot()
	var block := _block()
	MotorMotionRecord.capture(block, MotorState.new())
	var original := _codec.encode(block)
	var digest := profile.admission_digest()
	profile.checkpoint_schema[27] = profile.checkpoint_schema[1]
	profile.checkpoint_schema.erase(1)
	var codec := OwnerCheckpointCodec.new(profile)
	assert_str(profile.admission_digest()).is_not_equal(digest)
	var remapped := codec.encode(block)
	assert_int(remapped[OwnerCheckpointCodec.HEADER_BYTES]).is_equal(9)
	# 94 fixed bytes + 8 three-byte headers + (25+25+1+8+17+13+5+26) payload bytes.
	assert_int(remapped[238]).is_equal(27)
	assert_object(codec.decode(remapped)).is_not_null()
	assert_object(codec.decode(original)).is_null()
	remapped[96] ^= 0x10
	assert_object(codec.decode(remapped)).is_null()


func test_malformed_tail_never_changes_a_published_snapshot() -> void:
	var block := _block()
	MotorMotionRecord.capture(block, MotorState.new())
	StaminaRecord.capture(block).settings.jump_cost = 0
	var reader := _codec.reader()
	var wire := _codec.encode(block)
	var published := reader.read(wire)
	var held_state := MotorMotionRecord.state(published)
	var held_tuning := StaminaRecord.tuning(published)
	MotorMotionRecord.state(block).transform.origin = Vector3.RIGHT
	StaminaRecord.capture(block).settings.jump_cost = 17
	var corrupt := _codec.encode(block)
	corrupt.encode_double(corrupt.size() - 8, NAN)
	assert_object(reader.read(corrupt)).is_null()
	assert_vector(held_state.transform.origin).is_equal(Vector3.ZERO)
	assert_float(held_tuning.settings.jump_cost).is_zero()
	assert_that(_codec.encode(published)).is_equal(wire)
	for offset: int in [_offset(wire, 1), _offset(wire, 9)]:
		var invalid := wire.duplicate()
		invalid[offset] = 0
		assert_object(reader.read(invalid)).is_null()
	var duplicate_key := wire.duplicate()
	duplicate_key[_offset(wire, 9)] = 1
	assert_object(reader.read(duplicate_key)).is_null()
	var wrong_kind := wire.duplicate()
	wrong_kind.resize(wire.size() + OwnerCheckpointCodec.MEMBER_HEADER + 1)
	wrong_kind[93] = 1
	wrong_kind.encode_u32(wire.size(), 2)
	wrong_kind.encode_s64(wire.size() + 4, block.life)
	wrong_kind[wire.size() + 12] = wire[94]
	wrong_kind[wire.size() + 13] = 2
	wrong_kind.encode_u16(wire.size() + 14, 1)
	assert_object(reader.read(wrong_kind)).is_null()


func test_all_value_records_refuse_unknown_duplicate_order_version_and_length() -> void:
	var block := _block()
	MotorMotionRecord.capture(block, MotorState.new())
	var original := _codec.encode(block)
	var previous := 0
	for id: int in [1, 9, 10, 11, 12, 13, 14, 15, 16]:
		var pos := _offset(original, id)
		assert_int(pos).is_greater(0)
		var unknown := original.duplicate()
		unknown[pos] = 254
		assert_object(_codec.decode(unknown)).is_null()
		var corrupt := original.duplicate()
		corrupt.encode_u16(pos + 1, 0x0fff)
		assert_object(_codec.decode(corrupt)).is_null()
		corrupt = original.duplicate()
		corrupt[pos + 2] ^= 0x10
		assert_object(_codec.decode(corrupt)).is_null()
		if previous:
			corrupt = original.duplicate()
			corrupt[pos] = previous
			assert_object(_codec.decode(corrupt)).is_null()
			corrupt[_offset(original, previous)] = id
			assert_object(_codec.decode(corrupt)).is_null()
		previous = id
	var profile := LegacyActorInput.layout().snapshot()
	profile.checkpoint_schema[9].codec = "res://tests/modules/movement/trailing_checkpoint_codec.gd"
	assert_object(LegacyCheckpointRecords.for_profile(profile).decode(original)).is_null()


func _member(block: OwnerCheckpointSnapshot, handle: int, wire: int, life: int, bytes: int) -> void:
	var data := PackedByteArray()
	data.resize(bytes)
	if wire == 5:
		for offset: int in [12, 28, 44]:
			data.encode_float(offset, 1.0)
	block.records[Vector2i(handle, wire)] = {"life": life, "payload": data}


func test_equipment_charge_and_capacity_must_be_finite() -> void:
	const Phase := preload("res://addons/cogito/Networking/net_wield_phase.gd")
	var block := _block()
	MotorMotionRecord.capture(block, MotorState.new())
	_member(block, Phase.KEY.x, Phase.KEY.y, block.life, Phase.BYTES)
	var payload: PackedByteArray = block.records[Phase.KEY].payload
	payload.encode_s32(Phase.Field.GUN * 4, 1)
	payload.encode_float(Phase.Field.CHARGE * 4, 3.5)
	payload.encode_float(Phase.Field.CAPACITY * 4, 8.0)
	payload.encode_s32(Phase.Field.RESERVE * 4, 2)
	var original := _codec.encode(block)
	var reader := _codec.reader()
	var held := reader.read(original)
	assert_object(held).is_not_null()
	assert_bool(Phase.can_reload(held.records[Phase.KEY].payload, 0)).is_true()
	for field: int in [Phase.Field.CHARGE, Phase.Field.CAPACITY]:
		for invalid: float in [NAN, INF, -INF]:
			var wire := original.duplicate()
			wire.encode_float(wire.size() - Phase.BYTES + field * 4, invalid)
			var message := "Published equipment %s = %s" % [Phase.Field.keys()[field], invalid]
			assert_object(reader.read(wire)).override_failure_message(message).is_null()
			assert_that(_codec.encode(held)).is_equal(original)


func test_member_owners_validate_the_complete_set_before_publication() -> void:
	var block := _block()
	MotorMotionRecord.capture(block, MotorState.new())
	_member(block, 1, 3, block.life, 56)
	assert_object(_codec.decode(_codec.encode(block))).is_not_null()
	block.records[Vector2i(1, 3)].life += 1
	assert_object(_codec.decode(_codec.encode(block))).is_null()
	block.records.clear()
	_member(block, 2, 6, 12, 28)
	assert_object(_codec.decode(_codec.encode(block))).is_null()
	_member(block, 2, 5, 12, 102)
	_member(block, 2, 8, 4, 50)
	assert_object(_codec.decode(_codec.encode(block))).is_not_null()
	_member(block, 3, 5, 12, 102)
	_member(block, 3, 8, 5, 50)
	assert_object(_codec.decode(_codec.encode(block))).is_null()
	block.records.erase(Vector2i(3, 8))
	var contact: PackedByteArray = block.records[Vector2i(2, 5)].payload
	contact.encode_float(0, NAN)
	assert_object(_codec.decode(_codec.encode(block))).is_null()
	contact.encode_float(0, 0)
	block.records.erase(Vector2i(2, 5))
	assert_object(_codec.decode(_codec.encode(block))).is_null()
	_member(block, 2, 5, 12, 102)
	for handle in range(3, 7):
		_member(block, handle, 5, 4, 102)
	assert_object(_codec.decode(_codec.encode(block))).is_null()
	block.records.clear()
	_member(block, 1, 6, block.life + 1, 28)
	assert_object(_codec.decode(_codec.encode(block))).is_null()
	block.records.clear()
	_member(block, 1, 7, block.life, 32)
	var displacement: PackedByteArray = block.records[Vector2i(1, 7)].payload
	displacement.encode_u32(0, 1)
	displacement.encode_s64(4, 1)
	displacement.encode_s64(12, 1)
	assert_object(_codec.decode(_codec.encode(block))).is_not_null()
	block.records[Vector2i(1, 7)].life += 1
	assert_object(_codec.decode(_codec.encode(block))).is_null()


func test_runtime_tuning_deltas_keep_f64_at_the_maximum_block_size() -> void:
	var block := _block()
	var state := MotorState.new()
	MotorMotionRecord.capture(block, state)
	state.jump_target_speed = 7.000000000001
	state.jump_remaining = 0.125
	var adapter := StaminaRecord.capture(block)
	for i in StaminaRecord.ADAPTER_TUNING.size():
		adapter.settings.set(StaminaRecord.ADAPTER_TUNING[i], 20.000000000001 + i)
	var wire := _codec.encode(block)
	assert_int(wire.size()).is_equal(612)
	var value := StaminaRecord.tuning(_codec.decode(wire))
	for key: String in StaminaRecord.ADAPTER_TUNING:
		assert_float(value.settings.get(key)).is_equal(adapter.settings.get(key))


func test_extended_versions_have_one_canonical_header() -> void:
	var profile := LegacyActorInput.layout().snapshot()
	profile.checkpoint_schema[9].version = 255
	var codec := LegacyCheckpointRecords.for_profile(profile)
	var block := _block()
	MotorMotionRecord.capture(block, MotorState.new())
	var wire := codec.encode(block)
	var pos := _offset(wire, 9)
	assert_int(wire[pos + 2] >> 4).is_equal(15)
	assert_int(wire[pos + 3]).is_equal(255)
	assert_object(codec.decode(wire)).is_not_null()
	wire[pos + 3] = 15
	assert_object(codec.decode(wire)).is_null()
