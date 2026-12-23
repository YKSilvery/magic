class_name WandAssemblyUI
extends Control

const Icons = preload("res://scripts/ui/pixel_icons.gd")
const Workshop = preload("res://scripts/ui/workshop_ui.gd")
const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")
const _ModuleCatalog = preload("res://scripts/systems/wand_module_catalog.gd")

signal closed()
signal status_message(msg: String)
signal sfx_requested(sfx_name: String)

const PANEL_BASE_SIZE := Vector2(1100, 630)
const DRAG_THRESHOLD_PX := 6.0

const PX := 2.0
const COL_STATUS_MINT := Color("#4fbf98")
const COL_STATUS_AMBER := Color("#c27a2c")
const COL_STATUS_EMBER := Color("#c84b31")
const COL_PIPE_CASING := Color("#6a7682")
const COL_PIPE_CASING_HI := Color("#8d9aa4")
const COL_PIPE_GLASS := Color("#a7c8c8")
const COL_PIPE_GLASS_HI := Color("#d5eded")
const COL_BRASS := Color("#c89c57")
const COL_BRASS_HI := Color("#f0d38c")
const COL_BRASS_DARK := Color("#9d773e")
const COL_CELL_WELL := Color("#d8cfbc")

const PORT_DIR_NAMES := {
	WandAssembly.DIR_UP: "上",
	WandAssembly.DIR_RIGHT: "右",
	WandAssembly.DIR_DOWN: "下",
	WandAssembly.DIR_LEFT: "左",
}

var inventory: Inventory = null
var embedded_mode: bool = false
var external_drop_zone: Control = null
var _wand: ItemInstance = null
var _eval: Dictionary = {}
var _was_ready: bool = false
var _bag_filter: String = "all" # "all" | "bottle" | "module"
var _flow_phase: float = 0.0

# UI nodes
var _backdrop: ColorRect
var _backdrop_bands: Control
var _main_frame: PanelContainer
var _header_margin: MarginContainer
var _close_btn: Button
var _wand_icon_rect: TextureRect
var _title_lbl: Label
var _dur_badge_panel: PanelContainer
var _dur_lbl: Label
var _dur_bar: ProgressBar
var _broken_pill: PanelContainer
var _mass_lbl: Label

var _left_panel: PanelContainer
var _filter_btns: Dictionary = {}
var _drop_hint_panel: PanelContainer
var _bag_grid: GridContainer
var _bag_empty_lbl: Label

var _center_panel: PanelContainer
var _board: _CircuitBoard

var _right_panel: PanelContainer
var _status_banner: PanelContainer
var _status_lbl: Label
var _val_pattern_lbl: Label
var _val_dose_lbl: Label
var _val_shots_lbl: Label
var _val_mass_lbl: Label
var _props_panel: PanelContainer
var _props_title_lbl: Label
var _props_rows: VBoxContainer
var _unload_all_btn: Button

var _drag_ghost: _DragGhost
var _item_tooltip: HoverTooltip

# Interaction & drag state
var _press_active: bool = false
var _is_dragging: bool = false
var _press_start_pos: Vector2 = Vector2.ZERO
var _drag_source: String = "" # "bag_bottle" | "bag_module" | "grid_module" | "inlet_bottle"
var _drag_instance: ItemInstance = null
var _drag_item_id: String = ""
var _drag_rot: int = 0
var _drag_orig_col: int = -1
var _drag_orig_row: int = -1
var _drag_orig_rot: int = 0
var _drag_orig_uid: String = ""
var _drag_orig_inlet: int = -1

var _hovered_bag_entry: Dictionary = {}
var _hovered_grid_cell: Vector2i = Vector2i(-1, -1)
var _hovered_inlet_idx: int = -1
var _hovered_readout: Control

# External drag preview state (used when embedded next to InventoryUI)
var _ext_drag_active: bool = false
var _ext_drag_kind: String = "" # "bottle" | "module"
var _ext_drag_item_id: String = ""
var _ext_drag_rot: int = 0
var _ext_drag_global_pos: Vector2 = Vector2(-999, -999)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_PASS if embedded_mode else Control.MOUSE_FILTER_STOP
	visible = false
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	_build_ui()
	_apply_embedded_layout()


func set_embedded_mode(enabled: bool, p_drop_zone: Control = null) -> void:
	embedded_mode = enabled
	external_drop_zone = p_drop_zone if enabled else null
	if _main_frame != null:
		_apply_embedded_layout()


func _apply_embedded_layout() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_PASS if embedded_mode else Control.MOUSE_FILTER_STOP
	if _backdrop != null:
		_backdrop.visible = not embedded_mode
	if _backdrop_bands != null:
		_backdrop_bands.visible = not embedded_mode
	if _left_panel != null:
		_left_panel.visible = not embedded_mode
	if _close_btn != null:
		_close_btn.visible = not embedded_mode
	if _header_margin != null:
		_header_margin.add_theme_constant_override("margin_right", 0 if embedded_mode else 52)
	if _main_frame != null:
		if embedded_mode:
			_main_frame.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
		else:
			_UIPanelStyle.frame(_main_frame, 18)
	if _center_panel != null:
		_center_panel.custom_minimum_size.x = 300.0 if embedded_mode else 480.0
	if _right_panel != null:
		_right_panel.custom_minimum_size.x = 200.0 if embedded_mode else 236.0
	_fit_main_frame()


func _fit_main_frame() -> void:
	if _main_frame == null:
		return
	if embedded_mode:
		_main_frame.scale = Vector2.ONE
		_main_frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		return
	if size.x < 1.0 or size.y < 1.0:
		return
	_main_frame.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	var factor := clampf(minf(size.x / 1280.0, size.y / 720.0), 0.65, 3.0)
	_main_frame.scale = Vector2.ONE * factor
	var available := Vector2(minf(PANEL_BASE_SIZE.x, size.x * 0.93 / factor), minf(PANEL_BASE_SIZE.y, size.y * 0.89 / factor))
	_main_frame.size = available.floor()
	_main_frame.position = ((size - _main_frame.size * factor) * 0.5).round()


func set_external_drag_preview(inst: ItemInstance, global_pos: Vector2, rot: int = 0) -> void:
	if not visible or _wand == null or inst == null:
		clear_external_drag_preview()
		return
	var def := inst.get_def()
	if def == null:
		clear_external_drag_preview()
		return
	if def.is_container:
		_ext_drag_active = true
		_ext_drag_kind = "bottle"
		_ext_drag_item_id = inst.item_id
		_ext_drag_rot = 0
		_ext_drag_global_pos = global_pos
	elif def.is_wand_module():
		_ext_drag_active = true
		_ext_drag_kind = "module"
		_ext_drag_item_id = inst.item_id
		_ext_drag_rot = posmod(rot, 4)
		_ext_drag_global_pos = global_pos
	else:
		clear_external_drag_preview()
		return
	if _board != null:
		_board.queue_redraw()


func clear_external_drag_preview() -> void:
	var was_active := _ext_drag_active
	_ext_drag_active = false
	_ext_drag_kind = ""
	_ext_drag_item_id = ""
	_ext_drag_rot = 0
	_ext_drag_global_pos = Vector2(-999, -999)
	if was_active and _board != null:
		_board.queue_redraw()


func rotate_external_drag() -> int:
	if _ext_drag_active and _ext_drag_kind == "module":
		_ext_drag_rot = posmod(_ext_drag_rot + 1, 4)
		sfx_requested.emit("module_rotate")
		if _board != null:
			_board.queue_redraw()
	return _ext_drag_rot


func try_drop_external_item(inst: ItemInstance, global_pos: Vector2, rot: int = 0) -> bool:
	clear_external_drag_preview()
	if not visible or _wand == null or inst == null or _board == null:
		return false
	var def := inst.get_def()
	if def == null:
		return false
	if _board._inlet_rects.is_empty() or _board._cell_rects.is_empty():
		_board._compute_layout()
	if def.is_container:
		var hit_inlet := _board.hit_test_inlet_global(global_pos)
		if hit_inlet >= 0:
			return _load_bottle_into_inlet(inst, hit_inlet)
	elif def.is_wand_module():
		var hit_cell := _board.hit_test_cell_global(global_pos)
		if hit_cell.x >= 0:
			return _place_bag_module_at(inst, hit_cell.x, hit_cell.y, posmod(rot, 4))
	return false


func try_quick_insert_external_item(inst: ItemInstance) -> bool:
	if not visible or _wand == null or inst == null:
		return false
	var def := inst.get_def()
	if def == null:
		return false
	if def.is_container:
		return _smart_insert_bottle(inst)
	elif def.is_wand_module():
		return _smart_insert_module(inst)
	return false


func setup(inv: Inventory) -> void:
	if inventory != null and inventory != inv:
		if inventory.inventory_changed.is_connected(_on_inventory_changed):
			inventory.inventory_changed.disconnect(_on_inventory_changed)
		if inventory.inventory_reset.is_connected(_on_inventory_reset):
			inventory.inventory_reset.disconnect(_on_inventory_reset)
	inventory = inv
	if inventory != null:
		if not inventory.inventory_changed.is_connected(_on_inventory_changed):
			inventory.inventory_changed.connect(_on_inventory_changed)
		if not inventory.inventory_reset.is_connected(_on_inventory_reset):
			inventory.inventory_reset.connect(_on_inventory_reset)
	if visible:
		refresh()


func open_panel(wand: ItemInstance) -> void:
	if wand == null:
		return
	var def := wand.get_def()
	if def == null or not def.is_wand():
		return
	WandAssembly.ensure_assembly(wand)
	_cancel_drag()
	_wand = wand
	_eval = WandAssembly.evaluate_circuit(_wand)
	_was_ready = bool(_eval.get("is_ready", false))
	_bag_filter = "all"
	_update_filter_button_styles()
	visible = true
	refresh()


func close_panel() -> void:
	_cancel_drag()
	clear_external_drag_preview()
	_clear_hover_tooltip()
	visible = false
	_wand = null
	_eval = {}
	_was_ready = false


func force_interrupt() -> void:
	close_panel()


func get_active_wand() -> ItemInstance:
	return _wand


func refresh() -> void:
	if not is_inside_tree() or _wand == null:
		return
	WandAssembly.ensure_assembly(_wand)
	_eval = WandAssembly.evaluate_circuit(_wand)
	_refresh_header()
	_refresh_bag_grid()
	_refresh_telemetry()
	if _board != null:
		_board.queue_redraw()
	_update_tooltip()


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_cancel_drag()
		_clear_hover_tooltip()


func _process(delta: float) -> void:
	if not visible or _wand == null:
		return
	_flow_phase = fmod(_flow_phase + delta * 1.45, 1000.0)
	if _board != null:
		_board.queue_redraw()
	if _is_dragging and _drag_ghost != null and _drag_ghost.visible:
		var mpos := get_viewport().get_mouse_position()
		_drag_ghost.global_position = (mpos - _drag_ghost.size * 0.5).round()
		_update_drop_hint_visibility(mpos)
	elif _hovered_readout != null or _hovered_grid_cell.x >= 0 or _hovered_inlet_idx >= 0 or not _hovered_bag_entry.is_empty():
		_update_tooltip()


func _on_inventory_changed() -> void:
	if visible and _wand != null:
		if inventory != null and not _inventory_has_wand(_wand):
			close_panel()
			closed.emit()
			return
		refresh()


func _on_inventory_reset() -> void:
	close_panel()


func _inventory_has_wand(target: ItemInstance) -> bool:
	if inventory == null or target == null:
		return false
	if inventory.has_method("owns_instance"):
		return bool(inventory.call("owns_instance", target))
	if inventory.stacks.has(target):
		return true
	for slot in inventory.hotbar_slots:
		if slot == target:
			return true
	return false


# --- Input Handling ---

func _input(event: InputEvent) -> void:
	if not visible or _wand == null:
		return

	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.pressed and not ke.echo and ke.keycode == KEY_R:
			if _is_dragging and (_drag_source == "bag_module" or _drag_source == "grid_module"):
				_drag_rot = posmod(_drag_rot + 1, 4)
				sfx_requested.emit("module_rotate")
				if _drag_ghost != null:
					_drag_ghost.queue_redraw()
				if _board != null:
					_board.queue_redraw()
				get_viewport().set_input_as_handled()
				return
			elif not _is_dragging and _ext_drag_active and _ext_drag_kind == "module":
				rotate_external_drag()
				get_viewport().set_input_as_handled()
				return
			elif not _is_dragging and _hovered_grid_cell.x >= 0:
				_try_rotate_grid_module(_hovered_grid_cell.x, _hovered_grid_cell.y)
				get_viewport().set_input_as_handled()
				return

	if _press_active:
		if event is InputEventMouseMotion:
			var mpos := get_viewport().get_mouse_position()
			if not _is_dragging and mpos.distance_to(_press_start_pos) > DRAG_THRESHOLD_PX:
				_begin_visual_drag(mpos)
			if _is_dragging:
				if _drag_ghost != null:
					_drag_ghost.global_position = (mpos - _drag_ghost.size * 0.5).round()
				if _board != null:
					_board.queue_redraw()
				_update_drop_hint_visibility(mpos)
				get_viewport().set_input_as_handled()
		elif event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed and _is_dragging:
				if _drag_source == "bag_module" or _drag_source == "grid_module":
					_drag_rot = posmod(_drag_rot + 1, 4)
					sfx_requested.emit("module_rotate")
					if _drag_ghost != null:
						_drag_ghost.queue_redraw()
					if _board != null:
						_board.queue_redraw()
					get_viewport().set_input_as_handled()
					return
			if mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
				var mpos := get_viewport().get_mouse_position()
				if _is_dragging:
					_finish_drag(mpos)
				else:
					_handle_quick_click()
				get_viewport().set_input_as_handled()
				return


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.pressed and not ke.echo and ke.keycode == KEY_ESCAPE:
			if _is_dragging or _press_active:
				_cancel_drag()
				get_viewport().set_input_as_handled()
			elif not embedded_mode:
				close_panel()
				closed.emit()
				get_viewport().set_input_as_handled()


# --- UI Construction ---

