class_name SlimeMassBarHUD
extends Control

const _UIPanelStyle = preload("res://scripts/ui/hud_legacy_style.gd")

const PX: int = 4
const BADGE_ICON_SIZE := 36
const BADGE_SPACING := 46
const BADGE_WIGGLE_FPS := 36.0
const BADGE_WIGGLE_MAX_OFFSET := Vector2.ONE
const SINKING_BADGE := "sinking"
const BAR_HEIGHT_UNITS := 7
const BAR_MIN_OUTLINE_UNITS: int = 12
const BAR_MAX_INNER_UNITS: int = 126
const MASS_LINEAR_KNEE_KG: float = 120.0
const MASS_PX_PER_KG: float = 0.55 # 100 kg -> 55 units (220px)

var slime_stats: SlimeStats = null
var inventory: Inventory = null

var _display_mass: float = GameConfig.SLIME_INITIAL_MASS
var _ghost_mass: float = GameConfig.SLIME_INITIAL_MASS
var _display_carry_ratio: float = 0.0
var _damage_flash: float = 0.0
var _pulse_time: float = 0.0

var _badges: Dictionary = {}
var _status_tip: Label
var _hovered_status := ""

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	custom_minimum_size = Vector2((BAR_MAX_INNER_UNITS + 7) * PX, (BAR_HEIGHT_UNITS + 2) * PX + BADGE_ICON_SIZE + 3)
	_status_tip = Label.new()
	_status_tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_tip.add_theme_stylebox_override("normal", _UIPanelStyle.make_chamfer_panel(2, 2, _UIPanelStyle.INK, _UIPanelStyle.LINE, 8, 5))
	_status_tip.add_theme_font_size_override("font_size", 16)
	add_child(_status_tip)
	_status_tip.hide()
	for id: String in SlimeStats.StatusEffects.DISPLAY:
		_add_status_badge(id, SlimeStats.StatusEffects.DISPLAY[id][2])
	_add_status_badge(SINKING_BADGE, "buff_sinking")
	visibility_changed.connect(func(): _hide_status(_hovered_status))
	_sync_immediate()

func _add_status_badge(id: String, icon_id: String) -> void:
	# Keep the hover target and tooltip anchor fixed as the badge moves.
	var slot := Control.new()
	slot.size = Vector2.ONE * BADGE_ICON_SIZE
	slot.mouse_filter = Control.MOUSE_FILTER_STOP
	slot.mouse_entered.connect(_show_status.bind(id))
	slot.mouse_exited.connect(_hide_status.bind(id))
	add_child(slot)
	var badge := TextureRect.new()
	badge.texture = _UIPanelStyle.Icons.get_icon(icon_id)
	badge.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	badge.size = Vector2.ONE * BADGE_ICON_SIZE
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var frame := Panel.new()
	frame.show_behind_parent = true
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.position = Vector2(-3, -3)
	frame.size = Vector2.ONE * (BADGE_ICON_SIZE + 6)
	frame.add_theme_stylebox_override("panel", _UIPanelStyle.make_chamfer_panel(2, 2, _UIPanelStyle.INK, _UIPanelStyle.CREAM, 0, 0))
	badge.add_child(frame)
	slot.add_child(badge)
	_badges[id] = badge

func _show_status(id: String) -> void:
	_hovered_status = id
	_refresh_badges()

func _hide_status(id: String) -> void:
	if _hovered_status == id:
		_hovered_status = ""
		_status_tip.hide()

func _refresh_badges() -> void:
	var x := 0
	var will_sink := slime_stats != null and not slime_stats.is_dead and inventory != null \
		and slime_stats.get_relative_water_density(inventory.get_water_effective_mass()) >= 1.0
	for id: String in _badges:
		var badge: TextureRect = _badges[id]
		var slot := badge.get_parent() as Control
		var strength := float(will_sink) if id == SINKING_BADGE else (slime_stats.effects.get_strength(id) if slime_stats != null else 0.0)
		badge.visible = strength > 0.0
		slot.visible = badge.visible
		badge.modulate.a = lerpf(0.22, 1.0, clampf(strength, 0.0, 1.0))
		if not badge.visible:
			badge.position = Vector2.ZERO
			_hide_status(id)
			continue
		slot.position = Vector2(x + 3, (BAR_HEIGHT_UNITS + 2) * PX)
		x += BADGE_SPACING
		if _hovered_status == id:
			if id == SINKING_BADGE:
				_status_tip.text = "负重\n你会沉入水底。"
			else:
				var info: Array = SlimeStats.StatusEffects.DISPLAY[id]
				_status_tip.text = "%s · %d%%\n%s" % [info[0], ceili(strength * 100.0), info[1]]
			if id in [SlimeStats.StatusEffects.WET, SlimeStats.StatusEffects.FLAMMABLE]:
				_status_tip.text += "\n当前燃烧时长 ×%.2f" % slime_stats.effects.get_burn_duration(1.0)
			elif id in [SlimeStats.StatusEffects.BRITTLE, SlimeStats.StatusEffects.ARMOR]:
				_status_tip.text += "\n当前受伤害倍率 ×%.2f" % slime_stats.effects.get_damage_taken_multiplier()
			_status_tip.position = slot.position + Vector2(0, BADGE_ICON_SIZE + 6)
			_status_tip.reset_size()
			_status_tip.show()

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

