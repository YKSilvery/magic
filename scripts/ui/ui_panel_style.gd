class_name UIPanelStyle
extends RefCounted

const Icons = preload("res://scripts/ui/pixel_icons.gd")

# Role colours. The names come from the old dark theme; the values are now the lab-paper set.
const INK := Color("#3b4654")      # outlines, strongest ink
const SURFACE := Color("#ebe5d5")  # panel sheet
const WELL := Color("#dfd7c4")     # recessed areas and slots
const LINE := Color("#c8bea8")     # hairlines, empty tracks
const CREAM := Color("#3b4654")    # primary text
const MUTED := Color("#6f7a80")    # secondary text
const MINT := Color("#8fe6c4")     # accent fill (slime)
const GOLD := Color("#c27a2c")     # emphasis text, selection, warnings
# Dark tooltip card that also reads over the world.
const TIP_BG := Color("#3b4654")
const TIP_TEXT := Color("#ebe5d5")
const TIP_SOFT := Color("#b9c6c0")

# Lab-paper palette: warm paper sheets, slate trim and hazard yellow.
const PAPER_BAND := Color("#e7e0ce")
const PAPER := Color("#ebe5d5")
const PAPER_WELL := Color("#dfd7c4")
const PAPER_WELL_HOT := Color("#cfe5cf")
const PAPER_SHADOW := Color("#cdc3ad")
const PAPER_HAIR := Color("#c8bea8")
const SLATE := Color("#3b4654")
const SLATE_SOFT := Color("#73828f")
const SLATE_LIGHT := Color("#7a8593")
const SLIME := Color("#8fe6c4")
const SLIME_DEEP := Color("#4fbf98")
const HAZARD := Color("#f2c84b")
const EMBER := Color("#ee8a3a")

# VR-style translucent wireframe palette.
const GLASS_BG := Color(0.08, 0.11, 0.12, 0.20)
const GLASS_SLOT_BG := Color(0.08, 0.11, 0.12, 0.24)
const GLASS_SLOT_HOT := Color(0.14, 0.22, 0.21, 0.40)
const GLASS_EDGE := Color(0.92, 0.96, 0.93, 0.58)
const GLASS_EDGE_SOFT := Color(0.86, 0.92, 0.90, 0.30)

# Flat single-colour copy of an icon, plus the rows its opaque pixels span.
static var _silhouette_cache: Dictionary = {}

static func silhouette(texture: Texture2D, color: Color) -> Dictionary:
	if texture == null:
		return {}
	var key := "%d|%s" % [texture.get_instance_id(), color.to_html(true)]
	if _silhouette_cache.has(key):
		return _silhouette_cache[key]
	var img := texture.get_image()
	if img == null:
		return {}
	img.convert(Image.FORMAT_RGBA8)
	var top := img.get_height()
	var bottom := -1
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).a > 0.35:
				img.set_pixel(x, y, color)
				top = mini(top, y)
				bottom = maxi(bottom, y)
			else:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
	var entry := {"texture": ImageTexture.create_from_image(img), "top": top, "bottom": bottom}
	_silhouette_cache[key] = entry
	return entry

# Procedural 9-slice pixel-art stepped 4-corner chamfer (像素四倒角) StyleBoxTexture generator.
static var _tex_cache: Dictionary = {}
static var _pixel_theme: Theme = null

static func make_chamfer_texture(
	chamfer_steps: int = 4,
	pixel_size: int = 4,
	bg_color: Color = Color(0.08, 0.10, 0.14, 0.92),
	border_color: Color = Color(1.0, 1.0, 1.0, 0.96)
) -> ImageTexture:
	chamfer_steps = maxi(1, chamfer_steps)
	pixel_size = maxi(1, pixel_size)
	var key := "%d|%d|%s|%s" % [chamfer_steps, pixel_size, bg_color.to_html(true), border_color.to_html(true)]
	if _tex_cache.has(key):
		return _tex_cache[key] as ImageTexture

	var s: int = (chamfer_steps + 2) * 2 + 1
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	var clear_col := Color(0.0, 0.0, 0.0, 0.0)
	for y in range(s):
		var dy: int = mini(y, s - 1 - y)
		for x in range(s):
			var dx: int = mini(x, s - 1 - x)
			var d_corner: int = dx + dy
			if d_corner < chamfer_steps:
				img.set_pixel(x, y, clear_col)
			elif d_corner == chamfer_steps or dx == 0 or dy == 0:
				img.set_pixel(x, y, border_color)
			else:
				img.set_pixel(x, y, bg_color)

	if pixel_size > 1:
		img.resize(s * pixel_size, s * pixel_size, Image.INTERPOLATE_NEAREST)

	var tex := ImageTexture.create_from_image(img)
	_tex_cache[key] = tex
	return tex

static func make_chamfer_panel(
	chamfer_steps: int = 4,
	pixel_size: int = 4,
	bg_color: Color = Color(0.08, 0.10, 0.14, 0.92),
	border_color: Color = Color(1.0, 1.0, 1.0, 0.96),
	pad_h: float = 12.0,
	pad_v: float = 10.0
) -> StyleBoxTexture:
	chamfer_steps = maxi(1, chamfer_steps)
	pixel_size = maxi(1, pixel_size)
	var sb := StyleBoxTexture.new()
	sb.texture = make_chamfer_texture(chamfer_steps, pixel_size, bg_color, border_color)
	var margin_px: float = float((chamfer_steps + 1) * pixel_size)
	sb.texture_margin_left = margin_px
	sb.texture_margin_right = margin_px
	sb.texture_margin_top = margin_px
	sb.texture_margin_bottom = margin_px
	sb.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	sb.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	sb.content_margin_left = pad_h
	sb.content_margin_right = pad_h
	sb.content_margin_top = pad_v
	sb.content_margin_bottom = pad_v
	return sb

static func apply_chamfer_panel(
	panel: PanelContainer,
	chamfer_steps: int = 4,
	pixel_size: int = 4,
	bg_color: Color = Color(0.08, 0.10, 0.14, 0.92),
	border_color: Color = Color(1.0, 1.0, 1.0, 0.96),
	pad_h: float = 12.0,
	pad_v: float = 10.0
) -> StyleBoxTexture:
	var sb := make_chamfer_panel(chamfer_steps, pixel_size, bg_color, border_color, pad_h, pad_v)
	if panel != null:
		panel.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		panel.add_theme_stylebox_override("panel", sb)
	return sb