func _build_ui() -> void:
	_backdrop = ColorRect.new()
	_backdrop.name = "Backdrop"
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backdrop.color = Color(0.08, 0.10, 0.13, 0.45)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_backdrop.gui_input.connect(_on_backdrop_gui_input)
	add_child(_backdrop)

	_main_frame = PanelContainer.new()
	_main_frame.name = "MainFrame"
	_main_frame.mouse_filter = Control.MOUSE_FILTER_STOP
	_UIPanelStyle.frame(_main_frame, 18)
	add_child(_main_frame)
	_backdrop_bands = _UIPanelStyle.add_backdrop_bands(self, _main_frame)
	resized.connect(_fit_main_frame)
	_fit_main_frame()

	_close_btn = Button.new()
	_close_btn.name = "CloseButton"
	_close_btn.tooltip_text = "关闭 (Esc)"
	_close_btn.pressed.connect(func():
		close_panel()
		closed.emit()
	)
	add_child(_close_btn)
	_UIPanelStyle.pin_close(_close_btn, _main_frame)

	var root_vbox := VBoxContainer.new()
	root_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_vbox.add_theme_constant_override("separation", 10)
	_main_frame.add_child(root_vbox)

	_build_header(root_vbox)

	var sep := HSeparator.new()
	root_vbox.add_child(sep)

	var columns := HBoxContainer.new()
	columns.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	columns.add_theme_constant_override("separation", 14)
	root_vbox.add_child(columns)

	_build_left_column(columns)
	_build_center_column(columns)
	_build_right_column(columns)

	_drag_ghost = _DragGhost.new(self)
	_drag_ghost.name = "DragGhost"
	_drag_ghost.top_level = true
	_drag_ghost.z_index = 140
	_drag_ghost.visible = false
	_drag_ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_drag_ghost)

	_item_tooltip = HoverTooltip.new()
	_item_tooltip.name = "AssemblyTooltip"
	_item_tooltip.top_level = true
	_item_tooltip.z_index = 220
	_item_tooltip.visible = false
	add_child(_item_tooltip)


func _build_header(parent: VBoxContainer) -> void:
	_header_margin = MarginContainer.new()
	_header_margin.custom_minimum_size = Vector2(0, 54)
	_header_margin.add_theme_constant_override("margin_right", 52)
	_header_margin.add_theme_constant_override("margin_top", 2)
	_header_margin.add_theme_constant_override("margin_bottom", 2)
	parent.add_child(_header_margin)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_BEGIN
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_theme_constant_override("separation", 12)
	_header_margin.add_child(row)

	_wand_icon_rect = Workshop.icon(row, Icons.get_icon("simple_wand"), 32)

	_title_lbl = Workshop.label(row, "基础引液杖", 20, _UIPanelStyle.INK)
	_title_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER

	var help_btn := _UIPanelStyle.make_help_button("拖拽药瓶或导管至凹槽装配\n单击 / R 键 / 右键 旋转导管\n拖回左侧背包区即可卸下回收")
	help_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(help_btn)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(spacer)

	# Normal durability badge + mini bar
	_dur_badge_panel = PanelContainer.new()
	_dur_badge_panel.add_theme_stylebox_override("panel", _UIPanelStyle.well_box(10, 5, _UIPanelStyle.PAPER_WELL))
	row.add_child(_dur_badge_panel)

	var dur_row := HBoxContainer.new()
	dur_row.add_theme_constant_override("separation", 8)
	_dur_badge_panel.add_child(dur_row)

	_dur_lbl = Workshop.label(dur_row, "耐久 100%", 15, _UIPanelStyle.INK)
	_dur_bar = ProgressBar.new()
	_dur_bar.min_value = 0.0
	_dur_bar.max_value = 100.0
	_dur_bar.value = 100.0
	_dur_bar.show_percentage = false
	_dur_bar.custom_minimum_size = Vector2(72, 8)
	_dur_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_UIPanelStyle.style_thin_progress_bar(_dur_bar, COL_STATUS_MINT, _UIPanelStyle.PAPER_SHADOW, 8)
	dur_row.add_child(_dur_bar)

	# Broken warning pill (shown instead of normal durability badge when broken)
	_broken_pill = PanelContainer.new()
	_broken_pill.add_theme_stylebox_override("panel", _UIPanelStyle.make_chamfer_panel(2, 2, COL_STATUS_EMBER, COL_STATUS_EMBER, 12, 5))
	_broken_pill.visible = false
	row.add_child(_broken_pill)
	Workshop.label(_broken_pill, "【已损坏】仅可拆取药瓶与构件", 15, Color("#fff5ee"))

	# Total mass pill
	var mass_panel := PanelContainer.new()
	mass_panel.add_theme_stylebox_override("panel", _UIPanelStyle.well_box(10, 5, _UIPanelStyle.PAPER_WELL))
	row.add_child(mass_panel)
	_mass_lbl = Workshop.label(mass_panel, "总重 0.00 kg", 15, _UIPanelStyle.INK)


func _build_left_column(parent: HBoxContainer) -> void:
	_left_panel = PanelContainer.new()
	_left_panel.custom_minimum_size = Vector2(276, 0)
	_left_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_UIPanelStyle.inset(_left_panel)
	parent.add_child(_left_panel)

	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", 8)
	_left_panel.add_child(vbox)

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 4)
	vbox.add_child(top_row)

	var hdr := Workshop.label(top_row, "快捷背包", 16, _UIPanelStyle.INK)
	hdr.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var filter_specs := [
		["all", "全部"],
		["bottle", "药瓶"],
		["module", "构件"],
	]
	for spec in filter_specs:
		var fid: String = spec[0]
		var flabel: String = spec[1]
		var btn := Button.new()
		btn.text = flabel
		btn.add_theme_font_size_override("font_size", 13)
		btn.custom_minimum_size = Vector2(44, 28)
		btn.pressed.connect(func():
			_bag_filter = fid
			_update_filter_button_styles()
			_refresh_bag_grid()
		)
		top_row.add_child(btn)
		_filter_btns[fid] = btn
	_update_filter_button_styles()

	_drop_hint_panel = PanelContainer.new()
	_drop_hint_panel.visible = false
	_drop_hint_panel.add_theme_stylebox_override("panel", _UIPanelStyle.recessed_slot_box(Color("#cfe5cf"), 8, 4, 2, 2, COL_STATUS_MINT))
	var hint_lbl := Workshop.label(_drop_hint_panel, "松开鼠标 · 卸下回收至背包", 13, _UIPanelStyle.INK)
	hint_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_drop_hint_panel)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(scroll)

	var grid_holder := VBoxContainer.new()
	grid_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid_holder.add_theme_constant_override("separation", 6)
	scroll.add_child(grid_holder)

	_bag_grid = GridContainer.new()
	_bag_grid.columns = 3
	_bag_grid.add_theme_constant_override("h_separation", 6)
	_bag_grid.add_theme_constant_override("v_separation", 6)
	grid_holder.add_child(_bag_grid)

	_bag_empty_lbl = Workshop.label(grid_holder, "背包内暂无可用药瓶或导液构件", 14, _UIPanelStyle.MUTED)
	_bag_empty_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_bag_empty_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bag_empty_lbl.visible = false


func _build_center_column(parent: HBoxContainer) -> void:
	_center_panel = PanelContainer.new()
	_center_panel.custom_minimum_size = Vector2(480, 0)
	_center_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_center_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_UIPanelStyle.inset(_center_panel)
	parent.add_child(_center_panel)

	_board = _CircuitBoard.new(self)
	_board.name = "CircuitBoard"
	_board.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_board.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_board.clip_contents = true
	_center_panel.add_child(_board)


func _build_right_column(parent: HBoxContainer) -> void:
	_right_panel = PanelContainer.new()
	_right_panel.custom_minimum_size = Vector2(236, 0)
	_right_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_UIPanelStyle.inset(_right_panel)
	parent.add_child(_right_panel)

	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", 12)
	_right_panel.add_child(vbox)

	_status_banner = PanelContainer.new()
	_status_banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_child(_status_banner)

	_status_lbl = Workshop.label(_status_banner, "液路畅通", 16, Color.WHITE)
	_status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	var tele_box := VBoxContainer.new()
	tele_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tele_box.add_theme_constant_override("separation", 8)
	vbox.add_child(tele_box)

	_val_pattern_lbl = _add_telemetry_row(tele_box, "形态")
	_val_dose_lbl = _add_telemetry_row(tele_box, "消耗液体")
	_val_shots_lbl = _add_telemetry_row(tele_box, "余发")
	_val_mass_lbl = _add_telemetry_row(tele_box, "总重")
	_watch_readout(_val_pattern_lbl.get_parent())
	_watch_readout(_val_dose_lbl.get_parent())

	_props_panel = PanelContainer.new()
	_props_panel.name = "WandPropertiesCard"
	_watch_readout(_props_panel)
	_props_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_props_panel.clip_contents = true
	_props_panel.visible = false
	_props_panel.add_theme_stylebox_override("panel", _UIPanelStyle.recessed_slot_box(_UIPanelStyle.PAPER, 8, 6, 2, 2))
	vbox.add_child(_props_panel)

	var props_vbox := VBoxContainer.new()
	props_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	props_vbox.add_theme_constant_override("separation", 5)
	_props_panel.add_child(props_vbox)

	_props_title_lbl = Workshop.label(props_vbox, "弹匣药液性质", 13, _UIPanelStyle.SLATE_SOFT)
	_props_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_props_rows = VBoxContainer.new()
	_props_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_props_rows.add_theme_constant_override("separation", 4)
	props_vbox.add_child(_props_rows)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(spacer)

	_unload_all_btn = Button.new()
	_unload_all_btn.text = "全部卸下"
	_unload_all_btn.custom_minimum_size = Vector2(0, 38)
	_unload_all_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_unload_all_btn.pressed.connect(_on_unload_all_pressed)
	vbox.add_child(_unload_all_btn)


func _watch_readout(control: Control) -> void:
	control.mouse_filter = Control.MOUSE_FILTER_PASS
	control.mouse_entered.connect(func():
		_hovered_readout = control
		_update_tooltip())
	control.mouse_exited.connect(func():
		if _hovered_readout == control:
			_hovered_readout = null
			_update_tooltip())


func _add_telemetry_row(parent: VBoxContainer, key_text: String) -> Label:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 8)
	parent.add_child(row)

	var k := Workshop.label(row, key_text, 14, _UIPanelStyle.MUTED)
	k.custom_minimum_size = Vector2(44, 0)
	k.size_flags_vertical = Control.SIZE_SHRINK_BEGIN

	var v := Workshop.label(row, "--", 14, _UIPanelStyle.INK)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return v


func _update_filter_button_styles() -> void:
	for fid in _filter_btns:
		var btn: Button = _filter_btns[fid]
		if btn == null:
			continue
		if String(fid) == _bag_filter:
			btn.add_theme_stylebox_override("normal", _UIPanelStyle.make_chamfer_panel(2, 2, _UIPanelStyle.MINT, _UIPanelStyle.MINT, 6, 3))
			btn.add_theme_stylebox_override("hover", _UIPanelStyle.make_chamfer_panel(2, 2, Color("#a9eed3"), Color("#a9eed3"), 6, 3))
		else:
			btn.add_theme_stylebox_override("normal", _UIPanelStyle.recessed_slot_box(_UIPanelStyle.PAPER_WELL, 6, 3, 2, 2))
			btn.add_theme_stylebox_override("hover", _UIPanelStyle.recessed_slot_box(_UIPanelStyle.PAPER_WELL_HOT, 6, 3, 2, 2))


# --- Refreshing UI ---

func _refresh_header() -> void:
	var def := _wand.get_def()
	var wand_name := def.display_name if def != null else "引液杖"
	_title_lbl.text = wand_name
	_wand_icon_rect.texture = Icons.get_icon(_wand.item_id)

	var broken := _wand.is_broken()
	_dur_badge_panel.visible = not broken
	_broken_pill.visible = broken
	if not broken:
		var dur_pct := clampi(roundi(_wand.durability), 0, 100)
		_dur_lbl.text = "耐久 %d%%" % dur_pct
		_dur_bar.value = float(dur_pct)
		var bar_col := COL_STATUS_MINT if dur_pct >= 50 else (COL_STATUS_AMBER if dur_pct >= 20 else COL_STATUS_EMBER)
		_UIPanelStyle.style_thin_progress_bar(_dur_bar, bar_col, _UIPanelStyle.PAPER_SHADOW, 8)

	_mass_lbl.text = "总重 %.2f kg" % _wand.get_total_mass()


