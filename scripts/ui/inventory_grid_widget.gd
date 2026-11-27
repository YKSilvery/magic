class_name InventoryGridWidget
extends ScrollContainer

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")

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
var _empty_lbl: Label = null
var _selected_group_key: String = ""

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

func _exit_tree() -> void:
	_cancel_drag()
	_collapse_expanded(true)

func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED:
		if not is_visible_in_tree():
			_cancel_drag()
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
	refresh()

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

func setup(p_inventory: Inventory, p_warp_controller: WarpController = null) -> void:
	if inventory != null and inventory.inventory_changed.is_connected(refresh):
		inventory.inventory_changed.disconnect(refresh)
	inventory = p_inventory
	warp_controller = p_warp_controller
	if inventory != null and not inventory.inventory_changed.is_connected(refresh):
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

	_empty_lbl = Label.new()
	_empty_lbl.text = "（背包为空）"
	_empty_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	_empty_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_empty_lbl.add_theme_font_size_override("font_size", 18)
	_empty_lbl.add_theme_color_override("font_color", Color(0.68, 0.74, 0.82))
	_empty_lbl.visible = false
	wrap.add_child(_empty_lbl)

func refresh() -> void:
	_ensure_grid()
	_recompute_auto_columns()
	_collapse_expanded(true)
	_cancel_drag()

	for child in _grid.get_children():
		_grid.remove_child(child)
		child.queue_free()
	_groups.clear()

	if inventory == null or inventory.stacks.is_empty():
		_empty_lbl.visible = true
		return
	_empty_lbl.visible = false

	_groups = _build_groups()
	for grp in _groups:
		var cell := _create_cell(grp["collapsed_info"], grp, false)
		_grid.add_child(cell)

func _build_groups() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var stackable_map: Dictionary = {} # item_id -> index in result

	for i in range(inventory.stacks.size()):
		var inst := inventory.stacks[i]
		if inst == null or inst.count <= 0:
			continue
		var def := inst.get_def()
		if def == null:
			continue

		var is_stackable := (def.max_stack > 1 and not def.is_container and not def.is_mortar_tool and inst.contents.is_empty())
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
			var grp_key := "single:%d" % i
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
	var bg := Color(0.10, 0.11, 0.13, 0.94)
	var border := Color(0.92, 0.92, 0.94, 0.85)
	if is_unit_cell:
		bg = Color(0.22, 0.23, 0.25, 0.96)
		border = Color(1.0, 1.0, 1.0, 1.0)
	if selected:
		bg = Color(0.20, 0.21, 0.24, 0.98)
		border = Color(1.0, 1.0, 1.0, 1.0)
	if hovered:
		bg = Color(0.28, 0.29, 0.32, 0.98)
		border = Color(1.0, 1.0, 1.0, 1.0)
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

	# Static 3D item icon
	var icon_vp := _build_static_3d_icon(item_id)
	icon_vp.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	icon_vp.offset_left = 4
	icon_vp.offset_top = 4
	icon_vp.offset_right = -4
	icon_vp.offset_bottom = -10
	inner.add_child(icon_vp)

	# Container fill indicator (top-left blue/cyan bar if container is non-empty)
	var inst: ItemInstance = info.get("inst", null)
	var def := ItemDatabase.get_item(item_id)
	if def != null and def.is_container and inst != null and not inst.contents.is_empty():
		var cap := maxf(0.001, def.container_capacity)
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
		badge.offset_bottom = -9
		badge.add_theme_font_size_override("font_size", 16)
		badge.add_theme_color_override("font_color", Color(1.0, 0.98, 0.86))
		badge.add_theme_color_override("font_outline_color", Color(0.04, 0.05, 0.08, 0.95))
		badge.add_theme_constant_override("outline_size", 4)
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		inner.add_child(badge)

	# Crisp horizontal durability bar along bottom edge
	var dur: float = clampf(float(info.get("durability", 100.0)), 0.0, 100.0)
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

