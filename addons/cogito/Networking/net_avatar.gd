extends RefCounted
## One incarnation of an Advanced avatar. Only replicas have a pose timeline.

const ContactSet := preload("net_contact_set.gd")
const Config := preload("net_config.gd")
const Registry := preload("net_sim_registry.gd")
const MovementAudio := preload("net_movement_audio.gd")
const WIELD := preload("net_wield.gd")
const INPUT := preload("net_input_source.gd")
const SNAPSHOT := preload("net_snapshot.gd")
const MOVING := CogitoPlayerAdvanced.MovingState
const PREFAB := "res://addons/cogito/PackedScenes/cogito_player_advanced.tscn"

## Controller instance in this peer's level.
var movement_layout: ResolvedProfile
var actor: CogitoPlayerAdvanced
## Extra members are registered by room handle and NS1 capability. Capture reads sealed state at T.
var checkpoint_members: Dictionary[Vector2i, Dictionary] = {}
var contact_set: ContactSet
var set_generation := 1
var feedback := preload("net_feedback.gd").new()
## Unique server number for this spawn.
var view_since := 0
var view_sent := 0
var lifetime: int
## Public meter for nameplates and observer UI.
var health_fraction := 0.0
var attributes := preload("net_attributes.gd").new()
## Stack authority or public presentation for this incarnation.
var wield := WIELD.new()
## Server-issued forced-pose revision used by both wire channels.
var revision := 0
## Snapshot history on clients, including the server's last input acknowledgement.
var timeline: SNAPSHOT
## Receive buffer on a server simulating a remote owner.
var source: INPUT
var prediction: MotorPredictionController
var movement_audio: MovementAudio
var mode_generation := 0
var checkpoint_eligible := false
var _baseline: OwnerCheckpointSnapshot
var _pose_clip := &""


class HeadLook:
	extends SkeletonModifier3D
	var head: Node3D
	var bone: int

	func _ready() -> void:
		bone = get_skeleton().find_bone("DEF-head")

	func _process_modification_with_delta(_delta: float) -> void:
		if bone >= 0:
			var skeleton := get_skeleton()
			var pose := skeleton.get_bone_global_pose(bone)
			pose.basis = pose.basis.rotated(Vector3.LEFT, head.rotation.x)
			skeleton.set_bone_global_pose(bone, pose)


func capture_members(block: OwnerCheckpointSnapshot, tick: int) -> void:
	block.records.clear()
	for key in checkpoint_members:
		var member := checkpoint_members[key]
		block.records[key] = {"life": member.life, "payload": member.capture.call(tick)}
	if wield.stack and wield.profile:
		block.records[WIELD.Phase.KEY] = {"life": lifetime, "payload": wield._phase_record()}


func bind_checkpoint_record(key: Vector2i, incarnation: int, capture: Callable) -> void:
	checkpoint_members[key] = {"life": incarnation, "capture": capture}
	set_generation += 1


func remove_checkpoint_record(key: Vector2i) -> void:
	if checkpoint_members.erase(key):
		set_generation += 1


