class_name InventoryUI
extends Control

const LiquidAmountDialog = preload("res://scripts/ui/liquid_amount_dialog.gd")
var _pour_dialog: LiquidAmountDialog

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")
const _InventoryGridWidget = preload("res://scripts/ui/inventory_grid_widget.gd")

const Workshop = preload("res://scripts/ui/workshop_ui.gd")
const _Icons = preload("res://scripts/ui/pixel_icons.gd")
const CATEGORIES := {"all": "全部物品", "material": "材料", "consumable": "可食用", "tool": "工具", "weapon": "武器", "container": "容器", "station": "设施", "fuel": "燃料", "knowledge": "知识"}

signal drop_requested(stack_index: int, count: int)
signal main_hand_drop_requested()
signal use_requested(stack_index: int)
signal mortar_requested(stack_index: int)
signal empty_container_requested(stack_index: int)
signal open_crafting_requested()
signal closed()

const MAIN_HAND_SLOT_SIZE: int = 66
const DRAG_THRESHOLD_PX: float = 8.0

var slime_stats: SlimeStats
var inventory: Inventory
var warp_controller: WarpController

var _panel_frame: PanelContainer
var _capacity_meter: HBoxContainer
var _grid_panel: PanelContainer
var _grid_widget: _InventoryGridWidget
var _main_hand_slot: PanelContainer
var _main_hand_inner: Control
var _details_panel: PanelContainer
var _preview_icon: TextureRect
var _preview_frame: PanelContainer
var _preview_type_icon: TextureRect
var _category_buttons := {}
var _carry_bar: ProgressBar
var _slime_status: TextureRect
var _preview_name_lbl: Label
var _preview_dur_bar: ProgressBar
var _preview_desc_lbl: Label
var _actions_box: GridContainer

var _selected_info: Dictionary = {}
var _action_state: Array = []

var _mh_hovered: bool = false
var _mh_press_active: bool = false
var _mh_dragging: bool = false
var _mh_press_start_pos: Vector2 = Vector2.ZERO
var _mh_press_info: Dictionary = {}
var _mh_drag_ghost: PanelContainer = null
var _mh_drag_ghost_hint: TextureRect = null

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_build_ui()
	_pour_dialog = LiquidAmountDialog.new()
	add_child(_pour_dialog)

func _exit_tree() -> void:
	_cancel_mh_drag()

func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_cancel_mh_drag()

func setup(p_stats: SlimeStats, p_inv: Inventory, p_warp: WarpController) -> void:
	if inventory != null:
		if inventory.inventory_changed.is_connected(refresh):
			inventory.inventory_changed.disconnect(refresh)
		if inventory.main_hand_changed.is_connected(_on_main_hand_changed):
			inventory.main_hand_changed.disconnect(_on_main_hand_changed)
	if slime_stats != null and slime_stats.mass_changed.is_connected(_on_mass_changed):
		slime_stats.mass_changed.disconnect(_on_mass_changed)

	slime_stats = p_stats
	inventory = p_inv
	warp_controller = p_warp

	if inventory != null:
		if not inventory.inventory_changed.is_connected(refresh):
			inventory.inventory_changed.connect(refresh)
		if not inventory.main_hand_changed.is_connected(_on_main_hand_changed):
			inventory.main_hand_changed.connect(_on_main_hand_changed)
	if slime_stats != null and not slime_stats.mass_changed.is_connected(_on_mass_changed):
		slime_stats.mass_changed.connect(_on_mass_changed)
	if _grid_widget != null:
		_grid_widget.setup(inventory, warp_controller, false)

func _on_mass_changed(_new_mass: float, _old_mass: float) -> void:
	if visible and inventory != null and _carry_bar != null:
		_refresh_capacity()

func _on_main_hand_changed(_item: ItemInstance) -> void:
	refresh()

func open_panel() -> void:
	visible = true
	refresh()

func close_panel() -> void:
	_cancel_mh_drag()
	visible = false

func toggle() -> void:
	if visible:
		close_panel()
	else:
		open_panel()