static func _build_static_3d_icon(item_id: String) -> SubViewportContainer:
	var vp_c := SubViewportContainer.new()
	vp_c.stretch = true
	vp_c.stretch_shrink = 2
	vp_c.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	vp_c.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.gui_disable_input = true
	vp_c.add_child(vp)

	var root3d := Node3D.new()
	vp.add_child(root3d)

	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.72, 0.78, 0.88)
	env.ambient_light_energy = 1.05
	we.environment = env
	root3d.add_child(we)

	var dl := DirectionalLight3D.new()
	dl.rotation_degrees = Vector3(-38.0, 32.0, 0.0)
	dl.light_energy = 1.15
	dl.shadow_enabled = true
	root3d.add_child(dl)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 0.95
	cam.position = Vector3(0.0, 0.12, 3.2)
	cam.rotation_degrees = Vector3(-5.0, 0.0, 0.0)
	root3d.add_child(cam)

	var holder := Node3D.new()
	holder.rotation_degrees = Vector3(14.0, 34.0, 0.0)
	root3d.add_child(holder)

	var vis := ItemMeshBuilder.build_item_visual(item_id, 1.35)
	var aabb := ItemMeshBuilder.compute_local_aabb(vis, true)
	if aabb.size != Vector3.ZERO:
		vis.position = -aabb.get_center()
	holder.add_child(vis)

	return vp_c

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

			_cancel_drag()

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
	var icon_vp := _build_static_3d_icon(item_id)
	icon_vp.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	icon_vp.offset_left = 4
	icon_vp.offset_top = 4
	icon_vp.offset_right = -4
	icon_vp.offset_bottom = -14
	inner.add_child(icon_vp)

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

	add_child(_drag_ghost)
	_update_drag_ghost(cur_pos)

func _update_drag_ghost(cur_pos: Vector2) -> void:
	if _drag_ghost == null or not is_instance_valid(_drag_ghost):
		return
	_drag_ghost.global_position = cur_pos - Vector2(float(_cell_size) * 0.5, float(_cell_size) * 0.5)
	var is_outside := _bounds_control != null and not _bounds_control.get_global_rect().has_point(cur_pos)
	var warp_locked := warp_controller != null and warp_controller.is_warping
	if is_outside:
		if warp_locked:
			_UIPanelStyle.apply_chamfer_panel(_drag_ghost, 3, 2, Color(0.28, 0.14, 0.14, 0.90), Color(0.95, 0.45, 0.45, 0.95), 0.0, 0.0)
			_drag_ghost_hint.text = "跃迁锁定"
			_drag_ghost_hint.add_theme_color_override("font_color", Color(1.0, 0.55, 0.55))
		else:
			_UIPanelStyle.apply_chamfer_panel(_drag_ghost, 3, 2, Color(0.26, 0.18, 0.10, 0.92), Color(1.0, 0.78, 0.36, 1.0), 0.0, 0.0)
			_drag_ghost_hint.text = "松手吐出"
			_drag_ghost_hint.add_theme_color_override("font_color", Color(1.0, 0.88, 0.45))
	else:
		_UIPanelStyle.apply_chamfer_panel(_drag_ghost, 3, 2, Color(0.16, 0.17, 0.19, 0.92), Color(1.0, 1.0, 1.0, 0.98), 0.0, 0.0)
		var inst: ItemInstance = _press_info.get("inst", null)
		var cnt: int = 1 if bool(_press_info.get("is_expanded_unit", false)) else (inst.count if inst != null else int(_press_info.get("count", 1)))
		_drag_ghost_hint.text = "×%d" % cnt if cnt > 1 else ""
		_drag_ghost_hint.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0))

func _cancel_drag() -> void:
	_press_active = false
	_is_dragging = false
	_press_info = {}
	if _drag_ghost != null and is_instance_valid(_drag_ghost):
		_drag_ghost.queue_free()
	_drag_ghost = null
	_drag_ghost_hint = null

static func _durability_color(dur: float) -> Color:
	if dur >= 65.0:
		return Color(0.32, 0.86, 0.56)
	if dur >= 30.0:
		return Color(0.95, 0.72, 0.25)
	return Color(0.95, 0.34, 0.30)