func _sync_immediate() -> void:
	_refresh_badges()
	var m := get_current_mass()
	_display_mass = m
	_ghost_mass = m
	_display_carry_ratio = get_carry_ratio()
	_damage_flash = 0.0
	queue_redraw()

func _on_mass_changed(new_mass: float, old_mass: float) -> void:
	if new_mass < old_mass - 0.05:
		_damage_flash = 1.0
		_ghost_mass = maxf(_ghost_mass, old_mass)
	_refresh_badges()
	queue_redraw()

func _on_main_hand_changed(_item: ItemInstance) -> void:
	_on_state_changed()

func _on_state_changed() -> void:
	_refresh_badges()
	queue_redraw()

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

# The carry overlay uses a fraction of the current mass fill,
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
	_animate_status_badges()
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

	if dirty:
		queue_redraw()

func _animate_status_badges() -> void:
	if slime_stats == null:
		return
	var sample := floori(_pulse_time * BADGE_WIGGLE_FPS)
	for id: String in SlimeStats.StatusEffects.DISPLAY:
		var badge := _badges[id] as TextureRect
		if not badge.visible:
			continue
		var strength := slime_stats.effects.get_strength(id)
		var amplitude := smoothstep(0.55, 1.0, strength)
		# Take a new XY sample at each animation step without touching the game's RNG.
		var noise := hash(Vector2i(sample, badge.get_parent().get_index()))
		var offset := Vector2(noise & 255, (noise >> 8) & 255) / 127.5 - Vector2.ONE
		badge.position = (offset * BADGE_WIGGLE_MAX_OFFSET * amplitude).round()

func _draw_px(gx: int, gy: int, gw: int, gh: int, col: Color) -> void:
	if gw <= 0 or gh <= 0:
		return
	draw_rect(Rect2(float(gx * PX), float(gy * PX), float(gw * PX), float(gh * PX)), col, true)

func _draw_carry_overlay(carry_units: int, field_color: Color) -> void:
	var height := BAR_HEIGHT_UNITS - 2
	var edge := 1 if carry_units >= 3 else 0
	var stripe_color := Color("#f2b95c")
	_draw_px(1, 1, carry_units, height, field_color)
	# The border and stair steps share the health bar's pixel grid.
	if edge > 0:
		for row in range(1, height - 1):
			for stripe in range(posmod(-row, 4) - 4, carry_units - edge, 4):
				var start := maxi(stripe, edge)
				var end := mini(stripe + 2, carry_units - edge)
				_draw_px(1 + start, 1 + row, end - start, 1, stripe_color)
		_draw_px(1, 2, 1, height - 2, stripe_color)
		_draw_px(carry_units, 2, 1, height - 2, stripe_color)
	_draw_px(1 + edge, 1, carry_units - 2 * edge, 1, Color("#ffd78a"))
	_draw_px(1 + edge, height, carry_units - 2 * edge, 1, Color("#cf9346"))

