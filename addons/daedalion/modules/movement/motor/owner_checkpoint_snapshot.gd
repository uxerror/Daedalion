class_name OwnerCheckpointSnapshot
extends RefCounted
## Private simulation values sealed at one tick. Published snapshots are immutable.

enum Disposition { FRESH, HELD, NEUTRAL, GAP }

const ALIGNMENT := [
	"binding", "life", "revision", "generation", "tick", "ack", "last_fresh_tick", "discontinuities"
]

## Extra records use (room entity handle, declaration ID) and immutable payload bytes.
var records: Dictionary[Vector2i, Dictionary] = {}
var epoch := 1
var set_generation := 1
var watermark := 0
var wire_size := 0
var binding: int
var life: int
var revision: int
var generation: int
var modifier_generation: int
var tick: int
var ack := -1
var last_fresh_tick := -1
var discontinuities: int
var disposition := Disposition.NEUTRAL
var rate := 60
## Null denotes a legacy tick. Geometry and constant tuning come from the matched prefab.
var state: MotorState
var teleported := false
var input_blocked := false
var dynamic_support := false
## Module-owned adapter values, indexed by the semantic record ID.
var module_values: Dictionary[StringName, RefCounted]


func valid_alignment() -> bool:
	return (
		rate > 0
		and epoch > 0
		and set_generation > 0
		and watermark >= 0
		and binding > 0
		and life > 0
		and revision >= 0
		and generation > 0
		and tick >= 0
		and ack >= -1
		and last_fresh_tick >= -1
		and last_fresh_tick <= tick
		and (ack == -1) == (last_fresh_tick == -1)
		and discontinuities >= 0
		and (disposition == Disposition.NEUTRAL or ack >= 0)
		and (disposition not in [Disposition.FRESH, Disposition.GAP] or last_fresh_tick == tick)
	)
