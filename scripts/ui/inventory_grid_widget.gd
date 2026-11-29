class_name InventoryGridWidget
extends ScrollContainer

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")

const _Icons = preload("res://scripts/ui/pixel_icons.gd")

signal item_hovered(info: Dictionary)
signal item_hover_ended()
signal item_clicked(info: Dictionary)
signal item_dragged_outside(stack_index: int, count: int)
signal item_dropped_at(info: Dictionary, global_pos: Vector2)

const MAX_EXPAND_UNITS: int = 20
const DRAG_THRESHOLD_PX: float = 8.0
const COLLAPSE_GRACE_SEC: float = 0.12
const EXPAND_ANIM_SEC: float = 0.12

var inventory: Inventory = null
var warp_controller: WarpController = null

var _columns: int = 4
var _auto_columns: bool = false
var _cell_size: int = 74
var _bounds_control: Control = null
var _expand_inline: bool = true

var _grid: GridContainer = null
var _empty_state: TextureRect
var _selected_group_key: String = ""
var category_filter := "all"
var _empty_slot_style: StyleBox

# Inline hover-expand state (non-occluding, expands directly inside _grid)
var _expanded_group_key: String = ""
var _expanded_collapsed_cell: Control = null
var _expanded_unit_cells: Array[Control] = []
var _expand_tween: Tween = null
var _collapse_grace_timer: float = 0.0
var _is_hovering_any: bool = false

# Drag state
var _press_active: bool = false
var _is_dragging: bool = false
var _press_start_pos: Vector2 = Vector2.ZERO
var _press_info: Dictionary = {}
var _drag_ghost: PanelContainer = null
var _drag_ghost_hint: Label = null
var _drag_symbol: TextureRect

# Cached groups built on refresh
var _groups: Array[Dictionary] = []

func _ready() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_ensure_grid()
	_recompute_auto_columns()
	refresh()
	call_deferred("_recompute_auto_columns")
	get_v_scroll_bar().value_changed.connect(func(_value: float): queue_redraw())

# Empty wells continue the inventory shelving below the actual stacks. They do
# not create controls, consume input or impose a fixed number of slots.
func _draw() -> void:
	if not _auto_columns or _groups.is_empty() or _grid == null:
		return
	if _empty_slot_style == null:
		_empty_slot_style = _UIPanelStyle.make_chamfer_panel(2, 2, Color("#20332f"), Color("#364b42"), 0, 0)
	var occupied := _groups.size() + maxi(0, _expanded_unit_cells.size() - 1)
	var stride := _cell_size + 8
	var last_row := floori((size.y + scroll_vertical + 8) / stride)
	for row in range(maxi(0, floori(float(scroll_vertical) / stride)), last_row):
		for col in _columns:
			if row * _columns + col >= occupied:
				draw_style_box(_empty_slot_style, Rect2(col * stride, row * stride - scroll_vertical, _cell_size, _cell_size))

func _exit_tree() -> void:
	cancel_drag()
	_collapse_expanded(true)

func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED:
		if not is_visible_in_tree():
			cancel_drag()
			_collapse_expanded(true)
		else:
			_recompute_auto_columns()
			call_deferred("_recompute_auto_columns")
	elif what == NOTIFICATION_RESIZED:
		_recompute_auto_columns()

func configure(p_columns: int, p_cell_size: int = 74, p_bounds_control: Control = null, p_expand_inline: bool = true) -> void:
	_cell_size = maxi(48, p_cell_size)
	_bounds_control = p_bounds_control
	_expand_inline = p_expand_inline
	if p_columns <= 0:
		_auto_columns = true
		_columns = maxi(1, _compute_columns_for_width(size.x))
	else:
		_auto_columns = false
		_columns = maxi(1, p_columns)
	if _grid != null:
		_grid.columns = _columns
	refresh(true)

func get_columns() -> int:
	return _columns

func get_cell_size() -> int:
	return _cell_size

func _compute_columns_for_width(avail_w: float) -> int:
	if avail_w <= 1.0:
		return maxi(1, _columns)
	var h_sep := 8
	var usable_w := maxf(float(_cell_size), avail_w - 16.0)
	return maxi(1, int(floor((usable_w + float(h_sep)) / float(_cell_size + h_sep))))

