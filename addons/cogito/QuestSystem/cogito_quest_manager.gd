extends Node

# Signals for sending UI hints to the player
# Emitted when a quest gets added to the active quests group
signal quest_activated(quest: CogitoQuest)
# Emitted when a quests gets updated (used for the quest counter)
signal quest_updated(quest: CogitoQuest)
# Emitted when a quest gets completed / moved to the completed quests group.
signal quest_completed(quest: CogitoQuest)
# Emitted when a quest gets moved to the failed quests group.
signal quest_failed(quest: CogitoQuest)

const STATE := CogitoQuest.QuestState
const AvailableQuests = preload("./QuestGroups/available_quests_group.gd")
const ActiveQuests = preload("./QuestGroups/active_quests_group.gd")
const CompletedQuests = preload("./QuestGroups/completed_quests_group.gd")
const FailedQuests = preload("./QuestGroups/failed_quests_group.gd")

var available: AvailableQuests = AvailableQuests.new("Available")
var active: ActiveQuests = ActiveQuests.new("Active")
var completed: CompletedQuests = CompletedQuests.new("Completed")
var failed: FailedQuests = FailedQuests.new("Failed")

var quest_audio_volume_db: float = -9

# Definitions can be shared by several levels. Keep authored values, including hidden objectives.
var _quest_defaults: Dictionary[CogitoQuest, Dictionary] = {}
var _objective_defaults: Dictionary[CogitoQuestObjective, CogitoQuestObjective.ObjectiveState] = {}


func remember_defaults(quest: CogitoQuest) -> void:
	if _quest_defaults.has(quest):
		return
	_quest_defaults[quest] = {"state": quest.quest_state, "description": quest.quest_description}
	for objective in quest.quest_objectives:
		if objective and not _objective_defaults.has(objective):
			_objective_defaults[objective] = objective.objective_state


## Recover authored defaults even if an offline game already used the cached definition.
func initial_objective_state(
	objective: CogitoQuestObjective
) -> CogitoQuestObjective.ObjectiveState:
	return _objective_defaults.get(objective, objective.objective_state)


func reset_playthrough() -> void:
	if CogitoNet.is_online():
		return
	available.clear_group()
	_clear_progress()


func _clear_progress() -> void:
	for quest: CogitoQuest in _quest_defaults:
		quest.quest_state = _quest_defaults[quest].state
		quest.quest_description = _quest_defaults[quest].description
	for objective: CogitoQuestObjective in _objective_defaults:
		objective.objective_state = _objective_defaults[objective]
	_quest_defaults.clear()
	_objective_defaults.clear()
	for group: CogitoQuestGroup in [active, completed, failed]:
		group.clear_group()


## Install all groups before objective conditions can read the world or inventory.
func restore_quests(state: CogitoPlayerState) -> void:
	if CogitoNet.is_online():
		return
	_clear_progress()
	for quest in state.player_active_quests:
		if quest:
			quest.start(true)
			active.add_quest(quest)
			if (
				"quest_counter" in quest
				and state.player_active_quest_progression.has(quest.quest_name)
			):
				quest.set("quest_counter", state.player_active_quest_progression[quest.quest_name])
	for quest in state.player_completed_quests:
		if quest:
			quest.complete(true)
			completed.add_quest(quest)
	for quest in state.player_failed_quests:
		if quest:
			quest.failed(true)
			failed.add_quest(quest)
	var flags := state.world_dictionary.duplicate(true)
	CogitoSceneManager._current_world_dict.clear()
	CogitoSceneManager._current_world_dict.merge(flags)
	for quest: CogitoQuest in active.quests + completed.quests + failed.quests:
		available.remove_quest(quest)
		quest.restore_objectives(state.quest_objective_states.get(quest, {}), flags)


func _init() -> void:
	# Adding quest groups
	add_child(available)
	add_child(active)
	add_child(completed)
	add_child(failed)


