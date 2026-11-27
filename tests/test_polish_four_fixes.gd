extends SceneTree

var _pass_count := 0
var _fail_count := 0

func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass_count += 1
		print("  [PASS] ", msg)
	else:
		_fail_count += 1
		push_error("  [FAIL] " + msg)

func _init() -> void:
	ItemDatabase.ensure_init()
	call_deferred("_run_all")

func _run_all() -> void:
	print("=== TEST POLISH FOUR FIXES ===")
	await _test_collapsed_props_and_logs()
	await _test_inventory_grid_enlarged_and_responsive()
	await _test_binary_cel_shading_items_and_stages()
	await _test_brewing_containment_and_rate_balance()
	print("=== SUMMARY: %d passed, %d failed ===" % [_pass_count, _fail_count])
	quit(0 if _fail_count == 0 else 1)

func _test_collapsed_props_and_logs() -> void:
	print("-- 1. Collapsed HarvestableProp & FallenTreeLog blocking --")
	var host := Node3D.new()
	root.add_child(host)

	var clock := SimulationClock.new()
	clock.world_time = clock.get_stable_duration() + clock.get_collapse_duration() * 0.5
	clock.is_running = true
	host.add_child(clock)

	var inv := Inventory.new()
	var axe := ItemInstance.new("crude_axe", 1, 100.0)
	inv.main_hand_item = axe

	var stats := SlimeStats.new()
	var collapse := CollapseController.new()
	collapse.setup(clock, null, stats, inv, null)
	collapse.reset_for_world(20.0, Vector3.ZERO)
	host.add_child(collapse)

	var tree := HarvestableProp.new()
	tree.setup_prop("tree", 5.5)
	tree.position = Vector3(18.0, 0.0, 0.0) # Outside collapsed radius (~10.0)
	host.add_child(tree)

	var flog := FallenTreeLog.new()
	flog.position = Vector3(18.0, 0.5, 0.0)
	flog.is_falling = false
	host.add_child(flog)

	await process_frame
	collapse._process(0.016)

	_check(tree.is_in_group("harvestable_props"), "HarvestableProp is in harvestable_props group")
	_check(flog.is_in_group("fallen_tree_logs"), "FallenTreeLog is in fallen_tree_logs group")
	_check(tree.is_collapsed_disabled, "CollapseController marks out-of-ring tree as collapsed")
	_check(not tree.is_interactable(), "Collapsed tree is_interactable() == false")
	_check(flog.is_collapsed_disabled, "CollapseController marks out-of-ring fallen log as collapsed")
	_check(not flog.is_interactable(), "Collapsed fallen log is_interactable() == false")

	var tree_hp_before := tree.current_hp
	var tree_res := tree.apply_tool_attack(25.0, axe, Vector3.ZERO)
	_check(not bool(tree_res.get("hit", true)) and not bool(tree_res.get("damaged", true)), "Collapsed tree rejects apply_tool_attack")
	_check(is_equal_approx(tree.current_hp, tree_hp_before), "Collapsed tree HP unchanged after attack")
	_check(String(tree.get_hover_info(false).get("body", "")).contains("褪色"), "Collapsed tree hover tooltip indicates faded/collapsed")

	var log_hp_before := flog.current_hp
	var log_res := flog.apply_tool_attack(25.0, axe, Vector3.ZERO)
	_check(not bool(log_res.get("hit", true)) and not bool(log_res.get("damaged", true)), "Collapsed fallen log rejects apply_tool_attack")
	_check(is_equal_approx(flog.current_hp, log_hp_before), "Collapsed fallen log HP unchanged after attack")

	var ic := InteractionController.new()
	var pc := PlayerController.new()
	var wc := WarpController.new()
	host.add_child(pc)
	host.add_child(wc)
	ic.setup(pc, stats, inv, null, wc, null, collapse)
	host.add_child(ic)
	ic._on_interact_target_reached(tree)
	_check(ic.active_target == null and ic.active_kind == "", "InteractionController refuses to target collapsed tree")
	ic._on_interact_target_reached(flog)
	_check(ic.active_target == null and ic.active_kind == "", "InteractionController refuses to target collapsed fallen log")

	host.queue_free()
	await process_frame

func _test_inventory_grid_enlarged_and_responsive() -> void:
	print("-- 2. Enlarged Inventory Cells & Responsive Full-Width Columns --")
	var inv := Inventory.new()
	for id in ["mat_wood", "mat_pebble", "mat_moss", "mat_crystal", "mat_gel", "mat_resin", "potion_heal"]:
		inv.add_item(id, 2, 100.0)

	var ui := InventoryUI.new()
	root.add_child(ui)
	ui.setup(SlimeStats.new(), inv, null)
	await process_frame

	var gw: InventoryGridWidget = ui._grid_widget
	_check(gw != null, "InventoryUI creates InventoryGridWidget")
	_check(gw.get_cell_size() >= 92, "Inventory grid cell size enlarged (>= 92px, got %d)" % gw.get_cell_size())
	_check(gw._auto_columns, "Inventory grid uses auto-columns to fill panel width")

	gw.size = Vector2(760.0, 420.0)
	gw._recompute_auto_columns()
	_check(gw.get_columns() > 5, "Wide inventory panel dynamically exceeds 5 columns (got %d)" % gw.get_columns())
	_check(gw._compute_columns_for_width(340.0) == 3, "Narrow inventory panel computes 3 columns (got %d)" % gw._compute_columns_for_width(340.0))

	ui.queue_free()
	await process_frame

