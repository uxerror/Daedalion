extends Node3D
## The same root and eye samples can be compared against the old offline door controller.

const Level := preload("movement_level.tscn")
const Player := preload("res://addons/cogito/PackedScenes/cogito_player_advanced.tscn")
const Route := preload("prop_route.gd")
const Door := preload("res://addons/cogito/CogitoObjects/cogito_door.gd")


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var passed := true
	for lane: String in ["step", "drawer", "rotating", "crate"]:
		var level: Node3D = Level.instantiate()
		get_tree().root.add_child(level)
		get_tree().current_scene = level
		var tread: Node3D = _tread(lane)
		level.add_child(tread)
		var actor := Player.instantiate() as CogitoPlayerAdvanced
		actor.position = Vector3(0, 0.801, -1.6)
		level.add_child(actor)
		for i in 45:
			await get_tree().physics_frame
		var driver := Route.new()
		actor.input_source = driver
		var trace := PackedVector3Array()
		var highest := 0.0
		var reverse := 0.0
		var previous := actor.position
		for tick in 95:
			if tick == 20 and tread is CogitoDoor:
				tread.open_door(null)
			await get_tree().physics_frame
			trace.append(actor.position)
			trace.append(actor.camera.global_position)
			highest = maxf(highest, actor.position.y - 0.801)
			reverse = maxf(reverse, previous.z - actor.position.z)
			previous = actor.position
		var crossed := highest > 0.12 and actor.position.z > 0.95 and reverse < 0.03
		var landed := absf(actor.position.y - 0.801) < 0.005
		print(
			"FLOOR ",
			lane,
			" peak=",
			highest,
			" end=",
			actor.position,
			" reverse=",
			reverse,
			" sha=",
			str(trace).sha256_text()
		)
		passed = passed and crossed and landed
		get_tree().current_scene = self
		level.free()
	get_tree().quit(0 if passed else 1)


func _tread(lane: String) -> PhysicsBody3D:
	var body: PhysicsBody3D
	if lane in ["drawer", "rotating"]:
		body = AnimatableBody3D.new()
		body.set_script(Door)
		var door := (body as Node3D) as CogitoDoor
		door.closed_position = Vector3.UP * 0.08
		door.open_position = door.closed_position + Vector3.RIGHT * 0.3
		door.open_rotation = Vector3(0, 12, 0)
		if lane == "drawer":
			door.door_type = CogitoDoor.DoorType.SLIDING
	elif lane == "crate":
		body = RigidBody3D.new()
		(body as RigidBody3D).mass = 30
	else:
		body = StaticBody3D.new()
	body.position.y = 0.08
	var hull := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2, 0.16, 1.0)
	hull.shape = box
	body.add_child(hull)
	return body