## Set the role before any camera, HUD, state chart or input handler enters the tree.
func spawn(
	prefab: PackedScene,
	root: Node,
	id: String,
	start: Transform3D,
	local: bool,
	server: bool,
	dedicated := false,
	server_kernel := false,
	registry: Registry = null,
	solid_players := false
) -> void:
	actor = prefab.instantiate()
	actor.movement_layout = movement_layout
	actor.name = "Player_" + id.sha256_text()
	actor.position = start.origin
	actor.get_node("Body").rotation.y = start.basis.get_euler().y
	# The dedicated avatar loses its HUD on tree entry. Read the authored bar size first.
	if actor.player_hud:
		var bar := actor.player_hud.get_node("InventoryInterface/QuickSlots") as CogitoQuickslots
		actor.set_meta(&"quickslot_count", bar.quickslot_containers.size())
		actor.set_meta(&"multiple_quickslot_binds", bar.allow_multiple_quickslot_binds)
	actor.is_local_presentation = local
	actor.network_movement_only = true
	actor.set_meta(&"net_player_id", id)
	var meter := actor.get_node_or_null("LightMeterAttribute")
	if meter is CogitoLightmeter:
		# A rendering owner samples real light for its own HUD, as offline. The meter is
		# presentation only; headless peers keep the server's light-zone value.
		if local and DisplayServer.get_name() != "headless":
			meter.set_meta(&"net_local_meter", true)
		elif meter.has_node("SubViewport"):
			meter.get_node("SubViewport").free()
		if actor.find_children("*", "CogitoVisibilityAttribute", false, false).is_empty():
			var visibility := (
				preload("../Components/Attributes/VisibilityAttribute.tscn").instantiate()
				as CogitoAttribute
			)
			# Internal stand-in: the offline prefab has no visibility meter on its HUD.
			visibility.attribute_visibility = CogitoAttribute.AttributeVisibility.HIDDEN
			actor.add_child(visibility)
			visibility.owner = actor
			actor.set_meta(&"net_fallback_visibility", true)
	if not server:
		# This authority-only area never enters the client tree. Strip it before profile binding.
		actor.get_node("AutoPickUpZone").free()
		for attr: CogitoAttribute in actor.find_children("*", "CogitoAttribute", false, false):
			if attr.has_meta(&"net_local_meter"):
				continue
			attr.network_frozen = true
			attr.set_block_signals(true)
			attr.process_mode = Node.PROCESS_MODE_DISABLED
	if dedicated:
		for player in actor.find_children("*", "AudioStreamPlayer3D", true, false):
			player.free()
	if server and not local:
		source = INPUT.new()
		actor.input_source = source
	if not local:
		var skeleton := actor.get_node("Rig/Skeleton3D") as Skeleton3D
		var look := HeadLook.new()
		look.head = actor.get_node("Body/Neck/Head")
		skeleton.add_child(look)
		var mesh := skeleton.get_node("Mannequin") as MeshInstance3D
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if not dedicated:
			wield.hand = BoneAttachment3D.new()
			wield.hand.name = "WieldHand"
			wield.hand.bone_name = &"DEF-hand.R"
			skeleton.add_child(wield.hand)
	if registry:
		registry.bind_tree(actor)
	var authored_mask := actor.collision_mask
	if actor.has_meta(&"cogito_actor_profile"):
		var rule: Registry.Profile = actor.get_meta(&"cogito_actor_profile")
		if solid_players:
			rule.query_mask |= CogitoPhysics.CollisionMask.PLAYER
		authored_mask = rule.query_mask
		actor.collision_mask = rule.query_mask
		actor.collision_layer = rule.query_layer
	if not server:
		timeline = SNAPSHOT.new()
		actor.get_node("StateChart").process_mode = Node.PROCESS_MODE_DISABLED
		actor.collision_layer = 0
		actor.collision_mask = 0
	var ray := actor.get_node("Body/Neck/Head/Eyes/Camera/InteractionRaycast") as RayCast3D
	if not local:
		ray.enabled = false
		ray.process_mode = Node.PROCESS_MODE_DISABLED
	var template := actor.inventory_data
	root.add_child(actor)
	if not dedicated and (not server or not local):
		movement_audio = MovementAudio.new(actor)
	if local and server_kernel and Config.owner_prediction:
		var profile := actor.authority_movement_profile()
		if profile:
			prediction = MotorPredictionController.new(
				actor, profile, authored_mask, movement_audio
			)
			actor.owner_prediction = prediction
	if server and Config.movement_enabled("COGITO_AUTHORITY_MOVEMENT"):
		var profile := actor.authority_movement_profile()
		if profile:
			actor.authority_movement = preload("net_authority_movement.gd").new(actor, profile)
	if not server:
		for attr: CogitoAttribute in actor.player_attributes.values():
			attr.set_block_signals(false)
			if attr.has_meta(&"net_local_meter"):
				continue
			for child in attr.find_children("*", "", true, false):
				child.process_mode = Node.PROCESS_MODE_DISABLED
	if server and template and template != actor.inventory_data:
		# Private mutable starter resources still match the level's authored key/item definition.
		for i in template.inventory_slots.size():
			var original := template.inventory_slots[i]
			var slot := actor.inventory_data.inventory_slots[i]
			if original and slot and original.inventory_item != slot.inventory_item:
				slot.inventory_item.set_meta(&"cogito_item_definition", original.inventory_item)
	if not server and not local:
		actor.set_physics_process(false)
		actor.input_source = null


