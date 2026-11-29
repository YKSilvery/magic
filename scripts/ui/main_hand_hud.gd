class_name MainHandHUD
extends Control

signal action_requested(held: ItemInstance, mortar: bool)

const Style = preload("res://scripts/ui/ui_panel_style.gd")
const Grid = preload("res://scripts/ui/inventory_grid_widget.gd")
const Icons = preload("res://scripts/ui/pixel_icons.gd")

const SLOT_SIZE := 68
const SLOT_BOTTOM_MARGIN := 16
const SLOT_BACKGROUND := Color("#24282bb0")
const SELECTED_EDGE := Color("#fff8e4")
const IDLE_EDGE := Color("#9c9e97")

var inventory: Inventory
var _selected := true
var _slot_panel: PanelContainer
var _slot_inner: Control
var _icon: TextureRect
var _count: Label
var _menu := VBoxContainer.new()
var _use := Button.new()
var _mortar := Button.new()
var _shown_item: ItemInstance

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	Style.apply_pixel_theme_overrides(self)

	_slot_panel = PanelContainer.new()
	_slot_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_slot_panel)
	_slot_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_slot_panel.offset_left = -SLOT_SIZE * 0.5
	_slot_panel.offset_right = SLOT_SIZE * 0.5
	_slot_panel.offset_top = -SLOT_BOTTOM_MARGIN - SLOT_SIZE
	_slot_panel.offset_bottom = -SLOT_BOTTOM_MARGIN
	set_slot_selected(_selected)

	_slot_inner = Control.new()
	_slot_inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_slot_panel.add_child(_slot_inner)
	_slot_inner.draw.connect(_draw_indicators)
	_icon = Grid.add_centered_icon(_slot_inner, null, 48)
	_count = Label.new()
	_count.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_count.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_count.add_theme_font_size_override("font_size", 16)
	_count.add_theme_color_override("font_color", Color.WHITE)
	_count.add_theme_color_override("font_outline_color", Color("#27312c"))
	_count.add_theme_constant_override("outline_size", 2)
	_slot_inner.add_child(_count)
	_count.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_count.offset_right = -5
	_count.offset_bottom = -3
	_slot_panel.gui_input.connect(_slot_input)
	add_child(_menu)
	_menu.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_menu.offset_left = -52
	_menu.offset_right = 52
	_menu.offset_bottom = -SLOT_BOTTOM_MARGIN - SLOT_SIZE - 6
	_menu.grow_vertical = Control.GROW_DIRECTION_BEGIN
	for button: Button in [_use, _mortar]:
		_menu.add_child(button)
		Style.symbol_button(button)
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		button.pressed.connect(_choose_action.bind(button == _mortar))
	_mortar.text = "捣药"
	_menu.hide()
	visibility_changed.connect(func(): _menu.hide())
	refresh()

func _slot_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		_slot_panel.accept_event()
		if _shown_item != null and (_use.visible or _mortar.visible):
			_menu.visible = not _menu.visible
			if _menu.visible:
				_menu.offset_top = _menu.offset_bottom - _menu.get_combined_minimum_size().y

func _choose_action(mortar: bool) -> void:
	_menu.hide()
	action_requested.emit(_shown_item, mortar)

func _input(event: InputEvent) -> void:
	if not _menu.is_visible_in_tree():
		return
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_menu.hide()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and not _menu.get_global_rect().has_point(event.position) and not _slot_panel.get_global_rect().has_point(event.position):
		_menu.hide()

func set_slot_selected(selected: bool) -> void:
	_selected = selected
	if _slot_panel != null:
		var edge := SELECTED_EDGE if selected else IDLE_EDGE
		Style.apply_chamfer_panel(_slot_panel, 4, 2, SLOT_BACKGROUND, edge, 0, 0)

func setup(p_inventory: Inventory) -> void:
	if inventory != null and inventory.inventory_changed.is_connected(refresh):
		inventory.inventory_changed.disconnect(refresh)
	inventory = p_inventory
	if inventory != null:
		inventory.inventory_changed.connect(refresh)
	refresh()

func refresh() -> void:
	if _icon == null:
		return
	var held := inventory.get_main_hand_item() if inventory != null else null
	if held != _shown_item:
		_menu.hide()
		_shown_item = held
	_icon.texture = Icons.get_icon(held.item_id) if held != null else Icons.get_symbol("hand")
	var def := held.get_def() if held != null else null
	_use.visible = def != null and (def.placed_scene != null or def.is_consumable or def.category == "knowledge")
	var blocker := ""
	if def != null and def.is_container:
		_use.visible = not held.contents.is_empty()
		blocker = ItemInstance.get_drink_blocker(held.contents)
	_use.disabled = not blocker.is_empty()
	_use.tooltip_text = blocker
	_mortar.visible = def != null and def.is_mortar_tool
	_use.text = "饮用全部" if def != null and def.is_container else ("阅读" if def != null and def.category == "knowledge" else ("放置" if def != null and def.placed_scene != null else "使用"))
	var actionable := _use.visible or _mortar.visible
	_slot_panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if actionable else Control.CURSOR_ARROW
	if not actionable:
		_menu.hide()
	_count.visible = def != null and (held.count > 1 or (def.is_consumable and def.max_stack > 1))
	_count.text = "×%d" % held.count if _count.visible else ""
	_slot_panel.tooltip_text = held.get_inspection_contents() + ("\n按 T 向光标发射" if def.is_wand() else "") if def != null and def.is_chargeable_weapon() else ""
	_slot_inner.queue_redraw()

func _draw_indicators() -> void:
	var held := inventory.get_main_hand_item() if inventory != null else null
	if held == null:
		return
	var def := held.get_def()
	if def == null:
		return
	if (def.is_container or def.is_chargeable_weapon()) and not held.contents.is_empty():
		var capacity := held.get_channel_capacity()
		if capacity > 0.0:
			var height := clampi(roundi(20 * held.get_contents_total_units() / capacity), 1, 20)
			_slot_inner.draw_rect(Rect2(6, 24, 3, 20), Color("#555c58"))
			_slot_inner.draw_rect(Rect2(6, 44 - height, 3, height), Color("#92d6d8"))
	if def.max_stack == 1 and (def.category in ["tool", "weapon"] or def.is_container):
		var track := Rect2(13, SLOT_SIZE - 10, SLOT_SIZE - 26, 4)
		_slot_inner.draw_rect(track, Color("#737670"))
		track.size.x = clampi(roundi(track.size.x * held.durability / 100.0), 0, int(track.size.x))
		if track.size.x > 0:
			_slot_inner.draw_rect(track, SELECTED_EDGE)
