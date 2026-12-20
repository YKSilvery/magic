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

func recipe_row(list: Control, id: String) -> Control:
	for child in list.get_children():
		if child.get_meta("recipe_id", "") == id:
			return child
	return null

func shows_effect(brew: BrewingMinigame, id: String, strength: float) -> bool:
	var tip := brew._item_tooltip
	if not tip.visible or not tip._properties_lbl.visible:
		return false
	for entry in tip._last_info.get("property_entries", []):
		if entry.id == id and is_equal_approx(entry.ratio, strength):
			return true
	return false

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
		check(row.get_theme_color("icon_normal_color").v < 0.65 and row.get_child_count() == 0
				and "预览" not in row.accessibility_name, "Locked tile is dark without a corner badge")
		row.pressed.emit()
	check(craft._selected_recipe.id == "craft_distiller" and craft._ingredient_list.get_child_count() == 6
			and "晶能浮石" in craft._chain_note_lbl.text and "高级合成平台" in craft._chain_note_lbl.text, "Ingredients, station and first win shown")
	craft.set_embedded_mode(true)
	craft.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	for bounds in [Vector2(680, 410), Vector2(480, 340)]:
		craft.size = bounds
		for i in 5: await process_frame
		var area := craft.get_global_rect()
		check(area.encloses(craft._start_btn.get_global_rect()) and area.encloses(craft._bar_canvas.get_global_rect()),
			"Six-ingredient recipe keeps both forge controls inside %s" % bounds)
		if bounds.x == 680:
			check(not craft._recipe_scroll.get_v_scroll_bar().visible, "Distiller ingredients fit the standard workspace without scrolling")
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

	brew.open_browse_panel()
	var initial_id: String = brew._selected_recipe.id
	var water := recipe_row(brew._recipe_list, "mortar_bubble_water")
	water.mouse_entered.emit()
	check(shows_effect(brew, "wet", 0.5) and shows_effect(brew, "damage_strength", 0.35)
			and shows_effect(brew, "adhesion", 0.2), "Hover shows actual per-unit properties without Shift or materials")
	water.mouse_exited.emit()
	check(not brew._item_tooltip.visible, "Recipe hover clears on mouse exit")
	brew.set_embedded_mode(true)
	brew._recipe_drawer_btn.button_pressed = true
	var drawer := brew._recipe_drawer_list
	recipe_row(drawer, "mortar_fuel").mouse_entered.emit()
	check(shows_effect(brew, "flammable", 1.0) and "每批产出 2 份" in brew._item_tooltip._body_lbl.text, "Two units of fuel still show 100 percent per unit")
	var frost := recipe_row(drawer, "alchemy_frost_shard_mixture")
	frost.mouse_entered.emit()
	check(shows_effect(brew, "frost", 0.75) and shows_effect(brew, "damage_strength", 0.55)
			and "需要炼药台" in brew._item_tooltip._body_lbl.text and frost.find_children("*", "Button", true, false)[0].disabled,
			"Refinement preview works without a station, leaving refinement disabled")
	check(brew._selected_recipe.id == initial_id and brew._active_inputs.is_empty()
			and not RecipeUnlockManager.is_viewed("alchemy_frost_shard_mixture"), "Hover never selects, spends or marks a recipe as viewed")
	inv.add_item("wood_bowl", 1)
	brew.open_portable_panel(inv.get_mortar_tools()[0])
	brew._recipe_drawer_btn.button_pressed = true
	row = preview_row(brew._recipe_drawer_list, "mortar_spore_toxin")
	if row != null:
		row.mouse_entered.emit()
		check(shows_effect(brew, "blind", 0.70) and "首次击败" in brew._item_tooltip._body_lbl.text, "Locked preview preserves both properties and unlock hint")
		row.pressed.emit()
	brew._on_start_grinding()
	check(row != null and brew._selected_recipe.id == "mortar_spore_toxin" and "首次击败" in brew._mix_preview_effort_lbl.text and "预览" not in brew._mix_preview_effort_lbl.text
			and brew._start_btn.disabled and brew._active_inputs.is_empty(), "Backpack mortar drawer previews without spending")
	# Simulate a later mortar recipe without changing the published recipe catalog.
	var toxin := ItemDatabase.get_recipe("mortar_spore_toxin")
	var original_layer: int = toxin.layer
	toxin.layer = 2
	brew.refresh_recipe_catalog()
	hidden = preview_row(brew._recipe_drawer_list, "")
	check(hidden != null and hidden.disabled and hidden.text == "???" and not hidden.accessibility_name.contains("孢子")
			and not brew.select_recipe_by_id(toxin.id) and brew._selected_recipe.is_empty(), "Drawer masks later recipes and clears stale details")
	hidden.mouse_entered.emit()
	check(not brew._item_tooltip._properties_lbl.visible and brew._item_tooltip._title_lbl.text == "???"
			and not brew._item_tooltip._last_info.has("property_entries"), "Future potion hover reveals no properties")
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
