extends CanvasLayer

const RangeScene := preload("res://scripts/world/developer_range.gd")
const UI := preload("res://scripts/ui/workshop_ui.gd")
const Icons := preload("res://scripts/ui/pixel_icons.gd")
const Style := preload("res://scripts/ui/ui_panel_style.gd")
const BOTTLES := ["glass_vial", "resin_flask", "reef_flask"]
const DebugSpawn := preload("res://scripts/world/debug_spawn.gd")

var game: GameRoot
var arena := RangeScene.new()
var _shade := ColorRect.new()
var _meter := Button.new()
var _sliders := {}
var _values := {}
var _preview: TextureRect
var _liquid: Label
var _feedback: Label
var _hand: Label
var _load: Button
var _assemble: Button
var _copy: Button
var _bottles := OptionButton.new()
var _presets := OptionButton.new()
var _modules := OptionButton.new()
var _targets := OptionButton.new()
var _target_count := SpinBox.new()
var _wands: Array[String] = []
var _module_ids: Array[String] = []
var _stock_ids := ItemDatabase.get_liquid_ids_for_layer(999)
var _mix := {}

func setup(root: GameRoot) -> void:
	game = root
	name = "DeveloperLab"
	layer = 90
	process_mode = Node.PROCESS_MODE_ALWAYS
	game.world_container.add_child(arena)
	for id in ItemDatabase.get_all_item_ids():
		var def := ItemDatabase.get_item(id)
		if def.is_wand():
			_wands.append(id)
		elif def.is_wand_module():
			_module_ids.append(id)
	_build_panel()
	_set_mix(ItemDatabase.get_item("bubble_water").effects)
	game.inventory.free_wand_casts = true
	game.inventory.add_item("advanced_tool_belt", 1)
	for i in _wands.size():
		_give_wand(_wands[i], i)
	_restock()
	arena.reset_trial(game)
	game.player.set_physics_frozen(false)

func open_panel() -> void:
	game._close_all_modals()
	game.inventory_ui.close_panel(false)
	game.debug_menu.hide()
	game.hover_tooltip.hide_tooltip(true)
	game.interaction_controller.clear_active()
	game.player.stop_movement()
	game.player.cancel_charge()
	game._stop_wand_autofire()
	game.vial_aim.cancel()
	_refresh_hand()
	_meter.hide()
	_shade.show()
	get_tree().paused = true

func close_panel() -> void:
	_shade.hide()
	get_tree().paused = false
	game.player.input_locked_by_ui = false

func _exit_tree() -> void:
	if _shade.visible:
		get_tree().paused = false

func _input(event: InputEvent) -> void:
	if game._developer_console.visible:
		return
	if _shade.visible and event is InputEventKey and event.pressed and not event.echo and event.keycode in [KEY_L, KEY_ESCAPE]:
		get_viewport().set_input_as_handled()
		close_panel()

func _process(_delta: float) -> void:
	if _shade.visible or is_queued_for_deletion():
		return
	_meter.visible = not game._has_any_panel_open()
	_meter.text = "L  实验室     木偶命中 %d      上次 %.2f      累计 %.2f" % [arena.hits, arena.last_damage, arena.total_damage]

func restart_trial() -> void:
	if is_queued_for_deletion():
		return
	game._close_all_modals()
	arena.reset_trial(game)
	_feedback.text = "已回到试射原点，保留当前构筑"

func _build_panel() -> void:
	add_child(_meter)
	Style.apply_pixel_theme_overrides(_meter)
	_meter.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_meter.offset_left = -220
	_meter.offset_right = 220
	_meter.offset_top = 16
	_meter.offset_bottom = 52
	_meter.focus_mode = Control.FOCUS_NONE
	_meter.add_theme_font_size_override("font_size", 16)
	_meter.pressed.connect(open_panel)
	_meter.tooltip_text = "木偶只统计直接伤害。按 Shift 悬停查看状态。"
	add_child(_shade)
	_shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_shade.color = Color(0.04, 0.08, 0.12, 0.62)
	Style.apply_pixel_theme_overrides(_shade)
	var frame := PanelContainer.new()
	_shade.add_child(frame)
	Style.frame(frame, 22)
	UI.fit_frame(_shade, frame, Vector2(1152, 632))
	var sheet := _column(frame, 12)
	var header := _row(sheet, 16)
	UI.icon(header, Icons.get_icon("ancient_wand"), 32)
	UI.label(header, "开发者实验室", 26, Style.INK)
	UI.label(header, "试射暂停中   /   实验物品不存档", 16, Style.MUTED).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(header, "返回准备房间", game.enter_prep_lab)
	_button(header, "继续试射   L", close_panel, true)
	sheet.add_child(HSeparator.new())
	var body := _row(sheet, 18)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var left := _column(body, 10)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_build_mixer(left)
	body.add_child(VSeparator.new())
	var right := _column(body, 10)
	right.custom_minimum_size.x = 342
	_build_armory(right)
	sheet.add_child(HSeparator.new())
	var footer := _row(sheet)
	_feedback = UI.label(footer, "", 16, Style.INK)
	_feedback.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UI.label(footer, "右键施法   /   1–4 换手   /   Tab 背包", 16, Style.MUTED)

