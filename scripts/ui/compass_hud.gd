class_name CompassHUD
extends Control

const Style = preload("res://scripts/ui/hud_legacy_style.gd")
const PX: int = 2
const GRID_SIZE: int = 37
const CENTER_G: int = 18
const RING_RADIUS: float = 16.0
const NEEDLE_LONG: float = 6.0
const NEEDLE_SHORT: float = 3.5

const LABEL_RADIUS := 10.0
# Glyphs stay upright as their positions rotate with world north.
const CARDINAL_GLYPHS := [
	["1001", "1101", "1011", "1001", "1001"], # N
	["111", "100", "110", "100", "111"],      # E
	["111", "100", "111", "001", "111"],      # S
	["10001", "10001", "10101", "10101", "01010"], # W
]

var camera_rig: CameraRig = null
var player: Node3D = null
var _current_yaw_rad: float = 0.0
var _last_drawn_yaw_rad: float = -9999.0
var _waypoint_active: bool = false
var _waypoint_xz: Vector2 = Vector2.ZERO
var _waypoint_color: Color = Color("#78e692")
var _last_drawn_wp_angle: float = -9999.0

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

func set_player(p_player: Node3D) -> void:
	player = p_player
	_last_drawn_wp_angle = -9999.0
	queue_redraw()

func set_waypoint(active: bool, world_xz: Vector2 = Vector2.ZERO, color: Color = Color("#78e692")) -> void:
	_waypoint_active = active
	_waypoint_xz = world_xz
	_waypoint_color = color
	_last_drawn_wp_angle = -9999.0
	queue_redraw()

func get_waypoint_screen_angle_rad() -> float:
	if player == null or not is_instance_valid(player):
		return get_north_angle_rad()
	var p_pos := player.global_position if player.is_inside_tree() else player.position
	var dx := _waypoint_xz.x - p_pos.x
	var dz := _waypoint_xz.y - p_pos.z
	return get_north_angle_rad() + atan2(dx, -dz)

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
	if _waypoint_active and player != null and is_instance_valid(player):
		var col_val: Variant = player.get("slime_color")
		if col_val is Color and (col_val as Color) != _waypoint_color:
			_waypoint_color = col_val as Color
			queue_redraw()
		if absf(get_waypoint_screen_angle_rad() - _last_drawn_wp_angle) > 0.01:
			queue_redraw()

func _put_px(gx: int, gy: int, col: Color) -> void:
	if gx < 0 or gy < 0 or gx >= GRID_SIZE or gy >= GRID_SIZE:
		return
	draw_rect(Rect2(float(gx * PX), float(gy * PX), float(PX), float(PX)), col, true)

func _point_in_triangle(p: Vector2, a: Vector2, b: Vector2, c: Vector2) -> bool:
	var d1 := (p.x - b.x) * (a.y - b.y) - (a.x - b.x) * (p.y - b.y)
	var d2 := (p.x - c.x) * (b.y - c.y) - (b.x - c.x) * (p.y - c.y)
	var d3 := (p.x - a.x) * (c.y - a.y) - (c.x - a.x) * (p.y - a.y)
	var has_neg := (d1 < 0.0) or (d2 < 0.0) or (d3 < 0.0)
	var has_pos := (d1 > 0.0) or (d2 > 0.0) or (d3 > 0.0)
	return not (has_neg and has_pos)

# Rasterize the two halves of a single white navigation arrow, leaving
# the V-shaped notch at its tail open so north reads at every rotation.
func _draw_needle(angle: float) -> void:
	var dir := Vector2(sin(angle), -cos(angle))
	var side := Vector2(dir.y, -dir.x)
	var center := Vector2(CENTER_G, CENTER_G)
	var nose := center + dir * NEEDLE_LONG
	var tail := center - dir * NEEDLE_SHORT
	var left := tail + side * 2.5
	var right := tail - side * 2.5
	var reach := ceili(NEEDLE_LONG)
	for y in range(CENTER_G - reach, CENTER_G + reach + 1):
		for x in range(CENTER_G - reach, CENTER_G + reach + 1):
			var pixel := Vector2(x, y)
			if _point_in_triangle(pixel, nose, left, center) or _point_in_triangle(pixel, nose, center, right):
				_put_px(x, y, Color.WHITE)

func _draw() -> void:
	_last_drawn_yaw_rad = _current_yaw_rad
	var north_ang := get_north_angle_rad()

	var shadow_col := Style.INK
	var bg_col := Style.WELL
	var ring_col := Style.CREAM
	var tick_col := Style.LINE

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
	_put_px(CENTER_G, CENTER_G - int(round(RING_RADIUS)) - 1, Color.WHITE)
	_put_px(CENTER_G - 1, CENTER_G - int(round(RING_RADIUS)) - 2, Color(1.0, 1.0, 1.0, 0.92))
	_put_px(CENTER_G + 1, CENTER_G - int(round(RING_RADIUS)) - 2, Color(1.0, 1.0, 1.0, 0.92))

	# The letters mark cardinal bearings. Keep the quieter ticks halfway between them.
	for i in 4:
		var bearing := north_ang + PI * 0.25 + i * PI * 0.5
		var mark := Vector2i((Vector2.UP.rotated(bearing) * (RING_RADIUS - 1.7)).round())
		_put_px(CENTER_G + mark.x, CENTER_G + mark.y, tick_col)

	_draw_needle(north_ang)

	for i in CARDINAL_GLYPHS.size():
		var direction := Vector2.UP.rotated(north_ang + i * PI * 0.5)
		var center := Vector2i((Vector2(CENTER_G, CENTER_G) + direction * LABEL_RADIUS).round())
		var rows: Array = CARDINAL_GLYPHS[i]
		var start := center - Vector2i(floori(rows[0].length() * 0.5), 2)
		for y in rows.size():
			for x in rows[y].length():
				if rows[y][x] == "1":
					_put_px(start.x + x, start.y + y, Color.WHITE)

	# 3. Outer-ring waypoint direction pip
	if _waypoint_active and player != null and is_instance_valid(player):
		var wp_ang := get_waypoint_screen_angle_rad()
		_last_drawn_wp_angle = wp_ang
		var dir := Vector2(sin(wp_ang), -cos(wp_ang))
		var pos := Vector2(CENTER_G, CENTER_G) + dir * (RING_RADIUS + 0.3)
		var cx := clampi(int(round(pos.x)), 1, GRID_SIZE - 2)
		var cy := clampi(int(round(pos.y)), 1, GRID_SIZE - 2)
		var pip_col := _waypoint_color
		if pip_col.get_luminance() < 0.25:
			pip_col = pip_col.lightened(0.38)
		# Dark ink 1-pixel border around a 3x3 colored diamond/cross
		for oy in range(-2, 3):
			for ox in range(-2, 3):
				if absi(ox) + absi(oy) == 2:
					_put_px(cx + ox, cy + oy, Style.INK)
		_put_px(cx - 1, cy, pip_col)
		_put_px(cx + 1, cy, pip_col)
		_put_px(cx, cy - 1, pip_col)
		_put_px(cx, cy + 1, pip_col)
		_put_px(cx, cy, Color.WHITE)
