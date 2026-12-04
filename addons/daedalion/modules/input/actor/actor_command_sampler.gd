class_name ActorCommandSampler
extends ActorCommandSource
## Feed only the events routed to this owner. Mouse aim is updated synchronously.
signal mouse_motion(relative: Vector2)
var profile: ResolvedProfile
var aim_source: Node
var stick := Vector2.ZERO
var active := true
var _pending := PackedByteArray()
var _events: Dictionary[int, InputEvent]
var _frame_events: Dictionary[int, InputEvent]
var _mouse_pending := false
var _neutral := false
var _blocked := 0
var _context_mask: int


func _init(layout: ResolvedProfile, context := &"actor") -> void:
	profile = layout
	_context_mask = profile.action_context_masks.get(context, 0)


func set_active(value: bool) -> void:
	if active == value:
		return
	active = value
	clear()
	_blocked = sample_buttons(profile, _context_mask)
	_neutral = true


func clear() -> void:
	_pending = PackedByteArray()
	_events.clear()
	_frame_events.clear()
	stick = Vector2.ZERO
	_mouse_pending = false


## An optional view can filter a shared binding before it enters the command.
func collect(event: InputEvent, accept_press := Callable()) -> bool:
	if not active:
		return false
	if event is InputEventMouseMotion:
		mouse_motion.emit(event.relative)
		_mouse_pending = _mouse_pending or event.relative != Vector2.ZERO
		return false
	if event is InputEventJoypadMotion:
		match event.axis:
			JOY_AXIS_RIGHT_X:
				stick.x = event.axis_value
			JOY_AXIS_RIGHT_Y:
				stick.y = event.axis_value
	if event.is_echo():
		return false
	var before := _pending.size()
	for wire in profile.input_by_wire:
		if not (_context_mask & (1 << wire)):
			continue
		var binding := profile.input_by_wire[wire]
		if event.is_action_pressed(binding):
			if (
				not (_blocked & (1 << wire))
				and (not accept_press.is_valid() or accept_press.call(binding))
			):
				_pending.append(wire)
		elif event.is_action_released(binding):
			if _blocked & (1 << wire):
				_blocked &= ~(1 << wire)
			else:
				_pending.append(wire | ActorCommand.RELEASE)
	if _pending.size() == before:
		return false
	_events[_pending.size() - 1] = event
	return true


func view_event(index: int) -> InputEvent:
	return _frame_events.get(index)


func sample(actor: Node, sequence: int) -> ActorCommand:
	var command := super.sample(aim_source if aim_source else actor, sequence)
	if not active or _neutral:
		_neutral = false
		clear()
		command.held = 0
		command.edges.clear()
		command.move = Vector2.ZERO
		command.has_control = false
		return command
	command.held = sample_buttons(profile, _context_mask)
	_blocked &= command.held
	command.held &= ~_blocked
	command.move = _axes()
	command.edges = _pending
	_pending = PackedByteArray()
	_frame_events = _events
	_events = {}
	command.grip_mouse_look = _mouse_pending
	_mouse_pending = false
	return command


func _axes() -> Vector2:
	var wires := profile.action_wires
	if (
		not wires.has(&"movement_left")
		or not wires.has(&"movement_right")
		or not wires.has(&"movement_forward")
		or not wires.has(&"movement_backward")
	):
		return Vector2.ZERO
	var bindings := profile.input_by_wire
	var left := wires[&"movement_left"]
	var right := wires[&"movement_right"]
	var forward := wires[&"movement_forward"]
	var back := wires[&"movement_backward"]
	var axis_mask := (1 << left) | (1 << right) | (1 << forward) | (1 << back)
	if (_context_mask & axis_mask) != axis_mask:
		return Vector2.ZERO
	var axes := Input.get_vector(bindings[left], bindings[right], bindings[forward], bindings[back])
	if _blocked & (1 << (left if axes.x < 0 else right)):
		axes.x = 0
	if _blocked & (1 << (forward if axes.y < 0 else back)):
		axes.y = 0
	return axes


static func sample_buttons(layout: ResolvedProfile, mask: int) -> int:
	var buttons := 0
	for wire in layout.input_by_wire:
		if mask & (1 << wire) and Input.is_action_pressed(layout.input_by_wire[wire]):
			buttons |= 1 << wire
	return buttons