func _draw() -> void:
	var m := _display_mass
	var inner_u := compute_bar_inner_units(m)
	var ghost_u := compute_bar_inner_units(_ghost_mass)
	var outline_inner_u := maxi(BAR_MIN_OUTLINE_UNITS, maxi(inner_u, ghost_u))
	var carry_u := compute_carry_overlay_units(inner_u, _display_carry_ratio)

	var low_mass := m < 30.0
	var shadow_col := _UIPanelStyle.INK
	var white_col := _UIPanelStyle.CREAM
	var bx := 0
	var by := 0
	var bw: int = outline_inner_u + 2 # +1 left border, +1 right border
	var bh: int = BAR_HEIGHT_UNITS

	# Outer dark shadow for contrast over bright world terrain
	_draw_px(bx + 1, by + bh, bw - 2, 1, shadow_col)
	_draw_px(bx + bw, by + 1, 1, bh - 2, shadow_col)
	_draw_px(bx + bw - 1, by + bh - 1, 1, 1, shadow_col)

	# Dark inner background trough (chamfered corners)
	var bg_col := _UIPanelStyle.WELL
	_draw_px(bx + 1, by + 1, outline_inner_u, bh - 2, bg_col)

	# Ghost damage trail (if mass recently dropped)
	if ghost_u > inner_u:
		_draw_px(bx + 1 + inner_u, by + 1, ghost_u - inner_u, bh - 2, Color(0.95, 0.45, 0.36, 0.75))

	# Base Slime Mass fill (crisp cream-white matching reference style)
	if inner_u > 0:
		var mass_top := Color("#d9efb9")
		var mass_mid := _UIPanelStyle.MINT
		var mass_bot := Color("#83ac80")
		if m > 160.0:
			mass_mid = Color("#abccd0")
		if low_mass:
			mass_top = Color("#ffc1ab")
			mass_mid = Color("#e26859").lerp(Color("#f08a77"), 0.5 + 0.5 * sin(_pulse_time * 7.0))
			mass_bot = Color("#ad493f")
		if _damage_flash > 0.01:
			mass_mid = mass_mid.lerp(Color(1.0, 0.42, 0.36, 1.0), _damage_flash * 0.7)

		_draw_px(bx + 1, by + 1, inner_u, 1, mass_top)
		_draw_px(bx + 1, by + 2, inner_u, bh - 4, mass_mid)
		_draw_px(bx + 1, by + bh - 2, inner_u, 1, mass_bot)

		if carry_u > 0:
			var carry_field := Color("#775533").lerp(Color("#9c4337"), _damage_flash)
			if low_mass:
				carry_field = mass_mid.lerp(Color("#541e25"), 0.56)
			_draw_carry_overlay(carry_u, carry_field)

	# Subtle 25 kg scale notches along bottom inner edge so unbounded mass growth is readable
	var tick_kg := 25.0
	while tick_kg < m - 3.0 and tick_kg <= 400.0:
		var tick_u := compute_bar_inner_units(tick_kg)
		if tick_u > 2 and tick_u < inner_u - 1:
			var is_major := is_equal_approx(fmod(tick_kg, 100.0), 0.0)
			var tick_h := 2 if is_major else 1
			var tick_col := Color(0.14, 0.16, 0.22, 0.65) if is_major else Color(0.14, 0.16, 0.22, 0.35)
			_draw_px(bx + 1 + tick_u, by + bh - 1 - tick_h, 1, tick_h, tick_col)
		tick_kg += 25.0

	# Crisp white stepped pixel-art pill border (1px chamfer on all 4 corners)
	_draw_px(bx + 1, by, bw - 2, 1, white_col) # top edge
	_draw_px(bx + 1, by + bh - 1, bw - 2, 1, white_col) # bottom edge
	_draw_px(bx, by + 1, 1, bh - 2, white_col) # left edge
	_draw_px(bx + bw - 1, by + 1, 1, bh - 2, white_col) # right edge

	# Subtle open-ended extension chevron when mass exceeds the 120 kg baseline (signals unbounded growth)
	if m > MASS_LINEAR_KNEE_KG + 0.5:
		var cx := bx + bw + 2
		var cy := by + 1
		var chev_col := Color(1.0, 1.0, 1.0, 0.85)
		_draw_px(cx, cy, 1, 1, chev_col)
		_draw_px(cx + 1, cy + 1, 1, 1, chev_col)
		_draw_px(cx + 2, cy + 2, 1, 1, chev_col)
		_draw_px(cx + 1, cy + 3, 1, 1, chev_col)
		_draw_px(cx, cy + 4, 1, 1, chev_col)

	# The mobility hint appears only while slowed. Lit arrows show remaining speed.
	if slime_stats != null:
		var move_ratio := slime_stats.get_total_move_mult(get_current_carry_mass())
		if move_ratio < 0.99:
			var start_x := bx + 1
			for badge: TextureRect in _badges.values():
				if badge.visible:
					start_x += ceili(float(BADGE_SPACING) / PX)
			for i in 3:
				var strength := clampf(move_ratio * 3.0 - i, 0.0, 1.0)
				var color := Color(Color.WHITE, 0.18 + strength * 0.82)
				var x := start_x + i * 4
				for row in 3:
					var tip := 1 - absi(row - 1)
					_draw_px(x + tip, by + bh + 2 + row, 1, 1, color)
