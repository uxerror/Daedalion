class_name ActiveQuestsGroup

extends CogitoQuestGroup


func update_quest(quest_id: int) -> void:
	var quest: CogitoQuest = get_quest_from_id(quest_id)

	quest.update()
