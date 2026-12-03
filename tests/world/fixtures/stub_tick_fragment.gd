class_name StubTickFragment
extends Node3D

@export var label: String

var ledger: StubWorldLedger
var journal: StubSessionJournal
var role: String
var bound_before_attachment: bool
var last_delta: float
var placement: String
var confirmed := 0


func bind_context(entity: EntityContext, execution_role: String) -> void:
	role = execution_role
	placement = entity.entity_id
	ledger = entity.world.service("inventory.stock.entries", role) as StubWorldLedger
	journal = entity.session.service("quest.journal.entries", role) as StubSessionJournal
	ledger.entry_committed.connect(_on_entry_committed)
	bound_before_attachment = get_parent() == null and ledger != null and journal != null


func tick_input(_tick: int, delta: float) -> void:
	last_delta = delta
	_record("input")


func tick_probes(_tick: int, _delta: float) -> void:
	_record("probes")


func tick_mode(_tick: int, _delta: float) -> void:
	_record("mode")


func tick_integrate(_tick: int, _delta: float) -> void:
	_record("integrate")


func tick_contacts(_tick: int, _delta: float) -> void:
	_record("contacts")


func tick_commit(_tick: int, _delta: float) -> void:
	_record("commit")
	ledger.commit_entry()


func tick_present(_tick: int, _delta: float) -> void:
	_record("present")


func _record(phase: String) -> void:
	ledger.events.append("/".join([phase, label, placement]))


func _on_entry_committed() -> void:
	confirmed += 1
