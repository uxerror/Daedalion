class_name LegacyCheckpointRecords
extends RefCounted

const SeatMotion := preload("net_seat_motion.gd")
const WieldPhase := preload("net_wield_phase.gd")
const Grip := preload("net_contact_grip.gd")
const Profile := preload("net_sim_profile.gd")
const Displacement := preload("net_scripted_displacement.gd")
const Impulses := preload("net_external_impulses.gd")

static var _codec: OwnerCheckpointCodec


static func codec() -> OwnerCheckpointCodec:
	if _codec == null:
		_codec = for_profile(LegacyActorInput.layout())
	return _codec


## Translate the room simulation's local capability handles at the transport boundary.
static func for_profile(profile: ResolvedProfile) -> OwnerCheckpointCodec:
	return OwnerCheckpointCodec.new(
		profile,
		validate,
		{
			"movement.motor.motion": 1,
			"physics.carry.grip": 2,
			"combat.equipment.phase": WieldPhase.KEY.y,
			"transport.seat.occupancy": SeatMotion.KEY.y,
			"physics.contact.motion": Profile.CONTACT,
			"physics.contact.impulse": Profile.IMPULSE,
			"physics.scripted_motion.displacement": Profile.DISPLACEMENT.y,
			"physics.carry.spring": Grip.WIRE
		}
	)


static func validate(value: OwnerCheckpointSnapshot) -> bool:
	var found_grip := false
	var contact_count := 0
	for key in value.records:
		var row := value.records[key]
		var length: int = row.payload.size()
		var lifetime: int = row.life
		if key.y == SeatMotion.KEY.y:
			if key != SeatMotion.KEY or not SeatMotion.valid(row.payload):
				return false
		if key == WieldPhase.KEY:
			if lifetime != value.life or length != WieldPhase.BYTES:
				return false
		if key.y == Profile.DISPLACEMENT.y:
			if (
				key != Profile.DISPLACEMENT
				or lifetime != value.life
				or not Displacement.valid(row.payload)
			):
				return false
		if key.y == Profile.IMPULSE:
			if (
				key.x != 1
				and (
					value.records.get(Vector2i(key.x, Profile.CONTACT), {}).get("life", -1)
					!= lifetime
				)
			):
				return false
			if (key.x == 1 and lifetime != value.life) or not Impulses.valid(row.payload):
				return false
		if key.y == Grip.WIRE:
			if found_grip or not value.records.has(Vector2i(key.x, Profile.CONTACT)):
				return false
			if not Grip.valid(row.payload):
				return false
			found_grip = true
		if key.y == Profile.CONTACT:
			contact_count += 1
			if contact_count > Profile.CONTACT_LIMIT or length != Profile.CONTACT_BYTES:
				return false
			if row.payload[100] > 3 or row.payload[101] > Profile.CONTACT_RETAIN:
				return false
	var seated := value.state != null and value.state.mode == MotorState.Mode.SITTING
	return value.records.has(SeatMotion.KEY) == seated and (not seated or value.state.is_sitting)
