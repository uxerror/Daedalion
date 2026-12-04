@tool
class_name MotorSettings
extends ModuleSettings
## Each motor copies the resolved scalars into its own settings.

@export var walking_speed := 5.0
@export var lerp_speed := 10.0
@export var air_lerp_speed := 6.0
@export var jump_velocity := 4.5
@export var platform_on_leave := 0
@export_flags_3d_physics var collision_layer := 1
@export_flags_3d_physics var collision_mask := 1
@export var standing_height := 1.8
@export var standing_radius := 0.32
@export var eye_height := 1.6
@export var gravity := 9.8
