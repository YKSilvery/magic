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

	# 1. Pixelation size check (world + minigame panels)
	_assert(GameConfig.RENDER_WIDTH == 480 and GameConfig.RENDER_HEIGHT == 270, "World resolution updated to 480x270 for chunkier pixels")

	# 2. ResourceNode overhead HP bar & burst-on-break random drops
	var rn := ResourceNode.new()
	rn.setup("mat_gel", 3)
	_assert(rn._hp_bar_mesh != null and not rn._hp_bar_mesh.visible, "ResourceNode overhead status bar is hidden at full HP before interaction")
	var h1 := rn.apply_harvest_attack(20.0)
	_assert(bool(h1["hit"]) and int(h1["dropped"]) == 0 and not bool(h1["depleted"]), "ResourceNode hit 1 reduces HP without dropping mid-way")
	_assert(rn._hp_bar_mesh.visible, "ResourceNode overhead status bar becomes visible after interaction")
	var c1: Color = rn._hp_bar_mat.get_shader_parameter("fill_color")
	var h2 := rn.apply_harvest_attack(20.0)
	_assert(bool(h2["hit"]) and int(h2["dropped"]) == 0 and not bool(h2["depleted"]), "ResourceNode hit 2 reduces HP without dropping mid-way")
	var c2: Color = rn._hp_bar_mat.get_shader_parameter("fill_color")
	_assert(c1.is_equal_approx(ResourceNode.HP_BAR_FILL_COLOR) and c2.is_equal_approx(ResourceNode.HP_BAR_FILL_COLOR), "ResourceNode HP bar stays white without green-to-red color gradient")
	var h3 := rn.apply_harvest_attack(20.0)
	_assert(bool(h3["hit"]) and bool(h3["depleted"]) and int(h3["dropped"]) >= 2 and int(h3["dropped"]) <= 5, "ResourceNode break bursts random count (2..5) of materials")
	_assert(not rn._hp_bar_mesh.visible, "ResourceNode overhead status bar hides when depleted")
	rn.free()

	# 3. CraftingMinigame preview vs forging visibility
	var craft := CraftingMinigame.new()
	var inv := Inventory.new()
	var stats := SlimeStats.new()
	inv.setup(stats)
	inv.add_item("mat_wood", 10, 100.0)
	inv.add_item("mat_resin", 10, 100.0)
	root.add_child(craft)
	craft.setup(inv)
	craft.open_panel()
	_assert(not craft._hammer_pivot.visible and not craft._anvil_root.visible and craft._item_holder.visible, "CraftingMinigame preview hides hammer & anvil, shows item")
	_assert(craft._vp_container.stretch_shrink == 7, "CraftingMinigame pixel stretch_shrink is 7")
	craft._on_start_forging()
	_assert(craft._anvil_root.visible and craft._hammer_pivot.visible and not craft._item_holder.visible, "CraftingMinigame forging shows anvil & hammer, hides item")
	craft.queue_free()

	# 4. BrewingMinigame pixel size
	var brew := BrewingMinigame.new()
	root.add_child(brew)
	_assert(brew._vp_container.stretch_shrink == 7, "BrewingMinigame pixel stretch_shrink is 7")
	brew.queue_free()

	# 5. InventoryUI fullscreen size
	var inv_ui := InventoryUI.new()
	root.add_child(inv_ui)
	_assert(inv_ui is Control and inv_ui.anchor_right == 1.0 and inv_ui.anchor_bottom == 1.0, "InventoryUI is full-rect Control hosting near-fullscreen frame")
	inv_ui.queue_free()

	# 6. HoverTooltip concise vs Shift detailed
	var tip := HoverTooltip.new()
	root.add_child(tip)
	tip.show_info({"title": "凝胶矿", "body": "详细说明", "accent": Color.CYAN}, false, Vector2(100, 100))
	_assert(tip._title_lbl.visible and not tip._body_lbl.visible and tip._hint_lbl.visible, "HoverTooltip hides body when Shift is not held")
	tip.show_info({"title": "凝胶矿", "body": "详细说明", "accent": Color.CYAN}, true, Vector2(100, 100))
	_assert(tip._body_lbl.visible and tip._body_lbl.text == "详细说明", "HoverTooltip expands body when Shift is held")
	tip.queue_free()

	inv.free()
	stats.free()
	print("=== New Changes Verification: %d passed, %d failed ===" % [passed, failed])
	quit(0 if failed == 0 else 1)
	return true
