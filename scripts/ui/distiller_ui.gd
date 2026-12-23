class_name DistillerUI
extends Control

const Icons = preload("res://scripts/ui/pixel_icons.gd")
const Workshop = preload("res://scripts/ui/workshop_ui.gd")
const Style = preload("res://scripts/ui/ui_panel_style.gd")
const Derelict = preload("res://scripts/world/derelict_distiller.gd")
const REFRESH_INTERVAL := 0.1

signal closed()
signal status_message(msg: String)

var inventory: Inventory
var _station: PhysicalItem
var _elapsed := 0.0
var _last_snapshot: Dictionary = {}
var _displayed_channels: Dictionary = {}

var _status: Label
var _hint: Label
var _durability: Label
var _dur_bar: ProgressBar
var _liquid_slot: DistillerSlot
var _fuel_slot: DistillerSlot
var _stage: DistillerStage
var _volume: Label
var _effects: VBoxContainer
var _empty_effects: Label
var _progress: ProgressBar
var _progress_text: Label
var _item_tooltip: HoverTooltip
var _hovered_slot: DistillerSlot
var _hovered_channel: Control
var _esc_menu: Node
var _layout: VBoxContainer
var _repair_panel: CenterContainer
var _repair_button: Button
var _repair_counts: Dictionary = {}
var _pending := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_PASS
	hide()
	Style.apply_pixel_theme_overrides(self)
	_build_ui()


func setup(p_inv: Inventory, _warp: WarpController = null) -> void:
	if inventory != null and inventory.inventory_reset.is_connected(close_panel):
		inventory.inventory_reset.disconnect(close_panel)
	inventory = p_inv
	if inventory != null:
		inventory.inventory_reset.connect(close_panel)


func open_station_panel(station: PhysicalItem) -> void:
	_station = station
	if not _is_station_valid():
		close_panel()
		return
	_last_snapshot = {}
	if is_inside_tree() and not is_instance_valid(_esc_menu):
		_esc_menu = get_tree().root.find_child("EscMenu", true, false)
	show()
	_refresh_all()


func open_panel(station: PhysicalItem) -> void:
	open_station_panel(station)


func close_panel() -> void:
	var was_open := visible
	hide()
	_station = null
	_last_snapshot = {}
	_displayed_channels.clear()
	if was_open:
		closed.emit()


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_clear_item_hover()


func force_interrupt() -> void:
	close_panel()


func get_station() -> PhysicalItem:
	return _station if _is_station_valid() else null


func get_displayed_channels() -> Dictionary:
	return _displayed_channels.duplicate()


func _is_station_valid() -> bool:
	# A freed station cannot cross a typed argument boundary, even for validation.
	return is_instance_valid(_station) and not _station.is_queued_for_deletion() \
		and not _station.is_claimed and _station.durability > 0.001 and _station.item_id == "distiller"


func _can_use_slots() -> bool:
	return not _pending and _is_station_valid() and not _station.needs_distiller_repair() and inventory != null


func _submit_change(action: String, reserved: Array[ItemInstance]) -> void:
	_pending = true
	var shared := get_tree().get_first_node_in_group("shared_items")
	if shared != null and shared.is_online() and _station.network_item_id > 0:
		shared.request_distiller(_station, action, reserved, _on_change_result)
	else:
		for item in reserved:
			inventory.return_disassembled_item(item)
		_on_change_result(false)


func _on_change_result(committed: bool) -> void:
	_pending = false
	if not committed:
		status_message.emit("蒸馏器状态已改变，请重试")
	_refresh_all()


func repair_station() -> bool:
	if _pending or not _is_station_valid() or not _station.needs_distiller_repair() or inventory == null:
		return false
	var parts := inventory.take_ingredients(Derelict.REPAIR_COST, false)
	if parts.is_empty():
		return false
	if is_inside_tree() and not multiplayer.is_server():
		_submit_change("repair", parts)
	elif not (_station as Derelict).repair(parts):
		for part in parts:
			inventory.return_disassembled_item(part)
		return false
	inventory.inventory_changed.emit()
	_refresh_all()
	return true


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	if not _is_station_valid():
		close_panel()
		return
	# The station owns the simulation. Sample it at the pixel animation cadence.
	_elapsed += delta
	if _elapsed >= REFRESH_INTERVAL:
		_elapsed = fmod(_elapsed, REFRESH_INTERVAL)
		_refresh_all()
	if _hovered_slot != null or is_instance_valid(_hovered_channel):
		_update_item_tooltip()


