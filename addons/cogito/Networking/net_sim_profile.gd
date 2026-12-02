extends RefCounted
## Bind-time description of one rule. Shape references are local to this incarnation.

enum Simulation { INPUT, CONTACT, SCRIPTED, COMMIT, OBSERVED }

## Index on the owner wire. Entity handle 1 always identifies the controlling avatar.
const WIRE_IDS := [
	&"",
	&"motion",
	&"grip",
	&"wield",
	&"seat",
	&"contact",
	&"impulse",
	&"displacement",
	&"carry_spring"
]
const DISPLACEMENT := Vector2i(1, 7)
const IMPULSE := 6
const CONTACT := 5
const CONTACT_BYTES := 102
const CONTACT_LIMIT := 4
const CONTACT_RETAIN := 6
# Schema 2 binds authored Contact handles by persistent ID in the room baseline.
const SCHEMA := 2

var capability: StringName
var simulation: Simulation
var source: String
var provider: RefCounted
var capture: Callable
var blocking: Array[Node] = []
var hittable: Array[Node] = []
var hit_layer := 0
var query_layer := 0
var query_mask := 0
var support_eligible := false


func _init(id: StringName, kind: Simulation, rule_owner: String, codec := Callable()) -> void:
	capability = id
	simulation = kind
	source = rule_owner
	capture = codec


func class_label() -> String:
	return String(Simulation.keys()[simulation]).capitalize()
