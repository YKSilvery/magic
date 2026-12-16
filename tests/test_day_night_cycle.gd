extends SceneTree

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failures += int(not ok)

func color_max_diff(a: Color, b: Color) -> float:
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))

func run() -> void:
	# 1. Standalone DayNightController progression, wraparound & continuity
	var dnc := DayNightController.new()
	root.add_child(dnc)

	check(is_equal_approx(dnc.time_of_day_hours, 8.5), "Default time_of_day_hours starts at 08:30")
	check(dnc.format_clock() == "08:30", "format_clock formats default 8.5 as 08:30")

	var sig_state := {"count": 0, "phase": ""}
	dnc.time_of_day_changed.connect(func(_h: float, phase: String):
		sig_state["count"] = int(sig_state["count"]) + 1
		sig_state["phase"] = phase
	)

	dnc.set_time_hours(8.0)
	dnc.tick(60.0, true)
	check(is_equal_approx(dnc.time_of_day_hours, 9.0), "tick(60.0, true) advances exactly 1.0 game hour")
	check(int(sig_state["count"]) >= 2 and String(sig_state["phase"]) == "上午",
		"time_of_day_changed emits with expected phase name")

	dnc.tick(60.0, false)
	check(is_equal_approx(dnc.time_of_day_hours, 9.0), "tick(60.0, false) does not advance when outdoor is false")

	dnc.set_paused(true)
	dnc.tick(60.0, true)
	check(is_equal_approx(dnc.time_of_day_hours, 9.0), "tick does not advance while paused")
	dnc.set_paused(false)

	dnc.set_time_scale(60.0)
	dnc.tick(1.0, true)
	check(is_equal_approx(dnc.time_of_day_hours, 10.0), "time_scale 60.0 advances 1.0 game hour per 1.0 real second")
	dnc.set_time_scale(1.0)

	# 24h wraparound
	dnc.set_time_hours(23.5)
	dnc.tick(60.0, true)
	check(is_equal_approx(dnc.time_of_day_hours, 0.5), "23.5 + 1.0h wraps smoothly to 0.5")
	dnc.add_time_hours(-1.0)
	check(is_equal_approx(dnc.time_of_day_hours, 23.5), "add_time_hours(-1.0) wraps backwards to 23.5")

	# Continuity across full 24h cycle (step = 0.25h, including wraparound 23.75 -> 0.0)
	for world_b_flag in [false, true]:
		dnc.set_world_context(world_b_flag)
		var max_energy_jump := 0.0
		var max_daylight_jump := 0.0
		var max_tint_jump := 0.0
		var max_sky_jump := 0.0
		var min_sun_dot := 1.0
		var steps := 96 # 24.0 / 0.25
		for i in range(steps):
			var h0 := float(i) * 0.25
			var h1 := fposmod(h0 + 0.25, 24.0)
			var s0 := dnc.sample_state(h0)
			var s1 := dnc.sample_state(h1)
			max_energy_jump = maxf(max_energy_jump, absf(float(s1["sun_energy"]) - float(s0["sun_energy"])))
			max_daylight_jump = maxf(max_daylight_jump, absf(float(s1["daylight"]) - float(s0["daylight"])))
			max_tint_jump = maxf(max_tint_jump, color_max_diff(s1["env_tint"] as Color, s0["env_tint"] as Color))
			max_sky_jump = maxf(max_sky_jump, color_max_diff(s1["sky_color"] as Color, s0["sky_color"] as Color))
			min_sun_dot = minf(min_sun_dot, (s0["sun_dir"] as Vector3).dot(s1["sun_dir"] as Vector3))
		var tag := "World B" if world_b_flag else "World A"
		check(max_energy_jump < 0.15, "%s continuity: sun_energy max 15m jump %.3f < 0.15" % [tag, max_energy_jump])
		check(max_daylight_jump < 0.18, "%s continuity: daylight max 15m jump %.3f < 0.18" % [tag, max_daylight_jump])
		check(max_tint_jump < 0.18, "%s continuity: env_tint max 15m jump %.3f < 0.18" % [tag, max_tint_jump])
		check(max_sky_jump < 0.18, "%s continuity: sky_color max 15m jump %.3f < 0.18" % [tag, max_sky_jump])
		check(min_sun_dot > 0.96, "%s continuity: sun_dir min 15m dot %.4f > 0.96" % [tag, min_sun_dot])

	# 2. parse_time_spec tests
	check(is_equal_approx(dnc.parse_time_spec("6.5"), 6.5), "parse_time_spec parses float '6.5'")
	check(is_equal_approx(dnc.parse_time_spec("0"), 0.0), "parse_time_spec parses '0'")
	check(is_equal_approx(dnc.parse_time_spec("24"), 0.0), "parse_time_spec wraps '24' to 0.0")
	check(is_equal_approx(dnc.parse_time_spec("05:45"), 5.75), "parse_time_spec parses '05:45'")
	check(is_equal_approx(dnc.parse_time_spec("18:30"), 18.5), "parse_time_spec parses '18:30'")
	check(is_equal_approx(dnc.parse_time_spec("dawn"), 5.75), "parse_time_spec parses 'dawn'")
	check(is_equal_approx(dnc.parse_time_spec("黎明"), 5.75), "parse_time_spec parses '黎明'")
	check(is_equal_approx(dnc.parse_time_spec("morning"), 7.25), "parse_time_spec parses 'morning'")
	check(is_equal_approx(dnc.parse_time_spec("清晨"), 7.25), "parse_time_spec parses '清晨'")
	check(is_equal_approx(dnc.parse_time_spec("noon"), 12.0), "parse_time_spec parses 'noon'")
	check(is_equal_approx(dnc.parse_time_spec("正午"), 12.0), "parse_time_spec parses '正午'")
	check(is_equal_approx(dnc.parse_time_spec("白天"), 12.0), "parse_time_spec parses '白天'")
	check(is_equal_approx(dnc.parse_time_spec("afternoon"), 15.0), "parse_time_spec parses 'afternoon'")
	check(is_equal_approx(dnc.parse_time_spec("午后"), 15.0), "parse_time_spec parses '午后'")
	check(is_equal_approx(dnc.parse_time_spec("golden"), 17.25), "parse_time_spec parses 'golden'")
	check(is_equal_approx(dnc.parse_time_spec("落日"), 17.25), "parse_time_spec parses '落日'")
	check(is_equal_approx(dnc.parse_time_spec("dusk"), 18.5), "parse_time_spec parses 'dusk'")
	check(is_equal_approx(dnc.parse_time_spec("sunset"), 18.5), "parse_time_spec parses 'sunset'")
	check(is_equal_approx(dnc.parse_time_spec("黄昏"), 18.5), "parse_time_spec parses '黄昏'")
	check(is_equal_approx(dnc.parse_time_spec("twilight"), 19.75), "parse_time_spec parses 'twilight'")
	check(is_equal_approx(dnc.parse_time_spec("暮色"), 19.75), "parse_time_spec parses '暮色'")
	check(is_equal_approx(dnc.parse_time_spec("night"), 21.5), "parse_time_spec parses 'night'")
	check(is_equal_approx(dnc.parse_time_spec("夜晚"), 21.5), "parse_time_spec parses '夜晚'")
	check(is_equal_approx(dnc.parse_time_spec("midnight"), 0.0), "parse_time_spec parses 'midnight'")
	check(is_equal_approx(dnc.parse_time_spec("深夜"), 0.0), "parse_time_spec parses '深夜'")
	check(dnc.parse_time_spec("") < 0.0, "parse_time_spec rejects empty string")
	check(dnc.parse_time_spec("invalid_preset") < 0.0, "parse_time_spec rejects unknown preset")
	check(dnc.parse_time_spec("-3") < 0.0, "parse_time_spec rejects negative float")
	check(dnc.parse_time_spec("25:00") < 0.0, "parse_time_spec rejects 25:00")
	check(dnc.parse_time_spec("12:60") < 0.0, "parse_time_spec rejects 12:60")
	dnc.free()

	# 3. Full GameRoot + Developer Console integration tests
	var game := preload("res://scenes/main.tscn").instantiate() as GameRoot
	root.add_child(game)

	check(game.day_night_controller != null, "GameRoot instantiates DayNightController")
	var console: CanvasLayer = game._developer_console
	check(console != null, "GameRoot exposes developer console")
	if console == null or game.day_night_controller == null:
		return

	var help_text: String = console.execute(PackedStringArray(["help"]))
	check(help_text.contains("time "), "help output documents time command")
	var top_candidates: PackedStringArray = console._completion_candidates(PackedStringArray())
	check(top_candidates.has("time"), "Autocomplete includes 'time'")
	var time_sub: PackedStringArray = console._completion_candidates(PackedStringArray(["time"]))
	check(time_sub.has("set") and time_sub.has("speed") and time_sub.has("pause") and time_sub.has("resume"),
		"Autocomplete for 'time' includes set/speed/pause/resume")
	var time_presets: PackedStringArray = console._completion_candidates(PackedStringArray(["time", "set"]))
	check(time_presets.has("dawn") and time_presets.has("dusk") and time_presets.has("night"),
		"Autocomplete for 'time set' includes presets")

	game.clock.world_time = 42.5
	game.clock.is_running = false
	var saved_world_time := game.clock.world_time

	var res_get: String = console.execute(PackedStringArray(["time", "get"]))
	check(res_get.contains("当前时间"), "time get reports current time")

	var res_dusk: String = console.execute(PackedStringArray(["time", "set", "dusk"]))
	check(res_dusk.contains("18:30") and res_dusk.contains("黄昏"), "time set dusk reports 18:30 (黄昏)")
	check(is_equal_approx(game.day_night_controller.time_of_day_hours, 18.5), "time set dusk updates hours to 18.5")

	var res_dawn: String = console.execute(PackedStringArray(["time", "set", "05:45"]))
	check(res_dawn.contains("05:45") and res_dawn.contains("黎明"), "time set 05:45 reports 05:45 (黎明)")
	check(is_equal_approx(game.day_night_controller.time_of_day_hours, 5.75), "time set 05:45 updates hours to 5.75")

	var res_speed: String = console.execute(PackedStringArray(["time", "speed", "60"]))
	check(res_speed.contains("60x"), "time speed 60 reports 60x")
	check(is_equal_approx(game.day_night_controller.time_scale, 60.0), "time speed 60 sets time_scale to 60.0")

	var res_add: String = console.execute(PackedStringArray(["time", "add", "2"]))
	check(res_add.contains("07:45"), "time add 2 advances 05:45 to 07:45")
	check(is_equal_approx(game.day_night_controller.time_of_day_hours, 7.75), "time add 2 updates hours to 7.75")

	var res_pause: String = console.execute(PackedStringArray(["time", "pause"]))
	check(res_pause.contains("暂停") and game.day_night_controller.paused, "time pause pauses day-night cycle")

	var res_resume: String = console.execute(PackedStringArray(["time", "resume"]))
	check(res_resume.contains("恢复") and not game.day_night_controller.paused, "time resume resumes day-night cycle")

	check(is_equal_approx(game.clock.world_time, saved_world_time),
		"SimulationClock.world_time is completely unaffected by time console commands")

	# Verify lighting & indoor override when entering Prep Lab
	console.execute(PackedStringArray(["time", "set", "midnight"]))
	var midnight_state := game.day_night_controller.sample_state(0.0)
	check(is_equal_approx(game.sun_light.light_energy, float(midnight_state["sun_energy"])),
		"Midnight applies moonlit sun_energy to DirectionalLight3D")
	var night_daylight_param: Variant = RenderingServer.global_shader_parameter_get("world_daylight")
	if night_daylight_param != null:
		check(is_equal_approx(float(night_daylight_param), 0.0), "Midnight sets world_daylight shader global to 0.0")

	game.enter_prep_lab(false)
	check(game.in_prep_lab and is_equal_approx(game.sun_light.light_energy, 1.15),
		"enter_prep_lab applies indoor lighting")
	var indoor_daylight_param: Variant = RenderingServer.global_shader_parameter_get("world_daylight")
	var indoor_tint_param: Variant = RenderingServer.global_shader_parameter_get("world_env_tint")
	if indoor_daylight_param != null:
		check(is_equal_approx(float(indoor_daylight_param), 1.0), "enter_prep_lab sets world_daylight override to 1.0")
	if indoor_tint_param is Color:
		check((indoor_tint_param as Color).is_equal_approx(Color.WHITE), "enter_prep_lab sets world_env_tint override to Color.WHITE")

	# Start through the prep lab's new-game signal, using a fixed world seed.
	game.lab_departure_dialog.new_game_requested.emit(34039)
	while game.is_generating_world:
		await process_frame
	var dnc_game := game.day_night_controller
	check(not game.in_prep_lab and dnc_game.format_clock() == "08:30", "A new exploration from the prep lab starts at 08:30")
	check(dnc_game.time_scale == 1.0 and not dnc_game.paused, "A new exploration restores the default daylight controls")

	console.execute(PackedStringArray(["time", "set", "day"]))
	check(console.execute(PackedStringArray(["spawn", "bat", "5", "9"])).begins_with("已生成"), "spawn bat succeeds in daylight")
	var daytime_bat := get_first_node_in_group("frost_bats") as FrostBat
	await physics_frame
	await physics_frame
	check(is_instance_valid(daytime_bat) and daytime_bat.mode == FrostBat.Mode.RETREAT, "Daytime command-spawned bat climbs away")
	console.execute(PackedStringArray(["time", "set", "night"]))
	check(console.execute(PackedStringArray(["spawn", "frost_bat", "6", "9"])).begins_with("已生成"), "The frost_bat alias succeeds at night")
	var nighttime_bat := get_nodes_in_group("frost_bats").back() as FrostBat
	await physics_frame
	await physics_frame
	check(is_instance_valid(nighttime_bat) and nighttime_bat.mode != FrostBat.Mode.RETREAT, "Command-spawned bat remains active at night")
	console.execute(PackedStringArray(["time", "set", "day"]))
	await physics_frame
	await physics_frame
	check(is_instance_valid(nighttime_bat) and nighttime_bat.mode == FrostBat.Mode.RETREAT, "time set day sends the night-spawned bat flying away")
	for _frame in 150:
		await physics_frame
	check(not is_instance_valid(daytime_bat) and not is_instance_valid(nighttime_bat), "Both bats despawn after their retreat")
	check(console.execute(PackedStringArray(["spawn", "night_bat", "5", "9"])).begins_with("已生成"), "spawn night_bat succeeds in daylight")
	var daytime_shadow := get_first_node_in_group("night_bats") as FrostBat
	await physics_frame
	await physics_frame
	check(is_instance_valid(daytime_shadow) and daytime_shadow.mode == FrostBat.Mode.RETREAT, "Daytime night_bat flies away")
	console.execute(PackedStringArray(["time", "set", "night"]))
	check(console.execute(PackedStringArray(["spawn", "shadow_bat", "6", "9"])).begins_with("已生成"), "spawn shadow_bat succeeds at night")
	var nighttime_shadow := get_nodes_in_group("night_bats").back() as FrostBat
	await physics_frame
	await physics_frame
	check(is_instance_valid(nighttime_shadow) and nighttime_shadow.mode != FrostBat.Mode.RETREAT, "shadow_bat remains at night")
	console.execute(PackedStringArray(["time", "set", "day"]))
	await physics_frame
	await physics_frame
	check(is_instance_valid(nighttime_shadow) and nighttime_shadow.mode == FrostBat.Mode.RETREAT, "time set day sends shadow_bat flying away")
	for _frame in 150:
		await physics_frame
	check(not is_instance_valid(daytime_shadow) and not is_instance_valid(nighttime_shadow), "Both dark bat aliases despawn after flying away")

	console.execute(PackedStringArray(["time", "set", "night"]))
	console.execute(PackedStringArray(["time", "speed", "30"]))
	console.execute(PackedStringArray(["time", "pause"]))
	game.slime_stats.apply_damage(game.slime_stats.mass, true, "test")
	check(game.slime_stats.is_dead and not game.clock.is_running and dnc_game.format_clock() == "21:30",
		"Solo death freezes the run without resetting its time")
	for _frame in 5:
		if game.in_prep_lab:
			break
		await process_frame
	check(game.in_prep_lab and game.clock.world_time == 0.0 and game.clock.total_time == 0.0,
		"Solo death automatically returns to the prep lab and resets exploration timers")
	check(dnc_game.format_clock() == "08:30" and dnc_game.time_scale == 1.0 and not dnc_game.paused,
		"Returning after death resets the daylight time, speed and pause state")
	var returned_lab := game.prep_lab
	await process_frame
	check(game.prep_lab == returned_lab, "Death creates the prep lab only once")
	game.lab_departure_dialog.new_game_requested.emit(34039)
	while game.is_generating_world:
		await process_frame
	check(not game.in_prep_lab and dnc_game.format_clock() == "08:30" and game.clock.is_running,
		"Starting again after death resumes both clocks from the default morning")

	# 7. Smooth continuous sun rotation, single-cascade ortho shadow & distance preservation
	var q_sun := DirectionalLight3D.new()
	q_sun.directional_shadow_max_distance = 63.5
	var q_env := WorldEnvironment.new()
	q_env.environment = Environment.new()
	var q_ctrl := DayNightController.new()
	q_ctrl.setup(q_sun, q_env)
	q_ctrl.set_time_hours(10.0)
	check(q_sun.directional_shadow_mode == DirectionalLight3D.SHADOW_ORTHOGONAL, "setup configures SHADOW_ORTHOGONAL for stable pixel shadows")
	check(is_equal_approx(q_sun.directional_shadow_max_distance, 63.5), "apply_current_lighting preserves CameraRig directional_shadow_max_distance")
	var rot_initial := q_sun.rotation_degrees
	# Default continuous mode advances smoothly on small ticks
	q_ctrl.tick(2.0, true)
	check(not q_sun.rotation_degrees.is_equal_approx(rot_initial), "Default continuous sun rotation moves smoothly on small ticks")
	# Optional quantization still works when sun_angle_step_deg > 0
	q_ctrl.sun_angle_step_deg = 2.0
	q_ctrl.set_time_hours(10.0)
	var q_rot := q_sun.rotation_degrees
	check(
		absf(q_rot.x - snappedf(q_rot.x, 2.0)) < 0.01
		and absf(q_rot.y - snappedf(q_rot.y, 2.0)) < 0.01,
		"Optional sun_angle_step_deg quantizes sun rotation cleanly"
	)
	q_ctrl.tick(0.5, true)
	check(q_sun.rotation_degrees.is_equal_approx(q_rot), "Optional quantization locks rotation on sub-step ticks")
	q_ctrl.free()
	q_sun.free()
	q_env.free()

	game.free()
	print("Total failures: ", failures)
	quit(0 if failures == 0 else 1)
