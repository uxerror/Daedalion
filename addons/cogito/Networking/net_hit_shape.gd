extends RefCounted
## One declared shape slot for one bound physics body. Frames refer to frozen shape resources.

const SeatMotion := preload("net_seat_motion.gd")

var body: PhysicsBody3D
var shape_node: Node
var owner_id: int
var slot: int
var layer: int
var label: String
var born: int
var removed := -1
var cached: Sample
var _plain_scenery := false
var _source: Shape3D
var _frozen: Shape3D


class Sample:
	var shape: Shape3D
	var pose: Transform3D
	var parent_pose := Transform3D.IDENTITY
	var parent: int
	var stance: Variant
	var life: int
	var revision: int
	var segment: int
	var shape_segment: int
	var carrier: int
	var enabled: bool

	func at(next: Sample, fraction: float) -> Transform3D:
		if (
			not next
			or fraction <= 0.0
			or shape != next.shape
			or life != next.life
			or revision != next.revision
			or parent != next.parent
			or segment != next.segment
			or shape_segment != next.shape_segment
		):
			return parent_pose * pose
		return (
			parent_pose.interpolate_with(next.parent_pose, fraction)
			* pose.interpolate_with(next.pose, fraction)
		)


func _invalidate() -> void:
	_frozen = null


func watch_scenery() -> void:
	# Adding/removing metadata changes the Godot property list. A marked body
	# always takes the full capture path, including subsequent value-only edits.
	if not is_instance_valid(shape_node):
		return
	body.property_list_changed.connect(_scenery_changed, CONNECT_ONE_SHOT)
	if shape_node != body:
		shape_node.property_list_changed.connect(_scenery_changed, CONNECT_ONE_SHOT)
	_plain_scenery = (
		not body.has_meta(&"net_hit_revision")
		and not body.has_meta(&"net_carrier")
		and not body.has_meta(&"cogito_motion")
		and not shape_node.has_meta(&"cogito_motion")
	)


func _scenery_changed() -> void:
	_plain_scenery = false


## Static level geometry can be moved, disabled, resized or replaced by game scripts.
## Compare the actual shape owner, including changes made through CollisionObject3D.
func scenery_unchanged() -> bool:
	return (
		cached
		and _plain_scenery
		and _frozen
		and is_instance_valid(shape_node)
		and not body.is_queued_for_deletion()
		and body.get_shape_owners().has(owner_id)
		and slot < body.shape_owner_get_shape_count(owner_id)
		and body.shape_owner_get_shape(owner_id, slot) == _source
		and body.is_shape_owner_disabled(owner_id) != cached.enabled
		and body.global_transform * body.shape_owner_get_transform(owner_id) == cached.pose
		and not body.owner is CogitoNPC
		and cached.stance == null
	)


func capture(avatar: Variant) -> Sample:
	if (
		not is_instance_valid(shape_node)
		or not is_instance_valid(body)
		or not body.is_inside_tree()
		or not body.get_shape_owners().has(owner_id)
	):
		return null
	if body.is_queued_for_deletion() or slot >= body.shape_owner_get_shape_count(owner_id):
		return null
	var source := body.shape_owner_get_shape(owner_id, slot)
	if source != _source:
		if _source and _source.changed.is_connected(_invalidate):
			_source.changed.disconnect(_invalidate)
		_source = source
		_frozen = null
		if source:
			source.changed.connect(_invalidate)
	if not source:
		return null
	if not _frozen:
		_frozen = source.duplicate()
	var row := Sample.new()
	row.shape = _frozen
	row.parent = body.get_parent().get_instance_id()
	row.enabled = not body.is_shape_owner_disabled(owner_id)
	row.pose = body.global_transform * body.shape_owner_get_transform(owner_id)
	row.carrier = body.get_meta(&"net_carrier", 0)
	row.revision = body.get_meta(&"net_hit_revision", 0)
	var motion: Variant = (
		body.get_meta(&"cogito_motion") if body.has_meta(&"cogito_motion") else null
	)
	if motion:
		row.segment = motion.latest().tick
	if shape_node.has_meta(&"cogito_motion"):
		var track: Variant = shape_node.get_meta(&"cogito_motion")
		row.shape_segment = track.latest().tick
	if avatar:
		row.stance = avatar.actor.current_body_posture_state
		row.enabled = row.enabled and not avatar.actor.is_dead
		row.life = avatar.lifetime
		row.revision = avatar.revision
		var seat: CogitoSittable = avatar.actor.current_seat
		if seat:
			row.parent = seat.get_instance_id()
			row.parent_pose = SeatMotion.target(seat).global_transform
			row.pose = row.parent_pose.affine_inverse() * row.pose
	var npc := body as CogitoNPC if body is CogitoNPC else body.owner as CogitoNPC
	if npc and npc.network_state:
		row.stance = npc.network_state.upper
		row.enabled = row.enabled and not npc.network_state.dead
	return row


func receiver(row: Sample, avatar: Variant, root: Node) -> Node:
	if (
		removed >= 0
		or not is_instance_valid(body)
		or not root.is_ancestor_of(body)
		or body.is_queued_for_deletion()
	):
		return null
	if CogitoLevel.root_of(body) != root:
		return null
	if body is CogitoPlayer and (not avatar or avatar.lifetime != row.life or body.is_dead):
		return null
	var npc := body as CogitoNPC if body is CogitoNPC else body.owner as CogitoNPC
	if npc and npc.network_state and npc.network_state.dead:
		return null
	return body
