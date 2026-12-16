extends SceneTree

const TutorialDialogScript := preload("res://scripts/ui/tutorial_dialog.gd")
const MainScene := preload("res://scenes/main.tscn")

var _failures: Array[String] = []


func _assert(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)
		push_error("FAIL: " + msg)
	else:
		print("PASS: " + msg)


func _initialize() -> void:
	call_deferred("_run_tests")


func _run_tests() -> void:
	await _test_tutorial_dialog_typewriter()
	await _test_prep_lab_tutorial_flow()

	print("=== PrepLab Tutorial Test Summary: %d failure(s) ===" % _failures.size())
	if _failures.is_empty():
		quit(0)
	else:
		for f in _failures:
			print("  - " + f)
		quit(1)


func _test_tutorial_dialog_typewriter() -> void:
	var dlg: PanelContainer = TutorialDialogScript.new()
	dlg.dialog_width = 320.0
	dlg.chars_per_sec = 40.0
	root.add_child(dlg)
	await process_frame

	var long_text := "欢迎来到外勤实操教程！这是一段比较长的多行引导文字，用来验证打字机逐字弹出时，对话框能够自动换行并且随着文字增多平滑撑高自己的高度，同时不会受到 Shift 键展开逻辑干扰。"
	dlg.show_message("测试标题", long_text, "教程 1/7", Color("#8fe6c4"), false)
	dlg.set_checkpoints([
		{"id": "cp_a", "label": "检查点 A", "done": false},
		{"id": "cp_b", "label": "检查点 B", "done": false},
	])
	await process_frame

	# Advance a tiny amount (only ~4 chars revealed)
	dlg._process(0.10)
	await process_frame
	var early_len: int = dlg._body_lbl.text.length()
	var early_h: float = dlg.size.y
	_assert(early_len > 0 and early_len < long_text.length(), "Typewriter reveals partial text early (%d/%d)" % [early_len, long_text.length()])
	_assert(dlg.is_typing(), "Dialog reports is_typing() == true mid-reveal")

	# Advance until finished
	for _i in range(40):
		dlg._process(0.15)
	await process_frame
	await process_frame
	var final_len: int = dlg._body_lbl.text.length()
	var final_h: float = dlg.size.y
	_assert(final_len == long_text.length(), "Typewriter reveals full text (%d)" % final_len)
	_assert(not dlg.is_typing(), "Dialog reports is_typing() == false after completion")
	_assert(final_h > early_h + 16.0, "Dialog auto-grows height as wrapped text expands (%.1f -> %.1f)" % [early_h, final_h])

	# Checkpoints
	_assert(not dlg.are_all_checkpoints_done(), "Checkpoints initially incomplete")
	dlg.update_checkpoint("cp_a", true)
	_assert(not dlg.are_all_checkpoints_done(), "Checkpoints still incomplete with 1/2 done")
	dlg.update_checkpoint("cp_b", true)
	_assert(dlg.are_all_checkpoints_done(), "Checkpoints complete when all marked done")

	# Alert mode
	dlg.show_alert("补给提示", "检测到药液洒了，已自动补发！", "补给提示", Color("#f2c84b"), 0.5)
	await process_frame
	_assert(dlg.visible, "Alert dialog is visible")

	dlg.queue_free()
	await process_frame