static func make_wireframe_panel(
	bg_color: Color = GLASS_BG,
	border_color: Color = GLASS_EDGE,
	pad_h: float = 8.0,
	pad_v: float = 8.0,
	chamfer_steps: int = 3,
	pixel_size: int = 2
) -> StyleBoxTexture:
	return make_chamfer_panel(chamfer_steps, pixel_size, bg_color, border_color, pad_h, pad_v)

# Collage sheet. A warm paper card laid on a slate backing card, with the outline broken
# into a top-left and a bottom-right bracket, a strip of masking tape, a hazard tab and
# full-height slanted bands. Everything sits on the 2 px art grid.
static var _frame_boxes: Dictionary = {}

static func frame(panel: PanelContainer, pad: int = 10) -> void:
	panel.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	panel.add_theme_stylebox_override("panel", collage_box(pad, true))

# Large sheets get bands, tape and the hazard tab; small popups keep only card and brackets.
# contained keeps every pixel inside the rect, for popups that are their own Window.
static func collage_box(pad: int = 10, full: bool = true, contained: bool = false) -> StyleBox:
	var key := "%d|%s|%s" % [pad, full, contained]
	if not _frame_boxes.has(key):
		var box := CollageBox.new()
		box.full = full
		box.contained = contained
		var extra := box.back_offset() if contained else Vector2.ZERO
		box.set_content_margin(SIDE_LEFT, pad)
		box.set_content_margin(SIDE_TOP, pad)
		box.set_content_margin(SIDE_RIGHT, pad + extra.x)
		box.set_content_margin(SIDE_BOTTOM, pad + extra.y)
		_frame_boxes[key] = box
	return _frame_boxes[key]

class CollageBox extends StyleBox:
	const K := 4            # chamfer steps, art px
	const BACK := Vector2(8, 8)
	var full := true
	var contained := false
	# Extra reach past the rect (left, top, right, bottom), e.g. to cover a window title bar.
	var grow := [0.0, 0.0, 0.0, 0.0]

	func back_offset() -> Vector2:
		return BACK if full else Vector2(4, 4)

	func _draw(ci: RID, rect: Rect2) -> void:
		rect = rect.grow_individual(grow[0], grow[1], grow[2], grow[3])
		var r := Rect2(rect.position.snapped(Vector2(2, 2)), rect.size.snapped(Vector2(2, 2)))
		var back := back_offset()
		if contained:
			r.size -= back
		if r.size.x < 24 or r.size.y < 24:
			RenderingServer.canvas_item_add_rect(ci, r, PAPER)
			return
		sheet(ci, Rect2(r.position + back, r.size), SLATE)
		sheet(ci, r, PAPER)
		if full:
			_bands(ci, r)
		_brackets(ci, r)
		if full:
			_tape(ci, r.position + Vector2(-10, -6))
			_hazard(ci, Vector2(r.position.x + 28, r.end.y - 2), 52, 8)

	# Stepped-chamfer card: K rows of 2 px at each end, then one block.
	static func sheet(ci: RID, r: Rect2, col: Color) -> void:
		for i in K:
			var s := (K - i) * 2
			RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + s, r.position.y + i * 2, r.size.x - s * 2, 2), col)
			RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + s, r.end.y - (i + 1) * 2, r.size.x - s * 2, 2), col)
		RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x, r.position.y + K * 2, r.size.x, r.size.y - K * 4), col)

	static func _row_extent(r: Rect2, y: float) -> Vector2:
		var from_top := int(y - r.position.y) / 2
		var from_bot := int(r.end.y - y) / 2 - 1
		var s := maxi(0, K - mini(from_top, from_bot)) * 2
		return Vector2(r.position.x + s, r.end.x - s)

	# Slanted parallelograms running the full height, leaning like "/" at 1:2.
	static func _bands(ci: RID, r: Rect2) -> void:
		var specs := [[0.60, 0.17], [0.84, 0.045]]
		var lean := r.size.y * 0.25
		for spec in specs:
			var bw := maxf(16.0, snappedf(r.size.x * spec[1], 2.0))
			var x_top := snappedf(r.position.x + r.size.x * spec[0] + lean * 0.5, 2.0)
			# 2 px rows clipped to the chamfered sheet; the lean steps 2 px every 4 px.
			var y := r.position.y
			while y < r.end.y:
				var shift := floorf((y - r.position.y) / 4.0) * 2.0
				var ext := _row_extent(r, y)
				var x0 := maxf(ext.x, x_top - shift)
				var x1 := minf(ext.y, x_top - shift + bw)
				if x1 > x0:
					RenderingServer.canvas_item_add_rect(ci, Rect2(x0, y, x1 - x0, 2), PAPER_BAND)
				y += 2

	# The outline survives as a top-left bracket with a loose dash. The bottom-right corner,
	# already edged by the backing card, gets a stepped corner mark set inside the paper.
	static func _brackets(ci: RID, r: Rect2) -> void:
		var arm_h := snappedf(clampf(r.size.x * 0.34, 32, 220), 2.0)
		var arm_v := snappedf(clampf(r.size.y * 0.42, 24, 200), 2.0)
		var x := r.position.x
		var y := r.position.y
		for i in range(1, K):
			RenderingServer.canvas_item_add_rect(ci, Rect2(x + (K - i) * 2, y + i * 2, 2, 2), SLATE)
		RenderingServer.canvas_item_add_rect(ci, Rect2(x + K * 2, y, arm_h, 2), SLATE)
		RenderingServer.canvas_item_add_rect(ci, Rect2(x, y + K * 2, 2, arm_v), SLATE)
		RenderingServer.canvas_item_add_rect(ci, Rect2(x + K * 2 + arm_h + 8, y, 12, 2), SLATE)
		var mark_h := snappedf(clampf(r.size.x * 0.12, 16, 72), 2.0)
		var mark_v := snappedf(clampf(r.size.y * 0.16, 12, 56), 2.0)
		var cx := r.end.x - 2 - 8
		var cy := r.end.y - 2 - 8
		var k := 3
		for i in range(1, k):
			RenderingServer.canvas_item_add_rect(ci, Rect2(cx - (k - i) * 2, cy - i * 2, 2, 2), SLATE)
		RenderingServer.canvas_item_add_rect(ci, Rect2(cx - k * 2 - mark_h + 2, cy, mark_h, 2), SLATE)
		RenderingServer.canvas_item_add_rect(ci, Rect2(cx, cy - k * 2 - mark_v + 2, 2, mark_v), SLATE)

	# Masking tape across the top-left corner, stepped at 45 degrees (opaque).
	static func _tape(ci: RID, at: Vector2) -> void:
		var tape := Color("#f2dfba", 1.0)
		var edge := Color("#d9c29b", 1.0)
		for row in 9:
			var x := at.x + 18 - row * 2
			var y := at.y + row * 2
			RenderingServer.canvas_item_add_rect(ci, Rect2(x, y, 44, 2), tape)
			RenderingServer.canvas_item_add_rect(ci, Rect2(x, y, 2, 2), edge)
			RenderingServer.canvas_item_add_rect(ci, Rect2(x + 42, y, 2, 2), edge)

	# Hazard tab hanging off the bottom edge.
	static func _hazard(ci: RID, at: Vector2, w: int, h: int) -> void:
		RenderingServer.canvas_item_add_rect(ci, Rect2(at, Vector2(w, h)), HAZARD)
		for cy in h / 2:
			for cx in w / 2:
				if (cx + cy) % 4 < 2:
					RenderingServer.canvas_item_add_rect(ci, Rect2(at.x + cx * 2, at.y + cy * 2, 2, 2), SLATE)

