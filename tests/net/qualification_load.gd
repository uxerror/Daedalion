extends ActorCommandSource
## Sustained inputs and evidence for the NS9 workload windows.

const PropRoute := preload("res://tests/player/prop_route.gd")

var route: String
var room: Node
var ticks := 0
var active_ticks := 0
var attempts := 0
var corpse: NetNpcCorpse
var barrel: RigidBody3D
var support: RefCounted


func stage(record: Dictionary) -> void:
	var actor: CogitoPlayerAdvanced = room.avatar_for(record.player_id).actor
	match route:
		"push", "sofa_support":
			var lane: String = "barrel_push" if route == "push" else "sofa"
			var level: Node3D = room.active_level()
			var prop := PropRoute.target(level, lane)
			if route == "push":
				actor.global_position = PropRoute.start(level, lane)
			else:
				actor.global_position = prop.to_global(Vector3(0, 1.8, 0))
			actor.velocity = Vector3.ZERO
			room.mark_teleport(record.player_id)
		"dense":
			preload("process_contact.gd").stage(room, "overflow", record.player_id)
		"grip", "contested":
			actor.position = Vector3(0, 0.801, 0.12 if record.display_name == "P2" else 0.0)
			actor.player_attributes.strength.value_current = 6
			room.mark_teleport(record.player_id)
		"corpse":
			var guard: CogitoNPC = room.active_level().get_node("Guard")
			guard.damage_received.emit(1000.0, null, Vector3.ZERO, guard.position)


func authority_tick(tick: int) -> void:
	if route != "corpse":
		return
	if not corpse:
		for node: Node in room.bodies._bodies.values():
			if node is NetNpcCorpse:
				corpse = node
				break
	if corpse and corpse.anchor:
		if tick % 24 == 1:
			corpse.anchor.apply_central_impulse(Vector3.UP * 3)
		active_ticks += int(not corpse.resting and corpse.bones.size() == 40)


func representative(actor: CogitoPlayerAdvanced, block: OwnerCheckpointSnapshot) -> bool:
	match route:
		"dense":
			return actor.owner_prediction.solver.room.contact_set.members.size() == 4
		"grip", "contested":
			return room.carry.attachment_token(actor) != 0
		"push":
			return _touching_barrel(actor)
		"platform", "sofa_support":
			if not support:
				var path := "Platform" if route == "platform" else "ENTRANCE_AREA/loungeDesignSofa2"
				var prop: Node = room.active_level().get_node(path)
				support = (
					preload("res://addons/cogito/Networking/net_support_motion.gd")
					. for_contact(prop)
				)
			return (
				support != null
				and MotorMotionRecord.state(block) != null
				and MotorMotionRecord.state(block).support_key == support.key
			)
		"drive":
			return block.records.has(Vector2i(1, 4))
	return true


func _touching_barrel(actor: CogitoPlayerAdvanced) -> bool:
	var contacts := actor.owner_prediction.solver.room.contact_set
	for key in contacts.members:
		if contacts.space.handles[key].source == barrel:
			return true
	return false


func sample(node: Node, seq: int) -> ActorCommand:
	var actor := node as CogitoPlayer
	var cmd := super.sample(actor, seq)
	cmd.yaw = -PI / 2
	if route in ["grip", "contested"]:
		if ticks == 25:
			actor.network_action_sequence = seq
			room.interactions.submit(
				room.active_level().get_node("Crate/CarryableComponent"), &"interact2"
			)
			actor.network_action_sequence = -1
			attempts += 1
		if ticks > 40:
			cmd.yaw += sin((ticks - 40) * 0.018) * 0.45
	elif route == "push":
		if not barrel:
			barrel = room.active_level().get_node("barrel2")
		var delta := barrel.global_position - actor.global_position
		cmd.yaw = atan2(-delta.x, -delta.z)
		cmd.move = Vector2.UP
	elif route == "drive":
		cmd.move = Vector2(0.5, -0.4 if (floori(ticks / 40.0) % 2) == 0 else 0.4)
	ticks += 1
	return cmd