func _build_ui() -> void:
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	_panel_frame = PanelContainer.new()
	_panel_frame.anchor_left = 0.06
	_panel_frame.anchor_right = 0.94
	_panel_frame.anchor_top = 0.08
	_panel_frame.anchor_bottom = 0.92
	_panel_frame.mouse_filter = Control.MOUSE_FILTER_STOP
	_UIPanelStyle.frame(_panel_frame)
	add_child(_panel_frame)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	_panel_frame.add_child(margin)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 8)
	margin.add_child(content)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	content.add_child(header)
	var bag := _make_symbol("bag", 40, "身体背包（I / Tab）")
	header.add_child(bag)
	header.add_child(VSeparator.new())
	_capacity_meter = HBoxContainer.new()
	_capacity_meter.alignment = BoxContainer.ALIGNMENT_CENTER
	_capacity_meter.add_theme_constant_override("separation", 7)
	_capacity_meter.mouse_filter = Control.MOUSE_FILTER_STOP
	header.add_child(_capacity_meter)
	_capacity_meter.add_child(_make_symbol("capacity", 28))
	_carry_bar = ProgressBar.new()
	_carry_bar.show_percentage = false
	_carry_bar.step = 0.0
	_carry_bar.add_theme_stylebox_override("fill", _UIPanelStyle.make_chamfer_panel(1, 1, _UIPanelStyle.MINT, _UIPanelStyle.MINT, 0, 0))
	_carry_bar.custom_minimum_size = Vector2(174, 10)
	_carry_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_carry_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_capacity_meter.add_child(_carry_bar)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)
	var craft := Button.new()
	craft.name = "CraftButton"
	Workshop.action_button(craft, "hammer", "打开制作（C）")
	craft.custom_minimum_size = Vector2(40, 40)
	craft.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	craft.pressed.connect(func():
		close_panel()
		open_crafting_requested.emit()
	)
	header.add_child(craft)
	var close := Button.new()
	close.name = "CloseButton"
	Workshop.action_button(close, "close", "关闭背包（I / Tab）")
	close.custom_minimum_size = Vector2(40, 40)
	close.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	close.pressed.connect(func():
		close_panel()
		closed.emit()
	)
	header.add_child(close)
	content.add_child(HSeparator.new())

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 10)
	content.add_child(body)
	var rail := VBoxContainer.new()
	rail.add_theme_constant_override("separation", 3)
	body.add_child(rail)
	var toggles := ButtonGroup.new()
	for id: String in CATEGORIES:
		var tab := Button.new()
		tab.name = id
		Workshop.action_button(tab, "mystery" if id == "knowledge" else id, CATEGORIES[id])
		tab.add_theme_constant_override("icon_max_width", 25)
		tab.custom_minimum_size = Vector2(44, 33)
		tab.toggle_mode = true
		tab.button_group = toggles
		tab.button_pressed = id == "all"
		tab.pressed.connect(_on_category_pressed.bind(id))
		tab.add_theme_stylebox_override("pressed", _UIPanelStyle.make_chamfer_panel(2, 2, Color("#476548"), _UIPanelStyle.MINT, 4, 2))
		tab.add_theme_stylebox_override("hover_pressed", tab.get_theme_stylebox("pressed"))
		_category_buttons[id] = tab
		rail.add_child(tab)

	var stack_column := VBoxContainer.new()
	stack_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stack_column.add_theme_constant_override("separation", 5)
	body.add_child(stack_column)
	_grid_panel = PanelContainer.new()
	_grid_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_UIPanelStyle.apply_chamfer_panel(_grid_panel, 2, 2, _UIPanelStyle.WELL, Color("#425a4a"), 7, 7)
	stack_column.add_child(_grid_panel)
	_grid_widget = _InventoryGridWidget.new()
	_grid_widget.configure(0, 96, _panel_frame, true)
	_grid_widget.item_clicked.connect(_on_grid_item_clicked)
	_grid_widget.item_dragged_outside.connect(_on_grid_item_dragged_outside)
	_grid_widget.item_dropped_at.connect(_on_grid_item_dropped_at)
	_grid_panel.add_child(_grid_widget)
	if inventory != null:
		_grid_widget.setup(inventory, warp_controller, false)

	_details_panel = PanelContainer.new()
	_UIPanelStyle.inset(_details_panel)
	body.add_child(_details_panel)
	var details := VBoxContainer.new()
	details.add_theme_constant_override("separation", 7)
	_details_panel.add_child(details)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	details.add_child(scroll)
	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", 8)
	rv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(rv)

	var item_header := HBoxContainer.new()
	item_header.add_theme_constant_override("separation", 10)
	rv.add_child(item_header)
	_preview_frame = PanelContainer.new()
	_preview_frame.mouse_filter = Control.MOUSE_FILTER_STOP
	_preview_frame.custom_minimum_size = Vector2(100, 100)
	_UIPanelStyle.apply_chamfer_panel(_preview_frame, 2, 2, _UIPanelStyle.SURFACE, _UIPanelStyle.LINE, 0, 0)
	item_header.add_child(_preview_frame)
	var image_area := Control.new()
	image_area.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview_frame.add_child(image_area)
	_preview_icon = _InventoryGridWidget.add_centered_icon(image_area, null, 96)
	var item_text := VBoxContainer.new()
	item_text.alignment = BoxContainer.ALIGNMENT_CENTER
	item_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	item_header.add_child(item_text)
	_preview_name_lbl = _label("", 21, _UIPanelStyle.CREAM)
	_preview_name_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	item_text.add_child(_preview_name_lbl)
	_preview_type_icon = _make_symbol("", 24)
	_preview_type_icon.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_preview_type_icon.mouse_filter = Control.MOUSE_FILTER_STOP
	item_text.add_child(_preview_type_icon)
	rv.add_child(HSeparator.new())
	_preview_dur_bar = ProgressBar.new()
	_preview_dur_bar.show_percentage = false
	_preview_dur_bar.custom_minimum_size = Vector2(0, 10)
	_preview_dur_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	rv.add_child(_preview_dur_bar)
	_preview_desc_lbl = _label("", 15, _UIPanelStyle.MUTED)
	_preview_desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rv.add_child(_preview_desc_lbl)
	_actions_box = GridContainer.new()
	_actions_box.columns = 4
	_actions_box.add_theme_constant_override("h_separation", 5)
	_actions_box.add_theme_constant_override("v_separation", 4)
	details.add_child(_actions_box)

	content.add_child(HSeparator.new())
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	content.add_child(footer)
	_main_hand_slot = PanelContainer.new()
	_main_hand_slot.custom_minimum_size = Vector2(MAIN_HAND_SLOT_SIZE, MAIN_HAND_SLOT_SIZE)
	_main_hand_slot.mouse_filter = Control.MOUSE_FILTER_STOP
	_main_hand_slot.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_style_main_hand_slot(false, false)
	footer.add_child(_main_hand_slot)
	_main_hand_inner = Control.new()
	_main_hand_inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_main_hand_slot.add_child(_main_hand_inner)
	_main_hand_slot.mouse_entered.connect(_on_main_hand_mouse_entered)
	_main_hand_slot.mouse_exited.connect(_on_main_hand_mouse_exited)
	_main_hand_slot.gui_input.connect(_on_main_hand_gui_input)
	var footer_spacer := Control.new()
	footer_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(footer_spacer)
	_slime_status = _make_symbol("slime", 40, "身体状态")
	footer.add_child(_slime_status)
	resized.connect(_fit_frame)
	_fit_frame()