func _test_prep_lab_tutorial_flow() -> void:
	var game: Node = MainScene.instantiate()
	root.add_child(game)
	game.enter_prep_lab(false)
	for _i in range(6):
		await process_frame

	_assert(game.in_prep_lab, "Game starts in Prep Lab")
	_assert(game.prep_lab != null, "PrepLabScene is mounted")
	_assert(game.prep_lab_tutorial != null, "PrepLabTutorialController is mounted")

	var orig_mass: float = game.slime_stats.mass
	var orig_fuel: float = game.persistent_base.core_fuel_units

	# Start interactive tutorial
	game.prep_lab_tutorial.start_tutorial()
	for _i in range(4):
		await process_frame

	_assert(game.is_prep_lab_tutorial_active(), "Tutorial is active")
	_assert(not game._is_lab_gameplay_blocked(), "Gameplay inputs unlocked during tutorial")
	_assert(game.prep_lab.is_tutorial_arena_active(), "PrepLabScene entered tutorial arena mode")
	_assert(game.persistent_base.visible, "PersistentBase remains visible during tutorial")
	_assert(game.prep_lab.get_all_stations().is_empty(), "Exterior lab stations disabled during tutorial")

	# Step 2: Actually craft simple_workbench via crafting_ui to reproduce any runtime errors!
	game.prep_lab_tutorial._enter_step(2)
	await process_frame
	game._open_crafting_panel()
	await process_frame
	game.crafting_ui.select_recipe_by_id("craft_workbench")
	game.crafting_ui._on_start_forging()
	await process_frame
	game.crafting_ui._release_strike()
	for _i in range(4):
		await process_frame
	_assert(game.prep_lab_tutorial._step_checkpoints_done.get("craft_wb", false), "Step 2 crafting simple_workbench succeeds without error")
	var stations := get_nodes_in_group("crafting_stations")
	_assert(not stations.is_empty(), "Crafted simple_workbench spawned into world")

	# Step 0: test ExplorationMap waypoint in tutorial mode
	game.exploration_map.set_local_waypoint(Vector2(4.0, 5.0))
	await process_frame
	_assert(game.exploration_map.has_local_waypoint(), "ExplorationMap accepts right-click waypoint in tutorial")

	# Jump to Step 4 (mix_infuse) and test mistake-recovery watchdog!
	game.prep_lab_tutorial._enter_step(4)
	await process_frame
	_assert(game.inventory.get_item_count("simple_wand") >= 1, "Step 4 grants simple_wand")

	# Simulate player accidentally losing everything (clearing inventory)
	game.inventory.reset()
	game.prep_lab_tutorial._step_elapsed = 2.0
	game.prep_lab_tutorial._watchdog_timer = 10.0
	game.prep_lab_tutorial._last_recovery_time = -10.0
	game.prep_lab_tutorial._process(0.1)
	await process_frame
	_assert(game.inventory.get_item_count("simple_wand") >= 1, "Recovery watchdog automatically replenishes lost wand & liquids")
	_assert(game.prep_lab_tutorial._alert_dialog.visible, "Recovery watchdog pops secondary typewriter alert dialog")

	# Step 6: Warp Core fuel step
	game.prep_lab_tutorial._enter_step(6)
	await process_frame
	_assert(game.prep_lab_tutorial.is_warp_core_fuel_step(), "Step 6 reports is_warp_core_fuel_step() == true")
	game.persistent_base.add_core_fuel(1.0)
	game.prep_lab_tutorial._process(0.1)
	await process_frame
	_assert(game.prep_lab_tutorial._is_completed_card, "Fueling WarpCore transitions to completion card")

	# Exit tutorial and verify clean restore
	game.prep_lab_tutorial.stop_tutorial(true)
	for _i in range(4):
		await process_frame

	_assert(not game.is_prep_lab_tutorial_active(), "Tutorial cleanly stopped")
	_assert(not game.prep_lab.is_tutorial_arena_active(), "PrepLabScene restored exterior stations")
	_assert(not game.prep_lab.get_all_stations().is_empty(), "Exterior lab stations accessible again after exit")
	_assert(absf(game.slime_stats.mass - orig_mass) < 0.05, "Player mass restored after tutorial")
	_assert(absf(game.persistent_base.core_fuel_units - orig_fuel) < 0.05, "Base core fuel restored after tutorial")
	_assert(game.inventory.stacks.is_empty() and game.inventory.get_item_count("simple_wand") == 0, "Tutorial inventory cleaned up on exit")

	# Verify LabWalls keeps Layer 2 physics blocking while being skipped by camera raycasts
	var lab_walls: StaticBody3D = game.prep_lab.get_node_or_null("LabWalls") as StaticBody3D
	_assert(lab_walls != null and lab_walls.is_in_group("world_air_wall"), "LabWalls is tagged in world_air_wall group")
	_assert(lab_walls != null and (lab_walls.collision_layer & (1 << 1)) != 0, "LabWalls retains Layer 2 physics collision")
	var coop_station: StaticBody3D = game.prep_lab.get_station("lab_coop_terminal") as StaticBody3D
	_assert(coop_station != null, "CoopCommsTerminal available for raycast test")
	if lab_walls != null and coop_station != null:
		var rig: CameraRig = game.camera_rig as CameraRig
		rig.target = null
		rig.global_position = coop_station.global_position
		rig.yaw_angle = deg_to_rad(90.0)
		rig.set_pitch_deg(30.0)
		await physics_frame
		await physics_frame
		var aim_world: Vector3 = coop_station.global_position + Vector3(0.0, 0.5, 0.0)
		var screen: Vector2 = rig.camera.unproject_position(aim_world)
		var raw_origin: Vector3 = rig.camera.project_ray_origin(screen)
		var raw_dir: Vector3 = rig.camera.project_ray_normal(screen)
		var raw_query := PhysicsRayQueryParameters3D.create(raw_origin, raw_origin + raw_dir * (rig.camera.far - rig.camera.near), 31)
		var raw_hit: Dictionary = rig.get_world_3d().direct_space_state.intersect_ray(raw_query)
		_assert(raw_hit.get("collider") == lab_walls, "Raw physics ray intersects LabWalls along the camera line of sight")
		var filtered_hit: Dictionary = rig.raycast_from_viewport_pos(screen, 31, true)
		_assert(filtered_hit.get("collider") == coop_station, "raycast_from_viewport_pos skips LabWalls and hits station behind it")
		var hover_hit: Dictionary = rig.raycast_hover_frontmost(screen)
		_assert(hover_hit.get("collider") == coop_station, "raycast_hover_frontmost skips LabWalls and hits station behind it")

	game.queue_free()
	await process_frame
