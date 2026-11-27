extends Control

# Transparent texels are undiscovered. The opaque black dial beneath them is the fog.
const RESOLUTION := 256
const SIGHT_RADIUS_M := 14.0
const RIM := Color("#233333")
const BRASS := Color("#bbab84")
const CREAM := Color("#f4eacf")
const MINT := Color("#aeffdc")

var world: WorldController
var player: Node3D
var _world_def: WorldDefinition
var _chart: Image
var _texture: ImageTexture
var _dirty := false
var _last_cell := Vector2i(-1, -1)
var _explored_count := 0

func _ready() -> void:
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
	if cell != _last_cell:
		_last_cell = cell
		_reveal(grid_pos, meters_per_cell)
	if visible and _dirty:
		if _texture == null:
			_texture = ImageTexture.create_from_image(_chart)
		else:
			_texture.update(_chart)
		_dirty = false
	if visible:
		queue_redraw()

func _reveal(grid_pos: Vector2, meters_per_cell: float) -> void:
	var sight := SIGHT_RADIUS_M / meters_per_cell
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
			if offset.length_squared() >= 0.25 * RESOLUTION * RESOLUTION:
				continue
			var at := offset * meters_per_cell
			_chart.set_pixel(x, y, world.get_map_color_at(Vector3(at.x, 0.0, at.y)))
			_explored_count += 1
			_dirty = true

func _draw() -> void:
	if _world_def == null:
		return
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.025, 0.044, 0.055, 0.88))
	var ui_scale := minf(size.y / 720.0, size.x / 680.0)
	if ui_scale <= 0.0:
		return
	var layout := size / ui_scale
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE * ui_scale)
	var center := (layout * 0.5).round()
	var radius := floorf(minf(layout.x * 0.41, layout.y * 0.34))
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

	var half_world := _world_def.size_m * 0.5
	var marker := center + Vector2(player.global_position.x, player.global_position.z).limit_length(half_world) / half_world * radius
	draw_circle(marker, 7.0, Color("#11291f"), true, -1, true)
	draw_circle(marker, 4.6, MINT, true, -1, true)
	draw_circle(marker, 1.8, Color.WHITE, true, -1, true)

	_center_text(_world_def.display_name, center - Vector2(0, radius + rim_width + title_size * 1.05), title_size, CREAM)
	var explored_pct := 100.0 * _explored_count / (PI * 0.25 * RESOLUTION * RESOLUTION)
	var footer := "已探索 %.1f%%     ·     M / Esc  收起" % minf(100.0, explored_pct)
	_center_text(footer, center + Vector2(0, radius + rim_width + small_size * 1.55), small_size, CREAM)

func _center_text(caption: String, point: Vector2, font_size: int, color: Color) -> void:
	var font := get_theme_default_font()
	var extent := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var baseline := Vector2(-extent.x * 0.5, (font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5)
	draw_string(font, (point + baseline).round(), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
