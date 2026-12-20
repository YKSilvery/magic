extends RefCounted

const ATLAS_PATH := "res://assets/ui/pixel_icons.png"
const BANK := preload("res://assets/ui/pixel_icons.tres")
const _ModuleCatalog = preload("res://scripts/systems/wand_module_catalog.gd")
const _CrackedVial = preload("res://scripts/data/cracked_vial.gd")
const ACTION_FOR_ITEM := {
	"fuel": "category_fuel",
	"knowledge": "mystery",
	"wood_bowl": "mortar",
	"stone_mortar": "mortar",
}
# Interface glyphs are authored white; on the paper UI they are drawn in slate ink.
const GLYPH_INK := Color("#3b4654")

static var _ink_atlas: Texture2D = null
static var _ink_tiles: Dictionary = {}
static var _ink_cache: Dictionary = {}
static var _procedural_cache: Dictionary = {}
static var _catalog_color_cache: Dictionary = {}
static var _dynamic_bottle_cache: Dictionary = {}

static func get_symbol(id: String) -> Texture2D:
	if id.is_empty():
		return null
	if ACTION_FOR_ITEM.has(id):
		return _ink(ACTION_FOR_ITEM[id])
	var def := ItemDatabase.get_item(id)
	if def != null:
		return _ink(ACTION_FOR_ITEM.get(def.category, def.category))
	return _ink(id)

static func get_icon(id: String) -> Texture2D:
	if BANK.has_animation(id):
		return BANK.get_frame_texture(id, 0)
	if _procedural_cache.has(id):
		return _procedural_cache[id]
	var tex := _build_procedural_icon(id)
	if tex != null:
		_procedural_cache[id] = tex
	return tex

static func get_icon_for_instance(inst: ItemInstance) -> Texture2D:
	if inst == null:
		return null
	var def := inst.get_def()
	var is_liquid_container := (
		inst.item_id in ["glass_vial", "cracked_glass_vial", "resin_flask", "reef_flask", "wood_bowl", "stone_mortar"]
		or (def != null and def.is_container and not def.is_wand() and not def.is_chargeable_weapon())
	)
	if is_liquid_container and (def == null or (not def.is_wand() and not def.is_chargeable_weapon())):
		var cap := inst.get_channel_capacity()
		var units := inst.get_contents_total_units()
		if inst.item_id in ["glass_vial", "cracked_glass_vial", "resin_flask", "reef_flask"] or units > 0.0001:
			var fill_ratio := clampf(units / cap, 0.0, 1.0) if cap > 0.0 else 0.0
			var unit_effects := inst.get_contents_unit_effects() if units > 0.0001 else {}
			var is_distilled := inst.states.has(ItemInstance.DISTILLED_EFFECTS_STATE)
			var crack_stage := _CrackedVial.get_stage(inst.states) if _CrackedVial.is_cracked_id(inst.item_id) else -1
			return get_dynamic_bottle_icon(unit_effects, fill_ratio, is_distilled, inst.item_id, crack_stage)
	return get_icon(inst.item_id)

static func get_dynamic_bottle_icon(
	unit_effects: Dictionary,
	fill_ratio: float,
	is_distilled: bool = false,
	container_id: String = "glass_vial",
	crack_stage: int = -1
) -> ImageTexture:
	var pal := LiquidNamer.get_visual_palette(unit_effects)
	var primary: Color = pal["primary"]
	var secondary: Color = pal["secondary"]
	var has_secondary: bool = bool(pal.get("has_secondary", false))
	var shimmer: bool = is_distilled or bool(pal.get("shimmer", false))
	var clamped_fill := clampf(fill_ratio, 0.0, 1.0)
	var fill_bucket := 0 if clamped_fill <= 0.001 else clampi(int(ceilf(clamped_fill * 8.0)), 1, 8)
	var is_bowl := container_id in ["wood_bowl", "stone_mortar"]
	var bottle_kind := container_id if container_id in ["wood_bowl", "stone_mortar", "resin_flask", "reef_flask"] else "glass_vial"
	if _CrackedVial.is_cracked_id(container_id) and crack_stage < 0:
		crack_stage = 0
	var key := "%s|%d|%d|%s|%s|%d|%d" % [
		bottle_kind,
		crack_stage,
		fill_bucket,
		primary.to_html(false) if fill_bucket > 0 else "empty",
		secondary.to_html(false) if (fill_bucket > 0 and has_secondary) else "none",
		1 if has_secondary else 0,
		1 if (shimmer and fill_bucket > 0) else 0,
	]
	if _dynamic_bottle_cache.has(key):
		return _dynamic_bottle_cache[key] as ImageTexture

	var img: Image
	if is_bowl:
		img = _render_dynamic_bowl_image(container_id, fill_bucket, primary, secondary, has_secondary, shimmer)
	elif bottle_kind == "resin_flask":
		img = _render_dynamic_resin_flask_image(fill_bucket, primary, secondary, has_secondary, shimmer)
	elif bottle_kind == "reef_flask":
		img = _render_dynamic_reef_flask_image(fill_bucket, primary, secondary, has_secondary, shimmer)
	else:
		img = _render_dynamic_vial_image(fill_bucket, primary, secondary, has_secondary, shimmer)
	if crack_stage >= 0 and bottle_kind == "glass_vial":
		_paint_vial_cracks(img, crack_stage, primary, fill_bucket)
	var tex := ImageTexture.create_from_image(img)
	if _dynamic_bottle_cache.size() >= 512:
		_dynamic_bottle_cache.clear()
	_dynamic_bottle_cache[key] = tex
	return tex

# Cumulative crack pixels per stage on the 16×16 glass vial body (x 4..11, y 6..13).
const VIAL_CRACK_PIXELS := [
	[Vector2i(9, 7), Vector2i(10, 8), Vector2i(10, 9)],
	[Vector2i(9, 10), Vector2i(5, 9), Vector2i(6, 10), Vector2i(6, 11)],
	[Vector2i(8, 11), Vector2i(9, 12), Vector2i(7, 8), Vector2i(11, 10), Vector2i(5, 12), Vector2i(7, 4)],
	[Vector2i(7, 12), Vector2i(4, 11), Vector2i(8, 9), Vector2i(10, 12), Vector2i(8, 5), Vector2i(11, 11)],
]

static func _paint_vial_cracks(img: Image, stage: int, liquid: Color, fill_bucket: int) -> void:
	var crack := Color("#f6fdff")
	var crack_dark := Color("#2a3746")
	for s in range(clampi(stage, 0, VIAL_CRACK_PIXELS.size() - 1) + 1):
		for pt: Vector2i in VIAL_CRACK_PIXELS[s]:
			var cur := img.get_pixel(pt.x, pt.y)
			img.set_pixel(pt.x, pt.y, crack_dark if cur.a > 0.9 and s >= 2 and (pt.x + pt.y) % 3 == 0 else crack)
	if stage >= 3:
		# Chipped shoulder and a leaking drop below the vial.
		img.set_pixel(11, 7, Color(0, 0, 0, 0))
		img.set_pixel(12, 8, Color(0, 0, 0, 0))
		if fill_bucket > 0:
			var drop := liquid
			drop.a = 0.95
			img.set_pixel(11, 15, drop)

static func _paint_flask_interior(
	img: Image,
	row_spans: Dictionary,
	fill_bucket: int,
	primary: Color,
	secondary: Color,
	has_secondary: bool,
	shimmer: bool,
	glass_tint: Color,
	glass_spec: Color,
	spec_points: Array,
	rim_hi_points: Array
) -> void:
	var top_liquid_y := 14 - fill_bucket # 13 for bucket 1 .. 6 for bucket 8
	for y in range(6, 14):
		var span: Vector2i = row_spans[y]
		for x in range(span.x, span.y + 1):
			if fill_bucket > 0 and y >= top_liquid_y:
				var col: Color
				if y == top_liquid_y:
					col = secondary.lightened(0.18) if has_secondary else primary.lightened(0.28)
				elif has_secondary and y == top_liquid_y + 1 and fill_bucket >= 4:
					col = primary.lerp(secondary, 0.52)
				elif y == 13:
					col = (primary.lerp(secondary, 0.32) if has_secondary else primary).darkened(0.24)
				else:
					col = primary
					if x == span.x:
						col = col.lightened(0.16)
					elif x == span.y:
						col = col.darkened(0.14)
				col.a = 0.96
				img.set_pixel(x, y, col)
			else:
				img.set_pixel(x, y, glass_tint)

	# Crisp glass specular streak on left curve
	for pt in spec_points:
		var cur := img.get_pixel(pt.x, pt.y)
		if cur.a < 0.5:
			img.set_pixel(pt.x, pt.y, glass_spec)
		else:
			img.set_pixel(pt.x, pt.y, cur.lerp(Color.WHITE, 0.42))

	# High-concentration / distilled shimmer sparkles & luminous rim highlight
	if shimmer and fill_bucket > 0:
		var rim_hi := primary.lightened(0.58)
		rim_hi.a = 0.92
		for pt in rim_hi_points:
			img.set_pixel(pt.x, pt.y, rim_hi)
		var spark_y1 := clampi(top_liquid_y, 6, 13)
		img.set_pixel(7, spark_y1, Color("#ffffff"))
		if fill_bucket >= 2:
			var spark_y2 := clampi(top_liquid_y + 1, 7, 13)
			img.set_pixel(6, spark_y2, Color("#fffbe0"))
		if fill_bucket >= 4:
			var spark_y3 := clampi(top_liquid_y + 2, 8, 13)
			img.set_pixel(9, spark_y3, Color("#fff5c2"))