func _refresh_telemetry() -> void:
	var broken := _wand.is_broken()
	var is_ready := bool(_eval.get("is_ready", false))
	var reason := String(_eval.get("status_reason", "未连通"))

	var banner_bg := COL_STATUS_AMBER
	var banner_fg := Color("#fff8ee")
	if broken:
		banner_bg = COL_STATUS_EMBER
		banner_fg = Color("#fff5ee")
	elif is_ready:
		banner_bg = COL_STATUS_MINT
		banner_fg = Color("#133329")
	_status_banner.add_theme_stylebox_override("panel", _UIPanelStyle.make_chamfer_panel(2, 2, banner_bg, banner_bg, 10, 7))
	_status_lbl.text = reason
	_status_lbl.add_theme_color_override("font_color", banner_fg)

	# Firing pattern (concise, driven by CastPlan deliveries)
	var streams: Array = _eval.get("streams", [])
	var cast_plan: Dictionary = _eval.get("cast_plan", {})
	var acc_skipped := bool(cast_plan.get("accumulator_skipped", false))
	var pattern_text := "无输出"
	if broken:
		pattern_text = "已损坏"
	elif not streams.is_empty():
		if streams.size() == 1:
			var s0: Dictionary = streams[0]
			var form_lbl := WandAssembly.get_form_label(String(s0.get("form", WandAssembly.FORM_BOLT)))
			var merged := int(s0.get("merged_count", 1))
			var pierce := int(s0.get("pierce_count", 0))
			if merged >= 2:
				pattern_text = "合流%s (穿透+%d)" % [form_lbl, pierce]
			else:
				pattern_text = "单束%s" % form_lbl
				if pierce > 0:
					pattern_text += " (穿透+%d)" % pierce
			var delay_s := float(s0.get("delay_s", 0.0))
			if delay_s > 0.01:
				pattern_text += " · 发射延迟 %.2f 秒" % delay_s
		else:
			var max_pierce := 0
			var companion_count := 0
			var forms_seen := {}
			var has_delay := false
			for s in streams:
				if s.get("is_companion", false):
					companion_count += 1
					continue
				max_pierce = maxi(max_pierce, int(s.get("pierce_count", 0)))
				forms_seen[WandAssembly.get_form_label(String(s.get("form", WandAssembly.FORM_BOLT)))] = true
				if float(s.get("delay_s", 0.0)) > 0.01:
					has_delay = true
			var form_suffix := ""
			if forms_seen.size() == 1:
				var only_form := String(forms_seen.keys()[0])
				if only_form != "液弹":
					form_suffix = only_form
			if companion_count > 0:
				pattern_text = "一主两副" if streams.size() == 3 else "%d主%d副" % [streams.size() - companion_count, companion_count]
				if not form_suffix.is_empty():
					pattern_text += " · " + form_suffix
				if max_pierce > 0:
					pattern_text += " (穿透+%d)" % max_pierce
			elif max_pierce > 0:
				pattern_text = "%d束%s (穿透+%d)" % [streams.size(), form_suffix, max_pierce]
			else:
				pattern_text = "%d束%s" % [streams.size(), form_suffix]
			if has_delay:
				pattern_text += " · 发射延迟"
	elif acc_skipped:
		pattern_text = "蓄压充能中"
	elif bool(_eval.get("structural_connected", false)):
		pattern_text = "待装液"
	_val_pattern_lbl.text = pattern_text

	# Dose per shot
	var dose := float(_eval.get("total_dose_per_shot", 0.0))
	_val_dose_lbl.text = ("%s 份" % ItemInstance.format_units(dose)) if (not broken and dose > 0.0001) else "--"

	# Shots remaining
	var shots := int(_eval.get("shots_remaining", 0))
	if broken:
		_val_shots_lbl.text = "0 发"
	elif acc_skipped and shots <= 0 and bool(_eval.get("has_liquid", false)):
		_val_shots_lbl.text = "充能中"
	else:
		_val_shots_lbl.text = "%d 发" % shots

	# Total mass
	var total_mass := _wand.get_total_mass()
	_val_mass_lbl.text = "%.2f kg" % total_mass

	# Mounted liquid property bars
	var prop_data: Dictionary = _wand.get_inspection_mixture_property_data() if _wand.has_method("get_inspection_mixture_property_data") else {}
	var has_props := _UIPanelStyle.populate_property_bars(_props_rows, _props_title_lbl, prop_data, true)
	if _props_panel != null:
		_props_panel.visible = has_props

	# Unload all button state & borderless recessed styling
	var asm := WandAssembly.ensure_assembly(_wand)
	var inlets: Array = asm.get("inlets", [])
	var has_removable := false
	for i in range(inlets.size()):
		if WandAssembly.get_inlet_bottle(_wand, i) != null:
			has_removable = true
			break
	if not has_removable:
		var modules: Array = asm.get("modules", [])
		for m in modules:
			if m is Dictionary and not bool(m.get("locked", false)):
				has_removable = true
				break
	_unload_all_btn.disabled = not has_removable
	_unload_all_btn.text = "全部拆取回收" if broken else "全部卸下"
	if broken and has_removable:
		_unload_all_btn.add_theme_stylebox_override("normal", _UIPanelStyle.make_chamfer_panel(2, 2, COL_STATUS_EMBER, COL_STATUS_EMBER, 10, 6))
		_unload_all_btn.add_theme_stylebox_override("hover", _UIPanelStyle.make_chamfer_panel(2, 2, COL_STATUS_EMBER.lightened(0.12), COL_STATUS_EMBER.lightened(0.12), 10, 6))
		_unload_all_btn.add_theme_stylebox_override("pressed", _UIPanelStyle.make_chamfer_panel(2, 2, COL_STATUS_EMBER.darkened(0.12), COL_STATUS_EMBER.darkened(0.12), 10, 6))
		_unload_all_btn.add_theme_color_override("font_color", Color("#fff5ee"))
		_unload_all_btn.add_theme_color_override("font_hover_color", Color("#ffffff"))
	else:
		_unload_all_btn.add_theme_stylebox_override("normal", _UIPanelStyle.recessed_slot_box(_UIPanelStyle.PAPER, 10, 6, 2, 2))
		_unload_all_btn.add_theme_stylebox_override("hover", _UIPanelStyle.recessed_slot_box(_UIPanelStyle.PAPER_WELL_HOT, 10, 6, 2, 2))
		_unload_all_btn.add_theme_stylebox_override("pressed", _UIPanelStyle.recessed_slot_box(_UIPanelStyle.MINT, 10, 6, 2, 2))
		_unload_all_btn.add_theme_stylebox_override("disabled", _UIPanelStyle.recessed_slot_box(_UIPanelStyle.PAPER_WELL, 10, 6, 2, 2))
		_unload_all_btn.add_theme_color_override("font_color", _UIPanelStyle.INK)
		_unload_all_btn.add_theme_color_override("font_hover_color", _UIPanelStyle.INK)
		_unload_all_btn.add_theme_color_override("font_disabled_color", _UIPanelStyle.MUTED)


func _get_bag_entries() -> Array[Dictionary]:
	if inventory == null:
		return []
	if inventory.has_method("get_wand_assembly_inventory_entries"):
		return inventory.call("get_wand_assembly_inventory_entries")
	# Safe fallback if inventory is scanned directly
	var entries: Array[Dictionary] = []
	for i in range(inventory.hotbar_slots.size()):
		var inst: ItemInstance = inventory.hotbar_slots[i]
		if inst == null or inst.count <= 0:
			continue
		var def := inst.get_def()
		if def == null:
			continue
		if def.is_container:
			entries.append({"instance": inst, "is_hotbar": true, "slot_index": i, "stack_index": -1, "kind": "bottle"})
		elif def.is_wand_module():
			entries.append({"instance": inst, "is_hotbar": true, "slot_index": i, "stack_index": -1, "kind": "module"})
	for i in range(inventory.stacks.size()):
		var inst: ItemInstance = inventory.stacks[i]
		if inst == null or inst.count <= 0:
			continue
		var def := inst.get_def()
		if def == null:
			continue
		if def.is_container:
			entries.append({"instance": inst, "is_hotbar": false, "slot_index": -1, "stack_index": i, "kind": "bottle"})
		elif def.is_wand_module():
			entries.append({"instance": inst, "is_hotbar": false, "slot_index": -1, "stack_index": i, "kind": "module"})
	return entries


func _refresh_bag_grid() -> void:
	for child in _bag_grid.get_children():
		child.queue_free()
	var entries := _get_bag_entries()
	var shown := 0
	for entry in entries:
		var kind := String(entry.get("kind", ""))
		if _bag_filter != "all" and kind != _bag_filter:
			continue
		var inst: ItemInstance = entry.get("instance", null)
		if inst == null or inst.count <= 0:
			continue
		var cell := _BagCell.new(self, entry)
		_bag_grid.add_child(cell)
		shown += 1
	_bag_empty_lbl.visible = (shown == 0)


# --- Assembly Operations ---

func _take_one_from_inventory(target: ItemInstance) -> ItemInstance:
	if inventory == null or target == null:
		return null
	if inventory.has_method("take_single_unit_of_instance"):
		return inventory.call("take_single_unit_of_instance", target) as ItemInstance
	var h_idx := inventory.find_hotbar_slot(target)
	if h_idx >= 0:
		if target.count > 1:
			target.count -= 1
			return ItemInstance.new(target.item_id, 1, target.durability)
		inventory.hotbar_slots[h_idx] = null
		return target
	var s_idx := inventory.stacks.find(target)
	if s_idx >= 0:
		if target.count > 1:
			target.count -= 1
			return ItemInstance.new(target.item_id, 1, target.durability)
		inventory.stacks.remove_at(s_idx)
		return target
	return null


func _return_item_to_inventory(inst: ItemInstance) -> bool:
	if inventory == null or inst == null:
		return false
	if inventory.has_method("return_disassembled_item"):
		return bool(inventory.call("return_disassembled_item", inst))
	if inventory.add_instance(inst):
		return true
	inventory.stacks.append(inst)
	inventory.inventory_changed.emit()
	return true


func _after_assembly_mutated() -> void:
	if _wand == null:
		return
	var new_eval := WandAssembly.evaluate_circuit(_wand)
	var now_ready := bool(new_eval.get("is_ready", false))
	if not _was_ready and now_ready:
		sfx_requested.emit("circuit_ready")
	_was_ready = now_ready
	if inventory != null:
		inventory.inventory_changed.emit()
	refresh()


func _guard_broken_insert() -> bool:
	if _wand != null and _wand.is_broken():
		status_message.emit("引液杖已损坏，请先取出药瓶与构件")
		return true
	return false


func _load_bottle_into_inlet(source_inst: ItemInstance, inlet_index: int) -> bool:
	if _wand == null or source_inst == null or _guard_broken_insert():
		return false
	if not WandAssembly.can_load_as_bottle(source_inst):
		status_message.emit("该物品不可装入弹匣")
		return false
	var taken := _take_one_from_inventory(source_inst)
	if taken == null:
		return false
	var prev := WandAssembly.get_inlet_bottle(_wand, inlet_index)
	WandAssembly.set_inlet_bottle(_wand, taken, inlet_index)
	if prev != null:
		_return_item_to_inventory(prev)
	sfx_requested.emit("bottle_load")
	_after_assembly_mutated()
	return true


func _unload_bottle_from_inlet(inlet_index: int) -> bool:
	if _wand == null:
		return false
	var prev := WandAssembly.get_inlet_bottle(_wand, inlet_index)
	if prev == null:
		return false
	WandAssembly.set_inlet_bottle(_wand, null, inlet_index)
	_return_item_to_inventory(prev)
	sfx_requested.emit("module_remove")
	_after_assembly_mutated()
	return true


func _place_bag_module_at(source_inst: ItemInstance, col: int, row: int, rot: int) -> bool:
	if _wand == null or source_inst == null or _guard_broken_insert():
		return false
	if not WandAssembly.is_valid_module_id(source_inst.item_id):
		return false
	var existing := WandAssembly.get_module_at(_wand, col, row)
	if not existing.is_empty():
		if bool(existing.get("locked", false)):
			status_message.emit("内置构件不可替换")
			return false
	var taken := _take_one_from_inventory(source_inst)
	if taken == null:
		return false
	if not existing.is_empty():
		var removed := WandAssembly.remove_module_at(_wand, col, row)
		if not removed.is_empty():
			_return_item_to_inventory(ItemInstance.new(String(removed.get("item_id", "")), 1, 100.0))
	var placed := WandAssembly.place_module(_wand, taken.item_id, col, row, rot, false)
	if placed.is_empty():
		_return_item_to_inventory(taken)
		return false
	sfx_requested.emit("module_snap")
	_after_assembly_mutated()
	return true


func _try_rotate_grid_module(col: int, row: int) -> bool:
	if _wand == null:
		return false
	var mod := WandAssembly.get_module_at(_wand, col, row)
	if mod.is_empty():
		return false
	if bool(mod.get("locked", false)):
		status_message.emit("内置构件不可旋转")
		return false
	if WandAssembly.rotate_module(_wand, col, row, 1):
		sfx_requested.emit("module_rotate")
		_after_assembly_mutated()
		return true
	return false


func _remove_grid_module_to_bag(col: int, row: int) -> bool:
	if _wand == null:
		return false
	var removed := WandAssembly.remove_module_at(_wand, col, row)
	if removed.is_empty():
		return false
	var item_id := String(removed.get("item_id", ""))
	if not item_id.is_empty():
		_return_item_to_inventory(ItemInstance.new(item_id, 1, 100.0))
	sfx_requested.emit("module_remove")
	_after_assembly_mutated()
	return true


func _smart_insert_bottle(source_inst: ItemInstance) -> bool:
	if _wand == null or _guard_broken_insert():
		return false
	var asm := WandAssembly.ensure_assembly(_wand)
	var inlets: Array = asm.get("inlets", [])
	if inlets.is_empty():
		return false
	for i in range(inlets.size()):
		if WandAssembly.get_inlet_bottle(_wand, i) == null:
			return _load_bottle_into_inlet(source_inst, i)
	# All full: swap inlet_0
	return _load_bottle_into_inlet(source_inst, 0)


func _smart_insert_module(source_inst: ItemInstance) -> bool:
	if _wand == null or _guard_broken_insert():
		return false
	var asm := WandAssembly.ensure_assembly(_wand)
	var gw := int(asm.get("grid_w", 3))
	var gh := int(asm.get("grid_h", 3))
	var inlets: Array = asm.get("inlets", [])
	var preferred_rows: Array[int] = []
	for inlet in inlets:
		var r := int(inlet.get("row", 1))
		if not (r in preferred_rows):
			preferred_rows.append(r)
	for r in range(gh):
		if not (r in preferred_rows):
			preferred_rows.append(r)
	for r in preferred_rows:
		for c in range(gw):
			if WandAssembly.can_place_module(_wand, source_inst.item_id, c, r, 0):
				return _place_bag_module_at(source_inst, c, r, 0)
	status_message.emit("回路槽位已满")
	return false


func _on_unload_all_pressed() -> void:
	if _wand == null:
		return
	var any_removed := false
	var asm := WandAssembly.ensure_assembly(_wand)
	var inlets: Array = asm.get("inlets", [])
	for i in range(inlets.size()):
		var b := WandAssembly.get_inlet_bottle(_wand, i)
		if b != null:
			WandAssembly.set_inlet_bottle(_wand, null, i)
			_return_item_to_inventory(b)
			any_removed = true
	var removed_mods := WandAssembly.remove_all_unlocked_modules(_wand)
	for m in removed_mods:
		var item_id := String(m.get("item_id", ""))
		if not item_id.is_empty():
			_return_item_to_inventory(ItemInstance.new(item_id, 1, 100.0))
			any_removed = true
	if any_removed:
		sfx_requested.emit("module_remove")
		status_message.emit("已卸下所有可拆药瓶与构件")
		_after_assembly_mutated()


# --- Drag & Click Flow ---

func _start_press_bag(entry: Dictionary, global_pos: Vector2) -> void:
	var inst: ItemInstance = entry.get("instance", null)
	if inst == null:
		return
	var kind := String(entry.get("kind", ""))
	_press_active = true
	_is_dragging = false
	_press_start_pos = global_pos
	_drag_source = "bag_bottle" if kind == "bottle" else "bag_module"
	_drag_instance = inst
	_drag_item_id = inst.item_id
	_drag_rot = 0
	_drag_orig_col = -1
	_drag_orig_row = -1
	_drag_orig_rot = 0
	_drag_orig_uid = ""
	_drag_orig_inlet = -1


func _start_press_grid_module(mod: Dictionary, global_pos: Vector2) -> void:
	if bool(mod.get("locked", false)):
		status_message.emit("内置构件不可移动或拆卸")
		return
	_press_active = true
	_is_dragging = false
	_press_start_pos = global_pos
	_drag_source = "grid_module"
	_drag_instance = null
	_drag_item_id = String(mod.get("item_id", ""))
	_drag_rot = int(mod.get("rot", 0))
	_drag_orig_col = int(mod.get("col", -1))
	_drag_orig_row = int(mod.get("row", -1))
	_drag_orig_rot = _drag_rot
	_drag_orig_uid = String(mod.get("uid", ""))
	_drag_orig_inlet = -1


func _start_press_inlet_bottle(inlet_idx: int, bottle: ItemInstance, global_pos: Vector2) -> void:
	if bottle == null:
		return
	_press_active = true
	_is_dragging = false
	_press_start_pos = global_pos
	_drag_source = "inlet_bottle"
	_drag_instance = bottle
	_drag_item_id = bottle.item_id
	_drag_rot = 0
	_drag_orig_col = -1
	_drag_orig_row = -1
	_drag_orig_rot = 0
	_drag_orig_uid = ""
	_drag_orig_inlet = inlet_idx


