class_name InventoryUI
extends Control

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")
const _InventoryGridWidget = preload("res://scripts/ui/inventory_grid_widget.gd")

signal drop_requested(stack_index: int, count: int)
signal main_hand_drop_requested()
signal use_requested(stack_index: int)
signal mortar_requested(stack_index: int)
signal empty_container_requested(stack_index: int)
signal open_crafting_requested()
signal closed()

const MAIN_HAND_SLOT_SIZE: int = 92
const DRAG_THRESHOLD_PX: float = 8.0

var slime_stats: SlimeStats
var inventory: Inventory
var warp_controller: WarpController

var _panel_frame: PanelContainer
var _summary_lbl: Label
var _grid_panel: PanelContainer
var _grid_widget: _InventoryGridWidget
var _main_hand_slot: PanelContainer
var _main_hand_inner: Control
var _preview_holder: Node3D
var _preview_name_lbl: Label
var _preview_props_lbl: Label
var _preview_dur_bar: ProgressBar
var _preview_desc_lbl: Label
var _actions_box: GridContainer
var _preview_item_id: String = ""

var _selected_info: Dictionary = {}
var _hovered_info: Dictionary = {}

var _mh_hovered: bool = false
var _mh_press_active: bool = false
var _mh_dragging: bool = false
var _mh_press_start_pos: Vector2 = Vector2.ZERO
var _mh_press_info: Dictionary = {}
var _mh_drag_ghost: PanelContainer = null
var _mh_drag_ghost_hint: Label = null

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_build_ui()

func _process(delta: float) -> void:
	if visible and _preview_holder != null:
		_preview_holder.rotation.y += delta * 1.15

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
		_grid_widget.setup(inventory, warp_controller)