static func _render_dynamic_vial_image(
	fill_bucket: int,
	primary: Color,
	secondary: Color,
	has_secondary: bool,
	shimmer: bool
) -> Image:
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))

	var outline := Color("#2a3746")
	var cork_hi := Color("#b88452")
	var cork_lo := Color("#8c5e35")
	var glass_tint := Color(0.76, 0.90, 0.96, 0.34)
	var glass_rim := Color(0.84, 0.94, 0.99, 0.65)
	var glass_spec := Color(0.96, 0.99, 1.0, 0.72)

	# Cork (rows 1..2, cols 6..9)
	for x in range(6, 10):
		img.set_pixel(x, 1, cork_hi if x < 9 else cork_lo)
		img.set_pixel(x, 2, cork_lo)
	img.set_pixel(6, 1, Color("#cfa06e"))

	# Glass lip & neck (rows 3..5)
	img.set_pixel(5, 3, outline)
	img.set_pixel(10, 3, outline)
	for x in range(6, 10):
		img.set_pixel(x, 3, glass_rim)
	for y in range(4, 6):
		img.set_pixel(6, y, outline)
		img.set_pixel(7, y, glass_spec if y == 4 else glass_tint)
		img.set_pixel(8, y, glass_tint)
		img.set_pixel(9, y, outline)

	# Flask interior row spans [min_x, max_x] for y = 6..13
	var row_spans := {
		6: Vector2i(6, 9),
		7: Vector2i(5, 10),
		8: Vector2i(4, 11),
		9: Vector2i(4, 11),
		10: Vector2i(4, 11),
		11: Vector2i(4, 11),
		12: Vector2i(4, 11),
		13: Vector2i(5, 10),
	}

	# Outline around body
	img.set_pixel(5, 6, outline)
	img.set_pixel(10, 6, outline)
	img.set_pixel(4, 7, outline)
	img.set_pixel(11, 7, outline)
	for y in range(8, 13):
		img.set_pixel(3, y, outline)
		img.set_pixel(12, y, outline)
	img.set_pixel(4, 13, outline)
	img.set_pixel(11, 13, outline)
	for x in range(5, 11):
		img.set_pixel(x, 14, outline)

	_paint_flask_interior(
		img,
		row_spans,
		fill_bucket,
		primary,
		secondary,
		has_secondary,
		shimmer,
		glass_tint,
		glass_spec,
		[Vector2i(5, 7), Vector2i(4, 8), Vector2i(4, 9)],
		[Vector2i(5, 6), Vector2i(10, 6)]
	)
	return img

static func _render_dynamic_resin_flask_image(
	fill_bucket: int,
	primary: Color,
	secondary: Color,
	has_secondary: bool,
	shimmer: bool
) -> Image:
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))

	var outline := Color("#3a2b1d")
	var cork_hi := Color("#c78f56")
	var cork_lo := Color("#966233")
	var resin_hi := Color("#efc070")
	var resin_mid := Color("#d9a252")
	var resin_lo := Color("#b37a32")
	var glass_tint := Color(0.80, 0.92, 0.96, 0.34)
	var glass_rim := Color(0.88, 0.95, 0.99, 0.68)
	var glass_spec := Color(0.97, 0.99, 1.0, 0.74)

	# Wide cork (rows 1..2, cols 5..10)
	for x in range(5, 11):
		img.set_pixel(x, 1, cork_hi if x < 9 else cork_lo)
		img.set_pixel(x, 2, cork_lo)
	img.set_pixel(5, 1, Color("#dba86e"))

	# Flared wide glass lip (row 3) & neck (row 4)
	img.set_pixel(4, 3, outline)
	img.set_pixel(11, 3, outline)
	for x in range(5, 11):
		img.set_pixel(x, 3, glass_rim)
	img.set_pixel(5, 4, outline)
	img.set_pixel(10, 4, outline)
	for x in range(6, 10):
		img.set_pixel(x, 4, glass_spec if x == 6 else glass_tint)

	# Amber resin reinforcing collar around shoulder (row 5)
	img.set_pixel(4, 5, outline)
	img.set_pixel(11, 5, outline)
	for x in range(5, 11):
		img.set_pixel(x, 5, resin_hi if x <= 6 else (resin_mid if x <= 9 else resin_lo))

	# Wider flask body interior spans [min_x, max_x] for y = 6..13
	var row_spans := {
		6: Vector2i(5, 10),
		7: Vector2i(4, 11),
		8: Vector2i(3, 12),
		9: Vector2i(3, 12),
		10: Vector2i(3, 12),
		11: Vector2i(3, 12),
		12: Vector2i(3, 12),
		13: Vector2i(4, 11),
	}

	# Outline & amber resin shoulder/clasp accents
	img.set_pixel(3, 6, outline)
	img.set_pixel(4, 6, resin_hi)
	img.set_pixel(11, 6, resin_lo)
	img.set_pixel(12, 6, outline)
	img.set_pixel(3, 7, outline)
	img.set_pixel(12, 7, outline)
	for y in range(8, 13):
		img.set_pixel(2, y, resin_mid if y == 10 else outline)
		img.set_pixel(13, y, resin_lo if y == 10 else outline)
	img.set_pixel(1, 10, outline)
	img.set_pixel(14, 10, outline)
	img.set_pixel(3, 13, outline)
	img.set_pixel(12, 13, outline)

	# Amber resin base rim (row 14) + bottom outline (row 15)
	img.set_pixel(3, 14, outline)
	img.set_pixel(12, 14, outline)
	for x in range(4, 12):
		img.set_pixel(x, 14, resin_mid if x < 9 else resin_lo)
		img.set_pixel(x, 15, outline)

	_paint_flask_interior(
		img,
		row_spans,
		fill_bucket,
		primary,
		secondary,
		has_secondary,
		shimmer,
		glass_tint,
		glass_spec,
		[Vector2i(4, 7), Vector2i(3, 8), Vector2i(3, 9)],
		[Vector2i(4, 6), Vector2i(11, 6)]
	)
	return img

