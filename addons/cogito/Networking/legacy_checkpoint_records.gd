class_name LegacyCheckpointRecords
extends RefCounted

const SeatMotion := preload("net_seat_motion.gd")
const WieldPhase := preload("net_wield_phase.gd")
const Grip := preload("net_contact_grip.gd")
const Profile := preload("net_sim_profile.gd")


## Translate the room simulation's local capability handles at the transport boundary.
static func for_profile(profile: ResolvedProfile) -> OwnerCheckpointCodec:
	return OwnerCheckpointCodec.new(
		profile,
		{
			"physics.carry.grip": 2,
			"combat.equipment.phase": WieldPhase.KEY.y,
			"transport.seat.occupancy": SeatMotion.KEY.y,
			"physics.contact.motion": Profile.CONTACT,
			"physics.contact.impulse": Profile.IMPULSE,
			"physics.scripted_motion.displacement": Profile.DISPLACEMENT.y,
			"physics.carry.spring": Grip.WIRE
		},
		profile.world_defaults.get("actor_archetype", "")
	)