func _on_mass_changed(_new_mass: float, _old_mass: float) -> void:
	refresh()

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
	_panel_frame.anchor_left = 0.14
	_panel_frame.anchor_right = 0.86
	_panel_frame.anchor_top = 0.14
	_panel_frame.anchor_bottom = 0.86
	_panel_frame.mouse_filter = Control.MOUSE_FILTER_STOP
	_UIPanelStyle.apply_chamfer_panel(_panel_frame, 5, 4, Color(0.08, 0.09, 0.11, 0.94), Color(1.0, 1.0, 1.0, 0.92), 0.0, 0.0)
	add_child(_panel_frame)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 12)
	_panel_frame.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	margin.add_child(vbox)

	# Top header
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	vbox.add_child(header)

	var title := Label.new()
	title.text = "身体背包 (I / Tab)"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 26)
	header.add_child(title)

	var craft_btn := Button.new()
	craft_btn.text = "制作 (C)"
	craft_btn.custom_minimum_size = Vector2(108, 38)
	craft_btn.add_theme_font_size_override("font_size", 18)
	craft_btn.pressed.connect(func():
		close_panel()
		open_crafting_requested.emit()
	)
	header.add_child(craft_btn)

	var close_btn := Button.new()
	close_btn.text = "关闭"
	close_btn.custom_minimum_size = Vector2(82, 38)
	close_btn.add_theme_font_size_override("font_size", 18)
	close_btn.pressed.connect(func():
		close_panel()
		closed.emit()
	)
	header.add_child(close_btn)

	_summary_lbl = Label.new()
	_summary_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	_summary_lbl.add_theme_font_size_override("font_size", 16)
	_summary_lbl.add_theme_color_override("font_color", Color(0.84, 0.90, 0.96))
	vbox.add_child(_summary_lbl)

	var sep := HSeparator.new()
	vbox.add_child(sep)

	# Main body: Left grid + Main Hand row, Right detail panel
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 12)
	vbox.add_child(body)

	var left_col := VBoxContainer.new()
	left_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left_col.add_theme_constant_override("separation", 10)
	body.add_child(left_col)

	_grid_panel = PanelContainer.new()
	_grid_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_UIPanelStyle.apply_chamfer_panel(_grid_panel, 3, 3, Color(0.07, 0.08, 0.10, 0.90), Color(1.0, 1.0, 1.0, 0.92), 10.0, 10.0)
	left_col.add_child(_grid_panel)

	_grid_widget = _InventoryGridWidget.new()
	_grid_widget.configure(0, 96, _panel_frame, true)
	_grid_widget.item_hovered.connect(_on_grid_item_hovered)
	_grid_widget.item_hover_ended.connect(_on_grid_item_hover_ended)
	_grid_widget.item_clicked.connect(_on_grid_item_clicked)
	_grid_widget.item_dragged_outside.connect(_on_grid_item_dragged_outside)
	_grid_widget.item_dropped_at.connect(_on_grid_item_dropped_at)
	_grid_panel.add_child(_grid_widget)
	if inventory != null:
		_grid_widget.setup(inventory, warp_controller)

	# Dedicated compact Main Hand row right below the grid
	var mh_bar := PanelContainer.new()
	mh_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_UIPanelStyle.apply_chamfer_panel(mh_bar, 3, 3, Color(0.08, 0.09, 0.12, 0.92), Color(1.0, 1.0, 1.0, 0.92), 12.0, 8.0)
	left_col.add_child(mh_bar)

	var mh_row := HBoxContainer.new()
	mh_row.add_theme_constant_override("separation", 12)
	mh_row.alignment = BoxContainer.ALIGNMENT_BEGIN
	mh_bar.add_child(mh_row)

	_main_hand_slot = PanelContainer.new()
	_main_hand_slot.custom_minimum_size = Vector2(MAIN_HAND_SLOT_SIZE, MAIN_HAND_SLOT_SIZE)
	_main_hand_slot.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_main_hand_slot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_main_hand_slot.mouse_filter = Control.MOUSE_FILTER_STOP
	_main_hand_slot.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_style_main_hand_slot(false, false)
	mh_row.add_child(_main_hand_slot)

	_main_hand_inner = Control.new()
	_main_hand_inner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_main_hand_inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_main_hand_slot.add_child(_main_hand_inner)

	_main_hand_slot.mouse_entered.connect(_on_main_hand_mouse_entered)
	_main_hand_slot.mouse_exited.connect(_on_main_hand_mouse_exited)
	_main_hand_slot.gui_input.connect(_on_main_hand_gui_input)

	var mh_text_col := VBoxContainer.new()
	mh_text_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mh_text_col.alignment = BoxContainer.ALIGNMENT_CENTER
	mh_text_col.add_theme_constant_override("separation", 4)
	mh_row.add_child(mh_text_col)

	var mh_title := Label.new()
	mh_title.text = "主手"
	mh_title.add_theme_font_size_override("font_size", 19)
	mh_title.add_theme_color_override("font_color", Color(0.55, 0.96, 0.84))
	mh_text_col.add_child(mh_title)

	var mh_hint := Label.new()
	mh_hint.text = "主手槽（拖入物品即可手持）"
	mh_hint.autowrap_mode = TextServer.AUTOWRAP_WORD
	mh_hint.add_theme_font_size_override("font_size", 14)
	mh_hint.add_theme_color_override("font_color", Color(0.76, 0.82, 0.90))
	mh_text_col.add_child(mh_hint)

	# Right fixed-width detail panel
	var right_panel := PanelContainer.new()
	right_panel.custom_minimum_size = Vector2(256, 0)
	right_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_UIPanelStyle.apply_chamfer_panel(right_panel, 4, 3, Color(0.09, 0.10, 0.12, 0.94), Color(1.0, 1.0, 1.0, 0.92), 12.0, 10.0)
	body.add_child(right_panel)

	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", 8)
	right_panel.add_child(rv)

	var pv_box := PanelContainer.new()
	pv_box.custom_minimum_size = Vector2(180, 180)
	pv_box.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_UIPanelStyle.apply_chamfer_panel(pv_box, 3, 3, Color(0.06, 0.07, 0.09, 0.96), Color(1.0, 1.0, 1.0, 0.92), 4.0, 4.0)
	rv.add_child(pv_box)

	var vp_c := SubViewportContainer.new()
	vp_c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vp_c.stretch = true
	vp_c.stretch_shrink = 4
	vp_c.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	vp_c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pix_sh := load("res://shaders/pixelate_3d_ui.gdshader") as Shader
	if pix_sh != null:
		var smat := ShaderMaterial.new()
		smat.shader = pix_sh
		smat.set_shader_parameter("color_steps", 12.0)
		smat.set_shader_parameter("enable_outline", true)
		vp_c.material = smat
	pv_box.add_child(vp_c)

	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.gui_disable_input = true
	vp_c.add_child(vp)

	var root3d := Node3D.new()
	vp.add_child(root3d)

	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.68, 0.74, 0.82)
	env.ambient_light_energy = 0.95
	we.environment = env
	root3d.add_child(we)

	var dl := DirectionalLight3D.new()
	dl.rotation_degrees = Vector3(-35.0, 25.0, 0.0)
	dl.light_energy = 1.15
	dl.shadow_enabled = true
	root3d.add_child(dl)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 1.25
	cam.position = Vector3(0.0, 0.24, 4.0)
	cam.rotation = Vector3.ZERO
	root3d.add_child(cam)

	_preview_holder = Node3D.new()
	root3d.add_child(_preview_holder)

	_preview_name_lbl = Label.new()
	_preview_name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_preview_name_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	_preview_name_lbl.add_theme_font_size_override("font_size", 21)
	_preview_name_lbl.add_theme_color_override("font_color", Color(0.55, 0.96, 0.84))
	rv.add_child(_preview_name_lbl)

	_preview_props_lbl = Label.new()
	_preview_props_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	_preview_props_lbl.add_theme_font_size_override("font_size", 15)
	_preview_props_lbl.add_theme_color_override("font_color", Color(0.92, 0.95, 1.0))
	rv.add_child(_preview_props_lbl)

	_preview_dur_bar = ProgressBar.new()
	_preview_dur_bar.min_value = 0.0
	_preview_dur_bar.max_value = 100.0
	_preview_dur_bar.value = 100.0
	_preview_dur_bar.show_percentage = false
	_preview_dur_bar.custom_minimum_size = Vector2(0, 12)
	_preview_dur_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var dur_bg := StyleBoxFlat.new()
	dur_bg.bg_color = Color(0.05, 0.06, 0.10, 0.95)
	_preview_dur_bar.add_theme_stylebox_override("background", dur_bg)
	rv.add_child(_preview_dur_bar)

	_preview_desc_lbl = Label.new()
	_preview_desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	_preview_desc_lbl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_preview_desc_lbl.add_theme_font_size_override("font_size", 15)
	_preview_desc_lbl.add_theme_color_override("font_color", Color(0.76, 0.82, 0.90))
	rv.add_child(_preview_desc_lbl)

	var act_sep := HSeparator.new()
	rv.add_child(act_sep)

	_actions_box = GridContainer.new()
	_actions_box.columns = 2
	_actions_box.add_theme_constant_override("h_separation", 6)
	_actions_box.add_theme_constant_override("v_separation", 6)
	_actions_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rv.add_child(_actions_box)

	# Bottom subtle hint
	var hint_lbl := Label.new()
	hint_lbl.text = "悬停堆叠展开单件耐久 · 拖入主手槽手持 · 拖出面板外吐出到地面"
	hint_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint_lbl.add_theme_font_size_override("font_size", 14)
	hint_lbl.add_theme_color_override("font_color", Color(0.62, 0.70, 0.80))
	vbox.add_child(hint_lbl)

