extends RefCounted
## One collider's tick-addressed trajectory in its parent's coordinates.
## Each segment starts at its predecessor's evaluated pose. Fractional ticks preserve
## the authored duration and allow the renderer to sample between physics ticks.

const Rotation := preload("net_support_rotation.gd")

const HISTORY := 128

var body: PhysicsBody3D
var target_node: Node3D
var world: Node
var ancestor: RefCounted
var parent_frame := Transform3D.IDENTITY
var tracks := {}
var available := true
var collision_shape: CollisionShape3D
var passive := false
var door: CogitoDoor
var key: int
var shown: Transform3D
var _original_shape: Shape3D
var _initial_shape := {}
var _applied_shape := {}
var _original_mode: PhysicsServer3D.BodyMode
var _first_mesh_pose: Transform3D
var _first_mesh_source: Transform3D
var _submitted := false
var _submitted_frame := -1
var _presented_frame := -1
var _curves: Dictionary[int, Rotation] = {}
var _segments: Array[Dictionary] = []
var _meshes: Array[Node] = []
var _sync: bool
var _server: bool
var _resting := false
var _visual_offset := false
var _follow_segment := false


## Resolve the actual contacted hull before falling back to the body trajectory.
static func for_contact(node: Object, shape_index := -1) -> RefCounted:
	var motion: RefCounted
	if shape_index >= 0 and node is CollisionObject3D:
		var owner_id: int = node.shape_find_owner(shape_index)
		var shape: Object = node.shape_owner_get_owner(owner_id)
		if shape and shape.has_meta(&"cogito_motion"):
			motion = shape.get_meta(&"cogito_motion")
	if not motion and is_instance_valid(node) and node.has_meta(&"cogito_motion"):
		motion = node.get_meta(&"cogito_motion")
	return motion if motion and motion.available else null


static func resolve(room: Node, identity: int) -> RefCounted:
	if room.supports.has(identity):
		return room.supports[identity]
	if room.contact_space and room.contact_space.handles.has(identity):
		return room.contact_space.handles[identity].footing
	return null


static func accepts(node: CogitoDoor) -> bool:
	if not (node as Node3D) is AnimatableBody3D or node.door_type == CogitoDoor.DoorType.ANIMATED:
		return false
	var parent := node.get_parent_node_3d() if not node.top_level else null
	while parent:
		if parent is PhysicsBody3D and (not parent is StaticBody3D or parent is AnimatableBody3D):
			return false
		parent = parent.get_parent_node_3d() if not parent.top_level else null
	return true


func _init(node: Node3D, identity: int, local_visuals := false, stationary := false) -> void:
	target_node = node
	body = node as PhysicsBody3D
	door = node as CogitoDoor
	key = identity
	passive = stationary
	_server = node.multiplayer.is_server()
	if body and not passive:
		_original_mode = PhysicsServer3D.body_get_mode(body.get_rid())
		if body is AnimatableBody3D:
			_sync = body.sync_to_physics
			body.sync_to_physics = false
		var mode := (
			PhysicsServer3D.BODY_MODE_KINEMATIC if _server else PhysicsServer3D.BODY_MODE_STATIC
		)
		PhysicsServer3D.body_set_mode(body.get_rid(), mode)
	if not passive and (not _server or local_visuals):
		_meshes = node.find_children("*", "VisualInstance3D", true, false)
	hold()


func hold() -> void:
	shown = target_node.global_transform
	_resting = false
	_curves.clear()
	_segments.clear()
	_segments.append(segment(0, target_node.transform, target_node.transform, 0))


func segment(tick: int, origin: Transform3D, end: Transform3D, duration: float) -> Dictionary:
	return {"tick": tick, "from": origin, "to": end, "duration": duration}


func start(tick: int, target: Vector3, seconds: float) -> void:
	var origin := pose(tick)
	var angles := body.rotation
	var prior := latest()
	if _curves.has(prior.tick):
		angles = _curves[prior.tick].angles_at(tick - prior.tick)
	var end := origin
	if door.door_type == CogitoDoor.DoorType.SLIDING:
		end.origin = target
	else:
		var turn := target * (PI / 180.0)
		end.basis = Basis.from_euler(turn, body.rotation_order).scaled_local(
			origin.basis.get_scale()
		)
	var row := segment(tick, origin, end, seconds * Engine.physics_ticks_per_second)
	if door.door_type == CogitoDoor.DoorType.SLIDING:
		# The idle tween writes its first target before the next Jolt step.
		# Its physical collider holds the start for one tick, for either sync mode.
		row.delay = 1
	else:
		row.angles = angles
		row.degrees = target
		row.step = door.door_speed / Engine.physics_ticks_per_second
		row.axis = int(door.forced_rotation_axis) - 1
		row.sync = _sync
		row.tolerance = door.angle_tolerance
	install(row)


func latest() -> Dictionary:
	return _segments.back()


