extends SceneTree

const Terms = HoverTooltip.Terms
var failed := 0

func _initialize() -> void:
	run.call_deferred()

func set_shift(pressed: bool) -> void:
	var key := InputEventKey.new()
	key.keycode = KEY_SHIFT
	key.pressed = pressed
	Input.parse_input_event(key)
	Input.flush_buffered_events()

func check(ok: bool, message: String) -> void:
	if not ok:
		failed += 1
		push_error(message)
	else:
		print("PASS: ", message)

func fits(tip: HoverTooltip, area: Rect2, cursor := Vector2.INF) -> bool:
	var rects := [tip.get_global_rect()]
	for label in [tip._title_lbl, tip._body_lbl, tip._properties_lbl]:
		if label.visible and label.size.y < label.get_content_height():
			return false
	for card in tip._notes.cards:
		if not card.visible:
			continue
		var text := card.get_child(2) as Label
		if text.position.y + text.get_minimum_size().y > card.size.y:
			return false
		var rect := card.get_global_rect()
		for prev in rects:
			if rect.intersects(prev):
				return false
		rects.append(rect)
	for rect in rects:
		if rect.has_point(cursor):
			print("covered cursor: ", cursor, " in ", rect)
			return false
		if not area.grow(0.5).encloses(rect):
			print("out of bounds: ", rect, " in ", area)
			return false
	return true

func capture(file: String) -> void:
	if DisplayServer.get_name() != "headless" and not OS.get_cmdline_user_args().is_empty():
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(OS.get_cmdline_user_args()[0].path_join(file + ".png"))

func fits_across(tip: HoverTooltip, info: Dictionary, bounds: Rect2) -> bool:
	for x in range(1, 10):
		for y in range(1, 10):
			var point := bounds.position + bounds.size * Vector2(x, y) * 0.1
			tip.show_info(info, false, point, null, bounds)
			if not fits(tip, bounds, point):
				return false
	return true