# Close button pinned over the frame's top-right corner, like a sticker on the card.
# Only layout and look change; the button keeps its signals, tooltip and place in the tree.
static func pin_close(button: Button, frame_ctrl: Control, offset := Vector2(-38, -16)) -> void:
	button.text = ""
	button.flat = false
	button.icon = Icons.get_light_symbol("close")
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.expand_icon = false
	button.custom_minimum_size = Vector2(44, 44)
	button.size = Vector2(44, 44)
	var tags := {
		"normal": make_chamfer_panel(2, 2, SLATE, SLATE, 6, 6),
		"hover": make_chamfer_panel(2, 2, Color("#4d5a6a"), Color("#4d5a6a"), 6, 6),
		"pressed": make_chamfer_panel(2, 2, EMBER, EMBER, 6, 6),
		"hover_pressed": make_chamfer_panel(2, 2, EMBER, EMBER, 6, 6),
		"focus": make_chamfer_panel(2, 2, Color.TRANSPARENT, HAZARD, 0, 0),
		"disabled": make_chamfer_panel(2, 2, SLATE_SOFT, SLATE_SOFT, 6, 6),
	}
	for state in tags:
		button.add_theme_stylebox_override(state, tags[state])
	for key in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color", "icon_focus_color"]:
		button.add_theme_color_override(key, Color.WHITE)
	button.top_level = true
	var follower := CloseFollower.new()
	follower.name = "PinFollower"
	follower.frame_ctrl = frame_ctrl
	follower.offset = offset
	button.add_child(follower)

class CloseFollower extends Node:
	var frame_ctrl: Control
	var offset := Vector2.ZERO

	func _process(_delta: float) -> void:
		var b := get_parent() as Control
		if b == null or not is_instance_valid(frame_ctrl) or not b.is_visible_in_tree():
			return
		var xf := frame_ctrl.get_global_transform()
		b.scale = xf.get_scale()
		b.global_position = (xf * Vector2(frame_ctrl.size.x + offset.x, offset.y)).round()

# Flat recessed area: no outline, separated from the sheet by tone only.
static func well_box(pad_h: float = 10, pad_v: float = 8, col: Color = WELL) -> StyleBoxTexture:
	return make_chamfer_panel(3, 2, col, col, pad_h, pad_v)

static func inset(panel: PanelContainer) -> void:
	panel.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	panel.add_theme_stylebox_override("panel", well_box())

# --- Unified Pixel-Art Recessed Slot & Borderless Thin Light-Bar Primitives ---

static var _recessed_slot_cache: Dictionary = {}

static func draw_pixel_chamfer_rect(
	canvas: CanvasItem,
	rect: Rect2,
	fill_col: Color,
	chamfer_steps: int = 2,
	px: int = 2
) -> void:
	var p := float(maxi(1, px))
	var r := Rect2(rect.position.snapped(Vector2(p, p)), rect.size.snapped(Vector2(p, p)))
	if r.size.x < p or r.size.y < p:
		return
	var k := mini(maxi(0, chamfer_steps), int(minf(r.size.x, r.size.y) / (p * 2.0)))
	if k <= 0:
		canvas.draw_rect(r, fill_col)
		return
	for i in range(k):
		var inset_px := float(k - i) * p
		var w := r.size.x - inset_px * 2.0
		if w > 0.0:
			canvas.draw_rect(Rect2(r.position.x + inset_px, r.position.y + float(i) * p, w, p), fill_col)
			canvas.draw_rect(Rect2(r.position.x + inset_px, r.end.y - float(i + 1) * p, w, p), fill_col)
	var mid_h := r.size.y - float(k * 2) * p
	if mid_h > 0.0:
		canvas.draw_rect(Rect2(r.position.x, r.position.y + float(k) * p, r.size.x, mid_h), fill_col)

# Shallow-chamfered recessed groove slot: pure tone depth, zero dark outline.
static func draw_recessed_slot(
	canvas: CanvasItem,
	rect: Rect2,
	fill_col: Color = PAPER_WELL,
	chamfer_steps: int = 2,
	px: int = 2,
	hovered: bool = false,
	accent_col: Color = Color(0.0, 0.0, 0.0, 0.0)
) -> void:
	var p := float(maxi(1, px))
	var r := Rect2(rect.position.snapped(Vector2(p, p)), rect.size.snapped(Vector2(p, p)))
	if r.size.x < p * 4.0 or r.size.y < p * 4.0:
		canvas.draw_rect(r, fill_col)
		return
	var base := PAPER_WELL_HOT if hovered else fill_col
	var k := mini(maxi(1, chamfer_steps), int(minf(r.size.x, r.size.y) / (p * 3.0)))
	var shade_top := base.darkened(0.095)
	var shade_left := base.darkened(0.065)
	var rim_bot := base.lightened(0.055)
	var rim_right := base.lightened(0.035)
	draw_pixel_chamfer_rect(canvas, r, base, k, int(p))
	var ch := float(k) * p
	# Inner top & left recess shadow (no outer dark border)
	canvas.draw_rect(Rect2(r.position.x + ch, r.position.y, r.size.x - ch * 2.0, p), shade_top)
	canvas.draw_rect(Rect2(r.position.x, r.position.y + ch, p, r.size.y - ch * 2.0), shade_left)
	for i in range(1, k):
		var ox := float(k - i) * p
		var oy := float(i) * p
		canvas.draw_rect(Rect2(r.position.x + ox, r.position.y + oy, p, p), shade_top)
	# Subtle bottom & right paper catch-light
	canvas.draw_rect(Rect2(r.position.x + ch, r.end.y - p, r.size.x - ch * 2.0, p), rim_bot)
	canvas.draw_rect(Rect2(r.end.x - p, r.position.y + ch, p, r.size.y - ch * 2.0), rim_right)
	# Optional soft accent glow (e.g. valid drop / selected / locked) — never a heavy black frame
	if accent_col.a > 0.01:
		var glow := Color(accent_col.r, accent_col.g, accent_col.b, accent_col.a * 0.24)
		draw_pixel_chamfer_rect(canvas, r.grow(-p), glow, maxi(1, k - 1), int(p))
		var strip := Color(accent_col.r, accent_col.g, accent_col.b, clampf(accent_col.a, 0.0, 0.92))
		canvas.draw_rect(Rect2(r.position.x + ch, r.position.y, r.size.x - ch * 2.0, p), strip)
		canvas.draw_rect(Rect2(r.position.x + ch, r.end.y - p, r.size.x - ch * 2.0, p), strip)
		canvas.draw_rect(Rect2(r.position.x, r.position.y + ch, p, r.size.y - ch * 2.0), strip)
		canvas.draw_rect(Rect2(r.end.x - p, r.position.y + ch, p, r.size.y - ch * 2.0), strip)