func _fit_frame() -> void:
	if _panel_frame == null or size.x < 320:
		return
	var side := clampf((size.x - 860.0) / (2.0 * size.x), 0.018, 0.06)
	var top := clampf((size.y - 530.0) / (2.0 * size.y), 0.015, 0.08)
	_panel_frame.anchor_left = side
	_panel_frame.anchor_right = 1.0 - side
	_panel_frame.anchor_top = top
	_panel_frame.anchor_bottom = 1.0 - top
	_details_panel.custom_minimum_size.x = clampf(size.x * (1.0 - 2.0 * side) * 0.31, 238, 390)

func _make_symbol(id: String, pixels: int, hint: String = "") -> TextureRect:
	var rect := TextureRect.new()
	rect.texture = _Icons.get_symbol(id)
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.custom_minimum_size = Vector2(pixels, pixels)
	rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rect.tooltip_text = hint
	rect.accessibility_name = hint
	rect.mouse_filter = Control.MOUSE_FILTER_STOP if not hint.is_empty() else Control.MOUSE_FILTER_IGNORE
	return rect

func _label(value: String, font_size: int, tint: Color) -> Label:
	var label := Label.new()
	label.text = value
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", tint)
	return label

func _on_category_pressed(id: String) -> void:
	_grid_widget.set_category(id)
	_selected_info = {}
	refresh(false)