func _begin_visual_drag(mpos: Vector2) -> void:
	if (_drag_source == "bag_bottle" or _drag_source == "bag_module") and _guard_broken_insert():
		_cancel_drag()
		return
	_is_dragging = true
	_clear_hover_tooltip()
	if _drag_ghost != null:
		_drag_ghost.visible = true
		_drag_ghost.global_position = (mpos - _drag_ghost.size * 0.5).round()
		_drag_ghost.queue_redraw()
	_update_drop_hint_visibility(mpos)
	if _board != null:
		_board.queue_redraw()


func _handle_quick_click() -> void:
	var src := _drag_source
	var inst := _drag_instance
	var orig_col := _drag_orig_col
	var orig_row := _drag_orig_row
	var orig_inlet := _drag_orig_inlet
	_cancel_drag()

	match src:
		"bag_bottle":
			_smart_insert_bottle(inst)
		"bag_module":
			_smart_insert_module(inst)
		"grid_module":
			_try_rotate_grid_module(orig_col, orig_row)
		"inlet_bottle":
			_unload_bottle_from_inlet(orig_inlet)


func _finish_drag(mpos: Vector2) -> void:
	var src := _drag_source
	var inst := _drag_instance
	var rot := _drag_rot
	var orig_col := _drag_orig_col
	var orig_row := _drag_orig_row
	var orig_rot := _drag_orig_rot
	var orig_uid := _drag_orig_uid
	var orig_inlet := _drag_orig_inlet
	_cancel_drag()

	var over_left := _is_over_drop_zone(mpos)
	var hit_inlet := _board.hit_test_inlet_global(mpos) if _board != null else -1
	var hit_cell := _board.hit_test_cell_global(mpos) if _board != null else Vector2i(-1, -1)

	match src:
		"bag_bottle":
			if hit_inlet >= 0:
				_load_bottle_into_inlet(inst, hit_inlet)
		"inlet_bottle":
			if hit_inlet >= 0 and hit_inlet != orig_inlet:
				var other := WandAssembly.get_inlet_bottle(_wand, hit_inlet)
				WandAssembly.set_inlet_bottle(_wand, inst, hit_inlet)
				WandAssembly.set_inlet_bottle(_wand, other, orig_inlet)
				sfx_requested.emit("bottle_load")
				_after_assembly_mutated()
			elif over_left or hit_inlet < 0:
				_unload_bottle_from_inlet(orig_inlet)
		"bag_module":
			if hit_cell.x >= 0:
				_place_bag_module_at(inst, hit_cell.x, hit_cell.y, rot)
		"grid_module":
			if over_left or hit_cell.x < 0:
				_remove_grid_module_to_bag(orig_col, orig_row)
			elif hit_cell.x == orig_col and hit_cell.y == orig_row:
				if rot != orig_rot:
					WandAssembly.move_module(_wand, orig_uid, orig_col, orig_row, rot)
					sfx_requested.emit("module_rotate")
					_after_assembly_mutated()
			else:
				var target_mod := WandAssembly.get_module_at(_wand, hit_cell.x, hit_cell.y)
				if target_mod.is_empty():
					if WandAssembly.move_module(_wand, orig_uid, hit_cell.x, hit_cell.y, rot):
						sfx_requested.emit("module_snap")
						_after_assembly_mutated()
				elif bool(target_mod.get("locked", false)):
					status_message.emit("内置构件不可替换")
				else:
					# Swap two unlocked modules cleanly
					var target_uid := String(target_mod.get("uid", ""))
					var target_rot := int(target_mod.get("rot", 0))
					var asm := WandAssembly.ensure_assembly(_wand)
					var modules: Array = asm.get("modules", [])
					for m in modules:
						if not (m is Dictionary):
							continue
						var uid := String(m.get("uid", ""))
						if uid == orig_uid:
							m["col"] = hit_cell.x
							m["row"] = hit_cell.y
							m["rot"] = posmod(rot, 4)
						elif uid == target_uid:
							m["col"] = orig_col
							m["row"] = orig_row
							m["rot"] = target_rot
					sfx_requested.emit("module_snap")
					_after_assembly_mutated()


func _cancel_drag() -> void:
	_press_active = false
	_is_dragging = false
	_drag_source = ""
	_drag_instance = null
	_drag_item_id = ""
	_drag_rot = 0
	_drag_orig_col = -1
	_drag_orig_row = -1
	_drag_orig_rot = 0
	_drag_orig_uid = ""
	_drag_orig_inlet = -1
	if _drag_ghost != null:
		_drag_ghost.visible = false
	if _drop_hint_panel != null:
		_drop_hint_panel.visible = false
	if _board != null:
		_board.queue_redraw()


func _is_over_drop_zone(mpos: Vector2) -> bool:
	if _left_panel != null and _left_panel.visible:
		return _left_panel.get_global_rect().has_point(mpos)
	if external_drop_zone != null and external_drop_zone.is_visible_in_tree():
		return external_drop_zone.get_global_rect().has_point(mpos)
	return false


func _update_drop_hint_visibility(mpos: Vector2) -> void:
	if _drop_hint_panel == null:
		return
	if _left_panel == null or not _left_panel.visible:
		_drop_hint_panel.visible = false
		return
	var can_uninstall := _is_dragging and (_drag_source == "grid_module" or _drag_source == "inlet_bottle")
	_drop_hint_panel.visible = can_uninstall
	if can_uninstall:
		var over := _is_over_drop_zone(mpos)
		var bg := Color("#b7e8d0") if over else Color("#e6dec9")
		var accent := COL_STATUS_MINT if over else Color(0.0, 0.0, 0.0, 0.0)
		_drop_hint_panel.add_theme_stylebox_override("panel", _UIPanelStyle.recessed_slot_box(bg, 8, 4, 2, 2, accent))


func _on_backdrop_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed and not _is_dragging:
			var mpos := get_viewport().get_mouse_position()
			if _main_frame == null or not _main_frame.get_global_rect().has_point(mpos):
				close_panel()
				closed.emit()


# --- Tooltips & Formatting Helpers ---

func _clear_hover_tooltip() -> void:
	_hovered_readout = null
	_hovered_bag_entry = {}
	_hovered_grid_cell = Vector2i(-1, -1)
	_hovered_inlet_idx = -1
	if _item_tooltip != null:
		_item_tooltip.hide_tooltip()


func _update_tooltip() -> void:
	if _item_tooltip == null or _is_dragging or _ext_drag_active or not visible or _wand == null:
		if _item_tooltip != null:
			_item_tooltip.hide_tooltip()
		return
	var info := {}
	if _hovered_readout == _props_panel and _props_panel.visible:
		info = {"title": _props_title_lbl.text, "property_entries": ItemInstance.describe_component_entries(_wand.get_contents_unit_effects())}
	elif _hovered_readout == _val_dose_lbl.get_parent():
		info = {"title": "每次施法消耗液体 · " + _val_dose_lbl.text}
	elif _hovered_readout == _val_pattern_lbl.get_parent():
		info = {"title": _val_pattern_lbl.text}
	elif not _hovered_bag_entry.is_empty():
		var inst: ItemInstance = _hovered_bag_entry.get("instance", null)
		var kind := String(_hovered_bag_entry.get("kind", ""))
		if inst != null:
			info = _build_bag_item_tooltip(inst, kind)
	elif _hovered_inlet_idx >= 0:
		var bottle := WandAssembly.get_inlet_bottle(_wand, _hovered_inlet_idx)
		if bottle != null:
			info = _build_bottle_tooltip(bottle, "单击或拖出卸下 · 拖至其他弹匣交换")
		else:
			info = {
				"title": "弹匣入口",
				"body": "将装有药液的容器拖入此处，或单击左侧药瓶快速装填。",
				"accent": COL_BRASS_HI,
			}
	elif _hovered_grid_cell.x >= 0:
		var mod := WandAssembly.get_module_at(_wand, _hovered_grid_cell.x, _hovered_grid_cell.y)
		if not mod.is_empty():
			info = _build_placed_module_tooltip(mod)

	if info.is_empty():
		_item_tooltip.hide_tooltip()
		return
	var cursor := get_viewport().get_mouse_position() if is_inside_tree() else Vector2.ZERO
	_item_tooltip.show_info(info, true, cursor)


func _build_bag_item_tooltip(inst: ItemInstance, kind: String) -> Dictionary:
	if kind == "bottle":
		return _build_bottle_tooltip(inst, "拖拽装配 / 单击快装")
	return build_module_tooltip(inst.item_id, inst.count)


# The altar previews a possible reward, without inventory or assembly actions.
static func build_module_tooltip(item_id: String, held_count: int = 0) -> Dictionary:
	var def := ItemDatabase.get_item(item_id)
	var item_name := def.display_name if def != null else item_id
	var mass := def.mass_kg if def != null else 0.0
	var ports := _get_ui_rotated_ports(item_id, 0)
	var spec := _get_ui_module_spec(item_id)
	var form := String(spec.get("form", ""))
	var lines: PackedStringArray = [
		"单件质量：%.2f kg" % mass + ("（持有 ×%d）" % held_count if held_count > 0 else ""),
		"默认接口：%s" % _format_ports(ports),
	]
	var coupler_line := _format_coupler_ports(spec, 0)
	if not coupler_line.is_empty():
		lines.append(coupler_line)
	if not form.is_empty():
		lines.append("发射形态：%s" % WandAssembly.get_form_label(form))
	if def != null and not def.description.is_empty():
		lines.insert(0, def.description)
	if held_count > 0:
		lines.append("拖拽装配 / 单击快装（拖拽中按 R 或右键旋转）")
	else:
		item_name += " · " + String(_ModuleCatalog.RARITY_LABELS[_ModuleCatalog.get_rarity(item_id)])
	return {
		"title": item_name,
		"summary": def.description if def != null else "",
		"body": "\n".join(lines),
		"accent": _get_ui_rarity_color(item_id, COL_BRASS_HI),
	}


func _build_bottle_tooltip(bottle: ItemInstance, hint: String) -> Dictionary:
	var def := bottle.get_def()
	var bname := def.display_name if def != null else bottle.item_id
	var units := bottle.get_contents_total_units()
	var cap := bottle.get_container_capacity()
	var contents_line := "液量：%s / %s 份" % [ItemInstance.format_units(units), ItemInstance.format_units(cap)]
	if units > 0.0001:
		contents_line += "（%s）" % bottle.get_liquid_name()
	else:
		contents_line += "（空瓶）"
	var lines: PackedStringArray = [
		"总重：%.2f kg" % bottle.get_total_mass(),
		contents_line,
		hint,
	]
	return {
		"title": bname,
		"property_entries": ItemInstance.describe_component_entries(bottle.get_contents_unit_effects()),
		"body": "\n".join(lines),
		"accent": _get_bottle_dominant_color(bottle),
	}


func _build_placed_module_tooltip(mod: Dictionary) -> Dictionary:
	var item_id := String(mod.get("item_id", ""))
	var rot := int(mod.get("rot", 0))
	var locked := bool(mod.get("locked", false))
	var def := ItemDatabase.get_item(item_id)
	var mname := def.display_name if def != null else item_id
	var mass := def.mass_kg if def != null else 0.0
	var ports := _get_ui_rotated_ports(item_id, rot)
	var spec := _get_ui_module_spec(item_id)
	var form := String(spec.get("form", ""))
	var lines: PackedStringArray = [
		"质量：%s" % ("内置（不计额外装配重）" if locked else ("%.2f kg" % mass)),
		"当前接口：%s" % _format_ports(ports),
	]
	var coupler_line := _format_coupler_ports(spec, rot)
	if not coupler_line.is_empty():
		lines.append(coupler_line)
	if not form.is_empty():
		lines.append("发射形态：%s" % WandAssembly.get_form_label(form))
	if def != null and not def.description.is_empty():
		lines.insert(0, def.description)
	lines.append("内置构件（不可拆卸）" if locked else "单击/R旋转 · 拖出卸下")
	return {
		"title": ("%s [内置]" % mname) if locked else mname,
		"body": "\n".join(lines),
		"accent": COL_BRASS_HI if locked else _get_ui_rarity_color(item_id, _UIPanelStyle.MINT),
	}


static func _get_ui_module_spec(item_id: String) -> Dictionary:
	return _ModuleCatalog.get_module_spec(item_id)


static func _get_ui_rotated_ports(item_id: String, rot: int) -> Array[int]:
	return WandAssembly.get_rotated_ports(item_id, rot)


static func _get_ui_module_color(item_id: String, rarity: String) -> Color:
	var def := ItemDatabase.get_item(item_id)
	if def != null:
		return def.color
	for entry in _ModuleCatalog.get_item_entries():
		if String(entry.get("id", "")) == item_id and entry.has("color"):
			return entry["color"]
	return _ModuleCatalog.RARITY_COLORS.get(rarity, COL_BRASS_HI)


static func _get_ui_rarity_color(item_id: String, fallback: Color) -> Color:
	if not _ModuleCatalog.is_valid_module(item_id):
		return fallback
	var rarity := _ModuleCatalog.get_rarity(item_id)
	return _ModuleCatalog.RARITY_COLORS.get(rarity, fallback)


static func _format_coupler_ports(spec: Dictionary, rot: int) -> String:
	if String(spec.get("category", "")) != _ModuleCatalog.CAT_COUPLER:
		return ""
	var coupler_cfg: Dictionary = spec.get("coupler", {})
	if coupler_cfg.is_empty():
		return ""
	var parts: PackedStringArray = []
	if coupler_cfg.has("payload_dirs"):
		var pdirs: Dictionary = coupler_cfg["payload_dirs"]
		for raw_dir in pdirs:
			var rdir := WandAssembly.rotate_dir(int(raw_dir), rot)
			var mode := String(pdirs[raw_dir])
			var mlabel := "命中" if mode == "on_hit" else ("消散" if mode == "on_expire" else "滴落")
			parts.append("%s（%s）" % [String(PORT_DIR_NAMES.get(rdir, "?")), mlabel])
	elif coupler_cfg.has("payload_dir"):
		var rdir := WandAssembly.rotate_dir(int(coupler_cfg["payload_dir"]), rot)
		var mode := String(coupler_cfg.get("mode", "on_hit"))
		var mlabel := "命中" if mode == "on_hit" else ("消散" if mode == "on_expire" else "滴落")
		parts.append("%s（%s）" % [String(PORT_DIR_NAMES.get(rdir, "?")), mlabel])
	elif coupler_cfg.has("builtin_effects"):
		return "内置触发，无需另接药液"
	if parts.is_empty():
		return ""
	return "内封入口：%s" % " / ".join(parts)


