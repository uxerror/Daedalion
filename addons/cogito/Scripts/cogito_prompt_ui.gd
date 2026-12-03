extends Control

## Some margin to keep the marker away from the screen's corners.
const MARGIN = 8

@export var use_spatial_prompt: bool = false

@onready var camera := get_viewport().get_camera_3d()
@onready var parent := get_parent()


func _ready() -> void:
	# Follow the rendered frame: networked bodies, platforms and sliding doors submit their
	# mesh poses in _process, ahead of this node. A physics-tick position, or the collider
	# itself, trails what the player sees.
	process_priority = 1000
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


func _process(_delta: float) -> void:
	if !use_spatial_prompt:
		return

	var interactable = parent.player.player_interaction_component.targeting.interactable

	if interactable == null:
		visible = false
		return
	else:
		visible = true

	if not "prompt_pos_mode" in interactable:
		return

	if not camera or not camera.current:
		camera = get_viewport().get_camera_3d()
		if not camera:
			visible = false
			return

	var parent_position: Vector3
	match interactable.prompt_pos_mode:
		0:  # Matching PromptPositionMode.ORIGIN
			parent_position = interactable.global_transform.origin
		1:  # Matching PromptPositionMode.MARKER
			parent_position = interactable.prompt_marker.global_transform.origin
		2:  # Matching PromptPositionMode.AABB
			parent_position = _get_interactable_center(interactable)

	position = _convert_3d_pos_to_2d_pos(_display_offset(interactable) * parent_position)


## Correction from node frames to the pose drawn this frame. Collision nodes of replicated
## bodies, supports and sliding doors keep their simulated pose while meshes are presented
## through the RenderingServer; the newest valid submission along the ancestry wins.
func _display_offset(node: Node) -> Transform3D:
	var api: Node = parent.player.player_interaction_component.network_interactions
	var world: Node = api.world if api and is_instance_valid(api.world) else null
	var best: Variant = null
	while node is Node3D:
		var candidates: Array = []
		if node is CogitoDoor and node.solo_slide:
			candidates.append(node.solo_slide.display_offset())
		if node.has_meta(&"cogito_motion"):
			candidates.append(node.get_meta(&"cogito_motion").display_offset())
		if world:
			var id: String = world.entities.id_for(node)
			if id:
				candidates.append(world.get_parent().bodies.display_offset(id))
		for candidate: Variant in candidates:
			if candidate and (not best or candidate[0] > best[0]):
				best = candidate
		if best:
			return best[1]
		node = node.get_parent()
	return Transform3D.IDENTITY


func _convert_3d_pos_to_2d_pos(parent_position: Vector3) -> Vector2:
	var camera_transform := camera.global_transform
	var camera_position := camera_transform.origin

	# We would use "camera.is_position_behind(parent_position)", except
	# that it also accounts for the near clip plane, which we don't want.
	var is_behind := camera_transform.basis.z.dot(parent_position - camera_position) > 0

	var unprojected_position := camera.unproject_position(parent_position)
	# `get_size_override()` will return a valid size only if the stretch mode is `2d`.
	# Otherwise, the viewport size is used directly.
	var viewport := get_viewport()
	var viewport_base_size := Vector2i(viewport.get_visible_rect().size)
	if viewport is Window and viewport.content_scale_size > Vector2i.ZERO:
		viewport_base_size = viewport.content_scale_size

	# We need to handle the axes differently.
	# For the screen's X axis, the projected position is useful to us,
	# but we need to force it to the side if it's also behind.
	if is_behind:
		if unprojected_position.x < viewport_base_size.x / 2.0:
			unprojected_position.x = viewport_base_size.x - MARGIN
		else:
			unprojected_position.x = MARGIN

	# For the screen's Y axis, the projected position is NOT useful to us
	# because we don't want to indicate to the user that they need to look
	# up or down to see something behind them. Instead, here we approximate
	# the correct position using difference of the X axis Euler angles
	# (up/down rotation) and the ratio of that with the camera's FOV.
	# This will be slightly off from the theoretical "ideal" position.
	if (
		is_behind
		or unprojected_position.x < MARGIN
		or unprojected_position.x > viewport_base_size.x - MARGIN
	):
		var look := camera_transform.looking_at(parent_position, Vector3.UP)
		var diff := angle_difference(look.basis.get_euler().x, camera_transform.basis.get_euler().x)
		unprojected_position.y = viewport_base_size.y * (0.5 + (diff / deg_to_rad(camera.fov)))

	var _2d_pos = Vector2(
		clamp(unprojected_position.x, MARGIN, viewport_base_size.x - MARGIN),
		clamp(unprojected_position.y, MARGIN, viewport_base_size.y - MARGIN)
	)
	return _2d_pos


func _get_interactable_center(node: Node) -> Vector3:
	var aabb: AABB = _get_node_aabb(node)
	if aabb != AABB():
		return aabb.get_center()
	else:
		# Fallback: usa a origem se não houver geometria visual
		return node.global_transform.origin


func _get_node_aabb(node: Node) -> AABB:
	if node is VisualInstance3D:
		var local_aabb: AABB = node.get_aabb()
		if local_aabb.size != Vector3.ZERO:
			var transform: Transform3D = node.global_transform
			var global_aabb: AABB = transform * local_aabb
			return global_aabb

	if node is Node3D:
		var combined_aabb := AABB()
		for child in node.get_children():
			var child_aabb = _get_node_aabb(child)
			if child_aabb != AABB():
				if combined_aabb == AABB():
					combined_aabb = child_aabb
				else:
					combined_aabb = combined_aabb.merge(child_aabb)
		return combined_aabb

	return AABB()