## Received on the authority-only spawn or pose endpoint.
func receive(frame: Dictionary, checkpoint: OwnerCheckpointSnapshot = null) -> bool:
	var last := timeline.latest()
	if frame.revision < revision or (prediction and frame.revision < prediction.minimum_revision):
		return false
	if checkpoint and _baseline:
		if checkpoint.generation < _baseline.generation:
			return false
		if checkpoint.set_generation < _baseline.set_generation:
			return false
	var result := timeline.push(frame)
	if result == SNAPSHOT.Acceptance.REJECTED:
		return false
	if checkpoint or revision != frame.revision:
		_baseline = checkpoint
	if result == SNAPSHOT.Acceptance.RESET:
		movement_audio.reset()
		var force_look: bool = (
			last.is_empty() or last.revision != frame.revision or last.sitting != frame.sitting
		)
		if prediction and force_look:
			clear_baseline(not last.is_empty())
			_baseline = checkpoint
		if revision != frame.revision:
			for row: Dictionary in frame.get("action_results", []):
				if row.status == "accepted" and feedback.pending.get(row.id, {}).has("seat"):
					feedback.confirm(row.id)
			feedback.clear("Pose replaced")
		revision = frame.revision
		var snap := not prediction or not prediction.active
		if prediction and prediction.following_authority:
			snap = not last.is_empty() and prediction.fallback_snap(frame.position, last.position)
		if snap:
			apply_pose(frame, 1.0, force_look)
			actor.reset_physics_interpolation()
	elif (
		prediction
		and not last.is_empty()
		and prediction.fallback_snap(frame.position, last.position)
	):
		apply_pose(frame, 1.0, false)
		actor.reset_physics_interpolation()
	if checkpoint:
		wield.restore_phase(checkpoint)
		if prediction:
			prediction.queued = checkpoint
	if not prediction or not prediction.active:
		movement_audio.observe(timeline.latest())
	return true


## Latest validated private post-state, owned by this replica. Treat as read-only.
func latest_owner_baseline() -> OwnerCheckpointSnapshot:
	return _baseline


func clear_baseline(crossing := false) -> void:
	if prediction:
		prediction.reset(crossing)
		wield.cancel_prediction()
	_baseline = null


## Updates visible pose only. The owner keeps its event-frequency look between resets.
func present(delta: float, render_tick: float) -> void:
	if prediction and prediction.active:
		prediction.render(delta)
		return
	var frame := timeline.latest()
	if not actor.is_local_presentation:
		var rate := Engine.physics_ticks_per_second
		frame = timeline.presentation(render_tick, rate)
	if render_tick >= 0 and not actor.is_local_presentation and frame.has("support"):
		var api := actor.player_interaction_component.network_interactions
		var motion: Variant = SNAPSHOT.Support.resolve(api.world, frame.support)
		if motion:
			var visual: Transform3D = api.world.visual_pose(frame.support, render_tick)
			var point: Vector3 = visual * frame.footing
			frame = frame.duplicate()
			frame.position = actor.get_parent_node_3d().to_local(point)
	if not frame.is_empty():
		var weight := 1.0 - exp(-22.0 * delta) if actor.is_local_presentation else 1.0
		if prediction and prediction.following_authority:
			var gap := actor.position.distance_to(frame.position)
			var speed := maxf(actor.walking_speed, frame.velocity.length())
			if gap > 0:
				weight = minf(weight, speed * delta / gap)
		apply_pose(frame, weight, false)
		if prediction and prediction.following_authority:
			prediction.render(delta)


## Publish movement geometry at the server tick and forced-pose boundary.
func observe_hull(world: Node, level: Node3D, frame: Dictionary, reset: bool) -> void:
	if not frame.has("hull_bits"):
		return
	var pose: Transform3D = (
		level.global_transform * Transform3D(frame.get("basis", Basis.IDENTITY), frame.position)
	)
	world.contact_space.actors.observe(
		actor, frame.tick, pose, frame.velocity, frame.hull_bits, reset
	)