static func _format_ports(ports: Array[int]) -> String:
	var names: PackedStringArray = []
	for p in ports:
		names.append(String(PORT_DIR_NAMES.get(p, "?")))
	return " / ".join(names)


static func _get_bottle_dominant_color(bottle: ItemInstance) -> Color:
	if bottle == null or bottle.get_contents_total_units() <= 0.0001:
		return Color("#8ea0ad")
	var pal := LiquidNamer.get_visual_palette(bottle.get_contents_unit_effects())
	var col: Color = pal.get("primary", WandAssembly.FALLBACK_LIQUID_COLOR)
	col.a = 1.0
	return col


static func _short_liquid_name(bottle: ItemInstance) -> String:
	if bottle == null or bottle.get_contents_total_units() <= 0.0001:
		return "空瓶"
	var liq_name := bottle.get_liquid_name("zh_CN")
	return liq_name if not liq_name.is_empty() else "炼金溶液"


# --- Shared Procedural Pipe Renderer ---

static func _snap_rect(r: Rect2) -> Rect2:
	return Rect2(r.position.snapped(Vector2(PX, PX)), r.size.snapped(Vector2(PX, PX)))


static func draw_pipe_module(
	canvas: CanvasItem,
	rect: Rect2,
	item_id: String,
	rot: int,
	is_lit: bool,
	is_structural: bool,
	liquid_color: Color,
	flow_phase: float,
	locked: bool,
	alpha: float = 1.0
) -> void:
	var ports := _get_ui_rotated_ports(item_id, rot)
	if ports.is_empty():
		return
	var r := _snap_rect(rect)
	var c := r.get_center().snapped(Vector2(PX, PX))
	var s := snappedf(minf(r.size.x, r.size.y), PX * 2.0)
	var half := s * 0.5
	var arm_thick := maxf(8.0, snappedf(s * 0.32, PX * 2.0))
	var outer_thick := arm_thick + PX * 2.0
	var fluid_thick := maxf(4.0, snappedf(arm_thick * 0.56, PX * 2.0))
	var flange_len := maxf(6.0, snappedf(s * 0.14, PX))
	var flange_w := snappedf(outer_thick + 6.0, PX * 2.0)

	var col_casing := Color(COL_PIPE_CASING, alpha)
	var col_casing_hi := Color(COL_PIPE_CASING_HI, alpha)
	var col_glass := Color(COL_PIPE_GLASS, alpha)
	var col_glass_hi := Color(COL_PIPE_GLASS_HI, 0.72 * alpha)
	var col_brass := Color(COL_BRASS, alpha)
	var col_brass_hi := Color(COL_BRASS_HI, alpha)
	var col_brass_dark := Color(COL_BRASS_DARK, alpha)

	# 1. Muted slate-steel outer casing for center hub + each port arm (2px pixel grid)
	var hub_outer := _snap_rect(Rect2(c - Vector2.ONE * (outer_thick * 0.5), Vector2.ONE * outer_thick))
	canvas.draw_rect(hub_outer, col_casing)
	canvas.draw_rect(Rect2(hub_outer.position, Vector2(hub_outer.size.x, PX)), col_casing_hi)
	for p in ports:
		var arm := _port_arm_rect(c, half, p, outer_thick, PX)
		canvas.draw_rect(arm, col_casing)
		if p == WandAssembly.DIR_LEFT or p == WandAssembly.DIR_RIGHT:
			canvas.draw_rect(Rect2(arm.position, Vector2(arm.size.x, PX)), col_casing_hi)
		else:
			canvas.draw_rect(Rect2(arm.position, Vector2(PX, arm.size.y)), col_casing_hi)

	# 2. Glass tube body
	var hub_inner := _snap_rect(Rect2(c - Vector2.ONE * (arm_thick * 0.5), Vector2.ONE * arm_thick))
	canvas.draw_rect(hub_inner, col_glass)
	for p in ports:
		var arm := _port_arm_rect(c, half, p, arm_thick, snappedf(flange_len * 0.5, PX))
		canvas.draw_rect(arm, col_glass)

	# Subtle glass specular highlight strip (2px pixel grid)
	var hi_hub := Rect2(hub_inner.position + Vector2(PX, PX), Vector2(maxf(PX, hub_inner.size.x - PX * 2.0), PX))
	canvas.draw_rect(hi_hub, col_glass_hi)

	# 3. Fluid core (active glowing flow OR translucent structural pixel guide)
	if is_lit:
		var glow_col := Color(liquid_color, 0.92 * alpha)
		var bright_col := Color(liquid_color.lightened(0.42), 0.95 * alpha)
		var hub_f := _snap_rect(Rect2(c - Vector2.ONE * (fluid_thick * 0.5), Vector2.ONE * fluid_thick))
		canvas.draw_rect(hub_f, glow_col)
		for p in ports:
			var arm_f := _port_arm_rect(c, half, p, fluid_thick, snappedf(flange_len * 0.4, PX))
			canvas.draw_rect(arm_f, glow_col)
			# Animated moving pixel bead along each connected arm
			var dir_vec := _dir_to_vec2(p)
			var bead_t := fmod(flow_phase * 0.9 + float(p) * 0.23, 1.0)
			var bead_pos := (c + dir_vec * lerpf(PX, half - flange_len, bead_t)).snapped(Vector2(PX, PX))
			var bead_sz := maxf(4.0, snappedf(fluid_thick * 0.45, PX))
			canvas.draw_rect(_snap_rect(Rect2(bead_pos - Vector2.ONE * (bead_sz * 0.5), Vector2.ONE * bead_sz)), bright_col)
		# Center pulse pixel bead
		var pulse := 0.7 + 0.3 * sin(flow_phase * 4.2)
		var core_sz := maxf(4.0, snappedf(fluid_thick * 0.52 * pulse, PX))
		canvas.draw_rect(_snap_rect(Rect2(c - Vector2.ONE * (core_sz * 0.5), Vector2.ONE * core_sz)), bright_col)
	elif is_structural:
		var guide_col := Color(0.26, 0.64, 0.72, 0.42 * alpha)
		canvas.draw_rect(Rect2(c - Vector2(PX, PX), Vector2(4.0, 4.0)), guide_col)
		for p in ports:
			var dir_vec := _dir_to_vec2(p)
			for step in [0.35, 0.68]:
				var pt: Vector2 = (c + dir_vec * ((half - flange_len * 0.6) * float(step))).snapped(Vector2(PX, PX))
				canvas.draw_rect(Rect2(pt - Vector2(PX, PX), Vector2(4.0, 4.0)), guide_col)

	# 4. Brass pixel end-flanges on every port edge (no heavy dark outer stroke)
	for p in ports:
		var fl := _port_flange_rect(c, half, p, flange_len, flange_w)
		canvas.draw_rect(fl, col_brass)
		if p == WandAssembly.DIR_UP or p == WandAssembly.DIR_DOWN:
			canvas.draw_rect(Rect2(fl.position, Vector2(fl.size.x, PX)), col_brass_hi)
			canvas.draw_rect(Rect2(fl.position.x, fl.end.y - PX, fl.size.x, PX), col_brass_dark)
		else:
			canvas.draw_rect(Rect2(fl.position, Vector2(PX, fl.size.y)), col_brass_hi)
			canvas.draw_rect(Rect2(fl.end.x - PX, fl.position.y, PX, fl.size.y), col_brass_dark)

	# 4.5. Nozzle shaping emblems (distinct per nozzle type, oriented with module rotation)
	if item_id == "nozzle_lob" or item_id == "nozzle_spray" or item_id == "nozzle_jet" or item_id == "nozzle_nova" or item_id == "nozzle_orb":
		_draw_nozzle_emblem(canvas, c, s, item_id, rot, is_lit, liquid_color, flow_phase, alpha)

	# 4.6. Extended catalog modules: coupler payload port markers + centered rarity-framed emblem badge
	var catalog_specs := _ModuleCatalog.get_module_specs()
	if catalog_specs.has(item_id):
		_draw_catalog_module_overlay(
			canvas,
			c,
			s,
			half,
			flange_len,
			arm_thick,
			item_id,
			catalog_specs[item_id] as Dictionary,
			rot,
			is_lit,
			flow_phase,
			alpha
		)

	# 5. Locked built-in roguelike quirk rivets & tiny pixel lock mark
	if locked:
		var inset := 8.0
		var corners := [
			(r.position + Vector2(inset, inset)).snapped(Vector2(PX, PX)),
			Vector2(r.end.x - inset - 4.0, r.position.y + inset).snapped(Vector2(PX, PX)),
			Vector2(r.position.x + inset, r.end.y - inset - 4.0).snapped(Vector2(PX, PX)),
			(r.end - Vector2(inset + 4.0, inset + 4.0)).snapped(Vector2(PX, PX)),
		]
		for pt in corners:
			canvas.draw_rect(Rect2(pt, Vector2(4.0, 4.0)), col_brass_dark)
			canvas.draw_rect(Rect2(pt, Vector2(2.0, 2.0)), col_brass_hi)
		# Tiny pixel lock mark at bottom-right (2px grid)
		var lx := snappedf(r.end.x - 16.0, PX)
		var ly := snappedf(r.end.y - 16.0, PX)
		canvas.draw_rect(Rect2(lx + 2.0, ly, 6.0, 4.0), col_casing)
		canvas.draw_rect(Rect2(lx + 4.0, ly + 2.0, 2.0, 2.0), Color(COL_CELL_WELL, alpha))
		canvas.draw_rect(Rect2(lx, ly + 4.0, 10.0, 8.0), col_brass)
		canvas.draw_rect(Rect2(lx, ly + 4.0, 10.0, 2.0), col_brass_hi)
		canvas.draw_rect(Rect2(lx + 4.0, ly + 6.0, 2.0, 4.0), col_casing)


static func _draw_local_rect(
	canvas: CanvasItem,
	center: Vector2,
	fwd: Vector2,
	perp: Vector2,
	u0: float,
	v0: float,
	u1: float,
	v1: float,
	col: Color
) -> void:
	var p1 := center + fwd * u0 + perp * v0
	var p2 := center + fwd * u1 + perp * v1
	var min_p := Vector2(minf(p1.x, p2.x), minf(p1.y, p2.y))
	var max_p := Vector2(maxf(p1.x, p2.x), maxf(p1.y, p2.y))
	canvas.draw_rect(_snap_rect(Rect2(min_p, max_p - min_p)), col)


