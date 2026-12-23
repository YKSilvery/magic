class_name MainHandHUD
extends Control

signal action_requested(action: String)
signal slot_clicked_in_inventory(slot_idx: int, item: ItemInstance)
signal slot_right_clicked(slot_idx: int, item: ItemInstance)
signal slot_drag_started(slot_idx: int, item: ItemInstance)
signal slot_drag_moved(slot_idx: int, item: ItemInstance, global_pos: Vector2)
signal slot_drag_ended(slot_idx: int, item: ItemInstance, global_pos: Vector2)

const Style = preload("res://scripts/ui/hud_legacy_style.gd")
const UIPanel = preload("res://scripts/ui/ui_panel_style.gd")
const Grid = preload("res://scripts/ui/inventory_grid_widget.gd")
const Icons = preload("res://scripts/ui/pixel_icons.gd")

const SLOT_SIZE := 68
const SLOT_SPACING := 8
const SLOT_BOTTOM_MARGIN := 16
const DRAG_THRESHOLD_PX := 8.0
const SLOT_BACKGROUND := UIPanel.GLASS_SLOT_BG
const INACTIVE_BACKGROUND := Color(0.08, 0.11, 0.12, 0.16)
const SELECTED_EDGE := Color("#fff8e4")
const INACTIVE_EDGE := UIPanel.GLASS_EDGE_SOFT
const INACTIVE_ICON_TINT := Color(0.60, 0.62, 0.64, 0.72)
const BROKEN_BAR_COLOR := Color(0.82, 0.28, 0.22, 0.95)

var inventory: Inventory
var inventory_mode: bool = false
var _hotbar_row: HBoxContainer
var _slot_tip: HoverTooltip
var _inventory_drag_source: ItemInstance
var _tip_slot := -1
var _tip_info := {}
var _tip_crack_seconds: Array[int] = []
var _last_charge := 0.0
var _slot_nodes: Array[Dictionary] = []
var _menu := VBoxContainer.new()
var _use := Button.new()
var _mortar := Button.new()
var _assemble := Button.new()
var _shown_item: ItemInstance

var _drag_press_active: bool = false
var _drag_active: bool = false
var _drag_press_slot: int = -1
var _drag_start_pos: Vector2 = Vector2.ZERO
var _drag_item: ItemInstance = null
var _drag_ghost: PanelContainer = null
var _drag_symbol: TextureRect = null

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	Style.apply_pixel_theme_overrides(self)

	_hotbar_row = HBoxContainer.new()
	_hotbar_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_hotbar_row.add_theme_constant_override("separation", SLOT_SPACING)
	_hotbar_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_hotbar_row)
	_hotbar_row.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_hotbar_row.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_hotbar_row.offset_top = -SLOT_BOTTOM_MARGIN - SLOT_SIZE
	_hotbar_row.offset_bottom = -SLOT_BOTTOM_MARGIN

	add_child(_menu)
	_menu.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_menu.offset_left = -52
	_menu.offset_right = 52
	_menu.offset_bottom = -SLOT_BOTTOM_MARGIN - SLOT_SIZE - 6
	_menu.grow_vertical = Control.GROW_DIRECTION_BEGIN
	for entry in [[_use, "use"], [_mortar, "mortar"], [_assemble, "assemble"]]:
		var button: Button = entry[0]
		var action: String = entry[1]
		_menu.add_child(button)
		Style.symbol_button(button)
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		button.pressed.connect(_choose_action.bind(action))
	_mortar.text = "捣药"
	_assemble.text = "装配"
	_menu.hide()
	_slot_tip = HoverTooltip.new()
	_slot_tip.top_level = true
	add_child(_slot_tip)

	visibility_changed.connect(func():
		_menu.hide()
		if not is_visible_in_tree():
			_cancel_slot_drag()
	)
	refresh()

func _exit_tree() -> void:
	_cancel_slot_drag()