## Applies the snapshot to the body, animated rig and first-person eye height.
func apply_pose(frame: Dictionary, weight: float, force_look: bool) -> void:
	var local := actor.is_local_presentation
	actor.position = (
		frame.position if weight >= 1.0 else actor.position.lerp(frame.position, weight)
	)
	actor.velocity = frame.velocity
	actor.current_moving_state = frame.moving
	actor.current_body_posture_state = frame.posture
	actor.is_sitting = frame.sitting
	present_mode(frame.sitting, frame.get("roll_phase", -1.0))
	var api := actor.player_interaction_component.network_interactions
	if api:
		actor.current_seat = api.world.entities.live_object(frame.get("seat", "")) as CogitoSittable
		actor.transform.basis = frame.get("basis", Basis.IDENTITY)
		if actor.current_seat and actor.current_seat.look_marker_node:
			actor.sittable_look_marker = actor.current_seat.look_marker_node.global_position
			actor.sittable_look_angle = actor.current_seat.horizontal_look_angle
	# The owner gets 25 Hz frames; snapping the eye height to each one made crouching
	# visibly step. Arrivals leave it to present(), which follows the latest height.
	if not local or force_look:
		actor.head.position.y = frame.height
	elif weight < 1.0:
		actor.head.position.y = lerpf(actor.head.position.y, frame.height, weight)
	if not local or force_look:
		actor.body.rotation.y = frame.yaw
		actor.head.rotation.x = frame.pitch
		actor.neck.rotation.y = frame.neck
	var tree := actor.get_node("PlayerAnimationTree")
	if actor.is_in_crouching_state():
		tree.crouch_down()
	elif actor.current_moving_state in [MOVING.JUMPING, MOVING.FREE_FALL]:
		tree.go_airborne()
	else:
		tree.standing_up()


## Temporarily give the mannequin to its authored reload clip. A seat or roll
## takes over immediately through present_mode().
func present_reload() -> void:
	if _pose_clip != &"" or wield.profile.kind not in [&"pistol", &"rifle"]:
		return
	var animator := actor.get_node("AnimationPlayer") as AnimationPlayer
	var tree := actor.get_node("PlayerAnimationTree") as AnimationTree
	tree.active = false
	var seconds: float = animator.get_animation(&"Pistol_Reload").length
	if not animator.animation_finished.is_connected(_finish_reload):
		animator.animation_finished.connect(_finish_reload)
	animator.stop(true)
	animator.play(&"Pistol_Reload", -1, seconds / wield.profile.reload_seconds)


func _finish_reload(clip: StringName) -> void:
	if clip == &"Pistol_Reload" and _pose_clip == &"":
		actor.get_node("PlayerAnimationTree").active = true


## The observer selects the clip at the discrete mode boundary on its render timeline.
func present_mode(seated: bool, roll_phase := -1.0) -> void:
	var clip := &"Sitting_Idle" if seated else &""
	if not actor.is_local_presentation and not seated and roll_phase >= 0:
		clip = &"Roll"
	if wield.hand and clip != _pose_clip:
		wield.hand.visible = clip == &""
	if clip == &"Roll":
		var mannequin := actor.get_node("AnimationPlayer") as AnimationPlayer
		if _pose_clip != clip:
			actor.get_node("PlayerAnimationTree").active = false
			mannequin.play(clip, -1.0, 0.0)
		mannequin.seek(clampf(roll_phase, 0, 1) * mannequin.get_animation(clip).length, true)
		_pose_clip = clip
		return
	if _pose_clip == clip:
		return
	_pose_clip = clip
	var tree := actor.get_node("PlayerAnimationTree") as AnimationTree
	var animator := actor.get_node("AnimationPlayer") as AnimationPlayer
	tree.active = clip == &""
	if clip != &"":
		animator.play(clip)
	else:
		animator.stop()


## Release locally held objects and remove the name immediately so reconnect can reuse it.
func despawn() -> void:
	_baseline = null
	if prediction:
		wield.cancel_prediction()
		prediction.close()
		actor.owner_prediction = null
		prediction = null
	if not is_instance_valid(actor):
		return
	actor.player_interaction_component.release_held_actions()
	var carried: Variant = actor.player_interaction_component.carrying.carried_object
	if is_instance_valid(carried):
		if timeline:
			actor.player_interaction_component.network_interactions.get_parent().carry.clear_owner(
				actor.player_interaction_component
			)
		else:
			carried.leave()
	if CogitoSceneManager.get_player() == actor:
		CogitoSceneManager.register_player(null)
	actor.input_source = null
	actor.queue_free()
	if actor.get_parent():
		actor.get_parent().remove_child(actor)