func _build_main_hand_info(inst: ItemInstance) -> Dictionary:
	var info := _InventoryGridWidget.build_item_info_for_instance(inst, -1)
	if not info.is_empty():
		info["is_main_hand"] = true
	return info

func _style_main_hand_slot(hovered: bool, selected: bool) -> void:
	if _main_hand_slot == null:
		return
	var bg := Color(0.10, 0.11, 0.13, 0.94)
	var border := Color(1.0, 1.0, 1.0, 0.92)
	if selected:
		bg = Color(0.20, 0.21, 0.24, 0.98)
		border = Color(1.0, 1.0, 1.0, 1.0)
	if hovered:
		bg = Color(0.28, 0.29, 0.32, 0.98)
		border = Color(1.0, 1.0, 1.0, 1.0)
	_UIPanelStyle.apply_chamfer_panel(_main_hand_slot, 3, 2, bg, border, 0.0, 0.0)

func _refresh_main_hand_slot() -> void:
	if _main_hand_inner == null:
		return
	for c in _main_hand_inner.get_children():
		_main_hand_inner.remove_child(c)
		c.queue_free()

	var mh: ItemInstance = inventory.get_main_hand_item() if inventory != null else null
	if mh == null:
		var empty_lbl := Label.new()
		empty_lbl.text = "空"
		empty_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		empty_lbl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		empty_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		empty_lbl.add_theme_font_size_override("font_size", 18)
		empty_lbl.add_theme_color_override("font_color", Color(0.55, 0.62, 0.72, 0.85))
		_main_hand_inner.add_child(empty_lbl)
	else:
		var info := _build_main_hand_info(mh)
		_InventoryGridWidget.populate_item_slot_contents(_main_hand_inner, info, MAIN_HAND_SLOT_SIZE)

	_style_main_hand_slot(_mh_hovered, bool(_selected_info.get("is_main_hand", false)))