## A join or save need only reconstruct the retained command window. Long-running
## angular motion gets a fresh initial value at the earliest required tick.
func history(tick: int) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	var first := _segments.size() - 1
	while first > 0 and _segments[first].tick > tick - HISTORY:
		first -= 1
	for index in range(first, _segments.size()):
		var row := _segments[index]
		if index == first and _curves.has(row.tick) and row.tick < tick - HISTORY:
			var at := tick - HISTORY
			var curve := _curves[row.tick]
			var start_pose := pose(at)
			row = row.duplicate()
			row.angles = curve.angles_at(at - row.tick)
			row.tick = at
			row.from = start_pose
			if curve.settled(at - _segments[index].tick):
				row = segment(at, start_pose, start_pose, 0)
		rows.append(row)
	return rows


func bind_shape(properties: Array) -> void:
	collision_shape = target_node as CollisionShape3D
	if not collision_shape:
		return
	if not _original_shape:
		_original_shape = collision_shape.shape
		collision_shape.shape = _original_shape.duplicate()
	for property: String in properties:
		_initial_shape[property] = collision_shape.get_indexed(NodePath(property))


func shape_at(tick: float) -> Dictionary:
	var row := _row_at(tick)
	if row.has("profile") and tracks.has(row.profile):
		var values := _initial_shape.duplicate()
		values.merge(tracks[row.profile].shape_at(row, tick), true)
		return values
	return row.get("shape", _initial_shape)


func transition(tick: int, end: Transform3D, ticks: float, easing := 1.0) -> void:
	var row := segment(tick, pose(tick), end, ticks)
	row.easing = easing
	if collision_shape:
		row.shape = shape_at(tick)
	install(row)


## An authored procedural mover calls this at a server physics boundary.
func move_to(end: Transform3D, seconds: float, easing := 1.0) -> void:
	if world and world.multiplayer.is_server():
		transition(world.support_tick, end, seconds * Engine.physics_ticks_per_second, easing)
		world.scripted.publish(self)


func velocity(tick: int, local_point := Vector3.ZERO) -> Vector3:
	return displacement(tick, local_point) * Engine.physics_ticks_per_second


func install(row: Dictionary) -> void:
	if row.has("profile") and not tracks.has(row.profile):
		if available:
			push_warning(
				"Unknown scripted collision profile on %s: %s" % [target_node, row.profile]
			)
		available = false
		return
	available = true
	if latest() == row:
		return
	if not row.has("revision"):
		row = row.duplicate()
		row.revision = int(latest().get("revision", 0)) + 1
		row.parent = ancestor.key if ancestor else 0
	_resting = false
	while not _segments.is_empty() and latest().tick >= row.tick:
		_curves.erase(latest().tick)
		_segments.pop_back()
	if row.has("degrees"):
		_curves[row.tick] = Rotation.new(row)
	_segments.append(row)
	# Keep the predecessor of the oldest replayable tick, including long idle gaps.
	while _segments.size() > 2 and _segments[1].tick < row.tick - HISTORY:
		_curves.erase(_segments[0].tick)
		_segments.pop_front()


func _row_at(tick: float) -> Dictionary:
	var index := _segments.size() - 1
	while index > 0 and _segments[index].tick > tick:
		index -= 1
	return _segments[index]


## Local pose at a room tick. world_pose composes the entire scripted ancestry.
func pose(tick: float) -> Transform3D:
	var row := _row_at(tick)
	var elapsed: float = tick - row.tick - row.get("delay", 0)
	var start_pose: Transform3D = row.from
	if row.has("profile"):
		return tracks[row.profile].sample(row, tick)
	if elapsed < 0:
		return start_pose
	if _curves.has(row.tick):
		var angles := _curves[row.tick].angles_at(elapsed)
		start_pose.basis = Basis.from_euler(angles, body.rotation_order).scaled_local(
			start_pose.basis.get_scale()
		)
		return start_pose
	if elapsed >= row.duration:
		return row.to
	var weight: float = elapsed / row.duration
	var end: Transform3D = row.to
	if row.has("easing"):
		return start_pose.interpolate_with(end, ease(weight, row.easing))
	start_pose.origin = start_pose.origin.lerp(end.origin, weight)
	return start_pose


func world_pose(tick: float) -> Transform3D:
	if ancestor:
		return ancestor.world_pose(tick) * parent_frame * pose(tick)
	var parent := target_node.get_parent_node_3d()
	return (
		parent.global_transform * pose(tick) if parent and not target_node.top_level else pose(tick)
	)


func displacement(tick: int, local_point: Vector3) -> Vector3:
	return world_pose(tick) * local_point - world_pose(tick - 1) * local_point


func _settled(tick: float) -> bool:
	var row := latest()
	if row.has("profile") and tracks[row.profile].loop:
		return false
	var age: float = tick - row.tick
	return (
		_curves[row.tick].settled(age)
		if _curves.has(row.tick)
		else age > row.duration + row.get("delay", 0)
	)