static func _render_dynamic_reef_flask_image(
	fill_bucket: int,
	primary: Color,
	secondary: Color,
	has_secondary: bool,
	shimmer: bool
) -> Image:
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))

	var outline := Color("#20333b")
	var reef_hi := Color("#7ec4c0")
	var reef_mid := Color("#5fa8a6")
	var reef_lo := Color("#3b787a")
	var brass_hi := Color("#ebca7e")
	var brass_mid := Color("#d4a45a")
	var brass_lo := Color("#996d2f")
	var coral := Color("#d97b66")
	var glass_tint := Color(0.72, 0.90, 0.95, 0.36)
	var glass_spec := Color(0.95, 0.99, 1.0, 0.74)

	# Coral-capped brass stopper (rows 0..2)
	for x in range(6, 10):
		img.set_pixel(x, 0, outline)
	img.set_pixel(5, 1, outline)
	img.set_pixel(10, 1, outline)
	for x in range(6, 10):
		img.set_pixel(x, 1, coral if x < 9 else coral.darkened(0.18))
	img.set_pixel(5, 2, outline)
	img.set_pixel(10, 2, outline)
	for x in range(6, 10):
		img.set_pixel(x, 2, brass_hi if x == 6 else (brass_mid if x < 9 else brass_lo))

	# Gold-rimmed stopper collar (row 3) & stout neck (row 4)
	img.set_pixel(4, 3, outline)
	img.set_pixel(11, 3, outline)
	for x in range(5, 11):
		img.set_pixel(x, 3, brass_hi if x <= 6 else (brass_mid if x <= 9 else brass_lo))
	img.set_pixel(5, 4, outline)
	img.set_pixel(10, 4, outline)
	for x in range(6, 10):
		img.set_pixel(x, 4, glass_spec if x == 6 else glass_tint)

	# Teal reef-shell shoulder armor collar (row 5)
	img.set_pixel(3, 5, outline)
	img.set_pixel(12, 5, outline)
	for x in range(4, 12):
		img.set_pixel(x, 5, reef_hi if x <= 6 else (reef_mid if x <= 9 else reef_lo))

	# Stout wide armored bulb interior spans [min_x, max_x] for y = 6..13
	var row_spans := {
		6: Vector2i(4, 11),
		7: Vector2i(3, 12),
		8: Vector2i(3, 12),
		9: Vector2i(3, 12),
		10: Vector2i(3, 12),
		11: Vector2i(3, 12),
		12: Vector2i(3, 12),
		13: Vector2i(4, 11),
	}

	# Reef-shell armored side plating & outline
	img.set_pixel(2, 6, outline)
	img.set_pixel(3, 6, reef_hi)
	img.set_pixel(12, 6, reef_lo)
	img.set_pixel(13, 6, outline)
	for y in range(7, 13):
		img.set_pixel(1, y, outline)
		img.set_pixel(14, y, outline)
		var is_band := y == 9 or y == 10
		img.set_pixel(2, y, coral if y == 10 else (reef_hi if is_band else reef_mid))
		img.set_pixel(13, y, coral.darkened(0.18) if y == 10 else (reef_mid if is_band else reef_lo))
	img.set_pixel(2, 13, outline)
	img.set_pixel(3, 13, reef_mid)
	img.set_pixel(12, 13, reef_lo)
	img.set_pixel(13, 13, outline)

	# Reef-shell base cradle (row 14) + bottom outline (row 15)
	img.set_pixel(2, 14, outline)
	img.set_pixel(13, 14, outline)
	for x in range(3, 13):
		img.set_pixel(x, 14, reef_hi if x <= 5 else (reef_mid if x <= 9 else reef_lo))
		img.set_pixel(x, 15, outline)

	_paint_flask_interior(
		img,
		row_spans,
		fill_bucket,
		primary,
		secondary,
		has_secondary,
		shimmer,
		glass_tint,
		glass_spec,
		[Vector2i(4, 7), Vector2i(3, 8), Vector2i(3, 9)],
		[Vector2i(3, 6), Vector2i(12, 6)]
	)
	return img

static func _render_dynamic_bowl_image(
	container_id: String,
	fill_bucket: int,
	primary: Color,
	secondary: Color,
	has_secondary: bool,
	shimmer: bool
) -> Image:
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))

	var is_stone := container_id == "stone_mortar"
	var outline := Color("#30363e") if is_stone else Color("#4a2d18")
	var body_hi := Color("#9ea6b0") if is_stone else Color("#b87e4e")
	var body_mid := Color("#747c87") if is_stone else Color("#8f5b34")
	var body_lo := Color("#535a63") if is_stone else Color("#6b4123")
	var inner_dark := Color("#464d56") if is_stone else Color("#5c381e")

	# Back rim outline
	for x in range(3, 13):
		img.set_pixel(x, 5, outline)

	# Interior basin (rows 6..7, cols 3..12)
	for y in range(6, 8):
		img.set_pixel(2, y, outline)
		img.set_pixel(13, y, outline)
		for x in range(3, 13):
			img.set_pixel(x, y, inner_dark)

	# Liquid fill inside the bowl basin
	if fill_bucket > 0:
		var start_y := 7 if fill_bucket <= 3 else 6
		for y in range(start_y, 8):
			for x in range(3, 13):
				var col := primary
				if y == start_y:
					col = secondary.lightened(0.16) if (has_secondary and x >= 7) else primary.lightened(0.24)
				elif has_secondary and x >= 8:
					col = primary.lerp(secondary, 0.55)
				col.a = 0.96
				img.set_pixel(x, y, col)
		if fill_bucket >= 7:
			for x in range(5, 11):
				var crest := secondary.lightened(0.22) if has_secondary else primary.lightened(0.32)
				img.set_pixel(x, 5, crest)
		if shimmer:
			img.set_pixel(5, start_y, Color("#ffffff"))
			img.set_pixel(10, 7, Color("#fff7cc"))

	# Front lip & bowl body (rows 8..13)
	img.set_pixel(2, 8, outline)
	img.set_pixel(13, 8, outline)
	for x in range(3, 13):
		img.set_pixel(x, 8, body_hi if x < 10 else body_mid)
	img.set_pixel(2, 9, outline)
	img.set_pixel(13, 9, outline)
	for x in range(3, 13):
		img.set_pixel(x, 9, body_hi if x < 6 else (body_mid if x < 11 else body_lo))
	for y in range(10, 12):
		img.set_pixel(3, y, outline)
		img.set_pixel(12, y, outline)
		for x in range(4, 12):
			img.set_pixel(x, y, body_mid if x < 9 else body_lo)
	img.set_pixel(4, 12, outline)
	img.set_pixel(11, 12, outline)
	for x in range(5, 11):
		img.set_pixel(x, 12, body_lo)
	for x in range(5, 11):
		img.set_pixel(x, 13, outline)

	return img

