extends RefCounted
## Visual equipment for one avatar, attached to the owner's camera or the observer's hand.

const HandMaterials := preload("net_wield_materials.gd")
const ANIMATION := preload("net_animation.gd")
const PROFILE := preload("net_wield_profile.gd")
const GRIP := preload("../Wieldables/third_person_grip.gd")

var model: Node3D
var animation: AnimationPlayer
var light: SpotLight3D
var muzzle: Node3D
var camera: Camera3D
var _normal_fov := 75.0
var _equip_clip: StringName


## Release the view and its aim override during a switch or despawn.
func clear() -> void:
	if is_instance_valid(camera):
		camera.fov = _normal_fov
	camera = null
	if is_instance_valid(light):
		light.hide()
		light.queue_free()
	if is_instance_valid(model):
		model.hide()
		model.queue_free()
	model = null
	animation = null
	light = null
	muzzle = null


func equip(
	actor: CogitoPlayerAdvanced,
	item: WieldableItemPD,
	profile: PROFILE,
	hand: BoneAttachment3D = null
) -> void:
	var authored := item.wieldable_scene.instantiate() as CogitoWieldable
	if actor.is_local_presentation:
		var mesh := authored.wieldable_mesh
		model = authored
		_strip_scripts(model)
		var players := model.find_children("*", "AnimationPlayer", true, false)
		if not players.is_empty():
			animation = players[0]
			ANIMATION.new().bind(animation)
		actor.player_interaction_component.wieldable_container.add_child(model)
		if mesh:
			mesh.show()
		camera = actor.camera
		if camera:
			_normal_fov = camera.fov
		_equip_clip = profile.equip_clip
		play(_equip_clip)
		light = model.get_node_or_null("SpotLight3D")
		muzzle = model.find_child("Bullet_Point", true, false) as Node3D
	else:
		_equip_hand(authored, hand, profile)
		if profile.kind == &"light":
			light = SpotLight3D.new()
			actor.head.add_child(light)
	if light:
		light.visible = false


func _equip_hand(authored: CogitoWieldable, hand: BoneAttachment3D, profile: PROFILE) -> void:
	model = authored.wieldable_mesh if authored.wieldable_mesh else authored
	var grip := GRIP.mesh_in_hand(model)
	if profile.kind in [&"rifle", &"pistol"]:
		muzzle = authored.find_child("Bullet_Point", true, false) as Node3D
		# The pistol's marker is a sibling, authored relative to its mesh's equipped origin.
		if muzzle and muzzle.get_parent() == authored and model != authored:
			muzzle.owner = null
			muzzle.reparent(model, false)
	if model != authored:
		model.get_parent().remove_child(model)
		authored.free()
	_strip_scripts(model, true)
	model.transform = grip
	model.show()
	hand.add_child(model)


func _strip_scripts(node: Node, mesh_only := false) -> void:
	node.set_script(null)
	if mesh_only:
		node.owner = null
		if node is GeometryInstance3D:
			HandMaterials.apply(node)
	if node is CSGShape3D:
		node.use_collision = false
	if node is CollisionObject3D:
		node.collision_layer = 0
		node.collision_mask = 0
	for child in node.get_children():
		if (
			mesh_only
			and not (
				child.get_class() == &"Node3D"
				or child is MeshInstance3D
				or child is CSGShape3D
				or child is Marker3D
				or child is Skeleton3D
			)
		):
			child.free()
		else:
			_strip_scripts(child, mesh_only)


## Play the authored clip with its gameplay and nested playback tracks removed.
func play(clip: StringName) -> void:
	if animation and clip and animation.has_animation(clip):
		# A quickslot can reload before the equip clip reaches its mesh-visible key.
		if animation.current_animation == _equip_clip and clip != _equip_clip:
			animation.seek(animation.current_animation_length, true)
		# stop() without keep_state rewinds the last clip visually: the equip clip starts
		# with the mesh hidden, and a shoot clip without a visibility track kept it hidden.
		animation.stop(true)
		animation.play(clip)


## End a rejected input animation without invoking callbacks or spending anything.
func cancel() -> void:
	if animation and animation.is_playing():
		animation.seek(0, true)
		animation.stop(true)


## Apply visible authoritative state without invoking a wieldable action.
func state(on: bool, aiming: bool, profile: PROFILE) -> void:
	if light:
		light.visible = on
	if camera and profile:
		camera.fov = profile.ads_fov if aiming else _normal_fov