static func _draw_nozzle_emblem(
	canvas: CanvasItem,
	c: Vector2,
	s: float,
	item_id: String,
	rot: int,
	is_lit: bool,
	liquid_color: Color,
	flow_phase: float,
	alpha: float
) -> void:
	var fwd := _dir_to_vec2(WandAssembly.rotate_dir(WandAssembly.DIR_RIGHT, rot))
	var perp := _dir_to_vec2(WandAssembly.rotate_dir(WandAssembly.DIR_UP, rot))
	var k := maxf(PX, snappedf(s * 0.055, PX))

	match item_id:
		"nozzle_lob":
			# Warm bronze/stone parabolic mortar bowl + arcing trajectory dots
			var col_dark := Color("#5c3d22", alpha)
			var col_mid := Color("#b5814b", alpha)
			var col_hi := Color("#ecc38a", alpha)
			var col_arc := Color(liquid_color.lightened(0.35), 0.96 * alpha) if is_lit else Color("#f4e2c2", 0.92 * alpha)
			# Mortar collar housing around hub
			_draw_local_rect(canvas, c, fwd, perp, -3.5 * k, -3.5 * k, 3.5 * k, 1.5 * k, col_dark)
			_draw_local_rect(canvas, c, fwd, perp, -3.0 * k, -3.0 * k, 3.0 * k, 1.0 * k, col_mid)
			# Flared mortar bowl rim (raised lips on left/right, recessed cradle in center)
			_draw_local_rect(canvas, c, fwd, perp, -3.5 * k, 0.5 * k, -2.0 * k, 2.0 * k, col_hi)
			_draw_local_rect(canvas, c, fwd, perp, 2.0 * k, 0.5 * k, 3.5 * k, 2.0 * k, col_hi)
			_draw_local_rect(canvas, c, fwd, perp, -2.0 * k, -1.5 * k, 2.0 * k, 0.5 * k, col_dark)
			_draw_local_rect(canvas, c, fwd, perp, -1.5 * k, -1.0 * k, 1.5 * k, 0.0, col_arc)
			# Parabolic arc dots above the bowl
			var arc_pts: Array[Vector2] = [
				Vector2(-3.0, 2.8),
				Vector2(-1.5, 4.2),
				Vector2(0.0, 4.8),
				Vector2(1.5, 4.2),
				Vector2(3.0, 2.8),
			]
			var pulse_idx := int(floorf(flow_phase * 4.0)) % arc_pts.size()
			for i in range(arc_pts.size()):
				var pt := arc_pts[i]
				var r_dot := 0.85 * k if (i == 2 or (is_lit and i == pulse_idx)) else 0.55 * k
				var dot_c := col_arc if (i == 2 or not is_lit or i == pulse_idx) else Color(col_arc, 0.62 * alpha)
				_draw_local_rect(canvas, c, fwd, perp, pt.x * k - r_dot, pt.y * k - r_dot, pt.x * k + r_dot, pt.y * k + r_dot, dot_c)

		"nozzle_spray":
			# Misty cyan-silver flared fan diffuser + mist droplets fanning along fwd
			var col_dark := Color("#42646e", alpha)
			var col_mid := Color("#7ab9c4", alpha)
			var col_hi := Color("#daf4f7", alpha)
			var col_mist := Color(liquid_color.lightened(0.42), 0.95 * alpha) if is_lit else Color("#dcf7fa", 0.90 * alpha)
			# Narrow throat + flared bell diffuser
			_draw_local_rect(canvas, c, fwd, perp, -3.5 * k, -2.5 * k, -1.0 * k, 2.5 * k, col_dark)
			_draw_local_rect(canvas, c, fwd, perp, -3.0 * k, -2.0 * k, -1.0 * k, 2.0 * k, col_mid)
			_draw_local_rect(canvas, c, fwd, perp, -1.0 * k, -3.5 * k, 0.8 * k, 3.5 * k, col_dark)
			_draw_local_rect(canvas, c, fwd, perp, -0.5 * k, -3.0 * k, 0.8 * k, 3.0 * k, col_mid)
			_draw_local_rect(canvas, c, fwd, perp, 0.8 * k, -4.5 * k, 2.2 * k, 4.5 * k, col_dark)
			_draw_local_rect(canvas, c, fwd, perp, 1.0 * k, -4.0 * k, 2.0 * k, 4.0 * k, col_hi)
			# Inner highlight stripe
			_draw_local_rect(canvas, c, fwd, perp, -2.5 * k, -0.6 * k, 1.5 * k, 0.6 * k, col_mist)
			# Fan mist droplets ahead of mouth
			var drift := (sin(flow_phase * 5.0) * 0.35 * k) if is_lit else 0.0
			var drops: Array[Vector2] = [
				Vector2(3.2, -3.6),
				Vector2(4.4, -1.8),
				Vector2(3.6, 0.0),
				Vector2(4.4, 1.8),
				Vector2(3.2, 3.6),
			]
			for pt in drops:
				var u := pt.x * k + drift
				var v := pt.y * k
				_draw_local_rect(canvas, c, fwd, perp, u - 0.55 * k, v - 0.55 * k, u + 0.55 * k, v + 0.55 * k, col_mist)

		"nozzle_jet":
			# Brass/gold-slate pressurized stepped fins + narrow lance nozzle + bright axial jet
			var col_dark := Color("#544b2e", alpha)
			var col_mid := Color("#c6a64c", alpha)
			var col_hi := Color("#f7e49c", alpha)
			var col_beam := Color(liquid_color.lightened(0.48), 0.98 * alpha) if is_lit else Color("#fff4c4", 0.92 * alpha)
			# Twin pressure fins
			_draw_local_rect(canvas, c, fwd, perp, -3.8 * k, -4.4 * k, -2.2 * k, 4.4 * k, col_dark)
			_draw_local_rect(canvas, c, fwd, perp, -3.4 * k, -4.0 * k, -2.6 * k, 4.0 * k, col_mid)
			_draw_local_rect(canvas, c, fwd, perp, -1.6 * k, -4.0 * k, 0.0, 4.0 * k, col_dark)
			_draw_local_rect(canvas, c, fwd, perp, -1.2 * k, -3.5 * k, -0.4 * k, 3.5 * k, col_hi)
			# Tapered lance barrel
			_draw_local_rect(canvas, c, fwd, perp, 0.0, -2.2 * k, 2.4 * k, 2.2 * k, col_dark)
			_draw_local_rect(canvas, c, fwd, perp, 0.2 * k, -1.7 * k, 2.2 * k, 1.7 * k, col_mid)
			_draw_local_rect(canvas, c, fwd, perp, 2.4 * k, -1.2 * k, 4.2 * k, 1.2 * k, col_dark)
			_draw_local_rect(canvas, c, fwd, perp, 2.4 * k, -0.8 * k, 4.0 * k, 0.8 * k, col_hi)
			# High-pressure axial core beam
			var tip_end := 5.0 * k if is_lit else 4.5 * k
			_draw_local_rect(canvas, c, fwd, perp, -2.6 * k, -0.55 * k, tip_end, 0.55 * k, col_beam)

		"nozzle_nova":
			# Pale mint/lavender concentric ring emitter with 4 cardinal vapor vents
			var col_dark := Color("#466369", alpha)
			var col_mint := Color("#8ec7be", alpha)
			var col_lav := Color("#d0c7eb", alpha)
			var col_core := Color(liquid_color.lightened(0.40), 0.96 * alpha) if is_lit else Color("#ebfaf7", 0.92 * alpha)
			var pulse_r := (0.3 * sin(flow_phase * 4.5) * k) if is_lit else 0.0
			var ro := 4.4 * k + pulse_r
			var ri := 2.4 * k
			var t := 0.9 * k
			# Outer concentric segmented ring (4 cardinal bars)
			_draw_local_rect(canvas, c, fwd, perp, -2.2 * k, ro - t, 2.2 * k, ro, col_lav)
			_draw_local_rect(canvas, c, fwd, perp, -2.2 * k, -ro, 2.2 * k, -ro + t, col_lav)
			_draw_local_rect(canvas, c, fwd, perp, ro - t, -2.2 * k, ro, 2.2 * k, col_lav)
			_draw_local_rect(canvas, c, fwd, perp, -ro, -2.2 * k, -ro + t, 2.2 * k, col_lav)
			# 4 diagonal vapor vent pips
			var diag := 3.3 * k + pulse_r * 0.7
			for sx in [-1.0, 1.0]:
				for sy in [-1.0, 1.0]:
					_draw_local_rect(canvas, c, fwd, perp, sx * diag - 0.5 * k, sy * diag - 0.5 * k, sx * diag + 0.5 * k, sy * diag + 0.5 * k, col_core)
			# Inner emitter ring frame + glowing core
			_draw_local_rect(canvas, c, fwd, perp, -ri, -ri, ri, ri, col_dark)
			_draw_local_rect(canvas, c, fwd, perp, -ri + 0.5 * k, -ri + 0.5 * k, ri - 0.5 * k, ri - 0.5 * k, col_mint)
			_draw_local_rect(canvas, c, fwd, perp, -1.0 * k, -1.0 * k, 1.0 * k, 1.0 * k, col_core)

		"nozzle_orb":
			# Floating suspension cradle with hovering liquid orb
			var col_dark := Color("#3d4a6e", alpha)
			var col_frame := Color("#7d95cf", alpha)
			var col_halo := Color("#b7c8f5", alpha)
			var col_core := Color(liquid_color.lightened(0.35), 0.96 * alpha) if is_lit else Color("#dbe6ff", 0.92 * alpha)
			var bob := (0.45 * sin(flow_phase * 3.8) * k) if is_lit else 0.0
			# Two curved suspension prongs (top & bottom arcs)
			_draw_local_rect(canvas, c, fwd, perp, -3.2 * k, 3.3 * k, 3.2 * k, 4.3 * k, col_dark)
			_draw_local_rect(canvas, c, fwd, perp, -2.6 * k, 3.5 * k, 2.6 * k, 4.1 * k, col_frame)
			_draw_local_rect(canvas, c, fwd, perp, -3.2 * k, -4.3 * k, 3.2 * k, -3.3 * k, col_dark)
			_draw_local_rect(canvas, c, fwd, perp, -2.6 * k, -4.1 * k, 2.6 * k, -3.5 * k, col_frame)
			# Hovering orb core + bright highlight
			_draw_local_rect(canvas, c, fwd, perp, -2.2 * k, -2.2 * k + bob, 2.2 * k, 2.2 * k + bob, col_dark)
			_draw_local_rect(canvas, c, fwd, perp, -1.7 * k, -1.7 * k + bob, 1.7 * k, 1.7 * k + bob, col_halo)
			_draw_local_rect(canvas, c, fwd, perp, -1.1 * k, -1.1 * k + bob, 1.1 * k, 1.1 * k + bob, col_core)


static func _draw_catalog_module_overlay(
	canvas: CanvasItem,
	c: Vector2,
	s: float,
	half: float,
	flange_len: float,
	arm_thick: float,
	item_id: String,
	spec: Dictionary,
	rot: int,
	is_lit: bool,
	flow_phase: float,
	alpha: float
) -> void:
	var rarity := String(spec.get("rarity", _ModuleCatalog.RARITY_COMMON))
	var category := String(spec.get("category", _ModuleCatalog.CAT_CONDITIONER))
	var emblem := String(spec.get("emblem", ""))
	var mod_col := _get_ui_module_color(item_id, rarity)

	# 1. Coupler payload input indicators (inward pixel arrows + glowing port collars)
	if category == _ModuleCatalog.CAT_COUPLER:
		var coupler_cfg: Dictionary = spec.get("coupler", {})
		if coupler_cfg.has("payload_dirs"):
			var pdirs: Dictionary = coupler_cfg["payload_dirs"]
			for raw_dir in pdirs:
				var p_dir := WandAssembly.rotate_dir(int(raw_dir), rot)
				_draw_coupler_port_indicator(canvas, c, half, flange_len, arm_thick, p_dir, String(pdirs[raw_dir]), is_lit, flow_phase, alpha)
		elif coupler_cfg.has("payload_dir"):
			var p_dir := WandAssembly.rotate_dir(int(coupler_cfg["payload_dir"]), rot)
			var mode := String(coupler_cfg.get("mode", "on_hit"))
			_draw_coupler_port_indicator(canvas, c, half, flange_len, arm_thick, p_dir, mode, is_lit, flow_phase, alpha)
		elif coupler_cfg.has("builtin_effects"):
			# Self-contained coupler (e.g. mod_flame_core): ember glow collar around center hub
			var pulse := 0.72 + 0.28 * sin(flow_phase * 5.0) if is_lit else 0.85
			var ring_sz := snappedf(arm_thick + PX * 5.0, PX * 2.0)
			var ring_r := _snap_rect(Rect2(c - Vector2.ONE * (ring_sz * 0.5), Vector2.ONE * ring_sz))
			var ember_col := Color("#ff8c38", pulse * alpha)
			canvas.draw_rect(Rect2(ring_r.position, Vector2(ring_r.size.x, PX)), ember_col)
			canvas.draw_rect(Rect2(ring_r.position.x, ring_r.end.y - PX, ring_r.size.x, PX), ember_col)
			canvas.draw_rect(Rect2(ring_r.position, Vector2(PX, ring_r.size.y)), ember_col)
			canvas.draw_rect(Rect2(ring_r.end.x - PX, ring_r.position.y, PX, ring_r.size.y), ember_col)

	# 2. Centered crisp emblem badge with subtle rarity-tinted pixel frame
	if emblem.is_empty():
		return
	var font: Font = (canvas as Control).get_theme_default_font() if canvas is Control else ThemeDB.fallback_font
	if font == null:
		return
	var font_sz := 11
	if emblem.length() >= 4:
		font_sz = 9
	elif emblem.length() == 3:
		font_sz = 10
	if s < 74.0:
		font_sz = maxi(8, font_sz - 1)

	var max_bw := maxf(22.0, s - 12.0)
	var max_inner_w := maxf(8.0, max_bw - PX * 4.0)
	var tsz := font.get_string_size(emblem, HORIZONTAL_ALIGNMENT_LEFT, -1, font_sz)
	while font_sz > 6 and tsz.x > max_inner_w:
		font_sz -= 1
		tsz = font.get_string_size(emblem, HORIZONTAL_ALIGNMENT_LEFT, -1, font_sz)
	var pad_x := 6.0 if emblem.length() <= 2 else 5.0
	var min_w := 18.0 if emblem.length() == 1 else 22.0
	var bw := clampf(snappedf(tsz.x + pad_x * 2.0, PX), min_w, max_bw)
	var bh := 16.0 if font_sz >= 10 else 14.0
	var badge := _snap_rect(Rect2(c - Vector2(bw * 0.5, bh * 0.5), Vector2(bw, bh)))

	var frame_col: Color
	match rarity:
		_ModuleCatalog.RARITY_RARE:
			frame_col = Color("#f5b83d", alpha)
		_ModuleCatalog.RARITY_UNCOMMON:
			frame_col = Color("#4be08a", alpha)
		_ModuleCatalog.RARITY_CRAFTABLE:
			frame_col = Color("#7ab8c8", alpha)
		_:
			frame_col = Color(mod_col.lerp(Color("#8c9aa8"), 0.45), alpha)

	var bg_col := Color("#232b34", 0.92 * alpha)
	var accent_hi := Color(mod_col.lightened(0.32 if is_lit else 0.16), (0.95 if is_lit else 0.72) * alpha)
	var text_col := Color(mod_col.lightened(0.68) if is_lit else mod_col.lightened(0.50).lerp(Color("#f4f1e6"), 0.55), alpha)

	# Outer 2px rarity frame + dark backing + subtle top inner accent
	canvas.draw_rect(badge, frame_col)
	var inner := Rect2(badge.position + Vector2(PX, PX), Vector2(maxf(PX, badge.size.x - PX * 2.0), maxf(PX, badge.size.y - PX * 2.0)))
	canvas.draw_rect(inner, bg_col)
	canvas.draw_rect(Rect2(inner.position, Vector2(inner.size.x, PX)), accent_hi)

	# Center text horizontally & vertically inside the badge
	var ascent := font.get_ascent(font_sz)
	var descent := font.get_descent(font_sz)
	var tx := roundf(badge.position.x + (badge.size.x - tsz.x) * 0.5)
	var ty := roundf(badge.position.y + (badge.size.y + ascent - descent) * 0.5)
	canvas.draw_string(font, Vector2(tx, ty), emblem, HORIZONTAL_ALIGNMENT_LEFT, -1, font_sz, text_col)


static func _draw_coupler_port_indicator(
	canvas: CanvasItem,
	c: Vector2,
	half: float,
	flange_len: float,
	arm_thick: float,
	p_dir: int,
	mode: String,
	is_lit: bool,
	flow_phase: float,
	alpha: float
) -> void:
	var out_vec := _dir_to_vec2(p_dir)
	var in_vec := -out_vec
	var perp := Vector2(-out_vec.y, out_vec.x)

	var base_col := Color("#f5c252")
	if mode == "on_expire":
		base_col = Color("#6bd3f5")
	elif mode == "on_drip":
		base_col = Color("#6be39b")

	var pulse := 0.78 + 0.22 * sin(flow_phase * 5.2 + float(p_dir)) if is_lit else 0.92
	var ring_col := Color(base_col, pulse * alpha)
	var dark_col := Color(base_col.darkened(0.65), 0.95 * alpha)
	var hi_col := Color(base_col.lightened(0.45), pulse * alpha)

	# Glowing port ring collar sitting right inside the brass flange
	var collar_dist := snappedf(half - flange_len - PX * 1.5, PX)
	var collar_center := c + out_vec * collar_dist
	var collar_half_w := snappedf(arm_thick * 0.5 + PX, PX)
	_draw_local_rect(canvas, collar_center, out_vec, perp, -PX, -collar_half_w, PX, collar_half_w, dark_col)
	_draw_local_rect(canvas, collar_center, out_vec, perp, -PX * 0.5, -(collar_half_w - PX), PX * 0.5, collar_half_w - PX, ring_col)

	# Crisp inward-pointing pixel chevron arrow between the flange and the center badge
	var tip_dist := snappedf(half - flange_len - PX * 4.5, PX)
	var tip := (c + out_vec * tip_dist).snapped(Vector2(PX, PX))
	# Arrow tip (points inward along in_vec)
	_draw_local_rect(canvas, tip, in_vec, perp, 0.0, -PX * 0.5, PX, PX * 0.5, hi_col)
	# Arrow mid-wings
	_draw_local_rect(canvas, tip, in_vec, perp, -PX, -PX * 1.5, 0.0, PX * 1.5, ring_col)
	# Arrow back-wings
	_draw_local_rect(canvas, tip, in_vec, perp, -PX * 2.0, -PX * 2.5, -PX, -PX * 1.0, dark_col)
	_draw_local_rect(canvas, tip, in_vec, perp, -PX * 2.0, PX * 1.0, -PX, PX * 2.5, dark_col)
	_draw_local_rect(canvas, tip, in_vec, perp, -PX * 2.0, -PX * 2.0, -PX, -PX, ring_col)
	_draw_local_rect(canvas, tip, in_vec, perp, -PX * 2.0, PX, -PX, PX * 2.0, ring_col)