# The backpack passes an instance, never a grid index (including hotbar items).
func try_drop_external_item(inst: ItemInstance, global_pos: Vector2) -> bool:
	if not visible or inst == null or _liquid_slot == null or not _can_use_slots():
		return false
	if _liquid_slot.get_global_rect().grow(6).has_point(global_pos):
		return insert_liquid_from_inventory(inst)
	if _fuel_slot.get_global_rect().grow(6).has_point(global_pos):
		return insert_fuel_from_inventory(inst)
	return false


func try_quick_insert_external_item(inst: ItemInstance) -> bool:
	if not visible or not _can_use_slots() or not inventory.owns_instance(inst):
		return false
	var pure_fuel := PhysicalItem.is_pure_fuel_vessel(inst)
	if pure_fuel and not PhysicalItem.is_pure_fuel_vessel(_station.get_distiller_fuel()):
		return insert_fuel_from_inventory(inst)
	if not PhysicalItem.is_distillable_vessel(inst):
		status_message.emit("请放入装有药液或纯燃料的容器")
		return false
	if _station.get_distiller_liquid() == null:
		return insert_liquid_from_inventory(inst)
	status_message.emit("点击槽位取回容器，或拖入新容器替换")
	return false


func insert_liquid_from_inventory(inst: ItemInstance) -> bool:
	if not PhysicalItem.is_distillable_vessel(inst):
		status_message.emit("药液需多于 %s 份" % ItemInstance.format_units(ItemInstance.MIN_DISTILL_UNITS))
		return false
	return _insert_into_slot(inst, true)


func insert_fuel_from_inventory(inst: ItemInstance) -> bool:
	if not PhysicalItem.is_pure_fuel_vessel(inst):
		status_message.emit("需要纯燃料（仅含易燃 100%）")
		return false
	return _insert_into_slot(inst, false)


func eject_liquid() -> bool:
	return _eject_from_slot(true)


func eject_fuel() -> bool:
	return _eject_from_slot(false)


func _insert_into_slot(inst: ItemInstance, is_liquid: bool) -> bool:
	if not _can_use_slots() or not inventory.owns_instance(inst):
		return false
	var existing := _station.get_distiller_liquid() if is_liquid else _station.get_distiller_fuel()
	# Check a swap before taking anything: failure must leave the original stack,
	# its liquid and its hotbar position intact, even when the bag is full.
	if existing != null:
		var freed := inst.get_total_mass() / maxi(1, inst.count)
		if inventory.get_total_mass() - freed + existing.get_total_mass() > inventory.get_max_carry_mass() + 0.0001:
			status_message.emit("背包负重已满")
			return false
	var taken: ItemInstance
	if inst.count > 1:
		taken = inst.duplicate_split(1)
		inventory.inventory_changed.emit()
	else:
		taken = inventory.take_single_unit_of_instance(inst)
	if taken == null:
		return false
	if is_inside_tree() and not multiplayer.is_server():
		_submit_change("liquid" if is_liquid else "fuel", [taken])
		return true
	if existing != null and not inventory.add_instance(existing):
		inventory.return_disassembled_item(taken)
		status_message.emit("无法取回原容器")
		return false
	if is_liquid:
		_station.set_distiller_liquid(taken)
	else:
		_station.set_distiller_fuel(taken)
	_refresh_all()
	return true


func _eject_from_slot(is_liquid: bool) -> bool:
	if not _can_use_slots():
		return false
	var existing := _station.get_distiller_liquid() if is_liquid else _station.get_distiller_fuel()
	if existing == null:
		return false
	if is_inside_tree() and not multiplayer.is_server():
		if existing.get_total_mass() > inventory.get_free_carry_mass() + 0.0001:
			status_message.emit("背包负重已满")
			return false
		_submit_change("liquid" if is_liquid else "fuel", [])
		return true
	if not inventory.add_instance(existing):
		status_message.emit("背包负重已满")
		return false
	if is_liquid:
		_station.set_distiller_liquid(null)
	else:
		_station.set_distiller_fuel(null)
	_refresh_all()
	return true


