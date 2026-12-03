@tool
extends Node3D
## Editor fitting room for ThirdPersonGrip markers.
##
## Pick a wieldable scene. It appears in the mannequin's right hand exactly as remote players
## see it online. Edit the ThirdPersonGrip marker in the wieldable's own scene and save it:
## the preview reloads within half a second.

const GRIP := preload("third_person_grip.gd")
const PLAYER := preload("res://addons/cogito/PackedScenes/cogito_player_advanced.tscn")

@export var wieldable: PackedScene:
	set(value):
		wieldable = value
		_rebuild()
## Mannequin clip to hold (Idle, Crouch_Idle, Walk, ...). Remote players use the locomotion pose.
@export var pose := &"Idle":
	set(value):
		pose = value
		_rebuild()
## Seconds into the clip.
@export_range(0.0, 5.0, 0.01) var pose_time := 0.0:
	set(value):
		pose_time = value
		_rebuild()
@export_tool_button("Reload", "Reload") var reload_button := _rebuild

var _player: Node3D
var _hand: BoneAttachment3D
var _stamp := -1
var _poll := 0.0


func _ready() -> void:
	_rebuild()


func _process(delta: float) -> void:
	if not Engine.is_editor_hint() or not wieldable:
		return
	_poll += delta
	if _poll < 0.5:
		return
	_poll = 0.0
	if FileAccess.get_modified_time(wieldable.resource_path) != _stamp:
		_rebuild()


func _rebuild() -> void:
	# Editor only: at runtime the player scene would start its gameplay scripts.
	if not is_inside_tree() or not Engine.is_editor_hint():
		return
	if not _player:
		_player = PLAYER.instantiate()
		add_child(_player)
		_player.get_node("PlayerAnimationTree").active = false
		_hand = BoneAttachment3D.new()
		_hand.bone_name = &"DEF-hand.R"
		_player.get_node("Rig/Skeleton3D").add_child(_hand)
	var animator := _player.get_node("AnimationPlayer") as AnimationPlayer
	if animator.has_animation(pose):
		animator.play(pose, 0.0, 0.0)
		animator.seek(pose_time, true)
	for child in _hand.get_children():
		child.free()
	if not wieldable:
		return
	_stamp = FileAccess.get_modified_time(wieldable.resource_path)
	# Pick up the saved file even when the editor did not reload the cached resource.
	var scene := (
		ResourceLoader.load(wieldable.resource_path, "", ResourceLoader.CACHE_MODE_REPLACE)
		as PackedScene
	)
	var authored := scene.instantiate() as Node3D
	var mesh := _mesh_of(authored)
	if not mesh:
		push_warning("Grip preview: %s has no mesh node." % wieldable.resource_path)
		authored.free()
		return
	var copy := mesh.duplicate() as Node3D
	authored.free()
	copy.transform = GRIP.mesh_in_hand(copy)
	copy.show()
	_hand.add_child(copy)


func _mesh_of(authored: Node3D) -> Node3D:
	var marker := authored.find_child(String(GRIP.MARKER), true, false)
	if marker:
		return marker.get_parent() as Node3D
	var path: Variant = authored.get("wieldable_mesh")
	if path is NodePath:
		return authored.get_node_or_null(path) as Node3D
	return path as Node3D
