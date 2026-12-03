class_name StubWorldLedger
extends Node

signal entry_committed

var journal: StubSessionJournal
var events: Array[String] = []
var commits := 0


func bind_context(world: WorldContext, role: String) -> void:
	journal = world.session.service("quest.journal.entries", role) as StubSessionJournal


func commit_entry() -> void:
	commits += 1
	journal.commit_entry()
	entry_committed.emit()
