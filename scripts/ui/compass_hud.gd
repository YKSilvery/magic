class_name CompassHUD
extends Control

const PX: int = 3
const GRID_SIZE: int = 37 # 37x37 pixel-art grid = 111x111 screen px
const CENTER_G: int = 18
const RING_RADIUS: float = 15.0
const LABEL_RADIUS: float = 10.6
const NEEDLE_LONG: float = 7.4
const NEEDLE_SHORT: float = 4.6
const NEEDLE_HALF_W: float = 2.0

var camera_rig: CameraRig = null
var _current_yaw_rad: float = 0.0
var _last_drawn_yaw_rad: float = -9999.0

# Crisp 3x5 / 4x5 pixel bitmap glyphs for N, E, S, W
const _GLYPHS: Dictionary = {
	"N": [
		"1001",
		"1101",
		"1011",
		"1001",
		"1001",
	],
	"E": [
		"111",
		"100",
		"110",
		"100",
		"111",
	],
	"S": [
		"111",
		"100",
		"111",
		"001",
		"111",
	],
	"W": [
		"10001",
		"10001",
		"10101",
		"11011",
		"10001",
	],
}

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	custom_minimum_size = Vector2(float(GRID_SIZE * PX), float(GRID_SIZE * PX))
	size = custom_minimum_size
	if camera_rig != null:
		_current_yaw_rad = camera_rig.yaw_angle
	queue_redraw()

func setup(p_camera_rig: CameraRig) -> void:
	camera_rig = p_camera_rig
	if camera_rig != null:
		_current_yaw_rad = camera_rig.yaw_angle
	_last_drawn_yaw_rad = -9999.0
	queue_redraw()

func set_yaw_angle(yaw_rad: float) -> void:
	_current_yaw_rad = yaw_rad
	if absf(_current_yaw_rad - _last_drawn_yaw_rad) > 0.002:
		queue_redraw()

# World North (-Z) direction clockwise from 12 o'clock (screen UP) on the compass.
# Matches CameraRig: offset = (sin(yaw), y, cos(yaw)), looking toward origin:
# - yaw = 0     -> looking -Z (North) -> North points UP (0 rad)
# - yaw = +PI/2 -> looking -X (West)  -> North points RIGHT (+PI/2 rad)
# - yaw = -PI/2 -> looking +X (East)  -> North points LEFT (-PI/2 rad)
func get_north_angle_rad() -> float:
	return _current_yaw_rad

# Screen-space unit vector pointing toward World North on the compass dial.
func get_north_screen_dir() -> Vector2:
	return Vector2(sin(_current_yaw_rad), -cos(_current_yaw_rad))

# Returns the 8-way cardinal heading the camera is currently facing (screen UP).
func get_heading_cardinal() -> String:
	# Camera forward direction is (-sin(yaw), -cos(yaw)) in (E=+X, S=+Z),
	# so azimuth clockwise from North (-Z) is -yaw.
	var deg := fposmod(rad_to_deg(-_current_yaw_rad), 360.0)
	var dirs: Array[String] = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
	var idx := int(floor((deg + 22.5) / 45.0)) % 8
	return dirs[idx]

func _process(_delta: float) -> void:
	if not visible:
		return
	if camera_rig != null and is_instance_valid(camera_rig):
		_current_yaw_rad = camera_rig.yaw_angle
	if absf(_current_yaw_rad - _last_drawn_yaw_rad) > 0.002:
		queue_redraw()

func _put_px(gx: int, gy: int, col: Color) -> void:
	if gx < 0 or gy < 0 or gx >= GRID_SIZE or gy >= GRID_SIZE:
		return
	draw_rect(Rect2(float(gx * PX), float(gy * PX), float(PX), float(PX)), col, true)

