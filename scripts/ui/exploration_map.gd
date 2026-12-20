extends Control

signal portal_selected(source: Node3D, destination: Node3D)
signal local_waypoint_changed(active: bool, world_xz: Vector2, color: Color)

# Transparent texels are undiscovered. The opaque black dial beneath them is the fog.
const RESOLUTION := 768
const SIGHT_RADIUS_M := 14.0
const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")
# Lab-paper dial: a paper bezel with slate ink around a slate fog disc.
const RIM := _UIPanelStyle.SURFACE
const BRASS := _UIPanelStyle.MUTED
const CREAM := _UIPanelStyle.PAPER
const FOG := Color("#232a32")
const SCRIM := Color(0.09, 0.11, 0.13, 0.88)
const DIAL_SHADOW := Color(0.06, 0.10, 0.08, 0.45)

var world: WorldController
var player: Node3D
var _world_def: WorldDefinition
var _chart: Image
var _pending_reveals: Array[Dictionary] = []
const REVEAL_BUDGET_USEC := 1200
var _texture: ImageTexture
var _dirty := false
var _last_cell := Vector2i(-1, -1)
var _explored_count := 0
var _land_mask := PackedByteArray()
var _land_pixels := 0
var _source: Node3D
var _remote_teleport_mode := false
var _choosing_destination := false
var _local_waypoint_active: bool = false
var _local_waypoint_xz: Vector2 = Vector2.ZERO
var _tutorial_mode: bool = false
var _debug_reveal_all: bool = false

const MapInk := preload("res://scripts/ui/map_ink.gd")
enum MapTool { PAN, PEN, ERASE }
var _ink := MapInk.new()
var _tool := MapTool.PAN
var _color_index := 0
var _ink_bar: HBoxContainer
var _modes: Array[Button] = []
var _swatches: Array[Button] = []
var _undo_btn: Button

const MIN_ZOOM := 1.0
const MAX_ZOOM := 4.0
const ZOOM_STEP := 1.2
const DRAG_THRESHOLD_PX := 6.0

var _zoom := MIN_ZOOM
var _pan_offset := Vector2.ZERO
var _dragging := false
var _drag_button := 0
var _drag_start_pos := Vector2.ZERO
var _drag_last_pos := Vector2.ZERO
var _drag_moved := false
var _help_btn: Button = null

const PORTAL_BLUE := Color("#75dbff")
const BROKEN_STONE := Color("#bdafa0")
const LANTERN_LIT_GOLD := Color("#ffcf6e")
const LANTERN_LIT_CORE := Color("#fff5cc")
const LANTERN_COLLAPSED_GRAY := Color("#6a7078")
const LANTERN_UNLIT_DEBUG := Color("#7ad6ff")
const LANTERN_DEBUG_LINK := Color(0.55, 0.88, 1.0, 0.35)
const HOME_GOLD := _UIPanelStyle.HAZARD
const MARKER_INK := _UIPanelStyle.INK
const LOCAL_SLIME_FALLBACK := Color("#78e692")
const REMOTE_SLIME_FALLBACK := Color("#75dbff")

func _ready() -> void:
	hidden.connect(func():
		_source = null
		_remote_teleport_mode = false
		_choosing_destination = false
		reset_view()
	)
	visibility_changed.connect(func():
		if visible:
			_ink_bar.visible = not _choosing_destination
			_set_map_tool(MapTool.PAN)
			reset_view()
	)
	hide()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	theme = _UIPanelStyle.get_pixel_theme()
	_help_btn = _UIPanelStyle.make_help_button("滚轮缩放 · 中键拖动 · R 重置视角\n手绘仅自己可见，随本层存档 · Ctrl/⌘ + Z 撤销\n右键设置或取消唯一导航点 · M/Esc 关闭")
	_help_btn.anchor_left = 1.0
	_help_btn.anchor_right = 1.0
	_help_btn.anchor_top = 0.0
	_help_btn.anchor_bottom = 0.0
	_help_btn.offset_left = -44.0
	_help_btn.offset_right = -16.0
	_help_btn.offset_top = 16.0
	_help_btn.offset_bottom = 44.0
	add_child(_help_btn)
	_build_ink_toolbar()

func _build_ink_toolbar() -> void:
	_ink_bar = HBoxContainer.new()
	_ink_bar.name = "MapTools"
	_ink_bar.add_theme_constant_override("separation", 5)
	add_child(_ink_bar)
	for caption in ["移动", "画笔", "擦除"]:
		var button := _tool_button(caption)
		button.toggle_mode = true
		var mode := _modes.size()
		button.pressed.connect(_set_map_tool.bind(mode))
		_modes.append(button)
	_modes[0].tooltip_text = "拖动地图，双击重置视角"
	_modes[1].tooltip_text = "左键画线或点一下，按住中键平移"
	_modes[2].tooltip_text = "左键擦除整笔，拖动可连续擦除"
	for i in MapInk.COLORS.size():
		var swatch := _tool_button("")
		var color: Color = MapInk.COLORS[i]
		swatch.tooltip_text = ["琥珀黄", "珊瑚红", "冰蓝", "米白"][i]
		swatch.accessibility_name = swatch.tooltip_text
		swatch.custom_minimum_size.x = 34
		for state in ["normal", "hover", "pressed"]:
			swatch.add_theme_stylebox_override(state, _UIPanelStyle.pixel_button_box(
					color.lightened(0.15) if state == "hover" else color, "pressed" if state == "pressed" else "raised", 2, 2))
		swatch.pressed.connect(_select_ink.bind(i))
		_swatches.append(swatch)
	_undo_btn = _tool_button("撤销")
	_undo_btn.tooltip_text = "撤销上一次绘制或擦除（Ctrl / ⌘ + Z）"
	_undo_btn.pressed.connect(_undo_ink)
	_select_ink(0)
	_set_map_tool(MapTool.PAN)
	resized.connect(_position_ink_bar)
	_position_ink_bar()

func _tool_button(caption: String) -> Button:
	var button := Button.new()
	button.text = caption
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(60, 34)
	button.add_theme_font_size_override("font_size", 16)
	_ink_bar.add_child(button)
	return button

func _position_ink_bar() -> void:
	var factor := _ui_scale()
	_ink_bar.reset_size()
	_ink_bar.scale = Vector2.ONE * factor
	_ink_bar.position = Vector2((size.x - _ink_bar.size.x * factor) * 0.5, size.y - 44.0 * factor).round()

func _select_ink(index: int) -> void:
	_color_index = index
	for i in _swatches.size():
		_swatches[i].text = "◆" if index == i else ""
	_set_map_tool(MapTool.PEN)

