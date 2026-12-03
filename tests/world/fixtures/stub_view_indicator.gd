class_name StubViewIndicator
extends Timer

var pulses := 0


func _ready() -> void:
	timeout.connect(_on_timer_timeout)
	start(10.0)


func _on_timer_timeout() -> void:
	pulses += 1


func tick_present(_tick: int, _delta: float) -> void:
	pulses += 1
