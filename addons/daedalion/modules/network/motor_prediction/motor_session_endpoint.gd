class_name MotorSessionEndpoint
extends Node
## One admitted owner stream per peer in the static actor world.

var corrections := 0
var largest_correction := 0.0
var _context: SessionContext
var _world: WorldContext
var _codec: OwnerCheckpointCodec
var _owned: Dictionary[int, EntityContext]
var _local: CharacterMotor
var _replay: StaticMotorReplaySpace
var _history: Dictionary[int, Dictionary]
var _latest := -1
var _ack := -1
var _pending: OwnerCheckpointSnapshot
var _stream := StreamPeerBuffer.new()
var _discarded := -1


func bind_context(context: SessionContext, role: String) -> void:
	name = "MotorEndpoint"
	_context = context
	_codec = OwnerCheckpointCodec.new(
		context._profile, {}, context._profile.world_defaults.get("actor_archetype", "")
	)
	context.world_entered.connect(_enter_world)
	if role == "server":
		context.peer_admitted.connect(_admit)
		context.peer_left.connect(_leave)


func _enter_world(world: WorldContext) -> void:
	_world = world


func _admit(peer: int) -> void:
	if (
		not is_instance_valid(_world)
		or _owned.has(peer)
		or not _context._profile.world_defaults.has("actor_archetype")
	):
		return
	var actor := _world.spawn_player(false)
	var motor := actor.service("movement.motor.step", "server") as CharacterMotor
	var queue := MotorCommandQueue.new()
	motor.source = queue
	_owned[peer] = actor
	motor.presented.connect(_publish.bind(peer, motor, queue))
	_spawn_owner.rpc_id(peer, actor.transform)


func _leave(peer: int) -> void:
	if _owned.has(peer):
		_owned[peer].queue_free()
		_owned.erase(peer)


@rpc("authority", "call_remote", "reliable", 0)
func _spawn_owner(pose: Transform3D) -> void:
	if multiplayer.is_server() or not _world or _local:
		return
	var actor := _world.spawn_player(true)
	actor.transform = pose
	_local = actor.service("movement.motor.step", "predicting_owner")
	_replay = StaticMotorReplaySpace.new()
	_replay.bind(_world, _local)
	_local.before_sample.connect(reconcile)
	_local.sampled.connect(_send_command)
	_local.presented.connect(_save_post)


func _send_command(command: ActorCommand) -> void:
	_latest = command.sequence
	var data := command.encode()
	_history[_latest] = {"command": data}
	if _history.size() > MotorCommandQueue.CAPACITY:
		_discarded = _history.keys()[0]
		_history.erase(_discarded)
	_command_batch.rpc_id(1, data)


func _save_post(_pose: Transform3D, _eye: Transform3D) -> void:
	_history[_latest].post = _motion_bytes(_capture(_local))


func _capture(motor: CharacterMotor) -> OwnerCheckpointSnapshot:
	var block := OwnerCheckpointSnapshot.new()
	block.rate = _world.clock.ticks_per_second
	MotorMotionRecord.capture(block, motor.state)
	for ability in motor.abilities:
		ability.capture_checkpoint(block)
	return block


func _motion_bytes(block: OwnerCheckpointSnapshot) -> PackedByteArray:
	_stream.seek(0)
	if not _codec.put_values(block, _stream):
		return PackedByteArray()
	_stream.resize(_stream.get_position())
	return _stream.data_array


@rpc("any_peer", "call_remote", "reliable", 1)
func _command_batch(data: PackedByteArray) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if (
		not multiplayer.is_server()
		or not _owned.has(peer)
		or data.size() > ActorCommand.HEADER_SIZE + 64
	):
		return
	var command := ActorCommand.decode(data, _context._profile)
	if command:
		var motor := _owned[peer].service("movement.motor.step", "server") as CharacterMotor
		(motor.source as MotorCommandQueue).push(command)


func _publish(
	_pose: Transform3D,
	_eye: Transform3D,
	peer: int,
	motor: CharacterMotor,
	queue: MotorCommandQueue
) -> void:
	if queue.consumed < 0:
		return
	var block := _capture(motor)
	block.binding = 1
	block.life = 1
	block.generation = 1
	block.tick = _world.clock.tick
	block.ack = queue.consumed
	block.last_fresh_tick = block.tick
	block.disposition = OwnerCheckpointSnapshot.Disposition.FRESH
	_pose_batch.rpc_id(peer, _codec.encode(block))
	queue.consumed = -1


@rpc("authority", "call_remote", "unreliable_ordered", 1)
func _pose_batch(data: PackedByteArray) -> void:
	if multiplayer.is_server() or not _local:
		return
	var block := _codec.decode(data)
	if (
		block
		and MotorMotionRecord.state(block)
		and block.ack >= _discarded
		and block.ack > _ack
		and block.ack <= _latest
		and (not _pending or block.tick > _pending.tick)
	):
		_pending = block


## Apply a correction before the next live command. Only the final pose reaches
## the visible body. Each intermediate solve uses the private collision world.
func reconcile() -> void:
	if not _pending:
		return
	var block := _pending
	_pending = null
	_ack = block.ack
	var matched: bool = _history.has(_ack) and _history[_ack].get("post") == _motion_bytes(block)
	for seq in _history.keys():
		if seq <= _ack:
			_history.erase(seq)
	if matched:
		return
	var old := _local.body.position
	var post := MotorMotionRecord.state(block).duplicate() as MotorState
	for ability in _replay.motor.abilities:
		ability.apply_checkpoint(block)
	for seq in _history:
		var row := _history[seq]
		var command := ActorCommand.decode(row.command, _context._profile)
		_replay.motor.replay_tick(post, command, 1.0 / block.rate, seq - 1, _local.global_transform)
		row.post = _motion_bytes(_capture(_replay.motor))
	for ability in _local.abilities:
		ability.apply_checkpoint(block)
	_local.state.copy_from(post)
	_local.body.transform = post.transform
	largest_correction = maxf(largest_correction, old.distance_to(post.transform.origin))
	corrections += 1