func _on_main_hand_mouse_entered() -> void:
	_mh_hovered = true
	_style_main_hand_slot(true, bool(_selected_info.get("is_main_hand", false)))
	var mh: ItemInstance = inventory.get_main_hand_item() if inventory != null else null
	if mh != null:
		_hovered_info = _build_main_hand_info(mh)
		_update_detail_panel(_hovered_info)

func _on_main_hand_mouse_exited() -> void:
	_mh_hovered = false
	_style_main_hand_slot(false, bool(_selected_info.get("is_main_hand", false)))
	if not _mh_dragging:
		_hovered_info = {}
		_update_detail_panel(_selected_info)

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
					if inventory != null:
						inventory.unequip_main_hand()
			else:
				if not info.is_empty():
					_selected_info = info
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
		var icon_vp := _InventoryGridWidget._build_static_3d_icon(item_id)
		icon_vp.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		icon_vp.offset_left = 4
		icon_vp.offset_top = 4
		icon_vp.offset_right = -4
		icon_vp.offset_bottom = -14
		inner.add_child(icon_vp)

	_mh_drag_ghost_hint = Label.new()
	_mh_drag_ghost_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_mh_drag_ghost_hint.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_mh_drag_ghost_hint.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_mh_drag_ghost_hint.offset_bottom = -2
	_mh_drag_ghost_hint.add_theme_font_size_override("font_size", 13)
	_mh_drag_ghost_hint.add_theme_color_override("font_outline_color", Color(0.04, 0.05, 0.08, 0.95))
	_mh_drag_ghost_hint.add_theme_constant_override("outline_size", 3)
	_mh_drag_ghost_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(_mh_drag_ghost_hint)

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
			_mh_drag_ghost_hint.text = "跃迁锁定"
			_mh_drag_ghost_hint.add_theme_color_override("font_color", Color(1.0, 0.55, 0.55))
		else:
			_UIPanelStyle.apply_chamfer_panel(_mh_drag_ghost, 3, 2, Color(0.26, 0.18, 0.10, 0.92), Color(1.0, 0.78, 0.36, 1.0), 0.0, 0.0)
			_mh_drag_ghost_hint.text = "松手吐出"
			_mh_drag_ghost_hint.add_theme_color_override("font_color", Color(1.0, 0.88, 0.45))
	elif over_grid:
		_UIPanelStyle.apply_chamfer_panel(_mh_drag_ghost, 3, 2, Color(0.14, 0.22, 0.24, 0.94), Color(0.55, 0.96, 0.84, 1.0), 0.0, 0.0)
		_mh_drag_ghost_hint.text = "收回背包"
		_mh_drag_ghost_hint.add_theme_color_override("font_color", Color(0.75, 1.0, 0.92))
	else:
		_UIPanelStyle.apply_chamfer_panel(_mh_drag_ghost, 3, 2, Color(0.16, 0.17, 0.19, 0.92), Color(1.0, 1.0, 1.0, 0.98), 0.0, 0.0)
		_mh_drag_ghost_hint.text = "主手"
		_mh_drag_ghost_hint.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0))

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
	if _main_hand_slot.get_global_rect().grow(8.0).has_point(global_pos):
		var s_idx: int = int(info.get("stack_index", -1))
		if s_idx >= 0 and inventory.equip_to_main_hand_from_stack(s_idx):
			var mh := inventory.get_main_hand_item()
			if mh != null:
				_selected_info = _build_main_hand_info(mh)
				_update_detail_panel(_selected_info)
				_rebuild_action_buttons(_selected_info)
				_style_main_hand_slot(_mh_hovered, true)