func drive(tick: int) -> void:
	if not available:
		return
	if collision_shape:
		var values := shape_at(tick)
		if values != _applied_shape:
			for property: String in values:
				collision_shape.set_indexed(NodePath(property), values[property])
			_applied_shape = values
	var settled := _settled(tick)
	if _resting and settled and not ancestor and target_node.transform == pose(tick):
		return
	_resting = settled
	var evaluated := pose(tick)
	if not body or target_node != body:
		target_node.transform = evaluated
		target_node.force_update_transform()
		return
	var rid := body.get_rid()
	var snap := false
	if _server:
		var physical: Transform3D = PhysicsServer3D.body_get_state(
			rid, PhysicsServer3D.BODY_STATE_TRANSFORM
		)
		snap = not physical.orthonormalized().is_equal_approx(world_pose(tick).orthonormalized())
		if snap:
			PhysicsServer3D.body_set_mode(rid, PhysicsServer3D.BODY_MODE_STATIC)
	if evaluated != body.transform:
		body.transform = evaluated
		body.force_update_transform()
	if _server:
		if snap:
			PhysicsServer3D.body_set_state(
				rid, PhysicsServer3D.BODY_STATE_TRANSFORM, body.global_transform
			)
			PhysicsServer3D.body_set_mode(rid, PhysicsServer3D.BODY_MODE_KINEMATIC)
		# Jolt integrates this target after the actor solve. The next solve therefore
		# sees the correct pose and normal kinematic contact velocity on rigid props.
		PhysicsServer3D.body_set_state(
			rid, PhysicsServer3D.BODY_STATE_TRANSFORM, world_pose(tick + 1)
		)


## A live segment may arrive several predicted ticks into its travel. Advance translation
## from the last displayed pose, with 15% headroom to recover the delay. Baselines snap.
func follow_segment(live: bool) -> void:
	_follow_segment = live and latest().duration > 0 and not latest().has("profile")


func present(visual: Transform3D, delta: float) -> void:
	_presented_frame = Engine.get_process_frames()
	if (
		_resting
		and not _visual_offset
		and shown == visual
		and visual == target_node.global_transform
	):
		return
	if _follow_segment and not ancestor:
		var row := latest()
		var origin: Transform3D = row.from
		var end: Transform3D = row.to
		var travel := end.origin - origin.origin
		var parent := target_node.get_parent_node_3d()
		if parent and not target_node.top_level:
			travel = parent.global_basis * travel
		var speed := travel.length() * Engine.physics_ticks_per_second / maxf(1.0, row.duration)
		visual.origin = shown.origin.move_toward(visual.origin, 1.15 * speed * delta)
	shown = visual
	var offset := visual * target_node.global_transform.affine_inverse()
	_visual_offset = not offset.is_equal_approx(Transform3D.IDENTITY)
	for mesh: VisualInstance3D in _meshes:
		mesh.force_update_transform()
		var submitted := offset * mesh.global_transform
		RenderingServer.instance_set_transform(mesh.get_instance(), submitted)
		if mesh == _meshes[0]:
			_first_mesh_pose = submitted
			_first_mesh_source = mesh.global_transform
			_submitted = true
			_submitted_frame = Engine.get_process_frames()


## Transform of an authored child in the submitted platform mesh's frame.
func displayed_attachment(marker: Node3D) -> Transform3D:
	if not _submitted:
		return marker.global_transform
	var mesh: VisualInstance3D = _meshes[0]
	return _first_mesh_pose * (mesh.global_transform.affine_inverse() * marker.global_transform)


## [frame, world correction] from node frames to the mesh pose last submitted, or null.
## A node move since submission made Godot resubmit the node pose, so it voids the pair.
## Without meshes the shown pose is the only presentation, so it stands in for them.
func display_offset() -> Variant:
	if _meshes.is_empty():
		if _presented_frame < 0 or not target_node.is_inside_tree():
			return null
		return [_presented_frame, shown * target_node.global_transform.affine_inverse()]
	if not _submitted or not is_instance_valid(_meshes[0]) or not _meshes[0].is_inside_tree():
		return null
	var source: Transform3D = (_meshes[0] as VisualInstance3D).global_transform
	if not source.is_equal_approx(_first_mesh_source):
		return null
	return [_submitted_frame, _first_mesh_pose * source.affine_inverse()]


func close() -> void:
	_submitted = false
	for mesh: VisualInstance3D in _meshes:
		if is_instance_valid(mesh) and mesh.is_inside_tree():
			RenderingServer.instance_set_transform(mesh.get_instance(), mesh.global_transform)
	if collision_shape and _original_shape:
		for property: String in _initial_shape:
			collision_shape.set_indexed(NodePath(property), _initial_shape[property])
		collision_shape.shape = _original_shape
	if body and body == target_node and not passive:
		PhysicsServer3D.body_set_mode(body.get_rid(), _original_mode)
		if body is AnimatableBody3D:
			body.sync_to_physics = _sync
