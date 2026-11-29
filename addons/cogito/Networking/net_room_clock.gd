extends RefCounted
## One observation time per bound room, in fractional authority physics ticks.
## Only accepted packets in this binding can advance the anchor.

const DELAY := 0.1
const MAX_EXTRAPOLATION := 0.05

var latest := -1
var physics_frame := 0
var displayed := -1.0
var _arrival_usec := 0


func observe(tick: int, now := Time.get_ticks_usec()) -> void:
	if tick > latest:
		latest = tick
		physics_frame = Engine.get_physics_frames()
		_arrival_usec = now


## Sample once on entry to a render pass. Bound elapsed time after silence or a freeze.
func sample(rate: int, now := Time.get_ticks_usec()) -> float:
	if latest >= 0:
		var elapsed := (now - _arrival_usec) * 0.000001
		var target := latest + minf(elapsed - DELAY, MAX_EXTRAPOLATION) * rate
		displayed = maxf(maxf(0.0, target), displayed)
	return displayed
