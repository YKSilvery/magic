extends SceneTree

const Style := preload("res://scripts/ui/ui_panel_style.gd")
const Icons := preload("res://scripts/ui/pixel_icons.gd")
const DistillerUIScript := preload("res://scripts/ui/distiller_ui.gd")
const ResearchPanelScript := preload("res://scripts/ui/research_panel.gd")
const DeveloperConsoleScript := preload("res://scripts/ui/developer_console.gd")
const ExplorationMapScript := preload("res://scripts/ui/exploration_map.gd")
const HudScene := preload("res://scenes/ui/hud.tscn")

const OUTPUT_PATH := "res://scenes/debug/ui_gallery.tscn"

const BG_COLOR := Color("#0e1518")
const CARD_BG := Color("#162126")
const CARD_BORDER := Color("#3d5454")
const SECTION_ACCENT := Color("#e8c282")
const LABEL_MUTED := Color("#9fb4b0")

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	ItemDatabase.ensure_init()
	RecipeUnlockManager.reset_defaults()
	RecipeUnlockManager.unlock_recipe("craft_distiller")
	RecipeUnlockManager.unlock_recipe("craft_advanced_tool_belt")

	var gallery := Node2D.new()
	gallery.name = "UIGallery"
	root.add_child(gallery)

	# Keep runtime mock objects outside gallery so they aren't packed into the .tscn
	var sandbox := Node3D.new()
	sandbox.name = "MockSandbox"
	root.add_child(sandbox)

	var stats := SlimeStats.new()
	sandbox.add_child(stats)
	stats.mass = 86.5
	InteractionResolver.resolve(stats, {"agility": 0.65, "wet": 0.45})

	var inv := Inventory.new()
	sandbox.add_child(inv)
	inv.setup(stats)
	inv.add_item("advanced_tool_belt", 1)
	inv.add_item("mat_ancient_core", 2)
	inv.add_item("cognition_crystal", 3)
	inv.add_item("mat_crystal", 5)
	inv.add_item("mat_metal", 6)
	inv.add_item("mat_parts", 4)
	inv.add_item("mat_resin", 4)
	inv.add_item("mat_fiber", 4)
	inv.add_item("mat_gel", 3)
	inv.add_item("mat_moss", 3)
	inv.add_item("mat_beetle_shell", 3)
	inv.add_item("refined_axe", 1)
	inv.add_item("refined_pick", 1)
	inv.add_item("ancient_wand", 1)
	inv.add_item("sling_pouch", 2)
	inv.add_item("wood_bowl", 1)

	var fuel_vial := ItemInstance.new("glass_vial")
	fuel_vial.add_mixture({"fuel": 2.4})
	inv.add_instance(fuel_vial)

	var heal_vial := ItemInstance.new("glass_vial")
	heal_vial.add_mixture({"potion_heal": 1.6, "water": 0.4})
	inv.add_instance(heal_vial)

	var distilled_vial := ItemInstance.new("glass_vial")
	distilled_vial.add_mixture({"magic_glycerin": 2.0})
	distilled_vial.distill_evaporate(1.2)
	inv.add_instance(distilled_vial)

	# Equip 4 hotbar slots
	for slot_item in [["refined_axe", 0], ["refined_pick", 1], ["ancient_wand", 2], ["sling_pouch", 3]]:
		var idx := _find_stack(inv, slot_item[0])
		if idx >= 0:
			inv.equip_to_hotbar_from_stack(idx, slot_item[1])
	inv.select_hotbar_slot(1)

	var base := PersistentBase.new()
	sandbox.add_child(base)
	base.core_fuel_units = 18.5
	base.core_durability = 88.0

	var cargo := CargoTracker.new()
	sandbox.add_child(cargo)

	var clock := SimulationClock.new()
	sandbox.add_child(clock)

	var collapse := CollapseController.new()
	sandbox.add_child(collapse)

	var world_ctrl := WorldController.new()
	sandbox.add_child(world_ctrl)

	var warp := WarpController.new()
	sandbox.add_child(warp)

	var audio := AudioSynth.new()
	sandbox.add_child(audio)

	var distiller_station := PhysicalItem.new()
	sandbox.add_child(distiller_station)
	distiller_station.setup_from_instance(ItemInstance.new("distiller"))
	distiller_station.durability = 84.0
	var st_fuel := ItemInstance.new("glass_vial")
	st_fuel.add_mixture({"fuel": 2.1})
	var st_liq := ItemInstance.new("glass_vial")
	st_liq.add_mixture({"magic_glycerin": 1.5, "water": 0.5})
	st_liq.distill_evaporate(0.9)
	distiller_station.set_distiller_fuel(st_fuel)
	distiller_station.set_distiller_liquid(st_liq)

	var brew_station := PhysicalItem.new()
	sandbox.add_child(brew_station)
	brew_station.setup_from_instance(ItemInstance.new("alchemy_workbench"))
	brew_station.durability = 70.0
	brew_station.contents = {"gel_paste": 2.0, "fuel": 1.0}

	var craft_station := PhysicalItem.new()
	sandbox.add_child(craft_station)
	craft_station.setup_from_instance(ItemInstance.new("advanced_platform"))
	craft_station.durability = 92.0

	# Canvas background (sized at the end)
	var bg_rect := ColorRect.new()
	bg_rect.name = "CanvasBackground"
	bg_rect.color = BG_COLOR
	bg_rect.position = Vector2(-120, -120)
	bg_rect.size = Vector2(5600, 6200)
	bg_rect.z_index = -100
	gallery.add_child(bg_rect)

	var cursor_y := 40.0

	# =========================================================================
	# SECTION 1: UI PANELS
	# =========================================================================
	cursor_y = _add_section_header(gallery, "Section1_UIPanels", "一、全部 UI 面板与 HUD 组件（点击任意子节点可在检查器查看样式/尺寸）", Vector2(40, cursor_y))
	cursor_y += 20.0

	var panel_specs: Array = []

	# 1. InventoryUI
	var inv_ui := InventoryUI.new()
	panel_specs.append({"name": "Panel_InventoryUI", "title": "InventoryUI · 储物与背包面板 (4格快捷栏)", "node": inv_ui, "size": Vector2(1280, 720), "init": func():
		inv_ui.setup(stats, inv, warp)
		inv_ui.open_panel()
	})

	# 2. DistillerUI
	var dist_ui := DistillerUIScript.new()
	panel_specs.append({"name": "Panel_DistillerUI", "title": "DistillerUI · 蒸馏器面板（活跃蒸馏态）", "node": dist_ui, "size": Vector2(920, 560), "init": func():
		dist_ui.setup(inv, warp)
		dist_ui.open_station_panel(distiller_station)
	})

	# 3. BrewingMinigame
	var brew_ui := BrewingMinigame.new()
	panel_specs.append({"name": "Panel_BrewingMinigame", "title": "BrewingMinigame · 炼药台面板", "node": brew_ui, "size": Vector2(1180, 680), "init": func():
		brew_ui.setup(inv, base, warp)
		brew_ui.open_station_panel(brew_station)
	})

	# 4. CraftingMinigame
	var craft_ui := CraftingMinigame.new()
	panel_specs.append({"name": "Panel_CraftingMinigame", "title": "CraftingMinigame · 制作面板（二阶高级合成平台）", "node": craft_ui, "size": Vector2(1180, 680), "init": func():
		craft_ui.setup(inv, null)
		craft_ui.open_panel(craft_station)
	})

	# 5. CoreUI
	var core_ui := CoreUI.new()
	panel_specs.append({"name": "Panel_CoreUI", "title": "CoreUI · 跃迁核心面板", "node": core_ui, "size": Vector2(780, 600), "init": func():
		core_ui.setup(base, cargo, stats, inv, warp, world_ctrl)
		core_ui.open_panel()
	})

	# 6. ResearchPanel
	var research_ui := ResearchPanelScript.new()
	panel_specs.append({"name": "Panel_ResearchPanel", "title": "ResearchPanel · 认知祭坛面板", "node": research_ui, "size": Vector2(520, 340), "init": func():
		research_ui.set("_inventory", inv)
		research_ui.show()
		research_ui.call("_refresh")
	})

	# 7. EscMenu
	var esc_ui := EscMenu.new()
	panel_specs.append({"name": "Panel_EscMenu", "title": "EscMenu · 暂停与设置菜单", "node": esc_ui, "size": Vector2(560, 520), "init": func():
		esc_ui.setup(audio, null)
		esc_ui.open_panel()
	})

	# 8. WorldLoadingScreen
	var load_ui := WorldLoadingScreen.new()
	panel_specs.append({"name": "Panel_WorldLoadingScreen", "title": "WorldLoadingScreen · 世界生成加载页", "node": load_ui, "size": Vector2(760, 400), "init": func():
		load_ui.show_loading("第一层 · 翡翠林地", 20261130)
		load_ui.update_progress(0.68, "正在放置遗迹与晶能浮石...")
	})

	# 9. HUD (scenes/ui/hud.tscn)
	var hud_ui: Control = HudScene.instantiate()
	panel_specs.append({"name": "Panel_HUD", "title": "HUD (scenes/ui/hud.tscn) · 主界面平视层", "node": hud_ui, "size": Vector2(1280, 720), "init": func():
		hud_ui.show()
		var stats_lbl := hud_ui.get_node_or_null("TopLeftPanel/VBox/StatsLabel") as Label
		if stats_lbl:
			stats_lbl.text = "质量：86.5 kg / 100.0 kg  |  负重：14.2 / 60.0 kg"
		var buff_lbl := hud_ui.get_node_or_null("TopLeftPanel/VBox/BuffLabel") as Label
		if buff_lbl:
			buff_lbl.text = "状态：敏捷 65% · 潮湿 45%"
		var world_lbl := hud_ui.get_node_or_null("TopCenterBox/ClockPanel/VBox/WorldLabel") as Label
		if world_lbl:
			world_lbl.text = "第 1 层 · 翡翠林地"
		var clock_lbl := hud_ui.get_node_or_null("TopCenterBox/ClockPanel/VBox/ClockLabel") as Label
		if clock_lbl:
			clock_lbl.text = "第 1 天  14:35"
	})

	# 10. MainHandHUD (4 slots)
	var main_hand := MainHandHUD.new()
	panel_specs.append({"name": "Panel_MainHandHUD", "title": "MainHandHUD · 底部主手快捷栏（4 格）", "node": main_hand, "size": Vector2(560, 180), "init": func():
		main_hand.setup(inv)
		main_hand.refresh()
	})

	# 11. HoverTooltip (Detailed)
	var tooltip := HoverTooltip.new()
	panel_specs.append({"name": "Panel_HoverTooltip", "title": "HoverTooltip · 悬停检视提示框（详细态）", "node": tooltip, "size": Vector2(420, 260), "init": func():
		tooltip.show_info({
			"title": "蒸馏器",
			"body": "左键蒸馏 · 蒸馏中 · 耐久 84.0%\n单件 18.0 kg\n蒸馏设施 · 消耗纯燃料持续浓缩药液\n铜晶蒸馏装置，放置后左键打开蒸馏面板。",
			"accent": Color("#c27b48"),
		}, true, Vector2(24, 24))
		tooltip.position = Vector2(24, 24)
	})

	# 12. DebugMenu
	var debug_ui := DebugMenu.new()
	panel_specs.append({"name": "Panel_DebugMenu", "title": "DebugMenu · 调试菜单", "node": debug_ui, "size": Vector2(580, 560), "init": func():
		debug_ui.setup(stats, inv, base, cargo, clock, collapse, world_ctrl)
		debug_ui.visible = true
	})

	# 13. DeveloperConsole (inner Backdrop Control)
	var dev_console := DeveloperConsoleScript.new()
	sandbox.add_child(dev_console)
	var dev_backdrop: Control = dev_console.get_child(0) as Control
	dev_console.remove_child(dev_backdrop)
	panel_specs.append({"name": "Panel_DeveloperConsole", "title": "DeveloperConsole · 开发者控制台", "node": dev_backdrop, "size": Vector2(960, 340), "init": func():
		dev_backdrop.visible = true
	})

	# 14. ExplorationMap
	var exp_map := ExplorationMapScript.new()
	panel_specs.append({"name": "Panel_ExplorationMap", "title": "ExplorationMap · 探索/传送门地图（需运行时绘制）", "node": exp_map, "size": Vector2(680, 480), "init": func():
		exp_map.visible = true
	})

	# 15. SlimeMassBarHUD + CompassHUD
	var mini_hud_box := VBoxContainer.new()
	mini_hud_box.add_theme_constant_override("separation", 18)
	var mass_bar := SlimeMassBarHUD.new()
	var compass := CompassHUD.new()
	mini_hud_box.add_child(mass_bar)
	mini_hud_box.add_child(compass)
	panel_specs.append({"name": "Panel_MassBar_Compass", "title": "SlimeMassBarHUD + CompassHUD（自定义绘制组件）", "node": mini_hud_box, "size": Vector2(580, 220), "init": func():
		mass_bar.setup(stats, inv)
		compass.set_yaw_angle(0.45)
	})

	# Place panels in neat rows with max width ~3900px
	var max_row_width := 3900.0
	var col_x := 40.0
	var row_height := 0.0
	var gap := 48.0

	for spec in panel_specs:
		var sz: Vector2 = spec["size"]
		var card_w := sz.x + 24.0
		var card_h := sz.y + 52.0
		if col_x > 40.0 and col_x + card_w > max_row_width:
			col_x = 40.0
			cursor_y += row_height + gap
			row_height = 0.0

		var card := _make_card(spec["name"], spec["title"], Vector2(col_x, cursor_y), Vector2(card_w, card_h))
		gallery.add_child(card)

		var stage := Control.new()
		stage.name = "Stage"
		stage.position = Vector2(12, 40)
		stage.size = sz
		stage.custom_minimum_size = sz
		stage.clip_contents = true
		card.add_child(stage)

		var node: Control = spec["node"]
		stage.add_child(node)
		node.size = sz
		(spec["init"] as Callable).call()

		row_height = maxf(row_height, card_h)
		col_x += card_w + gap

	# Let layout settle for 2 frames so containers compute exact rects
	await process_frame
	await process_frame

	# Detach gameplay scripts from static panel snapshots so the 2D Editor opens with 0 errors
	for child in gallery.get_children():
		if child.name.begins_with("Panel_"):
			var stage := child.get_node_or_null("Stage")
			if stage != null:
				_strip_scripts_recursive(stage)

	cursor_y += row_height + 90.0

	# =========================================================================
	# SECTION 2: ALL 85 PIXEL ICONS
	# =========================================================================
	cursor_y = _add_section_header(gallery, "Section2_PixelIcons", "二、全部像素图标（85 个：物品图标 + 界面符号 + 原始图集）", Vector2(40, cursor_y))
	cursor_y += 20.0

	var icon_names: PackedStringArray = Icons.BANK.get_animation_names()
	icon_names.sort()

	var item_icons: Array[String] = []
	var ui_icons: Array[String] = []
	for icon_id in icon_names:
		if ItemDatabase.get_item(icon_id) != null:
			item_icons.append(icon_id)
		else:
			ui_icons.append(icon_id)

	cursor_y = _build_icon_grid(gallery, "ItemIconsCard", "物品图标（%d 个）" % item_icons.size(), item_icons, Vector2(40, cursor_y), 12, true)
	cursor_y += 40.0
	cursor_y = _build_icon_grid(gallery, "UIIconsCard", "界面符号图标（%d 个）" % ui_icons.size(), ui_icons, Vector2(40, cursor_y), 12, false)
	cursor_y += 60.0

	# =========================================================================
	# SECTION 3: RAW ATLAS & PROJECT TEXTURES / IMAGES
	# =========================================================================
	cursor_y = _add_section_header(gallery, "Section3_Images", "三、图集与项目图像资源（PNG / SVG）", Vector2(40, cursor_y))
	cursor_y += 20.0

	var asset_paths := [
		"res://assets/ui/pixel_icons.png",
		"res://icon.svg",
		"res://assets/models/chests/ordinary_chest_oak.png",
		"res://assets/models/nature/Rocks_Diffuse.png",
		"res://assets/models/nature/PathRocks_Diffuse.png",
		"res://assets/models/nature/Bark_NormalTree.png",
		"res://assets/models/nature/Bark_NormalTree_Normal.png",
		"res://assets/models/nature/Leaves_NormalTree.png",
		"res://assets/models/nature/Leaves_NormalTree_C.png",
	]

	var img_x := 40.0
	var img_row_h := 0.0
	for res_path: String in asset_paths:
		var tex := load(res_path) as Texture2D
		if tex == null:
			continue
		var tex_sz := tex.get_size()
		var display_sz := tex_sz
		if res_path.ends_with("pixel_icons.png"):
			display_sz = tex_sz * 2.0
		else:
			var max_side := maxf(tex_sz.x, tex_sz.y)
			if max_side > 320.0:
				display_sz = tex_sz * (320.0 / max_side)
			elif max_side < 128.0:
				display_sz = tex_sz * (128.0 / max_side)

		var cw := maxf(260.0, display_sz.x + 28.0)
		var ch := display_sz.y + 72.0
		if img_x > 40.0 and img_x + cw > max_row_width:
			img_x = 40.0
			cursor_y += img_row_h + 32.0
			img_row_h = 0.0

		var short_name := res_path.get_file()
		var card := _make_card("Asset_" + short_name.get_basename(), "%s (%dx%d)" % [short_name, int(tex_sz.x), int(tex_sz.y)], Vector2(img_x, cursor_y), Vector2(cw, ch))
		gallery.add_child(card)

		var tr := TextureRect.new()
		tr.name = "Preview"
		tr.texture = tex
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if res_path.ends_with("pixel_icons.png") else CanvasItem.TEXTURE_FILTER_LINEAR
		tr.position = Vector2(14, 42)
		tr.size = display_sz
		card.add_child(tr)

		var path_lbl := Label.new()
		path_lbl.name = "PathLabel"
		path_lbl.text = res_path
		path_lbl.position = Vector2(14, 46 + display_sz.y)
		path_lbl.add_theme_font_size_override("font_size", 11)
		path_lbl.add_theme_color_override("font_color", LABEL_MUTED)
		card.add_child(path_lbl)

		img_row_h = maxf(img_row_h, ch)
		img_x += cw + 32.0

	cursor_y += img_row_h + 120.0
	bg_rect.size = Vector2(max_row_width + 240.0, cursor_y + 120.0)

	# Set owner on every descendant so PackedScene saves the entire tree cleanly
	_set_owner_recursive(gallery, gallery)

	var packed := PackedScene.new()
	var pack_err := packed.pack(gallery)
	if pack_err != OK:
		printerr("Failed to pack gallery scene: %d" % pack_err)
		quit(1)
		return

	var save_err := ResourceSaver.save(packed, OUTPUT_PATH)
	if save_err != OK:
		printerr("Failed to save gallery scene to %s: %d" % [OUTPUT_PATH, save_err])
		quit(1)
		return

	print("Successfully generated %s (%d panels, %d item icons, %d UI icons, %d images)" % [
		OUTPUT_PATH, panel_specs.size(), item_icons.size(), ui_icons.size(), asset_paths.size()
	])
	sandbox.queue_free()
	gallery.queue_free()
	quit(0)