func _build_main_hand_info(inst: ItemInstance) -> Dictionary:
	var info := _InventoryGridWidget.build_item_info_for_instance(inst, -1)
	if not info.is_empty():
		info["is_main_hand"] = true
	return info

func _style_main_hand_slot(hovered: bool, selected: bool) -> void:
	if _main_hand_slot == null:
		return
	var bg := _UIPanelStyle.SURFACE
	var border := _UIPanelStyle.LINE
	if selected:
		bg = Color("#344f3e")
		border = _UIPanelStyle.MINT
	if hovered:
		bg = Color("#3d5847")
		border = _UIPanelStyle.CREAM
	_UIPanelStyle.apply_chamfer_panel(_main_hand_slot, 3, 2, bg, border, 0.0, 0.0)

func _refresh_main_hand_slot() -> void:
	if _main_hand_inner == null:
		return
	for c in _main_hand_inner.get_children():
		_main_hand_inner.remove_child(c)
		c.queue_free()

	var mh: ItemInstance = inventory.get_main_hand_item() if inventory != null else null
	if mh == null:
		_InventoryGridWidget.add_centered_icon(_main_hand_inner, _Icons.get_symbol("hand"), 32)
		_main_hand_slot.tooltip_text = "主手 · 空\n拖入一件物品以手持。"
	else:
		_main_hand_slot.tooltip_text = "主手 · %s\n拖回背包以卸下，拖出面板以吐出。%s" % [mh.get_def().display_name, _throw_hint(mh.get_def())]
		var info := _build_main_hand_info(mh)
		_InventoryGridWidget.populate_item_slot_contents(_main_hand_inner, info, MAIN_HAND_SLOT_SIZE)

	_main_hand_slot.accessibility_name = _main_hand_slot.tooltip_text
	_style_main_hand_slot(_mh_hovered, bool(_selected_info.get("is_main_hand", false)))

func _on_main_hand_mouse_entered() -> void:
	_mh_hovered = true
	_style_main_hand_slot(true, bool(_selected_info.get("is_main_hand", false)))

func _on_main_hand_mouse_exited() -> void:
	_mh_hovered = false
	_style_main_hand_slot(false, bool(_selected_info.get("is_main_hand", false)))

func _on_main_hand_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			var mh: ItemInstance = inventory.get_main_hand_item() if inventory != null else null
			if mh == null:
				return
			_mh_press_active = true
			_mh_dragging = false
			_mh_press_start_pos = get_viewport().get_mouse_position()
			_mh_press_info = _build_main_hand_info(mh)
			_main_hand_slot.accept_event()

func _input(event: InputEvent) -> void:
	if not _mh_press_active or not is_visible_in_tree():
		return

	if event is InputEventMouseMotion:
		var cur_pos := get_viewport().get_mouse_position()
		if not _mh_dragging and cur_pos.distance_to(_mh_press_start_pos) > DRAG_THRESHOLD_PX:
			_start_mh_drag(cur_pos)
		elif _mh_dragging:
			_update_mh_drag_ghost(cur_pos)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
			var release_pos := get_viewport().get_mouse_position()
			var was_dragging := _mh_dragging
			var info := _mh_press_info.duplicate()
			_cancel_mh_drag()

			if was_dragging:
				var is_outside := _panel_frame != null and not _panel_frame.get_global_rect().has_point(release_pos)
				if is_outside:
					var warp_locked := warp_controller != null and warp_controller.is_warping
					if not warp_locked:
						main_hand_drop_requested.emit()
				elif (_grid_widget != null and _grid_widget.get_global_rect().grow(8.0).has_point(release_pos)) or (_grid_panel != null and _grid_panel.get_global_rect().grow(8.0).has_point(release_pos)):
					if inventory != null and not _try_pour(info.get("inst"), _grid_widget.item_at(release_pos)):
						inventory.unequip_main_hand()
			else:
				if not info.is_empty():
					_selected_info = info
					_grid_widget.mark_selected({})
					_update_detail_panel(_selected_info)
					_rebuild_action_buttons(_selected_info)
					_style_main_hand_slot(_mh_hovered, true)