static func _build_procedural_icon(id: String) -> Texture2D:
	if id == "old_electronic_record":
		return _draw_grid([
			"................", "....DDDDDDDD....", "...DWWWWWWWSD...", "..DWSBBBBBBSSD..",
			"..DWBCCCCCCBSD..", "..DWBWWWWWCBSD..", "..DWBCCCCCCBSD..", "..DWBWWWWCCBSD..",
			"..DWBCCCCCCBSD..", "..DSBBBBBBBSSD..", "..DSSSSSSSSSSD..", "..DSBBBSBGGBSD..",
			"..DSSSSSSSSSSD..", "...DBBBBBBBBD...", "....DDDDDDDD....", "................",
		], {"D": Color("#202836"), "B": Color("#2c474a"), "S": Color("#85948a"),
			"C": Color("#4aada6"), "W": Color("#d2ffdf"), "G": Color("#f2bd61")})
	if id == "old_backpack":
		return _draw_grid([
			"......DDDD......", ".....DSSSSD.....", "....DSDDDDSD....", "...DSD....DSD...",
			"...DSD....DSD...", "..DDDDDDDDDDDD..", ".DWWWYYYYYYYYSD.", ".DWYYYYYYYYYYSD.",
			".DSYYYYYYYYYYSD.", ".DSDSSSDDSSSDSD.", ".DSYDDDBBDDDYSD.", ".DSYYYDWWDYYYSD.",
			".DSYYYDSSDYYYSD.", "..DSSSSDDSSSSD..", "...DDDDDDDDDD...", "................",
		], {"D": Color("#3b3433"), "S": Color("#987452"), "Y": Color("#dac18b"),
			"W": Color("#f6e5ba"), "B": Color("#b48146")})
	if id in ["resin_flask", "reef_flask"]:
		return get_dynamic_bottle_icon({}, 0.0, false, id)
	if _CrackedVial.is_cracked_id(id):
		return get_dynamic_bottle_icon({}, 0.0, false, id, 0)
	if id == "simple_teleport_device":
		return _draw_grid([
			"................",
			".......DD.......",
			"......DCCD......",
			".......BB.......",
			"....DDBBBBDD....",
			"...DBSSSSSSBD...",
			"..DBSSCCCCSSBD..",
			"..DBSCWWWWCSBD..",
			"..DBSCWCCWCSBD..",
			"..DBSCWWWWCSBD..",
			"..DBSSCCCCSSBD..",
			"...DBSSBBSSBD...",
			"....DDBBBBDD....",
			".....DD..DD.....",
			"................",
			"................",
		], {
			"D": Color("#252d38"),
			"S": Color("#546273"),
			"B": Color("#cfa255"),
			"C": Color("#5fd3f3"),
			"W": Color("#e8fbff"),
		})
	if id == "buff_frost":
		return _draw_grid([
			"................",
			".......XX.......",
			".....X.WW.X.....",
			"......XWWX......",
			"..X...XCCX...X..",
			"..XX.X.WW.X.XX..",
			"...XWWXWWXWWX...",
			".XWWCWWWWWWCWWX.",
			".XWWCWWWWWWCWWX.",
			"...XWWXWWXWWX...",
			"..XX.X.WW.X.XX..",
			"..X...XCCX...X..",
			"......XWWX......",
			".....X.WW.X.....",
			".......XX.......",
			"................",
		], {"X": Color("#4ab8e8"), "C": Color("#9ceeff"), "W": Color("#eefbff")})
	if id == "buff_brittle":
		return _draw_grid([
			"................",
			"......DDDD......",
			"....DDYYYYDD....",
			"...DYHHYYDYYD...",
			"..DYHHYYDYYYYD..",
			"..DYYYYDDYYYYD..",
			"..DYYYDDYYYYYD..",
			"..DYYDDYYYYYYD..",
			"..DYYDYYYYYYYD..",
			"...DYYDDYYYYD...",
			"...DYYYDDYYYD...",
			"....DYYYDYYD....",
			".....DYYD.D.....",
			"......DD.D......",
			"................",
			"................",
		], {"D": Color("#4a4212"), "Y": Color("#d1c738"), "H": Color("#f6ef8a")})
	if id == "buff_armor":
		return _draw_grid([
			"................",
			".....DDDDDD.....",
			"...DDBBBBBBDD...",
			"..DBHHBBBBBBBD..",
			"..DBHBBBBBBBBD..",
			"..DBHBBHHBBBBD..",
			"..DBBBBHHBBBBD..",
			"..DBBBBBBBBBBD..",
			"..DBBBBBBBBBBD..",
			"...DBBBBBBBBD...",
			"...DDBBBBBBDD...",
			"....DDBBBBDD....",
			".....DDBBDD.....",
			"......DDDD......",
			".......DD.......",
			"................",
		], {"D": Color("#2c3c4f"), "B": Color("#7a9ec7"), "H": Color("#cfe2f7")})
	if id == "buff_blind":
		return _draw_grid([
			"................",
			".............RR.",
			"....DDDDDD..RR..",
			"..DDPPPPPPDRR...",
			".DPPPWWWWPRRPD..",
			".DPPWWKKWRRPPD..",
			".DPWWKKKKRRWPD..",
			".DPWWKKRRKKWPD..",
			".DPWWKRRKKKWPD..",
			".DPPWRRKKWWPPD..",
			".DPPRRWWWWPPPD..",
			"..DRRPPPPPPDD...",
			"..RR.DDDDDD.....",
			".RR.............",
			"................",
			"................",
		], {"D": Color("#1b1326"), "P": Color("#4b3569"), "W": Color("#b8a8cf"), "K": Color("#140d1e"), "R": Color("#d9536f")})
	if id == "buff_sinking":
		return _draw_grid([
			"................",
			"......DDD.......",
			".....DC.CD......",
			".....DDDDD......",
			"....DYYYYYD.....",
			"....DYYYYSD.....",
			"...DYYSSSSSD....",
			"...DDDDDDDDD....",
			"................",
			".CC...CCC...CC..",
			"...CCC...CCC....",
			"......CCC.......",
			".....CCCCC......",
			"......CCC.......",
			".......C........",
			"................",
		], {"D": Color("#252d38"), "C": Color("#9ce6f1"), "Y": Color("#f6d38d"), "S": Color("#b58b51")})
	if id == "buff_gravity":
		return _draw_grid([
			"................",
			".....PPPPPP.....",
			"...PP......PP...",
			"..P...LLLL...P..",
			".P..LLDDDDLL..P.",
			".P.LDDKKKKDDL.P.",
			".P.LDKPPPPKDL.P.",
			".P.LDKPKKPKDL.P.",
			".P.LDKPPPPKDL.P.",
			".P.LDDKKKKDDL.P.",
			".P..LLDDDDLL..P.",
			"..P...LLLL...P..",
			"...PP......PP...",
			".....PPPPPP.....",
			"................",
			"................",
		], {"K": Color("#1c0d30"), "D": Color("#4b2178"), "P": Color("#7a3dc2"), "L": Color("#c89bff")})
	if id == "buff_paralyze":
		return _draw_grid([
			"................",
			"........DDDD....",
			".......DYYYD....",
			"......DYYWYD....",
			".....DYYWYD.....",
			"....DYYWYYD.....",
			"...DYYWYYYYDD...",
			"..DYYWYYYYYYYD..",
			"..DDDDDDYYWYYD..",
			".......DYYWYD...",
			"......DYYWYD....",
			".....DYYWYD.....",
			"....DYYWYD......",
			"...DYYYDD.......",
			"...DDDD.........",
			"................",
		], {"D": Color("#4a3808"), "Y": Color("#f5d22b"), "W": Color("#fffbe0")})
	if id == "mat_gravity_stone":
		return _draw_grid([
			"................", "......KKKK......", "....KKLLHHK.....", "...KLLHHHHHK....",
			"...KHHHHMMMK.KK.", "..KHHHMMMDMK.KH.", "..KMMWMMDDDK....", ".KKWWMWDDDWKK...",
			"..KMDDDWWWDK....", "..KMMDDDDDK..K..", "...KMMDDDDK.KMK.", ".KK.KMDDDK...K..",
			".KH..KDDK.......", "......KK........", "................", "................",
		], {"K": Color("#292538"), "D": Color("#504962"), "M": Color("#716883"), "H": Color("#988fb3"), "L": Color("#c0b6d7"), "W": Color("#ebdfff")})
	if id == "mat_purification_leaf":
		return _draw_grid([
			"................", "............KKK.", ".........KKKGLK.", ".......KKGGLGGK.",
			"......KGGLWDGDK.", ".....KGGLWDGDK..", "....KGGLWDGGDK..", "....KGLWDGGDK...",
			"...KGLWDGDDK....", "...KGWDGDDK.....", "...KWDGDKK......", "...KWDKK........",
			"..KWKK..........", ".KLK............", "..K.............", "................",
		], {"K": Color("#203f3c"), "D": Color("#376858"), "G": Color("#64a88d"), "L": Color("#9ed8b9"), "W": Color("#e9f7dc")})
	if id == "mat_night_frost_fruit":
		return _draw_grid([
			"................",
			".......DD.......",
			"......DDDD......",
			".....DDCCDD.....",
			"....DCWWCCCD....",
			"...DCWWCCCCCD...",
			"...DCCCBBCCCD...",
			"..DDCCBBBBCCDD..",
			"..DCWWBBBBWWCD..",
			"..DCCBBBBBBCCD..",
			"...DCBBBBBBCD...",
			"...DDBBBBBBDD...",
			"....DDBBBBDD....",
			".....DDDDDD.....",
			"................",
			"................",
		], {"D": Color("#233352"), "B": Color("#55c0eb"), "C": Color("#8ce8ff"), "W": Color("#eefbff")})
	if id in ["frost_juice", "gravity_juice"]:
		var gravity := id == "gravity_juice"
		return _draw_grid([
			"................",
			"......KKKK......",
			"......KGGK......",
			".....GGGGGG.....",
			"......GGGG......",
			".....GGCCGG.....",
			"....GGCCCCGG....",
			"...GGWWCCCCGG...",
			"...GWWCCCCCCGG..",
			"...GCCCCCCCCCG..",
			"...GCCCCBBBBGG..",
			"...GGCCBBBBGG...",
			"....GGBBBBGG....",
			".....GGGGGG.....",
			"................",
			"................",
		], {"K": Color("#996d44"), "G": Color("#cfefff"), "B": Color("#685787") if gravity else Color("#58c4ee"), "C": Color("#a99ac7") if gravity else Color("#8ce8ff"), "W": Color("#f0fcff")})
	if id == "mat_ink_sac":
		return _draw_grid([
			"................",
			".......DD.......",
			"......DPPD......",
			".....DPVVPD.....",
			"....DPVLLVPD....",
			"...DPVVVVVVPD...",
			"...DVVLDDVVVD...",
			"..DDVVDKKDVDD...",
			"..DPVVDKKDVPD...",
			"..DPVVDDDDVPD...",
			"...DPVVVVVPD....",
			"...DDPPPPPPD....",
			"....DDPPPPDD....",
			".....DDDDDD.....",
			"................",
			"................",
		], {"D": Color("#1a1026"), "K": Color("#0e0814"), "P": Color("#3c2259"), "V": Color("#633a8a"), "L": Color("#b28be0")})
	if id == "mat_blaze_core":
		return _draw_grid([
			"................", ".......DD.......", "......DYYD......", "...DD.DYWD.DD...",
			"..DYYDYWWYDRYD..", "..DRYRYWWYRYRD..", "..DRRYWWWWYRRD..", "...DRYWWWWYRD...",
			"...DRRYWWYRRD...", "....DRRYYRRD....", "..DDDDRYYRDDDD..", "..DGGGDRRDGGGD..",
			"...DDGGGGGGDD...", ".....DDGGDD.....", ".......DD.......", "................",
		], {"D": Color("#4c1a29"), "Y": Color("#ffac1c"), "W": Color("#fff99b"), "R": Color("#ed411a"), "G": Color("#587533")})
	if id == "mat_rhino_horn":
		return _draw_grid([
			"................", "............DD..", "...........DHD..", "....DD....DHGD..",
			"....DHD..DHGD...", "....DGHDGHGSD...", "....DGHHGGSD....", "....DGHGGSD.....",
			"....DHGGSD......", "...DHGGSD.......", "..DHLBSD........", "..DLHLBSD.......",
			"..DBLLBBD.......", "...DBBBD........", "....DDD.........", "................",
		], {"D": Color("#201936"), "G": Color("#dfbc7e"), "H": Color("#ffefbe"), "S": Color("#996749"), "B": Color("#474079"), "L": Color("#838fcd")})
	if id == "mat_tiger_elytron":
		return _draw_grid([
			"................", ".........DDDD...", ".......DDTTTGD..", "......DHLTTGGD..",
			".....DHLTTGGTSD.", "....DHLTTGGTTSD.", "...DHLTGGTTTGSD.", "...DLGGTTTTGGD..",
			"..DGGTTTTTGGSD..", "..DTTTTTGGSSD...", "..DTTTGGSSSD....", "..DTGGSSSSD.....",
			"..DGGSSSDD......", "..DSSSDD........", "...DDD..........", "................",
		], {"D": Color("#112433"), "S": Color("#095560"), "T": Color("#16948d"), "L": Color("#44dfbd"), "H": Color("#beffdd"), "G": Color("#ffbf48")})
	if id == "mat_spore_sac":
		return _draw_grid([
			"................",
			".......GG.......",
			"......GggG......",
			".....DDGGDD.....",
			"....DRRRRPPD....",
			"...DRRYRRPRPD...",
			"...DRRRRRRPRD...",
			"..DDRRPRRRYRDD..",
			"..DRYRRRRRRPPD..",
			"..DRRRRRYRRPPD..",
			"...DRRPRRRRPD...",
			"...DDRPRRRPPD...",
			"....DDPPPPDD....",
			".....DDDDDD.....",
			"................",
			"................",
		], {"D": Color("#3b101e"), "P": Color("#8c2348"), "R": Color("#c94b5e"), "Y": Color("#f5d47a"), "G": Color("#3e522d"), "g": Color("#6f8c4d")})
	if id == "mat_reef_shell":
		return _draw_grid([
			"................",
			"......DDDD......",
			"....DDHSSSDD....",
			"...DHSSMMSSHD...",
			"..DHSMMLLMMSSD..",
			"..DSMMLLLLMMMD..",
			".DDMMLDDLLMMLDD.",
			".DHMMDDDDMMSSHD.",
			".DSMMSSSSMMSSSD.",
			"..DDMMMMMMSSDD..",
			"...DDMMMMSSDD...",
			"....DDDDDDDD....",
			".....DDDDDD.....",
			"................",
			"................",
			"................",
		], {"D": Color("#243947"), "M": Color("#46697d"), "S": Color("#6b95aa"), "H": Color("#9ec4d4"), "L": Color("#d4edf5")})
	if id == "blind_juice":
		return _draw_grid([
			"................",
			"......KKKK......",
			"......KGGK......",
			".....GGGGGG.....",
			"......GGGG......",
			".....GGPPGG.....",
			"....GGPPPPGG....",
			"...GGLLPPPPGG...",
			"...GLLPPPPPPGG..",
			"...GPPPPPPPPPG..",
			"...GPPPPDDDDGG..",
			"...GGPPDDDDGG...",
			"....GGDDDDGG....",
			".....GGGGGG.....",
			"................",
			"................",
		], {"K": Color("#7d5a3b"), "G": Color("#b9b0cf"), "D": Color("#1d102b"), "P": Color("#472669"), "L": Color("#a97ee0")})
	if id == "armor_juice":
		return _draw_grid([
			"................",
			"......KKKK......",
			"......KGGK......",
			".....GGGGGG.....",
			"......GGGG......",
			".....GGSSGG.....",
			"....GGSSSSGG....",
			"...GGLLSSSSGG...",
			"...GLLSSSSSSGG..",
			"...GSSSSSSSSSG..",
			"...GSSSSMMMMGG..",
			"...GGSSMMMMGG...",
			"....GGMMMMGG....",
			".....GGGGGG.....",
			"................",
			"................",
		], {"K": Color("#8b6340"), "G": Color("#c8dde8"), "M": Color("#3f6378"), "S": Color("#6894ab"), "L": Color("#cde7f2")})
	if id == "armor_elixir":
		return _draw_grid([
			"................",
			"......KKKK......",
			"......KGGK......",
			".....GGGGGG.....",
			"......GGGG......",
			".....GGHHGG.....",
			"....GGHHHHGG....",
			"...GGWWBHHHGG...",
			"...GWWBHHHHHGG..",
			"...GHHBBHHHHHG..",
			"...GHHHBSSSSGG..",
			"...GGHHSSSSGG...",
			"....GGSSSSGG....",
			".....GGGGGG.....",
			"................",
			"................",
		], {"K": Color("#a88246"), "G": Color("#d8f0f8"), "S": Color("#4e849e"), "H": Color("#78b8d4"), "B": Color("#a4e6ff"), "W": Color("#f2fcff")})
	if id == "crystal_slurry":
		return _draw_grid([
			"................",
			"......KKKK......",
			"......KGGK......",
			".....GGGGGG.....",
			"......GGGG......",
			".....GGCCGG.....",
			"....GGCCCCGG....",
			"...GGWWCWCCGG...",
			"...GWWCBBCCCGG..",
			"...GCCBBCCWCCG..",
			"...GCCCBBDDDGG..",
			"...GGCCDDDDGG...",
			"....GGDDDDGG....",
			".....GGGGGG.....",
			"................",
			"................",
		], {"K": Color("#8b6340"), "G": Color("#c8ecfa"), "D": Color("#2b7d9e"), "B": Color("#48b9de"), "C": Color("#63e6ff"), "W": Color("#ebfdff")})
	if id == "crystal_thorn_liquid":
		return _draw_grid([
			"................",
			"......KKKK......",
			"......KGGK......",
			".....GGGGGG.....",
			"......GGGG......",
			".....GGTTGG.....",
			"....GGTWTTGG....",
			"...GGWWTTTWGG...",
			"...GWWTTTTTTGG..",
			"...GTTWTTDDTTG..",
			"...GTTTDDDDDGG..",
			"...GGTTDDDDGG...",
			"....GGDDDDGG....",
			".....GGGGGG.....",
			"................",
			"................",
		], {"K": Color("#947044"), "G": Color("#ccf5ea"), "D": Color("#1d8a75"), "T": Color("#4be8c8"), "W": Color("#e8fff9")})
	if id == "frost_shard_mixture":
		return _draw_grid([
			"................",
			"......KKKK......",
			"......KGGK......",
			".....GGGGGG.....",
			"......GGGG......",
			".....GGCCGG.....",
			"....GGWCCWGG....",
			"...GGWWCCWWGG...",
			"...GWWCCCCWWGG..",
			"...GCCWCCWCCCG..",
			"...GCCCBBBBBGG..",
			"...GGCCBBBBGG...",
			"....GGBBBBGG....",
			".....GGGGGG.....",
			"................",
			"................",
		], {"K": Color("#996d44"), "G": Color("#d6f4ff"), "B": Color("#3896cc"), "C": Color("#6ed4ff"), "W": Color("#f5fdff")})
	if id == "flame_oil":
		return _draw_grid([
			"................",
			"......KKKK......",
			"......KGGK......",
			".....GGGGGG.....",
			"......GGGG......",
			".....GGOOGG.....",
			"....GGYOOOGG....",
			"...GGYYOOOOGG...",
			"...GYYOOYOOOGG..",
			"...GOOOYYOORRG..",
			"...GOOORRRRRGG..",
			"...GGORRRRRGG...",
			"....GGRRRRGG....",
			".....GGGGGG.....",
			"................",
			"................",
		], {"K": Color("#8b5a34"), "G": Color("#ffe2c8"), "R": Color("#c43314"), "O": Color("#ff6e24"), "Y": Color("#ffd859")})
	if id == "shadow_corrosion_liquid":
		return _draw_grid([
			"................",
			"......KKKK......",
			"......KGGK......",
			".....GGGGGG.....",
			"......GGGG......",
			".....GGPPGG.....",
			"....GGPLPPGG....",
			"...GGLLPPLLGG...",
			"...GLLPPPPPGG...",
			"...GPPPLPPDDGG..",
			"...GPPPDDDDDGG..",
			"...GGPPDDDDGG...",
			"....GGDDDDGG....",
			".....GGGGGG.....",
			"................",
			"................",
		], {"K": Color("#7d5a3b"), "G": Color("#cfc2e8"), "D": Color("#291140"), "P": Color("#5c2a86"), "L": Color("#c68fff")})
	if id == "spore_toxin":
		return _draw_grid([
			"................",
			"......KKKK......",
			"......KGGK......",
			".....GGGGGG.....",
			"......GGGG......",
			".....GGRRGG.....",
			"....GGRYRRGG....",
			"...GGLLRRRRGG...",
			"...GLLRRRYRRGG..",
			"...GRRRRRRDDGG..",
			"...GRRYDDDDDGG..",
			"...GGRRDDDDGG...",
			"....GGDDDDGG....",
			".....GGGGGG.....",
			"................",
			"................",
		], {"K": Color("#8b6340"), "G": Color("#e8c8d4"), "D": Color("#6e1a36"), "R": Color("#b53d5c"), "L": Color("#e884a0"), "Y": Color("#f5d47a")})
	if id == "concentrated_spore_elixir":
		return _draw_grid([
			"................",
			"......KKKK......",
			"......KGGK......",
			".....GGGGGG.....",
			"......GGGG......",
			".....GGPPGG.....",
			"....GGPYPPGG....",
			"...GGLLPPYLGG...",
			"...GLLPPPPPPGG..",
			"...GPPPYPPDDGG..",
			"...GPPPDDDDDGG..",
			"...GGPPDDDDGG...",
			"....GGDDDDGG....",
			".....GGGGGG.....",
			"................",
			"................",
		], {"K": Color("#a88246"), "G": Color("#f0c2d2"), "D": Color("#4a0e24"), "P": Color("#8c2348"), "L": Color("#e05e88"), "Y": Color("#ffe082")})
	if id == "nozzle_lob":
		return _draw_grid([
			"................",
			"......WWWW......",
			"....WW....WW....",
			"...W........W...",
			"................",
			"..BB..DDDD..BB..",
			"..BH.DBHHBD.HB..",
			"..BHDDBBBBDDHB..",
			"..BHDDBHHBDDHB..",
			"..BH.DBBBBD.HB..",
			"..BB..DDDD..BB..",
			".....DDDDDD.....",
			"......BBBB......",
			"................",
			"................",
			"................",
		], {"D": Color("#5c3d22"), "B": Color("#b5814b"), "H": Color("#ecc38a"), "W": Color("#f6e4c4")})
	if id == "nozzle_spray":
		return _draw_grid([
			"................",
			".............W..",
			"..........WW....",
			"........DD......",
			".......DHH..W...",
			".BB...DCCC......",
			".BHDDDCCCC..W...",
			".BHCCCCHHC......",
			".BHCCCCHHC..W...",
			".BHDDDCCCC......",
			".BB...DCCC..W...",
			".......DHH......",
			"........DD..W...",
			"..........WW....",
			"................",
			"................",
		], {"D": Color("#466973"), "B": Color("#c89c57"), "H": Color("#e4f7fa"), "C": Color("#7ebec9"), "W": Color("#b5eff7")})
	if id == "nozzle_jet":
		return _draw_grid([
			"................",
			"................",
			"....DD..DD......",
			"....DH..DH......",
			".BB.DG..DG......",
			".BHDDDGGDD....W.",
			".BHGHHGGHHGG.WW.",
			".BHWWWWWWWWWWWW.",
			".BHGHHGGHHGG.WW.",
			".BHDDDGGDD....W.",
			".BB.DG..DG......",
			"....DH..DH......",
			"....DD..DD......",
			"................",
			"................",
			"................",
		], {"D": Color("#594f32"), "B": Color("#a88446"), "G": Color("#caa94f"), "H": Color("#f5e19a"), "W": Color("#fff8d6")})
	if id == "nozzle_nova":
		return _draw_grid([
			"................",
			".....DDDDDD.....",
			"...DDLLHHLLDD...",
			"..DL........LD..",
			"..D..DDDDDD..D..",
			".BB.DMHWWMMD.BB.",
			".BHDMHWMMWHMDHB.",
			".BHDMWMLLMWMDHB.",
			".BHDMHWMMWHMDHB.",
			".BB.DMHWWMMD.BB.",
			"..D..DDDDDD..D..",
			"..DL........LD..",
			"...DDLLHHLLDD...",
			".....DDDDDD.....",
			"................",
			"................",
		], {"D": Color("#486469"), "B": Color("#c89c57"), "M": Color("#8ec7be"), "L": Color("#cfc6eb"), "H": Color("#def7f2"), "W": Color("#f4fffd")})
	if id == "nozzle_orb":
		return _draw_grid([
			"................",
			"....DDDDDDDD....",
			"...DCCCCCCCCD...",
			"..DC........CD..",
			".....DDDDDD.....",
			".BB.DCHWWCCD.BB.",
			".BHDCWWLLHCCDHH.",
			".BHDCWLLLLCCDHB.",
			".BHDCLLLLCCCDHB.",
			".BB.DCCLLCCD.BB.",
			".....DDDDDD.....",
			"..DC........CD..",
			"...DCCCCCCCCD...",
			"....DDDDDDDD....",
			"................",
			"................",
		], {"D": Color("#3d4a6e"), "B": Color("#c89c57"), "C": Color("#7d95cf"), "L": Color("#a9c0f5"), "H": Color("#d5e2ff"), "W": Color("#f5f9ff")})
	var def := ItemDatabase.get_item(id)
	if def != null and def.is_liquid:
		return get_dynamic_bottle_icon(def.effects, 1.0)
	var mod_specs := _ModuleCatalog.get_module_specs()
	if mod_specs.has(id):
		return _build_wand_module_icon(id, mod_specs[id] as Dictionary)
	return null

