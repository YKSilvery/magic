extends SceneTree

const BrewingMinigame := preload("res://scripts/ui/brewing_minigame.gd")
const InventoryUI := preload("res://scripts/ui/inventory_ui.gd")
const SlimeStats := preload("res://scripts/player/slime_stats.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		push_error("FAIL: " + msg)
		print("FAIL: ", msg)


func _approx(a: float, b: float, eps: float = 0.001) -> bool:
	return absf(a - b) <= eps


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_two_gel_fruits()
	_test_two_moss_one_gel()
	_test_shared_ingredient_multi_recipes()
	_test_wood_bowl_efficiency()
	await _test_tooltip_cleared_on_brew_finish_leftover_and_hide()
	await _test_inventory_ui_tooltip_cleared_on_grid_refresh_and_hide()

	print("test_brewing_free_mix: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _test_two_gel_fruits() -> void:
	var plan := BrewingMinigame.compute_free_mix_plan_from_units(
		{"mat_gel": 2.0},
		ItemDatabase.get_mortar_recipes()
	)
	_check(bool(plan.get("valid", false)), "2x mat_gel forms a valid free-mix plan")
	var outputs: Dictionary = plan.get("outputs", {})
	var consumed: Dictionary = plan.get("total_consumed", {})
	_check(_approx(float(outputs.get("gel_paste", 0.0)), 2.0), "2x mat_gel produces 2.0 gel_paste (got %.3f)" % float(outputs.get("gel_paste", 0.0)))
	_check(_approx(float(consumed.get("mat_gel", 0.0)), 2.0), "2x mat_gel consumes full 2.0 mat_gel (got %.3f)" % float(consumed.get("mat_gel", 0.0)))
	var single_plan := BrewingMinigame.compute_free_mix_plan_from_units({"mat_gel": 1.0}, ItemDatabase.get_mortar_recipes())
	_check(float(plan.get("total_work", 0.0)) < float(single_plan.get("total_work", 0.0)) * 2.0, "2x batch uses diminishing marginal work curve")


func _test_two_moss_one_gel() -> void:
	var plan := BrewingMinigame.compute_free_mix_plan_from_units(
		{"mat_moss": 2.0, "mat_gel": 1.0},
		ItemDatabase.get_mortar_recipes()
	)
	_check(bool(plan.get("valid", false)), "2x mat_moss + 1x mat_gel forms a valid free-mix plan")
	var outputs: Dictionary = plan.get("outputs", {})
	var consumed: Dictionary = plan.get("total_consumed", {})
	_check(_approx(float(outputs.get("potion_jump", 0.0)), 1.0), "2x mat_moss + 1x mat_gel produces 1.0 potion_jump")
	_check(_approx(float(outputs.get("gel_paste", 0.0)), 1.0), "2x mat_moss + 1x mat_gel produces 1.0 gel_paste")
	_check(_approx(float(consumed.get("mat_moss", 0.0)), 2.0), "Consumes all 2.0 mat_moss")
	_check(_approx(float(consumed.get("mat_gel", 0.0)), 1.0), "Consumes all 1.0 mat_gel")


func _test_shared_ingredient_multi_recipes() -> void:
	var synthetic_recipes: Array[Dictionary] = [
		{
			"id": "r_ab",
			"inputs": [{"item_id": "item_a", "count": 1}, {"item_id": "item_b", "count": 1}],
			"output_id": "liq_ab",
			"output_units": 1.0,
			"work_required": 100.0,
			"bowl_wear": 8.0,
		},
		{
			"id": "r_ac",
			"inputs": [{"item_id": "item_a", "count": 1}, {"item_id": "item_c", "count": 1}],
			"output_id": "liq_ac",
			"output_units": 1.0,
			"work_required": 100.0,
			"bowl_wear": 8.0,
		},
	]
	var plan := BrewingMinigame.compute_free_mix_plan_from_units(
		{"item_a": 1.0, "item_b": 1.0, "item_c": 1.0},
		synthetic_recipes
	)
	_check(bool(plan.get("valid", false)), "A+B and A+C with 1 each is valid")
	var outputs: Dictionary = plan.get("outputs", {})
	var consumed: Dictionary = plan.get("total_consumed", {})
	_check(_approx(float(outputs.get("liq_ab", 0.0)), 0.5), "A+B gets 0.5 output (got %.4f)" % float(outputs.get("liq_ab", 0.0)))
	_check(_approx(float(outputs.get("liq_ac", 0.0)), 0.5), "A+C gets 0.5 output (got %.4f)" % float(outputs.get("liq_ac", 0.0)))
	_check(_approx(float(consumed.get("item_a", 0.0)), 1.0), "Shared item A is fully consumed (1.0, got %.4f)" % float(consumed.get("item_a", 0.0)))
	_check(_approx(float(consumed.get("item_b", 0.0)), 0.5), "Item B consumes 0.5 (got %.4f)" % float(consumed.get("item_b", 0.0)))
	_check(_approx(float(consumed.get("item_c", 0.0)), 0.5), "Item C consumes 0.5 (got %.4f)" % float(consumed.get("item_c", 0.0)))

	# With 2 A + 1 B + 1 C, both get full 1.0
	var plan_full := BrewingMinigame.compute_free_mix_plan_from_units(
		{"item_a": 2.0, "item_b": 1.0, "item_c": 1.0},
		synthetic_recipes
	)
	var out_full: Dictionary = plan_full.get("outputs", {})
	_check(_approx(float(out_full.get("liq_ab", 0.0)), 1.0) and _approx(float(out_full.get("liq_ac", 0.0)), 1.0), "2A+1B+1C yields 1.0 A+B and 1.0 A+C")


func _test_wood_bowl_efficiency() -> void:
	var wood_def := ItemDatabase.get_item("wood_bowl")
	var stone_def := ItemDatabase.get_item("stone_mortar")
	_check(wood_def != null and _approx(wood_def.mortar_efficiency, 0.35), "wood_bowl mortar_efficiency buffed to 0.35 (got %.2f)" % (wood_def.mortar_efficiency if wood_def != null else -1.0))
	_check(stone_def != null and wood_def.mortar_efficiency < stone_def.mortar_efficiency, "wood_bowl remains below stone_mortar progression")


func _find_stack_index(inv: Inventory, item_id: String) -> int:
	for i in range(inv.stacks.size()):
		if inv.stacks[i] != null and inv.stacks[i].item_id == item_id:
			return i
	return -1


func _test_tooltip_cleared_on_brew_finish_leftover_and_hide() -> void:
	var inv := Inventory.new()
	var base := PersistentBase.new()
	var bowl := ItemInstance.new("wood_bowl")
	inv.add_instance(bowl)
	inv.add_item("mat_gel", 2)
	inv.add_item("mat_resin", 1)

	var brewing := BrewingMinigame.new()
	root.add_child(brewing)
	await process_frame
	brewing.setup(inv, base)
	brewing.open_portable_panel(bowl)
	await process_frame

	# Drop mat_gel + mat_resin into the bowl
	var gel_idx := _find_stack_index(inv, "mat_gel")
	_check(brewing._accept_dropped_item({"stack_index": gel_idx}), "Dropped mat_gel into mortar bowl")
	var resin_idx := _find_stack_index(inv, "mat_resin")
	_check(brewing._accept_dropped_item({"stack_index": resin_idx}), "Dropped mat_resin into mortar bowl")

	# Hover the mat_resin chip in _input_row
	var resin_chip: Control = null
	for child in brewing._input_row.get_children():
		if String(child.get_meta("item_id", "")) == "mat_resin":
			resin_chip = child as Control
			break
	_check(resin_chip != null, "mat_resin input chip exists in _input_row")
	if resin_chip != null:
		brewing._set_item_hover("mat_resin", 1, -1, resin_chip)
		_check(brewing._item_tooltip.visible and brewing._hovered_item_id == "mat_resin", "Tooltip visible for hovered mat_resin chip before brew completion")

	# Grind until mat_gel finishes and mat_resin is returned as leftover
	var safety := 0
	while brewing.is_actively_grinding() and safety < 40:
		brewing._advance_grinding(45.0, true, 0.0)
		safety += 1
	_check(not brewing.is_actively_grinding(), "Grinding completed cleanly")
	_check(inv.get_item_count("mat_resin") == 1, "Leftover mat_resin returned to inventory on brew completion")
	_check(brewing._hovered_item_id.is_empty() and brewing._hovered_control == null, "Brewing hover state cleared on brew completion & leftover return")
	_check(not brewing._item_tooltip.visible, "Brewing tooltip hidden on brew completion & leftover return")
	brewing._process(0.016)
	_check(not brewing._item_tooltip.visible, "Brewing tooltip stays hidden after _process tick")

	# Test bowl-full branch clears tooltip
	bowl.contents["gel_paste"] = bowl.get_channel_capacity()
	var gel2_idx := _find_stack_index(inv, "mat_gel")
	_check(brewing._accept_dropped_item({"stack_index": gel2_idx}), "Dropped second mat_gel into full bowl")
	if brewing._input_row.get_child_count() > 0:
		var chip0 := brewing._input_row.get_child(0) as Control
		brewing._set_item_hover("mat_gel", 1, -1, chip0)
		_check(brewing._item_tooltip.visible, "Tooltip visible before bowl-full grind attempt")
	brewing._advance_grinding(40.0, true, 0.0)
	_check(brewing._hovered_item_id.is_empty() and not brewing._item_tooltip.visible, "Tooltip cleared when bowl is full during grinding")

	# Test direct hide (visible = false) clears tooltip via NOTIFICATION_VISIBILITY_CHANGED
	if brewing._input_row.get_child_count() > 0:
		var chip0 := brewing._input_row.get_child(0) as Control
		brewing._set_item_hover("mat_gel", 1, -1, chip0)
		_check(brewing._item_tooltip.visible, "Tooltip visible before direct hide")
	brewing.visible = false
	_check(brewing._hovered_item_id.is_empty() and not brewing._item_tooltip.visible, "Tooltip cleared when brewing panel is hidden directly")

	# Test close_panel clears tooltip
	brewing.open_portable_panel(bowl)
	await process_frame
	brewing._set_item_hover("mat_gel", 1, 1, brewing._product_icon)
	_check(brewing._item_tooltip.visible, "Tooltip visible before close_panel")
	brewing.close_panel()
	_check(brewing._hovered_item_id.is_empty() and not brewing._item_tooltip.visible, "Tooltip cleared on close_panel")

	brewing.queue_free()
	inv.free()
	base.free()
	await process_frame


func _test_inventory_ui_tooltip_cleared_on_grid_refresh_and_hide() -> void:
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	var base := PersistentBase.new()
	var bowl := ItemInstance.new("wood_bowl")
	inv.add_instance(bowl)
	inv.add_item("mat_gel", 1)
	inv.add_item("mat_resin", 1)

	var inv_ui := InventoryUI.new()
	var brewing := BrewingMinigame.new()
	root.add_child(inv_ui)
	root.add_child(brewing)
	await process_frame

	inv_ui.setup(stats, inv, null)
	brewing.setup(inv, base)
	inv_ui.attach_workspaces(brewing, null, null, null)
	inv_ui.open_portable_mortar(bowl)
	await process_frame

	# Simulate hovering mat_resin in the left inventory grid
	var resin_idx := _find_stack_index(inv, "mat_resin")
	var resin_inst := inv.stacks[resin_idx]
	inv_ui._on_grid_item_hovered({
		"item_id": "mat_resin",
		"inst": resin_inst,
		"stack_index": resin_idx,
		"count": 1,
		"durability": 100.0,
	})
	_check(inv_ui._item_tooltip.visible and not inv_ui._hovered_tooltip_info.is_empty(), "InventoryUI tooltip visible when hovering mat_resin cell")

	# Returning mat_resin from mortar triggers inventory_changed -> refresh() -> grid rebuild
	inv.add_item("mat_resin", 1)
	await process_frame
	inv_ui._process(0.016)
	_check(inv_ui._hovered_tooltip_info.is_empty() and not inv_ui._item_tooltip.visible, "InventoryUI tooltip cleared after grid refresh invalidates hovered cell")

	# Simulate stale hover again and hide InventoryUI
	inv_ui._on_grid_item_hovered({
		"item_id": "mat_resin",
		"inst": resin_inst,
		"stack_index": resin_idx,
		"count": 2,
		"durability": 100.0,
	})
	_check(inv_ui._item_tooltip.visible, "InventoryUI tooltip visible before close")
	inv_ui.close_panel(false)
	_check(inv_ui._hovered_tooltip_info.is_empty() and not inv_ui._item_tooltip.visible, "InventoryUI tooltip cleared on close_panel")

	inv_ui.queue_free()
	stats.free()
	inv.free()
	base.free()
	await process_frame
