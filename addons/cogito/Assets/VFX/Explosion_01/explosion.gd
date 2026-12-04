extends Area3D

@export var target_scale: Vector3
@export var duration: float
@export var damage_amount: float = 6.0
@export var damage_force: float = 10.0
@export var explode_on_spawn: bool = true

var col_shape: Shape3D
var is_exploding: bool = false
var explosion_time: float = 0
var _affected := {}

@onready var mesh_instance_3d: MeshInstance3D = $MeshInstance3D
@onready var collision_shape_3d: CollisionShape3D = $CollisionShape3D

#size starts at 1
#in 1sec i want it to grow to 5
#how much does it have to grow each delta?
#
#growth_factor = delta/size


func _ready() -> void:
	# Hiding mesh, getting collision shape reference and setting it to radius zero
	if mesh_instance_3d:
		mesh_instance_3d.hide()
	if CogitoProperties.is_client_copy(self):
		monitoring = false
		collision_shape_3d.disabled = true
		if body_entered.is_connected(_on_body_entered):
			body_entered.disconnect(_on_body_entered)
	else:
		col_shape = collision_shape_3d.shape.duplicate()
		collision_shape_3d.shape = col_shape
		collision_mask |= CogitoPhysics.CollisionMask.PLAYER | CogitoPhysics.CollisionMask.NPC
		collision_mask |= CogitoPhysics.CollisionMask.INTERACTABLES
		if not body_entered.is_connected(_on_body_entered):
			body_entered.connect(_on_body_entered)
	# Older prefabs also connected an unused area callback.
	var area_callback := Callable(self, "_on_area_entered")
	if area_entered.is_connected(area_callback):
		area_entered.disconnect(area_callback)
	if explode_on_spawn:
		explode.call_deferred()


func explode() -> void:
	mesh_instance_3d.show()
	is_exploding = true

	var explosion_tween = create_tween()

	var initial_scale = mesh_instance_3d.transform.basis.get_scale()
	(
		explosion_tween
		. tween_method(
			_apply_scale.bind(mesh_instance_3d),
			initial_scale,
			target_scale,
			duration,
		)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)

	if col_shape:
		var growth := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		growth.tween_property(col_shape, "radius", target_scale.x / 2, duration)

	await explosion_tween.finished
	finish()


func finish():
	self.queue_free()


func _apply_scale(scale_value: Vector3, obj: Node3D):
	var target_transform = obj.transform
	target_transform.basis = target_transform.basis.scaled(
		scale_value / target_transform.basis.get_scale()
	)
	obj.transform = target_transform


func _on_body_entered(collider: Node3D) -> void:
	if CogitoProperties.is_client_copy(self) or _affected.has(collider.get_instance_id()):
		return
	_affected[collider.get_instance_id()] = true
	var direction := global_position.direction_to(collider.global_position)
	var impulse := direction * damage_force
	if collider is CogitoPlayer:
		if collider is CogitoPlayerAdvanced:
			collider.apply_external_force(impulse, self)
		else:
			collider.apply_external_force(impulse)
		collider.decrease_attribute("health", damage_amount, self)
	else:
		if collider is RigidBody3D:
			DemoCheckpointRecords.Impulses.apply_body(collider, impulse, self)
		if collider.has_signal("damage_received"):
			deal_damage(collider, direction)


func deal_damage(collider: Node, damage_dir: Vector3):
	collider.damage_received.emit(damage_amount, self, damage_dir, Vector3.ZERO)