func _build_repair_panel() -> void:
	_repair_panel = CenterContainer.new()
	_repair_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_repair_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	_repair_panel.add_child(box)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	box.add_child(header)
	Workshop.icon(header, Icons.get_icon("distiller"), 48)
	Workshop.label(header, "破旧蒸馏器", 22, Style.INK)
	Workshop.label(box, "支架松脱，冷凝管断裂。\n修好后即可使用灯里的 %d 份纯燃料。" % Derelict.STARTING_FUEL, 16, Style.MUTED)
	for part in Derelict.REPAIR_COST:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		box.add_child(row)
		Workshop.icon(row, Icons.get_icon(part.item_id))
		Workshop.label(row, ItemDatabase.get_item(part.item_id).display_name, 17, Style.INK)
		row.add_spacer(false)
		_repair_counts[part.item_id] = Workshop.label(row, "", 17, Style.INK)
	_repair_button = Button.new()
	_repair_button.text = "修理蒸馏器"
	_repair_button.custom_minimum_size.y = 42
	Style.accent_button(_repair_button)
	_repair_button.pressed.connect(repair_station)
	box.add_child(_repair_button)


func _build_ui() -> void:
	_build_repair_panel()
	var layout := VBoxContainer.new()
	_layout = layout
	layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layout.add_theme_constant_override("separation", 12)
	add_child(layout)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	layout.add_child(header)
	var icon := Icons.get_icon("distiller")
	Workshop.icon(header, icon if icon != null else Icons.get_symbol("station"))
	_status = Workshop.label(header, "", 20, Style.INK)
	_status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var help := Style.make_help_button("点击背包容器自动放入，也可拖到指定槽位替换。\n每 1 份纯燃料蒸发 0.5 份药液，最低保留 %s 份。\n点击槽位可随时取回，关闭背包后蒸馏仍会继续。" % ItemInstance.format_units(ItemInstance.MIN_DISTILL_UNITS))
	help.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(help)
	header.add_spacer(false)
	var badge := PanelContainer.new()
	badge.add_theme_stylebox_override("panel", Style.well_box(10, 5))
	header.add_child(badge)
	var dur_row := HBoxContainer.new()
	dur_row.add_theme_constant_override("separation", 8)
	badge.add_child(dur_row)
	_durability = Workshop.label(dur_row, "", 15, Style.INK)
	_dur_bar = _make_bar(dur_row, Style.SLIME_DEEP)
	_dur_bar.value = 100.0
	_dur_bar.custom_minimum_size.x = 72

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 12)
	layout.add_child(body)
	var slots := VBoxContainer.new()
	slots.alignment = BoxContainer.ALIGNMENT_CENTER
	slots.add_theme_constant_override("separation", 32)
	body.add_child(slots)
	_liquid_slot = DistillerSlot.new(true)
	_fuel_slot = DistillerSlot.new(false)
	for slot in [_liquid_slot, _fuel_slot]:
		slots.add_child(slot)
		slot.mouse_entered.connect(_on_slot_hovered.bind(slot))
		slot.mouse_exited.connect(_clear_item_hover)
	_liquid_slot.pressed.connect(eject_liquid)
	_fuel_slot.pressed.connect(eject_fuel)

	var stand := Control.new()
	stand.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(stand)
	Workshop.ring_stage(stand)
	_stage = DistillerStage.new()
	_stage.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stand.add_child(_stage)
	_build_readout(body)

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	layout.add_child(footer)
	_hint = Workshop.label(footer, "", 16, Style.INK)
	_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_progress_text = Workshop.label(footer, "", 15, Style.MUTED)
	_progress = _make_bar(layout, Style.SLIME_DEEP)
	_progress.tooltip_text = "从满瓶浓缩至最低体积 %s 份" % ItemInstance.format_units(ItemInstance.MIN_DISTILL_UNITS)

	_item_tooltip = HoverTooltip.new()
	_item_tooltip.top_level = true
	add_child(_item_tooltip)
	_item_tooltip.z_index = 220


