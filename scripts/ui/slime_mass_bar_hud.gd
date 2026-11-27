class_name SlimeMassBarHUD
extends Control

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")

const PX: int = 3
const ICON_GRID: int = 11 # 11x11 pixel-art slime icon = 33x33 screen px
const BAR_HEIGHT_UNITS: int = 7 # 7 pixel units tall = 21px (1px border + 5px inner + 1px border)
const BAR_MIN_OUTLINE_UNITS: int = 12
const BAR_MAX_INNER_UNITS: int = 126 # 378px screen-safe ceiling for extreme unbounded masses
const MASS_LINEAR_KNEE_KG: float = 120.0
const MASS_PX_PER_KG: float = 0.55 # 100 kg -> 55 units (165px)

var slime_stats: SlimeStats = null
var inventory: Inventory = null

var _display_mass: float = GameConfig.SLIME_INITIAL_MASS
var _ghost_mass: float = GameConfig.SLIME_INITIAL_MASS
var _display_carry_ratio: float = 0.0
var _damage_flash: float = 0.0
var _pulse_time: float = 0.0

var _bar_canvas: Control = null
var _info_lbl: Label = null

# 11x11 pixel-art Slime droplet icon:
# '.' transparent, 'W' white outline, 'D' dark inner edge, 'B' body, 'H' highlight, 'S' shade
const _SLIME_ICON: Array[String] = [
	"....WWW....",
	"...WBBBW...",
	"..WBHBBBW..",
	".WBHHBBBBW.",
	".WBHBBBBBW.",
	"WBBBBBBBBBW",
	"WBBWBBBWBBW",
	"WBBBBBBBBBW",
	"WBSBBBBBSBW",
	".WSSSSSSSW.",
	"..WWWWWWW..",
]

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	_build_ui()
	_sync_immediate()

func setup(p_stats: SlimeStats, p_inv: Inventory) -> void:
	if slime_stats != null:
		if slime_stats.mass_changed.is_connected(_on_mass_changed):
			slime_stats.mass_changed.disconnect(_on_mass_changed)
		if slime_stats.buffs_changed.is_connected(_on_state_changed):
			slime_stats.buffs_changed.disconnect(_on_state_changed)
	if inventory != null:
		if inventory.inventory_changed.is_connected(_on_state_changed):
			inventory.inventory_changed.disconnect(_on_state_changed)
		if inventory.main_hand_changed.is_connected(_on_main_hand_changed):
			inventory.main_hand_changed.disconnect(_on_main_hand_changed)

	slime_stats = p_stats
	inventory = p_inv

	if slime_stats != null:
		if not slime_stats.mass_changed.is_connected(_on_mass_changed):
			slime_stats.mass_changed.connect(_on_mass_changed)
		if not slime_stats.buffs_changed.is_connected(_on_state_changed):
			slime_stats.buffs_changed.connect(_on_state_changed)
	if inventory != null:
		if not inventory.inventory_changed.is_connected(_on_state_changed):
			inventory.inventory_changed.connect(_on_state_changed)
		if not inventory.main_hand_changed.is_connected(_on_main_hand_changed):
			inventory.main_hand_changed.connect(_on_main_hand_changed)

	_sync_immediate()

func _build_ui() -> void:
	if _bar_canvas != null:
		return
	custom_minimum_size = Vector2(460.0, 64.0)
	size = custom_minimum_size

	_bar_canvas = Control.new()
	_bar_canvas.name = "MassBarCanvas"
	_bar_canvas.position = Vector2.ZERO
	_bar_canvas.size = Vector2(460.0, 38.0)
	_bar_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar_canvas.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_bar_canvas.draw.connect(_on_canvas_draw)
	add_child(_bar_canvas)

	_info_lbl = Label.new()
	_info_lbl.name = "MassInfoLabel"
	_info_lbl.position = Vector2(float((ICON_GRID + 2) * PX), 34.0)
	_info_lbl.size = Vector2(420.0, 22.0)
	_info_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_info_lbl.add_theme_font_size_override("font_size", 13)
	_info_lbl.add_theme_color_override("font_color", Color(0.97, 0.96, 0.92, 0.96))
	_info_lbl.add_theme_color_override("font_outline_color", Color(0.04, 0.05, 0.08, 0.95))
	_info_lbl.add_theme_constant_override("outline_size", 3)
	add_child(_info_lbl)