# Unified borderless thin light-bar (vertical liquid gauge or horizontal progress/durability bar).
static func draw_thin_bar(
	canvas: CanvasItem,
	rect: Rect2,
	ratio: float,
	fill_col: Color,
	track_col: Color = Color(PAPER_SHADOW, 0.78),
	vertical: bool = false,
	px: int = 2
) -> void:
	var p := float(maxi(1, px))
	var r := Rect2(rect.position.snapped(Vector2(p, p)), rect.size.snapped(Vector2(p, p)))
	if r.size.x < p or r.size.y < p:
		return
	var k := 1 if minf(r.size.x, r.size.y) >= p * 3.0 else 0
	draw_pixel_chamfer_rect(canvas, r, track_col, k, int(p))
	var clamped := clampf(ratio, 0.0, 1.0)
	if clamped <= 0.001:
		return
	var hi_col := fill_col.lightened(0.32)
	if vertical:
		var fh := maxf(p, snappedf(r.size.y * clamped, p))
		fh = minf(fh, r.size.y)
		var fill_r := Rect2(r.position.x, r.end.y - fh, r.size.x, fh)
		draw_pixel_chamfer_rect(canvas, fill_r, fill_col, 1 if (k > 0 and fh >= p * 3.0) else 0, int(p))
		# Crisp glowing top meniscus cap
		var cap_inset := p if (k > 0 and fh >= p * 3.0 and r.size.x >= p * 3.0) else 0.0
		canvas.draw_rect(Rect2(fill_r.position.x + cap_inset, fill_r.position.y, maxf(p, fill_r.size.x - cap_inset * 2.0), p), hi_col)
	else:
		var fw := maxf(p, snappedf(r.size.x * clamped, p))
		fw = minf(fw, r.size.x)
		var fill_r := Rect2(r.position.x, r.position.y, fw, r.size.y)
		draw_pixel_chamfer_rect(canvas, fill_r, fill_col, 1 if (k > 0 and fw >= p * 3.0) else 0, int(p))
		# Crisp glowing leading-edge highlight
		var cap_inset := p if (k > 0 and fw >= p * 3.0 and r.size.y >= p * 3.0) else 0.0
		canvas.draw_rect(Rect2(fill_r.end.x - p, fill_r.position.y + cap_inset, p, maxf(p, fill_r.size.y - cap_inset * 2.0)), hi_col)

static func style_thin_progress_bar(
	bar: ProgressBar,
	fill_col: Color = MINT,
	track_col: Color = PAPER_SHADOW,
	height_px: int = 8
) -> void:
	if bar == null:
		return
	bar.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	bar.custom_minimum_size.y = float(maxi(4, height_px))
	bar.add_theme_stylebox_override("background", make_chamfer_panel(1, 2, track_col, track_col, 0, 0))
	bar.add_theme_stylebox_override("fill", make_chamfer_panel(1, 2, fill_col, fill_col, 0, 0))

const PROPERTY_BAR_COLORS := {
	"heal_fraction": Color("#52c293"),
	"heal": Color("#52c293"),
	"recovery": Color("#52c293"),
	"damage_strength": Color("#d95f52"),
	"burning": Color("#ee8a3a"),
	"frost": Color("#56b4dc"),
	"wet": Color("#4d8fd6"),
	"agility": Color("#d9b438"),
	"adhesion": Color("#9972c7"),
	"flammable": Color("#d49234"),
	"extension": Color("#4eb2a4"),
	"contraction": Color("#7583a6"),
	"homing": Color("#e06ca8"),
	"gust": Color("#7fd4c8"),
	"gravity": Color("#5d439c"),
	"brittle": Color("#b8b256"),
	"blind": Color("#7c4fb8"),
	"armor": Color("#6894ab"),
	"shock": Color("#e8c84a"),
	"purify": MINT,
}

static func property_bar_color(prop_id: String) -> Color:
	return PROPERTY_BAR_COLORS.get(prop_id, MINT)