func _make_bar(parent: Control, color: Color) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.step = 0.01
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	Style.style_thin_progress_bar(bar, color, Style.PAPER_SHADOW, 8)
	parent.add_child(bar)
	return bar


func _build_readout(parent: Control) -> void:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.custom_minimum_size.x = 200
	panel.add_theme_stylebox_override("panel", Style.well_box(14, 14))
	parent.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	Workshop.label(box, "剩余药液", 16, Style.INK)
	_volume = Workshop.label(box, "", 30, Style.INK)
	_volume.mouse_filter = Control.MOUSE_FILTER_STOP
	box.add_child(HSeparator.new())
	Workshop.label(box, "药液浓度", 16, Style.INK)
	_empty_effects = Workshop.label(box, "", 15, Style.MUTED)
	_empty_effects.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_effects = VBoxContainer.new()
	_effects.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_effects.add_theme_constant_override("separation", 8)
	scroll.add_child(_effects)


func _refresh_all() -> void:
	if not _is_station_valid():
		return
	var broken := _station.needs_distiller_repair()
	if _repair_panel != null:
		_repair_panel.visible = broken
		_layout.visible = not broken
	if broken:
		_displayed_channels.clear()
		if _repair_button != null and inventory != null:
			_repair_button.disabled = _pending or not inventory.has_ingredients(Derelict.REPAIR_COST)
			for part in Derelict.REPAIR_COST:
				var have := inventory.count_craftable_item(part.item_id)
				var amount: Label = _repair_counts[part.item_id]
				amount.text = "%d / %d" % [have, part.count]
				amount.add_theme_color_override("font_color", Style.SLIME_DEEP if have >= part.count else Style.EMBER)
		return
	var snap := _station.get_distill_status_snapshot()
	var liquid := _station.get_distiller_liquid()
	var fuel := _station.get_distiller_fuel()
	if _stage != null:
		_stage.update_state(snap)
		if _last_snapshot == snap and liquid == _liquid_slot.vessel and fuel == _fuel_slot.vessel:
			return
	_last_snapshot = snap
	_refresh_channels(snap.unit_effects)
	if _stage == null:
		return
	_liquid_slot.update_vessel(liquid, snap.liquid_units, snap.liquid_cap, snap.liquid_color)
	_fuel_slot.update_vessel(fuel, snap.fuel_units, snap.fuel_cap, Style.EMBER)
	_durability.text = "耐久 %d%%" % ceili(snap.durability)
	var low_durability := float(snap.durability) < 30.0
	if low_durability != (_dur_bar.value < 30.0):
		Style.style_thin_progress_bar(_dur_bar, Style.EMBER if low_durability else Style.SLIME_DEEP, Style.PAPER_SHADOW, 8)
	_dur_bar.value = snap.durability
	_volume.text = "%s 份" % ItemInstance.format_units(snap.liquid_units) if liquid != null else "—"
	_volume.tooltip_text = _liquid_slot.accessibility_name
	_stage.tooltip_text = "烧瓶　%s\n酒精灯　%s" % [_liquid_slot._amount.text, _fuel_slot._amount.text]
	_empty_effects.visible = _displayed_channels.is_empty()
	_empty_effects.text = "放入药液后显示" if liquid == null else "无额外药效"
	var span: float = snap.liquid_cap - ItemInstance.MIN_DISTILL_UNITS
	_progress.value = 100.0 * (snap.liquid_cap - snap.liquid_units) / span if span > 0.0 else 0.0
	_progress_text.text = "浓缩进度  %d%%" % (100 if snap.at_min_volume and not snap.active else floori(_progress.value))
	if snap.active:
		_status.text = "蒸馏中"
		var needed: float = (snap.liquid_units - ItemInstance.MIN_DISTILL_UNITS) / PhysicalItem.DISTILL_LIQUID_PER_FUEL
		var seconds := ceili(minf(needed, snap.fuel_units) / PhysicalItem.DISTILL_FUEL_RATE)
		_hint.text = ("约 %d 秒后完成，可随时取回药液" if needed <= snap.fuel_units + 0.0001 else "约 %d 秒后燃料耗尽，需补充纯燃料") % seconds
	elif snap.at_min_volume:
		_status.text = "蒸馏完成"
		_hint.text = "已浓缩至最低体积，点击药液槽取回"
	elif fuel != null and snap.fuel_units <= 0.0:
		_status.text = "燃料耗尽"
		_hint.text = "点击背包中的纯燃料，替换空瓶"
	elif liquid == null:
		_status.text = "等待药液"
		_hint.text = "点击或拖入药液和纯燃料，自动开始蒸馏" if fuel == null else "点击或拖入药液容器，自动开始蒸馏"
	else:
		_status.text = "等待燃料"
		_hint.text = "放入纯燃料（仅含易燃 100%）即可开始"