func run() -> void:
	var valid := true
	for id in Terms.all():
		var term := Terms.lookup(id)
		if UIPanelStyle.Icons.get_icon(term.icon) == null or term.description.is_empty():
			valid = false
			print("missing metadata: ", id)
		for related in term.related:
			valid = valid and not Terms.lookup(related).is_empty()
	check(valid, "All term icons resolve and all related ids exist")
	var mix := {}
	for id in LiquidNamer.DEFAULT_PROPERTY_ORDER + ["purify"]:
		mix[id] = 0.75
		valid = valid and Terms.lookup(id).color == UIPanelStyle.property_bar_color(id)
	check(valid and Terms.lookup("flow").color == Terms.GOLD, "All liquid colours use the property palette; mechanisms use pale gold")
	var tip := HoverTooltip.new()
	root.add_child(tip)
	var sample := {"title": "[内置] 潮湿", "body": "潮湿 · 逐渐恢复 · 恢复 · 直接伤害 [b]原文[/b]"}
	var area := root.get_visible_rect().grow(-8)
	tip.show_info(sample, true, area.get_center())
	check(not tip._notes.visible and tip._notes.cards.is_empty() and "[color=" in tip._body_lbl.text, "Always-detailed text stays highlighted without opening cards")
	set_shift(true)
	tip.show_info(sample, true, area.get_center())
	await process_frame
	check(tip._notes.ids == ["wet", "recovery"], "Longest match, aliases and repeated terms produce one card each, without recursion")
	check(tip._body_lbl.get_parsed_text() == sample.body and tip._title_lbl.get_parsed_text() == sample.title, "Plain text brackets are safe")
	var ordinary := "恢复耐久 · 蓄力跳跃 · 上次伤害 · 所受伤害 · 重力矿石 · 延展叶 · 消耗液体 · 直接伤害 · 射程 · 飞弹速度 · 冷却时间 · 发射延迟 · 击退 · 溅射"
	check(Terms.highlight(ordinary, []) == ordinary, "Non-mechanical uses of property names remain plain")
	check(fits(tip, area, area.get_center()), "Main and companion panels have disjoint bounds and keep the pointer clear")
	set_shift(false)
	tip.show_info(sample, true, area.get_center())
	check(not tip._notes.visible and tip._notes.ids.is_empty() and tip._body_lbl.visible, "Releasing Shift collapses notes on the same full inspection")
	tip.show_info({"title": "旧式世界提示", "body": "触碰会引起燃烧。"}, false, area.position)
	check(tip._body_lbl.visible and "燃烧[/color]" in tip._body_lbl.text and not tip._notes.visible, "World hover keeps highlighted text without notes")
	var mixed_ids := []
	Terms.highlight("直接伤害提高 50%，伤害浓度不变。", mixed_ids)
	check(mixed_ids == ["damage_strength", "concentration"], "Damage as a property is distinct from hit damage")
	var gel := ItemInstance.new("glass_vial", 1, 100, {"gel_paste": 1.0})
	check("逐渐恢复 12 kg 质量" in gel.get_inspection_drink(1), "Gel drink preview gives the actual cumulative mass")
	for module_id in ["mod_loan", "mod_conv_heal_dmg", "mod_nutrient_reflux"]:
		var preview := WandAssemblyUI.build_module_tooltip(module_id)
		var matched := []
		Terms.highlight(preview.body, matched)
		check(matched.count("recovery") == 1 and "持续恢复" not in preview.body and "普通「恢复」" not in preview.body, "One recovery term for " + module_id)
	var module := ItemInstance.new("mod_high_flow")
	var bag := InventoryUI.new()
	root.add_child(bag)
	var forge := CraftingMinigame.new()
	var brew := BrewingMinigame.new()
	var loose := PhysicalItem.new()
	loose.setup_from_instance(module)
	var infos := [bag._build_item_tooltip_info({"item_id": module.item_id, "inst": module}),
		forge._build_item_tooltip_info(module.item_id, 1, 1), WandAssemblyUI.build_module_tooltip(module.item_id), loose.get_hover_info(false)]
	for info in infos:
		tip.show_info(info, false, area.end)
		check(tip._body_lbl.visible and "流量[/color]" in tip._body_lbl.text and not tip._notes.visible, "Hover without Shift: " + info.title)
	set_shift(true)
	tip.show_info(loose.get_hover_info(true), true, area.end)
	check(tip._notes.ids == ["flow"], "High flow only needs one card")
	await process_frame
	await capture("terms-flow")
	set_shift(false)
	set_shift(true)
	tip.show_info({"title": "麻痹", "body": "电击会造成麻痹。"}, true, area.get_center())
	check(tip._notes.ids == ["shock"] and "麻痹[/color]" in tip._body_lbl.text, "Shock covers paralysis without a second card")
	tip.show_info({"title": "麻痹"}, true, area.get_center())
	check(tip._notes.ids == ["paralyze"], "Paralysis still has its own standalone explanation")
	set_shift(false)
	var bottle := ItemInstance.new("glass_vial", 1, 100, {"bubble_water": 3.0})
	loose.setup_from_instance(bottle)
	tip.show_info(loose.get_hover_info(false), false, area.position)
	check(not tip._notes.visible and "潮湿[/color]" in tip._properties_lbl.text and "黏附[/color]" in tip._properties_lbl.text, "Loose bottle shows actual contents without notes on first hover")
	tip.show_info(brew._build_item_tooltip_info("frost_juice", 1, 1), false, area.get_center())
	check(not tip._notes.visible and "霜冻[/color]" in tip._body_lbl.text, "Brewing ingredients highlight properties without notes")
	for node in [loose, bag, forge, brew]:
		node.free()
	var narrow := Rect2(12, 12, 410, 600)
	set_shift(true)
	tip.show_info(sample, true, Vector2(25, 15), null, narrow)
	await process_frame
	check(tip._notes.vertical and fits(tip, narrow), "Narrow workspace stacks cards above or below the inspection")
	var fractions := ItemInstance.describe_component_entries({"damage_strength": 1.2575, "heal": 15.25, "wet": 0.125, "homing": 0.3175})
	tip.show_info({"title": "浓缩药液", "property_entries": fractions}, true, narrow.get_center(), null, narrow)
	await process_frame
	var lines := tip._properties_lbl.get_parsed_text().split("\n")
	check(lines.size() == tip._properties_lbl.get_line_count() and lines.size() > 2 and "伤害 125.75%" in tip._properties_lbl.get_parsed_text() and "恢复 15.25 kg" in tip._properties_lbl.get_parsed_text(), "Decimals, three-digit percentages and healing mass wrap only between properties")
	var dense := ItemInstance.new("glass_vial", 1, 100, ItemInstance.Mixture.solution(mix, 3.0, 1.0))
	var info := {"title": "混合药液", "body": dense.get_inspection_mixture_properties() + "\n" + dense.get_inspection_drink(1)}
	dense.add_hover_summary(info)
	for point in [area.position, area.end, Vector2(area.end.x, 10), Vector2(10, area.end.y), area.get_center()]:
		tip.show_info(info, false, point)
		await process_frame
		check(fits(tip, area, point) and tip._notes.ids.size() == mix.size() + 1, "Every property is visible at " + str(point))
	await capture("terms-dense")
	for bounds: Rect2 in [area, Rect2(20, 30, 710, 540), Rect2(12, 12, 410, 600)]:
		check(fits_across(tip, info, bounds), "Dense cards leave space for the pointer across " + str(bounds.size))
		for module_id in ["mod_high_flow", "mod_heavy_hit", "mod_blood_brew", "mod_flame_core"]:
			check(fits_across(tip, WandAssemblyUI.build_module_tooltip(module_id), bounds), module_id + " leaves space for the pointer across " + str(bounds.size))
	tip.show_info(info, false, area.get_center())
	tip.pin_current()
	await process_frame
	check(tip._notes.visible and fits(tip, area), "Expanding a long pinned inspection keeps all cards inside the viewport")
	set_shift(false)
	tip.hide_tooltip(true)
	tip.show_info({"title": "???"}, false, Vector2.ZERO)
	check(not tip._notes.visible and tip.scale == Vector2.ONE and fits(tip, area), "A hidden recipe never inherits previous text, scale or notes")
	tip.free()
	quit(1 if failed else 0)