func _find_stack(inv: Inventory, item_id: String) -> int:
	for i in range(inv.stacks.size()):
		if inv.stacks[i].item_id == item_id:
			return i
	return -1

func _add_section_header(parent: Node, node_name: String, title: String, pos: Vector2) -> float:
	var panel := PanelContainer.new()
	panel.name = node_name
	panel.position = pos
	panel.size = Vector2(1600, 52)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#1b2a2d")
	sb.border_color = SECTION_ACCENT
	sb.border_width_left = 6
	sb.border_width_bottom = 2
	sb.content_margin_left = 18
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	panel.add_theme_stylebox_override("panel", sb)
	parent.add_child(panel)

	var lbl := Label.new()
	lbl.name = "HeaderLabel"
	lbl.text = title
	lbl.add_theme_font_size_override("font_size", 24)
	lbl.add_theme_color_override("font_color", SECTION_ACCENT)
	panel.add_child(lbl)
	return pos.y + 62.0

func _make_card(node_name: String, title: String, pos: Vector2, card_size: Vector2) -> Panel:
	var card := Panel.new()
	card.name = node_name
	card.position = pos
	card.size = card_size
	var sb := StyleBoxFlat.new()
	sb.bg_color = CARD_BG
	sb.border_color = CARD_BORDER
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	card.add_theme_stylebox_override("panel", sb)

	var title_lbl := Label.new()
	title_lbl.name = "CardTitle"
	title_lbl.text = title
	title_lbl.position = Vector2(14, 8)
	title_lbl.size = Vector2(card_size.x - 28, 26)
	title_lbl.add_theme_font_size_override("font_size", 16)
	title_lbl.add_theme_color_override("font_color", Style.CREAM)
	card.add_child(title_lbl)
	return card