class PropertyMeterBar extends Control:
	var ratio: float = 0.0
	var fill_color: Color = Color("#8fe6c4")

	func _init(p_ratio: float = 0.0, p_color: Color = Color("#8fe6c4"), p_height: float = 12.0) -> void:
		ratio = p_ratio
		fill_color = p_color
		custom_minimum_size = Vector2(36.0, p_height)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

	func _draw() -> void:
		var p := 2.0
		var w := floorf(size.x / p) * p
		var h := floorf(size.y / p) * p
		if w < p * 3.0 or h < p * 2.0:
			return
		var y0 := floorf(((size.y - h) * 0.5) / p) * p
		var track := Rect2(0.0, y0, w, h)
		# Recessed background trough matching the lab-paper palette
		var track_bg := Color("#cfc6b2")
		var track_shade := Color("#bfb59f")
		var tick_col := Color("#c0b6a0")
		var k := 1 if h >= p * 3.0 else 0
		UIPanelStyle.draw_pixel_chamfer_rect(self, track, track_bg, k, int(p))
		draw_rect(Rect2(track.position.x + p * float(k), track.position.y, maxf(p, track.size.x - p * float(k) * 2.0), p), track_shade)
		# Subtle 25% / 50% / 75% reference ticks inside the empty trough
		for frac in [0.25, 0.5, 0.75]:
			var tx := snappedf(track.position.x + track.size.x * frac, p)
			if tx > track.position.x + p and tx < track.end.x - p:
				draw_rect(Rect2(tx, track.position.y + p, p, maxf(p, track.size.y - p * 2.0)), tick_col)
		var clamped := clampf(ratio, 0.0, 1.0)
		if clamped > 0.001:
			var fw := clampf(maxf(p * 2.0, snappedf(track.size.x * clamped, p)), p, track.size.x)
			var fill_r := Rect2(track.position.x, track.position.y, fw, track.size.y)
			UIPanelStyle.draw_pixel_chamfer_rect(self, fill_r, fill_color, 1 if (k > 0 and fw >= p * 3.0) else 0, int(p))
			# Top specular rim + leading edge highlight
			var hi_col := fill_color.lightened(0.24)
			var rim_inset := p if (k > 0 and fw >= p * 3.0) else 0.0
			draw_rect(Rect2(fill_r.position.x + rim_inset, fill_r.position.y, maxf(p, fill_r.size.x - rim_inset * 2.0), p), hi_col)
			# Overcharge pip (> 100% distilled/concentrated)
			if ratio > 1.001 and fill_r.size.x >= p * 3.0:
				draw_rect(Rect2(fill_r.end.x - p * 2.0, fill_r.position.y + p, p, maxf(p, fill_r.size.y - p * 2.0)), HAZARD)

static func populate_property_bars(rows_box: VBoxContainer, title_lbl: Label, data: Dictionary, compact: bool = false) -> bool:
	if rows_box == null:
		return false
	for child in rows_box.get_children():
		rows_box.remove_child(child)
		child.queue_free()
	if data.is_empty():
		return false
	var entries: Array = data.get("entries", [])
	if entries.is_empty():
		return false
	if title_lbl != null:
		title_lbl.text = String(data.get("title", "液体性质"))
		title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		title_lbl.clip_text = false
	var font_sz := 13 if compact else 14
	var bar_h := 10.0 if compact else 12.0
	var name_w := 34.0 if compact else 38.0
	var val_w := 44.0 if compact else 48.0
	for raw in entries:
		if not (raw is Dictionary):
			continue
		var entry: Dictionary = raw
		var prop_id := String(entry.get("id", ""))
		var label_txt := String(entry.get("label", ""))
		var ratio := float(entry.get("ratio", 0.0))
		var val_txt := String(entry.get("value_text", ""))
		var row := HBoxContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_theme_constant_override("separation", 6 if compact else 8)
		rows_box.add_child(row)

		var name_lbl := Label.new()
		name_lbl.text = label_txt
		name_lbl.custom_minimum_size.x = name_w
		name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		name_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		name_lbl.clip_text = false
		name_lbl.add_theme_font_size_override("font_size", font_sz)
		name_lbl.add_theme_color_override("font_color", INK)
		name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(name_lbl)

		var meter := PropertyMeterBar.new(ratio, property_bar_color(prop_id), bar_h)
		row.add_child(meter)

		var val_lbl := Label.new()
		val_lbl.text = val_txt
		val_lbl.custom_minimum_size.x = val_w
		val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		val_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		val_lbl.clip_text = false
		val_lbl.add_theme_font_size_override("font_size", font_sz)
		val_lbl.add_theme_color_override("font_color", GOLD if ratio > 1.001 else INK)
		val_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(val_lbl)
	return true

static func recessed_slot_box(
	fill_col: Color = PAPER_WELL,
	pad_h: float = 6.0,
	pad_v: float = 6.0,
	chamfer_steps: int = 2,
	px: int = 2,
	accent_col: Color = Color(0.0, 0.0, 0.0, 0.0)
) -> StyleBox:
	var key := "%s|%.1f|%.1f|%d|%d|%s" % [fill_col.to_html(true), pad_h, pad_v, chamfer_steps, px, accent_col.to_html(true)]
	if not _recessed_slot_cache.has(key):
		var box := RecessedSlotBox.new()
		box.fill_col = fill_col
		box.chamfer_steps = chamfer_steps
		box.px = px
		box.accent_col = accent_col
		box.set_content_margin(SIDE_LEFT, pad_h)
		box.set_content_margin(SIDE_RIGHT, pad_h)
		box.set_content_margin(SIDE_TOP, pad_v)
		box.set_content_margin(SIDE_BOTTOM, pad_v)
		_recessed_slot_cache[key] = box
	return _recessed_slot_cache[key]

class RecessedSlotBox extends StyleBox:
	var fill_col: Color = PAPER_WELL
	var chamfer_steps: int = 2
	var px: int = 2
	var accent_col: Color = Color(0.0, 0.0, 0.0, 0.0)

	func _draw(ci: RID, rect: Rect2) -> void:
		var p := float(maxi(1, px))
		var r := Rect2(rect.position.snapped(Vector2(p, p)), rect.size.snapped(Vector2(p, p)))
		if r.size.x < p * 4.0 or r.size.y < p * 4.0:
			RenderingServer.canvas_item_add_rect(ci, r, fill_col)
			return
		var k := mini(maxi(1, chamfer_steps), int(minf(r.size.x, r.size.y) / (p * 3.0)))
		var ch := float(k) * p
		for i in range(k):
			var inset_px := float(k - i) * p
			var w := r.size.x - inset_px * 2.0
			if w > 0.0:
				RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + inset_px, r.position.y + float(i) * p, w, p), fill_col)
				RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + inset_px, r.end.y - float(i + 1) * p, w, p), fill_col)
		var mid_h := r.size.y - float(k * 2) * p
		if mid_h > 0.0:
			RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x, r.position.y + ch, r.size.x, mid_h), fill_col)
		var shade_top := fill_col.darkened(0.095)
		var shade_left := fill_col.darkened(0.065)
		var rim_bot := fill_col.lightened(0.055)
		var rim_right := fill_col.lightened(0.035)
		RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + ch, r.position.y, r.size.x - ch * 2.0, p), shade_top)
		RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x, r.position.y + ch, p, r.size.y - ch * 2.0), shade_left)
		for i in range(1, k):
			RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + float(k - i) * p, r.position.y + float(i) * p, p, p), shade_top)
		RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + ch, r.end.y - p, r.size.x - ch * 2.0, p), rim_bot)
		RenderingServer.canvas_item_add_rect(ci, Rect2(r.end.x - p, r.position.y + ch, p, r.size.y - ch * 2.0), rim_right)
		if accent_col.a > 0.01:
			var strip := Color(accent_col.r, accent_col.g, accent_col.b, clampf(accent_col.a, 0.0, 0.92))
			RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + ch, r.position.y, r.size.x - ch * 2.0, p), strip)
			RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + ch, r.end.y - p, r.size.x - ch * 2.0, p), strip)
			RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x, r.position.y + ch, p, r.size.y - ch * 2.0), strip)
			RenderingServer.canvas_item_add_rect(ci, Rect2(r.end.x - p, r.position.y + ch, p, r.size.y - ch * 2.0), strip)