func _recompute_auto_columns() -> void:
	if not _auto_columns or _grid == null:
		return
	var cols := _compute_columns_for_width(size.x)
	if cols != _columns or _grid.columns != cols:
		_columns = cols
		_grid.columns = _columns

func setup(p_inventory: Inventory, p_warp_controller: WarpController = null, track_changes := true) -> void:
	if inventory != null and inventory.inventory_changed.is_connected(refresh):
		inventory.inventory_changed.disconnect(refresh)
	inventory = p_inventory
	warp_controller = p_warp_controller
	if track_changes and inventory != null and not inventory.inventory_changed.is_connected(refresh):
		inventory.inventory_changed.connect(refresh)
	refresh()

func set_bounds_control(ctrl: Control) -> void:
	_bounds_control = ctrl

func _ensure_grid() -> void:
	if _grid != null:
		return
	var wrap := VBoxContainer.new()
	wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wrap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	wrap.add_theme_constant_override("separation", 6)
	add_child(wrap)

	_grid = GridContainer.new()
	_grid.columns = _columns
	_grid.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_grid.add_theme_constant_override("h_separation", 8)
	_grid.add_theme_constant_override("v_separation", 8)
	wrap.add_child(_grid)

	_empty_state = TextureRect.new()
	_empty_state.texture = _Icons.get_symbol("bag")
	_empty_state.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_empty_state.custom_minimum_size = Vector2(40, 40)
	_empty_state.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_empty_state.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_empty_state.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_empty_state.mouse_filter = Control.MOUSE_FILTER_STOP
	wrap.add_child(_empty_state)

func refresh(force := false) -> void:
	_ensure_grid()
	_recompute_auto_columns()
	var next_groups: Array[Dictionary] = []
	if inventory != null:
		next_groups = _build_groups()
	_empty_state.visible = next_groups.is_empty()
	_empty_state.tooltip_text = "背包为空" if inventory == null or inventory.stacks.is_empty() else "此分类暂无物品"
	_empty_state.accessibility_name = _empty_state.tooltip_text
	if not force and next_groups == _groups:
		return

	var by_key := {}
	for group in next_groups:
		by_key[group.key] = group
	# Preserve the actual hovered Control (and an open stack) whenever its item
	# data still matches. A stale stack index, by contrast, must not be draggable.
	var reusable := {}
	if _expanded_collapsed_cell != null and (force or _expanded_collapsed_cell.get_meta("_snapshot") != by_key.get(_expanded_group_key)):
		_collapse_expanded(true)
	for cell in _grid.get_children():
		if cell in _expanded_unit_cells:
			continue
		var key: String = cell.get_meta("_group_key")
		if not force and cell.get_meta("_snapshot") == by_key.get(key):
			reusable[key] = cell
		else:
			if _press_info.get("_group_key", "") == key:
				cancel_drag()
			_grid.remove_child(cell)
			cell.queue_free()
	_groups = next_groups
	var at := 0
	for group in _groups:
		var cell: Control = reusable.get(group.key)
		if cell == null:
			cell = _create_cell(group.collapsed_info, group, false)
			_grid.add_child(cell)
		if cell.get_index() != at:
			_grid.move_child(cell, at)
		at += 1
		if cell == _expanded_collapsed_cell:
			for unit in _expanded_unit_cells:
				if unit.get_index() != at:
					_grid.move_child(unit, at)
				at += 1
	queue_redraw()

func set_category(id: String) -> void:
	if category_filter == id:
		return
	cancel_drag()
	_collapse_expanded(true)
	category_filter = id
	_selected_group_key = ""
	scroll_vertical = 0
	refresh()

func _matches_filter(inst: ItemInstance, def: ItemDefinition) -> bool:
	match category_filter:
		"all":
			return true
		"container":
			return def.is_container
		"fuel":
			return float(inst.contents.get("fuel", 0.0)) > 0.0
		"consumable":
			if not def.is_container:
				return def.is_consumable
			for substance in inst.contents:
				var part := ItemDatabase.get_item(String(substance))
				if part == null or not part.is_consumable:
					return false
			return not inst.contents.is_empty()
	return def.category == category_filter