func _set_map_tool(mode: int) -> void:
	_ink.end()
	_dragging = false
	_tool = mode
	for i in _modes.size():
		_modes[i].set_pressed_no_signal(i == mode)
	_undo_btn.disabled = not _ink.can_undo()
	mouse_default_cursor_shape = Control.CURSOR_ARROW if mode == MapTool.PAN else Control.CURSOR_CROSS
	queue_redraw()

func _undo_ink() -> void:
	_ink.undo()
	_undo_btn.disabled = not _ink.can_undo()
	queue_redraw()

func restore_notes(rows: Variant) -> void:
	if _world_def != null:
		_ink.restore(rows, _world_def.size_m * 0.5)
		_set_map_tool(MapTool.PAN)

func serialize_notes() -> Array:
	return _ink.serialize()

func mark_record_tent(log_data: Dictionary) -> bool:
	if _world_def == null or _tutorial_mode or log_data.get("world") != _world_def.id \
			or int(log_data.get("layer", -1)) != _world_def.layer or int(log_data.get("seed", -1)) != _world_def.world_seed:
		return false
	if not log_data.has("x") or not log_data.has("z"):
		return false
	var pos := Vector2(log_data.x, log_data.z)
	if not pos.is_finite():
		return false
	var radius := minf(12.0, _world_def.size_m * 0.5 - pos.length() - 0.02)
	if radius <= 0.0:
		return false
	# Trace the silhouette and the open flap with the cyan field pen.
	var points := PackedVector2Array([Vector2(-0.85, 0.52), Vector2(0, -1), Vector2(0.85, 0.52),
		Vector2(-0.85, 0.52), Vector2(-0.26, 0.52), Vector2(0, -0.19), Vector2(0.26, 0.52)])
	if not _ink.stamp(2, Transform2D(0.0, Vector2.ONE * radius, 0.0, pos) * points):
		return false
	_undo_btn.disabled = not _ink.can_undo()
	queue_redraw()
	return true

func _ink_input(event: InputEvent) -> bool:
	if _tool == MapTool.PAN or _choosing_destination or _world_def == null:
		return false
	if event is InputEventMouseButton:
		if event.button_index != MOUSE_BUTTON_LEFT:
			if event.pressed:
				_ink.end()
			return false
		if not event.pressed:
			if not _ink.active():
				return false
			if _tool == MapTool.PEN and _is_inside_dial(event.position / _ui_scale(), 2.0):
				_sample_ink(event.position)
			_ink.end()
			return true
		if not _is_inside_dial(event.position / _ui_scale(), 2.0):
			return false
		_dragging = false
		_ink.begin(_color_index, _tool == MapTool.ERASE)
	elif event is InputEventMouseMotion and _ink.active():
		if not _is_inside_dial(event.position / _ui_scale(), 2.0):
			_ink.end()
			return true
	else:
		return false
	_sample_ink(event.position)
	return true

func _sample_ink(at: Vector2) -> void:
	var units_per_pixel := _world_def.size_m * 0.5 / (_dial_radius() * _zoom)
	_ink.sample(_dial_to_world_xz(at), units_per_pixel)
	_undo_btn.disabled = not _ink.can_undo()
	queue_redraw()

func _draw_notes(center: Vector2, radius: float) -> void:
	var scale_factor := _zoom * _dial_radius() * 2.0 / _world_def.size_m
	var xf := Transform2D(Vector2.RIGHT * scale_factor, Vector2.DOWN * scale_factor, center + _pan_offset)
	for stroke in _ink.strokes:
		var points: PackedVector2Array = xf * stroke.points
		var color: Color = MapInk.COLORS[stroke.color]
		if points.size() == 1:
			if _is_inside_dial(points[0], 3.0):
				draw_circle(points[0], 3.0, MARKER_INK)
				draw_circle(points[0], 2.0, color)
			continue
		var bounds := Rect2(points[0], Vector2.ZERO)
		for point in points:
			bounds = bounds.expand(point)
		var farthest := (bounds.get_center() - center).abs() + bounds.size * 0.5
		if farthest.length() <= radius - 2.0:
			draw_polyline(points, MARKER_INK, 4.0, true)
			draw_polyline(points, color, 2.3, true)
		elif bounds.intersects(Rect2(center - Vector2.ONE * radius, Vector2.ONE * radius * 2.0), true):
			for width in [4.0, 2.3]:
				for i in range(1, points.size()):
					_draw_clipped_dial_line(points[i-1], points[i], center, radius - 2.0, MARKER_INK if width == 4.0 else color, width)

func setup(controller: WorldController, subject: Node3D) -> void:
	world = controller
	player = subject
	_debug_reveal_all = false
	world.world_loaded.connect(_start_chart)
	if world.get_current_world_def() != null:
		_start_chart(world.get_current_world_def())

func setup_tutorial_chart(size_m: float = 28.0) -> void:
	hide()
	_ink.reset()
	_tutorial_mode = true
	_debug_reveal_all = false
	var def := WorldDefinition.new()
	def.id = "tutorial_prep"
	def.size_m = maxf(8.0, size_m)
	def.display_name = "准备空间·实操演练场"
	_world_def = def
	_pending_reveals.clear()
	_chart = Image.create_empty(RESOLUTION, RESOLUTION, false, Image.FORMAT_RGBA8)
	_chart.fill(Color.TRANSPARENT)
	_land_mask.resize(RESOLUTION * RESOLUTION)
	_land_pixels = 0
	_explored_count = 0
	var half_size := def.size_m * 0.5
	var floor_base := Color("#d8d2c2")
	var floor_grid := Color("#c4bdaa")
	var floor_rim := Color("#b8b19d")
	var grid_step := 4.0
	var grid_half_line := def.size_m / float(RESOLUTION) * 1.15
	for y in RESOLUTION:
		for x in RESOLUTION:
			var point := ((Vector2(x, y) + Vector2.ONE * 0.5) / RESOLUTION - Vector2.ONE * 0.5) * def.size_m
			var dist := point.length()
			var inside := dist <= half_size
			_land_mask[y * RESOLUTION + x] = int(inside)
			if inside:
				_land_pixels += 1
				_explored_count += 1
				var col := floor_base
				if dist >= half_size - 0.8:
					col = floor_rim
				elif absf(fmod(absf(point.x) + grid_step * 0.5, grid_step) - grid_step * 0.5) <= grid_half_line or absf(fmod(absf(point.y) + grid_step * 0.5, grid_step) - grid_step * 0.5) <= grid_half_line:
					col = floor_grid
				_chart.set_pixel(x, y, col)
	_texture = ImageTexture.create_from_image(_chart)
	_last_cell = Vector2i(-1, -1)
	_dirty = false
	_local_waypoint_active = false
	_local_waypoint_xz = Vector2.ZERO
	local_waypoint_changed.emit(false, Vector2.ZERO, Color.WHITE)
	var coop := _get_coop_session()
	if coop != null and coop.has_method("clear_all_waypoints"):
		coop.call("clear_all_waypoints")