static func _get_catalog_module_color(id: String, rarity: String) -> Color:
	if _catalog_color_cache.is_empty():
		for entry in _ModuleCatalog.get_item_entries():
			var eid := String(entry.get("id", ""))
			if not eid.is_empty() and entry.has("color"):
				_catalog_color_cache[eid] = entry["color"]
	if _catalog_color_cache.has(id):
		return _catalog_color_cache[id]
	return _ModuleCatalog.RARITY_COLORS.get(rarity, Color(0.7, 0.8, 0.85))

static func _build_wand_module_icon(id: String, spec: Dictionary) -> Texture2D:
	var icon_group := String(spec.get("icon_group", "conditioner"))
	var rarity := String(spec.get("rarity", _ModuleCatalog.RARITY_COMMON))
	var base_col := _get_catalog_module_color(id, rarity)
	var ports: Array = spec.get("ports", [])
	var palette := {
		"D": base_col.darkened(0.62).lerp(Color("#242c36"), 0.50),
		"S": Color("#5c6874"),
		"s": Color("#83929e"),
		"B": Color("#c89c57"),
		"b": Color("#f0d38c"),
		"G": Color("#99bfc2"),
		"M": base_col,
		"L": base_col.lightened(0.32),
		"H": base_col.lightened(0.62),
		"W": base_col.lightened(0.84),
		"F": Color("#ff8a36"),
		"f": Color("#ffd166"),
	}
	var rows := _wand_module_grid_for(icon_group, ports.size())
	var img := _draw_grid_image(rows, palette)
	_stamp_rarity_pip(img, rarity)
	return ImageTexture.create_from_image(img)

