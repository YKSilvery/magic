class_name MainHandHUD
extends Control

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")
const _InventoryGridWidget = preload("res://scripts/ui/inventory_grid_widget.gd")

const SLOT_SIZE: int = 82

var inventory: Inventory = null

var _slot_panel: PanelContainer = null
var _slot_inner: Control = null
var _caption_lbl: Label = null

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_ui()
	refresh()

func setup(p_inventory: Inventory) -> void:
	if inventory != null:
		if inventory.main_hand_changed.is_connected(_on_main_hand_changed):
			inventory.main_hand_changed.disconnect(_on_main_hand_changed)
		if inventory.inventory_changed.is_connected(refresh):
			inventory.inventory_changed.disconnect(refresh)

	inventory = p_inventory

	if inventory != null:
		if not inventory.main_hand_changed.is_connected(_on_main_hand_changed):
			inventory.main_hand_changed.connect(_on_main_hand_changed)
		if not inventory.inventory_changed.is_connected(refresh):
			inventory.inventory_changed.connect(refresh)

	refresh()

func _on_main_hand_changed(_item: ItemInstance) -> void:
	refresh()

func _build_ui() -> void:
	if _slot_panel != null:
		return
	_UIPanelStyle.apply_pixel_theme_overrides(self)

	_slot_panel = PanelContainer.new()
	_slot_panel.anchor_left = 0.5
	_slot_panel.anchor_right = 0.5
	_slot_panel.anchor_top = 1.0
	_slot_panel.anchor_bottom = 1.0
	_slot_panel.offset_left = -41
	_slot_panel.offset_right = 41
	_slot_panel.offset_top = -102
	_slot_panel.offset_bottom = -20
	_slot_panel.custom_minimum_size = Vector2(SLOT_SIZE, SLOT_SIZE)
	_slot_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_UIPanelStyle.apply_chamfer_panel(
		_slot_panel,
		4,
		3,
		Color(0.08, 0.10, 0.14, 0.54),
		Color(1.0, 1.0, 1.0, 0.96),
		0.0,
		0.0
	)
	add_child(_slot_panel)

	_slot_inner = Control.new()
	_slot_inner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_slot_inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_slot_panel.add_child(_slot_inner)

	_caption_lbl = Label.new()
	_caption_lbl.text = "主手"
	_caption_lbl.anchor_left = 0.5
	_caption_lbl.anchor_right = 0.5
	_caption_lbl.anchor_top = 1.0
	_caption_lbl.anchor_bottom = 1.0
	_caption_lbl.offset_left = -41
	_caption_lbl.offset_right = 41
	_caption_lbl.offset_top = -19
	_caption_lbl.offset_bottom = -1
	_caption_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_caption_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_caption_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_caption_lbl.add_theme_font_size_override("font_size", 14)
	_caption_lbl.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0, 0.96))
	_caption_lbl.add_theme_color_override("font_outline_color", Color(0.04, 0.05, 0.08, 0.95))
	_caption_lbl.add_theme_constant_override("outline_size", 3)
	add_child(_caption_lbl)

func refresh() -> void:
	if _slot_inner == null:
		return
	for c in _slot_inner.get_children():
		_slot_inner.remove_child(c)
		c.queue_free()

	if inventory == null:
		return
	var mh: ItemInstance = inventory.get_main_hand_item()
	if mh == null:
		return
	var info := _InventoryGridWidget.build_item_info_for_instance(mh, -1)
	_InventoryGridWidget.populate_item_slot_contents(_slot_inner, info, SLOT_SIZE)