# Compact borderless "?" button whose hover tooltip replaces permanent walls of instructional text.
static func make_help_button(tip_text: String) -> Button:
	var btn := Button.new()
	btn.text = "?"
	btn.tooltip_text = tip_text
	btn.custom_minimum_size = Vector2(28, 28)
	btn.focus_mode = Control.FOCUS_NONE
	btn.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	btn.add_theme_font_size_override("font_size", 15)
	btn.add_theme_stylebox_override("normal", recessed_slot_box(PAPER_WELL, 4, 2, 2, 2))
	btn.add_theme_stylebox_override("hover", recessed_slot_box(PAPER_WELL_HOT, 4, 2, 2, 2))
	btn.add_theme_stylebox_override("pressed", recessed_slot_box(MINT, 4, 2, 2, 2))
	for k in ["font_color", "font_hover_color", "font_pressed_color"]:
		btn.add_theme_color_override(k, SLATE_SOFT)
	return btn

static var _pixel_button_cache: Dictionary = {}
static var _side_tab_cache: Dictionary = {}

# Flat pixel-art tactile button: raised bevel / pressed recess / flat disabled — zero outer border.
static func pixel_button_box(
	fill_col: Color,
	mode: String = "raised",
	pad_h: float = 9.0,
	pad_v: float = 5.0
) -> StyleBox:
	var key := "%s|%s|%.1f|%.1f" % [fill_col.to_html(true), mode, pad_h, pad_v]
	if not _pixel_button_cache.has(key):
		var box := PixelButtonBox.new()
		box.fill_col = fill_col
		box.mode = mode
		box.set_content_margin(SIDE_LEFT, pad_h)
		box.set_content_margin(SIDE_RIGHT, pad_h)
		box.set_content_margin(SIDE_TOP, pad_v + (2.0 if mode == "pressed" else 0.0))
		box.set_content_margin(SIDE_BOTTOM, pad_v + (2.0 if mode == "raised" else 0.0))
		_pixel_button_cache[key] = box
	return _pixel_button_cache[key]

class PixelButtonBox extends StyleBox:
	var fill_col: Color = WELL
	var mode: String = "raised" # "raised" | "pressed" | "disabled"

	static func _fill_chamfer(ci: RID, r: Rect2, col: Color, k: int, p: float) -> void:
		if r.size.x < p or r.size.y < p:
			return
		var kk := mini(maxi(0, k), int(minf(r.size.x, r.size.y) / (p * 2.0)))
		if kk <= 0:
			RenderingServer.canvas_item_add_rect(ci, r, col)
			return
		for i in range(kk):
			var inset_px := float(kk - i) * p
			var w := r.size.x - inset_px * 2.0
			if w > 0.0:
				RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + inset_px, r.position.y + float(i) * p, w, p), col)
				RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + inset_px, r.end.y - float(i + 1) * p, w, p), col)
		var mid_h := r.size.y - float(kk * 2) * p
		if mid_h > 0.0:
			RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x, r.position.y + float(kk) * p, r.size.x, mid_h), col)

	func _draw(ci: RID, rect: Rect2) -> void:
		var p := 2.0
		var r := Rect2(rect.position.snapped(Vector2(p, p)), rect.size.snapped(Vector2(p, p)))
		if r.size.x < p * 4.0 or r.size.y < p * 4.0:
			RenderingServer.canvas_item_add_rect(ci, r, fill_col)
			return
		var k := 2
		var ch := float(k) * p
		if mode == "raised":
			# Bottom 2px depth ledge (darker tone, no outline)
			var ledge := fill_col.darkened(0.15)
			var top_hi := fill_col.lightened(0.085)
			var left_hi := fill_col.lightened(0.04)
			var face := Rect2(r.position.x, r.position.y, r.size.x, r.size.y - p * 2.0)
			_fill_chamfer(ci, r, ledge, k, p)
			_fill_chamfer(ci, face, fill_col, k, p)
			# Crisp top & left light catch
			RenderingServer.canvas_item_add_rect(ci, Rect2(face.position.x + ch, face.position.y, face.size.x - ch * 2.0, p), top_hi)
			RenderingServer.canvas_item_add_rect(ci, Rect2(face.position.x, face.position.y + ch, p, face.size.y - ch * 2.0), left_hi)
		elif mode == "pressed":
			# Depressed 2px downward into the paper with inner top shadow
			var body := Rect2(r.position.x, r.position.y + p, r.size.x, r.size.y - p)
			_fill_chamfer(ci, body, fill_col, k, p)
			var inner_shade := fill_col.darkened(0.14)
			var bot_rim := fill_col.lightened(0.06)
			RenderingServer.canvas_item_add_rect(ci, Rect2(body.position.x + ch, body.position.y, body.size.x - ch * 2.0, p), inner_shade)
			RenderingServer.canvas_item_add_rect(ci, Rect2(body.position.x, body.position.y + ch, p, body.size.y - ch * 2.0), inner_shade)
			RenderingServer.canvas_item_add_rect(ci, Rect2(body.position.x + ch, body.end.y - p, body.size.x - ch * 2.0, p), bot_rim)
		else:
			# Disabled: flat subtle recessed pixel groove, zero outer outline
			_fill_chamfer(ci, r, fill_col, k, p)
			var shade := fill_col.darkened(0.06)
			var rim := fill_col.lightened(0.045)
			RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + ch, r.position.y, r.size.x - ch * 2.0, p), shade)
			RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + ch, r.end.y - p, r.size.x - ch * 2.0, p), rim)

