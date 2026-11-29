extends Control

signal portal_selected(source: Node3D, destination: Node3D)

# Transparent texels are undiscovered. The opaque black dial beneath them is the fog.
const RESOLUTION := 768
const SIGHT_RADIUS_M := 14.0
const RIM := Color("#233333")
const BRASS := Color("#bbab84")
const CREAM := Color("#f4eacf")

var world: WorldController
var player: Node3D
var _world_def: WorldDefinition
var _chart: Image
var _texture: ImageTexture
var _dirty := false
var _last_cell := Vector2i(-1, -1)
var _explored_count := 0
var _land_mask := PackedByteArray()
var _land_pixels := 0
var _source: Node3D
var _choosing_destination := false

const PORTAL_BLUE := Color("#75dbff")
const BROKEN_STONE := Color("#bdafa0")
const HOME_GOLD := Color("#f3d58b")
const MARKER_INK := Color("#17242d")

func _ready() -> void:
	hidden.connect(func():
		_source = null
		_choosing_destination = false
	)
	hide()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

func setup(controller: WorldController, subject: Node3D) -> void:
	world = controller
	player = subject
	world.world_loaded.connect(_start_chart)
	if world.get_current_world_def() != null:
		_start_chart(world.get_current_world_def())

func _start_chart(definition: WorldDefinition) -> void:
	hide()
	_world_def = definition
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

func _process(_delta: float) -> void:
	if _world_def == null or world.get_current_world_def() != _world_def:
		return
	var pos := Vector2(player.global_position.x, player.global_position.z)
	var meters_per_cell := _world_def.size_m / float(RESOLUTION)
	var grid_pos := (pos / _world_def.size_m + Vector2.ONE * 0.5) * RESOLUTION
	var cell := Vector2i(grid_pos.floor())
	if cell != _last_cell and _explored_count < _land_pixels:
		_last_cell = cell
		_reveal(grid_pos, meters_per_cell)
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

func reveal_all_for_debug() -> bool:
	if not OS.is_debug_build() or _world_def == null or world.get_current_world_def() != _world_def:
		return false
	if _explored_count < _land_pixels:
		_reveal(Vector2.ONE * (0.5 * RESOLUTION), _world_def.size_m / RESOLUTION, float(RESOLUTION))
	return true

func _reveal(grid_pos: Vector2, meters_per_cell: float, sight_cells: float = -1.0) -> void:
	var sight := sight_cells if sight_cells > 0.0 else SIGHT_RADIUS_M / meters_per_cell
	var start := Vector2i((grid_pos - Vector2.ONE * sight).floor()).max(Vector2i.ZERO)
	var end := Vector2i((grid_pos + Vector2.ONE * sight).ceil()).min(Vector2i(RESOLUTION, RESOLUTION))
	for y in range(start.y, end.y):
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
	if not _is_current_portal(source) or not source.is_operational():
		return
	_source = source
	_choosing_destination = true
	show()
	queue_redraw()

func _can_depart() -> bool:
	return is_instance_valid(_source) and _is_current_portal(_source) and _source.is_operational() and _source.contains_player(player)

func _is_current_portal(portal: Node3D) -> bool:
	if not is_instance_valid(portal) or portal.is_queued_for_deletion() or not portal.is_in_group("portal_ruins"):
		return false
	return is_instance_valid(world) and is_instance_valid(world.world_container) and world.world_container.is_ancestor_of(portal)

func is_portal_discovered(portal: Node3D) -> bool:
	if _chart == null or not _is_current_portal(portal):
		return false
	var pos := Vector2(portal.global_position.x, portal.global_position.z)
	var cell := Vector2i(((pos / _world_def.size_m + Vector2.ONE * 0.5) * RESOLUTION).floor())
	return Rect2i(0, 0, RESOLUTION, RESOLUTION).has_point(cell) and _chart.get_pixelv(cell).a > 0.0

func _ui_scale() -> float:
	return maxf(0.001, minf(size.y / 720.0, size.x / 680.0))

func _dial_center() -> Vector2:
	return (size / (_ui_scale() * 2.0)).round()

func _dial_radius() -> float:
	return floorf(minf(size.x * 0.41, size.y * 0.34) / _ui_scale())

func _dial_point(position_3d: Vector3) -> Vector2:
	var half_world := _world_def.size_m * 0.5
	return _dial_center() + Vector2(position_3d.x, position_3d.z).limit_length(half_world) * (_dial_radius() / half_world)

func _portal_at(local_point: Vector2) -> Node3D:
	var nearest: Node3D
	var distance := 12.0 * 12.0
	for gate: Node3D in get_tree().get_nodes_in_group("portal_ruins"):
		if not is_portal_discovered(gate):
			continue
		var d := _dial_point(gate.global_position).distance_squared_to(local_point / _ui_scale())
		if d <= distance:
			nearest = gate
			distance = d
	return nearest

func _gui_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT or not event.pressed:
		return
	if not _can_depart():
		return
	var target := _portal_at(event.position)
	if target != null and target != _source and target.is_operational():
		accept_event()
		portal_selected.emit(_source, target)