func _rebuild_slot_nodes(count: int) -> void:
	for entry in _slot_nodes:
		var panel: PanelContainer = entry["panel"]
		if is_instance_valid(panel):
			_hotbar_row.remove_child(panel)
			panel.queue_free()
	_slot_nodes.clear()

	for slot_idx in range(count):
		var panel := PanelContainer.new()
		panel.custom_minimum_size = Vector2(SLOT_SIZE, SLOT_SIZE)
		panel.mouse_filter = Control.MOUSE_FILTER_STOP
		panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		_hotbar_row.add_child(panel)

		var inner := Control.new()
		inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.add_child(inner)
		inner.draw.connect(_draw_indicators.bind(slot_idx))

		var icon := Grid.add_centered_icon(inner, null, 48)

		var key_lbl := Label.new()
		key_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		key_lbl.text = str(slot_idx + 1)
		key_lbl.add_theme_font_size_override("font_size", 12)
		key_lbl.add_theme_color_override("font_outline_color", Color("#1b211e"))
		key_lbl.add_theme_constant_override("outline_size", 2)
		inner.add_child(key_lbl)
		key_lbl.position = Vector2(5, 2)

		var count_lbl := Label.new()
		count_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		count_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		count_lbl.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		count_lbl.add_theme_font_size_override("font_size", 16)
		count_lbl.add_theme_color_override("font_color", Color(0.98, 0.99, 0.96, 1.0))
		count_lbl.add_theme_constant_override("outline_size", 0)
		count_lbl.add_theme_color_override("font_shadow_color", Color(0.04, 0.06, 0.08, 0.92))
		count_lbl.add_theme_constant_override("shadow_offset_x", 2)
		count_lbl.add_theme_constant_override("shadow_offset_y", 2)
		count_lbl.add_theme_constant_override("shadow_outline_size", 2)
		inner.add_child(count_lbl)
		count_lbl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		count_lbl.offset_right = -4
		count_lbl.offset_bottom = -2

		panel.gui_input.connect(_on_slot_input.bind(slot_idx))
		_slot_nodes.append({
			"panel": panel,
			"inner": inner,
			"icon": icon,
			"count": count_lbl,
			"key": key_lbl,
			"slot_index": slot_idx,
		})

	var total_w := float(count * SLOT_SIZE + maxi(0, count - 1) * SLOT_SPACING)
	_hotbar_row.offset_left = -total_w * 0.5
	_hotbar_row.offset_right = total_w * 0.5

func set_inventory_mode(enabled: bool) -> void:
	if inventory_mode == enabled:
		return
	inventory_mode = enabled
	if enabled:
		_menu.hide()
	else:
		_cancel_slot_drag()
	refresh()

func hotbar_slot_at(global_pos: Vector2) -> int:
	for entry in _slot_nodes:
		var panel: PanelContainer = entry["panel"]
		if is_instance_valid(panel) and panel.get_global_rect().grow(8.0).has_point(global_pos):
			return int(entry["slot_index"])
	return -1

func set_inventory_drag_source(source: ItemInstance) -> void:
	_inventory_drag_source = source
	refresh()

func set_drag_ghost_hint(symbol_id: String, border_color: Color = Color(0, 0, 0, 0), snap_center: Vector2 = Vector2(-1, -1)) -> void:
	if _drag_ghost == null or not is_instance_valid(_drag_ghost):
		return
	if snap_center.x >= 0.0:
		_drag_ghost.global_position = snap_center - Vector2(float(SLOT_SIZE) * 0.5, float(SLOT_SIZE) * 0.5)
	if symbol_id.is_empty():
		if _drag_symbol != null:
			_drag_symbol.visible = false
		if border_color.a > 0.001:
			Style.apply_chamfer_panel(_drag_ghost, 3, 2, UIPanel.GLASS_SLOT_HOT, border_color, 0.0, 0.0)
		else:
			Style.apply_chamfer_panel(_drag_ghost, 2, 2, UIPanel.GLASS_SLOT_BG, UIPanel.GLASS_EDGE, 0.0, 0.0)
	else:
		if _drag_symbol != null:
			_drag_symbol.visible = true
			_drag_symbol.texture = Icons.get_symbol(symbol_id)
		var col := border_color if border_color.a > 0.001 else UIPanel.GOLD
		Style.apply_chamfer_panel(_drag_ghost, 3, 2, UIPanel.GLASS_SLOT_HOT, col, 0.0, 0.0)