static func _dir_to_vec2(dir: int) -> Vector2:
	match posmod(dir, 4):
		WandAssembly.DIR_UP: return Vector2(0, -1)
		WandAssembly.DIR_RIGHT: return Vector2(1, 0)
		WandAssembly.DIR_DOWN: return Vector2(0, 1)
		WandAssembly.DIR_LEFT: return Vector2(-1, 0)
	return Vector2.ZERO


static func _port_arm_rect(center: Vector2, half: float, dir: int, thickness: float, edge_inset: float) -> Rect2:
	var ht := snappedf(thickness * 0.5, PX)
	var reach := maxf(PX, snappedf(half - edge_inset, PX))
	match posmod(dir, 4):
		WandAssembly.DIR_UP:
			return Rect2(center.x - ht, center.y - reach, thickness, reach)
		WandAssembly.DIR_DOWN:
			return Rect2(center.x - ht, center.y, thickness, reach)
		WandAssembly.DIR_LEFT:
			return Rect2(center.x - reach, center.y - ht, reach, thickness)
		WandAssembly.DIR_RIGHT:
			return Rect2(center.x, center.y - ht, reach, thickness)
	return Rect2()


static func _port_flange_rect(center: Vector2, half: float, dir: int, flange_len: float, flange_w: float) -> Rect2:
	var hw := snappedf(flange_w * 0.5, PX)
	match posmod(dir, 4):
		WandAssembly.DIR_UP:
			return Rect2(center.x - hw, center.y - half + PX, flange_w, flange_len)
		WandAssembly.DIR_DOWN:
			return Rect2(center.x - hw, center.y + half - flange_len - PX, flange_w, flange_len)
		WandAssembly.DIR_LEFT:
			return Rect2(center.x - half + PX, center.y - hw, flange_len, flange_w)
		WandAssembly.DIR_RIGHT:
			return Rect2(center.x + half - flange_len - PX, center.y - hw, flange_len, flange_w)
	return Rect2()


# --- Inner Class: Quick-Bag Cell ---

class _BagCell extends Control:
	var _owner_ui: WandAssemblyUI
	var _entry: Dictionary
	var _hovered: bool = false

	func _init(owner_ui: WandAssemblyUI, entry: Dictionary) -> void:
		_owner_ui = owner_ui
		_entry = entry
		custom_minimum_size = Vector2(76, 76)
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		mouse_filter = Control.MOUSE_FILTER_STOP

	func _notification(what: int) -> void:
		if what == NOTIFICATION_MOUSE_ENTER:
			_hovered = true
			queue_redraw()
			_owner_ui._hovered_bag_entry = _entry
			_owner_ui._update_tooltip()
		elif what == NOTIFICATION_MOUSE_EXIT:
			_hovered = false
			queue_redraw()
			if _owner_ui._hovered_bag_entry == _entry:
				_owner_ui._hovered_bag_entry = {}
				_owner_ui._update_tooltip()

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
				_owner_ui._start_press_bag(_entry, get_viewport().get_mouse_position())
				accept_event()

	func _draw() -> void:
		var inst: ItemInstance = _entry.get("instance", null)
		if inst == null:
			return
		var kind := String(_entry.get("kind", ""))
		var r := Rect2(Vector2.ZERO, size.snapped(Vector2(PX, PX)))

		# Shallow-chamfered recessed groove slot (no dark border)
		_UIPanelStyle.draw_recessed_slot(self, r, _UIPanelStyle.PAPER_WELL, 2, 2, _hovered)

		var font := get_theme_default_font()
		var tex := Icons.get_icon_for_instance(inst) if kind == "bottle" else Icons.get_icon(inst.item_id)
		var icon_pos := Vector2(24.0, 20.0) if kind == "bottle" else Vector2(22.0, 20.0)
		if tex != null:
			draw_texture_rect(tex, Rect2(icon_pos, Vector2(32, 32)), false)

		if kind == "bottle":
			# Borderless thin vertical liquid light-bar hugging the left edge
			var cap := maxf(0.0001, inst.get_container_capacity())
			var units := inst.get_contents_total_units()
			var ratio := clampf(units / cap, 0.0, 1.0)
			var bar_rect := Rect2(6.0, 8.0, 6.0, r.size.y - 16.0)
			var liq_col := _owner_ui._get_bottle_dominant_color(inst)
			_UIPanelStyle.draw_thin_bar(self, bar_rect, ratio, liq_col, Color(_UIPanelStyle.PAPER_SHADOW, 0.72), true, 2)

			# Bottom-right unit tag (borderless shallow-chamfered pill)
			var tag := ItemInstance.format_units(units)
			var tsz := font.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 12)
			var pw := snappedf(tsz.x + 8.0, PX)
			var pill := Rect2(snappedf(r.size.x - pw - 4.0, PX), snappedf(r.size.y - 18.0, PX), pw, 14.0)
			_UIPanelStyle.draw_pixel_chamfer_rect(self, pill, Color(_UIPanelStyle.PAPER, 0.88), 1, 2)
			draw_string(font, Vector2(pill.position.x + 4.0, pill.end.y - 3.0), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, _UIPanelStyle.INK)
		else:
			# Bottom-right count badge (borderless shallow-chamfered pill)
			var c_txt := "×%d" % inst.count
			var csz := font.get_string_size(c_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12)
			var cw := snappedf(csz.x + 8.0, PX)
			var cpill := Rect2(snappedf(r.size.x - cw - 4.0, PX), snappedf(r.size.y - 20.0, PX), cw, 16.0)
			_UIPanelStyle.draw_pixel_chamfer_rect(self, cpill, _UIPanelStyle.SLATE, 1, 2)
			draw_string(font, Vector2(cpill.position.x + 4.0, cpill.end.y - 3.0), c_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, _UIPanelStyle.TIP_TEXT)

		# Subtle hotbar dot indicator (2px grid)
		if bool(_entry.get("is_hotbar", false)):
			draw_rect(Rect2(r.size.x - 12.0, 6.0, 4.0, 4.0), COL_BRASS)


# --- Inner Class: Custom-Drawn Circuit Board ---

