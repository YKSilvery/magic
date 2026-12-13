class_name CollapseBarHUD
extends Control

const Style := preload("res://scripts/ui/hud_legacy_style.gd")

const PX: int = 3
const BAR_WIDTH_UNITS: int = 108 # 324 px bar track
const BAR_HEIGHT_UNITS: int = 5  # 15 px inner height
const PAD_X_UNITS: int = 6       # room for left cap & right flag
const PAD_TOP_UNITS: int = 8     # room for player slime icon & flag pole above bar
const PAD_BOTTOM_UNITS: int = 4
const EXPAND_DURATION: float = 0.68
const LOCAL_SLIME_FALLBACK := Color("#78e692")
const REMOTE_SLIME_FALLBACK := Color("#75dbff")

var collapse_controller: CollapseController = null
var slime_stats: SlimeStats = null

var _hud_allowed: bool = true
var _was_collapsing: bool = false
var _expand_progress: float = 0.0
var _pulse_time: float = 0.0
var _fade_progress: float = 0.0
var _player_progress: float = 1.0
var _in_danger: bool = false
var _player_color: Color = LOCAL_SLIME_FALLBACK
var _remote_players: Array[Dictionary] = []

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	custom_minimum_size = Vector2(
		float((BAR_WIDTH_UNITS + PAD_X_UNITS * 2) * PX),
		float((BAR_HEIGHT_UNITS + PAD_TOP_UNITS + PAD_BOTTOM_UNITS) * PX)
	)
	size = custom_minimum_size
	visible = false

func setup(p_collapse: CollapseController, p_stats: SlimeStats = null) -> void:
	collapse_controller = p_collapse
	slime_stats = p_stats
	reset_state()

func set_hud_allowed(allowed: bool) -> void:
	_hud_allowed = allowed
	visible = _hud_allowed and _was_collapsing and _expand_progress > 0.001

func reset_state() -> void:
	_was_collapsing = false
	_expand_progress = 0.0
	_pulse_time = 0.0
	_fade_progress = 0.0
	_player_progress = 1.0
	_in_danger = false
	_player_color = LOCAL_SLIME_FALLBACK
	_remote_players.clear()
	visible = false
	queue_redraw()

func get_expand_progress() -> float:
	return _expand_progress

func get_fade_progress() -> float:
	return _fade_progress

func get_player_progress() -> float:
	return _player_progress

func get_player_color() -> Color:
	return _player_color

func get_remote_players() -> Array[Dictionary]:
	return _remote_players

static func _read_slime_color(node: Node, fallback: Color) -> Color:
	if not is_instance_valid(node):
		return fallback
	var val: Variant = node.get("slime_color")
	if val is Color:
		return val as Color
	return fallback

func _process(delta: float) -> void:
	var active := collapse_controller != null and collapse_controller.is_collapsing
	if not active:
		if _was_collapsing or visible:
			reset_state()
		return

	if not _was_collapsing:
		_was_collapsing = true
		_expand_progress = 0.0
		_pulse_time = 0.0

	_expand_progress = minf(1.0, _expand_progress + maxf(delta, 0.0) / EXPAND_DURATION)
	_pulse_time += maxf(delta, 0.0)

	var r0 := maxf(collapse_controller.r0, 0.001)
	_fade_progress = clampf(1.0 - collapse_controller.current_radius / r0, 0.0, 1.0)

	var player_node := collapse_controller.player
	if not is_instance_valid(player_node) and is_inside_tree():
		player_node = get_tree().get_first_node_in_group("player") as Node3D
	if is_instance_valid(player_node):
		var dist := Vector2(
			player_node.global_position.x - collapse_controller.center.x,
			player_node.global_position.z - collapse_controller.center.z
		).length()
		_player_progress = clampf(1.0 - dist / r0, 0.0, 1.0)
		_player_color = _read_slime_color(player_node, LOCAL_SLIME_FALLBACK)
	else:
		_player_progress = 1.0
		_player_color = LOCAL_SLIME_FALLBACK

	_remote_players.clear()
	if is_inside_tree():
		for node in get_tree().get_nodes_in_group("network_players"):
			if not is_instance_valid(node) or not (node is Node3D):
				continue
			var remote := node as Node3D
			var dead_val: Variant = remote.get("is_dead")
			if not remote.visible or (dead_val is bool and dead_val):
				continue
			var r_dist := Vector2(
				remote.global_position.x - collapse_controller.center.x,
				remote.global_position.z - collapse_controller.center.z
			).length()
			var r_progress := clampf(1.0 - r_dist / r0, 0.0, 1.0)
			_remote_players.append({
				"progress": r_progress,
				"in_danger": _fade_progress >= r_progress,
				"color": _read_slime_color(remote, REMOTE_SLIME_FALLBACK),
			})

	_in_danger = (_fade_progress >= _player_progress) or (slime_stats != null and slime_stats.in_collapse_zone)
	visible = _hud_allowed and _expand_progress > 0.001
	if visible:
		queue_redraw()