func _on_slot_input(event: InputEvent, slot_idx: int) -> void:
	if not (event is InputEventMouseButton):
		return
	var mb := event as InputEventMouseButton
	if not mb.pressed:
		return
	if slot_idx < 0 or slot_idx >= _slot_nodes.size():
		return
	var item := inventory.get_hotbar_item(slot_idx) if inventory != null else null
	if mb.button_index == MOUSE_BUTTON_RIGHT:
		(_slot_nodes[slot_idx]["panel"] as PanelContainer).accept_event()
		slot_right_clicked.emit(slot_idx, item)
		return
	if mb.button_index != MOUSE_BUTTON_LEFT:
		return
	(_slot_nodes[slot_idx]["panel"] as PanelContainer).accept_event()
	if inventory_mode:
		_menu.hide()
		if item != null:
			_drag_press_active = true
			_drag_active = false
			_drag_press_slot = slot_idx
			_drag_start_pos = get_viewport().get_mouse_position()
			_drag_item = item
		else:
			if inventory != null:
				inventory.select_hotbar_slot(slot_idx)
			slot_clicked_in_inventory.emit(slot_idx, null)
		return
	var active_idx := inventory.active_hotbar_index if inventory != null else 0
	if inventory != null and slot_idx != active_idx:
		_menu.hide()
		inventory.select_hotbar_slot(slot_idx)
		return
	if _shown_item != null and (_use.visible or _mortar.visible or _assemble.visible):
		_menu.visible = not _menu.visible
		if _menu.visible:
			_position_menu_above_slot(slot_idx)

func _start_slot_drag(cur_pos: Vector2) -> void:
	_drag_active = true
	_drag_ghost = PanelContainer.new()
	_drag_ghost.top_level = true
	_drag_ghost.z_index = 120
	_drag_ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drag_ghost.custom_minimum_size = Vector2(SLOT_SIZE, SLOT_SIZE)
	_drag_ghost.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	Style.apply_chamfer_panel(_drag_ghost, 2, 2, UIPanel.GLASS_SLOT_BG, UIPanel.GLASS_EDGE, 0.0, 0.0)

	var inner := Control.new()
	inner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drag_ghost.add_child(inner)

	var item_id := _drag_item.item_id if _drag_item != null else ""
	var drag_tex := Icons.get_icon_for_instance(_drag_item) if _drag_item != null else Icons.get_icon(item_id)
	Grid.add_centered_icon(inner, drag_tex, 48, -2)
	_drag_symbol = Grid.add_drag_symbol(inner)
	_drag_symbol.visible = false

	add_child(_drag_ghost)
	_update_slot_drag_ghost(cur_pos)
	slot_drag_started.emit(_drag_press_slot, _drag_item)

func _update_slot_drag_ghost(cur_pos: Vector2) -> void:
	if _drag_ghost == null or not is_instance_valid(_drag_ghost):
		return
	_drag_ghost.global_position = cur_pos - Vector2(float(SLOT_SIZE) * 0.5, float(SLOT_SIZE) * 0.5)

func _cancel_slot_drag() -> void:
	_drag_press_active = false
	_drag_active = false
	_drag_press_slot = -1
	_drag_item = null
	if _drag_ghost != null and is_instance_valid(_drag_ghost):
		_drag_ghost.queue_free()
	_drag_ghost = null
	_drag_symbol = null