func _draw_glyph_centered(ch: String, cx: int, cy: int, fg: Color, bg: Color) -> void:
	var rows: Array = _GLYPHS.get(ch, [])
	if rows.is_empty():
		return
	var h: int = rows.size()
	var w: int = String(rows[0]).length()
	var x0: int = cx - int(w / 2)
	var y0: int = cy - int(h / 2)

	# 1px dark backdrop for crisp contrast
	for ry in range(h):
		var rstr := String(rows[ry])
		for rx in range(w):
			if rstr[rx] == "1":
				_put_px(x0 + rx + 1, y0 + ry + 1, bg)
	for ry in range(h):
		var rstr := String(rows[ry])
		for rx in range(w):
			if rstr[rx] == "1":
				_put_px(x0 + rx, y0 + ry, fg)

func _point_in_triangle(p: Vector2, a: Vector2, b: Vector2, c: Vector2) -> bool:
	var d1 := (p.x - b.x) * (a.y - b.y) - (a.x - b.x) * (p.y - b.y)
	var d2 := (p.x - c.x) * (b.y - c.y) - (b.x - c.x) * (p.y - c.y)
	var d3 := (p.x - a.x) * (c.y - a.y) - (c.x - a.x) * (p.y - a.y)
	var has_neg := (d1 < 0.0) or (d2 < 0.0) or (d3 < 0.0)
	var has_pos := (d1 > 0.0) or (d2 > 0.0) or (d3 > 0.0)
	return not (has_neg and has_pos)

func _rasterize_kite_arm(angle_rad: float, tip_len: float, half_w: float, col_light: Color, col_dark: Color) -> void:
	var dir := Vector2(sin(angle_rad), -cos(angle_rad))
	var perp := Vector2(dir.y, -dir.x)
	var center := Vector2(float(CENTER_G), float(CENTER_G))
	var tip := center + dir * tip_len
	var left_pt := center + perp * half_w
	var right_pt := center - perp * half_w

	var min_x := maxi(1, int(floor(minf(minf(center.x, tip.x), minf(left_pt.x, right_pt.x)))) - 1)
	var max_x := mini(GRID_SIZE - 2, int(ceil(maxf(maxf(center.x, tip.x), maxf(left_pt.x, right_pt.x)))) + 1)
	var min_y := maxi(1, int(floor(minf(minf(center.y, tip.y), minf(left_pt.y, right_pt.y)))) - 1)
	var max_y := mini(GRID_SIZE - 2, int(ceil(maxf(maxf(center.y, tip.y), maxf(left_pt.y, right_pt.y)))) + 1)

	for gy in range(min_y, max_y + 1):
		for gx in range(min_x, max_x + 1):
			var p := Vector2(float(gx), float(gy))
			if _point_in_triangle(p, center, tip, left_pt):
				_put_px(gx, gy, col_light)
			elif _point_in_triangle(p, center, tip, right_pt):
				_put_px(gx, gy, col_dark)

