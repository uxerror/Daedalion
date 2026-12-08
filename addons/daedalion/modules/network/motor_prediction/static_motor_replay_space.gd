class_name StaticMotorReplaySpace
extends SubViewport
## Private physics space for a static WorldDefinition. Copy collision only at attachment.

var motor := CharacterMotor.new()


func bind(world: WorldContext, live: CharacterMotor) -> void:
	world_3d = World3D.new()
	render_target_update_mode = UPDATE_DISABLED
	world.add_child(self)
	for node in world.find_children("*", "StaticBody3D", true, false):
		var source := node as StaticBody3D
		if source.get_world_3d() != world.world_3d:
			continue
		var copy := StaticBody3D.new()
		copy.transform = source.global_transform
		copy.collision_layer = source.collision_layer
		copy.collision_mask = source.collision_mask
		for id in source.get_shape_owners():
			var owner := copy.create_shape_owner(copy)
			copy.shape_owner_set_transform(owner, source.shape_owner_get_transform(id))
			copy.shape_owner_set_disabled(owner, source.is_shape_owner_disabled(id))
			for index in source.shape_owner_get_shape_count(id):
				copy.shape_owner_add_shape(owner, source.shape_owner_get_shape(id, index))
		add_child(copy)
	var query_body := CharacterBody3D.new()
	query_body.collision_mask = live.body.collision_mask
	query_body.collision_layer = 0
	var hull := CollisionShape3D.new()
	hull.shape = live.standing_hull.shape
	hull.transform = live.standing_hull.transform
	query_body.add_child(hull)
	query_body.add_child(motor)
	add_child(query_body)
	motor.archetype_id = live.archetype_id
	motor.bind_body(query_body, hull, live.settings, world.session._profile)
	for ability in live.abilities:
		ability.copy_to(motor, world.session._profile)