## Starts a given quest by calling its start() method and moving it to the active group
func start_quest(quest: CogitoQuest, subject_id := "") -> CogitoQuest:
	if CogitoNet.player_world:
		CogitoNet.player_world.quests.advance(
			quest, CogitoQuestUpdater.UpdateType.START, [], subject_id
		)
		return quest
	assert(quest != null)

	if active.is_quest_inside(quest):
		CogitoGlobals.debug_log(true, "QuestManager.gd", quest.quest_name + " is already active.")
		return quest
	if completed.is_quest_inside(quest):
		CogitoGlobals.debug_log(
			true, "QuestManager.gd", quest.quest_name + " is already completed."
		)
		return quest
	if failed.is_quest_inside(quest):
		CogitoGlobals.debug_log(true, "QuestManager.gd", quest.quest_name + " was already failed.")
		return quest

	#Add the quest to the actives quests group
	available.remove_quest(quest)
	active.add_quest(quest)
	quest_activated.emit(quest)

	quest.start()
	CogitoAudio.play_sound(CogitoGlobals.cogito_settings.quest_start_sound, quest_audio_volume_db)
	CogitoGlobals.debug_log(
		true, "QuestManager.gd", "Quest " + quest.quest_name + " has been started."
	)
	return quest


## Moves a quest to the completed group. Quest needs to be active to be completed.
func complete_quest(quest: CogitoQuest, subject_id := "") -> CogitoQuest:
	if CogitoNet.player_world:
		CogitoNet.player_world.quests.advance(
			quest, CogitoQuestUpdater.UpdateType.COMPLETE, [], subject_id
		)
		return quest
	if not active.is_quest_inside(quest):
		return quest

	if quest.quest_state != CogitoQuest.QuestState.COMPLETED:
		return quest

	quest.complete()

	active.remove_quest(quest)
	completed.add_quest(quest)

	quest_completed.emit(quest)
	CogitoAudio.play_sound(
		CogitoGlobals.cogito_settings.quest_complete_sound, quest_audio_volume_db
	)
	return quest


## Moves a quest to the failed group. Quest needs to be active to be completed.
func fail_quest(quest: CogitoQuest, subject_id := "") -> CogitoQuest:
	if CogitoNet.player_world:
		CogitoNet.player_world.quests.advance(
			quest, CogitoQuestUpdater.UpdateType.FAIL, [], subject_id
		)
		return quest
	if not active.is_quest_inside(quest):
		return quest

	quest.failed()

	active.remove_quest(quest)
	failed.add_quest(quest)

	quest_failed.emit(quest)
	CogitoAudio.play_sound(CogitoGlobals.cogito_settings.quest_failed_sound, quest_audio_volume_db)
	return quest


## Updates the quest state with an optional world flag added to the world state. Quest needs to be
## active.
func update_quest(quest: CogitoQuest, flags: Array[WorldFlag], subject_id := "") -> CogitoQuest:
	if CogitoNet.player_world:
		CogitoNet.player_world.quests.advance(
			quest, CogitoQuestUpdater.UpdateType.UPDATE, flags, subject_id
		)
		return quest
	if not active.is_quest_inside(quest):
		return quest

	var world_state = CogitoSceneManager._current_world_dict
	for flag in flags:
		if not world_state.has(flag.flag_name):
			world_state.set(flag.flag_name, flag.value)
		else:
			# If the value is numeric, combine the existing value
			var value = flag.value
			var set_value = (
				value if value is bool else world_state[flag.flag_name] as int + value as int
			)
			world_state.set(flag.flag_name, set_value)

	var quest_state = quest.update()
	if quest_state == CogitoQuest.QuestState.COMPLETED:
		complete_quest(quest)
	elif quest_state == CogitoQuest.QuestState.FAILED:
		fail_quest(quest)
	else:
		quest_updated.emit(quest)

	return quest


## Functions to get a list of quests from each group
func get_available_quests() -> Array[CogitoQuest]:
	return available.quests


func get_active_quests(subject_id := "") -> Array[CogitoQuest]:
	if CogitoNet.player_world:
		return CogitoNet.player_world.quests.authority_entries(STATE.ACTIVE, subject_id)
	return active.quests


func get_completed_quests(subject_id := "") -> Array[CogitoQuest]:
	if CogitoNet.player_world:
		return CogitoNet.player_world.quests.authority_entries(STATE.COMPLETED, subject_id)
	return completed.quests


func get_failed_quests(subject_id := "") -> Array[CogitoQuest]:
	if CogitoNet.player_world:
		return CogitoNet.player_world.quests.authority_entries(STATE.FAILED, subject_id)
	return failed.quests


