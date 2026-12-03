extends GdUnitTestSuite

const Feedback := preload("res://addons/cogito/Networking/net_feedback.gd")


func test_partial_reordered_results_duplicate_ack_and_wrapped_command() -> void:
	var server := Feedback.new()
	var client := Feedback.new()
	var played := []
	var cancelled := []
	var ordered := []
	client.resolved.connect(func(row: Dictionary): ordered.append(row.serial))
	client.start(
		"shot/1", Feedback.Policy.TENTATIVE, played.append.bind("shot/1"), cancelled.append
	)
	client.start("reload/1", Feedback.Policy.WAIT, played.append.bind("reload/1"), cancelled.append)
	var shot := server.seal("shot/1", 0xffffffff, 91, "accepted", "")
	var reload := server.seal("reload/1", 0x100000000, 92, "rejected", "No reserve ammo")
	assert_that(server.seal("shot/1", 6, 95, "superseded", "Old request")).is_equal(shot)
	client.receive([reload, reload])
	assert_array(ordered).is_empty()
	client.receive([shot, reload])
	server.acknowledge(2)
	server.acknowledge(1)
	client.receive([shot])
	assert_array(ordered).contains_exactly([1, 2])
	assert_array(played).contains_exactly(["shot/1"])
	assert_array(cancelled).contains_exactly(["No reserve ammo"])
	assert_array(server.journal).is_empty()
	assert_dict(client.pending).is_empty()


func test_replay_timeout_and_scope_replacement() -> void:
	var client := Feedback.new()
	var played := []
	var cancelled := []
	var play := played.append.bind("fire")
	var replayed := client.start("shot/1", Feedback.Policy.TENTATIVE, play, cancelled.append, true)
	assert_bool(replayed).is_false()
	client.start("shot/1", Feedback.Policy.TENTATIVE, play, cancelled.append)
	client.expire(Time.get_ticks_msec() + Feedback.TIMEOUT_MS)
	client.confirm("shot/1")
	assert_bool(client.start("shot/1", Feedback.Policy.TENTATIVE, play)).is_false()
	client.start("seat/1", Feedback.Policy.WAIT, play, cancelled.append)
	client.clear("Life replaced")
	assert_array(cancelled).contains_exactly(["Timeout", "Life replaced"])
	assert_array(played).contains_exactly(["fire"])
	assert_dict(client.pending).is_empty()