func _ease_out_decel(t: float) -> float:
	# Fast initial pop-out that strongly decelerates as it reaches full length.
	var inv := 1.0 - clampf(t, 0.0, 1.0)
	return 1.0 - inv * inv * inv * inv

func _px_rect(gx: int, gy: int, gw: int, gh: int, color: Color) -> void:
	if gw <= 0 or gh <= 0:
		return
	draw_rect(Rect2(float(gx * PX), float(gy * PX), float(gw * PX), float(gh * PX)), color, true)

func _draw() -> void:
	if not _was_collapsing or _expand_progress <= 0.001:
		return

	var ease_t := _ease_out_decel(_expand_progress)
	var cur_w := maxi(2, int(round(float(BAR_WIDTH_UNITS) * ease_t)))
	var left_x := PAD_X_UNITS
	var bar_y := PAD_TOP_UNITS
	var bar_h := BAR_HEIGHT_UNITS

	# Outer dark pixel outline (stepped chamfer corners)
	_px_rect(left_x, bar_y - 1, cur_w, 1, Style.INK)
	_px_rect(left_x, bar_y + bar_h, cur_w, 1, Style.INK)
	_px_rect(left_x - 1, bar_y, 1, bar_h, Style.INK)
	_px_rect(left_x + cur_w, bar_y, 1, bar_h, Style.INK)

	# Safe zone background track
	_px_rect(left_x, bar_y, cur_w, bar_h, Color("#2f463b"))
	_px_rect(left_x, bar_y, cur_w, 1, Color("#496858"))
	_px_rect(left_x, bar_y + bar_h - 1, cur_w, 1, Color("#203229"))

	# Black collapse/fade progress growing from left -> right
	var fade_w := clampi(int(round(float(cur_w) * _fade_progress)), 0, cur_w)
	if fade_w > 0:
		_px_rect(left_x, bar_y, fade_w, bar_h, Color("#0b0c11"))
		_px_rect(left_x, bar_y, fade_w, 1, Color("#1a1c26"))
		# Glowing crimson frontier edge matching the world collapse ring
		var pulse := 0.78 + 0.22 * sin(_pulse_time * 7.5)
		var edge_col := Color(0.95, 0.28, 0.48, pulse)
		_px_rect(left_x + fade_w - 1, bar_y, 1, bar_h, edge_col)
		if fade_w >= 2:
			_px_rect(left_x + fade_w - 2, bar_y + 1, 1, maxi(1, bar_h - 2), Color(0.60, 0.14, 0.30, 0.85))

	# Rightmost Base Flag icon (appears smoothly at the growing right tip)
	var flag_x := left_x + cur_w
	_draw_base_flag(flag_x, bar_y)

	# Player position markers (remote teammates first, local player last on top)
	if ease_t > 0.35:
		var marker_alpha := clampf((ease_t - 0.35) / 0.35, 0.0, 1.0)
		for entry in _remote_players:
			var remote_gx := left_x + clampi(int(round(float(cur_w) * float(entry["progress"]))), 0, cur_w)
			_draw_slime_marker(remote_gx, bar_y, marker_alpha, entry["color"] as Color, bool(entry["in_danger"]), false)
		var player_gx := left_x + clampi(int(round(float(cur_w) * _player_progress)), 0, cur_w)
		_draw_player_marker(player_gx, bar_y, marker_alpha)

