extends GdUnitTestSuite

const Config := preload("res://addons/cogito/Networking/net_config.gd")
const History := preload("res://addons/cogito/Networking/net_hit_history.gd")


func test_rewind_switch_and_cli() -> void:
	var config := Config.server_config({}, false)
	assert_bool(config.has("lag_compensation")).is_true()
	(
		assert_bool(Config.parse_cli(["--lag-compensation", "false"]).get("lag_compensation", true))
		. is_false()
	)
	assert_bool(Config.parse_cli(["--lag-compensation", "yes"]).has("reason")).is_true()


func test_max_rewind_setting() -> void:
	assert_int(Config.server_config({}, false).max_rewind_ms).is_equal(200)
	assert_int(Config.parse_cli(["--max-rewind-ms", "350"]).max_rewind_ms).is_equal(350)
	assert_bool(Config.parse_cli(["--max-rewind-ms", "1001"]).has("reason")).is_true()
	assert_bool(Config.parse_cli(["--max-rewind-ms", "fast"]).has("reason")).is_true()
	# At RTT 150 ms the real view is about 18 ticks old: clamped at 200 ms, accepted at 350 ms.
	var hint := 100.0 - (0.1 + 0.15) * 60 - 2
	var short := History.view_time(100, 60, hint, 0.15, 2, 0, false, 98)
	assert_str(short.reason).is_equal("too_old")
	assert_float(short.tick).is_equal(88.0)
	var long := History.view_time(100, 60, hint, 0.15, 2, 0, false, 98, 0.35)
	assert_str(long.reason).is_equal("accepted")
	assert_float(long.tick).is_equal(hint)


func test_view_tick_matrix() -> void:
	var service := History as GDScript
	assert_object(service).is_not_null()
	if not service:
		return
	for trial in [
		[89.5, 0.05, false, 89.5, "accepted"],
		[101.0, 0.05, false, 89.0, "future"],
		[92.0, 0.05, false, 89.0, "implausible"],
		[72.0, 0.05, false, 89.0, "too_old"],
		[-1.0, 0.15, false, 88.0, "window"],
		[92.0, 0.05, true, 89.0, "automatic"],
	]:
		var accepted: Dictionary = service.view_time(
			100, 60, trial[0], trial[1], 2, 0, trial[2], 98
		)
		assert_float(accepted.tick).is_equal(trial[3])
		assert_str(accepted.reason).is_equal(trial[4])