func _start_mh_drag(cur_pos: Vector2) -> void:
	_mh_dragging = true
	_mh_drag_ghost = PanelContainer.new()
	_mh_drag_ghost.top_level = true
	_mh_drag_ghost.z_index = 120
	_mh_drag_ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mh_drag_ghost.custom_minimum_size = Vector2(MAIN_HAND_SLOT_SIZE, MAIN_HAND_SLOT_SIZE)
	_UIPanelStyle.apply_chamfer_panel(_mh_drag_ghost, 3, 2, Color(0.16, 0.17, 0.19, 0.92), Color(1.0, 1.0, 1.0, 0.98), 0.0, 0.0)

	var inner := Control.new()
	inner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mh_drag_ghost.add_child(inner)

	var item_id := String(_mh_press_info.get("item_id", ""))
	if not item_id.is_empty():
		_InventoryGridWidget.add_centered_icon(inner, _Icons.get_icon(item_id), 64, -3)

	_mh_drag_ghost_hint = _InventoryGridWidget.add_drag_symbol(inner)

	add_child(_mh_drag_ghost)
	_update_mh_drag_ghost(cur_pos)

func _update_mh_drag_ghost(cur_pos: Vector2) -> void:
	if _mh_drag_ghost == null or not is_instance_valid(_mh_drag_ghost):
		return
	_mh_drag_ghost.global_position = cur_pos - Vector2(float(MAIN_HAND_SLOT_SIZE) * 0.5, float(MAIN_HAND_SLOT_SIZE) * 0.5)
	var is_outside := _panel_frame != null and not _panel_frame.get_global_rect().has_point(cur_pos)
	var over_grid := (_grid_widget != null and _grid_widget.get_global_rect().grow(8.0).has_point(cur_pos)) or (_grid_panel != null and _grid_panel.get_global_rect().grow(8.0).has_point(cur_pos))
	var warp_locked := warp_controller != null and warp_controller.is_warping
	if is_outside:
		if warp_locked:
			_UIPanelStyle.apply_chamfer_panel(_mh_drag_ghost, 3, 2, Color(0.28, 0.14, 0.14, 0.90), Color(0.95, 0.45, 0.45, 0.95), 0.0, 0.0)
			_mh_drag_ghost_hint.texture = _Icons.get_symbol("close")
		else:
			_UIPanelStyle.apply_chamfer_panel(_mh_drag_ghost, 3, 2, Color(0.26, 0.18, 0.10, 0.92), Color(1.0, 0.78, 0.36, 1.0), 0.0, 0.0)
			_mh_drag_ghost_hint.texture = _Icons.get_symbol("drop")
	elif over_grid:
		_UIPanelStyle.apply_chamfer_panel(_mh_drag_ghost, 3, 2, Color(0.14, 0.22, 0.24, 0.94), Color(0.55, 0.96, 0.84, 1.0), 0.0, 0.0)
		_mh_drag_ghost_hint.texture = _Icons.get_symbol("unequip")
	else:
		_UIPanelStyle.apply_chamfer_panel(_mh_drag_ghost, 3, 2, Color(0.16, 0.17, 0.19, 0.92), Color(1.0, 1.0, 1.0, 0.98), 0.0, 0.0)
		_mh_drag_ghost_hint.texture = _Icons.get_symbol("hand")

func cancel_active_drag() -> void:
	_cancel_mh_drag()
	if _grid_widget != null:
		_grid_widget.cancel_drag()

func _cancel_mh_drag() -> void:
	_mh_press_active = false
	_mh_dragging = false
	_mh_press_info = {}
	if _mh_drag_ghost != null and is_instance_valid(_mh_drag_ghost):
		_mh_drag_ghost.queue_free()
	_mh_drag_ghost = null
	_mh_drag_ghost_hint = null

func _on_grid_item_dropped_at(info: Dictionary, global_pos: Vector2) -> void:
	if inventory == null or _main_hand_slot == null:
		return
	var source: ItemInstance = info.get("inst")
	if _main_hand_slot.get_global_rect().grow(8.0).has_point(global_pos):
		if _try_pour(source, inventory.get_main_hand_item()):
			return
		var s_idx := inventory.stacks.find(source)
		if s_idx >= 0 and inventory.equip_to_main_hand_from_stack(s_idx):
			var mh := inventory.get_main_hand_item()
			if mh != null:
				_selected_info = _build_main_hand_info(mh)
				_grid_widget.mark_selected({})
				_update_detail_panel(_selected_info)
				_rebuild_action_buttons(_selected_info)
				_style_main_hand_slot(_mh_hovered, true)
		return
	_try_pour(source, _grid_widget.item_at(global_pos))