func _build_icon_grid(parent: Node, card_name: String, title: String, ids: Array[String], pos: Vector2, columns: int, is_item: bool) -> float:
	var cell_w := 148.0
	var cell_h := 116.0
	var pad := 16.0
	var rows := ceili(float(ids.size()) / float(columns))
	var card_w := columns * cell_w + pad * 2.0
	var card_h := 48.0 + rows * cell_h + pad

	var card := _make_card(card_name, title, pos, Vector2(card_w, card_h))
	parent.add_child(card)

	for i in range(ids.size()):
		var icon_id := ids[i]
		var col := i % columns
		var row := i / columns
		var cx := pad + col * cell_w
		var cy := 44.0 + row * cell_h

		var tile := Panel.new()
		tile.name = "Icon_" + icon_id
		tile.position = Vector2(cx + 4, cy + 4)
		tile.size = Vector2(cell_w - 8, cell_h - 8)
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color("#1e2e30")
		sb.border_color = Color("#344a4c")
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(4)
		tile.add_theme_stylebox_override("panel", sb)
		card.add_child(tile)

		var tr := TextureRect.new()
		tr.name = "Tex"
		tr.texture = Icons.get_icon(icon_id)
		tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.position = Vector2((cell_w - 8 - 64) * 0.5, 6)
		tr.size = Vector2(64, 64)
		tile.add_child(tr)

		var label_text := icon_id
		if is_item:
			var def := ItemDatabase.get_item(icon_id)
			if def != null:
				label_text = "%s\n%s" % [def.display_name, icon_id]
		var lbl := Label.new()
		lbl.name = "Name"
		lbl.text = label_text
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lbl.position = Vector2(4, 72)
		lbl.size = Vector2(cell_w - 16, 34)
		lbl.add_theme_font_size_override("font_size", 11)
		lbl.add_theme_color_override("font_color", Style.CREAM if is_item else LABEL_MUTED)
		lbl.clip_text = true
		tile.add_child(lbl)

	return pos.y + card_h

func _strip_scripts_recursive(node: Node) -> void:
	if node.get_script() != null:
		node.set_script(null)
	for child in node.get_children():
		_strip_scripts_recursive(child)

func _set_owner_recursive(node: Node, owner_node: Node) -> void:
	for child in node.get_children():
		child.owner = owner_node
		_set_owner_recursive(child, owner_node)