static func _stamp_rarity_pip(img: Image, rarity: String) -> void:
	if rarity == _ModuleCatalog.RARITY_UNCOMMON:
		var rim := Color("#1c5938")
		var fill := Color("#4be08a")
		var hi := Color("#c4ffe0")
		img.set_pixel(13, 0, rim)
		img.set_pixel(14, 0, rim)
		img.set_pixel(15, 0, rim)
		img.set_pixel(13, 1, rim)
		img.set_pixel(14, 1, hi)
		img.set_pixel(15, 1, fill)
		img.set_pixel(13, 2, rim)
		img.set_pixel(14, 2, fill)
		img.set_pixel(15, 2, rim)
	elif rarity == _ModuleCatalog.RARITY_RARE:
		var rim := Color("#8a4f12")
		var fill := Color("#f5b83d")
		var hi := Color("#fff1a8")
		img.set_pixel(13, 0, rim)
		img.set_pixel(14, 0, rim)
		img.set_pixel(15, 0, rim)
		img.set_pixel(13, 1, rim)
		img.set_pixel(14, 1, hi)
		img.set_pixel(15, 1, fill)
		img.set_pixel(13, 2, rim)
		img.set_pixel(14, 2, fill)
		img.set_pixel(15, 2, rim)

static func _wand_module_grid_for(icon_group: String, port_count: int) -> Array[String]:
	match icon_group:
		"pipe_cross":
			return [
				".....BBBBBB.....",
				".....bbbbbb.....",
				"......DGGD......",
				"......DMGD......",
				"......DMGD......",
				"BbDDDDDMMDDDDDbB",
				"BbGMMMLLLLMMMGBb",
				"BbGMLHWWWWLHMGbB",
				"BbGMLHWWWWLHMGbB",
				"BbGMMMLLLLMMMGBb",
				"BbDDDDDMMDDDDDbB",
				"......DMGD......",
				"......DMGD......",
				"......DGGD......",
				".....bbbbbb.....",
				".....BBBBBB.....",
			]
		"coupler":
			if port_count >= 4:
				return [
					"......BBBB......",
					"......bHHb......",
					".....DDWWDD.....",
					"....DSMMMMMD....",
					"...DSMLLLLMSD...",
					"BbDDMLHWWLHMDDBb",
					"BbGMMLWWWWLMMGBb",
					"BbGMMLWWWWLMMGBb",
					"BbGMMLWWWWLMMGBb",
					"BbDDMLHWWLHMDDBb",
					"...DSMLLLLMSD...",
					"....DSMMMMMD....",
					".....DDWWDD.....",
					"......bHHb......",
					"......BBBB......",
					"................",
				]
			return [
				"................",
				"......BBBB......",
				"......bHHb......",
				".....DDWWDD.....",
				"....DSMMMMMD....",
				"BbDDMMLLLLMMDDBb",
				"BbGMMLHWWLHMMGBb",
				"BbGMMLWWWWLMMGBb",
				"BbGMMLHWWLHMMGBb",
				"BbDDMMLLLLMMDDBb",
				"....DSMMMMMD....",
				".....DDDDDD.....",
				"................",
				"................",
				"................",
				"................",
			]
		"coupler_fire":
			return [
				"................",
				"................",
				".....DDDDDD.....",
				"...DDSMMMMDDD...",
				"..DSMMFFFFMMSD..",
				"BbDMMFffffFMMDBb",
				"BbGMFffWWffFMGBb",
				"BbGMFfWWWWfFMGBb",
				"BbGMFffWWffFMGBb",
				"BbDMMFffffFMMDBb",
				"..DSMMFFFFMMSD..",
				"...DDSMMMMDDD...",
				".....DDDDDD.....",
				"................",
				"................",
				"................",
			]
		"flame_burst":
			return [
				"................", "....DDDDDDDD....", "...DbBBBBBBbD...", "..DDMMMMMMMMDD..",
				"..DMMMMMMMMMMD..", "..DMbfMbfMbfMD..", "DDDMGLMGLMGLMDDD", "GssMGLMGLMGLMMss",
				"GssMGLMGLMGLMMss", "DDDMGLMGLMGLMDDD", "..DMbfMbfMbfMD..", "..DMMMMMMMMMMD..",
				"..DDMMMMMMMMDD..", "...DBBBBBBBBD...", "....DDDDDDDD....", "................",
			]
		"rhino_pressure":
			return [
				"................", "....DDDDDDDD....", "...DbBBBBBBbD...", "..DDMMMMMMMMDD..",
				"..DMbMMMMMMbMD..", "..DMLbMMMMbLMD..", "DDDMMLbGGbLMMDDD", "GssMMMLffLMMMMss",
				"GssMMMLffLMMMMss", "DDDMMLbGGbLMMDDD", "..DMLbMMMMbLMD..", "..DMbMMMMMMbMD..",
				"..DDMMMMMMMMDD..", "...DBBBBBBBBD...", "....DDDDDDDD....", "................",
			]
		"tiger_accel":
			return [
				"................", "....DDDDDDDD....", "...DbBBBBBBbD...", "..DDMMMMMMMMDD..",
				"..DMLbfMMbfMMD..", "..DMMLbfMMbfMD..", "DDDMMLLbfMMbfDDD", "GssMMMMLbfMMbfss",
				"GssMMMMLbfMMbfss", "DDDMMLLbfMMbfDDD", "..DMMLbfMMbfMD..", "..DMLbfMMbfMMD..",
				"..DDMMMMMMMMDD..", "...DBBBBBBBBD...", "....DDDDDDDD....", "................",
			]
		"speed":
			return [
				"................",
				"................",
				"....DD....DD....",
				"...DMLD..DMLD...",
				"..DMLHWD.DMLHWD.",
				"BbD.MLHWDDMLHWD.",
				"BbG..MLHWWMLHWDB",
				"BbG...MLHWWMLHWD",
				"BbG...MLHWWMLHWD",
				"BbG..MLHWWMLHWDB",
				"BbD.MLHWDDMLHWD.",
				"..DMLHWD.DMLHWD.",
				"...DMLD..DMLD...",
				"....DD....DD....",
				"................",
				"................",
			]
		"extend":
			return [
				"................",
				".......DD.......",
				"......DWW.......",
				".....DLHHLD.....",
				"....DD.ML.DD....",
				"BbD....ML....DBb",
				"BbGLHHWMMWHHLGBb",
				"BbGWMMMMMMMMWGBb",
				"BbGWMMMMMMMMWGBb",
				"BbGLHHWMMWHHLGBb",
				"BbD....ML....DBb",
				"....DD.ML.DD....",
				".....DLHHLD.....",
				"......DWW.......",
				".......DD.......",
				"................",
			]
		"damage":
			return [
				"................",
				".......DD.......",
				"......DMMD......",
				".....DMLHMD.....",
				"...DDMLLHMMDD...",
				"BbDDMLHWWLHMDDbB",
				"BbGMLLWWWWLLMGBb",
				"BbGMLHWWWWLHMGbB",
				"BbGMLHWWWWLHMGbB",
				"BbGMLLWWWWLLMGBb",
				"BbDDMLHWWLHMDDbB",
				"...DDMLLHMMDD...",
				".....DMLHMD.....",
				"......DMMD......",
				".......DD.......",
				"................",
			]
		"flow":
			return [
				"................",
				".........DDDD...",
				".......DDMMLD...",
				".....DDMMLHWD...",
				"....DMMLLHWWDD..",
				"BbDDMMLHWWLLMD..",
				"BbGMMLHWWLLMMD..",
				"BbGMLHWWLLMMMD..",
				"BbGMLHWWLLMMMD..",
				"BbGMMLHWWLLMMD..",
				"BbDDMMLHWWLLMD..",
				"....DMMLLHWWDD..",
				".....DDMMLHWD...",
				".......DDMMLD...",
				".........DDDD...",
				"................",
			]
		"timing":
			return [
				"................",
				"...BBBBBBBBBB...",
				"...bbbbbbbbbb...",
				"....DGGGGGGD....",
				"....DGMMMMGD....",
				".....DMLHMD.....",
				"......DLWD......",
				".......DW.......",
				".......DW.......",
				"......DLWD......",
				".....DMLHMD.....",
				"....DGMMMMGD....",
				"....DGGGGGGD....",
				"...bbbbbbbbbb...",
				"...BBBBBBBBBB...",
				"................",
			]
		"pierce":
			return [
				"................",
				".......DD.......",
				".......SS.......",
				".......sS...DD..",
				".......sS..DLWD.",
				"BbDDDDDsSDDLHWDD",
				"BbGMMMMWWMMHHWWD",
				"BbGWWWWWWWWWWWWD",
				"BbGMMMMWWMMHHWWD",
				"BbDDDDDsSDDLHWDD",
				".......sS..DLWD.",
				".......sS...DD..",
				".......SS.......",
				".......DD.......",
				"................",
				"................",
			]
		"rocket":
			return [
				"................",
				"................",
				"......DDDDD.....",
				"....DDSSSSSD....",
				"...DSMMLLMMBD...",
				"..DSMLHWWLMBb...",
				".FfDMLLWWLMBb...",
				"FfWDMLLWWLMBb...",
				"FfWDMLLWWLMBb...",
				".FfDMLLWWLMBb...",
				"..DSMLHWWLMBb...",
				"...DSMMLLMMBD...",
				"....DDSSSSSD....",
				"......DDDDD.....",
				"................",
				"................",
			]
		"companion":
			return [
				"................",
				".............DD.",
				"..........DDDLWD",
				".......DDDMLHWD.",
				"......DMLHMD....",
				"BbDDDDLLMD..DMLD",
				"BbGLLHHHMMMMHWWD",
				"BbGWHWWWWWWWWWWD",
				"BbGWHWWWWWWWWWWD",
				"BbGLLHHHMMMMHWWD",
				"BbDDDDLLMD..DMLD",
				"......DMLHMD....",
				".......DDDMLHWD.",
				"..........DDDLWD",
				".............DD.",
				"................",
			]
		"aftershock":
			return [
				"......DDDD......",
				"....DDLLLLDD....",
				"...DLMD..DMLD...",
				"..DLM.DDDD.MLD..",
				".DLM.DfHHfD.MLD.",
				"BbDDDfD..DfDDDBb",
				"BbGMDH.DD.HDMGBb",
				"BbGHfWDWWDWfHGBb",
				"BbGHfWDWWDWfHGBb",
				"BbGMDH.DD.HDMGBb",
				"BbDDDfD..DfDDDBb",
				".DLM.DfHHfD.MLD.",
				"..DLM.DDDD.MLD..",
				"...DLMD..DMLD...",
				"....DDLLLLDD....",
				"......DDDD......",
			]
		"ambush":
			return [
				"................",
				"........D.......",
				".....D..fD......",
				"..D..MD.HfD.....",
				"..MD.HMD.HfD....",
				"BbDMD.HMD.HfDDBb",
				"BbGHMD.HMD.HfDBb",
				"BbGWHMD.HMD.HfBb",
				"BbGWHMD.HMD.HfBb",
				"BbGHMD.HMD.HfDBb",
				"BbDMD.HMD.HfDDBb",
				"..MD.HMD.HfD....",
				"..D..MD.HfD.....",
				".....D..fD......",
				"........D.......",
				"................",
			]
		"scatter":
			return [
				"................",
				"...........DDD..",
				".........DDLWD..",
				"........DLHWWD..",
				".......DMLHWD...",
				"BbDDDDDMLHWD....",
				"BbGMMMMLLMD.....",
				"BbGMLHWWMD......",
				"BbGMLHWWMD......",
				"BbGMMMMLLMD.....",
				"BbDDDDDMLHWD....",
				".......DMLHWD...",
				"........DLHWWD..",
				".........DDLWD..",
				"...........DDD..",
				"................",
			]
		"blood":
			return [
				"................",
				".......DD.......",
				"......DMMD......",
				".....DMLMMD.....",
				"....DMLHLLMD....",
				"BbDDMLHWWLMDDBb.",
				"BbGMLHWWLLMMGBb.",
				"BbGMLHWLLMMMGBb.",
				"BbGMLLMMMMMMGBb.",
				"BbDDMMMMMMMMDDBb",
				"....DMMMMMMD....",
				".....DMMMMD.....",
				"......DDDD......",
				"................",
				"................",
				"................",
			]
		"convert":
			return [
				"................",
				"................",
				".....DDDDDD.....",
				"...DDMLLLLMD....",
				"..DMLHWWWWLMD...",
				"..DMLD....DWWD..",
				"BbDMD......DWD..",
				"BbG..........GBb",
				"BbG..........GBb",
				"..DWD......DMDbB",
				"..DWWD....DLMDbB",
				"...DMLWWWWLHMD..",
				"....DMLLLLMDD...",
				".....DDDDDD.....",
				"................",
				"................",
			]
		"alchemy":
			return [
				"................",
				"......BBBB......",
				"......bGGb......",
				"......DGGD......",
				".....DDGGDD.....",
				"....DGGMMGGD....",
				"...DGMLLMMGGD...",
				"..DGMLHWWLMGGD..",
				"..DGMLLWWLLMGD..",
				"..DGMMLLLLMMGD..",
				"..DGMMMMMMMMGD..",
				"...DMMMMMMMMD...",
				"....DDDDDDDD....",
				"................",
				"................",
				"................",
			]
		"routing_adv":
			return [
				".....BBBBBB.....",
				".....bbbbbb.....",
				"......DGGD......",
				"......DMLD......",
				"......DLWD......",
				"BbDDDDDWWDDDDDbB",
				"BbGMMMWWWWMMMGBb",
				"BbGMLHWWWWLHMGbB",
				"BbGMMMWWWWMMMGBb",
				"BbDDDDDDDDDDDDbB",
				"......sSSs......",
				".....BBBBBB.....",
				".....bbbbbb.....",
				"................",
				"................",
				"................",
			]
		"shock":
			return [
				"................",
				"........DDDD....",
				".......DMMMD....",
				"......DMLHMD....",
				".....DMLHWD.....",
				"BbDDDMLHWWDDDDBb",
				"BbGMMLHWWWWLMGBb",
				"BbGMMLWWWWWWLGBb",
				"BbDDDDDDMLHWWGBb",
				".......DMLHWD...",
				"......DMLHMD....",
				".....DMLHMD.....",
				"....DMMMD.......",
				"....DDDD........",
				"................",
				"................",
			]
		"homing":
			return [
				"................",
				".......DD.......",
				"....DDDWWDDD....",
				"...DMMLWWLMMD...",
				"..DMLDD..DDLM...",
				"BbDMD......DMDbB",
				"BbGM...WW...MGbB",
				"BbGMW.WWWW.WMGbB",
				"BbGMW.WWWW.WMGbB",
				"BbGM...WW...MGbB",
				"BbDMD......DMDbB",
				"..DMLDD..DDLM...",
				"...DMMLWWLMMD...",
				"....DDDWWDDD....",
				".......DD.......",
				"................",
			]
		"chaos":
			return [
				"................",
				".....DDDDDD.....",
				"...DDMLLLLMD....",
				"..DMLHWWWWLMD...",
				"..DMLD...DLMD...",
				"BbDMD..DDMLMDbB.",
				"BbGM..DLHWLMDbB.",
				"BbGM..DWWLMDDbB.",
				"BbGM...DMMD..bB.",
				"BbDMD..DDDD..bB.",
				"..DMLD.DWWDD....",
				"...DMLDDWWMD....",
				"....DDMMMMDD....",
				"......DDDD......",
				"................",
				"................",
			]
		"resonance":
			return [
				"................",
				"....DDDDDDDD....",
				"..DDMLLLLLLMDD..",
				".DMLLDDDDDDLLMD.",
				".DMLD.DDDD.DLMD.",
				"BbMD.DLHHLD.DMbB",
				"BbMD.DHWWHL.DMbB",
				"BbMD.DHWWHL.DMbB",
				"BbMD.DLHHLD.DMbB",
				".DMLD.DDDD.DLMD.",
				".DMLLDDDDDDLLMD.",
				"..DDMLLLLLLMDD..",
				"....DDDDDDDD....",
				"................",
				"................",
				"................",
			]
		"ash":
			return [
				"................",
				".......DD.......",
				"......DFFD......",
				".....DFffFD.....",
				"....DFfWWfFD....",
				"...DFfWWWWfFD...",
				"..DMFFWWWWFFMD..",
				"BbDMMLFffFLMMDbB",
				"BbGMMLHWWLHMMGbB",
				"BbGMMMLLLLMMMGbB",
				"BbDMMMMMMMMMMDbB",
				"...DMMMMMMMMD...",
				"....DDDDDDDD....",
				"................",
				"................",
				"................",
			]
		_:
			return [
				"................",
				"................",
				"................",
				"....DDDDDDDD....",
				"...DSMMMMMMSD...",
				"BbDDMMLLLLMMDDBb",
				"BbGMMLHWWLHMMGBb",
				"BbGMMLWWWWLMMGBb",
				"BbGMMLHWWLHMMGBb",
				"BbDDMMLLLLMMDDBb",
				"...DSMMMMMMSD...",
				"....DDDDDDDD....",
				"................",
				"................",
				"................",
				"................",
			]

