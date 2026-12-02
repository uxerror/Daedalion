extends RefCounted
## First-person assets bias clip-space depth towards the camera. Copy only resources
## that need world projection, before the observer model enters the scene tree.


static func apply(part: GeometryInstance3D) -> void:
	part.layers = 1
	part.material_override = _world_material(part.material_override)
	part.material_overlay = _world_material(part.material_overlay)
	if part is MeshInstance3D:
		part.mesh = _world_mesh(part.mesh)
		for i in part.get_surface_override_material_count():
			part.set_surface_override_material(
				i, _world_material(part.get_surface_override_material(i))
			)
	if part is CSGPrimitive3D:
		part.material = _world_material(part.material)
	if part is CSGMesh3D:
		part.mesh = _world_mesh(part.mesh)


static func _world_mesh(mesh: Mesh) -> Mesh:
	var result := mesh
	if mesh:
		for i in mesh.get_surface_count():
			var source := mesh.surface_get_material(i)
			var material := _world_material(source)
			if material != source:
				if result == mesh:
					result = mesh.duplicate() as Mesh
				result.surface_set_material(i, material)
	return result


static func _world_material(source: Material) -> Material:
	if not source:
		return null
	var next := _world_material(source.next_pass)
	var base := source as BaseMaterial3D
	if (
		next == source.next_pass
		and source.render_priority <= 0
		and not (base and (base.use_z_clip_scale or base.use_fov_override or base.no_depth_test))
	):
		return source
	var copy := source.duplicate() as Material
	copy.next_pass = next
	copy.render_priority = mini(0, copy.render_priority)
	if copy is BaseMaterial3D:
		copy.use_z_clip_scale = false
		copy.use_fov_override = false
		copy.no_depth_test = false
	return copy