func _refresh_channels(unit_effects: Dictionary) -> void:
	_displayed_channels.clear()
	unit_effects = ItemInstance.Mixture.canonical_properties(unit_effects)
	for key in unit_effects:
		if float(unit_effects[key]) > 0.0005:
			_displayed_channels[key] = unit_effects[key]
	if _effects == null:
		return
	var entries := ItemInstance.describe_component_entries(_displayed_channels)
	for key in _displayed_channels:
		if not entries.any(func(entry: Dictionary): return entry.id == key):
			var value := float(_displayed_channels[key])
			entries.append({"id": key, "label": key, "ratio": value, "value_text": "%.1f%%" % (value * 100.0)})
	# Reuse the rows while concentrations change, preserving scroll position.
	while _effects.get_child_count() > entries.size():
		var old := _effects.get_child(-1)
		if old == _hovered_channel:
			_clear_item_hover()
		_effects.remove_child(old)
		old.queue_free()
	for i in entries.size():
		var entry := entries[i]
		if i == _effects.get_child_count():
			var row := HBoxContainer.new()
			row.mouse_filter = Control.MOUSE_FILTER_PASS
			row.mouse_entered.connect(func(): _hovered_channel = row)
			row.mouse_exited.connect(_clear_item_hover)
			row.add_theme_constant_override("separation", 6)
			_effects.add_child(row)
			var prop := Workshop.label(row, "", 14, Style.INK)
			prop.custom_minimum_size.x = 42
			prop.clip_text = true
			row.add_child(Style.PropertyMeterBar.new())
			var amount := Workshop.label(row, "", 14, Style.INK)
			amount.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			amount.custom_minimum_size.x = 56
		var line := _effects.get_child(i) as HBoxContainer
		var meter := line.get_child(1) as Style.PropertyMeterBar
		var value_label := line.get_child(2) as Label
		line.get_child(0).text = entry.label
		meter.ratio = entry.ratio
		meter.fill_color = Style.property_bar_color(entry.id)
		meter.queue_redraw()
		value_label.text = entry.value_text
		value_label.add_theme_color_override("font_color", Style.GOLD if entry.ratio > 1.001 else Style.INK)
		var limit := "浓缩无上限" if entry.id in ItemInstance.UNBOUNDED_CONCENTRATION_CHANNELS else ("已封顶" if entry.ratio >= 0.999 else "上限 100%")
		line.accessibility_name = "%s浓度 %s · %s" % [entry.label, entry.value_text, limit]


func _on_slot_hovered(slot: DistillerSlot) -> void:
	_hovered_slot = slot
	_update_item_tooltip()


func _clear_item_hover() -> void:
	_hovered_slot = null
	_hovered_channel = null
	if _item_tooltip != null:
		_item_tooltip.hide_tooltip(true)