func clear_tutorial_chart() -> void:
	_tutorial_mode = false
	_debug_reveal_all = false
	clear_local_waypoint()
	hide()
	if world != null and world.get_current_world_def() != null:
		_start_chart(world.get_current_world_def())
	else:
		_world_def = null
		_chart = null
		_texture = null
		_dirty = false

func _start_chart(definition: WorldDefinition) -> void:
	hide()
	_tutorial_mode = false
	_debug_reveal_all = false
	_ink.reset()
	_world_def = definition
	_pending_reveals.clear()
	_chart = Image.create_empty(RESOLUTION, RESOLUTION, false, Image.FORMAT_RGBA8)
	_chart.fill(Color.TRANSPARENT)
	_land_mask.resize(RESOLUTION * RESOLUTION)
	_land_pixels = 0
	var turf := world.get_turf_map()
	for y in RESOLUTION:
		for x in RESOLUTION:
			var point := ((Vector2(x,y) + Vector2.ONE * 0.5) / RESOLUTION - Vector2.ONE * 0.5) * definition.size_m
			var inside := turf.rim.contains(point) if turf != null else point.length() <= definition.size_m * 0.5
			_land_mask[y*RESOLUTION+x] = int(inside)
			_land_pixels += int(inside)
	_texture = null
	_last_cell = Vector2i(-1, -1)
	_explored_count = 0
	_dirty = true
	_local_waypoint_active = false
	_local_waypoint_xz = Vector2.ZERO
	local_waypoint_changed.emit(false, Vector2.ZERO, Color.WHITE)
	var coop := _get_coop_session()
	if coop != null and coop.has_method("clear_all_waypoints"):
		coop.call("clear_all_waypoints")

func _process(_delta: float) -> void:
	if _world_def == null:
		return
	if not _tutorial_mode and (world == null or world.get_current_world_def() != _world_def):
		return
	if not _tutorial_mode and is_instance_valid(player):
		var pos := Vector2(player.global_position.x, player.global_position.z)
		var meters_per_cell := _world_def.size_m / float(RESOLUTION)
		var grid_pos := (pos / _world_def.size_m + Vector2.ONE * 0.5) * RESOLUTION
		var cell := Vector2i(grid_pos.floor())
		if cell != _last_cell and _explored_count < _land_pixels:
			_last_cell = cell
			_reveal(grid_pos, meters_per_cell)
	if not _pending_reveals.is_empty():
		_process_reveals()
	if _choosing_destination and not _can_depart():
		hide()
	if visible and _dirty:
		if _texture == null:
			_texture = ImageTexture.create_from_image(_chart)
		else:
			_texture.update(_chart)
		_dirty = false
	if visible:
		queue_redraw()

func reveal_around_world_pos(world_pos: Vector3, radius: float) -> void:
	if _tutorial_mode or _world_def == null or _chart == null or world == null:
		return
	if world.get_current_world_def() != _world_def or radius <= 0.0:
		return
	if _explored_count >= _land_pixels:
		return
	var pos := Vector2(world_pos.x, world_pos.z)
	var meters_per_cell := _world_def.size_m / float(RESOLUTION)
	if meters_per_cell <= 0.0:
		return
	var grid_pos := (pos / _world_def.size_m + Vector2.ONE * 0.5) * RESOLUTION
	# Lanterns reveal tens of thousands of texels. Spread terrain sampling
	# across frames, including when the map is closed.
	var sight := radius / meters_per_cell
	for job in _pending_reveals:
		if job.center == grid_pos and job.radius >= sight:
			return
	_pending_reveals.append({"center": grid_pos, "radius": sight, "scale": meters_per_cell,
			"row": maxi(0, floori(grid_pos.y - sight)), "end": mini(RESOLUTION, ceili(grid_pos.y + sight))})

func _process_reveals() -> void:
	var deadline := Time.get_ticks_usec() + REVEAL_BUDGET_USEC
	while not _pending_reveals.is_empty():
		var job := _pending_reveals[0]
		if job.row >= job.end:
			_pending_reveals.pop_front()
			continue
		_reveal(job.center, job.scale, job.radius, job.row, job.row + 1)
		job.row += 1
		if Time.get_ticks_usec() >= deadline:
			break

func reveal_all_for_debug() -> bool:
	if not OS.is_debug_build() or _world_def == null or world == null or world.get_current_world_def() != _world_def:
		return false
	if _explored_count < _land_pixels:
		_reveal(Vector2.ONE * (0.5 * RESOLUTION), _world_def.size_m / RESOLUTION, float(RESOLUTION))
	_debug_reveal_all = true
	queue_redraw()
	return true

func _reveal(grid_pos: Vector2, meters_per_cell: float, sight_cells: float = -1.0, first_row := 0, end_row := RESOLUTION) -> void:
	var sight := sight_cells if sight_cells > 0.0 else SIGHT_RADIUS_M / meters_per_cell
	var start := Vector2i((grid_pos - Vector2.ONE * sight).floor()).max(Vector2i.ZERO)
	var end := Vector2i((grid_pos + Vector2.ONE * sight).ceil()).min(Vector2i(RESOLUTION, RESOLUTION))
	for y in range(maxi(start.y, first_row), mini(end.y, end_row)):
		for x in range(start.x, end.x):
			if _chart.get_pixel(x, y).a != 0.0:
				continue
			var pixel := Vector2(x + 0.5, y + 0.5)
			if pixel.distance_squared_to(grid_pos) > sight * sight:
				continue
			var offset := pixel - Vector2.ONE * (0.5 * RESOLUTION)
			if _land_mask[y*RESOLUTION+x] == 0:
				continue
			var at := offset * meters_per_cell
			_chart.set_pixel(x, y, world.get_map_color_at(Vector3(at.x, 0.0, at.y)))
			_explored_count += 1
			_dirty = true

func open_portal_map(source: Node3D) -> void:
	if source == null:
		open_remote_portal_map()
		return
	if not _is_current_portal(source) or not source.is_operational():
		return
	_source = source
	_remote_teleport_mode = false
	_choosing_destination = true
	show()
	queue_redraw()