func _position_menu_above_slot(slot_idx: int) -> void:
	var count := _slot_nodes.size()
	var total_w := float(count * SLOT_SIZE + maxi(0, count - 1) * SLOT_SPACING)
	var slot_center_x := -total_w * 0.5 + float(slot_idx) * float(SLOT_SIZE + SLOT_SPACING) + float(SLOT_SIZE) * 0.5
	_menu.offset_left = slot_center_x - 52.0
	_menu.offset_right = slot_center_x + 52.0
	_menu.offset_top = _menu.offset_bottom - _menu.get_combined_minimum_size().y

func _choose_action(action: String) -> void:
	_menu.hide()
	action_requested.emit(action)

func _input(event: InputEvent) -> void:
	if _drag_press_active:
		if event is InputEventMouseMotion:
			var cur_pos := get_viewport().get_mouse_position()
			if not _drag_active and cur_pos.distance_to(_drag_start_pos) > DRAG_THRESHOLD_PX:
				_start_slot_drag(cur_pos)
			elif _drag_active:
				_update_slot_drag_ghost(cur_pos)
				slot_drag_moved.emit(_drag_press_slot, _drag_item, cur_pos)
		elif event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
				var release_pos := get_viewport().get_mouse_position()
				var was_dragging := _drag_active
				var slot_idx := _drag_press_slot
				var item := _drag_item
				_cancel_slot_drag()
				if was_dragging:
					slot_drag_ended.emit(slot_idx, item, release_pos)
				else:
					if inventory != null:
						inventory.select_hotbar_slot(slot_idx)
					slot_clicked_in_inventory.emit(slot_idx, item)
	if not _menu.is_visible_in_tree():
		return
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_menu.hide()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed:
		if _menu.get_global_rect().has_point(event.position):
			return
		for entry in _slot_nodes:
			var panel: PanelContainer = entry["panel"]
			if is_instance_valid(panel) and panel.get_global_rect().has_point(event.position):
				return
		_menu.hide()

func setup(p_inventory: Inventory) -> void:
	if inventory != null:
		if inventory.inventory_changed.is_connected(refresh):
			inventory.inventory_changed.disconnect(refresh)
		if inventory.wand_charged.is_connected(_redraw_charge):
			inventory.wand_charged.disconnect(_redraw_charge)
		if inventory.main_hand_changed.is_connected(_on_main_hand_changed):
			inventory.main_hand_changed.disconnect(_on_main_hand_changed)
	inventory = p_inventory
	if inventory != null:
		inventory.inventory_changed.connect(refresh)
		inventory.wand_charged.connect(_redraw_charge)
		inventory.main_hand_changed.connect(_on_main_hand_changed)
	refresh()

func _on_main_hand_changed(_item: ItemInstance) -> void:
	refresh()

func get_slot_count() -> int:
	return _slot_nodes.size()