func _sync_immediate() -> void:
	var m := get_current_mass()
	_display_mass = m
	_ghost_mass = m
	_display_carry_ratio = get_carry_ratio()
	_damage_flash = 0.0
	_update_label()
	if _bar_canvas != null:
		_bar_canvas.queue_redraw()

func _on_mass_changed(new_mass: float, old_mass: float) -> void:
	if new_mass < old_mass - 0.05:
		_damage_flash = 1.0
		_ghost_mass = maxf(_ghost_mass, old_mass)
	_update_label()
	if _bar_canvas != null:
		_bar_canvas.queue_redraw()

func _on_main_hand_changed(_item: ItemInstance) -> void:
	_on_state_changed()

func _on_state_changed() -> void:
	_update_label()
	if _bar_canvas != null:
		_bar_canvas.queue_redraw()

func get_current_mass() -> float:
	if slime_stats == null:
		return GameConfig.SLIME_INITIAL_MASS
	return maxf(slime_stats.mass, 0.0)

func get_current_carry_mass() -> float:
	if inventory == null:
		return 0.0
	return maxf(inventory.get_total_mass(), 0.0)

func get_current_max_carry_mass() -> float:
	if inventory != null:
		return maxf(inventory.get_max_carry_mass(), 0.0)
	if slime_stats != null:
		return maxf(slime_stats.get_max_carry_mass(), 0.0)
	return GameConfig.SLIME_INITIAL_MASS * GameConfig.SLIME_MAX_CARRY_RATIO

# Carry weight occupies a fraction [0, 1] of the mass bar itself,
# because the player's Slime mass directly defines the carry-weight limit.
func get_carry_ratio() -> float:
	var wmax := get_current_max_carry_mass()
	if wmax <= 0.0001:
		return 0.0
	return clampf(get_current_carry_mass() / wmax, 0.0, 1.0)

# Unbounded mass -> bar inner width in pixel-art units (no fixed max-HP container).
# Linear up to MASS_LINEAR_KNEE_KG, then smoothly continues expanding without a hard gameplay cap.
static func compute_bar_inner_units(mass_kg: float) -> int:
	if mass_kg <= 0.01:
		return 0
	var units_f: float
	if mass_kg <= MASS_LINEAR_KNEE_KG:
		units_f = mass_kg * MASS_PX_PER_KG
	else:
		var base_u := MASS_LINEAR_KNEE_KG * MASS_PX_PER_KG
		var extra_u := 26.0 * log(1.0 + (mass_kg - MASS_LINEAR_KNEE_KG) / 80.0)
		units_f = base_u + extra_u
	return clampi(maxi(2, roundi(units_f)), 0, BAR_MAX_INNER_UNITS)

static func compute_carry_overlay_units(mass_inner_units: int, carry_ratio: float) -> int:
	if mass_inner_units <= 0 or carry_ratio <= 0.0001:
		return 0
	return clampi(maxi(1, roundi(float(mass_inner_units) * clampf(carry_ratio, 0.0, 1.0))), 0, mass_inner_units)

func get_current_bar_inner_units() -> int:
	return compute_bar_inner_units(get_current_mass())

func get_current_carry_overlay_units() -> int:
	return compute_carry_overlay_units(get_current_bar_inner_units(), get_carry_ratio())

func _process(delta: float) -> void:
	if not visible:
		return
	_pulse_time += delta
	var target_mass := get_current_mass()
	var target_carry := get_carry_ratio()
	var dirty := false

	var mass_rate := 1.0 - exp(-14.0 * maxf(delta, 0.0))
	if absf(_display_mass - target_mass) > 0.05:
		_display_mass = lerpf(_display_mass, target_mass, mass_rate)
		dirty = true
	else:
		_display_mass = target_mass

	if _ghost_mass > _display_mass + 0.05:
		_ghost_mass = lerpf(_ghost_mass, _display_mass, 1.0 - exp(-4.5 * maxf(delta, 0.0)))
		dirty = true
	else:
		_ghost_mass = _display_mass

	if absf(_display_carry_ratio - target_carry) > 0.002:
		_display_carry_ratio = lerpf(_display_carry_ratio, target_carry, mass_rate)
		dirty = true
	else:
		_display_carry_ratio = target_carry

	if _damage_flash > 0.001:
		_damage_flash = maxf(0.0, _damage_flash - delta * 3.2)
		dirty = true

	if target_mass < 30.0 or target_mass > 160.0:
		dirty = true

	_update_label()
	if dirty and _bar_canvas != null:
		_bar_canvas.queue_redraw()

