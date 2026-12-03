class_name HitboxComponent

extends Node

signal got_hit(object: Node3D)

@export var health_attribute: CogitoHealthAttribute
## PackedScene that will get spawned on global hit position
@export var spawn_at_global_collision: PackedScene
## PackedScene that will get spawned on parents local hit position
@export var spawn_at_local_collision: PackedScene
## Apply force to Rigidbodies on hit
@export var apply_force_on_hit: bool
## Multiplier of force applied to rigidbody, if force apply is true
@export var applied_force_multipler: int

@onready var parent = get_parent()


func _ready() -> void:
	if parent.has_signal("damage_received"):
		if !parent.damage_received.is_connected(damage):
			parent.damage_received.connect(damage)
	else:
		CogitoGlobals.debug_log(
			true,
			"HitboxComponent",
			"Parent " + parent.name + " is missing a damage_received() signal."
		)


func damage(
	damage_amount: float,
	object: Node3D = null,
	_hit_direction := Vector3.ZERO,
	_hit_position := Vector3.ZERO
):
	var npc := parent as CogitoNPC
	if npc and (not multiplayer.is_server() or (npc.network_state and npc.is_dead())):
		return
	if health_attribute:
		var victim := health_attribute.get_parent() as CogitoPlayer
		if victim and victim.network_movement_only:
			if not victim.decrease_attribute(
				health_attribute.attribute_name, damage_amount, object
			):
				return
		else:
			health_attribute.subtract(damage_amount)

	if spawn_at_global_collision:
		var spawned_object = spawn_at_global_collision.instantiate()
		spawned_object.position = _hit_position
		CogitoLevel.spawn_parent(self).add_child(spawned_object)

	if spawn_at_local_collision:
		var local_hit_position = parent.to_local(_hit_position)
		var spawned_object = spawn_at_local_collision.instantiate()
		spawned_object.position = local_hit_position
		parent.add_child(spawned_object)

	if apply_force_on_hit:
		if parent is RigidBody3D:
			parent.apply_impulse(
				_hit_direction * damage_amount * applied_force_multipler, _hit_position
			)
		if parent is CharacterBody3D:
			parent.apply_knockback(_hit_direction * damage_amount * applied_force_multipler)

	if npc and npc.perception and not npc.is_dead():
		if not apply_force_on_hit and not _hit_direction.is_zero_approx():
			npc.apply_knockback(_hit_direction)
		npc.perception.players.combat.npc_event(npc, &"hit", _hit_position, _hit_direction)
	got_hit.emit(object)
