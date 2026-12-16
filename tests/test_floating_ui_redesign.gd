extends SceneTree

var passed: int = 0
var failed: int = 0

func _initialize() -> void:
	run.call_deferred()

func check(cond: bool, msg: String) -> void:
	if cond:
		passed += 1
		print("[PASS] ", msg)
	else:
		failed += 1
		printerr("[FAIL] ", msg)

func _find_grid_cell_for(grid_widget: Control, target_inst: ItemInstance) -> Control:
	if grid_widget == null or grid_widget._grid == null:
		return null
	for cell in grid_widget._grid.get_children():
		if cell is Control and cell.is_visible_in_tree() and cell.get_meta("_item_instance", null) == target_inst:
			return cell as Control
	return null

func _right_click_control(ctrl: Control) -> void:
	var point := ctrl.get_global_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = point
	root.push_input(motion, true)
	for down in [true, false]:
		var mb := InputEventMouseButton.new()
		mb.position = point
		mb.button_index = MOUSE_BUTTON_RIGHT
		mb.pressed = down
		root.push_input(mb, true)

func _move_pointer(point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	root.push_input(motion, true)

func _left_button(point: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = point
	event.pressed = pressed
	root.push_input(event, true)

func _find_enabled_quick_add_button(node: Node) -> Button:
	if node is Button:
		var b := node as Button
		if b.text.begins_with("+1") and not b.disabled:
			return b
	for ch in node.get_children():
		var found := _find_enabled_quick_add_button(ch)
		if found != null:
			return found
	return null

func run() -> void:
	ItemDatabase.ensure_init()
	RecipeUnlockManager.reset_defaults()

	var game := preload("res://scenes/main.tscn").instantiate() as GameRoot
	root.add_child(game)
	game.audio_synth.set_muted(true)
	game._start_new_run(false, 779340)
	while game.is_generating_world:
		await process_frame
	await physics_frame
	await process_frame

	var inv := game.inventory
	var inv_ui := game.inventory_ui
	var brew_ui := game.brewing_ui
	var craft_ui := game.crafting_ui
	var wand_ui := game.wand_assembly_ui
	var mh_hud := game.main_hand_hud

	# ── 1. Non-blocking Floating Inventory ──────────────────────────────────
	inv.reset()
	inv.add_item("mat_gel", 2)
	inv_ui.open_panel()
	await process_frame
	await process_frame

	check(inv_ui.visible, "1.1 InventoryUI opens cleanly")
	check(not game.menu_shade.visible, "1.2 Opening InventoryUI keeps menu_shade.visible == false")
	check(not game.player.input_locked_by_ui, "1.3 Opening InventoryUI keeps player.input_locked_by_ui == false")
	check(mh_hud.visible and mh_hud.inventory_mode, "1.4 MainHandHUD stays visible with inventory_mode == true")
	check(inv_ui.mouse_filter == Control.MOUSE_FILTER_IGNORE, "1.5 InventoryUI mouse_filter is MOUSE_FILTER_IGNORE")

	var left_rect := inv_ui._left_panel.get_global_rect()
	var right_rect := inv_ui._right_panel.get_global_rect()
	var center_gap := right_rect.position.x - left_rect.end.x
	check(not left_rect.intersects(right_rect) and center_gap > 100.0,
		"1.6 _left_panel and _right_panel do not overlap and leave open center space (gap=%.1fpx)" % center_gap)

	# ── 2. Inline Liquid Transfer (Phase 2) ─────────────────────────────────
	inv.reset()
	var src_vial := ItemInstance.new("glass_vial", 1, 100.0, {"gel_paste": 2.0})
	var dst_vial := ItemInstance.new("glass_vial", 1, 100.0, {})
	inv.add_instance(src_vial)
	inv.add_instance(dst_vial)
	inv_ui.refresh()
	await process_frame

	var pour_started := inv_ui._try_pour(src_vial, dst_vial)
	await process_frame
	var visible_confirm_dialogs := 0
	for dlg in root.find_children("*", "ConfirmationDialog", true, false):
		if dlg is Window and (dlg as Window).visible:
			visible_confirm_dialogs += 1

	check(pour_started and inv_ui.get_right_mode() == "transfer" and inv_ui._transfer_view.visible,
		"2.1 _try_pour switches right_mode to 'transfer' and shows _transfer_view")
	check(visible_confirm_dialogs == 0, "2.2 Inline liquid transfer does not open a modal ConfirmationDialog")

	inv_ui._transfer_slider.value = 1.25
	inv_ui._transfer_confirm_btn.pressed.emit()
	await process_frame

	check(is_equal_approx(src_vial.get_contents_total_units(), 0.75) and is_equal_approx(dst_vial.get_contents_total_units(), 1.25),
		"2.3 Confirming transfer moves exact liquid units (src=%.2f, dst=%.2f)" % [src_vial.get_contents_total_units(), dst_vial.get_contents_total_units()])
	check(inv_ui.get_right_mode() == "details" and not inv_ui._transfer_view.visible,
		"2.4 Confirming transfer returns to 'details' mode")

	# ── 3. Right-Click Quick-Open (Phase 2) ─────────────────────────────────
	inv.reset()
	var bowl := ItemInstance.new("wood_bowl", 1, 100.0)
	var wand := ItemInstance.new("simple_wand", 1, 100.0)
	inv.add_instance(bowl)
	inv.add_instance(wand)
	inv_ui.open_panel()
	inv_ui.refresh()
	await process_frame
	await process_frame

	var details_width := inv_ui._right_panel.get_global_rect().size.x
	var details_offset_left := inv_ui._right_panel.offset_left

	var bowl_cell := _find_grid_cell_for(inv_ui._grid_widget, bowl)
	check(bowl_cell != null, "3.0 Found wood_bowl cell in _grid_widget")
	if bowl_cell != null:
		_right_click_control(bowl_cell)
	await process_frame
	await process_frame

	var brewing_width := inv_ui._right_panel.get_global_rect().size.x
	var brewing_offset_left := inv_ui._right_panel.offset_left
	check(inv_ui.get_right_mode() == "brewing" and brew_ui.visible,
		"3.1 Right-clicking wood_bowl opens right_mode == 'brewing'")
	check(brewing_width > details_width and brewing_offset_left < details_offset_left and inv_ui._left_panel.visible,
		"3.2 Brewing mode expands _right_panel leftward (%.0f -> %.0f) while keeping _left_panel visible" % [details_width, brewing_width])

	var wand_cell := _find_grid_cell_for(inv_ui._grid_widget, wand)
	check(wand_cell != null, "3.3 Found simple_wand cell in _grid_widget")
	if wand_cell != null:
		_right_click_control(wand_cell)
	await process_frame
	await process_frame

	check(inv_ui.get_right_mode() == "wand" and wand_ui.visible and not wand_ui._left_panel.visible,
		"3.4 Right-clicking simple_wand opens right_mode == 'wand' and hides wand_assembly_ui._left_panel")

	inv_ui._right_back_btn.pressed.emit()
	await process_frame
	await process_frame

	var collapsed_width := inv_ui._right_panel.get_global_rect().size.x
	check(inv_ui.get_right_mode() == "details" and is_equal_approx(collapsed_width, details_width),
		"3.5 Clicking 返回 collapses _right_panel back to 'details' mode (width=%.0f)" % collapsed_width)

	# ── 4. Free-Mix Continuous Mortar Grinding (Phase 3) ────────────────────
	inv.reset()
	var mortar_bowl := ItemInstance.new("wood_bowl", 1, 100.0)
	inv.add_instance(mortar_bowl)
	inv.add_item("mat_gel", 2)
	inv_ui.open_portable_mortar(mortar_bowl)
	await process_frame
	await process_frame

	var drop_pos := brew_ui._stage_holder.get_global_rect().get_center()
	for _i in range(2):
		var gel_idx := -1
		for si in range(inv.stacks.size()):
			if inv.stacks[si].item_id == "mat_gel":
				gel_idx = si
				break
		check(gel_idx >= 0, "4.0 Found mat_gel stack before dropping into mortar")
		if gel_idx >= 0:
			var info := InventoryGridWidget.build_item_info_for_instance(inv.stacks[gel_idx], gel_idx)
			var accepted := brew_ui.try_drop_external_item(info, drop_pos)
			check(accepted, "4.1 Embedded brewing_ui accepts mat_gel via try_drop_external_item")

	check(brew_ui._active_inputs.size() == 2 and inv.get_item_count("mat_gel") == 0,
		"4.2 Both mat_gel units loaded into mortar active inputs")

	var guard := 0
	while brew_ui._is_grinding and guard < 60:
		brew_ui._advance_grinding(35.0, true)
		guard += 1
	await process_frame

	var gel_paste_amt := float(mortar_bowl.contents.get("gel_paste", 0.0))
	var leftover_gel_stacks := 0
	for s in inv.stacks:
		if s.item_id == "mat_gel":
			leftover_gel_stacks += s.count
	check(absf(gel_paste_amt - 2.0) < 0.05,
		"4.3 Grinding 2 mat_gel produces ~2.0 gel_paste (got %.3f)" % gel_paste_amt)
	check(leftover_gel_stacks == 0 and brew_ui._active_inputs.is_empty(),
		"4.4 Grinding 2 mat_gel leaves ZERO half-used mat_gel returned to inventory (leftover=%d)" % leftover_gel_stacks)

	# Free-mix: 1 mat_gel + 2 mat_moss -> BOTH gel_paste (~1.0) and potion_jump (~1.0)
	mortar_bowl.contents.clear()
	mortar_bowl.durability = 100.0
	inv.add_item("mat_gel", 1)
	inv.add_item("mat_moss", 2)
	inv.inventory_changed.emit()
	await process_frame

	for target_id in ["mat_gel", "mat_moss", "mat_moss"]:
		var idx := -1
		for si in range(inv.stacks.size()):
			if inv.stacks[si].item_id == target_id:
				idx = si
				break
		if idx >= 0:
			var info := InventoryGridWidget.build_item_info_for_instance(inv.stacks[idx], idx)
			brew_ui.try_drop_external_item(info, drop_pos)

	guard = 0
	while brew_ui._is_grinding and guard < 80:
		brew_ui._advance_grinding(35.0, true)
		guard += 1
	await process_frame

	var mix_gel := float(mortar_bowl.contents.get("gel_paste", 0.0))
	var mix_jump := float(mortar_bowl.contents.get("potion_jump", 0.0))
	check(absf(mix_gel - 1.0) < 0.05 and absf(mix_jump - 1.0) < 0.05,
		"4.5 Free-mix 1 mat_gel + 2 mat_moss produces BOTH gel_paste (%.3f) and potion_jump (%.3f)" % [mix_gel, mix_jump])
	check(inv.get_item_count("mat_gel") == 0 and inv.get_item_count("mat_moss") == 0,
		"4.6 Free-mix consumes all inputs cleanly with zero leftovers")

	# Collapsible recipe drawer & +1 quick-add
	mortar_bowl.contents.clear()
	mortar_bowl.durability = 100.0
	inv.add_item("mat_gel", 2)
	inv.inventory_changed.emit()
	await process_frame

	check(not brew_ui._recipe_drawer_panel.visible, "4.7 Recipe drawer starts collapsed")
	brew_ui._recipe_drawer_btn.button_pressed = true
	await process_frame
	check(brew_ui._recipe_drawer_panel.visible and brew_ui._recipe_drawer_list.get_child_count() > 0,
		"4.8 Toggling recipe drawer opens _recipe_drawer_panel with recipes")

	var plus_one_btn := _find_enabled_quick_add_button(brew_ui._recipe_drawer_list)
	check(plus_one_btn != null and not plus_one_btn.disabled, "4.9 Found enabled '+1 投料' quick-add button in recipe drawer")
	if plus_one_btn != null:
		plus_one_btn.pressed.emit()
	await process_frame
	check(brew_ui._active_inputs.size() >= 1 and inv.get_item_count("mat_gel") < 2,
		"4.10 Clicking '+1' quick-add adds ingredients to mortar bowl (active_inputs=%d)" % brew_ui._active_inputs.size())

	brew_ui._recipe_drawer_btn.button_pressed = false
	await process_frame
	check(not brew_ui._recipe_drawer_panel.visible, "4.11 Toggling recipe drawer closes _recipe_drawer_panel")

	# ── 5. Embedded Crafting & C Hotkey (Phase 4) ───────────────────────────
	inv_ui.close_panel()
	await process_frame
	game._open_crafting_panel()
	await process_frame
	await process_frame

	check(inv_ui.visible and inv_ui.get_right_mode() == "crafting",
		"5.1 _open_crafting_panel() opens InventoryUI in 'crafting' mode")
	check(craft_ui.embedded_mode and craft_ui.visible,
		"5.2 CraftingMinigame is visible with embedded_mode == true")
	check(not game.menu_shade.visible and game.player.input_locked_by_ui,
		"5.3 Embedded crafting locks player input and keeps the floating layout")

	inv_ui.return_to_details()
	await process_frame
	check(inv_ui.get_right_mode() == "details" and inv_ui._craft_shortcut_btn.visible,
		"5.4 Returning to 'details' shows _craft_shortcut_btn")
	inv_ui._craft_shortcut_btn.pressed.emit()
	await process_frame
	check(inv_ui.get_right_mode() == "crafting" and craft_ui.visible,
		"5.5 Clicking _craft_shortcut_btn from 'details' switches to 'crafting'")

	# ── 6. Embedded Wand Assembly External Drop (Phase 4) ────────────────────
	inv.reset()
	var test_wand := ItemInstance.new("simple_wand", 1, 100.0)
	var test_vial := ItemInstance.new("glass_vial", 1, 100.0, {"gel_paste": 1.5})
	inv.add_instance(test_wand)
	inv.add_instance(test_vial)
	inv_ui.open_wand_assembly(test_wand)
	await process_frame
	await process_frame

	check(wand_ui.embedded_mode and wand_ui.visible and not wand_ui._left_panel.visible,
		"6.1 Opening wand in InventoryUI sets embedded_mode == true and hides wand_assembly_ui._left_panel")
	var quick_inserted := wand_ui.try_quick_insert_external_item(test_vial)
	await process_frame
	var loaded_inlet := WandAssembly.get_inlet_bottle(test_wand, 0)
	check(quick_inserted and loaded_inlet != null and loaded_inlet.item_id == "glass_vial",
		"6.2 try_quick_insert_external_item loads glass_vial into inlet socket 0")

	# ── 7. Drag-to-Player Use & Drag-to-Ground Drop (Phase 1) ───────────────
	var sample_consumable := ItemInstance.new("mat_gel", 1)
	var sample_drinkable := ItemInstance.new("glass_vial", 1, 100.0, {"gel_paste": 1.0})
	var sample_fuel := ItemInstance.new("glass_vial", 1, 100.0, {"fuel": 1.0})
	var sample_bowl := ItemInstance.new("wood_bowl", 1)

	check(InventoryUI.can_use_item_on_player(sample_consumable) == true,
		"7.1 can_use_item_on_player(consumable) == true")
	check(InventoryUI.can_use_item_on_player(sample_drinkable) == true,
		"7.2 can_use_item_on_player(filled_drinkable_vial) == true")
	check(InventoryUI.can_use_item_on_player(sample_fuel),
		"7.3 fuel vial can be drunk")
	check(InventoryUI.can_use_item_on_player(sample_bowl) == false,
		"7.4 can_use_item_on_player(wood_bowl) == false")

	inv.reset()
	inv.add_item("mat_gel", 2)
	inv_ui.return_to_details()
	inv_ui.open_panel()
	await process_frame
	await process_frame

	var lrect := inv_ui._left_panel.get_global_rect()
	var rrect := inv_ui._right_panel.get_global_rect()
	var open_world_pt := Vector2((lrect.end.x + rrect.position.x) * 0.5, lrect.position.y + 120.0)
	check(not inv_ui._is_point_in_ui_panels(open_world_pt),
		"7.5 Computed open-world point lies outside all floating UI panels")

	var use_calls := []
	var drop_calls := []
	var drag_events := []
	inv_ui.use_requested.connect(func(idx: int): use_calls.append(idx))
	inv_ui.drop_requested.connect(func(idx: int, cnt: int): drop_calls.append([idx, cnt]))
	inv_ui.drag_world_state_changed.connect(func(active: bool, item: ItemInstance, pos: Vector2, can_use: bool):
		drag_events.append({"active": active, "item": item, "pos": pos, "can_use": can_use})
	)

	var orig_cb := inv_ui.is_point_over_player_cb
	var gel_inst := inv.stacks[0]
	var gel_info := InventoryGridWidget.build_item_info_for_instance(gel_inst, 0)

	# Drag over player -> drag_world_state_changed(true, ..., true)
	inv_ui.is_point_over_player_cb = func(_pt: Vector2) -> bool: return true
	drag_events.clear()
	inv_ui._on_grid_item_drag_moved(gel_info, open_world_pt)
	var saw_usable_drag := false
	for ev in drag_events:
		if bool(ev["active"]) and ev["item"] == gel_inst and bool(ev["can_use"]):
			saw_usable_drag = true
			break
	check(saw_usable_drag, "7.6 Dragging consumable over player triggers drag_world_state_changed(true, ..., true)")

	# Drop over player -> emits use_requested, NOT drop_requested
	inv_ui._on_grid_item_dropped_at(gel_info, open_world_pt)
	check(use_calls.size() == 1 and drop_calls.size() == 0,
		"7.7 Dropping consumable over player emits use_requested (not drop_requested)")

	# Drop onto open ground (not over player) -> emits drop_requested, NOT use_requested
	inv_ui.is_point_over_player_cb = func(_pt: Vector2) -> bool: return false
	inv_ui._on_grid_item_dropped_at(gel_info, open_world_pt)
	check(drop_calls.size() == 1 and use_calls.size() == 1,
		"7.8 Dropping consumable onto open ground emits drop_requested (not use_requested)")

	inv_ui.is_point_over_player_cb = orig_cb

	# =========================================================================
	# 8. UX Polish: Transfer exit on item click, empty-area click return, glass hotbar
	# =========================================================================
	inv.reset()
	var t_src := ItemInstance.new("glass_vial", 1, 100.0, {"gel_paste": 2.0})
	var t_dst := ItemInstance.new("glass_vial", 1, 100.0, {})
	inv.add_instance(t_src)
	inv.add_instance(t_dst)
	inv.add_item("mat_gel", 2)
	inv.add_item("wood_bowl", 1)
	var t_wand := ItemInstance.new("simple_wand", 1, 100.0, {})
	inv.add_instance(t_wand)
	inv_ui.open_panel()
	await process_frame

	inv_ui._try_pour(t_src, t_dst)
	await process_frame
	var gel_idx := -1
	for i in range(inv.stacks.size()):
		if inv.stacks[i].item_id == "mat_gel":
			gel_idx = i
			break
	var other_info := InventoryGridWidget.build_item_info_for_instance(inv.stacks[gel_idx], gel_idx)
	inv_ui._on_grid_item_clicked(other_info)
	await process_frame
	check(inv_ui.get_right_mode() == "details" and inv_ui._selected_info.get("item_id", "") == "mat_gel",
		"8.1 Clicking another backpack item during transfer exits transfer and shows item details")

	# Empty-area click in crafting / brewing / wand returns to details
	var empty_click := InputEventMouseButton.new()
	empty_click.button_index = MOUSE_BUTTON_LEFT
	empty_click.pressed = true
	empty_click.position = Vector2(
		(inv_ui._left_panel.get_global_rect().end.x + inv_ui._right_panel.get_global_rect().position.x) * 0.5,
		40.0
	)
	inv_ui.open_crafting(null)
	await process_frame
	inv_ui._unhandled_input(empty_click)
	await process_frame
	check(inv_ui.get_right_mode() == "details", "8.2a Clicking empty space in crafting returns to details")

	inv_ui.open_brewing_browse()
	await process_frame
	inv_ui._unhandled_input(empty_click)
	await process_frame
	check(inv_ui.get_right_mode() == "details", "8.2b Clicking empty space in brewing returns to details")

	inv_ui.open_wand_assembly(t_wand)
	await process_frame
	inv_ui._unhandled_input(empty_click)
	await process_frame
	check(inv_ui.get_right_mode() == "details", "8.2c Clicking empty space in wand assembly returns to details")

	check(is_equal_approx(MainHandHUD.SLOT_BACKGROUND.a, UIPanelStyle.GLASS_SLOT_BG.a),
		"8.3 MainHandHUD active slot alpha matches left backpack GLASS_SLOT_BG")

	var player_win := game._get_player_window_pos()
	check(player_win.x >= 0.0, "8.4 _get_player_window_pos returns valid screen coords (%s)" % [str(player_win)])
	check(game._is_window_point_over_player(player_win + Vector2(68.0, 0.0)),
		"8.5 Point 68px from player snaps into player feed halo")
	check(not game._is_window_point_over_player(player_win + Vector2(180.0, 0.0)),
		"8.6 Point 180px from player stays outside feed halo (drops on ground)")

	await _test_backpack_shortcuts(game)
	game.free()
	print("=== Floating UI Redesign Verification: %d passed, %d failed ===" % [passed, failed])
	quit(0 if failed == 0 else 1)

func _test_backpack_shortcuts(game: GameRoot) -> void:
	var inv := game.inventory
	var ui := game.inventory_ui
	var brew := game.brewing_ui
	ui.return_to_details()
	inv.reset()
	var bowl := ItemInstance.new("wood_bowl")
	inv.add_instance(bowl)
	inv.add_item("mat_gel", 2)
	var gel := inv.stacks[1]
	await process_frame
	await process_frame
	var bowl_cell := _find_grid_cell_for(ui._grid_widget, bowl)
	if bowl_cell == null:
		check(false, "9.1 Wood bowl is available as a backpack drop target")
		return
	var gel_info := InventoryGridWidget.build_item_info_for_instance(gel, inv.stacks.find(gel))
	var gel_pos := _find_grid_cell_for(ui._grid_widget, gel).get_global_rect().get_center()
	_move_pointer(gel_pos)
	# Hovering the stack expands its units before they can be dragged.
	await process_frame
	await process_frame
	gel_pos = _find_grid_cell_for(ui._grid_widget, gel).get_global_rect().get_center()
	_move_pointer(gel_pos)
	_left_button(gel_pos, true)
	var bowl_pos := _find_grid_cell_for(ui._grid_widget, bowl).get_global_rect().get_center()
	_move_pointer(bowl_pos)
	_left_button(bowl_pos, false)
	check(ui.get_right_mode() == "brewing" and brew.is_using_portable_mortar(bowl)
		and brew._active_inputs.size() == 1 and inv.get_item_count("mat_gel") == 1,
		"9.1 Dropping one gel berry on the backpack bowl opens brewing and adds that berry")
	await process_frame
	await process_frame
	bowl_pos = _find_grid_cell_for(ui._grid_widget, bowl).get_global_rect().get_center()
	ui._on_grid_item_dropped_at(gel_info, bowl_pos)
	check(brew._active_inputs.size() == 2 and inv.get_item_count("mat_gel") == 0,
		"9.2 A second drop onto the same mortar preserves the first ingredient")

	var header_pos: Vector2 = ui._capacity_meter.get_global_rect().get_center()
	_move_pointer(header_pos)
	_left_button(header_pos, true)
	await process_frame
	check(ui.get_right_mode() == "brewing", "9.3 Holding a backpack press does not close the workspace")
	_move_pointer(header_pos + Vector2(22.0, 0.0))
	_move_pointer(header_pos)
	_left_button(header_pos, false)
	await process_frame
	check(ui.get_right_mode() == "brewing", "9.4 A drag back to its starting point is not a click")
	_left_button(header_pos, true)
	_left_button(header_pos, false)
	await process_frame
	check(ui.get_right_mode() == "details" and inv.get_item_count("mat_gel") == 2,
		"9.5 Clicking the backpack header returns to details and releases staged ingredients")

	inv.add_item("mat_wood", 2)
	ui.open_crafting(null, "craft_wood_bowl")
	game.crafting_ui._on_start_forging()
	var press := InputEventKey.new()
	press.keycode = KEY_SPACE
	press.pressed = true
	Input.parse_input_event(press)
	Input.flush_buffered_events()
	await process_frame
	await process_frame
	check(game.crafting_ui._is_charging and game.player.state != PlayerController.MoveState.CHARGING,
		"9.6 Holding Space charges the forge hammer while the player stays grounded")
	game.player.state = PlayerController.MoveState.CHARGING
	var release := InputEventKey.new()
	release.keycode = KEY_SPACE
	Input.parse_input_event(release)
	Input.flush_buffered_events()
	check(game.player.state == PlayerController.MoveState.IDLE, "9.7 Releasing forge Space cannot launch an existing jump charge")
	await process_frame
	var cell := _find_grid_cell_for(ui._grid_widget, bowl)
	var point := cell.get_global_rect().get_center()
	_move_pointer(point)
	_left_button(point, true)
	_left_button(point, false)
	await process_frame
	check(ui.get_right_mode() == "details" and ui._selected_info.get("inst") == bowl,
		"9.8 Clicking an item in crafting opens the details for that item")