func _update_label() -> void:
	if _info_lbl == null:
		return
	var m := get_current_mass()
	var carry := get_current_carry_mass()
	var wmax := get_current_max_carry_mass()
	var text := "质量 %.1f kg   负重 %.1f/%.1f kg" % [m, carry, wmax]
	if slime_stats != null:
		var mob := slime_stats.get_total_move_mult(carry)
		if mob < 0.99:
			text += "   机动 %.2f×" % mob
	if _info_lbl.text != text:
		_info_lbl.text = text

func _draw_px(canvas: CanvasItem, gx: int, gy: int, gw: int, gh: int, col: Color) -> void:
	if gw <= 0 or gh <= 0:
		return
	canvas.draw_rect(Rect2(float(gx * PX), float(gy * PX), float(gw * PX), float(gh * PX)), col, true)

func _on_canvas_draw() -> void:
	var c := _bar_canvas
	if c == null:
		return

	var m := _display_mass
	var inner_u := compute_bar_inner_units(m)
	var ghost_u := compute_bar_inner_units(_ghost_mass)
	var outline_inner_u := maxi(BAR_MIN_OUTLINE_UNITS, maxi(inner_u, ghost_u))
	var carry_u := compute_carry_overlay_units(inner_u, _display_carry_ratio)

	# 1. Draw crisp pixel-art Slime icon on the left
	var low_mass := m < 30.0
	var heavy_mass := m > 160.0
	var icon_body := Color(0.55, 0.92, 0.72, 1.0)
	var icon_hi := Color(0.86, 1.0, 0.92, 1.0)
	var icon_shade := Color(0.28, 0.68, 0.50, 1.0)
	if low_mass:
		var pulse := 0.5 + 0.5 * sin(_pulse_time * 7.0)
		icon_body = icon_body.lerp(Color(0.95, 0.42, 0.36, 1.0), 0.55 + 0.35 * pulse)
		icon_hi = Color(1.0, 0.80, 0.76, 1.0)
		icon_shade = Color(0.66, 0.22, 0.20, 1.0)
	elif heavy_mass:
		icon_body = Color(0.62, 0.74, 0.96, 1.0)
		icon_hi = Color(0.88, 0.93, 1.0, 1.0)
		icon_shade = Color(0.34, 0.46, 0.72, 1.0)
	if _damage_flash > 0.01:
		icon_body = icon_body.lerp(Color(1.0, 0.35, 0.30, 1.0), _damage_flash)

	var shadow_col := Color(0.04, 0.05, 0.08, 0.82)
	var white_col := Color(1.0, 1.0, 1.0, 0.98)

	# Icon drop shadow (+1, +1)
	for row_i in range(_SLIME_ICON.size()):
		var row_str := _SLIME_ICON[row_i]
		for col_i in range(row_str.length()):
			if row_str[col_i] != ".":
				_draw_px(c, col_i + 1, row_i + 1, 1, 1, shadow_col)

	# Icon foreground
	for row_i in range(_SLIME_ICON.size()):
		var row_str := _SLIME_ICON[row_i]
		for col_i in range(row_str.length()):
			var ch := row_str[col_i]
			match ch:
				"W":
					_draw_px(c, col_i, row_i, 1, 1, white_col)
				"B":
					_draw_px(c, col_i, row_i, 1, 1, icon_body)
				"H":
					_draw_px(c, col_i, row_i, 1, 1, icon_hi)
				"S":
					_draw_px(c, col_i, row_i, 1, 1, icon_shade)

	# 2. Draw unbounded stepped pixel pill bar
	var bx: int = ICON_GRID + 2
	var by: int = 2
	var bw: int = outline_inner_u + 2 # +1 left border, +1 right border
	var bh: int = BAR_HEIGHT_UNITS # 7 units (inner height = 5 units)

	# Outer dark shadow for contrast over bright world terrain
	_draw_px(c, bx + 1, by + bh, bw - 2, 1, shadow_col)
	_draw_px(c, bx + bw, by + 1, 1, bh - 2, shadow_col)
	_draw_px(c, bx + bw - 1, by + bh - 1, 1, 1, shadow_col)

	# Dark inner background trough (chamfered corners)
	var bg_col := Color(0.08, 0.10, 0.14, 0.78)
	_draw_px(c, bx + 1, by + 1, outline_inner_u, bh - 2, bg_col)

	# Ghost damage trail (if mass recently dropped)
	if ghost_u > inner_u:
		_draw_px(c, bx + 1 + inner_u, by + 1, ghost_u - inner_u, bh - 2, Color(0.95, 0.45, 0.36, 0.75))

	# Base Slime Mass fill (crisp cream-white matching reference style)
	if inner_u > 0:
		var mass_top := Color(1.0, 0.99, 0.94, 0.98)
		var mass_mid := Color(0.95, 0.93, 0.86, 0.98)
		var mass_bot := Color(0.80, 0.78, 0.70, 0.98)
		if low_mass:
			mass_top = Color(1.0, 0.86, 0.82, 0.98)
			mass_mid = Color(0.96, 0.68, 0.62, 0.98)
			mass_bot = Color(0.78, 0.44, 0.40, 0.98)
		if _damage_flash > 0.01:
			mass_mid = mass_mid.lerp(Color(1.0, 0.42, 0.36, 1.0), _damage_flash * 0.7)

		_draw_px(c, bx + 1, by + 1, inner_u, 1, mass_top)
		_draw_px(c, bx + 1, by + 2, inner_u, bh - 4, mass_mid)
		_draw_px(c, bx + 1, by + bh - 2, inner_u, 1, mass_bot)

	# Carry-weight overlay layered directly on top of the mass bar
	if carry_u > 0:
		var overload_t := clampf((_display_carry_ratio - 0.72) / 0.28, 0.0, 1.0)
		var carry_top := Color(0.98, 0.80, 0.42, 0.98).lerp(Color(1.0, 0.60, 0.42, 0.98), overload_t)
		var carry_mid := Color(0.92, 0.62, 0.20, 0.98).lerp(Color(0.92, 0.36, 0.24, 0.98), overload_t)
		var carry_bot := Color(0.70, 0.42, 0.11, 0.98).lerp(Color(0.68, 0.20, 0.14, 0.98), overload_t)

		_draw_px(c, bx + 1, by + 1, carry_u, 1, carry_top)
		_draw_px(c, bx + 1, by + 2, carry_u, bh - 4, carry_mid)
		_draw_px(c, bx + 1, by + bh - 2, carry_u, 1, carry_bot)

		# Crisp divider line between carry overlay and remaining free capacity
		if carry_u < inner_u:
			_draw_px(c, bx + 1 + carry_u, by + 1, 1, bh - 2, Color(0.10, 0.12, 0.16, 0.90))

	# Subtle 25 kg scale notches along bottom inner edge so unbounded mass growth is readable
	var tick_kg := 25.0
	while tick_kg < m - 3.0 and tick_kg <= 400.0:
		var tick_u := compute_bar_inner_units(tick_kg)
		if tick_u > 2 and tick_u < inner_u - 1:
			var is_major := is_equal_approx(fmod(tick_kg, 100.0), 0.0)
			var tick_h := 2 if is_major else 1
			var tick_col := Color(0.14, 0.16, 0.22, 0.65) if is_major else Color(0.14, 0.16, 0.22, 0.35)
			_draw_px(c, bx + 1 + tick_u, by + bh - 1 - tick_h, 1, tick_h, tick_col)
		tick_kg += 25.0

	# Crisp white stepped pixel-art pill border (1px chamfer on all 4 corners)
	_draw_px(c, bx + 1, by, bw - 2, 1, white_col) # top edge
	_draw_px(c, bx + 1, by + bh - 1, bw - 2, 1, white_col) # bottom edge
	_draw_px(c, bx, by + 1, 1, bh - 2, white_col) # left edge
	_draw_px(c, bx + bw - 1, by + 1, 1, bh - 2, white_col) # right edge

	# Subtle open-ended extension chevron when mass exceeds the 120 kg baseline (signals unbounded growth)
	if m > MASS_LINEAR_KNEE_KG + 0.5:
		var cx := bx + bw + 2
		var cy := by + 1
		var chev_col := Color(1.0, 1.0, 1.0, 0.85)
		_draw_px(c, cx, cy, 1, 1, chev_col)
		_draw_px(c, cx + 1, cy + 1, 1, 1, chev_col)
		_draw_px(c, cx + 2, cy + 2, 1, 1, chev_col)
		_draw_px(c, cx + 1, cy + 3, 1, 1, chev_col)
		_draw_px(c, cx, cy + 4, 1, 1, chev_col)