static func _draw_grid_image(rows: Array[String], palette: Dictionary) -> Image:
	var h := rows.size()
	var w := rows[0].length() if h > 0 else 16
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	for y in range(h):
		var row := rows[y]
		for x in range(mini(w, row.length())):
			var ch := row.substr(x, 1)
			if palette.has(ch):
				img.set_pixel(x, y, palette[ch])
	return img

static func _draw_grid(rows: Array[String], palette: Dictionary) -> Texture2D:
	return ImageTexture.create_from_image(_draw_grid_image(rows, palette))

# Light (original white) glyph, for dark surfaces such as tooltips.
static func get_light_symbol(id: String) -> Texture2D:
	return get_icon(ACTION_FOR_ITEM.get(id, id))

static func is_glyph(tex: Texture2D) -> bool:
	var at := tex as AtlasTexture
	return at != null and _ink_tiles.get(at.region, false)

# Same region on a copy of the atlas where every all-white tile is recoloured.
static func _ink(id: String) -> Texture2D:
	var tile := get_icon(id) as AtlasTexture
	if tile == null:
		return get_icon(id)
	if _ink_atlas == null:
		_build_ink_atlas(tile.atlas)
	if not _ink_tiles.get(tile.region, false):
		return tile
	if _ink_cache.has(tile.region):
		return _ink_cache[tile.region]
	var ink := AtlasTexture.new()
	ink.atlas = _ink_atlas
	ink.region = tile.region
	ink.filter_clip = true
	_ink_cache[tile.region] = ink
	return ink

static func _build_ink_atlas(source: Texture2D) -> void:
	var img := source.get_image()
	img.convert(Image.FORMAT_RGBA8)
	for id in BANK.get_animation_names():
		var at := BANK.get_frame_texture(id, 0) as AtlasTexture
		if at == null:
			continue
		var r := Rect2i(at.region)
		var white_only := true
		var any := false
		for y in range(r.position.y, r.end.y):
			for x in range(r.position.x, r.end.x):
				var c := img.get_pixel(x, y)
				if c.a > 0.35:
					any = true
					if c.r < 0.97 or c.g < 0.97 or c.b < 0.97:
						white_only = false
		if not (white_only and any):
			continue
		_ink_tiles[at.region] = true
		for y in range(r.position.y, r.end.y):
			for x in range(r.position.x, r.end.x):
				var c := img.get_pixel(x, y)
				if c.a > 0.0:
					img.set_pixel(x, y, Color(GLYPH_INK, c.a))
	_ink_atlas = ImageTexture.create_from_image(img)