func _on_grid_item_hovered(info: Dictionary) -> void:
	_hovered_info = info.duplicate()
	_update_detail_panel(_hovered_info)

func _on_grid_item_hover_ended() -> void:
	_hovered_info = {}
	if not _selected_info.is_empty():
		_update_detail_panel(_selected_info)

func _on_grid_item_clicked(info: Dictionary) -> void:
	_selected_info = info.duplicate()
	_update_detail_panel(_selected_info)
	_rebuild_action_buttons(_selected_info)
	_style_main_hand_slot(_mh_hovered, false)

func _on_grid_item_dragged_outside(stack_index: int, count: int) -> void:
	if stack_index >= 0 and count > 0:
		drop_requested.emit(stack_index, count)

func _set_preview_mesh(item_id: String) -> void:
	if _preview_holder == null:
		return
	if item_id == _preview_item_id and _preview_holder.get_child_count() > 0:
		return
	_preview_item_id = item_id
	for c in _preview_holder.get_children():
		c.queue_free()
	if item_id.is_empty():
		return
	var vis := ItemMeshBuilder.build_item_visual(item_id, 1.85)
	_preview_holder.add_child(vis)

func _update_detail_panel(info: Dictionary) -> void:
	if _preview_name_lbl == null:
		return
	var item_id := String(info.get("item_id", ""))
	if item_id.is_empty():
		_set_preview_mesh("")
		_preview_name_lbl.text = "无物品"
		_preview_props_lbl.text = ""
		_preview_dur_bar.visible = false
		_preview_desc_lbl.text = "悬停左侧格位查看 3D 模型与单件耐久，点击选中进行操作。"
		return

	_set_preview_mesh(item_id)
	var def := ItemDatabase.get_item(item_id)
	var inst: ItemInstance = info.get("inst", null)
	var dur: float = clampf(float(info.get("durability", inst.durability if inst != null else 100.0)), 0.0, 100.0)
	var cnt: int = int(info.get("count", inst.count if inst != null else 1))
	var is_unit: bool = bool(info.get("is_expanded_unit", false))

	_preview_name_lbl.text = def.display_name if def != null else item_id

	var dur_label := def.get_durability_label() if def != null else "耐久"
	var dur_prefix := "单件%s" % dur_label if is_unit else ("%s" % dur_label if cnt <= 1 else "平均%s" % dur_label)
	var prop_lines: Array[String] = []
	if bool(info.get("is_main_hand", false)):
		prop_lines.append("槽位: 主手（手持中）")
	prop_lines.append("%s: %d%%" % [dur_prefix, int(round(dur))])

	if def != null:
		var unit_m := def.mass_kg
		if is_unit or cnt <= 1:
			var m_val := inst.get_total_mass() if (inst != null and not is_unit and inst.count == 1) else unit_m
			prop_lines.append("质量: %.2f kg" % m_val)
		else:
			prop_lines.append("数量: ×%d  |  总重: %.2f kg" % [cnt, unit_m * float(cnt)])
		if def.is_container and inst != null:
			prop_lines.append("盛装 (%.1f/%.1f): %s" % [
				inst.get_contents_total_units(),
				def.container_capacity,
				inst.get_contents_summary(),
			])
	_preview_props_lbl.text = "\n".join(prop_lines)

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

	_preview_desc_lbl.text = def.description if def != null else ""

