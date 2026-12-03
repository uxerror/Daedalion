extends "wield_session_suite.gd"


func test_observer_uses_world_depth_and_owner_keeps_authored_materials(
	asset: String,
	_test_parameters := [
		["Pistol"],
		["LaserRifle"],
		["Pickaxe"],
		["Flashlight"],
		["HealthExtension"],
		["Dart"],
		["Dart_Fire"],
		["Dart_Cold"],
		["Dart_Poison"],
		["Dart_Water"]
	]
) -> void:
	_open(true)
	var stack := _grant(asset)
	var item := stack.inventory_item as WieldableItemPD
	var authored := auto_free(item.wieldable_scene.instantiate()) as CogitoWieldable
	var path := authored.get_path_to(authored.wieldable_mesh)
	var authored_settings := _depth_settings(authored.wieldable_mesh)
	var world := _depth_settings(authored.wieldable_mesh, true)
	assert_dict(authored_settings).is_not_equal(world)
	_equip(stack)
	var owner_model := _owner.player_world.actions.local_avatar().wield._view.model
	assert_dict(_depth_settings(owner_model.get_node(path))).is_equal(authored_settings)
	var observer := _other.player_world.avatar_for(_owner.local_player_id()).wield
	var hand_model := observer._view.model
	assert_object(hand_model.get_parent()).is_same(observer.hand)
	assert_dict(_depth_settings(hand_model)).is_equal(world)


## Snapshot values, including inactive surface materials that a shared mesh can expose again.
func _depth_settings(root: Node, world := false) -> Dictionary:
	var result := {}
	var nodes := root.find_children("*", "GeometryInstance3D", true, false)
	if root is GeometryInstance3D:
		nodes.append(root)
	for part: GeometryInstance3D in nodes:
		var path := str(root.get_path_to(part))
		result[path + "/layer"] = 1 if world else part.layers
		var materials: Array[Material] = [part.material_override, part.material_overlay]
		var mesh: Mesh
		if part is MeshInstance3D:
			mesh = part.mesh
			for i in part.get_surface_override_material_count():
				materials.append(part.get_surface_override_material(i))
		if part is CSGPrimitive3D:
			materials.append(part.material)
		if part is CSGMesh3D:
			mesh = part.mesh
		if mesh:
			for i in mesh.get_surface_count():
				materials.append(mesh.surface_get_material(i))
		for i in materials.size():
			var mat := materials[i]
			var slot := "%s/%d" % [path, i]
			while mat:
				result[slot + "/priority"] = (
					mini(0, mat.render_priority) if world else mat.render_priority
				)
				if mat is BaseMaterial3D:
					result[slot + "/z_clip"] = mat.use_z_clip_scale and not world
					result[slot + "/scale"] = mat.z_clip_scale
					result[slot + "/fov"] = mat.use_fov_override and not world
					result[slot + "/angle"] = mat.fov_override
					result[slot + "/no_depth"] = mat.no_depth_test and not world
					result[slot + "/albedo"] = mat.albedo_color
					result[slot + "/transparency"] = mat.transparency
				elif mat is ShaderMaterial and mat.shader:
					var code := mat.shader.code as String
					result[slot + "/shader"] = (
						not world and ("viewmodel" in code or "depth_test_disabled" in code)
					)
				slot += "/next_pass"
				mat = mat.next_pass
	return result