# Return the displayed group (or its individual unit) for an actual instance.
# Keeping the original stack reference makes filtered clicks/dragging unambiguous.
func selected_info(previous: Dictionary) -> Dictionary:
	var inst: ItemInstance = previous.get("inst")
	for group in _groups:
		if group.primary_inst == inst:
			if previous.get("is_expanded_unit", false):
				var single := build_item_info_for_instance(inst, group.primary_stack_index)
				single["count"] = 1
				single["is_expanded_unit"] = true
				return single
			return group.collapsed_info.duplicate()
		for unit in group.units:
			if unit.inst == inst:
				return unit.duplicate()
	return _groups[0].collapsed_info.duplicate() if not _groups.is_empty() else {}

func mark_selected(info: Dictionary) -> void:
	_selected_group_key = ""
	var inst: ItemInstance = info.get("inst")
	for group in _groups:
		if group.primary_inst == inst or (group.is_stackable_group and inst != null and group.item_id == inst.item_id and not inst.has_instance_data()):
			_selected_group_key = group.key
			break
	for cell in _grid.get_children():
		var is_unit := _expanded_unit_cells.has(cell)
		var hovered := is_inside_tree() and get_viewport().gui_get_hovered_control() == cell
		_style_cell(cell, hovered, cell.get_meta("_group_key") == _selected_group_key and not is_unit, is_unit)

func _build_groups() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var stackable_map: Dictionary = {} # item_id -> index in result

	for i in range(inventory.stacks.size()):
		var inst := inventory.stacks[i]
		if inst == null or inst.count <= 0:
			continue
		var def := inst.get_def()
		if def == null or not _matches_filter(inst, def):
			continue

		var is_stackable := (def.max_stack > 1 and not def.is_container and not def.is_mortar_tool and not inst.has_instance_data())
		if is_stackable:
			if not stackable_map.has(inst.item_id):
				var grp_key := "stack:" + inst.item_id
				var grp := {
					"key": grp_key,
					"item_id": inst.item_id,
					"is_stackable_group": true,
					"total_count": 0,
					"durability_sum": 0.0,
					"min_durability": 100.0,
					"primary_stack_index": i,
					"primary_inst": inst,
					"units": [],
					"collapsed_info": {},
				}
				stackable_map[inst.item_id] = result.size()
				result.append(grp)

			var g_idx: int = int(stackable_map[inst.item_id])
			var grp_ref: Dictionary = result[g_idx]
			grp_ref["total_count"] = int(grp_ref["total_count"]) + inst.count
			grp_ref["durability_sum"] = float(grp_ref["durability_sum"]) + inst.durability * float(inst.count)
			grp_ref["min_durability"] = minf(float(grp_ref["min_durability"]), inst.durability)

			var units_arr: Array = grp_ref["units"]
			for _u in range(inst.count):
				if units_arr.size() >= MAX_EXPAND_UNITS:
					break
				units_arr.append({
					"item_id": inst.item_id,
					"stack_index": i,
					"unit_index": units_arr.size(),
					"durability": inst.durability,
					"inst": inst,
					"count": 1,
					"is_expanded_unit": true,
				})
		else:
			var grp_key := "single:%d" % inst.uid
			var info := {
				"item_id": inst.item_id,
				"stack_index": i,
				"unit_index": 0,
				"durability": inst.durability,
				"inst": inst,
				"count": inst.count,
				"is_expanded_unit": false,
			}
			var grp := {
				"key": grp_key,
				"item_id": inst.item_id,
				"is_stackable_group": false,
				"contents_units": inst.get_contents_total_units(),
				"total_count": inst.count,
				"durability_sum": inst.durability * float(inst.count),
				"min_durability": inst.durability,
				"primary_stack_index": i,
				"primary_inst": inst,
				"units": [info],
				"collapsed_info": info,
			}
			result.append(grp)

	for grp in result:
		if bool(grp["is_stackable_group"]):
			var total_c: int = maxi(1, int(grp["total_count"]))
			var avg_dur: float = float(grp["durability_sum"]) / float(total_c)
			grp["collapsed_info"] = {
				"item_id": String(grp["item_id"]),
				"stack_index": int(grp["primary_stack_index"]),
				"unit_index": 0,
				"durability": avg_dur,
				"inst": grp["primary_inst"],
				"count": total_c,
				"is_expanded_unit": false,
			}
	return result

