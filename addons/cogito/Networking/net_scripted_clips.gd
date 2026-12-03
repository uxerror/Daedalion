extends RefCounted
## Bake only transforms that influence collision. Remaining tracks keep their original player.

const Support := preload("net_support_motion.gd")
const PROPERTIES := [&"transform", &"position", &"rotation", &"rotation_degrees", &"scale"]

const SHAPE_PROPERTIES := ["disabled", "shape:size", "shape:radius", "shape:height"]

var profiles := {}
var _player: AnimationPlayer
var _libraries := {}
var _clips := {}
var _room: RefCounted
var _playing: StringName
var _speed := 0.0
var _phase := 0.0
var _last_tick := 0


class Track:
	var samples: Array[Transform3D] = []
	var shapes := {}
	var length: float
	var rate: int
	var loop: Animation.LoopMode
	var digest: String

	func phase(row: Dictionary, tick: float) -> float:
		var cursor: float = row.phase + (tick - row.tick) * row.speed * row.direction / rate
		if loop == Animation.LOOP_PINGPONG:
			return pingpong(cursor, length)
		return (
			fposmod(cursor, length) if loop == Animation.LOOP_LINEAR else clampf(cursor, 0, length)
		)

	func at(time: float) -> Transform3D:
		var index := mini(floori(time * rate), samples.size() - 2)
		var t := float(index) / rate
		var span := minf(1.0 / rate, length - t)
		return samples[index].interpolate_with(samples[index + 1], (time - t) / span)

	func shape_at(row: Dictionary, tick: float) -> Dictionary:
		var time := phase(row, tick)
		var frame := time * rate
		var values := {}
		for property: String in shapes:
			var frames: Array = shapes[property]
			var index := mini(floori(frame), frames.size() - 1)
			if time >= length:
				index = frames.size() - 1
			var value: Variant = frames[index]
			if value is not bool and index + 1 < frames.size():
				value = lerp(value, frames[index + 1], fmod(frame, 1.0))
			values[property] = value
		return values

	func sample(row: Dictionary, tick: float) -> Transform3D:
		var transform := at(phase(row, tick))
		if row.has("offset"):
			var weight := clampf((tick - row.tick) / maxf(row.duration, 1.0), 0, 1)
			var offset: Transform3D = row.offset
			transform = offset.interpolate_with(Transform3D.IDENTITY, weight) * transform
		return transform


func bake(player: AnimationPlayer, targets: Dictionary) -> void:
	_player = player
	var root := player.get_node(player.root_node)
	var assigned := player.assigned_animation
	var running := player.is_playing()
	var at := player.current_animation_position if running else 0.0
	var speed := player.get_playing_speed()
	for library_name in player.get_animation_library_list():
		var original := player.get_animation_library(library_name)
		var private_lib := AnimationLibrary.new()
		var touched := false
		for clip in original.get_animation_list():
			var animation := original.get_animation(clip)
			var copy := animation
			var groups := {}
			for index in range(animation.get_track_count() - 1, -1, -1):
				var path := animation.track_get_path(index)
				var node := root.get_node_or_null(NodePath(path.get_concatenated_names()))
				if targets.has(node) and _transform_track(animation, index, node):
					groups.get_or_add(node, []).push_front(index)
					if copy == animation:
						copy = animation.duplicate()
					copy.remove_track(index)
					touched = true
			var name_in_player := (
				String(clip) if not library_name else "%s/%s" % [library_name, clip]
			)
			for node: Node3D in groups:
				var track := _bake_track(animation, groups[node], node)
				profiles.get_or_add(node, {})[track.digest] = track
				_clips.get_or_add(name_in_player, {})[node] = track
			private_lib.add_animation(clip, copy)
		if touched:
			_libraries[library_name] = original
			player.remove_animation_library(library_name)
			player.add_animation_library(library_name, private_lib)
	if running and not _libraries.is_empty() and player.has_animation(assigned):
		player.play(assigned, -1, speed / player.speed_scale if player.speed_scale else 1.0)
		player.seek(at, true, true)


func _transform_track(animation: Animation, index: int, node: Node) -> bool:
	if not animation.track_is_enabled(index) or animation.track_get_key_count(index) == 0:
		return false
	var kind := animation.track_get_type(index)
	if kind == Animation.TYPE_VALUE:
		var property := String(animation.track_get_path(index).get_concatenated_subnames())
		return property in PROPERTIES or (node is CollisionShape3D and property in SHAPE_PROPERTIES)
	return kind in [Animation.TYPE_POSITION_3D, Animation.TYPE_ROTATION_3D, Animation.TYPE_SCALE_3D]