# Borderless side bookmark tab (left shallow-chamfered, right flat to merge seamlessly under the panel).
static func side_tab_box(
	fill_col: Color,
	active: bool = false,
	pad_h: float = 10.0,
	pad_v: float = 6.0
) -> StyleBox:
	var key := "%s|%s|%.1f|%.1f" % [fill_col.to_html(true), str(active), pad_h, pad_v]
	if not _side_tab_cache.has(key):
		var box := SideTabBox.new()
		box.fill_col = fill_col
		box.active = active
		box.set_content_margin(SIDE_LEFT, pad_h)
		box.set_content_margin(SIDE_RIGHT, pad_h + 4.0)
		box.set_content_margin(SIDE_TOP, pad_v)
		box.set_content_margin(SIDE_BOTTOM, pad_v)
		_side_tab_cache[key] = box
	return _side_tab_cache[key]

class SideTabBox extends StyleBox:
	var fill_col: Color = PAPER
	var active: bool = false

	func _draw(ci: RID, rect: Rect2) -> void:
		var p := 2.0
		var r := Rect2(rect.position.snapped(Vector2(p, p)), rect.size.snapped(Vector2(p, p)))
		if r.size.x < p * 4.0 or r.size.y < p * 4.0:
			RenderingServer.canvas_item_add_rect(ci, r, fill_col)
			return
		var k := 2
		var ch := float(k) * p
		# Subtle bottom drop-lip on active tab, deeper backing shadow on inactive tab
		for i in range(k):
			var inset_l := float(k - i) * p
			var w := r.size.x - inset_l
			if w > 0.0:
				RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + inset_l, r.position.y + float(i) * p, w, p), fill_col)
				RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + inset_l, r.end.y - float(i + 1) * p, w, p), fill_col)
		var mid_h := r.size.y - float(k * 2) * p
		if mid_h > 0.0:
			RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x, r.position.y + ch, r.size.x, mid_h), fill_col)
		if active:
			# Crisp top paper highlight + subtle bottom paper thickness edge
			var hi := fill_col.lightened(0.04)
			var bot := PAPER_SHADOW
			RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + ch, r.position.y, r.size.x - ch, p), hi)
			RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + ch, r.end.y - p, r.size.x - ch, p), bot)
		else:
			# Tucked behind the main sheet: subtle cast shadow along the right edge where it meets the panel
			var tuck_shade := fill_col.darkened(0.11)
			RenderingServer.canvas_item_add_rect(ci, Rect2(r.end.x - p * 3.0, r.position.y, p * 3.0, r.size.y), tuck_shade)
			RenderingServer.canvas_item_add_rect(ci, Rect2(r.position.x + ch, r.end.y - p, r.size.x - ch, p), fill_col.darkened(0.08))

# High-contrast borderless pixel-art corner badge for newly unlocked recipes (replaces outer glow frame).
static func make_unread_badge() -> Control:
	var badge := UnreadPixelBadge.new()
	badge.name = "UnreadPixelBadge"
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	badge.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return badge

class UnreadPixelBadge extends Control:
	func _draw() -> void:
		var p := 2.0
		var rx := snappedf(size.x - p * 2.0, p)
		var ty := p * 2.0
		# Stepped 5x5 pixel corner dog-ear in high-contrast vermilion + warm bright pixel core
		var col_base := EMBER
		var col_hi := Color("#ffd27a")
		# Row 0 (top): 5 units wide
		draw_rect(Rect2(rx - p * 5.0, ty, p * 5.0, p), col_base)
		# Row 1: 4 units wide + highlight pixel
		draw_rect(Rect2(rx - p * 4.0, ty + p, p * 4.0, p), col_base)
		draw_rect(Rect2(rx - p * 2.0, ty + p, p, p), col_hi)
		# Row 2: 3 units wide
		draw_rect(Rect2(rx - p * 3.0, ty + p * 2.0, p * 3.0, p), col_base)
		# Row 3: 2 units wide
		draw_rect(Rect2(rx - p * 2.0, ty + p * 3.0, p * 2.0, p), col_base)
		# Row 4: 1 unit tip
		draw_rect(Rect2(rx - p, ty + p * 4.0, p, p), col_base)

static func accent_button(button: Button) -> void:
	button.add_theme_stylebox_override("normal", pixel_button_box(MINT, "raised", 12, 6))
	button.add_theme_stylebox_override("hover", pixel_button_box(Color("#a9eed3"), "raised", 12, 6))
	button.add_theme_stylebox_override("pressed", pixel_button_box(Color("#6fd6b0"), "pressed", 12, 6))
	button.add_theme_stylebox_override("disabled", pixel_button_box(PAPER_WELL, "disabled", 12, 6))
	button.add_theme_stylebox_override("focus", make_chamfer_panel(2, 2, Color.TRANSPARENT, Color.TRANSPARENT, 0, 0))
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		button.add_theme_color_override(state, INK)

static func symbol_button(button: Button) -> void:
	accent_button(button)

# White interface glyphs get a slate copy so they read on paper.
static func _control_symbol(id: String, size: Vector2i) -> AtlasTexture:
	var tile := Icons.get_symbol(id) as AtlasTexture
	var icon := AtlasTexture.new()
	icon.atlas = tile.atlas
	icon.region = Rect2((tile.region.get_center() - Vector2(size) * 0.5).floor(), Vector2(size))
	icon.filter_clip = true
	return icon