func _draw() -> void:
	_last_drawn_yaw_rad = _current_yaw_rad
	var north_ang := get_north_angle_rad()

	var shadow_col := Color(0.03, 0.04, 0.07, 0.86)
	var bg_col := Color(0.07, 0.09, 0.13, 0.74)
	var ring_col := Color(1.0, 1.0, 1.0, 0.96)
	var tick_col := Color(0.74, 0.78, 0.86, 0.86)
	var tick_north_col := Color(1.0, 1.0, 1.0, 0.98)

	# 1. Pixel-rasterized circular dial background, outer shadow, and crisp white ring
	var r_outer := RING_RADIUS
	for gy in range(GRID_SIZE):
		for gx in range(GRID_SIZE):
			var dx := float(gx - CENTER_G)
			var dy := float(gy - CENTER_G)
			var d := sqrt(dx * dx + dy * dy)
			if d <= r_outer - 0.65:
				_put_px(gx, gy, bg_col)
			elif d <= r_outer + 0.45:
				_put_px(gx, gy, ring_col)
			elif d <= r_outer + 1.45:
				_put_px(gx, gy, shadow_col)

	# 2. Fixed top-center heading pip (indicates camera forward / screen UP)
	_put_px(CENTER_G, CENTER_G - int(round(RING_RADIUS)) - 1, Color(0.96, 0.80, 0.40, 0.98))
	_put_px(CENTER_G - 1, CENTER_G - int(round(RING_RADIUS)) - 2, Color(1.0, 1.0, 1.0, 0.92))
	_put_px(CENTER_G + 1, CENTER_G - int(round(RING_RADIUS)) - 2, Color(1.0, 1.0, 1.0, 0.92))

	# 3. Rotating cardinal & diagonal ticks
	for i in range(8):
		var ang := north_ang + float(i) * (PI * 0.25)
		var is_cardinal := (i % 2 == 0)
		var r_start := RING_RADIUS - (2.4 if is_cardinal else 1.8)
		var r_end := RING_RADIUS - 0.8
		var col := tick_north_col if i == 0 else tick_col
		var steps := 3 if is_cardinal else 2
		for s in range(steps):
			var t := float(s) / float(maxi(1, steps - 1))
			var rr := lerpf(r_start, r_end, t)
			var gx := int(round(float(CENTER_G) + sin(ang) * rr))
			var gy := int(round(float(CENTER_G) - cos(ang) * rr))
			_put_px(gx, gy, col)

	# 4. Rotating 4-point compass rose needle (N=bright white, E/S/W=slate gray)
	var dark_light := Color(0.46, 0.50, 0.58, 0.96)
	var dark_shade := Color(0.28, 0.31, 0.38, 0.96)
	_rasterize_kite_arm(north_ang + PI * 0.5, NEEDLE_SHORT, NEEDLE_HALF_W * 0.85, dark_light, dark_shade)
	_rasterize_kite_arm(north_ang + PI, NEEDLE_LONG * 0.88, NEEDLE_HALF_W, dark_light, dark_shade)
	_rasterize_kite_arm(north_ang - PI * 0.5, NEEDLE_SHORT, NEEDLE_HALF_W * 0.85, dark_light, dark_shade)
	_rasterize_kite_arm(north_ang, NEEDLE_LONG, NEEDLE_HALF_W, Color(1.0, 1.0, 1.0, 1.0), Color(0.84, 0.88, 0.94, 0.98))

	# Center pivot (warm amber-gold pixel dot)
	_put_px(CENTER_G, CENTER_G - 1, Color(0.14, 0.16, 0.22, 0.90))
	_put_px(CENTER_G, CENTER_G + 1, Color(0.14, 0.16, 0.22, 0.90))
	_put_px(CENTER_G - 1, CENTER_G, Color(0.14, 0.16, 0.22, 0.90))
	_put_px(CENTER_G + 1, CENTER_G, Color(0.14, 0.16, 0.22, 0.90))
	_put_px(CENTER_G, CENTER_G, Color(0.95, 0.76, 0.36, 1.0))

	# 5. Rotating upright N / E / S / W crisp pixel letters
	var cardinals := [
		{"ch": "N", "ang": north_ang, "col": Color(1.0, 1.0, 1.0, 1.0)},
		{"ch": "E", "ang": north_ang + PI * 0.5, "col": Color(0.82, 0.85, 0.92, 0.95)},
		{"ch": "S", "ang": north_ang + PI, "col": Color(0.82, 0.85, 0.92, 0.95)},
		{"ch": "W", "ang": north_ang - PI * 0.5, "col": Color(0.82, 0.85, 0.92, 0.95)},
	]
	for item in cardinals:
		var ang: float = float(item["ang"])
		var lx := int(round(float(CENTER_G) + sin(ang) * LABEL_RADIUS))
		var ly := int(round(float(CENTER_G) - cos(ang) * LABEL_RADIUS))
		_draw_glyph_centered(String(item["ch"]), lx, ly, item["col"] as Color, Color(0.04, 0.05, 0.08, 0.90))

	var caption := "M  地图"
	var font := get_theme_default_font()
	var caption_pos := Vector2(roundf((size.x - font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x) * 0.5), size.y + 10.0)
	draw_string_outline(font, caption_pos, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, 4, Color("#24303a"))
	draw_string(font, caption_pos, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color("#f4eacf"))
