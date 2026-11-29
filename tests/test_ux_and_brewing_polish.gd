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

	# 1. Pebble material + property-only descriptions + slow wood_bowl
	var pebble := ItemDatabase.get_item("mat_pebble")
	_assert(pebble != null and pebble.category == "material", "mat_pebble registered as raw material")
	var bowl_def := ItemDatabase.get_item("wood_bowl")
	_assert(bowl_def != null and bowl_def.mortar_efficiency <= 0.25, "wood_bowl mortar_efficiency drastically reduced (<= 0.25)")

	var spoiler_words := ["捣药", "制作", "炼药", "修理", "配方", "制成", "合成"]
	var raw_ids := ["mat_gel", "mat_resin", "mat_crystal", "mat_moss", "mat_wood", "mat_pebble"]
	var no_spoilers := true
	for rid in raw_ids:
		var d := ItemDatabase.get_item(rid)
		if d == null or d.description.is_empty():
			no_spoilers = false
			break
		for w in spoiler_words:
			if d.description.find(w) >= 0:
				no_spoilers = false
				printerr("Spoiler word '%s' found in %s: %s" % [w, rid, d.description])
	_assert(no_spoilers, "All raw material descriptions are property-only without crafting/usage spoilers")

	# 2. AlchemyStation removed from PersistentBase scene
	var base_scene := load("res://scenes/base/persistent_base.tscn") as PackedScene
	var base_inst := base_scene.instantiate() as PersistentBase
	root.add_child(base_inst)
	_assert(base_inst.get_node_or_null("AlchemyStation") == null and base_inst.get_device_hover_info("alchemy_station", true).is_empty(), "AlchemyStation removed from persistent_base.tscn")

	# 3. Direct bowl-to-core fueling
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	inv.add_item("wood_bowl", 1, 100.0)
	var bowl_stack: ItemInstance = inv.stacks[0]
	bowl_stack.add_to_container("fuel", 1.5)
	_assert(is_equal_approx(inv.get_total_fuel_units(), 1.5), "Inventory.get_total_fuel_units counts fuel inside wood_bowl")
	var consumed := inv.consume_fuel_units(1.0)
	_assert(is_equal_approx(consumed, 1.0) and is_equal_approx(bowl_stack.get_contents_total_units(), 0.5), "Inventory.consume_fuel_units drains directly from wood_bowl")
	var consumed2 := inv.consume_fuel_units(5.0)
	_assert(is_equal_approx(consumed2, 0.5) and bowl_stack.contents.is_empty(), "Inventory.consume_fuel_units drains remaining fractional fuel and cleans key")

	# 4. BrewingMinigame: partial brewing, 1% cutoff, frustum liquid mesh, left 1-col grid
	var brew := BrewingMinigame.new()
	root.add_child(brew)
	brew.setup(inv, base_inst, null)
	_assert(brew._inv_grid_widget != null and brew._inv_grid_widget._columns == 1, "BrewingMinigame has narrow single-column left InventoryGridWidget")

	inv.add_item("mat_crystal", 1, 100.0)
	inv.add_item("mat_resin", 1, 100.0)
	brew.open_portable_panel(bowl_stack)
	brew._selected_recipe = ItemDatabase.get_recipe("mortar_fuel")
	brew._on_start_grinding()
	_assert(brew._is_grinding and brew._active_inputs.size() == 2, "BrewingMinigame tracks active input instances on start")

	var work_req := float(brew._selected_recipe["work_required"])
	var eff := brew._get_active_efficiency()
	brew._advance_grinding(0.5 * work_req / eff, true, 0.0)
	_assert(absf(brew._progress - 50.0) < 0.5, "Partial brewing reaches 50% progress")
	_assert(absf(float(bowl_stack.contents.get("fuel", 0.0)) - 1.0) < 0.05, "50% batch yields 50% output (1.0 fuel) directly in bowl")

	var lmesh := brew._liquid_mesh.mesh as ArrayMesh
	_assert(lmesh != null and brew._liquid_mesh.visible, "Frustum liquid ArrayMesh generated and visible when bowl has contents")
	if lmesh != null and lmesh.get_surface_count() > 0:
		var arrs := lmesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrs[Mesh.ARRAY_VERTEX]
		var min_y := 1e9
		var max_y := -1e9
		for v in verts:
			min_y = minf(min_y, v.y)
			max_y = maxf(max_y, v.y)
		var bot_max_x := 0.0
		var top_max_x := 0.0
		for v in verts:
			if absf(v.y - min_y) < 0.005:
				bot_max_x = maxf(bot_max_x, absf(v.x))
			if absf(v.y - max_y) < 0.005:
				top_max_x = maxf(top_max_x, absf(v.x))
		_assert(top_max_x > bot_max_x + 0.01, "Frustum liquid mesh top width (%.3f) > bottom width (%.3f)" % [top_max_x, bot_max_x])

	brew._stop_and_return_active_inputs(true)
	_assert(not brew._is_grinding, "Stopping mid-batch halts grinding")
	var found_c50 := false
	var found_r50 := false
	for s in inv.stacks:
		if s.item_id == "mat_crystal" and absf(s.durability - 50.0) < 1.0:
			found_c50 = true
		if s.item_id == "mat_resin" and absf(s.durability - 50.0) < 1.0:
			found_r50 = true
	_assert(found_c50 and found_r50, "Stopping halfway returns both inputs at ~50% durability")

	# 5. 1% durability cutoff test
	inv.reset()
	inv.add_item("wood_bowl", 1, 100.0)
	bowl_stack = inv.stacks[0]
	inv.add_item("mat_crystal", 1, 1.0)
	inv.add_item("mat_resin", 1, 100.0)
	brew.open_portable_panel(bowl_stack)
	brew._selected_recipe = ItemDatabase.get_recipe("mortar_fuel")
	brew._on_start_grinding()
	brew._advance_grinding(50.0 / eff, true, 0.0)
	_assert(not brew._is_grinding, "1% durability input stops production immediately after 1 pound")
	_assert(inv.get_item_count("mat_crystal") == 0, "1% durability input is consumed completely")
	var resin_99 := false
	for s in inv.stacks:
		if s.item_id == "mat_resin" and absf(s.durability - 99.0) < 0.5:
			resin_99 = true
	_assert(resin_99, "Surviving companion input is returned at 99% durability")
	_assert(absf(float(bowl_stack.contents.get("fuel", 0.0)) - 0.02) < 0.005, "1% durability pound yields exact 1% output (0.02 fuel)")

	# 6. Drag-to-bowl + ratio durability sharing (2x crystal + 1x resin -> each crystal loses 50% on 100% batch)
	inv.reset()
	inv.add_item("wood_bowl", 1, 100.0)
	bowl_stack = inv.stacks[0]
	inv.add_item("mat_crystal", 1, 80.0)
	inv.add_item("mat_crystal", 1, 60.0)
	inv.add_item("mat_resin", 1, 100.0)
	brew.open_portable_panel(bowl_stack)
	brew._vp_container.size = Vector2(400, 300)
	var drop_pt := brew._vp_container.get_global_rect().get_center()
	brew._on_grid_item_dropped_at({"item_id": "mat_crystal", "stack_index": 1, "durability": 80.0}, drop_pt)
	brew._on_grid_item_dropped_at({"item_id": "mat_crystal", "stack_index": 1, "durability": 60.0}, drop_pt)
	brew._on_grid_item_dropped_at({"item_id": "mat_resin", "stack_index": 1, "durability": 100.0}, drop_pt)
	_assert(not brew._mystery_mode and String(brew._active_recipe.get("id", "")) == "mortar_fuel", "Dragging known recipe ingredients auto-matches mortar_fuel")
	brew._advance_grinding(work_req / eff, true, 0.0) # 100% batch
	var c_durs: Array[float] = []
	for s in inv.stacks:
		if s.item_id == "mat_crystal":
			c_durs.append(s.durability)
	c_durs.sort()
	_assert(c_durs.size() == 2 and absf(c_durs[0] - 10.0) < 0.5 and absf(c_durs[1] - 30.0) < 0.5, "Ratio mismatch evenly shares durability wear across both crystals (60->10, 80->30)")

	# 7. Locked recipe (mortar_potion_jump): ??? mode, produces "未知药液", normal buff on drink
	RecipeUnlockManager.reset_defaults()
	RecipeUnlockManager.lock_recipe("mortar_potion_jump")
	_assert(not RecipeUnlockManager.is_product_known("potion_jump"), "potion_jump is unknown while recipe is locked")
	inv.reset()
	inv.add_item("wood_bowl", 1, 100.0)
	bowl_stack = inv.stacks[0]
	inv.add_item("mat_moss", 2, 100.0)
	brew.open_portable_panel(bowl_stack)
	brew._on_grid_item_dropped_at({"item_id": "mat_moss", "stack_index": 1, "durability": 100.0}, drop_pt)
	brew._on_grid_item_dropped_at({"item_id": "mat_moss", "stack_index": 1, "durability": 100.0}, drop_pt)
	_assert(brew._mystery_mode and brew._active_recipe_is_locked, "Locked recipe switches left list to ??? mystery mode")
	var symbols := preload("res://scripts/ui/pixel_icons.gd")
	_assert(brew._product_icon.texture == symbols.get_symbol("mystery") and brew._product_icon.tooltip_text.contains("未知配方") and not brew._product_icon.tooltip_text.contains("轻跃"), "Unknown preview uses a neutral symbol and conceals the recipe in its tooltip")
	_assert(brew._recipe_title_lbl.text.is_empty() and brew._start_btn.text.is_empty() and brew._start_btn.tooltip_text.contains("碗中已有原料"), "Unknown recipe and disabled grind action communicate without exposing persistent labels")
	_assert(brew._container_opt.text.is_empty() and brew._container_opt.disabled and brew._container_opt.tooltip_text.contains("没有"), "Portable bowl excludes itself as a recipient and explains the empty chooser")
	_assert(brew._stage_input.mouse_filter == Control.MOUSE_FILTER_STOP and brew._stage_input.tooltip_text.contains("向下敲击"), "Interactive pestle surface exposes native gesture instructions")
	var jump_req := float(ItemDatabase.get_recipe("mortar_potion_jump")["work_required"])
	brew._advance_grinding(jump_req / eff, true, 0.0)
	_assert(bowl_stack.get_contents_summary().find("未知药液") >= 0, "Locked recipe output displays as '未知药液' in wood_bowl")
	var drink_res := inv.use_item_at(0)
	_assert(bool(drink_res.get("ok", false)) and stats.get_jump_h_mult(0.0) > 1.2, "Drinking '未知药液' still applies full jump buff normally")

	# 8. Non-existent recipe (mat_pebble): ??? mode, yields nothing, returns material
	inv.reset()
	inv.add_item("wood_bowl", 1, 100.0)
	bowl_stack = inv.stacks[0]
	inv.add_item("mat_pebble", 1, 90.0)
	brew.open_portable_panel(bowl_stack)
	brew._on_grid_item_dropped_at({"item_id": "mat_pebble", "stack_index": 1, "durability": 90.0}, drop_pt)
	_assert(brew._mystery_mode and brew._active_recipe.is_empty(), "Invalid recipe switches to ??? mode with empty active recipe")
	brew._advance_grinding(100.0 / eff, true, 0.0)
	_assert(bowl_stack.contents.is_empty(), "Non-existent recipe produces nothing when pounded")
	brew._stop_and_return_active_inputs(true)
	_assert(inv.get_item_count("mat_pebble") == 1, "Stopping invalid recipe returns mat_pebble intact")

	# Learning the recipe reveals material already in storage.
	RecipeUnlockManager.enter_layer(1)
	_assert(RecipeUnlockManager.is_product_known("potion_jump"), "The first layer teaches its ordinary mortar recipes")

	# 10. InventoryUI centered half-screen + inline non-occluding grid expansion
	var inv_ui := InventoryUI.new()
	root.add_child(inv_ui)
	inv.reset()
	inv.add_item("mat_gel", 3, 100.0)
	inv.add_item("mat_pebble", 1, 80.0)
	inv_ui.setup(stats, inv, null)
	inv_ui.open_panel()
	_assert(inv_ui.mouse_filter == Control.MOUSE_FILTER_IGNORE, "InventoryUI outer Control ignores mouse so outer world is exposed")
	_assert(inv_ui._panel_frame != null and absf(inv_ui._panel_frame.anchor_left - 0.06) < 0.02 and absf(inv_ui._panel_frame.anchor_right - 0.94) < 0.02, "InventoryUI leaves symmetrical outer margins for dropping items")
	var gw := inv_ui._grid_widget
	var saved_cell: Control = gw._grid.get_child(0)
	var saved_action: Button = inv_ui._actions_box.get_child(0)
	inv_ui.refresh()
	_assert(gw._grid.get_child(0) == saved_cell and saved_cell.tooltip_text.contains("凝胶果"), "Refreshing preserves the named tooltip target for an unchanged item")
	_assert(inv_ui._actions_box.get_child(0) == saved_action and saved_action.text.is_empty() and not saved_action.tooltip_text.is_empty(), "Refreshing preserves an icon action and its native tooltip")
	_assert(gw._grid.get_child_count() == 2, "Grid starts with 2 collapsed cells (gel x3 + pebble x1)")
	gw._expand_group(gw._groups[0], gw._grid.get_child(0))
	_assert(gw._expanded_unit_cells.size() == 3 and gw._grid.get_child_count() == 5, "Hover expand inserts 3 inline cells into _grid, pushing pebble behind without occlusion")
	gw._collapse_expanded(true)
	_assert(gw._grid.get_child_count() == 2, "Collapse restores grid back to 2 collapsed cells")

	# The same carrier must survive selection, filtering, and a drop onto the hand.
	var icon_bank := preload("res://scripts/ui/pixel_icons.gd")
	_assert(inv_ui._category_buttons["fuel"].icon == icon_bank.get_symbol("fuel") and inv_ui._category_buttons["fuel"].icon != icon_bank.get_icon("fuel"), "Fuel tab uses the white category symbol, distinct from the fuel item sprite")
	var drink_bowl := ItemInstance.new("wood_bowl", 1, 82, {"gel_paste": 0.25})
	inv.add_instance(drink_bowl)
	inv.add_instance(ItemInstance.new("glass_vial"))
	inv_ui._category_buttons["consumable"].pressed.emit()
	_assert(gw._groups.size() == 2 and gw._groups[1].primary_inst == drink_bowl, "Usable category shows raw food and filled carrier, excludes empty vial")
	inv_ui._category_buttons["container"].pressed.emit()
	var beverage: Dictionary = gw._groups[0].collapsed_info
	_assert(beverage.stack_index == inv.stacks.find(drink_bowl), "Filtered container keeps the original inventory index")
	inv_ui._on_grid_item_clicked(beverage)
	_assert(inv_ui._preview_icon.texture == icon_bank.get_icon("wood_bowl"), "Selected item uses its enlarged shared sprite")
	var cell_sprite: TextureRect = gw._grid.get_child(0).get_child(0).get_node("PixelIcon")
	_assert(cell_sprite.texture == inv_ui._preview_icon.texture and cell_sprite.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST, "Grid and detail share nearest-filtered item artwork")
	gw.item_dropped_at.emit(beverage, inv_ui._main_hand_slot.get_global_rect().get_center())
	_assert(inv.get_main_hand_item() == drink_bowl and drink_bowl.contents == {"gel_paste": 0.25}, "Equipping filtered carrier preserves the exact contents and instance")
	_assert(is_equal_approx(inv_ui._carry_bar.value, inv.get_total_mass()) and is_equal_approx(inv_ui._carry_bar.max_value, inv.get_max_carry_mass()), "Header meter includes equipped and stored weight")
	inv_ui._category_buttons["station"].pressed.emit()
	_assert(gw._groups.is_empty() and gw._empty_state.visible and not gw._empty_state.tooltip_text.is_empty() and inv_ui._actions_box.get_child_count() == 0, "Empty category clears stale item actions")
	_assert(brew._inv_grid_widget.category_filter == "all" and brew._inv_grid_widget.get_columns() == 1, "Brewing keeps its own independent single-column inventory")

	brew.queue_free()
	inv_ui.queue_free()
	base_inst.queue_free()
	inv.free()
	stats.free()
	print("=== UX & Brewing Polish Verification: %d passed, %d failed ===" % [passed, failed])
	quit(0 if failed == 0 else 1)
	return true