func _bake_track(animation: Animation, indices: Array, node: Node3D) -> Track:
	var track := Track.new()
	track.rate = Engine.physics_ticks_per_second
	track.length = animation.length
	track.loop = animation.loop_mode
	var scratch := Node3D.new()
	scratch.rotation_order = node.rotation_order
	for frame in ceili(track.length * track.rate) + 1:
		var time := minf(float(frame) / track.rate, track.length)
		scratch.transform = node.transform
		for index: int in indices:
			match animation.track_get_type(index):
				Animation.TYPE_POSITION_3D:
					scratch.position = animation.position_track_interpolate(index, time)
				Animation.TYPE_ROTATION_3D:
					scratch.quaternion = animation.rotation_track_interpolate(index, time)
				Animation.TYPE_SCALE_3D:
					scratch.scale = animation.scale_track_interpolate(index, time)
				Animation.TYPE_VALUE:
					var property := animation.track_get_path(index).get_concatenated_subnames()
					var value: Variant = animation.value_track_interpolate(index, time)
					if property in SHAPE_PROPERTIES:
						track.shapes.get_or_add(String(property), []).append(value)
					else:
						scratch.set(property, value)
		track.samples.append(scratch.transform)
	scratch.free()
	var hash_context := HashingContext.new()
	hash_context.start(HashingContext.HASH_SHA256)
	hash_context.update(
		var_to_bytes([track.samples, track.shapes, track.rate, track.length, track.loop])
	)
	track.digest = hash_context.finish().hex_encode()
	return track


func bind(room: RefCounted) -> void:
	_room = room
	for node: Node3D in profiles:
		if node.has_meta(&"cogito_motion"):
			var motion: Support = node.get_meta(&"cogito_motion")
			motion.tracks.merge(profiles[node])
			for track: Track in profiles[node].values():
				if not track.shapes.is_empty():
					motion.bind_shape(track.shapes.keys())


func observe(tick: int) -> void:
	if not is_instance_valid(_player):
		return
	var clip := StringName(_player.current_animation)
	var speed := _player.get_playing_speed()
	var phase := _player.current_animation_position if clip else 0.0
	var advanced := (tick - _last_tick) * _speed / Engine.physics_ticks_per_second
	var seeking := absf(phase - _phase - advanced) > maxf(0.05, absf(advanced) * 2)
	if clip != _playing or speed != _speed or seeking:
		for node in profiles:
			if not is_instance_valid(node) or not node.has_meta(&"cogito_motion"):
				continue
			var motion: Support = node.get_meta(&"cogito_motion")
			if not motion:
				continue
			var track: Track = _clips.get(clip, {}).get(node)
			if track:
				var start_phase := phase
				var prior := motion.latest()
				if prior.get("profile") == track.digest and not seeking:
					start_phase = track.phase(prior, tick)
				var remaining := start_phase if speed < 0 else track.length - start_phase
				var duration := remaining * track.rate / maxf(absf(speed), 0.00001)
				var origin := motion.pose(tick)
				var sample := track.at(start_phase)
				var row := motion.segment(tick, origin, sample, duration)
				if not origin.is_equal_approx(sample):
					row.offset = origin * sample.affine_inverse()
				row.merge(
					{
						"profile": track.digest,
						"clip": clip,
						"phase": start_phase,
						"direction": -1 if speed < 0 else 1,
						"speed": absf(speed)
					}
				)
				motion.install(row)
				_room.publish(motion)
			elif motion.latest().has("profile"):
				var last_pose := motion.pose(tick)
				if not clip and _speed != 0 and not _player.assigned_animation.is_empty():
					var old := motion.latest()
					var ended: Track = motion.tracks[old.profile]
					if absf(_phase - (ended.length if _speed > 0 else 0.0)) <= absf(advanced) * 2:
						last_pose = ended.at(ended.length if _speed > 0 else 0.0)
				motion.transition(tick, last_pose, 0)
				_room.publish(motion)
	_playing = clip
	_speed = speed
	_phase = phase
	_last_tick = tick


## Restore the authoring player's noncollision tracks at the rebased server phase.
func restore_playback(tick: int) -> void:
	for node in profiles:
		if not is_instance_valid(node) or not node.has_meta(&"cogito_motion"):
			continue
		var motion: Support = node.get_meta(&"cogito_motion")
		var row := motion.latest()
		var track: Track = profiles[node].get(row.get("profile", ""))
		if track:
			_playing = row.clip
			_phase = track.phase(row, tick)
			_speed = row.speed * row.direction
			_last_tick = tick
			_player.stop(true)
			var playback_speed := _speed / _player.speed_scale if _player.speed_scale else 0.0
			_player.play(_playing, -1, playback_speed, _speed < 0)
			_player.seek(_phase, true, true)
			return


func close() -> void:
	if is_instance_valid(_player):
		for library_name: StringName in _libraries:
			_player.remove_animation_library(library_name)
			_player.add_animation_library(library_name, _libraries[library_name])
	_room = null