func _get_tooltip(at_position: Vector2) -> String:
	if _world_def == null:
		return ""
	var gate := _portal_at(at_position)
	if gate != null:
		if gate == _source:
			return "当前传送门"
		if gate.is_operational():
			return "点击传送" if is_instance_valid(_source) else "已修复的传送门"
		return "已褪色的传送门" if gate.is_repaired() else "破损传送门"
	if is_instance_valid(world.persistent_base):
		var pennant := Rect2(_dial_point(world.persistent_base.global_position) - Vector2(3,17), Vector2(16,20))
		if pennant.has_point(at_position / _ui_scale()):
			return "基地"
	return ""

func _draw_portal(gate: Node3D) -> void:
	var p := _dial_point(gate.global_position).round()
	var repaired: bool = gate.is_repaired()
	var active: bool = gate.is_operational()
	var tint := PORTAL_BLUE if active else BROKEN_STONE
	# The gap in the left shoulder is visible even without color.
	draw_rect(Rect2(p + Vector2(-8,-4), Vector2(16,11)), MARKER_INK)
	draw_rect(Rect2(p + Vector2(-5,-8), Vector2(10,6)), MARKER_INK)
	draw_rect(Rect2(p + Vector2(-6,-3), Vector2(3,8)), tint)
	draw_rect(Rect2(p + Vector2(3,-3), Vector2(3,8)), tint)
	draw_rect(Rect2(p + Vector2(1,-5), Vector2(3,3)), tint)
	draw_rect(Rect2(p + Vector2(-3,-6), Vector2(6,2)), tint)
	if repaired:
		draw_rect(Rect2(p + Vector2(-5,-5), Vector2(3,3)), tint)
	if active:
		draw_rect(Rect2(p + Vector2(-2,-2), Vector2(4,7)), Color("#367ba9"))
		if is_instance_valid(_source) and _source != gate:
			draw_rect(Rect2(p + Vector2(-9,7), Vector2(18,2)), PORTAL_BLUE)

func _draw_base() -> void:
	if not is_instance_valid(world.persistent_base):
		return
	# The pennant sits above the anchor so the player dot can share the base location.
	var p := _dial_point(world.persistent_base.global_position).round()
	draw_rect(Rect2(p + Vector2(-2,-16), Vector2(4,16)), MARKER_INK)
	draw_rect(Rect2(p + Vector2(0,-16), Vector2(12,9)), MARKER_INK)
	draw_rect(Rect2(p + Vector2(-1,-15), Vector2(2,15)), CREAM)
	draw_rect(Rect2(p + Vector2(1,-14), Vector2(9,5)), HOME_GOLD)

func _draw() -> void:
	if _world_def == null:
		return
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.025, 0.044, 0.055, 0.88))
	var ui_scale := _ui_scale()
	if ui_scale <= 0.0:
		return
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE * ui_scale)
	var center := _dial_center()
	var radius := _dial_radius()
	var rim_width := clampf(radius * 0.115, 12.0, 32.0)
	draw_circle(center + Vector2(0, 4), radius + rim_width + 3, Color("#091012"), true, -1, true)
	draw_circle(center, radius + rim_width, RIM, true, -1, true)
	draw_circle(center, radius, Color.BLACK, true, -1, true)
	if _texture != null:
		draw_texture_rect(_texture, Rect2(center - Vector2.ONE * radius, Vector2.ONE * radius * 2.0), false)
	draw_arc(center, radius, 0, TAU, 256, BRASS.darkened(0.27), 2.0, true)
	draw_arc(center, radius + rim_width, 0, TAU, 256, BRASS, 2.0, true)
	for tick in range(72):
		var dir := Vector2.UP.rotated(tick * TAU / 72.0)
		if tick % 18 == 0:
			continue
		var tick_len := rim_width * (0.42 if tick % 3 == 0 else 0.20)
		var outer := center + dir * (radius + rim_width - 2.0)
		draw_line(outer, outer - dir * tick_len, BRASS.darkened(0.2), 1.5, true)

	var small_size := 16
	var title_size := 25
	var dirs := ["N", "E", "S", "W"]
	for i in range(4):
		var point := center + Vector2.UP.rotated(i * PI * 0.5) * (radius + rim_width * 0.54)
		_center_text(dirs[i], point, small_size, CREAM if i == 0 else BRASS)

	_draw_base()
	var available := 0
	for gate: Node3D in get_tree().get_nodes_in_group("portal_ruins"):
		if is_portal_discovered(gate):
			_draw_portal(gate)
			if gate != _source and gate.is_operational():
				available += 1
	var marker := _dial_point(player.global_position)
	draw_circle(marker, 7.0, Color("#11291f"), true, -1, true)
	draw_circle(marker, 4.6, Color.WHITE, true, -1, false)

	_center_text(_world_def.display_name, center - Vector2(0, radius + rim_width + title_size * 1.05), title_size, CREAM)
	var explored_pct := 100.0 * _explored_count / maxi(1, _land_pixels)
	var footer := "已探索 %.1f%%     ·     M / Esc  收起" % minf(100.0, explored_pct)
	if is_instance_valid(_source):
		footer = ("点击蓝色传送门" if available > 0 else "尚未发现其他已修复的传送门") + "     ·     M / Esc  取消"
	_center_text(footer, center + Vector2(0, radius + rim_width + small_size * 1.55), small_size, CREAM)

func _center_text(caption: String, point: Vector2, font_size: int, color: Color) -> void:
	var font := get_theme_default_font()
	var extent := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var baseline := Vector2(-extent.x * 0.5, (font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5)
	draw_string(font, (point + baseline).round(), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
