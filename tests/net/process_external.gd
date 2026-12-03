extends RefCounted

const LANE := "res://tests/net/external_lane.tscn"
const Explosion := preload("res://addons/cogito/Assets/VFX/Explosion_01/Explosion.tscn")
var solver: RefCounted
var suspended := {}
var ticks := 0
var errors := PackedFloat32Array()
var costs := PackedInt64Array()
var depths := PackedInt32Array()


func start(actor: CogitoPlayerAdvanced) -> void:
	ticks = 0
	suspended.clear()
	errors.clear()
	costs.clear()
	depths.clear()
	solver = actor.owner_prediction
	if solver:
		solver.measure_replay = true
		if not solver.measurement_event.is_connected(_event):
			solver.measurement_event.connect(_event)


func _event(kind: String, reason: String, _sequence: int, _collider: int) -> void:
	if kind == "suspend":
		suspended[reason] = int(suspended.get(reason, 0)) + 1


func observe() -> void:
	ticks += 1
	if solver and solver.compared_post:
		errors.append(solver.last_position_error * 100.0)
		if solver.replay_steps > 0:
			costs.append(solver.correction_usec)
			depths.append(solver.replay_steps)


func metrics() -> Dictionary:
	return {
		"ticks": ticks,
		"errors_cm": Array(errors),
		"costs_us": Array(costs),
		"depths": Array(depths),
		"suspensions": suspended
	}


static func stage(endpoint: Node, action: String, id: String) -> void:
	var root: Node3D = endpoint.active_level()
	var actor: CogitoPlayerAdvanced = endpoint.avatar_for(id).actor
	var guard := root.get_node("Guard") as CogitoNPC
	var box := root.get_node("Single") as RigidBody3D
	var point := Vector3.ZERO
	match action:
		"fall_lethal":
			var speed := absf(actor.free_fall_min_die_velocity)
			point = Vector3(0, 2.2 + speed * speed / (2.0 * float(actor.gravity)), 2)
		"moving_ledge":
			point = Vector3(0, 0.802, -1.40)
		"move_lip":
			root.get_node("MovingBank").open_door(null)
			return
		"npc_brush":
			guard.state_chart.freeze()
			guard.set_physics_process(false)
			guard.position = Vector3(-23, 0.01, -4)
			var path := guard.create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
			path.tween_property(guard, "position:x", -22.88, 2.0)
			point = Vector3(-23, 0.802, -2.4)
		"player_block":
			point = Vector3(-12, 0.802, -4)
		"player_approach":
			point = Vector3(-12, 0.802, -2.4)
		"explosion":
			point = box.position + Vector3.UP * 1.05
		"blast":
			blast(root, box)
			return
	actor.position = point
	actor.velocity = Vector3.ZERO
	actor.main_velocity = Vector3.ZERO
	endpoint.mark_teleport(id)


static func blast(root: Node, box: RigidBody3D) -> Area3D:
	var effect := Explosion.instantiate() as Area3D
	effect.damage_force = 1.4
	effect.position = box.position + Vector3.LEFT * 1.5
	root.add_child(effect)
	return effect


static func sample(endpoint: Node, data: Dictionary) -> void:
	var root: Node3D = endpoint.active_level()
	var id: String = target_id("Ada")
	if id.is_empty() or not endpoint.avatar_for(id):
		return
	var actor: CogitoPlayerAdvanced = endpoint.avatar_for(id).actor
	data.hp = actor.player_attributes.health.value_current
	data.dead = actor.is_dead
	data.crate_x = root.get_node("Single").position.x
	data.lip_x = root.get_node("MovingBank").position.x
	data.npc_z = root.get_node("Guard").position.z
	data.npc_x = root.get_node("Guard").position.x


static func target_id(who: String) -> String:
	for record in CogitoNet.players():
		if record.display_name == who:
			return record.player_id
	return ""