func _collect_mesh_materials(node: Node, out_mats: Array) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.material_override != null:
			out_mats.append(mi.material_override)
	for c in node.get_children():
		_collect_mesh_materials(c, out_mats)

func _test_binary_cel_shading_items_and_stages() -> void:
	print("-- 3. Binary 2-Tone Cel Shading for Items, Drops, Inventory & Brewing --")
	var test_ids := ["mat_crystal", "mat_wood", "mat_pebble", "potion_heal", "glass_vial", "wood_bowl", "simple_workbench", "crude_axe"]
	var all_shader := true
	var any_standard := false
	for iid in test_ids:
		var vis := ItemMeshBuilder.build_item_visual(iid, 1.0)
		var mats: Array = []
		_collect_mesh_materials(vis, mats)
		if mats.is_empty():
			all_shader = false
		for m in mats:
			if m is StandardMaterial3D:
				any_standard = true
			if not (m is ShaderMaterial):
				all_shader = false
		vis.queue_free()

	_check(all_shader and not any_standard, "All ItemMeshBuilder visuals use binary ShaderMaterial (zero StandardMaterial3D)")

	var rn := ResourceNode.new()
	rn.item_id = "mat_crystal"
	root.add_child(rn)
	await process_frame
	var rn_mats: Array = []
	_collect_mesh_materials(rn, rn_mats)
	var rn_ok := not rn_mats.is_empty()
	for m in rn_mats:
		if not (m is ShaderMaterial):
			rn_ok = false
	_check(rn_ok, "ResourceNode visuals use binary ShaderMaterial")
	rn.queue_free()

	var brew := BrewingMinigame.new()
	root.add_child(brew)
	await process_frame
	_check(brew._bowl_mat is ShaderMaterial and brew._bowl_front_mat is ShaderMaterial, "BrewingMinigame mortar bowl uses binary ShaderMaterial")
	_check(brew._liquid_mat is ShaderMaterial, "BrewingMinigame liquid uses binary ShaderMaterial")
	brew.queue_free()
	await process_frame

func _test_brewing_containment_and_rate_balance() -> void:
	print("-- 4. Brewing Containment & Pound > Horizontal Grind Balance --")
	var inv := Inventory.new()
	inv.add_item("mat_gel", 5, 100.0)
	inv.add_item("mat_moss", 5, 100.0)
	inv.add_item("wood_bowl", 1, 100.0)

	var brew := BrewingMinigame.new()
	root.add_child(brew)
	brew.setup(inv, null)
	brew.visible = true
	await process_frame

	# 4a. Containment check
	brew._spawn_single_3d_ingredient("mat_gel", 0)
	_check(brew._ingredient_bodies.size() == 1, "Spawned 3D ingredient body in mortar")
	var rb: RigidBody3D = brew._ingredient_bodies[0]
	_check(rb.linear_damp >= 2.0 and rb.physics_material_override.bounce <= 0.1, "Ingredient has high linear_damp and low bounce")
	rb.position = Vector3(0.0, 0.5, 0.0)
	rb.linear_velocity = Vector3(12.0, 15.0, 5.0) # Simulated extreme impulse
	brew._process(0.016)
	_check(absf(rb.linear_velocity.x) <= 1.8 and rb.linear_velocity.y <= 2.05 and is_equal_approx(rb.linear_velocity.z, 0.0), "Brewing _process clamps runaway ingredient velocity inside bowl")

	# 4b. Rate comparison: 1 second of rapid horizontal grinding vs 1 second of rhythmic downward pounding
	var horiz_gain_1s := 0.0
	var budget := 0.0
	var dt := 1.0 / 60.0
	for _f in range(60):
		budget = minf(3.5, budget + BrewingMinigame.HORIZ_GRIND_MAX_RATE * dt)
		var dx_px := 25.0 # 1500 px/s frantic horizontal shaking
		var raw_g := dx_px * BrewingMinigame.HORIZ_GRIND_PX_SCALE
		var g := minf(raw_g, budget)
		budget = maxf(0.0, budget - g)
		horiz_gain_1s += g

	# 3 rhythmic downward pounds in 1 second at moderate slam velocity (650 px/s)
	var pound_chunk := clampf(650.0 * BrewingMinigame.POUND_VEL_SCALE, BrewingMinigame.POUND_MIN_CHUNK, BrewingMinigame.POUND_MAX_CHUNK)
	var pound_gain_1s := pound_chunk * 3.0
	_check(pound_gain_1s > horiz_gain_1s * 2.0, "Downward pounding (%.1f/s) is clearly faster than rapid horizontal grinding (%.1f/s)" % [pound_gain_1s, horiz_gain_1s])

	brew.queue_free()
	await process_frame