func open_remote_portal_map() -> void:
	if _tutorial_mode or _world_def == null:
		return
	_source = null
	_remote_teleport_mode = true
	_choosing_destination = true
	show()
	queue_redraw()

func is_remote_portal_mode() -> bool:
	return visible and _remote_teleport_mode

func _can_depart() -> bool:
	if _remote_teleport_mode:
		return _choosing_destination and not _tutorial_mode and _world_def != null
	return is_instance_valid(_source) and _is_current_portal(_source) and _source.is_operational() and _source.contains_player(player)

func _is_current_portal(portal: Node3D) -> bool:
	if not is_instance_valid(portal) or portal.is_queued_for_deletion() or not portal.is_in_group("portal_ruins"):
		return false
	return is_instance_valid(world) and is_instance_valid(world.world_container) and world.world_container.is_ancestor_of(portal)

func _is_current_lantern(lantern: Node3D) -> bool:
	if not is_instance_valid(lantern) or lantern.is_queued_for_deletion() or not lantern.is_in_group("waystone_lanterns"):
		return false
	return is_instance_valid(world) and is_instance_valid(world.world_container) and world.world_container.is_ancestor_of(lantern)

func is_portal_discovered(portal: Node3D) -> bool:
	if _tutorial_mode or _chart == null or not _is_current_portal(portal):
		return false
	return _is_charted(portal.global_position)

func _is_charted(point: Vector3) -> bool:
	var pos := Vector2(point.x, point.z)
	var cell := Vector2i(((pos / _world_def.size_m + Vector2.ONE * 0.5) * RESOLUTION).floor())
	return Rect2i(0, 0, RESOLUTION, RESOLUTION).has_point(cell) and _chart.get_pixelv(cell).a > 0.0

func _charted_resources() -> Array[ResourceNode]:
	var sites: Array[ResourceNode] = []
	if _tutorial_mode or _chart == null or not is_instance_valid(world) or not is_instance_valid(world.world_container):
		return sites
	for site: ResourceNode in get_tree().get_nodes_in_group("outer_resources"):
		if site.is_queued_for_deletion() or not site.is_harvestable() or not world.world_container.is_ancestor_of(site):
			continue
		if _is_charted(site.global_position) and _is_inside_dial(_dial_point(site.global_position), 6.0):
			sites.append(site)
	return sites

func get_zoom() -> float:
	return _zoom

func get_pan_offset() -> Vector2:
	return _pan_offset

func reset_view() -> void:
	_ink.end()
	_zoom = MIN_ZOOM
	_pan_offset = Vector2.ZERO
	_dragging = false
	_drag_button = 0
	_drag_moved = false
	queue_redraw()

func _clamp_pan() -> void:
	var max_pan := maxf(0.0, _dial_radius() * (_zoom - MIN_ZOOM))
	_pan_offset = _pan_offset.limit_length(max_pan)

func set_zoom_at(new_zoom: float, local_anchor: Vector2) -> void:
	var target_zoom := clampf(new_zoom, MIN_ZOOM, MAX_ZOOM)
	var center := _dial_center()
	var radius := _dial_radius()
	var anchor := local_anchor / _ui_scale()
	if anchor.distance_to(center) > radius:
		anchor = center
	var base_rel := (anchor - center - _pan_offset) / maxf(0.001, _zoom)
	_zoom = target_zoom
	_pan_offset = anchor - center - base_rel * _zoom
	_clamp_pan()
	queue_redraw()

func pan_by(local_delta: Vector2) -> void:
	if _zoom <= MIN_ZOOM + 0.0001:
		_pan_offset = Vector2.ZERO
		return
	_pan_offset += local_delta / _ui_scale()
	_clamp_pan()
	queue_redraw()

func _ui_scale() -> float:
	return maxf(0.001, minf(size.y / 720.0, size.x / 680.0))

func _dial_center() -> Vector2:
	return (size / (_ui_scale() * 2.0)).round()

func _dial_radius() -> float:
	return floorf(minf(size.x * 0.41, size.y * 0.34) / _ui_scale())

func _dial_point(position_3d: Vector3) -> Vector2:
	var half_world := _world_def.size_m * 0.5
	var base_offset := Vector2(position_3d.x, position_3d.z).limit_length(half_world) * (_dial_radius() / half_world)
	return _dial_center() + base_offset * _zoom + _pan_offset

func _dial_to_world_xz(local_point: Vector2) -> Vector2:
	if _world_def == null:
		return Vector2.ZERO
	var half_world := _world_def.size_m * 0.5
	var radius := maxf(0.001, _dial_radius())
	var dial_pos := local_point / _ui_scale()
	var base_offset := (dial_pos - _dial_center() - _pan_offset) / maxf(0.001, _zoom)
	return base_offset * (half_world / radius)

func _is_inside_dial(dial_point: Vector2, margin: float = 0.0) -> bool:
	return dial_point.distance_to(_dial_center()) <= maxf(0.0, _dial_radius() - margin)

func _is_view_modified() -> bool:
	return _zoom > MIN_ZOOM + 0.001 or not _pan_offset.is_zero_approx()

func _reset_button_rect() -> Rect2:
	var center := _snap(_dial_center())
	var radius := _dial_radius()
	var rim_width := _even(clampf(radius * 0.115, 12.0, 32.0))
	var vw := size.x / _ui_scale()
	var btn_size := Vector2(128.0, 24.0)
	var x := minf(center.x + radius + rim_width - btn_size.x, vw - btn_size.x - 12.0)
	var y := maxf(12.0, center.y - radius - rim_width - 30.0)
	return Rect2(_snap(Vector2(x, y)), btn_size)

func _portal_at(local_point: Vector2) -> Node3D:
	var dial_cursor := local_point / _ui_scale()
	if not _is_inside_dial(dial_cursor):
		return null
	var nearest: Node3D
	var distance := 12.0 * 12.0
	for gate: Node3D in get_tree().get_nodes_in_group("portal_ruins"):
		if not is_portal_discovered(gate):
			continue
		var gate_pos := _dial_point(gate.global_position)
		if not _is_inside_dial(gate_pos, 2.0):
			continue
		var d := gate_pos.distance_squared_to(dial_cursor)
		if d <= distance:
			nearest = gate
			distance = d
	return nearest

func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_R:
			reset_view()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_Z and event.is_command_or_control_pressed() and not _choosing_destination:
			_undo_ink()
			get_viewport().set_input_as_handled()

