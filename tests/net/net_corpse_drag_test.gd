extends "memory_session_suite.gd"
## The owner drags a corpse by one bone while walking: the movement checkpoint must stay
## predicted and the replica must move without frame-to-frame jumps.

const Arena := preload("process_arena.tscn")
const Config := preload("res://addons/cogito/Networking/net_config.gd")
const Suite := preload("prediction_session_suite.gd")

var _server: Facade
var _client: Facade
var _level_root: Node3D
var _previous: Node
var _switch: bool


func before_test() -> void:
	_previous = get_tree().current_scene
	_switch = Config.owner_prediction
	Config.owner_prediction = true
	var previous_env := OS.get_environment("COGITO_AUTHORITY_MOVEMENT")
	OS.set_environment("COGITO_AUTHORITY_MOVEMENT", "1")
	_level_root = Arena.instantiate()
	get_tree().root.add_child(_level_root)
	get_tree().current_scene = _level_root
	_server = _branch(1)
	_server.start_server({"save_dir": create_temp_dir("drag-%d" % Time.get_ticks_usec())})
	_server.player_world.bind_level(_level_root, Transform3D.IDENTITY, "arena")
	_client = _observer(2)
	OS.set_environment("COGITO_AUTHORITY_MOVEMENT", previous_env)
	await _ticks(6)


func after_test() -> void:
	super.after_test()
	Config.owner_prediction = _switch
	get_tree().current_scene = _previous
	_level_root.free()


func _shown(corpse: NetNpcCorpse) -> Array[Vector3]:
	var points: Array[Vector3] = []
	for part in corpse.bones:
		var joint := corpse.skeleton.get_bone_global_pose(corpse.skeleton.find_bone(part.bone_name))
		points.append((corpse.skeleton.global_transform * joint * part.body_offset).origin)
	return points


func test_owner_drag_walks_smoothly(
	bone_name: String, _test_parameters := [["DEF-hips"], ["DEF-neck"]]
) -> void:
	var players := _server.player_world
	var carrier: CogitoPlayerAdvanced = players.avatar_for(_client.local_player_id()).actor
	var avatar: Variant = _client.player_world.avatar_for(_client.local_player_id())
	var guard: CogitoNPC = _level_root.get_node("Guard")
	guard.damage_received.emit(100.0, carrier, Vector3.FORWARD, guard.position)
	await _ticks(12)
	var corpse := players.world.entities.live_object("runtime:1") as NetNpcCorpse
	var grip: CogitoCarryableComponent
	for component in corpse.find_children("*", "CogitoCarryableComponent", true, false):
		if component.get_parent().bone_name == bone_name:
			grip = component
	var index := corpse.bones.find(grip.get_parent())
	var root := corpse.frame_root()
	var bytes := NetNpcCorpse.Codec.encode(corpse.bones, root)
	var aim := carrier.get_aim_transform()
	root.origin += aim.origin - aim.basis.z - corpse.bones[index].global_position
	corpse.restore_frame(root, bytes)
	await _ticks(20)
	var room := _client.player_world
	var replica := room.world.entities.live_object("runtime:1") as NetNpcCorpse
	var driver := Suite.Driver.new()
	avatar.actor.input_source = driver
	var suspended := []
	avatar.prediction.measure_replay = true
	avatar.prediction.measurement_event.connect(
		func(kind: String, why: String, _seq: int, _id: int) -> void:
			if kind == "suspend":
				suspended.append(why)
	)
	var pic: PlayerInteractionComponent = avatar.actor.player_interaction_component
	var handle := replica.bones[index]
	pic.targeting.interactable = handle
	pic.start_interaction(handle.get_node(NodePath(grip.name)).input_map_action)
	var frames: Array[Array] = []
	var dragged := 0
	for frame in 200:
		driver.walking = frame > 30 and frame < 150
		driver.turn = 0.02 if frame > 90 and frame < 180 else 0.0
		await _ticks(1)
		room._process(1.0 / 60)
		dragged += int(replica.corrected_bone == index)
		frames.append(_shown(replica))
	var jump := 0.0
	for k in range(2, frames.size()):
		for i in replica.bones.size():
			var step: Vector3 = frames[k][i] - 2 * frames[k - 1][i] + frames[k - 2][i]
			jump = maxf(jump, step.length())
	print("DRAG ", bone_name, " owner frames=", dragged, " max 2nd difference m=", jump)
	assert_array(suspended).is_empty()
	assert_int(dragged).is_equal(frames.size())
	# Before: the replica alternated between the lone predicted bone and the delayed
	# authority pose, up to 1.2 m between consecutive frames.
	assert_float(jump).is_less(0.1)
	assert_str(players.world.holders.get("runtime:1", "")).is_equal(_client.local_player_id())
