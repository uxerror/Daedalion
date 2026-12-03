extends GdUnitTestSuite

const Census := preload("res://tools/census/composition.gd")
const Fixture := preload("tiny_fixture.tscn")
const FIXTURE_SCRIPT := "res://tests/census/tiny_fixture.gd"


func test_exact_live_counts() -> void:
	var fixture := auto_free(Fixture.instantiate()) as Node3D
	add_child(fixture)
	var nodes := Census.subtree(fixture)
	var counts := Census.measure(nodes)
	assert_int(counts.nodes).is_equal(9)
	assert_array(counts.top_script_paths).is_equal([{"name": FIXTURE_SCRIPT, "count": 1}])
	(
		assert_array(counts.top_native_classes)
		. is_equal(
			[
				{"name": "Area3D", "count": 2},
				{"name": "Timer", "count": 2},
				{"name": "CollisionShape3D", "count": 1},
				{"name": "Node3D", "count": 1},
				{"name": "RayCast3D", "count": 1},
				{"name": "ShapeCast3D", "count": 1},
				{"name": "StaticBody3D", "count": 1},
			]
		)
	)
	for callback: String in Census.CALLBACKS:
		assert_dict(counts.processing[callback]).is_equal(
			{"count": 1, "by_script": {FIXTURE_SCRIPT: 1}}
		)
	(
		assert_dict(counts.physics)
		. is_equal(
			{
				"areas": 2,
				"monitoring_areas": 1,
				"bodies_by_type": {"StaticBody3D": 1},
				"collision_shapes": 1,
				"ray_casts": 1,
				"enabled_ray_casts": 1,
				"shape_casts": 1,
				"enabled_shape_casts": 0,
			}
		)
	)
	assert_dict(counts.timers).is_equal({"nodes": 2, "running": 1})
	assert_int(counts.outgoing_connections).is_equal(1)
	(
		assert_dict(counts.groups)
		. is_equal(
			{
				"Persist": 1,
				"fixture_members": 2,
				"save_object_state": 1,
				"_vp_input": 1,
				"_vp_shortcut_input": 1,
				"_vp_unhandled_input": 1,
			}
		)
	)
	assert_dict(counts.persistence).is_equal(
		{"persist": 1, "save_method": 1, "persist_with_save": 0, "save_object_state_with_save": 1}
	)
	assert_dict(Census.measure(nodes)).is_equal(counts)
	assert_bool(counts.has("rpc_endpoints_by_script")).is_false()
