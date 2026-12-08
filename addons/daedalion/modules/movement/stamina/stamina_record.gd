class_name StaminaRecord
extends CheckpointRecordCodec

const ID := &"movement.stamina.state"
const FLAGS_FIELDS := ["has_stamina", "regen_active", "regen_stopped"]
const ADAPTER_FLAGS := ["stamina_locked", "use_floor_slope_for_run_exhaustion"]
const ADAPTER_TUNING := [
	"value_max",
	"stamina_regen_speed",
	"run_exhaustion_speed",
	"uphill_run_exhaustion_max_speed",
	"downhill_run_exhaustion_max_speed",
	"step_slope_multiplier",
	"regenerate_after",
	"jump_cost"
]
var _defaults := StaminaSettings.new()


static func tuning(block: OwnerCheckpointSnapshot) -> StaminaCheckpointValue:
	return block.module_values.get(ID)


static func capture(block: OwnerCheckpointSnapshot) -> StaminaCheckpointValue:
	if not block.module_values.has(ID):
		block.module_values[ID] = StaminaCheckpointValue.new()
	return block.module_values[ID]


func bind_settings(values: Dictionary) -> void:
	for key: String in ADAPTER_TUNING:
		if values.has(key):
			_defaults.set(key, values[key])


func put(stream: StreamPeerBuffer, block: OwnerCheckpointSnapshot) -> void:
	var state := MotorMotionRecord.state(block)
	var value: StaminaCheckpointValue = block.module_values.get(ID)
	var current := value.settings if value else _defaults
	var flags := 0
	for i in FLAGS_FIELDS.size():
		flags |= int(state.get(FLAGS_FIELDS[i])) << i
	if value:
		for i in ADAPTER_FLAGS.size():
			flags |= int(value.get(ADAPTER_FLAGS[i])) << (i + FLAGS_FIELDS.size())
	stream.put_u8(flags)
	var mask := 0
	for i in ADAPTER_TUNING.size():
		var key: String = ADAPTER_TUNING[i]
		mask |= int(current.get(key) != _defaults.get(key)) << i
	stream.put_u8(mask)
	stream.put_double(state.stamina)
	stream.put_double(state.previous_y)
	stream.put_double(state.regen_remaining * block.rate)
	for i in ADAPTER_TUNING.size():
		if mask & (1 << i):
			stream.put_double(current.get(ADAPTER_TUNING[i]))


func decode(stream: StreamPeerBuffer, alignment: OwnerCheckpointSnapshot) -> Variant:
	var flags := stream.get_u8()
	var mask := stream.get_u8()
	var result := StaminaCheckpointValue.new()
	for i in FLAGS_FIELDS.size():
		result.fields[FLAGS_FIELDS[i]] = bool(flags & (1 << i))
	for i in ADAPTER_FLAGS.size():
		result.set(ADAPTER_FLAGS[i], bool(flags & (1 << (i + FLAGS_FIELDS.size()))))
	var valid := flags < (1 << (FLAGS_FIELDS.size() + ADAPTER_FLAGS.size()))
	for key: String in ["stamina", "previous_y", "regen_remaining"]:
		var number := stream.get_double()
		valid = valid and is_finite(number)
		if key == "regen_remaining":
			valid = valid and number >= 0
			number /= alignment.rate
		result.fields[key] = number
	for i in ADAPTER_TUNING.size():
		var key: String = ADAPTER_TUNING[i]
		var number: float = _defaults.get(key)
		if mask & (1 << i):
			if stream.get_available_bytes() < 8:
				return null
			var override := stream.get_double()
			valid = valid and is_finite(override) and override != number
			number = override
		result.settings.set(key, number)
	return result if valid else null