func _update_item_tooltip() -> void:
	if is_instance_valid(_hovered_channel):
		_item_tooltip.show_info({"title": _hovered_channel.accessibility_name}, true, get_viewport().get_mouse_position())
		return
	var slot := _hovered_slot
	var inst := slot.vessel
	var title := slot.caption + " · 空"
	var body := "放入装有药液的容器，蒸馏可提高药液浓度。" if slot.is_liquid else "需要仅含易燃 100% 的纯燃料。"
	var detailed := Input.is_key_pressed(KEY_SHIFT) or (is_instance_valid(_esc_menu) and bool(_esc_menu.get("always_detailed_tooltip")))
	if inst != null:
		var def := inst.get_def()
		title = def.display_name if def != null else inst.item_id
		if inst.get_contents_total_units() > 0.0:
			title += " · " + inst.get_liquid_name()
		body = "点击取回至背包"
		if detailed and def != null:
			var lines := PackedStringArray([body, "%s　%d%%" % [def.get_durability_label(), roundi(inst.durability)]])
			lines.append_array(ItemInstance.get_inspection_weights(def, 1, inst.get_total_mass(), inst.get_contents_mass()))
			lines.append(inst.get_inspection_contents())
			var props := inst.get_inspection_mixture_properties()
			if not props.is_empty():
				lines.append(props)
			lines.append_array(def.get_inspection_properties())
			if not def.description.is_empty():
				lines.append("\n" + def.description)
			body = "\n".join(lines)
	var accent := InventoryGridWidget.LIQUID_HIGHLIGHT_COLOR if slot.is_liquid else Style.EMBER
	var info := {"title": title, "body": body, "accent": accent}
	if inst != null and not detailed:
		inst.add_hover_summary(info)
	_item_tooltip.show_info(info, detailed or inst == null, get_viewport().get_mouse_position())


class DistillerSlot extends Button:
	var is_liquid: bool
	var caption: String
	var vessel: ItemInstance
	var _amount: Label
	var _icon: Texture2D
	var _ratio := 0.0
	var _color: Color

	func _init(liquid: bool) -> void:
		is_liquid = liquid
		caption = "药液槽" if liquid else "燃料槽"
		name = "LiquidSlot" if liquid else "FuelSlot"
		custom_minimum_size = Vector2(180, 76)
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		focus_mode = Control.FOCUS_NONE
		for state in ["normal", "hover", "pressed", "hover_pressed"]:
			add_theme_stylebox_override(state, StyleBoxEmpty.new())
		var title := Workshop.label(self, caption, 17, Style.INK)
		title.position = Vector2(86, 10)
		_amount = Workshop.label(self, "", 14, Style.MUTED)
		_amount.position = Vector2(86, 36)

	func update_vessel(inst: ItemInstance, units: float, cap: float, color: Color) -> void:
		vessel = inst
		_color = color
		_ratio = units / cap if cap > 0.0 else 0.0
		if vessel == null:
			_icon = Icons.get_light_symbol("buff_wet" if is_liquid else "buff_burning")
			_amount.text = "放入药液" if is_liquid else "放入纯燃料"
			mouse_default_cursor_shape = Control.CURSOR_ARROW
		else:
			_icon = Icons.get_icon_for_instance(inst)
			_amount.text = "%s / %s" % [ItemInstance.format_units(units), ItemInstance.format_units(cap)]
			mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		accessibility_name = "%s · %s" % [caption, _amount.text]
		queue_redraw()

	func _draw() -> void:
		Style.draw_recessed_slot(self, Rect2(2, 2, 72, 72), Style.WELL, 3, 2, is_hovered())
		if _icon != null:
			var side := 32 if vessel == null else 64
			draw_texture_rect(_icon, Rect2(Vector2.ONE * (38 - side / 2), Vector2.ONE * side), false, Style.SLATE_SOFT if vessel == null else Color.WHITE)
		if vessel != null:
			Style.draw_thin_bar(self, Rect2(86, 62, size.x - 90, 6), _ratio, _color)