func _create_cell(info: Dictionary, grp: Dictionary, is_unit_cell: bool) -> PanelContainer:
	var cell := PanelContainer.new()
	cell.custom_minimum_size = Vector2(_cell_size, _cell_size)
	cell.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	cell.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	cell.mouse_filter = Control.MOUSE_FILTER_STOP
	cell.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	var grp_key := String(grp.get("key", ""))
	var is_selected := (not is_unit_cell and grp_key == _selected_group_key and not _selected_group_key.is_empty())
	_style_cell(cell, false, is_selected, is_unit_cell)

	var inner := Control.new()
	inner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.add_child(inner)

	populate_item_slot_contents(inner, info, _cell_size)

	# Wire mouse events
	cell.set_meta("_group_key", grp_key)
	cell.set_meta("_item_instance", info.get("inst"))
	if not is_unit_cell:
		cell.set_meta("_snapshot", grp)
	var def := ItemDatabase.get_item(info.item_id)
	var item_name := def.display_name if def != null else String(info.item_id)
	var tip := PackedStringArray([item_name])
	if is_unit_cell:
		tip.append("堆叠内的单件")
	elif int(grp.get("total_count", 1)) > 1:
		tip.append("×%d · 悬停展开" % grp.total_count)
	if _auto_columns:
		tip.append("点击查看，拖至主手以装备。")
		var inst: ItemInstance = info.get("inst")
		if inst != null and inst.get_container_capacity() > 0.0 and not inst.contents.is_empty():
			tip.append("拖至容器分装，拖至可充能武器充能。")
		tip.append("拖出背包以吐出（跃迁中锁定）。")
	cell.tooltip_text = "\n".join(tip)
	cell.accessibility_name = cell.tooltip_text
	cell.mouse_entered.connect(func():
		_is_hovering_any = true
		_collapse_grace_timer = 0.0
		var cur_selected := (not is_unit_cell and grp_key == _selected_group_key and not _selected_group_key.is_empty())
		_style_cell(cell, true, cur_selected, is_unit_cell)
		if not is_unit_cell and bool(grp.get("is_stackable_group", false)) and int(grp.get("total_count", 1)) > 1:
			_expand_group(grp, cell)
			var units: Array = grp.get("units", [])
			if not units.is_empty():
				item_hovered.emit(units[0])
			else:
				item_hovered.emit(info)
		else:
			if not is_unit_cell and not _expanded_group_key.is_empty() and _expanded_group_key != grp_key:
				_collapse_expanded(true)
			item_hovered.emit(info)
	)
	cell.mouse_exited.connect(func():
		var cur_selected := (not is_unit_cell and grp_key == _selected_group_key and not _selected_group_key.is_empty())
		_style_cell(cell, false, cur_selected, is_unit_cell)
		if _expanded_group_key.is_empty() and not _is_dragging:
			_is_hovering_any = false
			item_hover_ended.emit()
	)
	cell.gui_input.connect(func(event: InputEvent):
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
				_press_active = true
				_is_dragging = false
				_press_start_pos = get_viewport().get_mouse_position()
				_press_info = info.duplicate()
				_press_info["_group_key"] = grp_key
				accept_event()
	)
	return cell

func _style_cell(cell: PanelContainer, hovered: bool, selected: bool, is_unit_cell: bool) -> void:
	var bg := Color("#233832")
	var border := Color("#687d65")
	if is_unit_cell:
		bg = Color("#314b3f")
		border = Color("#93aa83")
	if selected:
		bg = Color("#334c3c")
		border = Color("#b8e295")
	if hovered:
		bg = Color("#3a5345")
		border = Color("#eee6bf")
	_UIPanelStyle.apply_chamfer_panel(cell, 3, 2, bg, border, 0.0, 0.0)

static func build_item_info_for_instance(inst: ItemInstance, stack_index: int = -1) -> Dictionary:
	if inst == null:
		return {}
	return {
		"item_id": inst.item_id,
		"stack_index": stack_index,
		"unit_index": 0,
		"durability": inst.durability,
		"inst": inst,
		"count": inst.count,
		"is_expanded_unit": false,
	}