func refresh() -> void:
	_tip_slot = -1
	if _hotbar_row == null:
		return
	var slot_count := inventory.get_hotbar_size() if inventory != null else 1
	if _slot_nodes.size() != slot_count:
		_rebuild_slot_nodes(slot_count)

	var active_idx := inventory.active_hotbar_index if inventory != null else 0
	var held := inventory.get_main_hand_item() if inventory != null else null
	if held != _shown_item:
		_menu.hide()
		_shown_item = held

	var held_def := held.get_def() if held != null else null
	_use.visible = held_def != null and (held_def.placed_scene != null or held_def.is_consumable or held_def.category == "knowledge")
	var blocker := ""
	if held_def != null and held_def.is_container:
		_use.visible = not held.contents.is_empty()
		blocker = ItemInstance.get_drink_blocker(held.contents)
	_use.disabled = not blocker.is_empty()
	_use.tooltip_text = blocker
	_mortar.visible = held_def != null and held_def.is_mortar_tool
	_assemble.visible = held_def != null and held_def.is_wand()
	_use.text = "饮用全部" if held_def != null and held_def.is_container else ("阅读" if held_def != null and held_def.category == "knowledge" else ("放置" if held_def != null and held_def.placed_scene != null else ("传送" if held != null and held.item_id == "simple_teleport_device" else "使用")))
	if not (_use.visible or _mortar.visible or _assemble.visible):
		_menu.hide()

	for slot_idx in range(slot_count):
		var entry: Dictionary = _slot_nodes[slot_idx]
		var panel: PanelContainer = entry["panel"]
		var inner: Control = entry["inner"]
		var icon: TextureRect = entry["icon"]
		var count_lbl: Label = entry["count"]
		var key_lbl: Label = entry["key"]
		var item := inventory.get_hotbar_item(slot_idx) if inventory != null else null
		var def := item.get_def() if item != null else null
		var is_active := slot_idx == active_idx

		var bg := SLOT_BACKGROUND if is_active else INACTIVE_BACKGROUND
		var edge := SELECTED_EDGE if is_active else INACTIVE_EDGE
		if Grid.is_compatible_liquid_target(_inventory_drag_source, item):
			var hl_col := Grid.LIQUID_HIGHLIGHT_WAND_COLOR if (def != null and (def.is_wand() or def.is_chargeable_weapon())) else Grid.LIQUID_HIGHLIGHT_COLOR
			bg = bg.lerp(hl_col, 0.22)
			edge = hl_col
		Style.apply_chamfer_panel(panel, 4, 2, bg, edge, 0, 0)

		icon.texture = Icons.get_icon_for_instance(item) if item != null else Icons.get_light_symbol("hand")
		icon.modulate = Color.WHITE if is_active else INACTIVE_ICON_TINT

		key_lbl.visible = slot_count > 1
		key_lbl.add_theme_color_override("font_color", SELECTED_EDGE if is_active else INACTIVE_EDGE)

		count_lbl.visible = def != null and (item.count > 1 or (def.is_consumable and def.max_stack > 1))
		count_lbl.text = "×%d" % item.count if count_lbl.visible else ""
		count_lbl.modulate = Color.WHITE if is_active else Color(0.70, 0.72, 0.74, 0.80)

		if inventory_mode:
			panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		elif is_active:
			panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if (_use.visible or _mortar.visible or _assemble.visible) else Control.CURSOR_ARROW
		else:
			panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

		panel.accessibility_name = def.display_name if def != null else "空槽位"
		inner.queue_redraw()

func _build_slot_tooltip(item: ItemInstance, def: ItemDefinition, slot_idx: int, is_active: bool, slot_count: int) -> String:
	var lines: PackedStringArray = []
	if def != null:
		if def.is_container:
			lines.append(item.get_inspection_contents())
			if item.get_contents_total_units() < item.get_container_capacity():
				lines.append("随身入水时会逐渐灌入周围液体")
		elif def.is_wand():
			lines.append(item.get_inspection_contents())
			lines.append("右键（可长按）向光标发射")
		elif def.is_sling():
			lines.append("消耗背包碎石，右键向光标发射")
		elif def.is_melee():
			lines.append("点击敌人追击并横扫")
			if def.is_chargeable_weapon():
				lines.append(item.get_inspection_contents())
		else:
			lines.append(def.description)
	if slot_count > 1 and not is_active:
		lines.append("点击或按 %d 切换至主手" % (slot_idx + 1))
	return "\n".join(lines)

func _process(_dt: float) -> void:
	if inventory != null and inventory.manual_charge != _last_charge:
		_last_charge = inventory.manual_charge
		_redraw_charge()
	if is_visible_in_tree() and inventory != null and not _menu.visible and not _drag_press_active and _inventory_drag_source == null:
		var hovered := get_viewport().gui_get_hovered_control()
		for entry in _slot_nodes:
			if entry.panel != hovered:
				continue
			var item := inventory.get_hotbar_item(entry.slot_index)
			if item != null and item.get_def() != null:
				# Re-evaluate the circuit only on inventory changes or a visible timer tick.
				var seconds := ItemInstance.get_crack_seconds(item)
				if _tip_slot != entry.slot_index or seconds != _tip_crack_seconds:
					_tip_slot = entry.slot_index
					_tip_crack_seconds = seconds
					_tip_info = {
						"title": item.get_def().display_name,
						"body": _build_slot_tooltip(item, item.get_def(), _tip_slot, _tip_slot == inventory.active_hotbar_index, _slot_nodes.size()),
						"property_entries": ItemInstance.describe_component_entries(item.get_contents_unit_effects()),
					}
				var bounds := get_viewport_rect()
				bounds.end.y = _hotbar_row.get_global_rect().position.y - 6
				var anchor := hovered.get_global_rect().get_center()
				_slot_tip.show_info(_tip_info, true, anchor, null, bounds)
				return
	if _slot_tip.visible:
		_slot_tip.hide_tooltip()