func _gui_input(event: InputEvent) -> void:
	if _ink_input(event):
		accept_event()
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			set_zoom_at(_zoom * ZOOM_STEP, mb.position)
			accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			set_zoom_at(_zoom / ZOOM_STEP, mb.position)
			accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed and mb.double_click:
			if _is_view_modified():
				reset_view()
				accept_event()
				return
		if mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT]:
			if mb.pressed:
				_dragging = true
				_drag_button = mb.button_index
				_drag_start_pos = mb.position
				_drag_last_pos = mb.position
				_drag_moved = false
			elif _dragging and mb.button_index == _drag_button:
				var was_drag := _drag_moved
				_dragging = false
				_drag_button = 0
				_drag_moved = false
				if mb.button_index == MOUSE_BUTTON_LEFT and not was_drag:
					if _is_view_modified() and _reset_button_rect().has_point(mb.position / _ui_scale()):
						reset_view()
						accept_event()
						return
					if _can_depart():
						var target := _portal_at(mb.position)
						if target != null and (_remote_teleport_mode or target != _source) and target.is_operational():
							accept_event()
							portal_selected.emit(_source, target)
				elif mb.button_index == MOUSE_BUTTON_RIGHT and not was_drag:
					if _world_def != null and _is_inside_dial(mb.position / _ui_scale()):
						var world_xz := _dial_to_world_xz(mb.position).limit_length(_world_def.size_m * 0.5)
						if _local_waypoint_active and _dial_point(Vector3(_local_waypoint_xz.x, 0.0, _local_waypoint_xz.y)).distance_to(mb.position / _ui_scale()) <= 14.0:
							clear_local_waypoint()
						else:
							set_local_waypoint(world_xz)
						accept_event()
						queue_redraw()
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		if not _drag_moved and mm.position.distance_to(_drag_start_pos) >= DRAG_THRESHOLD_PX:
			_drag_moved = true
		if _drag_moved:
			pan_by(mm.position - _drag_last_pos)
			accept_event()
		_drag_last_pos = mm.position

func _get_tooltip(at_position: Vector2) -> String:
	if _world_def == null or _tool != MapTool.PAN:
		return ""
	var gate := _portal_at(at_position)
	if gate != null:
		if gate == _source:
			return "当前传送门"
		if gate.is_operational():
			return "点击传送" if (is_instance_valid(_source) or _remote_teleport_mode) else "已修复的传送门"
		return "已褪色的传送门" if gate.is_repaired() else "破损传送门"
	var dial_cursor := at_position / _ui_scale()
	var waypoints := _collect_waypoints()
	for i in range(waypoints.size() - 1, -1, -1):
		var wp: Dictionary = waypoints[i]
		var wp_xz: Vector2 = wp["xz"]
		var wp_pos := _dial_point(Vector3(wp_xz.x, 0.0, wp_xz.y))
		if _is_inside_dial(wp_pos, 2.0) and wp_pos.distance_to(dial_cursor) <= 12.0:
			if bool(wp["is_local"]):
				return "我的标记（右键取消）"
			return "%s 的标记" % str(wp["name"])
	if world != null and is_instance_valid(world.persistent_base):
		var base_pos := _dial_point(world.persistent_base.global_position)
		if _is_inside_dial(base_pos, 2.0):
			var pennant := Rect2(base_pos - Vector2(3, 17), Vector2(16, 20))
			if pennant.has_point(at_position / _ui_scale()):
				return "基地"
	for site in _charted_resources():
		if _dial_point(site.global_position).distance_to(dial_cursor) <= 6.0:
			return "%s · %s" % [ResourceNode.DEPOSITS[site.item_id].name, site.harvest_hint()]
	return ""

func _get_coop_session() -> Node:
	if not is_inside_tree():
		return null
	var tree := get_tree()
	if tree == null:
		return null
	if tree.root != null:
		var autoload := tree.root.get_node_or_null("CoopSession")
		if autoload != null:
			return autoload
	var sessions := tree.get_nodes_in_group("network_session")
	if not sessions.is_empty():
		return sessions[0]
	if tree.current_scene != null:
		return tree.current_scene.get_node_or_null("CoopSession")
	return null

func set_local_waypoint(world_xz: Vector2) -> void:
	_local_waypoint_active = true
	_local_waypoint_xz = world_xz
	var coop := _get_coop_session()
	if coop != null and coop.has_method("set_local_waypoint"):
		coop.call("set_local_waypoint", world_xz)
	local_waypoint_changed.emit(true, world_xz, _read_slime_color(player, LOCAL_SLIME_FALLBACK))
	queue_redraw()

func clear_local_waypoint() -> void:
	_local_waypoint_active = false
	var coop := _get_coop_session()
	if coop != null and coop.has_method("clear_local_waypoint"):
		coop.call("clear_local_waypoint")
	local_waypoint_changed.emit(false, Vector2.ZERO, _read_slime_color(player, LOCAL_SLIME_FALLBACK))
	queue_redraw()

func has_local_waypoint() -> bool:
	return _local_waypoint_active

func get_local_waypoint_xz() -> Vector2:
	return _local_waypoint_xz

