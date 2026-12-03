class_name ImpactSounds

extends Node3D

## This is used to grab sounds to play.
@export var impact_sounds: AudioStreamRandomizer
## Forced delay between impact times (in seconds).
@export var next_impact_time: float = 0.3

var is_delaying: bool

# Attached to a RigidBody, this components will emit sounds when the RigidBody collides with
# something.
@onready var audio_stream_player_3d: AudioStreamPlayer3D = get_node_or_null("AudioStreamPlayer3D")
@onready var parent_node = get_parent()


# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	if !parent_node.is_class("RigidBody3D"):
		CogitoGlobals.debug_log(
			true, "ImpactSounds", "Error: " + str(parent_node) + " needs to be RigidBody3D."
		)
	else:
		parent_node.body_entered.connect(_on_parent_node_collision)

	if !audio_stream_player_3d:
		var players: Array[Node] = find_children("", "AudioStreamPlayer3D")
		if len(players):
			audio_stream_player_3d = players[0]

	if audio_stream_player_3d:
		audio_stream_player_3d.stream = impact_sounds


func _on_parent_node_collision(_collided_node):
	var parent = get_parent()
	if parent is RigidBody3D:
		if parent.linear_velocity.length() < 0.5:
			return

	if not is_delaying and (not audio_stream_player_3d or not audio_stream_player_3d.playing):
		if parent.has_meta(&"cogito_net_world"):
			var world: Node = parent.get_meta(&"cogito_net_world")
			if not world.multiplayer.is_server():
				return
			world.get_parent().bodies.impact(parent, self)
		if audio_stream_player_3d:
			audio_stream_player_3d.play()
		impact_time_delay()


func impact_time_delay():
	is_delaying = true
	await CogitoLevel.delay(self, next_impact_time)
	is_delaying = false
