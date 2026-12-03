extends GdUnitTestSuite
## ThirdPersonGrip markers carry the hand grips that used to live in a code table.

const GRIP := preload("res://addons/cogito/Wieldables/third_person_grip.gd")
const DIR := "res://addons/cogito/Wieldables/"
const EXPECTED := {
	"laser_rifle":
	Transform3D(Vector3.RIGHT, Vector3.DOWN, Vector3.FORWARD, Vector3(0.02, 0.045, 0.02)),
	"toy_pistol": Transform3D(Vector3.BACK, Vector3.DOWN, Vector3.RIGHT, Vector3(0.02, 0.02, 0.10)),
	"flashlight": Transform3D(Vector3.BACK, Vector3.DOWN, Vector3.RIGHT, Vector3(0.025, 0.075, 0)),
	"pickaxe": Transform3D(Vector3.LEFT, Vector3.BACK, Vector3.UP, Vector3(0.04, 0.075, -0.1)),
	"throw_dart": Transform3D(Vector3.LEFT, Vector3.BACK, Vector3.UP, Vector3(0.025, 0.075, -0.08)),
	"throw_dart_cold":
	Transform3D(Vector3.LEFT, Vector3.BACK, Vector3.UP, Vector3(0.025, 0.075, -0.08)),
	"throw_dart_fire":
	Transform3D(Vector3.LEFT, Vector3.BACK, Vector3.UP, Vector3(0.025, 0.075, -0.08)),
	"throw_dart_poison":
	Transform3D(Vector3.LEFT, Vector3.BACK, Vector3.UP, Vector3(0.025, 0.075, -0.08)),
	"throw_dart_water":
	Transform3D(Vector3.LEFT, Vector3.BACK, Vector3.UP, Vector3(0.025, 0.075, -0.08)),
	"drinking_health_extension":
	Transform3D(Vector3.RIGHT, Vector3.DOWN, Vector3.FORWARD, Vector3(0.04, 0.025, 0)),
}


func test_markers_reproduce_the_authored_grips() -> void:
	for scene_name: String in EXPECTED:
		var authored := (load(DIR + scene_name + ".tscn") as PackedScene).instantiate()
		var mesh := authored.wieldable_mesh as Node3D
		var marker := mesh.get_node_or_null(NodePath(GRIP.MARKER))
		assert_object(marker).override_failure_message(scene_name).is_instanceof(Marker3D)
		var grip := GRIP.mesh_in_hand(mesh)
		var expected: Transform3D = EXPECTED[scene_name]
		assert_bool(grip.is_equal_approx(expected)).override_failure_message(scene_name).is_true()
		authored.free()


func test_missing_marker_uses_the_palm_default() -> void:
	var mesh := Node3D.new()
	assert_bool(GRIP.mesh_in_hand(mesh).is_equal_approx(GRIP.DEFAULT)).is_true()
	mesh.free()