static func get_pixel_theme() -> Theme:
	if _pixel_theme != null:
		return _pixel_theme
	var t := preload("res://assets/themes/pixel_ui_theme.tres").duplicate() as Theme
	t.default_font_size = 18
	var btn := pixel_button_box(WELL, "raised", 9, 5)
	var hovered := pixel_button_box(PAPER_WELL_HOT, "raised", 9, 5)
	var pressed := pixel_button_box(MINT, "pressed", 9, 5)
	var disabled := pixel_button_box(PAPER_WELL, "disabled", 9, 5)
	var focus := make_chamfer_panel(2, 2, Color.TRANSPARENT, Color.TRANSPARENT, 0, 0)
	var boxes := {"normal":btn, "hover":hovered, "pressed":pressed, "disabled":disabled, "focus":focus, "hover_pressed":pressed}
	for cls in ["Button", "MenuButton", "OptionButton", "CheckButton", "CheckBox"]:
		for state in boxes:
			t.set_stylebox(state, cls, boxes[state])
		for key in ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color", "font_hover_pressed_color"]:
			t.set_color(key, cls, INK)
		t.set_color("font_disabled_color", cls, Color("#aaa392"))
		for key in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color", "icon_focus_color"]:
			t.set_color(key, cls, Color.WHITE)
		t.set_color("icon_disabled_color", cls, Color(1, 1, 1, 0.4))
		t.set_constant("h_separation", cls, 8)
	t.set_color("font_color", "Label", CREAM)
	t.set_color("font_outline_color", "Label", Color(0, 0, 0, 0))
	t.set_stylebox("panel", "PanelContainer", well_box(8, 6))
	t.set_stylebox("panel", "Panel", well_box(8, 6))
	# Popups and menus are small paper sheets.
	var sheet := collage_box(8, false, true)
	t.set_stylebox("panel", "PopupMenu", sheet)
	t.set_stylebox("panel", "PopupPanel", sheet)
	t.set_stylebox("hover", "PopupMenu", hovered)
	for key in ["font_color", "font_hover_color", "font_accelerator_color"]:
		t.set_color(key, "PopupMenu", INK)
	t.set_color("font_disabled_color", "PopupMenu", Color("#aaa392"))
	t.set_constant("v_separation", "PopupMenu", 6)
	t.set_stylebox("separator", "PopupMenu", _hairline(false))
	# Tooltips are dark cards so they read over paper and over the world.
	t.set_stylebox("panel", "TooltipPanel", make_chamfer_panel(2, 2, TIP_BG, TIP_BG, 10, 6))
	t.set_font_size("font_size", "TooltipLabel", 16)
	t.set_color("font_color", "TooltipLabel", TIP_TEXT)
	t.set_color("font_shadow_color", "TooltipLabel", Color(0, 0, 0, 0))
	# Dialog windows.
	t.set_stylebox("panel", "AcceptDialog", make_chamfer_panel(2, 2, SURFACE, SURFACE, 16, 14))
	t.set_stylebox("embedded_border", "Window", make_chamfer_panel(3, 2, SURFACE, INK, 6, 6))
	t.set_stylebox("embedded_unfocused_border", "Window", make_chamfer_panel(3, 2, SURFACE, LINE, 6, 6))
	t.set_color("title_color", "Window", INK)
	t.set_color("title_outline_modulate", "Window", Color(0, 0, 0, 0))
	# Text input.
	for cls in ["LineEdit", "TextEdit", "SpinBox"]:
		t.set_stylebox("normal", cls, well_box(8, 5))
		t.set_stylebox("focus", cls, make_chamfer_panel(2, 2, Color.TRANSPARENT, INK, 0, 0))
		t.set_stylebox("read_only", cls, well_box(8, 5, SURFACE))
		t.set_color("font_color", cls, INK)
		t.set_color("font_placeholder_color", cls, MUTED)
		t.set_color("caret_color", cls, INK)
		t.set_color("selection_color", cls, Color(MINT, 0.6))
		t.set_color("font_selected_color", cls, INK)
	t.set_color("default_color", "RichTextLabel", INK)
	# Bars, sliders, scrollbars: borderless thin light-bar fills on a recessed track.
	var track := make_chamfer_panel(1, 2, PAPER_SHADOW, PAPER_SHADOW, 0, 0)
	var fill := make_chamfer_panel(1, 2, MINT, MINT, 0, 0)
	t.set_stylebox("background", "ProgressBar", track)
	t.set_stylebox("fill", "ProgressBar", fill)
	t.set_color("font_color", "ProgressBar", INK)
	t.set_color("font_outline_color", "ProgressBar", Color(0, 0, 0, 0))
	t.set_stylebox("slider", "HSlider", track)
	t.set_stylebox("grabber_area", "HSlider", fill)
	t.set_stylebox("grabber_area_highlight", "HSlider", fill)
	var grip := _control_symbol("slider_grip", Vector2i(16, 12))
	t.set_icon("grabber", "HSlider", grip)
	t.set_icon("grabber_highlight", "HSlider", grip)
	t.set_icon("arrow", "OptionButton", _control_symbol("dropdown", Vector2i(10, 6)))
	for cls in ["CheckButton", "CheckBox"]:
		t.set_icon("checked", cls, _control_symbol("checked", Vector2i(16, 12)))
		t.set_icon("unchecked", cls, _control_symbol("unchecked", Vector2i(16, 12)))
	for cls in ["VScrollBar", "HScrollBar"]:
		t.set_stylebox("scroll", cls, make_chamfer_panel(1, 1, WELL, WELL, 3, 3))
		t.set_stylebox("grabber", cls, make_chamfer_panel(1, 1, LINE, LINE, 3, 3))
		for key in ["grabber_highlight", "grabber_pressed"]:
			t.set_stylebox(key, cls, make_chamfer_panel(1, 1, MUTED, MUTED, 3, 3))
	t.set_stylebox("separator", "HSeparator", _hairline(false))
	t.set_stylebox("separator", "VSeparator", _hairline(true))
	_pixel_theme = t
	return t

static func _hairline(vertical: bool) -> StyleBoxLine:
	var line := StyleBoxLine.new()
	line.color = LINE
	line.thickness = 2
	line.vertical = vertical
	return line

static func apply_pixel_theme_overrides(ctrl: Control) -> void:
	if ctrl == null:
		return
	ctrl.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ctrl.theme = get_pixel_theme()

static func apply_pixel_button_theme(ctrl: Control) -> void:
	apply_pixel_theme_overrides(ctrl)

# Full-height slanted silhouettes laid behind an open panel, over the dimmed world.
static func add_backdrop_bands(host: Control, below: Control) -> Control:
	var bands := BackdropBands.new()
	bands.name = "BackdropBands"
	host.add_child(bands)
	host.move_child(bands, below.get_index())
	return bands

class BackdropBands extends Control:
	# [left edge at the top as a share of width, width share, colour]
	const SPECS := [
		[0.04, 0.11, Color(0.10, 0.14, 0.17, 0.08)],
		[0.17, 0.025, Color(0.10, 0.14, 0.17, 0.08)],
		[0.72, 0.16, Color(0.10, 0.14, 0.17, 0.07)],
		[0.91, 0.035, Color(0.95, 0.78, 0.29, 0.10)],
	]

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_RESIZED:
			queue_redraw()

	func _draw() -> void:
		var w := size.x
		var lean := size.y * 0.5
		for spec in SPECS:
			var bw := snappedf(maxf(12.0, w * spec[1]), 2.0)
			var x_top := snappedf(w * spec[0] + lean * 0.5, 2.0)
			var y := 0.0
			while y < size.y:
				var x0 := x_top - snappedf(y * 0.5, 2.0)
				draw_rect(Rect2(x0, y, bw, 4), spec[2])
				y += 4.0
