extends SceneTree

var passed: int = 0
var failed: int = 0
var _ran: bool = false

func _assert(cond: bool, msg: String) -> void:
	if cond:
		passed += 1
		print("[PASS] ", msg)
	else:
		failed += 1
		printerr("[FAIL] ", msg)

func _process(_delta: float) -> bool:
	if _ran:
		return true
	_ran = true

	ItemDatabase.ensure_init()
	RecipeUnlockManager.reset_defaults()

	# 1. Crude axe item, recipe & 3D visual
	var axe_def := ItemDatabase.get_item("crude_axe")
	_assert(axe_def != null and axe_def.display_name == "粗制斧头" and axe_def.tool_type == "axe", "crude_axe registered with tool_type='axe'")

	var axe_recipe := ItemDatabase.get_recipe("craft_crude_axe")
	_assert(not axe_recipe.is_empty() and bool(axe_recipe.get("requires_workbench", false)), "craft_crude_axe recipe registered and requires workbench")
	_assert(RecipeUnlockManager.is_unlocked("craft_crude_axe"), "craft_crude_axe unlocked by default")
	var has_pebble_in := false
	var has_wood_in := false
	for inp in axe_recipe.get("inputs", []):
		if String(inp.get("item_id", "")) == "mat_pebble" and int(inp.get("count", 0)) >= 1:
			has_pebble_in = true
		if String(inp.get("item_id", "")) == "mat_wood" and int(inp.get("count", 0)) >= 1:
			has_wood_in = true
	_assert(has_pebble_in and has_wood_in, "craft_crude_axe uses mat_pebble + mat_wood")

	var axe_mesh := ItemMeshBuilder.build_item_visual("crude_axe", 1.0)
	var axe_pivot := axe_mesh.get_node_or_null("CrudeAxePivot") if axe_mesh != null else null
	_assert(axe_pivot != null and axe_pivot.get_child_count() >= 5, "ItemMeshBuilder builds multi-part 3D crude_axe visual (%d parts)" % (axe_pivot.get_child_count() if axe_pivot != null else 0))
	axe_mesh.free()

	# 2. Inventory Main Hand mechanics
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	inv.add_item("crude_axe", 1, 100.0)
	inv.add_item("mat_wood", 3, 90.0)
	var mass_before := inv.get_total_mass()
	_assert(not inv.is_holding_tool("axe"), "Not holding axe before equipping main hand")

	var equipped := inv.equip_to_main_hand_from_stack(0)
	_assert(equipped and inv.is_holding_tool("axe"), "equip_to_main_hand_from_stack equips crude_axe to main hand")
	_assert(is_equal_approx(inv.get_total_mass(), mass_before), "Total inventory mass stays consistent when moving item to main hand")

	# Swap main hand with wood stack (takes 1 unit, returns axe to backpack)
	var swapped := inv.equip_to_main_hand_from_stack(0)
	_assert(swapped and inv.main_hand_item != null and inv.main_hand_item.item_id == "mat_wood", "Swapping main hand equips new item")
	_assert(inv.get_item_count("crude_axe") == 1 and inv.get_item_count("mat_wood") == 2, "Swapping main hand returns previous item cleanly")

	# Unequip & re-equip axe
	_assert(inv.unequip_main_hand() and inv.main_hand_item == null and inv.get_item_count("mat_wood") == 3, "unequip_main_hand merges back into backpack")
	var axe_idx: int = -1
	for si in range(inv.stacks.size()):
		if inv.stacks[si].item_id == "crude_axe":
			axe_idx = si
			break
	inv.equip_to_main_hand_from_stack(axe_idx)
	_assert(inv.damage_instance(inv.main_hand_item, 15.0) == false and is_equal_approx(inv.main_hand_item.durability, 85.0), "damage_instance wears main_hand_item durability")

	# 3. HarvestableProp: Trees & Rocks bare-handed vs axe, falling leaves lifecycle
	var tree := HarvestableProp.new()
	root.add_child(tree)
	tree.setup_prop("tree", 5.5, 0.45, Color(0.38, 0.76, 0.42), Color(0.68, 0.88, 0.44))
	var dummy_tree_mi := MeshInstance3D.new()
	dummy_tree_mi.mesh = BoxMesh.new()
	tree.attach_visual_mesh(dummy_tree_mi)

	var tree_info := tree.get_hover_info(true)
	_assert(String(tree_info.get("title", "")) == "树木" and not String(tree_info.get("body", "")).is_empty(), "Tree HarvestableProp provides Shift hover title & body")

	# Bare-handed attack on tree -> shakes & drops leaves, NO HP bar, NO damage
	var bare_tree_res := tree.apply_tool_attack(25.0, null, Vector3(2.0, 0.0, 0.0))
	_assert(bool(bare_tree_res.get("hit", false)) and not bool(bare_tree_res.get("damaged", true)), "Bare-handed attack on tree hits without damaging")
	_assert(is_equal_approx(tree.current_hp, tree.max_hp) and not tree._hp_bar_mesh.visible, "Bare-handed tree attack keeps HP full and HP bar hidden")
	_assert(tree.get_active_leaf_count() >= 8, "Bare-handed tree attack spawns falling leaf particles (%d)" % tree.get_active_leaf_count())

	# Simulate falling leaves until they land and fade out
	for _i in range(260):
		tree._process(0.04)
	_assert(tree.get_active_leaf_count() == 0, "Falling tree leaves land and smoothly fade away to 0")

	# Rock bare-handed & axe -> shakes, NO HP bar, NO damage
	var rock := HarvestableProp.new()
	root.add_child(rock)
	rock.setup_prop("rock", 2.0, 0.3)
	var rock_info := rock.get_hover_info(true)
	_assert(String(rock_info.get("title", "")) == "岩石" and not String(rock_info.get("body", "")).is_empty(), "Rock HarvestableProp provides Shift hover title & body")
	var bare_rock_res := rock.apply_tool_attack(25.0, null, Vector3(2.0, 0.0, 0.0))
	var axe_rock_res := rock.apply_tool_attack(25.0, inv.main_hand_item, Vector3(2.0, 0.0, 0.0))
	_assert(bool(bare_rock_res.get("hit", false)) and not bool(bare_rock_res.get("damaged", true)) and not rock._hp_bar_mesh.visible, "Rock cannot be damaged bare-handed and hides HP bar")
	_assert(bool(axe_rock_res.get("hit", false)) and not bool(axe_rock_res.get("damaged", true)) and not rock._hp_bar_mesh.visible, "Rock cannot be damaged with crude_axe and hides HP bar")

	# Axe attack on tree -> damages, reveals HP bar, eventually fells tree -> leaves stump + spawns FallenTreeLog falling away from player
	var axe_tree_res1 := tree.apply_tool_attack(30.0, inv.main_hand_item, Vector3(2.0, 0.0, 0.0))
	_assert(bool(axe_tree_res1.get("damaged", false)) and tree._hp_bar_mesh.visible and tree.current_hp < tree.max_hp, "Axe attack damages tree and shows HP bar")
	var axe_tree_res2 := tree.apply_tool_attack(60.0, inv.main_hand_item, Vector3(2.0, 0.0, 0.0))
	_assert(bool(axe_tree_res2.get("depleted", false)) and tree.is_depleted and tree.prop_kind == "stump" and tree._mesh_root.visible and tree.collision_layer != 0, "Lethal axe hit converts tree into permanent visible solid stump")
	var stump_info := tree.get_hover_info(true)
	_assert(String(stump_info.get("title", "")) == "树桩", "Felled stump has '树桩' hover info")
	var fallen_log: FallenTreeLog = axe_tree_res2.get("fallen_log", null) as FallenTreeLog
	var fdir: Vector3 = axe_tree_res2.get("fall_dir", Vector3.ZERO)
	_assert(fallen_log != null and fdir.x < -0.9 and absf(fdir.z) < 0.1, "Tree falls away from player (player at +X -> falls toward -X)")
	_assert(fallen_log != null and fallen_log.is_falling, "FallenTreeLog starts in falling state")

	# Simulate falling until landing & verify impact_landed signal + rectangular hit test + axe processing
	var landed_flag := [false]
	var landed_origin := [Vector3.ZERO]
	var landed_dir := [Vector3.ZERO]
	var landed_len := [0.0]
	var landed_hw := [0.0]
	if fallen_log != null:
		fallen_log.impact_landed.connect(func(_ln, orig: Vector3, dir: Vector3, l: float, hw: float, _dmg: float):
			landed_flag[0] = true
			landed_origin[0] = orig
			landed_dir[0] = dir
			landed_len[0] = l
			landed_hw[0] = hw
		)
		for _fi in range(120):
			if not fallen_log.is_falling:
				break
			fallen_log._process(0.03)
	_assert(landed_flag[0] and fallen_log != null and not fallen_log.is_falling and fallen_log.collision_layer != 0, "FallenTreeLog lands, emits impact_landed, and enables interactable collider")
	var lo: Vector3 = landed_origin[0]
	var ld: Vector3 = landed_dir[0]
	var ll: float = landed_len[0]
	var lhw: float = landed_hw[0]
	var pt_inside: Vector3 = lo + ld * (ll * 0.5)
	var pt_outside: Vector3 = lo + Vector3(0.0, 0.0, lhw + 2.0)
	_assert(FallenTreeLog.is_point_in_impact_rect(pt_inside, lo, ld, ll, lhw), "Point along fallen trunk is inside rectangular physical damage zone")
	_assert(not FallenTreeLog.is_point_in_impact_rect(pt_outside, lo, ld, ll, lhw), "Point far to the side is outside rectangular physical damage zone")

	var log_hit1 := fallen_log.apply_tool_attack(30.0, inv.main_hand_item, Vector3.ZERO)
	_assert(bool(log_hit1.get("damaged", false)) and fallen_log._hp_bar_mesh.visible, "Chopping landed FallenTreeLog with axe damages it and shows HP bar")
	var log_hit2 := fallen_log.apply_tool_attack(40.0, inv.main_hand_item, Vector3.ZERO)
	_assert(bool(log_hit2.get("depleted", false)) and String(log_hit2.get("item_id", "")) == "mat_wood" and int(log_hit2.get("dropped", 0)) in range(1, 5), "Finishing FallenTreeLog yields mat_wood materials")

	# 3b. StylizedTreeLibrary split meshes + wood_rings_cut shader
	var rings_sh := load("res://shaders/wood_rings_cut.gdshader") as Shader
	_assert(rings_sh != null, "wood_rings_cut.gdshader loads cleanly")
	var split_parts := StylizedTreeLibrary.create_felled_tree_parts(0, 5.5, Color(0.4, 0.75, 0.4), Color(0.65, 0.88, 0.45))
	var sp_stump := split_parts.get("stump_mi", null) as MeshInstance3D
	var sp_upper := split_parts.get("upper_mi", null) as MeshInstance3D
	_assert(sp_stump != null and sp_upper != null and sp_stump.mesh.get_surface_count() >= 2 and sp_upper.mesh.get_surface_count() >= 3, "StylizedTreeLibrary splits tree into capped stump and upper trunk+canopy")
	if sp_stump != null:
		sp_stump.free()
	if sp_upper != null:
		sp_upper.free()

	# 3c. can_pick_up attribute & ground simple_workbench durability + HP bar + Shift exact % + proximity craft wear & shatter
	var wb_def := ItemDatabase.get_item("simple_workbench")
	var wood_def := ItemDatabase.get_item("mat_wood")
	_assert(wb_def != null and not wb_def.can_pick_up and wood_def != null and wood_def.can_pick_up, "simple_workbench has can_pick_up=false while normal items have can_pick_up=true")

	var wb_pi := PhysicalItem.new()
	root.add_child(wb_pi)
	wb_pi.setup_raw("simple_workbench", 1, 100.0)
	wb_pi.global_position = Vector3(1.5, 0.0, 0.0)
	_assert(wb_pi._hp_bar_mesh != null and not wb_pi._hp_bar_mesh.visible, "Ground workbench has HPBar3D hidden at 100% durability")
	var wb_hover_detail := wb_pi.get_hover_info(true)
	_assert(String(wb_hover_detail.get("body", "")).find("100.0%") >= 0 and String(wb_hover_detail.get("body", "")).find("不可拾取") >= 0, "Shift hover on workbench displays exact durability percentage and non-pickupable status")

	var fake_player := Node3D.new()
	root.add_child(fake_player)
	fake_player.global_position = Vector3(0.0, 0.0, 0.0)
	var craft_ui := CraftingMinigame.new()
	root.add_child(craft_ui)
	craft_ui.setup(inv, fake_player)
	_assert(craft_ui.has_available_workbench() and craft_ui.find_nearby_workbench() == wb_pi, "Player near ground workbench unlocks workbench crafting")
	fake_player.global_position = Vector3(20.0, 0.0, 0.0)
	_assert(not craft_ui.has_available_workbench(), "Player far from ground workbench cannot use it")

	var broke_early := wb_pi.consume_craft_durability(25.0)
	_assert(not broke_early and is_equal_approx(wb_pi.durability, 75.0) and wb_pi._hp_bar_mesh.visible, "Crafting wear lowers workbench durability to 75% and reveals overhead HP bar")
	var broke_final := wb_pi.consume_craft_durability(80.0)
	_assert(broke_final and wb_pi.is_claimed, "Workbench shatters and destroys itself when durability reaches 0")
	craft_ui.queue_free()
	fake_player.queue_free()

	# 4. BiomeWorldGenerator spawns trees & rocks as HarvestableProp on interactable layer
	var world_root := Node3D.new()
	root.add_child(world_root)
	var gen := BiomeWorldGenerator.new()
	gen.configure(null, 12345)
	var built_world := gen.build_world_sync(world_root, null, false)
	var props_grp := built_world.get_node_or_null("Props") if built_world != null else null
	var hp_trees := 0
	var hp_rocks := 0
	if props_grp != null:
		for ch in props_grp.get_children():
			if ch is HarvestableProp:
				var hp := ch as HarvestableProp
				if (hp.collision_layer & (1 << 4)) != 0:
					if hp.prop_kind == "tree":
						hp_trees += 1
					elif hp.prop_kind == "rock":
						hp_rocks += 1
	_assert(hp_trees > 0 and hp_rocks > 0, "BiomeWorldGenerator spawns interactable HarvestableProp trees (%d) & rocks (%d)" % [hp_trees, hp_rocks])

	# 5. InventoryUI main hand slot & MainHandHUD
	var inv_ui := InventoryUI.new()
	root.add_child(inv_ui)
	inv_ui.setup(stats, inv, null)
	inv_ui.open_panel()
	_assert(inv_ui._left_panel != null and inv_ui._right_panel != null and inv_ui.mouse_filter == Control.MOUSE_FILTER_IGNORE, "InventoryUI uses non-blocking floating left/right panels without duplicating MainHandHUD")

	var mh_hud := MainHandHUD.new()
	root.add_child(mh_hud)
	mh_hud.setup(inv)
	_assert(mh_hud.visible and mh_hud._hotbar_row != null and mh_hud.mouse_filter == Control.MOUSE_FILTER_IGNORE, "MainHandHUD stays visible with MOUSE_FILTER_IGNORE")
	_assert(mh_hud._hotbar_row.anchor_top == 1.0 and is_equal_approx(mh_hud._hotbar_row.anchor_left, 0.5), "MainHandHUD slot is anchored at bottom-center")
	_assert(mh_hud.get_slot_count() > 0 and mh_hud._slot_nodes[0]["icon"].texture != null, "MainHandHUD displays equipped main_hand_item via shared slot renderer")

	inv_ui.close_panel()
	_assert(not inv_ui.visible and mh_hud.visible, "MainHandHUD remains visible after InventoryUI closes")

	var dropped := inv.drop_main_hand()
	_assert(dropped != null and dropped.item_id == "crude_axe" and inv.main_hand_item == null, "drop_main_hand returns equipped item and clears main hand")

	# 6. Depth-tested outline & foliage canopy outline material matching
	var clear_sh := load("res://shaders/outline_mask_clear.gdshader") as Shader
	var base_out_sh := load("res://shaders/white_outline.gdshader") as Shader
	var fol_out_sh := load("res://shaders/white_outline_foliage.gdshader") as Shader
	_assert(clear_sh != null and base_out_sh != null and fol_out_sh != null, "Outline clear, base, and foliage shaders load cleanly")

	var hoc := HoverOutlineController.new()
	root.add_child(hoc)
	var real_tree := HarvestableProp.new()
	root.add_child(real_tree)
	real_tree.setup_prop("tree", 5.5, 0.45)
	var stylized_mi := StylizedTreeLibrary.create_tree_mesh_instance(0, 5.5, Color(0.4, 0.75, 0.4), Color(0.65, 0.88, 0.45), Color(0.45, 0.32, 0.22))
	real_tree.attach_visual_mesh(stylized_mi)
	hoc.set_hovered_target(real_tree)
	var clone_node := stylized_mi.get_node_or_null(HoverOutlineController.OUTLINE_NODE_NAME) as MeshInstance3D
	_assert(clone_node != null and clone_node.material_override == null, "Tree outline clone uses per-surface materials instead of flat material_override")
	var found_foliage_mask := false
	var found_trunk_mask := false
	if clone_node != null and clone_node.mesh != null:
		for si in range(clone_node.mesh.get_surface_count()):
			var sm := clone_node.get_surface_override_material(si) as ShaderMaterial
			if sm != null and sm.shader != null:
				if sm.shader.resource_path == "res://shaders/white_outline_foliage.gdshader" and sm.render_priority == 60:
					found_foliage_mask = true
				elif sm.shader.resource_path == "res://shaders/white_outline.gdshader" and sm.render_priority == 60:
					found_trunk_mask = true
	_assert(found_trunk_mask and found_foliage_mask, "Tree outline applies white_outline to trunk and white_outline_foliage (priority 60) to canopy")
	hoc.clear_outline()
	real_tree.queue_free()
	hoc.queue_free()

	mh_hud.queue_free()
	inv_ui.queue_free()
	world_root.queue_free()
	tree.queue_free()
	rock.queue_free()
	inv.free()
	stats.free()
	print("=== Axe, Harvestable Props & Main Hand Verification: %d passed, %d failed ===" % [passed, failed])
	quit(0 if failed == 0 else 1)
	return true