# The glass and lamp are drawn on the same two-pixel grid as the workshop ring.
class DistillerStage extends Control:
	var _snap: Dictionary = {}
	var _frame := 0

	func update_state(snap: Dictionary) -> void:
		if snap.active or _snap != snap:
			_frame += 1
			_snap = snap
			queue_redraw()

	func _r(x: int, y: int, w: int, h: int, color: Color) -> void:
		draw_rect(Rect2(x, y, w, h), color)

	func _draw() -> void:
		if _snap.is_empty():
			return
		var scale_factor := minf(2.0, minf(size.x / 88.0, size.y / 120.0))
		draw_set_transform((size * 0.5).round(), 0, Vector2.ONE * scale_factor)
		var ink := Style.INK
		var metal := Style.SLATE_LIGHT
		_r(-36, 48, 68, 2, Style.PAPER_SHADOW)
		_r(-40, 46, 22, 3, ink)
		_r(-32, -44, 2, 90, metal)
		_r(-30, -31, 24, 2, metal)
		_r(-1, 16, 2, 31, metal)
		for y in 31:
			var dx := 19 + (y >> 2)
			_r(-dx - 1, 16 + y, 2, 1, ink)
			_r(dx, 16 + y, 2, 1, ink)
		_r(-29, 46, 6, 2, ink)
		_r(24, 46, 6, 2, ink)
		_r(-22, 14, 45, 2, ink)
		_draw_lamp()
		_draw_flask()

	func _draw_lamp() -> void:
		var ratio: float = _snap.fuel_units / _snap.fuel_cap if _snap.fuel_cap > 0.0 else 0.0
		var fill := roundi(11 * ratio)
		_r(-1, 28, 3, 4, Style.SLATE_LIGHT)
		_r(-4, 31, 9, 4, Style.INK)
		for i in 14:
			var w := mini(9, mini(6 + i, 20 - i))
			_r(-w, 34 + i, w * 2 + 1, 1, Style.INK)
			if i > 0 and i < 13:
				_r(1 - w, 34 + i, w * 2 - 1, 1, Style.EMBER if i >= 13 - fill else Color("#e2e9e5"))
		_r(-6, 37, 1, 5, Color.WHITE)
		if _snap.active:
			for i in 10 + int(_frame % 3 == 0):
				var half := maxi(0, 4 - (i >> 1))
				var x := ((_frame + (i >> 1)) % 3) - 1 if i > 5 else 0
				_r(x - half, 27 - i, half * 2 + 1, 1, Style.EMBER if i < 2 else Style.HAZARD)
				if i > 0 and i < 6:
					_r(-1, 27 - i, 3, 1, Color("#fff8dc"))

	func _draw_flask() -> void:
		var ratio: float = _snap.liquid_units / _snap.liquid_cap if _snap.liquid_cap > 0.0 else 0.0
		var top := 12 - roundi(32 * ratio) if ratio > 0.0 else 13
		var liquid: Color = _snap.liquid_color
		var glass := Color("#fbfdfb")
		for dy in range(-18, 19):
			var y := dy - 4
			var w := floori(sqrt(334 - dy * dy))
			_r(-w, y, 2 * w + 1, 1, Style.INK)
			if absi(dy) > 16:
				continue
			var inner := floori(sqrt(265 - dy * dy))
			var col := liquid if y >= top else glass
			_r(-inner, y, 2 * inner + 1, 1, col.darkened(0.15) if y >= top else Color("#dce7e5"))
			var shade := mini(2 * inner, 3 + maxi(0, dy - 7))
			_r(-inner, y, 2 * inner + 1 - shade, 1, col.lightened(0.35) if y == top else col)
		_r(-5, -36, 11, 16, Style.INK)
		_r(-3, -36, 7, 17, glass)
		_r(-7, -39, 15, 3, Style.INK)
		_r(-8, -32, 2, 5, Style.SLATE_LIGHT)
		_r(7, -32, 2, 5, Style.SLATE_LIGHT)
		_r(-12, -12, 2, 5, Color.WHITE)
		_r(-10, -14, 2, 2, Color.WHITE)
		if not _snap.active:
			return
		for b in 4:
			var t := (_frame + b * 3) % (6 + b)
			var y := 9 - roundi(float(9 - top) * t / (6 + b))
			if y > top + 1:
				_r(-8 + b * 5, y, 2, 2, glass)
		for k in 3:
			var t := (_frame + k * 5) % 15
			if t < 10:
				var x := -1 + (1 if (t >> 2) % 2 else -1) * (k - 1) * 2
				var side := 2 if t < 6 else 1
				_r(x, -41 - t * 2, side, side, Style.SLATE_LIGHT if t >= 6 else glass)