func _collect_waypoints() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var coop := _get_coop_session()
	if coop != null and coop.has_method("get_peer_waypoints"):
		var local_peer_id := -1
		if coop.has_method("active") and bool(coop.call("active")) and multiplayer.has_multiplayer_peer():
			local_peer_id = multiplayer.get_unique_id()
		var raw_wps: Variant = coop.call("get_peer_waypoints")
		if raw_wps is Dictionary:
			var wps_dict := raw_wps as Dictionary
			for raw_peer_id in wps_dict:
				var peer_id := int(raw_peer_id)
				if local_peer_id > 0 and peer_id == local_peer_id:
					continue
				var entry: Variant = wps_dict[raw_peer_id]
				var wp_xz := Vector2.ZERO
				var has_pos := false
				var wp_col := REMOTE_SLIME_FALLBACK
				var has_col := false
				var wp_name := ""
				if entry is Vector2:
					wp_xz = entry as Vector2
					has_pos = true
				elif entry is Dictionary:
					var d := entry as Dictionary
					if d.has("world_xz") and d["world_xz"] is Vector2:
						wp_xz = d["world_xz"] as Vector2
						has_pos = true
					elif d.has("pos") and d["pos"] is Vector2:
						wp_xz = d["pos"] as Vector2
						has_pos = true
					elif d.has("xz") and d["xz"] is Vector2:
						wp_xz = d["xz"] as Vector2
						has_pos = true
					elif d.has("x") and d.has("z"):
						wp_xz = Vector2(float(d["x"]), float(d["z"]))
						has_pos = true
					if d.has("color") and d["color"] is Color:
						wp_col = d["color"] as Color
						has_col = true
					if d.has("name") and str(d["name"]) != "":
						wp_name = str(d["name"])
					elif d.has("nickname") and str(d["nickname"]) != "":
						wp_name = str(d["nickname"])
				if not has_pos:
					continue
				if not has_col:
					if coop.has_method("get_peer_color"):
						var c_val: Variant = coop.call("get_peer_color", peer_id)
						if c_val is Color:
							wp_col = c_val as Color
							has_col = true
					if not has_col:
						var peer_colors: Variant = coop.get("_peer_colors")
						if peer_colors is Dictionary and (peer_colors as Dictionary).has(peer_id):
							var pc: Variant = (peer_colors as Dictionary)[peer_id]
							if pc is Color:
								wp_col = pc as Color
								has_col = true
					if not has_col:
						var avatars: Variant = coop.get("avatars")
						if avatars is Dictionary and (avatars as Dictionary).has(peer_id):
							wp_col = _read_slime_color((avatars as Dictionary)[peer_id] as Node, REMOTE_SLIME_FALLBACK)
				if wp_name == "":
					if coop.has_method("get_peer_name"):
						wp_name = str(coop.call("get_peer_name", peer_id))
					if wp_name == "":
						wp_name = "队友"
				result.append({
					"xz": wp_xz,
					"color": wp_col,
					"name": wp_name,
					"is_local": false,
				})
	if _local_waypoint_active:
		result.append({
			"xz": _local_waypoint_xz,
			"color": _read_slime_color(player, LOCAL_SLIME_FALLBACK),
			"name": "",
			"is_local": true,
		})
	return result

func _draw_waypoint_pin(raw_p: Vector2, color: Color, is_local: bool) -> void:
	if not _is_inside_dial(raw_p, 2.0):
		return
	var p := _snap(raw_p)
	var fill_col := color
	if fill_col.get_luminance() < 0.14:
		fill_col = fill_col.lightened(0.30)
	if is_local:
		var pulse := 0.5 + 0.5 * sin(float(Time.get_ticks_msec()) * 0.006)
		var pulse_r := _even(10.0 + pulse * 4.0)
		var ring_col := Color(fill_col.r, fill_col.g, fill_col.b, 0.35 + pulse * 0.35)
		_ring(p, pulse_r, ring_col)
	# Crisp 2 px pixel-art diamond map pin with downward tip anchored at p.
	draw_rect(Rect2(p + Vector2(-2, -2), Vector2(4, 4)), MARKER_INK)
	draw_rect(Rect2(p + Vector2(-4, -6), Vector2(8, 4)), MARKER_INK)
	draw_rect(Rect2(p + Vector2(-6, -14), Vector2(12, 8)), MARKER_INK)
	draw_rect(Rect2(p + Vector2(-8, -12), Vector2(16, 4)), MARKER_INK)
	draw_rect(Rect2(p + Vector2(-4, -16), Vector2(8, 2)), MARKER_INK)
	draw_rect(Rect2(p + Vector2(-2, -18), Vector2(4, 2)), MARKER_INK)
	draw_rect(Rect2(p + Vector2(-2, -6), Vector2(4, 4)), fill_col)
	draw_rect(Rect2(p + Vector2(-4, -14), Vector2(8, 8)), fill_col)
	draw_rect(Rect2(p + Vector2(-6, -12), Vector2(12, 4)), fill_col)
	draw_rect(Rect2(p + Vector2(-2, -16), Vector2(4, 2)), fill_col)
	draw_rect(Rect2(p + Vector2(-2, -14), Vector2(2, 2)), Color.WHITE)

func _draw_waypoints() -> void:
	for wp: Dictionary in _collect_waypoints():
		var wp_xz: Vector2 = wp["xz"]
		var raw_p := _dial_point(Vector3(wp_xz.x, 0.0, wp_xz.y))
		_draw_waypoint_pin(raw_p, wp["color"] as Color, bool(wp["is_local"]))

static func _read_slime_color(node: Node, fallback: Color) -> Color:
	if not is_instance_valid(node):
		return fallback
	var val: Variant = node.get("slime_color")
	if val is Color:
		return val as Color
	return fallback

func _draw_clipped_chart(center: Vector2, radius: float, clip_r: float) -> void:
	if _texture == null:
		return
	if not _is_view_modified():
		draw_texture_rect(_texture, Rect2(center - Vector2.ONE * radius, Vector2.ONE * radius * 2.0), false)
		return
	var tex_center := center + _pan_offset
	var tex_span := maxf(0.001, radius * _zoom * 2.0)
	var tex_origin := tex_center - Vector2.ONE * (tex_span * 0.5)
	var tex_rect := Rect2(tex_origin, Vector2(tex_span, tex_span))
	var tex_size := Vector2(_texture.get_size())
	var dial_to_tex := tex_size / tex_span
	var rows := int(ceilf(clip_r * 0.5))
	for i in range(-rows, rows):
		var w := _half_span(clip_r, float(i) * 2.0 + 1.0)
		if w <= 0.0:
			continue
		var dst := Rect2(center.x - w, center.y + float(i) * 2.0, w * 2.0, 2.0)
		var clipped_dst := dst.intersection(tex_rect)
		if clipped_dst.size.x <= 0.0 or clipped_dst.size.y <= 0.0:
			continue
		var src_pos := (clipped_dst.position - tex_origin) * dial_to_tex
		var src_size := clipped_dst.size * dial_to_tex
		draw_texture_rect_region(_texture, clipped_dst, Rect2(src_pos, src_size))

func _draw_clipped_dial_line(from_p: Vector2, to_p: Vector2, center: Vector2, clip_r: float, color: Color, width: float) -> void:
	if clip_r <= 0.0:
		return
	var d := to_p - from_p
	var len_sq := d.length_squared()
	if len_sq < 0.0001:
		return
	var f := from_p - center
	var half_b := f.dot(d)
	var c := f.length_squared() - clip_r * clip_r
	var disc := half_b * half_b - len_sq * c
	if disc <= 0.0:
		return
	var sqrt_disc := sqrt(disc)
	var t0 := clampf((-half_b - sqrt_disc) / len_sq, 0.0, 1.0)
	var t1 := clampf((-half_b + sqrt_disc) / len_sq, 0.0, 1.0)
	if t1 <= t0:
		return
	draw_line(from_p + d * t0, from_p + d * t1, color, width, true)