func _redraw_charge() -> void:
	if inventory.active_hotbar_index < _slot_nodes.size() and inventory.active_hotbar_index >= 0:
		_slot_nodes[inventory.active_hotbar_index]["inner"].queue_redraw()

func _draw_indicators(slot_idx: int) -> void:
	if inventory == null or slot_idx < 0 or slot_idx >= _slot_nodes.size():
		return
	var item := inventory.get_hotbar_item(slot_idx)
	if item == null:
		return
	var def := item.get_def()
	if def == null:
		return
	var inner: Control = _slot_nodes[slot_idx]["inner"]
	var is_active := slot_idx == inventory.active_hotbar_index
	if is_active and def.is_wand() and inventory.manual_charge > 0.0:
		var charge_width := inner.size.x - 12.0
		inner.draw_rect(Rect2(6, 3, charge_width, 4), Color("#393338"))
		inner.draw_rect(Rect2(6, 3, charge_width * inventory.manual_charge, 4), Color("#ffda70") if inventory.manual_charge < 1.0 else Color.WHITE)
	if is_active and def.is_wand() and inventory.is_wand_charged() and not item.is_broken():
		var assembly: Dictionary = item.states.get(WandAssembly.STATE_KEY, {})
		for part in assembly.get("modules", []):
			if part.get("item_id") == "mod_ambush":
				var circuit := WandAssembly.evaluate_circuit(item)
				if circuit.is_ready and circuit.lit_cells.has("%d,%d" % [part.col, part.row]):
					inner.draw_rect(Rect2(Vector2.ZERO, inner.size).grow(-2), Color("#ffd46a"), false, 2)
					break
	if def.is_container or def.is_chargeable_weapon() or def.is_wand():
		var capacity := item.get_channel_capacity()
		var total_units := item.get_contents_total_units()
		if capacity > 0.0 and total_units > 0.0:
			var height := clampi(roundi(20 * total_units / capacity), 1, 20)
			var fill_col := Color("#92d6d8") if is_active else Color("#6a8a8b")
			inner.draw_rect(Rect2(6, 24, 3, 20), Color("#555c58"))
			inner.draw_rect(Rect2(6, 44 - height, 3, height), fill_col)
	var is_broken_weapon := item.is_broken() and def.category == "weapon"
	if is_broken_weapon:
		var broken_track := Rect2(13, SLOT_SIZE - 10, SLOT_SIZE - 26, 4)
		inner.draw_rect(broken_track, BROKEN_BAR_COLOR)
		var badge_rect := Rect2(SLOT_SIZE - 20, 4, 16, 15)
		inner.draw_rect(badge_rect, BROKEN_BAR_COLOR)
		var font := inner.get_theme_default_font()
		if font == null:
			font = ThemeDB.fallback_font
		if font != null:
			inner.draw_string(font, Vector2(badge_rect.position.x + 2.5, badge_rect.position.y + 11.5), "损", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color.WHITE)
	elif def.max_stack == 1 and (def.category in ["tool", "weapon"] or def.is_container):
		var track := Rect2(13, SLOT_SIZE - 10, SLOT_SIZE - 26, 4)
		inner.draw_rect(track, Color("#737670"))
		track.size.x = clampi(roundi(track.size.x * item.durability / 100.0), 0, int(track.size.x))
		if track.size.x > 0:
			inner.draw_rect(track, SELECTED_EDGE if is_active else INACTIVE_EDGE)