func _rebuild_action_buttons(info: Dictionary) -> void:
	if _actions_box == null:
		return
	for c in _actions_box.get_children():
		c.queue_free()

	if inventory == null or info.is_empty():
		return

	var warp_locked := warp_controller != null and warp_controller.is_warping

	if bool(info.get("is_main_hand", false)):
		var mh := inventory.get_main_hand_item()
		if mh == null:
			return
		var unequip_btn := _make_action_btn("卸下主手")
		unequip_btn.pressed.connect(func():
			if inventory != null:
				inventory.unequip_main_hand()
		)
		_actions_box.add_child(unequip_btn)

		var drop_mh_btn := _make_action_btn("吐出到地面")
		drop_mh_btn.disabled = warp_locked
		drop_mh_btn.pressed.connect(func(): main_hand_drop_requested.emit())
		_actions_box.add_child(drop_mh_btn)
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

	var equip_btn := _make_action_btn("装备主手")
	equip_btn.pressed.connect(func():
		if inventory != null and inventory.equip_to_main_hand_from_stack(idx):
			var mh := inventory.get_main_hand_item()
			if mh != null:
				_selected_info = _build_main_hand_info(mh)
				_update_detail_panel(_selected_info)
				_rebuild_action_buttons(_selected_info)
				_style_main_hand_slot(_mh_hovered, true)
	)
	_actions_box.add_child(equip_btn)

	if def.is_mortar_tool:
		var mortar_btn := _make_action_btn("捣药")
		mortar_btn.pressed.connect(func(): mortar_requested.emit(idx))
		_actions_box.add_child(mortar_btn)

	if def.is_container:
		if not inst.contents.is_empty():
			var drink_btn := _make_action_btn("饮用")
			drink_btn.pressed.connect(func(): use_requested.emit(idx))
			_actions_box.add_child(drink_btn)

			var emp_btn := _make_action_btn("倒空")
			emp_btn.pressed.connect(func(): empty_container_requested.emit(idx))
			_actions_box.add_child(emp_btn)
	elif def.is_consumable:
		var use_btn := _make_action_btn("食用/使用")
		use_btn.pressed.connect(func(): use_requested.emit(idx))
		_actions_box.add_child(use_btn)

	var drop1_btn := _make_action_btn("吐出1个")
	drop1_btn.disabled = warp_locked
	drop1_btn.pressed.connect(func(): drop_requested.emit(idx, 1))
	_actions_box.add_child(drop1_btn)

func _make_action_btn(label_text: String) -> Button:
	var btn := Button.new()
	btn.text = label_text
	btn.custom_minimum_size = Vector2(0, 34)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.add_theme_font_size_override("font_size", 16)
	return btn

func refresh() -> void:
	if not visible or inventory == null or slime_stats == null or _summary_lbl == null:
		return

	_cancel_mh_drag()

	var carry_w := inventory.get_total_mass()
	var wmax := inventory.get_max_carry_mass()
	var mob := slime_stats.get_total_move_mult(carry_w)
	var wb_str := "工作台:有" if inventory.has_workbench() else "工作台:无"
	_summary_lbl.text = "质量 %.1f/%.0f kg  |  负重 %.2f/%.1f kg  |  机动 %.2f×  |  %s" % [
		slime_stats.mass, slime_stats.max_mass, carry_w, wmax, mob, wb_str
	]

	if _grid_widget != null:
		_grid_widget.refresh()

	var mh := inventory.get_main_hand_item()

	if bool(_selected_info.get("is_main_hand", false)):
		if mh != null:
			_selected_info = _build_main_hand_info(mh)
		elif not inventory.stacks.is_empty():
			var first := inventory.stacks[0]
			_selected_info = _InventoryGridWidget.build_item_info_for_instance(first, 0)
		else:
			_selected_info = {}
	elif inventory.stacks.is_empty():
		if mh != null:
			_selected_info = _build_main_hand_info(mh)
		else:
			_selected_info = {}
	else:
		# Keep existing selection valid if stack_index still matches, otherwise select first stack
		var sel_idx: int = int(_selected_info.get("stack_index", -1))
		var sel_id: String = String(_selected_info.get("item_id", ""))
		if sel_idx < 0 or sel_idx >= inventory.stacks.size() or inventory.stacks[sel_idx].item_id != sel_id:
			var first := inventory.stacks[0]
			_selected_info = _InventoryGridWidget.build_item_info_for_instance(first, 0)
		else:
			var cur := inventory.stacks[sel_idx]
			_selected_info["inst"] = cur
			_selected_info["durability"] = cur.durability
			_selected_info["count"] = cur.count

	_refresh_main_hand_slot()

	if _selected_info.is_empty():
		_hovered_info = {}
		_update_detail_panel({})
		_rebuild_action_buttons({})
		return

	_update_detail_panel(_hovered_info if not _hovered_info.is_empty() else _selected_info)
	_rebuild_action_buttons(_selected_info)