func _build_mixer(parent: VBoxContainer) -> void:
	var header := _row(parent, 10)
	UI.label(header, "混合药液", 22, Style.INK)
	UI.label(header, "每份浓度独立", 16, Style.MUTED).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(header, "读取主手", _read_held).tooltip_text = "将手中药瓶或主手杖内的药液载入滑条，继续微调。"
	_presets.add_item("载入标准液")
	for id in _stock_ids:
		_presets.add_item(ItemDatabase.get_item(id).display_name)
	header.add_child(_presets)
	_presets.item_selected.connect(func(i: int):
		if i > 0:
			_set_mix(ItemDatabase.get_item(_stock_ids[i - 1]).effects)
			_presets.select(0)
	)
	_button(header, "清零", _set_mix.bind({}))
	var tracks := _row(parent, 24)
	tracks.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var track := Style.make_chamfer_panel(1, 2, Style.PAPER_SHADOW, Style.PAPER_SHADOW, 0, 4)
	var ids := LiquidNamer.DEFAULT_PROPERTY_ORDER + ["purify"]
	var column: VBoxContainer
	for i in ids.size():
		if i == 0 or i == ids.size() / 2:
			column = _column(tracks, 2)
			column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var id: String = ids[i]
		var line := _row(column, 8)
		line.size_flags_vertical = Control.SIZE_EXPAND_FILL
		var color := Style.property_bar_color(id)
		var chip := ColorRect.new()
		chip.color = color
		chip.custom_minimum_size = Vector2(6, 16)
		chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		line.add_child(chip)
		var label: String = ItemInstance.describe_component_entries({id: 1.0})[0].label
		UI.label(line, label, 18, Style.INK).custom_minimum_size.x = 44
		var slider := HSlider.new()
		slider.name = id
		slider.custom_minimum_size = Vector2(140, 26)
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		slider.step = 1
		slider.max_value = 300 if id in ItemInstance.UNBOUNDED_CONCENTRATION_CHANNELS else 100
		slider.tooltip_text = "%s：0–%d%%，滚轮微调" % [label, slider.max_value]
		slider.add_theme_stylebox_override("slider", track)
		var fill := Style.make_chamfer_panel(1, 2, color, color, 0, 4)
		for key in ["grabber_area", "grabber_area_highlight"]:
			slider.add_theme_stylebox_override(key, fill)
		slider.value_changed.connect(_adjust.bind(id))
		line.add_child(slider)
		_sliders[id] = slider
		var value := UI.label(line, "", 17, Style.INK)
		value.custom_minimum_size.x = 54
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_values[id] = value
	var preview_box := PanelContainer.new()
	Style.inset(preview_box)
	parent.add_child(preview_box)
	var preview := _row(preview_box, 12)
	_preview = UI.icon(preview, null, 48)
	_liquid = UI.label(preview, "", 19, Style.INK)
	_liquid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_liquid.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	for id in BOTTLES:
		var def := ItemDatabase.get_item(id)
		_bottles.add_item("%s · %d 份" % [def.display_name, def.container_capacity])
	preview.add_child(_bottles)
	_bottles.item_selected.connect(func(_i: int): _refresh_mix())
	var actions := _row(parent)
	_button(actions, "生成 1 瓶", _give_bottle.bind(false)).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(actions, "拿在手上", _give_bottle.bind(true)).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_load = _button(actions, "换入主手杖并试射", _load_and_play, true)
	_load.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_load.tooltip_text = "替换第一入液口，旧瓶放回背包，保留原有回路并修复法杖。"