func _draw_debug_lantern_links(lanterns: Array[Node3D]) -> void:
	var center := _dial_center()
	var clip_r := maxf(0.0, _dial_radius() - 2.0)
	for lantern: Node3D in lanterns:
		var raw_targets: Variant = lantern.get("child_targets")
		if not (raw_targets is Array):
			continue
		var from_p := _dial_point(lantern.global_position)
		for raw_target: Variant in raw_targets:
			if not (raw_target is Vector3):
				continue
			var to_p := _dial_point(raw_target as Vector3)
			_draw_clipped_dial_line(from_p, to_p, center, clip_r, LANTERN_DEBUG_LINK, 1.5)

func _draw_waystone_lantern(lantern: Node3D) -> void:
	var raw_p := _dial_point(lantern.global_position)
	if not _is_inside_dial(raw_p, 2.0):
		return
	var p := _snap(raw_p)
	var collapsed: bool = lantern.has_method("is_collapsed") and bool(lantern.call("is_collapsed"))
	var lit: bool = lantern.has_method("is_lit") and bool(lantern.call("is_lit"))
	if collapsed:
		# Extinguished lantern: small dark-gray pixel dot
		draw_rect(Rect2(p + Vector2(-4, -2), Vector2(8, 4)), MARKER_INK)
		draw_rect(Rect2(p + Vector2(-2, -4), Vector2(4, 8)), MARKER_INK)
		draw_rect(Rect2(p + Vector2(-2, -2), Vector2(4, 4)), LANTERN_COLLAPSED_GRAY)
	elif lit:
		# Lit lantern: warm golden diamond with bright core
		draw_rect(Rect2(p + Vector2(-6, -2), Vector2(12, 4)), MARKER_INK)
		draw_rect(Rect2(p + Vector2(-4, -4), Vector2(8, 8)), MARKER_INK)
		draw_rect(Rect2(p + Vector2(-2, -6), Vector2(4, 12)), MARKER_INK)
		draw_rect(Rect2(p + Vector2(-4, -2), Vector2(8, 4)), LANTERN_LIT_GOLD)
		draw_rect(Rect2(p + Vector2(-2, -4), Vector2(4, 8)), LANTERN_LIT_GOLD)
		draw_rect(Rect2(p + Vector2(-2, -2), Vector2(4, 4)), LANTERN_LIT_CORE)
	else:
		# Debug-revealed unlit lantern: pale cyan-blue small square with dark outline
		draw_rect(Rect2(p + Vector2(-4, -4), Vector2(8, 8)), MARKER_INK)
		draw_rect(Rect2(p + Vector2(-2, -2), Vector2(4, 4)), LANTERN_UNLIT_DEBUG)

func _draw_portal(gate: Node3D) -> void:
	var raw_p := _dial_point(gate.global_position)
	if not _is_inside_dial(raw_p, 2.0):
		return
	var p := _snap(raw_p)
	var repaired: bool = gate.is_repaired()
	var active: bool = gate.is_operational()
	var tint := PORTAL_BLUE if active else BROKEN_STONE
	# 8 x 8 art pixels on the 2 px grid. The gap in the left shoulder is visible even without color.
	draw_rect(Rect2(p + Vector2(-8,-4), Vector2(16,10)), MARKER_INK)
	draw_rect(Rect2(p + Vector2(-6,-8), Vector2(12,4)), MARKER_INK)
	draw_rect(Rect2(p + Vector2(-6,-2), Vector2(2,6)), tint)
	draw_rect(Rect2(p + Vector2(4,-2), Vector2(2,6)), tint)
	draw_rect(Rect2(p + Vector2(2,-4), Vector2(4,2)), tint)
	draw_rect(Rect2(p + Vector2(-4,-6), Vector2(8,2)), tint)
	if repaired:
		draw_rect(Rect2(p + Vector2(-6,-4), Vector2(4,2)), tint)
	if active:
		draw_rect(Rect2(p + Vector2(-2,-2), Vector2(4,6)), Color("#367ba9"))
		if (is_instance_valid(_source) and _source != gate) or _remote_teleport_mode:
			draw_rect(Rect2(p + Vector2(-8,8), Vector2(16,2)), PORTAL_BLUE)

func _draw_base() -> void:
	if world == null or not is_instance_valid(world.persistent_base):
		return
	var raw_p := _dial_point(world.persistent_base.global_position)
	if not _is_inside_dial(raw_p, 2.0):
		return
	# The pennant sits above the anchor so the player dot can share the base location.
	var p := _snap(raw_p)
	draw_rect(Rect2(p + Vector2(-2,-16), Vector2(6,16)), MARKER_INK)
	draw_rect(Rect2(p + Vector2(2,-16), Vector2(12,10)), MARKER_INK)
	draw_rect(Rect2(p + Vector2(0,-14), Vector2(2,14)), CREAM)
	draw_rect(Rect2(p + Vector2(4,-14), Vector2(8,6)), HOME_GOLD)

func _draw_remote_players() -> void:
	for node in get_tree().get_nodes_in_group("network_players"):
		if not is_instance_valid(node) or not (node is Node3D):
			continue
		var remote := node as Node3D
		var dead_val: Variant = remote.get("is_dead")
		if not remote.visible or (dead_val is bool and dead_val):
			continue
		var raw_p := _dial_point(remote.global_position)
		if not _is_inside_dial(raw_p, 2.0):
			continue
		var p := _snap(raw_p)
		var col := _read_slime_color(remote, REMOTE_SLIME_FALLBACK)
		_disc(p, 8, MARKER_INK)
		_disc(p, 6, col)
		draw_rect(Rect2(p + Vector2(-2, -2), Vector2(2, 2)), col.lightened(0.35))

func _draw_local_player() -> void:
	if not is_instance_valid(player):
		return
	var raw_p := _dial_point(player.global_position)
	if not _is_inside_dial(raw_p, 2.0):
		return
	var marker := _snap(raw_p)
	var col := _read_slime_color(player, LOCAL_SLIME_FALLBACK)
	_disc(marker, 10, MARKER_INK)
	_disc(marker, 8, CREAM)
	_disc(marker, 6, col)
	draw_rect(Rect2(marker + Vector2(-2, -2), Vector2(2, 2)), col.lightened(0.4))