static func populate_item_slot_contents(inner: Control, info: Dictionary, cell_size: int) -> void:
	if inner == null or info.is_empty():
		return
	var item_id := String(info.get("item_id", ""))
	if item_id.is_empty():
		return

	add_centered_icon(inner, _Icons.get_icon(item_id), maxi(32, floori(float(cell_size - 2) / 32.0) * 32), -2)

	# Container fill indicator (top-left blue/cyan bar if container is non-empty)
	var inst: ItemInstance = info.get("inst", null)
	var def := ItemDatabase.get_item(item_id)
	if def != null and (def.is_container or def.is_chargeable_weapon()) and inst != null and not inst.contents.is_empty():
		var cap := maxf(0.001, inst.get_channel_capacity())
		var ratio := clampf(inst.get_contents_total_units() / cap, 0.0, 1.0)
		var fill_bg := ColorRect.new()
		fill_bg.color = Color(0.05, 0.07, 0.11, 0.85)
		fill_bg.anchor_left = 0.0
		fill_bg.anchor_right = 0.0
		fill_bg.anchor_top = 0.0
		fill_bg.anchor_bottom = 0.0
		fill_bg.offset_left = 6
		fill_bg.offset_top = 6
		fill_bg.offset_right = 14
		fill_bg.offset_bottom = cell_size - 16
		fill_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		inner.add_child(fill_bg)

		var fill_fg := ColorRect.new()
		fill_fg.color = Color(0.32, 0.86, 0.96, 0.95)
		fill_fg.anchor_left = 0.0
		fill_fg.anchor_right = 1.0
		fill_fg.anchor_top = 1.0 - ratio
		fill_fg.anchor_bottom = 1.0
		fill_fg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		fill_bg.add_child(fill_fg)

	# Count badge (bottom-right) when count > 1
	var count_val: int = int(info.get("count", 1))
	if count_val > 1:
		var badge := Label.new()
		badge.text = "×%d" % count_val
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		badge.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		badge.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		badge.offset_right = -5
		badge.offset_bottom = -5 if float(info.get("durability", 100)) >= 100 else -9
		badge.add_theme_font_size_override("font_size", 16)
		badge.add_theme_color_override("font_color", Color(1.0, 0.98, 0.86))
		badge.add_theme_color_override("font_outline_color", Color(0.04, 0.05, 0.08, 0.95))
		badge.add_theme_constant_override("outline_size", 4)
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		inner.add_child(badge)

	# Full-condition stacks stay visually quiet. Damage and single-unit inspection
	# retain the condition strip next to the exact percentage in the detail view.
	var dur: float = clampf(float(info.get("durability", 100.0)), 0.0, 100.0)
	if dur >= 100.0 and not info.get("is_expanded_unit", false):
		return
	var bar_bg := ColorRect.new()
	bar_bg.color = Color(0.05, 0.06, 0.09, 0.92)
	bar_bg.anchor_left = 0.0
	bar_bg.anchor_right = 1.0
	bar_bg.anchor_top = 1.0
	bar_bg.anchor_bottom = 1.0
	bar_bg.offset_left = 5
	bar_bg.offset_right = -5
	bar_bg.offset_top = -8
	bar_bg.offset_bottom = -3
	bar_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(bar_bg)

	var bar_fill := ColorRect.new()
	bar_fill.color = _durability_color(dur)
	bar_fill.anchor_left = 0.0
	bar_fill.anchor_right = clampf(dur / 100.0, 0.0, 1.0)
	bar_fill.anchor_top = 0.0
	bar_fill.anchor_bottom = 1.0
	bar_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar_bg.add_child(bar_fill)

static func add_centered_icon(parent: Control, texture: Texture2D, pixels: int, y_offset: int = 0) -> TextureRect:
	var icon := TextureRect.new()
	icon.name = "PixelIcon"
	icon.texture = texture
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(icon)
	icon.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	icon.offset_left = -pixels * 0.5
	icon.offset_right = pixels * 0.5
	icon.offset_top = -pixels * 0.5 + y_offset
	icon.offset_bottom = pixels * 0.5 + y_offset
	return icon

static func add_drag_symbol(parent: Control) -> TextureRect:
	var icon := TextureRect.new()
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(icon)
	icon.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	icon.offset_left = -25
	icon.offset_top = -25
	icon.offset_right = -3
	icon.offset_bottom = -3
	return icon