func _build_armory(parent: VBoxContainer) -> void:
	UI.label(parent, "法杖与构件", 22, Style.INK)
	_hand = UI.label(parent, "", 17, Style.INK)
	var actions := _row(parent)
	_assemble = _button(actions, "装配主手杖", _edit_wand, true)
	_assemble.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_copy = _button(actions, "复制到背包", _copy_wand)
	var wands := _row(parent)
	for id in _wands:
		var b := _button(wands, ItemDatabase.get_item(id).display_name, _give_wand.bind(id))
		b.icon = Icons.get_icon(id)
		b.tooltip_text = "领取新杖，预装直通管和左侧药液，替换当前主手。"
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var supply := _row(parent)
	for id in _module_ids:
		var def := ItemDatabase.get_item(id)
		_modules.add_icon_item(Icons.get_icon(id), def.display_name)
		_modules.get_popup().set_item_tooltip(_modules.item_count - 1, def.description)
	_modules.fit_to_longest_item = false
	_modules.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	supply.add_child(_modules)
	_button(supply, "领取  ×4", _give_modules)
	_button(parent, "补齐全部构件  ·  每种 12 件", _restock)
	var infinite := CheckBox.new()
	infinite.text = "无限试射  ·  不消耗液体和耐久"
	infinite.button_pressed = true
	infinite.toggled.connect(func(on: bool): game.inventory.free_wand_casts = on)
	parent.add_child(infinite)
	parent.add_child(HSeparator.new())
	UI.label(parent, "试射场 · 召唤敌人", 22, Style.INK)
	var targets := _row(parent)
	for id in DebugSpawn.TARGETS:
		_targets.add_item(DebugSpawn.SPAWN_TYPES[id])
	_targets.select(DebugSpawn.TARGETS.find("beetle"))
	_targets.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	targets.add_child(_targets)
	_target_count.min_value = 1
	_target_count.max_value = DebugSpawn.MAX_TARGETS
	_target_count.prefix = "×"
	_target_count.custom_minimum_size.x = 80
	_target_count.tooltip_text = "每次召唤 1–%d 个目标，寻宝小虫按群计算" % DebugSpawn.MAX_TARGETS
	targets.add_child(_target_count)
	_button(targets, "召唤", _spawn, true)
	var controls := _row(parent)
	_button(controls, "清空场地", _clear).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(controls, "重置试射", _reset).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UI.label(parent, "重置会恢复自身和木偶，保留背包。", 16, Style.MUTED)

func _set_mix(effects: Dictionary) -> void:
	_mix.clear()
	for id in _sliders:
		var slider: HSlider = _sliders[id]
		slider.set_value_no_signal(roundf(float(effects.get(id, 0)) * 100))
		if slider.value > 0:
			_mix[id] = slider.value / 100.0
	_refresh_mix()

func _read_held() -> void:
	var bottle := game.inventory.main_hand_item
	if _held_wand() != null:
		bottle = WandAssembly.get_inlet_bottle(bottle)
	if bottle == null or bottle.get_contents_total_units() <= 0:
		_feedback.text = "主手中没有可读取的药液"
		return
	if bottle.item_id in BOTTLES:
		_bottles.select(BOTTLES.find(bottle.item_id))
	_set_mix(bottle.get_contents_unit_effects())
	_feedback.text = "已读取主手药液，按滑条范围取整至 1%"

func _adjust(value: float, id: String) -> void:
	if value == 0:
		_mix.erase(id)
	else:
		_mix[id] = value / 100.0
	_refresh_mix()

func _refresh_mix() -> void:
	for id in _sliders:
		_values[id].text = "%d%%" % _sliders[id].value
		_values[id].modulate.a = 1.0 if _mix.has(id) else 0.55
	var bottle := make_bottle()
	_preview.texture = Icons.get_icon_for_instance(bottle)
	_liquid.text = "%s   /   %d 种性质" % [bottle.get_liquid_name(), _mix.size()] if not _mix.is_empty() else "空瓶"
	_load.disabled = _mix.is_empty() or _held_wand() == null

func make_bottle() -> ItemInstance:
	var def := ItemDatabase.get_item(BOTTLES[_bottles.selected])
	if _mix.is_empty():
		return ItemInstance.new(def.id)
	# Preserve the density of a stock liquid when its exact formula is selected.
	for id in _stock_ids:
		if ItemDatabase.get_item(id).effects == _mix:
			return ItemInstance.new(def.id, 1, 100, {id: def.container_capacity})
	var parts := ItemInstance.Mixture.solution(_mix, def.container_capacity, 0.35)
	return ItemInstance.new(def.id, 1, 100, parts)

