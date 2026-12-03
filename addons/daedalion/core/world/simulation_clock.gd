class_name SimulationClock
extends RefCounted

var ticks_per_second: int:
	get:
		return _rate
var tick: int:
	get:
		return _tick
var is_stepping: bool:
	get:
		return _stepping

var _tick := 0
var _rate: int
var _ranks: Array[PackedStringArray] = []
var _priorities: Array[Array] = []
var _handlers: Array[Array] = []
var _stepping := false
var _revision := 0


func _init(profile: ResolvedProfile) -> void:
	_rate = profile.ticks_per_second
	for phase: String in ProfileSchedule.PHASES:
		_ranks.append(profile.phase_order.get(phase, PackedStringArray()))
		_priorities.append([])
		var handlers: Array[Callable] = []
		_handlers.append(handlers)


func bind_handler(phase: int, module: String, handler: Callable) -> void:
	var rank := _ranks[phase].find(module)
	var position := _priorities[phase].bsearch(rank, false)
	_prepare_edit(phase)
	_priorities[phase].insert(position, rank)
	_handlers[phase].insert(position, handler)


func unbind_handler(phase: int, handler: Callable) -> void:
	var position := _handlers[phase].find(handler)
	if position >= 0:
		_prepare_edit(phase)
		_priorities[phase].remove_at(position)
		_handlers[phase].remove_at(position)


func _prepare_edit(phase: int) -> void:
	_revision += 1
	if _stepping:
		_handlers = _handlers.duplicate()
		_handlers[phase] = _handlers[phase].duplicate()


func step() -> void:
	if _stepping:
		return
	_stepping = true
	_tick += 1
	var revision := _revision
	var schedule := _handlers
	for phase in schedule.size():
		for handler: Callable in schedule[phase]:
			if revision == _revision or handler in _handlers[phase]:
				handler.call(_tick, 1.0 / _rate)
	_stepping = false