## Gets a quest that's neither in the active, completed or failed groups
func is_quest_available(quest: CogitoQuest, subject_id := "") -> bool:
	if CogitoNet.player_world:
		return CogitoNet.player_world.quests.state_of(quest, subject_id) == STATE.NOT_STARTED
	if not (
		active.is_quest_inside(quest)
		or completed.is_quest_inside(quest)
		or failed.is_quest_inside(quest)
	):
		return true
	return false


## Checks if a quest is currently in the active group.
func is_quest_active(quest: CogitoQuest, subject_id := "") -> bool:
	if CogitoNet.player_world:
		return CogitoNet.player_world.quests.state_of(quest, subject_id) == STATE.ACTIVE
	if active.is_quest_inside(quest):
		return true
	return false


## Checks if a quest is currently in the completed group.
func is_quest_completed(quest: CogitoQuest, subject_id := "") -> bool:
	if CogitoNet.player_world:
		return CogitoNet.player_world.quests.state_of(quest, subject_id) == STATE.COMPLETED
	if completed.is_quest_inside(quest):
		return true
	return false


## Checks if a quest is in a given group. Given group name string needs to match child node name (as
## added in _ready)
func is_quest_in_group(quest: CogitoQuest, group_name: String, subject_id := "") -> bool:
	if CogitoNet.player_world:
		return _ledger_in_group(
			CogitoNet.player_world.quests.state_of(quest, subject_id), group_name
		)
	if group_name.is_empty():
		for group in get_children():
			if group.is_quest_inside(quest):
				return true
		return false

	var group := get_node(group_name)
	if group.is_quest_inside(quest):
		return true
	return false


## Online group membership derived from a ledger state; an empty name means any started group.
func _ledger_in_group(state: int, group_name: String) -> bool:
	if group_name.is_empty():
		return state != STATE.NOT_STARTED
	if group_name == "Available":
		return state == STATE.NOT_STARTED
	var group_names := ["NotStarted", "Active", "Completed", "Failed"]
	return group_names[state] == group_name


## Force moves a quest to a group.
func move_quest_to_group(quest: CogitoQuest, old_group: String, new_group: String) -> CogitoQuest:
	if CogitoNet.is_online():
		return quest
	if old_group == new_group:
		return

	var old_group_instance: CogitoQuestGroup = get_node_or_null(old_group)
	var new_group_instance: CogitoQuestGroup = get_node_or_null(new_group)

	assert(old_group_instance != null or new_group_instance != null)

	old_group_instance.quests.erase(quest)
	new_group_instance.quests.append(quest)

	return quest


## Clears a group. Given group name string needs to match child node name (as added in _ready)
func reset_group(group_name: String) -> void:
	if CogitoNet.is_online():
		return
	if group_name.is_empty():
		for group in get_children():
			group.reset()
		return

	var group := get_node(group_name)
	group.clear_group()
	return

## Extra QuestManager methods that are currently not really needed.
#func quests_as_dict() -> Dictionary:
#var quest_dict: Dictionary = {}
#
#for group in get_children():
#quest_dict[group.name.to_lower()] = group.get_ids_from_quests()
#
#return quest_dict
#
#
#func dict_to_quests(dict: Dictionary, quests: Array[CogitoQuest]) -> void:
#for group in get_children():
#
## Make sure to iterate only for available pools
#if !dict.has(group.name.to_lower()): continue
#
## Match quest with their ids and insert them into the quest pool
#var quest_with_id: Dictionary = {}
#var group_ids: Array[int]
#group_ids.append_array(dict[group.name.to_lower()])
#for quest in quests:
#if quest.id in group_ids:
#group.add_quest(quest)
#quests.erase(quest)
#
#
#func serialize_quests(group: String) -> Dictionary:
#var group_node: CogitoQuestGroup = get_node_or_null(group)
#
#if group_node == null: return {}
#
#var quest_dictionary: Dictionary = {}
#for quests in group_node.quests:
#var quest_data: Dictionary
#for name in quests.get_script().get_script_property_list():
#
## Filter only defined properties
#if name.usage & PROPERTY_USAGE_STORAGE or name.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
#quest_data[name["name"]] = quests.get(name["name"])
#
#quest_data.erase("id")
#quest_dictionary[quests.id] = quest_data
#
#return quest_dictionary
