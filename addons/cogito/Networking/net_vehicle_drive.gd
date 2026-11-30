extends RefCounted
## Fixed-tick state of the authored vehicle. All methods operate on values only.

var pose := Transform3D.IDENTITY
var velocity := Vector3.ZERO
var turn := 0.0
var acceleration := Vector3.ZERO


func steer(axes: Vector2, speed: float, turn_speed: float, dt: float) -> void:
	acceleration = pose.basis * Vector3(0, 0, -axes.y) * speed * dt
	turn -= axes.x * turn_speed


func damp(factor: float) -> void:
	turn *= factor
	velocity = (velocity + acceleration) * factor
	acceleration = Vector3.ZERO


func move(dt: float, parent_basis: Basis) -> void:
	pose.origin += velocity * dt
	var local := parent_basis.inverse() * pose.basis
	pose.basis = parent_basis * local.rotated(Vector3.UP, turn * dt)
