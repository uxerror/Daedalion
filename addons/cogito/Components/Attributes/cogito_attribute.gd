@icon("res://addons/cogito/Assets/Graphics/Editor/Icon_CogitoAttribute.svg")
class_name CogitoAttribute

extends Node

## Triggered whenever any of the attribute values changes.
signal attribute_changed(
	attribute_name: String, value_current: float, value_max: float, has_increased: bool
)
## Triggered when this attribute current value reaches 0.
signal attribute_reached_zero(attribute_name: String, value_current: float, value_max: float)

## Presentation-only notification after a saved value has been applied.
signal attribute_restored(attribute_name: String, current: float, maximum: float)

enum AttributeVisibility { HUD, HUD_AND_INTERFACE, INTERFACE_ONLY, HIDDEN }

const SAVE_GROUP := &"cogito_save_attribute"

## Used for scripting / condition checks, so should not include spaces and be all lowercase.
@export var attribute_name: String
## Used for UI
@export var attribute_display_name: String
## Used for UI / HUD.
@export var attribute_color: Color
## Used for UI  /HUD.
@export var attribute_icon: Texture2D
## Maximum value of this attribute. Can be changed/saved during runtime.
@export var value_max: float:
	set(value):
		if not network_frozen:
			value_max = value
## Value this attribute starts with per default.
@export var value_start: float
## Use this for when you want an attribute value to be unchangeable but still use signals etc. Can
## also be turned on/off at runtime.
@export var is_locked: bool = false
## Use this when you don't want an attribute's current value to not be saved.
@export var dont_save_current_value: bool = false

@export var attribute_visibility: AttributeVisibility = AttributeVisibility.HUD

## The amount attempted to be subtracted from the attribute, used for auto-consumes
var last_passed_subtracted_amount: float  # Only used when health is depleted for now

## Network replicas and dead avatars accept only silent state installation.
var network_frozen := false

var value_current: float:
	set(value):
		if network_frozen:
			return
		var prev_value = value_current
		value_current = value
		if prev_value < value_current:
			value_current = clamp(value_current, 0, value_max)
			attribute_changed.emit(attribute_name, value_current, value_max, true)
		elif prev_value > value_current:
			value_current = clamp(value_current, 0, value_max)
			attribute_changed.emit(attribute_name, value_current, value_max, false)

		if value_current <= 0:
			value_current = 0
			attribute_reached_zero.emit(attribute_name, value_current, value_max)

		if value_current > value_max:
			value_current = value_max


func _enter_tree() -> void:
	add_to_group(SAVE_GROUP)


func restore_attribute(current: float, maximum: float) -> void:
	apply_replica_value(value_current if dont_save_current_value else current, maximum)


## Install exact current/max values and notify presentation without gameplay side effects.
func apply_replica_value(current: float, maximum: float) -> void:
	var was_blocked := is_blocking_signals()
	set_block_signals(true)
	var frozen := network_frozen
	network_frozen = false
	set_attribute(current, maximum)
	network_frozen = frozen
	set_block_signals(was_blocked)
	attribute_restored.emit(attribute_name, value_current, value_max)


func _ready() -> void:
	value_current = value_start


# Used when loading/setting an attribute
func set_attribute(_value_current: float, _value_max: float):
	if network_frozen:
		return
	value_max = _value_max  # Set max before current, as current is based on it
	value_current = clamp(_value_current, 0.0, _value_max)


func add(amount):
	if network_frozen:
		return
	if is_locked:
		attribute_changed.emit(attribute_name, value_current, value_max, true)
		return

	value_current += amount


func subtract(amount):
	if network_frozen:
		return
	if is_locked:
		attribute_changed.emit(attribute_name, value_current, value_max, false)
		return

	last_passed_subtracted_amount = amount
	value_current -= amount