func _on_grid_item_clicked(info: Dictionary) -> void:
	_selected_info = info.duplicate()
	_grid_widget.mark_selected(_selected_info)
	_update_detail_panel(_selected_info)
	_rebuild_action_buttons(_selected_info)
	_style_main_hand_slot(_mh_hovered, false)

func _on_grid_item_dragged_outside(stack_index: int, count: int) -> void:
	if stack_index >= 0 and count > 0:
		drop_requested.emit(stack_index, count)

func _update_detail_panel(info: Dictionary) -> void:
	if _preview_name_lbl == null:
		return
	var item_id := String(info.get("item_id", ""))
	if item_id.is_empty():
		_preview_icon.texture = null
		_preview_frame.tooltip_text = ""
		_preview_type_icon.visible = false
		_preview_name_lbl.text = ""
		_preview_dur_bar.visible = false
		_preview_desc_lbl.text = ""
		return

	_preview_icon.texture = _Icons.get_icon(item_id)
	var def := ItemDatabase.get_item(item_id)
	var inst: ItemInstance = info.get("inst", null)
	var dur: float = clampf(float(info.get("durability", inst.durability if inst != null else 100.0)), 0.0, 100.0)
	var cnt: int = int(info.get("count", inst.count if inst != null else 1))
	var is_unit: bool = bool(info.get("is_expanded_unit", false))

	_preview_name_lbl.text = def.display_name if def != null else item_id
	var category := def.category if def != null else ""
	_preview_type_icon.tooltip_text = CATEGORIES.get(category, "")
	_preview_type_icon.accessibility_name = _preview_type_icon.tooltip_text
	_preview_type_icon.texture = _Icons.get_symbol("mystery" if category == "knowledge" else category)
	_preview_type_icon.visible = _preview_type_icon.texture != null

	var dur_label := def.get_durability_label() if def != null else "耐久"
	var dur_prefix := "单件%s" % dur_label if is_unit else ("%s" % dur_label if cnt <= 1 else "平均%s" % dur_label)
	var prop_lines: Array[String] = []
	if bool(info.get("is_main_hand", false)):
		prop_lines.append("手持中")
	prop_lines.append("%s　%d%%" % [dur_prefix, int(round(dur))])

	if def != null:
		var contents_mass := 0.0
		var total_mass := def.mass_kg * cnt
		# Plain grouped stacks have a representative instance. Stateful stacks are never grouped.
		if inst != null and inst.has_instance_data() and inst.count == cnt and not is_unit:
			total_mass = inst.get_total_mass()
			contents_mass = inst.get_contents_mass()
		prop_lines.append_array(ItemInstance.get_inspection_weights(def, cnt, total_mass, contents_mass))
		if inst != null and (def.is_container or def.is_chargeable_weapon()):
			prop_lines.append(inst.get_inspection_contents())
		if inst != null and def.is_container and not def.is_chargeable_weapon():
			var dose := inst.get_contents_total_units() if info.get("is_main_hand", false) else ItemInstance.BACKPACK_DRINK_UNITS
			var effects := inst.get_inspection_drink(dose)
			if not effects.is_empty():
				prop_lines.append(effects)
		prop_lines.append_array(def.get_inspection_properties())
	_preview_frame.tooltip_text = "\n".join(prop_lines)
	_preview_frame.accessibility_name = "%s\n%s" % [_preview_name_lbl.text, _preview_frame.tooltip_text]
	_preview_dur_bar.tooltip_text = "%s　%d%%" % [dur_prefix, roundi(dur)]
	_preview_dur_bar.accessibility_name = _preview_dur_bar.tooltip_text

	_preview_dur_bar.visible = true
	_preview_dur_bar.value = dur
	var fill_sb := StyleBoxFlat.new()
	if dur >= 65.0:
		fill_sb.bg_color = Color(0.32, 0.86, 0.56)
	elif dur >= 30.0:
		fill_sb.bg_color = Color(0.95, 0.72, 0.25)
	else:
		fill_sb.bg_color = Color(0.95, 0.34, 0.30)
	_preview_dur_bar.add_theme_stylebox_override("fill", fill_sb)

	if def != null and not def.description.is_empty():
		prop_lines.append("")
		prop_lines.append(def.description)
	_preview_desc_lbl.text = "\n".join(prop_lines)

