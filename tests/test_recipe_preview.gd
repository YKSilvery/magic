extends SceneTree

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	failures += int(not ok)
	print("[PASS] " if ok else "[FAIL] ", message)

func preview_row(list: Control, id: String) -> Button:
	for child in list.get_children():
		if child.has_meta("locked_info") and child.get_meta("locked_recipe_id", "") == id:
			return child
	return null

func run() -> void:
	RecipeUnlockManager.reset_defaults()
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	var manager := RecipeUnlockManager.new()
	var player := Node3D.new()
	var platform := PhysicalItem.new()
	platform.setup_raw("advanced_platform", 1)
	platform.freeze = true
	var station := PhysicalItem.new()
	station.setup_raw("alchemy_workbench", 1)
	station.freeze = true
	var craft := CraftingMinigame.new()
	var brew := BrewingMinigame.new()
	for node in [stats, inv, manager, player, platform, station, craft, brew]:
		root.add_child(node)
	inv.setup(stats)
	craft.setup(inv, player)
	brew.setup(inv, null)
	for part in ItemDatabase.recipe_inputs(ItemDatabase.get_recipe("craft_distiller")):
		inv.add_item(part.item_id, part.count)
	craft.open_panel(platform)
	manager.catalog_changed.connect(craft.refresh_recipe_catalog, CONNECT_DEFERRED)
	var hidden := preview_row(craft._recipe_list, "")
	check(hidden != null and hidden.disabled and hidden.text == "???" and hidden.icon == null
			and not hidden.accessibility_name.contains("礁甲"), "Later recipe has no identifying details")
	check(not craft.select_recipe_by_id("craft_reef_flask"), "Direct selection cannot reveal later recipes")
	var row := preview_row(craft._recipe_list, "craft_distiller")
	check(row != null and not row.disabled, "Current layer preview opens from the forge")
	if row != null:
		row.pressed.emit()
	check(craft._selected_recipe.id == "craft_distiller" and craft._ingredient_list.get_child_count() == 6
			and "晶能浮石" in craft._chain_note_lbl.text and "高级合成平台" in craft._chain_note_lbl.text, "Ingredients, station and first win shown")
	craft._on_start_forging()
	check(craft._start_btn.disabled and not craft._is_forging and inv.get_item_count("mat_ancient_core") == 1, "Preview cannot forge even with all inputs")
	RecipeUnlockManager.claim_first_win("crystal_floatstone")
	await process_frame
	check(not craft._start_btn.disabled and not RecipeUnlockManager.is_viewed("craft_distiller")
			and preview_row(craft._recipe_list, "craft_distiller") == null, "Learning enables the open recipe and preserves unread status")
	RecipeUnlockManager.enter_layer(2)
	await process_frame
	check(preview_row(craft._recipe_list, "craft_reef_flask") != null and craft.select_recipe_by_id("craft_reef_flask"), "New layer reveals its preview")
	RecipeUnlockManager.reset_defaults()
	await process_frame
	check(craft._selected_recipe.is_empty() and craft._recipe_title_lbl.text.is_empty()
			and craft._current_preview_id.is_empty() and craft._ingredient_list.get_child_count() == 0, "Returning to layer one clears the later selection")
	craft.close_panel()

	brew.set_embedded_mode(true)
	inv.add_item("wood_bowl", 1)
	brew.open_portable_panel(inv.get_mortar_tools()[0])
	brew._recipe_drawer_btn.button_pressed = true
	row = preview_row(brew._recipe_drawer_list, "mortar_spore_toxin")
	if row != null:
		row.pressed.emit()
	brew._on_start_grinding()
	check(row != null and brew._selected_recipe.id == "mortar_spore_toxin" and "预览" in brew._mix_preview_effort_lbl.text
			and brew._start_btn.disabled and brew._active_inputs.is_empty(), "Backpack mortar drawer previews without spending")
	# Simulate a later mortar recipe without changing the published recipe catalog.
	var toxin := ItemDatabase.get_recipe("mortar_spore_toxin")
	var original_layer: int = toxin.layer
	toxin.layer = 2
	brew.refresh_recipe_catalog()
	hidden = preview_row(brew._recipe_drawer_list, "")
	check(hidden != null and hidden.disabled and hidden.text == "???" and not hidden.accessibility_name.contains("孢子")
			and not brew.select_recipe_by_id(toxin.id) and brew._selected_recipe.is_empty(), "Drawer masks later recipes and clears stale details")
	toxin.layer = original_layer
	RecipeUnlockManager.lock_recipe("alchemy_magic_glycerin")
	brew.open_station_panel(station)
	brew._recipe_drawer_btn.button_pressed = true
	row = preview_row(brew._recipe_drawer_list, "alchemy_magic_glycerin")
	if row != null:
		row.pressed.emit()
	check(row != null and brew._selected_recipe.id == "alchemy_magic_glycerin" and brew._start_btn.disabled
			and "炼药台" in brew._mix_preview_effort_lbl.text, "Station drawer previews locked refinement")
	quit(int(failures > 0))
