@tool
extends RefCounted
## How a wieldable sits in a remote mannequin's right hand (bone DEF-hand.R).
##
## Add a Marker3D named ThirdPersonGrip as a direct child of the wieldable's mesh node and
## place it where the palm holds the item: +Y runs from the wrist toward the knuckles.
## Tune it visually with res://addons/cogito/Wieldables/grip_preview.tscn.

const MARKER := &"ThirdPersonGrip"
## Without a marker the mesh origin sits in the middle of the palm.
const DEFAULT := Transform3D(Basis.IDENTITY, Vector3(0, 0.075, 0))


## Pose of the mesh node in DEF-hand.R space.
static func mesh_in_hand(mesh: Node3D) -> Transform3D:
	var marker := mesh.get_node_or_null(NodePath(MARKER)) as Node3D
	return marker.transform.affine_inverse() if marker else DEFAULT
