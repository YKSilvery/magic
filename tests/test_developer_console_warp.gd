extends SceneTree

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failures += int(not ok)

func settle(count: int = 3) -> void:
	for i in count:
		await physics_frame
	await process_frame

func wait_for_world_generation(game: GameRoot, label: String) -> void:
	check(game.is_generating_world, "%s enters is_generating_world state" % label)
	check(game.loading_screen != null and game.loading_screen.visible, "%s displays WorldLoadingScreen" % label)
	var started_ms := Time.get_ticks_msec()
	while game.is_generating_world and Time.get_ticks_msec() - started_ms < 60000:
		await process_frame
	check(not game.is_generating_world, "%s clears is_generating_world after completion" % label)
	check(game.loading_screen != null and not game.loading_screen.visible, "%s hides WorldLoadingScreen after completion" % label)
	await settle(2)

func run() -> void:
	var game := preload("res://scenes/main.tscn").instantiate() as GameRoot
	root.add_child(game)
	await settle(2)
	while game.is_generating_world:
		await process_frame

	var console: CanvasLayer = game._developer_console
	check(console != null, "GameRoot exposes developer console in debug builds")
	if console == null:
		quit(1)
		return

	# 1. Help & autocomplete checks
	var help_text: String = console.execute(PackedStringArray(["help"]))
	check(help_text.contains("warp <层级>"), "help output documents warp command")
	var top_candidates: PackedStringArray = console._completion_candidates(PackedStringArray())
	check(top_candidates.has("warp") and top_candidates.has("layer") and top_candidates.has("goto_layer"),
		"Autocomplete includes warp, layer, and goto_layer")
	var warp_args: PackedStringArray = console._completion_candidates(PackedStringArray(["warp"]))
	check(warp_args.has("1") and warp_args.has("2"), "Autocomplete for warp suggests layer 1 and 2")

	# 2. Invalid argument error handling
	var before_def := game.world_controller.get_current_world_def()
	var before_seed := before_def.world_seed if before_def != null else 0
	var err_no_arg: String = console.execute(PackedStringArray(["warp"]))
	check(err_no_arg.contains("用法"), "warp with no args returns usage error")
	var err_zero: String = console.execute(PackedStringArray(["warp", "0"]))
	check(err_zero.contains("大于等于 1"), "warp 0 returns layer range error")
	var err_neg: String = console.execute(PackedStringArray(["warp", "-2"]))
	check(err_neg.contains("大于等于 1"), "warp -2 returns layer range error")
	var err_alpha: String = console.execute(PackedStringArray(["warp", "abc"]))
	check(err_alpha.contains("大于等于 1"), "warp abc returns layer integer error")
	var err_seed: String = console.execute(PackedStringArray(["warp", "2", "not_a_seed"]))
	check(err_seed.contains("正整数"), "warp 2 not_a_seed returns seed error")
	var err_seed_zero: String = console.execute(PackedStringArray(["warp", "2", "0"]))
	check(err_seed_zero.contains("正整数"), "warp 2 0 returns seed error")
	var err_extra: String = console.execute(PackedStringArray(["warp", "2", "12345", "extra"]))
	check(err_extra.contains("用法"), "warp with too many args returns usage error")
	check(game.world_controller.get_current_world_def().world_seed == before_seed,
		"Invalid warp commands do not modify active world")

	# 3. Force warp to Layer 2 with 0 fuel AND player outside ship
	console.execute(PackedStringArray(["time", "set", "night"]))
	console.execute(PackedStringArray(["time", "pause"]))
	game.persistent_base.core_fuel_units = 0.0
	game.player.reset_position(Vector3(24.0, 0.5, 24.0))
	await settle(2)
	var normal_check := game.warp_controller.can_start_warp()
	check(not bool(normal_check.get("ok", true)), "Normal warp is blocked without fuel and outside ship")

	console._open()
	check(console.visible, "Developer console opens before warp 2")
	var res_l2: String = console.execute(PackedStringArray(["warp", "2", "246810"]))
	check(not console.visible, "warp 2 closes developer console before showing loading screen")
	await wait_for_world_generation(game, "warp 2")
	var def_l2 := game.world_controller.get_current_world_def()
	check(res_l2.contains("第 2 层") and res_l2.contains("world_b") and res_l2.contains("246810"),
		"warp 2 246810 prints confirmation with layer, id, and seed")
	check(def_l2 != null and def_l2.layer == 2 and def_l2.id == "world_b" and def_l2.world_seed == 246810,
		"warp 2 loads world_b at layer 2 with requested seed")
	check(RecipeUnlockManager.current_layer == 2, "RecipeUnlockManager.current_layer updated to 2")
	check(game.player.global_position.distance_to(Vector3(0.0, 0.15, 0.8)) < 0.75,
		"Player placed safely at ship spawn after warp 2")
	check(is_equal_approx(game.collapse_controller.current_radius, def_l2.collapse_r0),
		"Collapse controller radius reset for Layer 2")
	check(not game.warp_controller.is_warping, "WarpController is not stuck in warping state")
	check(game.day_night_controller.format_clock() == "21:30" and game.day_night_controller.paused,
		"An in-run layer transfer preserves daylight time and controls")

	# 4. Force warp back to Layer 1 via alias `layer 1` (again outside ship & 0 fuel)
	game.persistent_base.core_fuel_units = 0.0
	game.player.reset_position(Vector3(-20.0, 0.5, 18.0))
	await settle(2)
	var res_l1: String = console.execute(PackedStringArray(["layer", "1", "135791"]))
	await wait_for_world_generation(game, "layer 1")
	var def_l1 := game.world_controller.get_current_world_def()
	check(res_l1.contains("第 1 层") and res_l1.contains("world_a") and res_l1.contains("135791"),
		"layer 1 135791 prints confirmation with layer, id, and seed")
	check(def_l1 != null and def_l1.layer == 1 and def_l1.id == "world_a" and def_l1.world_seed == 135791,
		"layer 1 loads world_a at layer 1 with requested seed")
	check(RecipeUnlockManager.current_layer == 1, "RecipeUnlockManager.current_layer updated to 1")
	check(game.player.global_position.distance_to(Vector3(0.0, 0.15, 0.8)) < 0.75,
		"Player placed safely at ship spawn after layer 1")

	# 5. Force warp to Layer 3 via alias `goto_layer 3`
	var res_l3: String = console.execute(PackedStringArray(["goto_layer", "3", "333333"]))
	await wait_for_world_generation(game, "goto_layer 3")
	var def_l3 := game.world_controller.get_current_world_def()
	check(res_l3.contains("第 3 层") and def_l3 != null and def_l3.layer == 3 and def_l3.id == "world_b" and def_l3.world_seed == 333333,
		"goto_layer 3 loads world_b with layer == 3 and requested seed")
	check(RecipeUnlockManager.current_layer == 3, "RecipeUnlockManager.current_layer updated to 3")

	# 6. Force warp directly from Prep Lab into Layer 2
	game.enter_prep_lab(false)
	await settle(2)
	check(game.in_prep_lab and game.prep_lab != null, "Entered Prep Lab successfully")
	console.execute(PackedStringArray(["time", "set", "night"]))
	console.execute(PackedStringArray(["time", "pause"]))
	var res_lab: String = console.execute(PackedStringArray(["warp", "2", "555555"]))
	await wait_for_world_generation(game, "warp 2 from Prep Lab")
	var def_lab := game.world_controller.get_current_world_def()
	check(not game.in_prep_lab and game.prep_lab == null, "warp from Prep Lab cleanly exits Prep Lab")
	check(res_lab.contains("第 2 层") and def_lab != null and def_lab.layer == 2 and def_lab.id == "world_b" and def_lab.world_seed == 555555,
		"warp 2 from Prep Lab loads world_b layer 2")
	check(game.clock.is_running, "Simulation clock is running after warping out of Prep Lab")
	check(game.day_night_controller.format_clock() == "08:30" and not game.day_night_controller.paused,
		"Warping out of the Prep Lab starts a fresh daylight cycle")
	check(game.player.global_position.distance_to(Vector3(0.0, 0.15, 0.8)) < 0.75,
		"Player placed safely at ship spawn after warping out of Prep Lab")

	console.execute(PackedStringArray(["warp", "1", "555556"]))
	check(game.is_generating_world, "Layer transfer is underway before lethal damage")
	game.slime_stats.apply_damage(game.slime_stats.mass, true, "test")
	check(not game.in_prep_lab, "Lethal damage does not tear down a world during generation")
	var death_wait_started := Time.get_ticks_msec()
	while not game.in_prep_lab and Time.get_ticks_msec() - death_wait_started < 60000:
		await process_frame
	check(game.in_prep_lab and not game.is_generating_world and not game.loading_screen.visible,
		"After generation finishes, the pending death automatically returns to the prep lab")

	print("Total failures: ", failures)
	quit(0 if failures == 0 else 1)