func _expand_group(grp: Dictionary, anchor_cell: Control) -> void:
	if not is_inside_tree() or _is_dragging or _grid == null:
		return
	var grp_key := String(grp.get("key", ""))
	if not _expanded_group_key.is_empty() and _expanded_group_key == grp_key:
		return

	_collapse_expanded(true)

	if not is_instance_valid(anchor_cell) or anchor_cell.get_parent() != _grid:
		return

	var units: Array = grp.get("units", [])
	if units.size() <= 1:
		return

	var insert_idx := anchor_cell.get_index()
	_expanded_group_key = grp_key
	_expanded_collapsed_cell = anchor_cell
	_expanded_unit_cells.clear()
	_collapse_grace_timer = 0.0
	anchor_cell.visible = false
	queue_redraw()

	_expand_tween = create_tween()
	_expand_tween.set_parallel(true)

	for i in range(units.size()):
		var u_cell := _create_cell(units[i], grp, true)
		u_cell.pivot_offset = Vector2(float(_cell_size) * 0.5, float(_cell_size) * 0.5)
		u_cell.scale = Vector2(0.86, 0.86)
		u_cell.modulate.a = 0.25
		_grid.add_child(u_cell)
		_grid.move_child(u_cell, insert_idx + 1 + i)
		_expanded_unit_cells.append(u_cell)
		_expand_tween.tween_property(u_cell, "scale", Vector2.ONE, EXPAND_ANIM_SEC).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_expand_tween.tween_property(u_cell, "modulate:a", 1.0, EXPAND_ANIM_SEC).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

func _collapse_expanded(_immediate: bool = false) -> void:
	if _expand_tween != null and _expand_tween.is_valid():
		_expand_tween.kill()
	_expand_tween = null
	_expanded_group_key = ""
	_collapse_grace_timer = 0.0

	for u_cell in _expanded_unit_cells:
		if is_instance_valid(u_cell):
			if _grid != null and u_cell.get_parent() == _grid:
				_grid.remove_child(u_cell)
			u_cell.queue_free()
	_expanded_unit_cells.clear()
	queue_redraw()

	if _expanded_collapsed_cell != null and is_instance_valid(_expanded_collapsed_cell):
		_expanded_collapsed_cell.visible = true
		if _expanded_collapsed_cell is PanelContainer:
			var c_key := String(_expanded_collapsed_cell.get_meta("_group_key", ""))
			var c_sel := (not c_key.is_empty() and c_key == _selected_group_key)
			_style_cell(_expanded_collapsed_cell as PanelContainer, false, c_sel, false)
	_expanded_collapsed_cell = null

func _process(delta: float) -> void:
	if not _expanded_group_key.is_empty() and not _is_dragging:
		var mpos := get_viewport().get_mouse_position()
		var in_expanded := false
		var any_laid_out := false
		for u_cell in _expanded_unit_cells:
			if is_instance_valid(u_cell):
				var r := u_cell.get_global_rect()
				if r.size.x > 1.0 and r.size.y > 1.0:
					any_laid_out = true
					if r.grow(10.0).has_point(mpos):
						in_expanded = true
						break
		if not any_laid_out and not _expanded_unit_cells.is_empty():
			return
		if in_expanded:
			_collapse_grace_timer = 0.0
		else:
			_collapse_grace_timer += delta
			if _collapse_grace_timer >= COLLAPSE_GRACE_SEC:
				_collapse_expanded(false)
				if _is_hovering_any:
					_is_hovering_any = false
					item_hover_ended.emit()

func item_at(global_pos: Vector2) -> ItemInstance:
	if _grid == null or not get_global_rect().has_point(global_pos):
		return null
	for cell in _grid.get_children():
		if cell is Control and cell.is_visible_in_tree() and cell.get_global_rect().has_point(global_pos):
			return cell.get_meta("_item_instance", null) as ItemInstance
	return null

func _input(event: InputEvent) -> void:
	if not _press_active or not is_visible_in_tree():
		return

	if event is InputEventMouseMotion:
		var cur_pos := get_viewport().get_mouse_position()
		if not _is_dragging and cur_pos.distance_to(_press_start_pos) > DRAG_THRESHOLD_PX:
			_start_drag(cur_pos)
		elif _is_dragging:
			_update_drag_ghost(cur_pos)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
			var release_pos := get_viewport().get_mouse_position()
			var was_dragging := _is_dragging
			var info := _press_info.duplicate()
			var grp_key := String(info.get("_group_key", ""))
			info.erase("_group_key")

			cancel_drag()

			if was_dragging:
				var is_outside := _bounds_control != null and not _bounds_control.get_global_rect().has_point(release_pos)
				if is_outside:
					var warp_locked := warp_controller != null and warp_controller.is_warping
					if not warp_locked:
						var inst: ItemInstance = info.get("inst", null)
						var drop_count: int = 1 if bool(info.get("is_expanded_unit", false)) else (inst.count if inst != null else int(info.get("count", 1)))
						_collapse_expanded(true)
						item_dragged_outside.emit(int(info.get("stack_index", -1)), maxi(1, drop_count))
				else:
					item_dropped_at.emit(info, release_pos)
			else:
				_selected_group_key = grp_key
				item_clicked.emit(info)

