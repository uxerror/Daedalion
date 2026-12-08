@tool
class_name LandingSettings
extends ModuleSettings

@export var landing_min_velocity := -6.0
@export var landing_min_roll_velocity := -8.5
@export var free_fall_min_velocity := -15.0
@export var free_fall_die_velocity := -40.0
@export var fall_damage_threshold := -6.0
@export var fall_damage := 10
@export var roll_enabled := true
@export var roll_duration_ticks := 60
## Actor-relative path to the authored solo player that plays the roll clip.
@export var roll_animation_player := ""