func _rebuild_action_buttons(info: Dictionary) -> void:
	if _actions_box == null:
		return
	# Keep the same native tooltip, focus and popup while unrelated inventory state changes.
	var state: Array = []
	if inventory != null and not info.is_empty():
		var index: int = info.get("stack_index", -1)
		var held: bool = info.get("is_main_hand", false)
		var subject := inventory.get_main_hand_item() if held else (inventory.stacks[index] if index >= 0 and index < inventory.stacks.size() else null)
		state = [subject, index, held, warp_controller != null and warp_controller.is_warping]
		if subject != null and subject.get_container_capacity() > 0.0:
			state.append(subject.contents.is_empty())
			if not held:
				state.append(ItemInstance.get_drink_blocker(subject.contents))
			if not subject.contents.is_empty():
				for target in inventory.get_pour_targets(subject):
					state.append([target, target == inventory.main_hand_item, target.get_contents_total_units(), target.get_channel_capacity()])
	if state == _action_state:
		return
	_action_state = state
	for c in _actions_box.get_children():
		_actions_box.remove_child(c)
		c.queue_free()

	if inventory == null or info.is_empty():
		return

	var warp_locked := warp_controller != null and warp_controller.is_warping

	if bool(info.get("is_main_hand", false)):
		var mh := inventory.get_main_hand_item()
		if mh == null:
			return
		var unequip_btn := _make_action_btn("unequip", "卸下主手")
		unequip_btn.pressed.connect(func():
			if inventory != null:
				inventory.unequip_main_hand()
		)
		_actions_box.add_child(unequip_btn)

		var drop_mh_btn := _make_action_btn("drop", "吐出到地面" + ("（跃迁中锁定）" if warp_locked else ""))
		drop_mh_btn.disabled = warp_locked
		drop_mh_btn.pressed.connect(func(): main_hand_drop_requested.emit())
		_actions_box.add_child(drop_mh_btn)
		if mh.get_container_capacity() > 0.0 and not mh.contents.is_empty():
			_add_pour_action(mh)
		return

	var idx: int = int(info.get("stack_index", -1))
	if idx < 0 or idx >= inventory.stacks.size():
		return
	var inst := inventory.stacks[idx]
	if inst == null:
		return
	var def := inst.get_def()
	if def == null:
		return

	var equip_btn := _make_action_btn("equip", "装备主手 · " + _throw_hint(def))
	equip_btn.pressed.connect(func():
		if inventory != null and inventory.equip_to_main_hand_from_stack(idx):
			var mh := inventory.get_main_hand_item()
			if mh != null:
				_selected_info = _build_main_hand_info(mh)
				_grid_widget.mark_selected({})
				_update_detail_panel(_selected_info)
				_rebuild_action_buttons(_selected_info)
				_style_main_hand_slot(_mh_hovered, true)
	)
	_actions_box.add_child(equip_btn)

	if def.is_mortar_tool:
		var mortar_btn := _make_action_btn("mortar", "捣药")
		mortar_btn.pressed.connect(func(): mortar_requested.emit(idx))
		_UIPanelStyle.accent_button(mortar_btn)
		_actions_box.add_child(mortar_btn)

	if def.is_container and not def.is_chargeable_weapon():
		if not inst.contents.is_empty():
			var blocker := ItemInstance.get_drink_blocker(inst.contents)
			var drink_btn := _make_action_btn("use", "饮用" if blocker.is_empty() else blocker)
			drink_btn.disabled = not blocker.is_empty()
			drink_btn.pressed.connect(func(): use_requested.emit(idx))
			_UIPanelStyle.accent_button(drink_btn)
			_actions_box.add_child(drink_btn)

			_add_pour_action(inst)

			var emp_btn := _make_action_btn("empty", "倒空")
			emp_btn.pressed.connect(func(): empty_container_requested.emit(idx))
			_actions_box.add_child(emp_btn)
	elif def.placed_scene != null or def.is_consumable or def.category == "knowledge":
		var use_btn := _make_action_btn("use", "阅读卷轴" if def.category == "knowledge" else ("选择地面放置" if def.placed_scene != null else "食用/使用"))
		use_btn.pressed.connect(func(): use_requested.emit(idx))
		_UIPanelStyle.accent_button(use_btn)
		_actions_box.add_child(use_btn)

	var drop1_btn := _make_action_btn("drop", "吐出 1 个" + ("（跃迁中锁定）" if warp_locked else ""))
	drop1_btn.disabled = warp_locked
	drop1_btn.pressed.connect(func(): drop_requested.emit(idx, 1))
	_actions_box.add_child(drop1_btn)