class _CircuitBoard extends Control:
	var _owner_ui: WandAssemblyUI
	var _cell_rects: Dictionary = {} # Vector2i -> Rect2
	var _inlet_rects: Array[Rect2] = []
	var _grid_rect: Rect2 = Rect2()
	var _cell_size: float = 88.0
	var _gap: float = 6.0

	func _init(owner_ui: WandAssemblyUI) -> void:
		_owner_ui = owner_ui
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		mouse_filter = Control.MOUSE_FILTER_STOP

	func _notification(what: int) -> void:
		if what == NOTIFICATION_MOUSE_EXIT:
			_owner_ui._hovered_grid_cell = Vector2i(-1, -1)
			_owner_ui._hovered_inlet_idx = -1
			_owner_ui._update_tooltip()
			queue_redraw()
		elif what == NOTIFICATION_RESIZED:
			queue_redraw()

	func _compute_layout() -> Dictionary:
		var wand := _owner_ui._wand
		if wand == null:
			return {}
		var asm := WandAssembly.ensure_assembly(wand)
		var gw := int(asm.get("grid_w", 3))
		var gh := int(asm.get("grid_h", 3))
		var gap := 6.0
		var base_cell := 88.0
		if gw >= 4 and gh >= 4:
			base_cell = 72.0
		elif gw >= 4 or gh >= 4:
			base_cell = 78.0

		var socket_w := 84.0
		var neck_w := 24.0
		var nozzle_w := 76.0
		var pad_x := 16.0
		var pad_y := 24.0

		var avail_w := maxf(120.0, size.x - pad_x * 2.0 - socket_w - neck_w - nozzle_w)
		var avail_h := maxf(120.0, size.y - pad_y * 2.0)
		var max_cell_w := (avail_w - gap * float(gw - 1)) / float(gw)
		var max_cell_h := (avail_h - gap * float(gh - 1)) / float(gh)
		var cell_s := snappedf(floorf(minf(base_cell, minf(max_cell_w, max_cell_h))), PX * 2.0)
		cell_s = maxf(48.0, cell_s)

		var grid_w_px := cell_s * float(gw) + gap * float(gw - 1)
		var grid_h_px := cell_s * float(gh) + gap * float(gh - 1)
		var total_w := socket_w + neck_w + grid_w_px + nozzle_w
		var origin_x := snappedf((size.x - total_w) * 0.5, PX)
		var grid_x := snappedf(origin_x + socket_w + neck_w, PX)
		var grid_y := snappedf((size.y - grid_h_px) * 0.5, PX)

		_cell_size = cell_s
		_gap = gap
		_grid_rect = Rect2(grid_x, grid_y, grid_w_px, grid_h_px)
		_cell_rects.clear()
		for r in range(gh):
			for c in range(gw):
				var cx := grid_x + float(c) * (cell_s + gap)
				var cy := grid_y + float(r) * (cell_s + gap)
				_cell_rects[Vector2i(c, r)] = Rect2(cx, cy, cell_s, cell_s)

		_inlet_rects.clear()
		var inlets: Array = asm.get("inlets", [])
		for i in range(inlets.size()):
			var inlet: Dictionary = inlets[i]
			var row := clampi(int(inlet.get("row", 1)), 0, gh - 1)
			var cell_r: Rect2 = _cell_rects[Vector2i(0, row)]
			var sy := snappedf(cell_r.get_center().y - socket_w * 0.5, PX)
			_inlet_rects.append(Rect2(origin_x, sy, socket_w, socket_w))

		return {
			"asm": asm,
			"gw": gw,
			"gh": gh,
			"socket_w": socket_w,
			"neck_w": neck_w,
			"origin_x": origin_x,
			"grid_x": grid_x,
			"grid_y": grid_y,
		}

	func hit_test_inlet_global(global_pos: Vector2) -> int:
		var local := get_global_transform().affine_inverse() * global_pos
		for i in range(_inlet_rects.size()):
			if _inlet_rects[i].has_point(local):
				return i
		return -1

	func hit_test_cell_global(global_pos: Vector2) -> Vector2i:
		var local := get_global_transform().affine_inverse() * global_pos
		for coord in _cell_rects:
			var r: Rect2 = _cell_rects[coord]
			if r.has_point(local):
				return coord
		return Vector2i(-1, -1)

	func _gui_input(event: InputEvent) -> void:
		if _owner_ui._wand == null:
			return
		if event is InputEventMouseMotion:
			var mpos: Vector2 = get_global_transform() * event.position
			var prev_c := _owner_ui._hovered_grid_cell
			var prev_i := _owner_ui._hovered_inlet_idx
			_owner_ui._hovered_inlet_idx = hit_test_inlet_global(mpos)
			_owner_ui._hovered_grid_cell = hit_test_cell_global(mpos) if _owner_ui._hovered_inlet_idx < 0 else Vector2i(-1, -1)
			if prev_c != _owner_ui._hovered_grid_cell or prev_i != _owner_ui._hovered_inlet_idx:
				_owner_ui._update_tooltip()
				queue_redraw()
		elif event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if not mb.pressed:
				return
			var mpos := get_viewport().get_mouse_position()
			var hit_i := hit_test_inlet_global(mpos)
			var hit_c := hit_test_cell_global(mpos)
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if hit_i >= 0:
					var b := WandAssembly.get_inlet_bottle(_owner_ui._wand, hit_i)
					if b != null:
						_owner_ui._start_press_inlet_bottle(hit_i, b, mpos)
						accept_event()
				elif hit_c.x >= 0:
					var mod := WandAssembly.get_module_at(_owner_ui._wand, hit_c.x, hit_c.y)
					if not mod.is_empty():
						_owner_ui._start_press_grid_module(mod, mpos)
						accept_event()
			elif mb.button_index == MOUSE_BUTTON_RIGHT:
				if hit_c.x >= 0:
					_owner_ui._try_rotate_grid_module(hit_c.x, hit_c.y)
					accept_event()

	func _draw() -> void:
		var wand := _owner_ui._wand
		if wand == null:
			return
		var layout := _compute_layout()
		if layout.is_empty():
			return

		var asm: Dictionary = layout["asm"]
		var gw: int = layout["gw"]
		var gh: int = layout["gh"]
		var eval: Dictionary = _owner_ui._eval
		var lit_cells: Dictionary = eval.get("lit_cells", {})
		var struct_cells: Dictionary = eval.get("structural_cells", {})
		var dom_col: Color = eval.get("dominant_color", WandAssembly.FALLBACK_LIQUID_COLOR)
		var broken := wand.is_broken()
		var phase := 0.0 if broken else _owner_ui._flow_phase
		var font := get_theme_default_font()

		# Subtle blueprint dot background (2px pixel grid)
		var dot_col := Color(_UIPanelStyle.PAPER_SHADOW, 0.55)
		var step := 20.0
		var y := 12.0
		while y < size.y - 8.0:
			var x := 12.0
			while x < size.x - 8.0:
				draw_rect(Rect2(x, y, PX, PX), dot_col)
				x += step
			y += step

		# Subtle borderless shallow-chamfered paper plate behind the n×n grid
		var chassis := _grid_rect.grow(10.0)
		_UIPanelStyle.draw_pixel_chamfer_rect(self, chassis, Color(_UIPanelStyle.PAPER, 0.58), 3, 2)

		# Map inlets by row for pixel chevron hints and conduit necks
		var inlets: Array = asm.get("inlets", [])
		var inlet_cell_rows := {}
		for i in range(inlets.size()):
			var inlet: Dictionary = inlets[i]
			var row := clampi(int(inlet.get("row", 1)), 0, gh - 1)
			inlet_cell_rows[row] = i

		# 1. Draw Left Magazine Inlet Socket(s) + Conduit Necks
		var ext_active := _owner_ui._ext_drag_active
		var ext_bottle := ext_active and _owner_ui._ext_drag_kind == "bottle"
		var ext_module := ext_active and _owner_ui._ext_drag_kind == "module"
		var any_drag := _owner_ui._is_dragging or ext_active
		var mpos := _owner_ui._ext_drag_global_pos if (ext_active and not _owner_ui._is_dragging) else (get_viewport().get_mouse_position() if is_inside_tree() else Vector2(-999, -999))
		var dragging_bottle := (_owner_ui._is_dragging and (_owner_ui._drag_source == "bag_bottle" or _owner_ui._drag_source == "inlet_bottle")) or ext_bottle
		var hover_inlet_drag := hit_test_inlet_global(mpos) if dragging_bottle else -1

		for i in range(inlets.size()):
			var inlet: Dictionary = inlets[i]
			var row := clampi(int(inlet.get("row", 1)), 0, gh - 1)
			var srect := _inlet_rects[i]
			var crect: Rect2 = _cell_rects[Vector2i(0, row)]
			var bottle := WandAssembly.get_inlet_bottle(wand, i)
			var is_dragged_origin := _owner_ui._is_dragging and _owner_ui._drag_source == "inlet_bottle" and _owner_ui._drag_orig_inlet == i
			var entry_key := "%d,%d" % [0, row]
			var neck_lit := (not broken) and lit_cells.has(entry_key) and bottle != null and bottle.get_contents_total_units() > 0.0001
			var neck_struct := struct_cells.has(entry_key)

			# Horizontal conduit neck from socket right edge into cell (0, row) — 2px grid, muted casing
			var neck_y := snappedf(crect.get_center().y, PX)
			var neck_h := 16.0
			var neck_x := snappedf(srect.end.x - PX, PX)
			var neck_w_px := snappedf(crect.position.x - srect.end.x + PX * 2.0, PX)
			var neck_rect := Rect2(neck_x, neck_y - neck_h * 0.5, neck_w_px, neck_h)
			draw_rect(Rect2(neck_rect.position.x, neck_rect.position.y - PX, neck_rect.size.x, neck_rect.size.y + PX * 2.0), COL_PIPE_CASING)
			draw_rect(Rect2(neck_rect.position.x, neck_rect.position.y - PX, neck_rect.size.x, PX), COL_PIPE_CASING_HI)
			draw_rect(neck_rect, COL_PIPE_GLASS)
			if neck_lit:
				var frect := Rect2(neck_rect.position.x, neck_y - 4.0, neck_rect.size.x, 8.0)
				draw_rect(frect, dom_col)
				var bt := fmod(phase * 1.1, 1.0)
				var bx := snappedf(lerpf(frect.position.x + PX, frect.end.x - 6.0, bt), PX)
				draw_rect(Rect2(bx, neck_y - PX, 4.0, 4.0), dom_col.lightened(0.45))
			elif neck_struct:
				draw_rect(Rect2(neck_rect.position.x + 4.0, neck_y - PX, maxf(PX, neck_rect.size.x - 8.0), 4.0), Color(0.26, 0.64, 0.72, 0.4))

			# Matching subtle borderless shallow-chamfered paper plate behind the inlet socket
			_UIPanelStyle.draw_pixel_chamfer_rect(self, srect.grow(6.0), Color(_UIPanelStyle.PAPER, 0.58), 2, 2)

			# Recessed shallow-chamfered inlet slot (exact same style as grid cells, zero dark frame)
			var is_hot := (hover_inlet_drag == i) or (_owner_ui._hovered_inlet_idx == i and not any_drag)
			var inlet_accent := Color(0.0, 0.0, 0.0, 0.0)
			if dragging_bottle:
				if hover_inlet_drag == i:
					var bottle_valid := not ((_owner_ui._drag_source == "bag_bottle" or ext_bottle) and broken)
					inlet_accent = COL_STATUS_MINT if bottle_valid else COL_STATUS_EMBER
				else:
					var pulse := 0.55 + 0.45 * sin(phase * 5.2)
					inlet_accent = Color(COL_BRASS.lerp(_UIPanelStyle.HAZARD, pulse), 0.72 + 0.2 * pulse)
			elif is_hot:
				inlet_accent = Color(COL_BRASS, 0.48)
			_UIPanelStyle.draw_recessed_slot(self, srect, _UIPanelStyle.PAPER_WELL, 2, 2, is_hot, inlet_accent)

			if bottle != null and not is_dragged_origin:
				var cap := maxf(0.0001, bottle.get_container_capacity())
				var units := bottle.get_contents_total_units()
				var ratio := clampf(units / cap, 0.0, 1.0)
				var bcol := _owner_ui._get_bottle_dominant_color(bottle)

				# Borderless thin vertical liquid light-bar hugging the left side of the recessed slot
				var g_rect := Rect2(snappedf(srect.position.x - 12.0, PX), snappedf(srect.position.y + 4.0, PX), 6.0, snappedf(srect.size.y - 8.0, PX))
				_UIPanelStyle.draw_thin_bar(self, g_rect, ratio, bcol, Color(_UIPanelStyle.PAPER_SHADOW, 0.78), true, 2)

				# Centered 32x32 bottle icon (snapped to 2px grid)
				var btex := Icons.get_icon_for_instance(bottle)
				if btex != null:
					var ipos := (srect.get_center() - Vector2(16.0, 16.0)).snapped(Vector2(PX, PX))
					draw_texture_rect(btex, Rect2(ipos, Vector2(32.0, 32.0)), false)
			else:
				# Faint recessed pixel bottle silhouette centered inside empty inlet slot
				var sil := _UIPanelStyle.silhouette(Icons.get_icon("glass_vial"), Color(_UIPanelStyle.PAPER_SHADOW, 0.72))
				var sil_tex: Texture2D = sil.get("texture", null)
				if sil_tex != null:
					var spos := (srect.get_center() - Vector2(16.0, 16.0)).snapped(Vector2(PX, PX))
					draw_texture_rect(sil_tex, Rect2(spos, Vector2(32.0, 32.0)), false)

		# 2. Draw n×n Physical Snap Grid & Modules
		var mod_map := {}
		var modules: Array = asm.get("modules", [])
		for m in modules:
			if m is Dictionary:
				mod_map[Vector2i(int(m.get("col", -1)), int(m.get("row", -1)))] = m

		var dragging_mod := (_owner_ui._is_dragging and (_owner_ui._drag_source == "bag_module" or _owner_ui._drag_source == "grid_module")) or ext_module
		var hover_cell_drag := hit_test_cell_global(mpos) if dragging_mod else Vector2i(-1, -1)
		var preview_item_id := _owner_ui._drag_item_id if _owner_ui._is_dragging else _owner_ui._ext_drag_item_id
		var preview_rot := _owner_ui._drag_rot if _owner_ui._is_dragging else _owner_ui._ext_drag_rot

		for r in range(gh):
			for c in range(gw):
				var coord := Vector2i(c, r)
				var crect: Rect2 = _cell_rects[coord]
				var is_hover := (not any_drag and _owner_ui._hovered_grid_cell == coord)
				var is_drag_hover := (dragging_mod and hover_cell_drag == coord)

				var mod: Dictionary = mod_map.get(coord, {})
				var hide_dragged_self := _owner_ui._is_dragging \
					and _owner_ui._drag_source == "grid_module" \
					and _owner_ui._drag_orig_col == c \
					and _owner_ui._drag_orig_row == r

				var is_locked_cell := (not mod.is_empty()) and (not hide_dragged_self) and bool(mod.get("locked", false))
				var well_col := Color("#e8dec0") if is_locked_cell else _UIPanelStyle.PAPER_WELL
				var cell_accent := Color(0.0, 0.0, 0.0, 0.0)
				var drag_valid := true
				if is_drag_hover:
					drag_valid = (not is_locked_cell) and not ((_owner_ui._drag_source == "bag_module" or ext_module) and wand.is_broken())
					cell_accent = COL_STATUS_MINT if drag_valid else COL_STATUS_EMBER
				elif is_locked_cell:
					cell_accent = Color(COL_BRASS, 0.55)

				_UIPanelStyle.draw_recessed_slot(self, crect, well_col, 2, 2, is_hover, cell_accent)

				if mod.is_empty() or hide_dragged_self:
					if c == 0 and inlet_cell_rows.has(r) and not is_drag_hover:
						# Clean 2px-grid pixel chevron arrow pointing right
						var cc := crect.get_center().snapped(Vector2(PX, PX))
						var chev_col := Color(_UIPanelStyle.PAPER_SHADOW, 0.85)
						draw_rect(Rect2(cc.x - 8.0, cc.y - 2.0, 10.0, 2.0), chev_col)
						draw_rect(Rect2(cc.x - 2.0, cc.y - 6.0, 4.0, 2.0), chev_col)
						draw_rect(Rect2(cc.x, cc.y - 4.0, 4.0, 2.0), chev_col)
						draw_rect(Rect2(cc.x + 2.0, cc.y - 2.0, 4.0, 2.0), chev_col)
						draw_rect(Rect2(cc.x, cc.y, 4.0, 2.0), chev_col)
						draw_rect(Rect2(cc.x - 2.0, cc.y + 2.0, 4.0, 2.0), chev_col)
				else:
					var ckey := "%d,%d" % [c, r]
					_owner_ui.draw_pipe_module(
						self,
						crect,
						String(mod.get("item_id", "")),
						int(mod.get("rot", 0)),
						(not broken) and lit_cells.has(ckey),
						struct_cells.has(ckey),
						dom_col,
						phase,
						bool(mod.get("locked", false)),
						1.0
					)

				# Live drag preview inside hovered cell (no vector outline)
				if is_drag_hover:
					_owner_ui.draw_pipe_module(
						self,
						crect,
						preview_item_id,
						preview_rot,
						false,
						false,
						dom_col,
						phase,
						false,
						0.72 if drag_valid else 0.42
					)

		# 3. Draw Right Wand-Tip Outlet Nozzles (2px-stepped pixel-art nozzles)
		var outlet_rows: Array = asm.get("outlet_rows", [0, 1, 2])
		var stream_by_row := {}
		var streams: Array = eval.get("streams", [])
		for s in streams:
			stream_by_row[int(s.get("row", -1))] = s

		for r_val in outlet_rows:
			var r := int(r_val)
			if r < 0 or r >= gh:
				continue
			var crect: Rect2 = _cell_rects[Vector2i(gw - 1, r)]
			var cy := snappedf(crect.get_center().y, PX)
			var nx := snappedf(chassis.end.x, PX)
			var has_stream := (not broken) and stream_by_row.has(r)

			# Short coupler conduit bridging right cell edge to emitter nozzle (2px grid, muted casing)
			var cx0 := snappedf(crect.end.x - PX, PX)
			var c_rect := Rect2(cx0, cy - 6.0, maxf(4.0, nx - cx0 + PX), 12.0)
			draw_rect(Rect2(c_rect.position.x, c_rect.position.y - PX, c_rect.size.x, c_rect.size.y + PX * 2.0), COL_PIPE_CASING)
			draw_rect(Rect2(c_rect.position.x, c_rect.position.y - PX, c_rect.size.x, PX), COL_PIPE_CASING_HI)
			draw_rect(c_rect, COL_PIPE_GLASS)
			if has_stream:
				draw_rect(Rect2(c_rect.position.x, cy - 4.0, c_rect.size.x, 8.0), dom_col)

			# 2px-stepped pixel-art nozzle tapering rightward (zero polygons, zero lines)
			var noz_body := dom_col if has_stream else COL_BRASS
			var noz_hi := dom_col.lightened(0.42) if has_stream else COL_BRASS_HI
			var noz_lo := dom_col.darkened(0.22) if has_stream else COL_BRASS_DARK
			var step_heights := [20.0, 16.0, 12.0, 8.0, 4.0]
			for s_idx in range(step_heights.size()):
				var sh: float = step_heights[s_idx]
				var sx := nx + float(s_idx) * 4.0
				var sy := cy - sh * 0.5
				draw_rect(Rect2(sx, sy, 4.0, sh), noz_body)
				draw_rect(Rect2(sx, sy, 4.0, PX), noz_hi)
				if sh >= 8.0:
					draw_rect(Rect2(sx, sy + sh - PX, 4.0, PX), noz_lo)

			if has_stream:
				var sinfo: Dictionary = stream_by_row[r]
				var merged := int(sinfo.get("merged_count", 1))
				# Animated pixel spray droplets streaming rightward (2px grid)
				for p_idx in range(4):
					var pt := fmod(phase * 1.4 + float(p_idx) * 0.25, 1.0)
					var dpx := snappedf(nx + 24.0 + pt * 28.0, PX)
					var dpy := snappedf(cy + sin((phase * 6.0) + float(p_idx) * 1.7) * (3.5 * pt), PX)
					var dsz := 4.0 if pt < 0.55 else 2.0
					var dy0 := snappedf(dpy - dsz * 0.5, PX)
					draw_rect(Rect2(dpx, dy0, dsz, dsz), Color(dom_col, 1.0 - pt * 0.72))

				# Tiny borderless pixel badge ONLY when merged >= 2
				if merged >= 2:
					var pill_txt := "×%d" % merged
					var psz_v := font.get_string_size(pill_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
					var pw := snappedf(psz_v.x + 8.0, PX)
					var pill_r := Rect2(snappedf(nx + 22.0, PX), snappedf(cy + 8.0, PX), pw, 14.0)
					_UIPanelStyle.draw_pixel_chamfer_rect(self, pill_r, Color(_UIPanelStyle.PAPER, 0.92), 1, 2)
					draw_string(font, Vector2(pill_r.position.x + 4.0, pill_r.end.y - 3.0), pill_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, _UIPanelStyle.INK)


# --- Inner Class: Floating Physical Drag Ghost ---

class _DragGhost extends Control:
	var _owner_ui: WandAssemblyUI

	func _init(owner_ui: WandAssemblyUI) -> void:
		_owner_ui = owner_ui
		custom_minimum_size = Vector2(78, 78)
		size = Vector2(78, 78)
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		if not _owner_ui._is_dragging:
			return
		var card := Rect2(0.0, 0.0, 78.0, 78.0)
		_UIPanelStyle.draw_pixel_chamfer_rect(self, card, Color(_UIPanelStyle.PAPER, 0.94), 2, 2)

		var src := _owner_ui._drag_source
		if src == "bag_module" or src == "grid_module":
			_owner_ui.draw_pipe_module(
				self,
				card.grow(-4.0),
				_owner_ui._drag_item_id,
				_owner_ui._drag_rot,
				false,
				false,
				WandAssembly.FALLBACK_LIQUID_COLOR,
				0.0,
				false,
				0.96
			)
		elif src == "bag_bottle" or src == "inlet_bottle":
			var bottle := _owner_ui._drag_instance
			if bottle != null:
				var cap := maxf(0.0001, bottle.get_container_capacity())
				var units := bottle.get_contents_total_units()
				var ratio := clampf(units / cap, 0.0, 1.0)
				var g_rect := Rect2(8.0, 10.0, 6.0, 58.0)
				_UIPanelStyle.draw_thin_bar(self, g_rect, ratio, _owner_ui._get_bottle_dominant_color(bottle), Color(_UIPanelStyle.PAPER_SHADOW, 0.72), true, 2)
				var tex := Icons.get_icon_for_instance(bottle)
				if tex != null:
					draw_texture_rect(tex, Rect2(26.0, 22.0, 32.0, 32.0), false)
