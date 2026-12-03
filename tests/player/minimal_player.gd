extends Node3D
## Test-only composition of the Advanced prefab. The actor keeps its original script.


func _enter_tree() -> void:
	var actor := $Player
	# A parent enters before its children. Strip the optional branches before they
	# register signals and before the original player resolves its exported paths.
	for path: NodePath in [
		^"AutoPickUpZone",
		^"HealthAutoConsume",
		^"StaminaAutoConsume",
		^"HealthAttribute",
		^"StaminaAttribute",
		^"StrengthAttribute",
		^"SanityAttribute",
		^"OxygenAttribute",
		^"CogtoTestCurrency",
		^"CogitoActorElements",
		^"CogitoProperties",
		^"LightMeterAttribute",
		^"FootstepPlayer",
		^"PlayerAnimationTree",
		^"AnimationPlayer",
		^"Rig",
		^"GUI/Panel/AspectRatioContainer/UnderWaterEffect",
	]:
		actor.get_node(path).free()
