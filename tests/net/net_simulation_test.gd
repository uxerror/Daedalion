extends GdUnitTestSuite

const Profile := preload("res://addons/cogito/Networking/net_sim_profile.gd")
const Registry := preload("res://addons/cogito/Networking/net_sim_registry.gd")
const Clock := preload("res://addons/cogito/Networking/net_room_clock.gd")
const Audit := preload("sim_scene_audit.gd")
const SIM := Profile.Simulation
const PACKED := "res://addons/cogito/PackedScenes/"


class MoverCapability:
	extends Node
	var resolutions := 0

	func net_collider_profiles(body: PhysicsBody3D) -> Array:
		resolutions += 1
		var rule := Profile.new(&"conveyor", SIM.OBSERVED, "Test conveyor", body.get_transform)
		rule.blocking = Registry.collider_shapes(body)
		rule.query_layer = body.collision_layer
		return [rule]


func test_custom_capability_is_resolved_once_and_removed_with_its_body() -> void:
	var body := RigidBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	body.add_child(shape)
	var capability := MoverCapability.new()
	body.add_child(capability)
	add_child(body)
	var registry := Registry.new()
	registry.bind_tree(body)
	var rule := registry.for_shape(shape)
	registry.bind_tree(body)
	assert_int(capability.resolutions).is_equal(1)
	assert_int(rule.simulation).is_equal(SIM.OBSERVED)
	assert_object(registry.for_shape(shape)).is_same(rule)
	assert_bool(rule.capture.call() == body.transform).is_true()
	remove_child(body)
	assert_object(registry.for_shape(shape)).is_null()
	body.free()


func test_room_clock_reorder_silence_wake_and_new_binding() -> void:
	var clock := Clock.new()
	assert_float(clock.sample(60, 1000)).is_equal(-1.0)
	clock.observe(80, 100000)
	assert_float(clock.sample(60, 100000)).is_equal(74.0)
	clock.observe(76, 110000)
	assert_float(clock.sample(60, 150000)).is_equal_approx(77.0, 0.00001)
	assert_float(clock.sample(60, 9000000)).is_equal(83.0)
	clock.observe(81, 9100000)
	assert_float(clock.sample(60, 9100000)).is_equal(83.0)
	clock.observe(95, 9250000)
	assert_float(clock.sample(60, 9250000)).is_equal(89.0)
	var destination := Clock.new()
	destination.observe(12, 9300000)
	assert_float(destination.sample(60, 9300000)).is_equal(6.0)


func test_shipped_blockers_match_the_reviewed_table(_timeout := 60000) -> void:
	var result := Audit.run()
	assert_array(result.errors).is_empty()
	assert_int(result.scenes).is_greater(260)
	assert_str(result.table.sha256_text()).is_equal(
		FileAccess.get_file_as_string(Audit.REPORT).sha256_text()
	)


func test_archetype_capabilities_and_authored_masks() -> void:
	var cases := [
		[PACKED + "cogito_player_advanced.tscn", ".", SIM.INPUT],
		[PACKED + "carriable_box.tscn", ".", SIM.CONTACT],
		[PACKED + "door.tscn", ".", SIM.SCRIPTED],
		[PACKED + "cogito_pressure_plate.tscn", "Plate", SIM.SCRIPTED],
		[PACKED + "Pickups/pickup_health_potion.tscn", "PickupComponent", SIM.COMMIT],
		[PACKED + "projectile_pistol.tscn", ".", SIM.SCRIPTED],
		["res://addons/cogito/Wieldables/laser_rifle.tscn", ".", SIM.INPUT],
		["res://addons/cogito/CogitoNPC/cogito_npc.tscn", ".", SIM.OBSERVED],
		["res://addons/cogito/CogitoNPC/mannequin_ragdoll.tscn", ".", SIM.OBSERVED],
		["res://addons/cogito/DemoScenes/DemoPrefabs/chair_desk.tscn", ".", SIM.INPUT],
		["res://addons/cogito/DemoScenes/DemoPrefabs/lounge_design_sofa.tscn", ".", SIM.SCRIPTED],
	]
	for row: Array in cases:
		var scene := load(row[0]) as PackedScene
		var root := scene.instantiate()
		var registry := Registry.new()
		registry.bind_tree(root)
		var target := root.get_node(NodePath(row[1]))
		var kinds := []
		for rule: Profile in registry.capabilities(target):
			kinds.append(rule.simulation)
			if target is CogitoPlayer and rule.capability == &"motion":
				assert_int(rule.query_mask & rule.query_layer).is_zero()
				assert_int(rule.hittable.size()).is_equal(2)
		root.free()
		assert_array(kinds).contains([row[2]])


func test_unknown_or_contested_shape_keeps_legacy_collision() -> void:
	var body := CharacterBody3D.new()
	var shape := CollisionShape3D.new()
	shape.name = "Hull"
	shape.shape = SphereShape3D.new()
	body.add_child(shape)
	var registry := Registry.new()
	registry.bind_node(body)
	registry.bind_node(body)
	assert_int(registry._warned.size()).is_equal(1)
	assert_object(registry.for_shape(shape)).is_null()
	assert_bool(shape.disabled).is_false()
	body.add_child(MoverCapability.new())
	body.add_child(MoverCapability.new())
	var contested := Registry.new()
	contested.bind_node(body)
	assert_int(contested.capabilities(body).size()).is_equal(2)
	assert_object(contested.for_shape(shape)).is_null()
	assert_bool(shape.disabled).is_false()
	body.free()


func test_recovered_projectile_is_a_contact_pickup_and_flight_is_scripted() -> void:
	var projectile := (
		preload("res://addons/cogito/PackedScenes/projectile_pistol.tscn").instantiate()
	)
	projectile.set_meta(&"cogito_item_drop", true)
	var registry := Registry.new()
	registry.bind_tree(projectile)
	var collider := registry.for_shape(projectile.get_node("CollisionShape3D"))
	assert_int(collider.simulation).is_equal(SIM.CONTACT)
	var row := {"pos": Vector3.ONE, "velocity": Vector3.UP}
	registry.bind_flight(8, row)
	var flight: Profile = registry.flights[8][0]
	assert_int(flight.simulation).is_equal(SIM.SCRIPTED)
	assert_dict(flight.capture.call()).is_equal(row)
	assert_int(registry.flights[8][1].simulation).is_equal(SIM.COMMIT)
	projectile.free()
