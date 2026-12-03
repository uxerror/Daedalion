extends RefCounted
## One owner and pose revision. Reliable results and checkpoint repair share a serial space.

signal cancelled(key: String, reason: String)
signal committed(record: Dictionary)
signal resolved(record: Dictionary)

enum Policy { WAIT, TENTATIVE }

const LIMIT := 128
const TIMEOUT_MS := 3000

var issued := 0
var delivered := 0
var journal: Array[Dictionary] = []
var pending := {}
var _buffer := {}
var _started := {}
var _retired := {}
var _issued_keys := {}


## Live input only. Every tentative presenter supplies its own reversible cleanup.
func start(
	key: String, policy: Policy, play := Callable(), stop := Callable(), replay := false
) -> bool:
	var slash := key.rfind("/")
	var domain := key.left(slash)
	var number := key.substr(slash + 1)
	if slash <= 0 or not number.is_valid_int():
		return false
	if (
		replay
		or _started.has(key)
		or pending.has(key)
		or number.to_int() <= int(_retired.get(domain, -1))
	):
		return false
	_started[key] = domain
	if _started.size() > LIMIT:
		var oldest: String = _started.keys()[0]
		var lane: String = _started[oldest]
		var serial := oldest.get_slice("/", oldest.get_slice_count("/") - 1).to_int()
		_retired[lane] = maxi(serial, _retired.get(lane, -1))
		_started.erase(oldest)
	pending[key] = {"policy": policy, "play": play, "stop": stop, "time": Time.get_ticks_msec()}
	if policy == Policy.TENTATIVE and play.is_valid():
		play.call()
	return true


func confirm(key: String) -> void:
	var effect: Dictionary = pending.get(key, {})
	pending.erase(key)
	if effect.get("policy") == Policy.WAIT and effect.play.is_valid():
		effect.play.call()


func cancel(key: String, reason: String) -> void:
	var effect: Dictionary = pending.get(key, {})
	pending.erase(key)
	if not effect.is_empty():
		cancelled.emit(key, reason)
	if effect.has("stop") and effect.stop.is_valid():
		effect.stop.call(reason)


func expire(now: int) -> void:
	for key: String in pending.keys():
		if now - pending[key].time >= TIMEOUT_MS:
			cancel(key, "Timeout")


func has_result(key: String) -> bool:
	return _issued_keys.has(key)


## An exact retry returns the original serial, sequence and decision.
func seal(key: String, sequence: int, tick: int, status: String, reason: String) -> Dictionary:
	if _issued_keys.has(key):
		return _issued_keys[key]
	issued += 1
	var row := {
		"id": key,
		"serial": issued,
		"sequence": sequence,
		"tick": tick,
		"status": status,
		"reason": reason
	}
	_issued_keys[key] = row
	if _issued_keys.size() > LIMIT:
		_issued_keys.erase(_issued_keys.keys()[0])
	journal.append(row)
	committed.emit(row)
	if journal.size() > LIMIT:
		journal.pop_front()
	return row


func acknowledge(serial: int) -> void:
	while not journal.is_empty() and journal.front().serial <= serial:
		journal.pop_front()


## The reliable original fills any hole left by independently delivered private pose batches.
func receive(rows: Array) -> void:
	for row: Dictionary in rows:
		if row.serial > delivered and row.serial <= delivered + LIMIT:
			_buffer[row.serial] = row
			_drain()


func _drain() -> void:
	while _buffer.has(delivered + 1):
		delivered += 1
		var row: Dictionary = _buffer[delivered]
		_buffer.erase(delivered)
		if row.status == "accepted":
			confirm(row.id)
		else:
			cancel(row.id, row.reason)
		resolved.emit(row)


func cancel_all(reason: String) -> void:
	for key: String in pending.keys():
		cancel(key, reason)


func replace_pose(confirmed_key := "") -> void:
	if confirmed_key:
		confirm(confirmed_key)
	clear("Pose replaced")


func clear(reason: String) -> void:
	cancel_all(reason)
	_retired.clear()
	_started.clear()
	_buffer.clear()
	_issued_keys.clear()
	journal.clear()
	issued = 0
	delivered = 0