func _draw() -> void:
	if _world_def == null:
		return
	draw_rect(Rect2(Vector2.ZERO, size), SCRIM)
	var ui_scale := _ui_scale()
	if ui_scale <= 0.0:
		return
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE * ui_scale)
	var center := _snap(_dial_center())
	var radius := _dial_radius()
	var rim_width := _even(clampf(radius * 0.115, 12.0, 32.0))
	var r := _even(radius)
	_disc(center + Vector2(0, 4), r + rim_width + 2, DIAL_SHADOW)
	_disc(center, r + rim_width, RIM)
	_disc(center, r, FOG)
	_draw_clipped_chart(center, radius, r)
	for site in _charted_resources():
		var p := _snap(_dial_point(site.global_position))
		_disc(p, 5, MARKER_INK)
		if site.item_id == ResourceNode.GRAVITY_STONE:
			_disc(p, 3, Color("#b9a6da"))
			_pixel_line(p + Vector2(-2, 0), p + Vector2(2, 0), Color("#f3edff"))
		else:
			_pixel_line(p + Vector2(-2, -1), p + Vector2(0, 2), Color("#7ec6a2"))
			_pixel_line(p + Vector2(0, 2), p + Vector2(2, -2), Color("#d8f9df"))
	_draw_notes(center, r)
	_ring(center, r, _UIPanelStyle.LINE)
	_ring(center, r + rim_width, MARKER_INK)
	for tick in range(72):
		var dir := Vector2.UP.rotated(tick * TAU / 72.0)
		if tick % 18 == 0:
			continue
		var tick_len := rim_width * (0.42 if tick % 3 == 0 else 0.20)
		var outer := center + dir * (r + rim_width - 4.0)
		_pixel_line(outer, outer - dir * tick_len, BRASS if tick % 3 == 0 else _UIPanelStyle.LINE)

	var small_size := 16
	var title_size := 24
	var dirs := ["N", "E", "S", "W"]
	for i in range(4):
		var point := center + Vector2.UP.rotated(i * PI * 0.5) * (radius + rim_width * 0.54)
		_center_text(dirs[i], point, small_size, MARKER_INK if i == 0 else BRASS)

	_draw_base()
	var available := 0
	if not _tutorial_mode:
		var current_lanterns: Array[Node3D] = []
		for lantern: Node3D in get_tree().get_nodes_in_group("waystone_lanterns"):
			if _is_current_lantern(lantern):
				current_lanterns.append(lantern)
		if _debug_reveal_all:
			_draw_debug_lantern_links(current_lanterns)
		for lantern: Node3D in current_lanterns:
			if _debug_reveal_all:
				_draw_waystone_lantern(lantern)
			else:
				var lit := lantern.has_method("is_lit") and bool(lantern.call("is_lit"))
				var was_lit := lit or bool(lantern.get_meta("waystone_was_lit", false))
				if was_lit:
					_draw_waystone_lantern(lantern)
		for gate: Node3D in get_tree().get_nodes_in_group("portal_ruins"):
			if is_portal_discovered(gate):
				_draw_portal(gate)
				if gate != _source and gate.is_operational():
					available += 1
	_draw_remote_players()
	_draw_local_player()
	_draw_waypoints()

	_center_text(_world_def.display_name, center - Vector2(0, radius + rim_width + title_size * 1.05), title_size, _UIPanelStyle.TIP_TEXT)
	var explored_pct := 100.0 * _explored_count / maxi(1, _land_pixels)
	var footer := "已探索 %.1f%%" % minf(100.0, explored_pct)
	if _remote_teleport_mode:
		footer = "简易传送仪 · 点击传送门" if available > 0 else "暂无可用传送门"
	elif is_instance_valid(_source):
		footer = "点击传送门" if available > 0 else "暂无可用传送门"
	elif _is_view_modified():
		footer += "  ·  %.1f×" % _zoom
	if not _choosing_destination and _tool != MapTool.PAN:
		if _tool == MapTool.ERASE:
			footer = "左键擦除整笔 · 中键移动 · 右键导航"
		elif _ink.full():
			footer = "笔迹已满，请先擦除部分标记"
		else:
			footer = "左键手绘 · 中键移动 · 右键导航  ·  %.1f×" % _zoom
	_center_text(footer, center + Vector2(0, radius + rim_width + small_size * 1.55), small_size, _UIPanelStyle.TIP_SOFT)

	if _is_view_modified():
		var btn_rect := _reset_button_rect()
		_UIPanelStyle.draw_pixel_chamfer_rect(self, btn_rect, RIM, 2, 2)
		_center_text("重置视角 (1.0×)", btn_rect.get_center(), 13, MARKER_INK)

# Pixel drawing on the 2 px art grid: discs and rings are stacks of 2 px rows.
static func _even(value: float) -> float:
	return roundf(value * 0.5) * 2.0

static func _snap(point: Vector2) -> Vector2:
	return (point * 0.5).round() * 2.0

func _half_span(radius: float, row_center: float) -> float:
	var sq := radius * radius - row_center * row_center
	return _even(sqrt(sq)) if sq > 0.0 else 0.0

func _disc(center: Vector2, radius: float, color: Color) -> void:
	var rows := int(ceilf(radius * 0.5))
	for i in range(-rows, rows):
		var w := _half_span(radius, i * 2.0 + 1.0)
		if w > 0.0:
			draw_rect(Rect2(center.x - w, center.y + i * 2.0, w * 2.0, 2.0), color)

func _ring(center: Vector2, radius: float, color: Color) -> void:
	var rows := int(ceilf(radius * 0.5))
	for i in range(-rows, rows):
		var y := i * 2.0 + 1.0
		var outer := _half_span(radius, y)
		if outer <= 0.0:
			continue
		# Reach in to the narrower row on the pole side so the 2 px outline stays closed.
		var pole_side := _half_span(radius, y + (-2.0 if i < 0 else 2.0))
		var inner := minf(minf(_half_span(radius - 2.0, y), pole_side - 2.0), outer - 2.0)
		if inner <= 0.0:
			draw_rect(Rect2(center.x - outer, center.y + y - 1.0, outer * 2.0, 2.0), color)
		else:
			draw_rect(Rect2(center.x - outer, center.y + y - 1.0, outer - inner, 2.0), color)
			draw_rect(Rect2(center.x + inner, center.y + y - 1.0, outer - inner, 2.0), color)

func _pixel_line(from: Vector2, to: Vector2, color: Color) -> void:
	var steps := maxi(1, int(ceilf(from.distance_to(to) * 0.5)))
	for s in steps + 1:
		draw_rect(Rect2(_snap(from.lerp(to, float(s) / steps)) - Vector2.ONE, Vector2(2, 2)), color)

func _center_text(caption: String, point: Vector2, font_size: int, color: Color) -> void:
	var font := get_theme_default_font()
	var extent := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var baseline := Vector2(-extent.x * 0.5, (font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5)
	draw_string(font, (point + baseline).round(), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