func _start_drag(cur_pos: Vector2) -> void:
	_is_dragging = true
	_drag_ghost = PanelContainer.new()
	_drag_ghost.top_level = true
	_drag_ghost.z_index = 120
	_drag_ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drag_ghost.custom_minimum_size = Vector2(_cell_size, _cell_size)
	_UIPanelStyle.apply_chamfer_panel(_drag_ghost, 3, 2, Color(0.16, 0.17, 0.19, 0.92), Color(1.0, 1.0, 1.0, 0.98), 0.0, 0.0)

	var inner := Control.new()
	inner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drag_ghost.add_child(inner)

	var item_id := String(_press_info.get("item_id", ""))
	add_centered_icon(inner, _Icons.get_icon(item_id), maxi(32, floori(float(_cell_size - 2) / 32.0) * 32), -3)

	_drag_ghost_hint = Label.new()
	_drag_ghost_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_drag_ghost_hint.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_drag_ghost_hint.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_drag_ghost_hint.offset_bottom = -2
	_drag_ghost_hint.add_theme_font_size_override("font_size", 13)
	_drag_ghost_hint.add_theme_color_override("font_outline_color", Color(0.04, 0.05, 0.08, 0.95))
	_drag_ghost_hint.add_theme_constant_override("outline_size", 3)
	_drag_ghost_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(_drag_ghost_hint)
	_drag_symbol = add_drag_symbol(inner)

	add_child(_drag_ghost)
	_update_drag_ghost(cur_pos)

func _update_drag_ghost(cur_pos: Vector2) -> void:
	if _drag_ghost == null or not is_instance_valid(_drag_ghost):
		return
	_drag_ghost.global_position = cur_pos - Vector2(float(_cell_size) * 0.5, float(_cell_size) * 0.5)
	var is_outside := _bounds_control != null and not _bounds_control.get_global_rect().has_point(cur_pos)
	var warp_locked := warp_controller != null and warp_controller.is_warping
	_drag_symbol.visible = is_outside
	_drag_ghost_hint.visible = not is_outside
	if is_outside:
		if warp_locked:
			_UIPanelStyle.apply_chamfer_panel(_drag_ghost, 3, 2, Color(0.28, 0.14, 0.14, 0.90), Color(0.95, 0.45, 0.45, 0.95), 0.0, 0.0)
			_drag_symbol.texture = _Icons.get_symbol("close")
		else:
			_UIPanelStyle.apply_chamfer_panel(_drag_ghost, 3, 2, Color(0.26, 0.18, 0.10, 0.92), Color(1.0, 0.78, 0.36, 1.0), 0.0, 0.0)
			_drag_symbol.texture = _Icons.get_symbol("drop")
	else:
		_UIPanelStyle.apply_chamfer_panel(_drag_ghost, 3, 2, Color(0.16, 0.17, 0.19, 0.92), Color(1.0, 1.0, 1.0, 0.98), 0.0, 0.0)
		var inst: ItemInstance = _press_info.get("inst", null)
		var cnt: int = 1 if bool(_press_info.get("is_expanded_unit", false)) else (inst.count if inst != null else int(_press_info.get("count", 1)))
		_drag_ghost_hint.text = "×%d" % cnt if cnt > 1 else ""
		_drag_ghost_hint.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0))

func cancel_drag() -> void:
	_press_active = false
	_is_dragging = false
	_press_info = {}
	if _drag_ghost != null and is_instance_valid(_drag_ghost):
		_drag_ghost.queue_free()
	_drag_ghost = null
	_drag_ghost_hint = null
	_drag_symbol = null

static func _durability_color(dur: float) -> Color:
	if dur >= 65.0:
		return Color(0.32, 0.86, 0.56)
	if dur >= 30.0:
		return Color(0.95, 0.72, 0.25)
	return Color(0.95, 0.34, 0.30)
