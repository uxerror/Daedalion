class_name ActorCommandSchemaTest
extends GdUnitTestSuite

## Frozen protocol-29 order, independent of the manifest.
const ACTION_IDS := [
	&"movement_left",
	&"movement_right",
	&"movement_forward",
	&"movement_backward",
	&"movement_jump",
	&"movement_crouch",
	&"movement_sprint",
	&"view_free_look",
	&"interaction_use",
	&"interaction_use_alternate",
	&"input_primary",
	&"input_secondary",
	&"equipment_cycle_ammo",
	&"equipment_reload",
	&"menu_toggle",
	&"inventory_open",
	&"inventory_drop_item",
	&"quickslot_select_1",
	&"quickslot_select_2",
	&"quickslot_select_3",
	&"quickslot_select_4",
	&"quickslot_previous_equipment",
	&"quickslot_next_equipment",
	&"quickslot_open_wheel",
	&"menu_confirm",
]


func test_protocol_29_action_slots_and_bytes() -> void:
	var profile := Framework.compile(load("res://addons/daedalion/demo/profiles/demo_actor.tres"))
	assert_bool(profile.is_valid()).is_true()
	assert_int(profile.action_wires.size()).is_equal(ACTION_IDS.size())
	for slot in ACTION_IDS.size():
		var wire := profile.action_wires[ACTION_IDS[slot]]
		assert_int(wire).is_equal(slot)
		var cmd := ActorCommand.new()
		cmd.sequence = 0x01020304
		cmd.held = 1 << wire
		cmd.add_edge(wire)
		cmd.add_edge(wire, false)
		var expected := PackedByteArray()
		expected.resize(28)
		expected.encode_u32(0, 0x01020304)
		expected.encode_u32(24, 1 << slot)
		expected.append(slot)
		expected.append(slot | 0x80)
		assert_that(cmd.encode()).is_equal(expected)
		assert_that(ActorCommand.decode(expected, profile).edges).is_equal(cmd.edges)


func test_missing_input_map_binding_rejects_profile() -> void:
	var profile := GameProfile.new()
	profile.id = "test"
	var entry := ModuleEntry.new()
	entry.module_id = "input.actor"
	profile.modules.append(entry)
	var manifest := (
		load("res://addons/daedalion/modules/input/actor/manifest.tres").duplicate(true)
		as ModuleManifest
	)
	manifest.actions[0].input_map = &"missing_test_binding"
	var catalog: Dictionary[String, ModuleManifest] = {manifest.id: manifest}
	var result := ProfileCompiler.compile_catalog(profile, catalog)
	assert_bool(result.is_valid()).is_false()
	assert_str(result.diagnostics[0].code).is_equal("missing_input_action")


func test_context_change_flushes_tap_and_blocks_held_until_release() -> void:
	var profile := LegacyActorInput.layout()
	var sampler := ActorCommandSampler.new(profile)
	var wire := profile.action_wires[&"movement_jump"]
	var event := InputEventAction.new()
	event.action = profile.input_by_wire[wire]
	event.pressed = true
	sampler.collect(event)
	Input.action_press(event.action)
	sampler.set_active(false)
	sampler.set_active(true)
	var neutral := sampler.sample(null, 4)
	assert_bool(neutral.has_control).is_false()
	assert_int(neutral.held).is_zero()
	assert_that(neutral.edges).is_equal(PackedByteArray())
	assert_bool(sampler.sample(null, 5).is_held(wire)).is_false()
	Input.action_release(event.action)
	event.pressed = false
	sampler.collect(event)
	event.pressed = true
	sampler.collect(event)
	event.pressed = false
	sampler.collect(event)
	assert_that(sampler.sample(null, 6).edges).is_equal(PackedByteArray([wire, wire | 0x80]))
	assert_that(sampler.sample(null, 7).edges).is_equal(PackedByteArray())


func test_protocol_29_network_frame_matches_published_bytes() -> void:
	var command := ActorCommand.new()
	command.sequence = 0x01020304
	command.pitch = 0.5
	command.move = Vector2.LEFT
	command.toggle_crouch = true
	command.wield_generation = 0x11223344
	var wire := LegacyActorInput.wire(&"input_primary")
	command.held = 1 << wire
	command.add_edge(wire)
	command.add_edge(wire, false)
	command.add_edge(LegacyActorInput.wire(&"inventory_open"))
	var expected := (
		"2204030201000080bf00000000000000000000003f00000000000400400a8a44332211".hex_decode()
	)
	assert_that(ActorCommandChannel.new().packet(command)).is_equal(expected)