func _add_pour_action(inst: ItemInstance) -> void:
	var targets := inventory.get_pour_targets(inst)
	if not targets.is_empty():
		var pour := MenuButton.new()
		var hint := "分装液体或为武器充能"
		_make_action_btn("pour", hint + " · 选择目标和份数，按原比例转移。", pour)
		pour.flat = false
		var popup := pour.get_popup()
		for i in targets.size():
			var target := targets[i]
			var amounts := "%s / %s" % [ItemInstance.format_units(target.get_contents_total_units()),
				ItemInstance.format_units(target.get_channel_capacity())]
			var label := target.get_def().display_name + ("（主手）" if target == inventory.main_hand_item else "")
			popup.add_icon_item(_Icons.get_icon(target.item_id), "%s · %s" % [label, amounts], i)
			popup.set_item_tooltip(i, target.get_contents_summary(true))
			popup.set_item_disabled(i, target.get_contents_total_units() >= target.get_channel_capacity())
		popup.id_pressed.connect(func(id: int): _try_pour(inst, targets[id]))
		_actions_box.add_child(pour)

func _try_pour(source: ItemInstance, target: ItemInstance) -> bool:
	if source == null or target == null or source.contents.is_empty() or not inventory.get_pour_targets(source).has(target):
		return false
	var limit := minf(source.get_contents_total_units(), target.get_channel_capacity() - target.get_contents_total_units())
	_pour_dialog.choose(source, target, limit, func(units: float): inventory.transfer_contents(source, target, units))
	return true

func _throw_hint(def: ItemDefinition) -> String:
	if def.is_wand():
		return "从容器充能后，按 T 向光标发射。"
	return "按住 T 瞄准，松开投掷，命中时碎裂。" if def.shatter_radius > 0.0 else "按 R 向光标投掷。"

func _make_action_btn(symbol: String, hint: String, btn: Button = null) -> Button:
	if btn == null:
		btn = Button.new()
	Workshop.action_button(btn, symbol, hint)
	btn.custom_minimum_size = Vector2(40, 40)
	return btn

func _refresh_capacity() -> void:
	var carry_w := inventory.get_total_mass()
	var wmax := inventory.get_max_carry_mass()
	_capacity_meter.tooltip_text = "体内容量 · 负重 %.2f / %.2f kg" % [carry_w, wmax]
	_capacity_meter.accessibility_name = _capacity_meter.tooltip_text
	_carry_bar.max_value = maxf(wmax, 0.001)
	_carry_bar.value = carry_w
	_slime_status.tooltip_text = "质量 %.1f kg\n机动 %.2f×" % [
		slime_stats.mass, slime_stats.get_total_move_mult(carry_w)]
	_slime_status.accessibility_name = _slime_status.tooltip_text

func refresh(rebuild_grid := true) -> void:
	if not visible or inventory == null or slime_stats == null or _capacity_meter == null:
		return

	if _mh_press_active and _mh_press_info.get("inst") != inventory.get_main_hand_item():
		_cancel_mh_drag()

	_refresh_capacity()
	if rebuild_grid:
		_grid_widget.refresh()
	var mh := inventory.get_main_hand_item()
	if mh != null and (bool(_selected_info.get("is_main_hand", false)) or
			(inventory.stacks.is_empty() and _grid_widget.category_filter == "all")):
		_selected_info = _build_main_hand_info(mh)
	else:
		_selected_info = _grid_widget.selected_info(_selected_info)
	_grid_widget.mark_selected({} if _selected_info.get("is_main_hand", false) else _selected_info)
	_refresh_main_hand_slot()

	_update_detail_panel(_selected_info)
	_rebuild_action_buttons(_selected_info)