func _held_wand() -> ItemInstance:
	var held := game.inventory.get_main_hand_item()
	return held if held != null and held.get_def().is_wand() else null

func _refresh_hand() -> void:
	var wand := _held_wand()
	_assemble.disabled = wand == null
	_copy.disabled = wand == null
	_load.disabled = wand == null or _mix.is_empty()
	_hand.text = "主手没有法杖，点击下方杖名领取"
	if wand != null:
		var circuit := WandAssembly.evaluate_circuit(wand)
		var status := "每发 %.2f 份" % circuit.total_dose_per_shot if circuit.is_ready else "回路未就绪"
		_hand.text = "主手  %s   /   %s" % [wand.get_def().display_name, status]

func _give_bottle(equip: bool) -> void:
	var bottle := make_bottle()
	if not game.inventory.add_instance(bottle):
		_feedback.text = "背包已满"
		return
	_feedback.text = "已放入背包：%s" % _liquid.text
	if equip:
		game.inventory.equip_to_main_hand_from_stack(game.inventory.stacks.find(bottle))
		close_panel()

func _load_and_play() -> void:
	var wand := _held_wand()
	if wand == null or _mix.is_empty():
		return
	var old := WandAssembly.get_inlet_bottle(wand)
	if old != null and not game.inventory.add_instance(old):
		_feedback.text = "背包已满，无法收回旧瓶"
		return
	WandAssembly.set_inlet_bottle(wand, make_bottle())
	wand.durability = 100
	game.inventory.main_hand_changed.emit(wand)
	game.inventory.inventory_changed.emit()
	_refresh_hand()
	close_panel()

func _give_wand(id: String, slot := -1) -> void:
	var wand := ItemInstance.new(id)
	var assembly := WandAssembly.ensure_assembly(wand)
	for col in assembly.grid_w:
		if WandAssembly.can_place_module(wand, "pipe_straight", col, 1, 0):
			WandAssembly.place_module(wand, "pipe_straight", col, 1, 0)
	WandAssembly.set_inlet_bottle(wand, make_bottle())
	var inv := game.inventory
	if not inv.add_instance(wand):
		_feedback.text = "背包已满"
		return
	inv.equip_to_hotbar_from_stack(inv.stacks.find(wand), inv.active_hotbar_index if slot < 0 else slot)
	_refresh_hand()
	_feedback.text = "已领取：%s" % wand.get_def().display_name

func _copy_wand() -> void:
	var wand := _held_wand()
	if wand == null:
		_feedback.text = "请先装备法杖"
		return
	var copy := ItemInstance.new(wand.item_id, 1, 100, wand.contents, wand.states, wand.surface_channels)
	_feedback.text = "已复制整把杖和药瓶，可在背包中切换构筑" if game.inventory.add_instance(copy) else "背包已满"

func _edit_wand() -> void:
	close_panel()
	game._open_wand_assembly(_held_wand())

func _give_modules() -> void:
	var id := _module_ids[_modules.selected]
	var added := game.inventory.add_item(id, 4)
	_feedback.text = "已领取：%s ×%d" % [ItemDatabase.get_item(id).display_name, added]

func _restock() -> void:
	for id in _module_ids:
		var missing := 12 - game.inventory.get_item_count(id)
		if missing > 0 and game.inventory.add_item(id, missing) < missing:
			_feedback.text = "背包已满，未能补齐所有构件"
			return
	_feedback.text = "背包已备齐 %d 种构件，点击「装配主手杖」修改回路" % _module_ids.size()

func _spawn() -> void:
	_target_count.apply()
	var count := int(_target_count.value)
	var created := DebugSpawn.spawn_targets(game, DebugSpawn.TARGETS[_targets.selected], count)
	_feedback.text = "已召唤：%s ×%d" % [_targets.text, created]
	if created < count:
		_feedback.text += "，前方空间不足，请转动镜头或移向中央"

func _clear() -> void:
	arena.clear_field(game)
	_feedback.text = "已清空所有目标、掉落物和弹幕"

func _reset() -> void:
	arena.reset_trial(game)
	_feedback.text = "已恢复自身和木偶，直接伤害统计归零"

func _row(parent: Control, gap := 8) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", gap)
	parent.add_child(row)
	return row

func _column(parent: Control, gap: int) -> VBoxContainer:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", gap)
	parent.add_child(column)
	return column

func _button(parent: Control, text: String, action: Callable, accent := false) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(action)
	if accent:
		Style.accent_button(button)
	parent.add_child(button)
	return button