func _draw_base_flag(pole_x: int, bar_y: int) -> void:
	# Flagpole extending upward from the right end of the bar
	var top_y := bar_y - 7
	var bot_y := bar_y + BAR_HEIGHT_UNITS
	# Dark outline around pole
	_px_rect(pole_x - 1, top_y - 1, 3, bot_y - top_y + 2, Style.INK)
	# Pole shaft
	_px_rect(pole_x, top_y, 1, bot_y - top_y, Style.CREAM)
	# Pennant flag waving slightly to the right
	var wave := 1 if sin(_pulse_time * 4.2) >= 0.0 else 0
	var flag_outline := Style.INK
	var flag_gold := Style.GOLD
	var flag_hi := Style.CREAM
	# Outline behind pennant
	_px_rect(pole_x + 1, top_y - 1, 5, 6, flag_outline)
	_px_rect(pole_x + 5, top_y + wave, 2, 4, flag_outline)
	# Main flag cloth
	_px_rect(pole_x + 1, top_y, 4, 4, flag_gold)
	_px_rect(pole_x + 5, top_y + 1 + wave, 1, 2, flag_gold)
	# Top highlight
	_px_rect(pole_x + 1, top_y, 3, 1, flag_hi)

func _draw_player_marker(cx: int, bar_y: int, alpha: float) -> void:
	_draw_slime_marker(cx, bar_y, alpha, _player_color, _in_danger, true)

func _draw_slime_marker(cx: int, bar_y: int, alpha: float, base_color: Color, in_danger: bool, is_local: bool) -> void:
	var outline := Style.INK
	var body := base_color
	var hi := base_color.lightened(0.38)
	var shade := base_color.darkened(0.28)
	if in_danger:
		var warn := 0.5 + 0.5 * sin(_pulse_time * 10.0)
		outline = Style.INK.lerp(Color("#ff476f"), warn * 0.85)
		body = body.lerp(Color("#ff9a8a"), warn * 0.45)
	outline.a *= alpha
	body.a *= alpha
	hi.a *= alpha
	shade.a *= alpha

	# Vertical tick line connecting slime icon down into the bar
	var tick_col := Color(1.0, 1.0, 1.0, 0.72 * alpha) if is_local else Color(base_color.r, base_color.g, base_color.b, 0.58 * alpha)
	_px_rect(cx, bar_y, 1, BAR_HEIGHT_UNITS, tick_col)

	var eye := Color(Style.INK.r, Style.INK.g, Style.INK.b, alpha)
	if is_local:
		# Pixel slime dome sitting just above the bar
		var sy := bar_y - 5
		# Outline
		_px_rect(cx - 2, sy - 1, 5, 1, outline)
		_px_rect(cx - 3, sy, 7, 4, outline)
		_px_rect(cx - 2, sy + 4, 5, 1, outline)
		# Body fill
		_px_rect(cx - 2, sy, 5, 4, body)
		_px_rect(cx - 1, sy, 2, 1, hi)
		_px_rect(cx - 2, sy + 3, 5, 1, shade)
		# Eyes
		_px_rect(cx - 1, sy + 1, 1, 2, eye)
		_px_rect(cx + 1, sy + 1, 1, 2, eye)
	else:
		# Slightly compact teammate pixel slime dome so local player stays prominent when overlapping
		var sy := bar_y - 4
		# Outline
		_px_rect(cx - 2, sy - 1, 5, 1, outline)
		_px_rect(cx - 3, sy, 7, 3, outline)
		_px_rect(cx - 2, sy + 3, 5, 1, outline)
		# Body fill
		_px_rect(cx - 2, sy, 5, 3, body)
		_px_rect(cx - 1, sy, 2, 1, hi)
		_px_rect(cx - 2, sy + 2, 5, 1, shade)
		# Eyes
		_px_rect(cx - 1, sy + 1, 1, 1, eye)
		_px_rect(cx + 1, sy + 1, 1, 1, eye)
