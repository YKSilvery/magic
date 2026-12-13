# Frozen copy of the original dark palette, kept only for the always-on HUD.
extends RefCounted

const Icons = preload("res://scripts/ui/pixel_icons.gd")

const INK := Color("#152722")
const SURFACE := Color("#263b32")
const WELL := Color("#1b3029")
const LINE := Color("#64796a")
const CREAM := Color("#f1e8cc")
const MUTED := Color("#b3c0a7")
const MINT := Color("#bde0a2")
const GOLD := Color("#e8c282")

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

# The frame is a nine-slice: the cut corners, bevel and small brass rivets
# remain the same pixel size at every panel width.
static var _frame_box: StyleBoxTexture

static func frame(panel: PanelContainer) -> void:
	if _frame_box == null:
		var side := 25
		var img := Image.create_empty(side, side, false, Image.FORMAT_RGBA8)
		for y in side:
			for x in side:
				var a := mini(x, side - 1 - x)
				var b := mini(y, side - 1 - y)
				var depth := mini(mini(a, b), floori((a + b - 3) * 0.5))
				if depth < 0:
					continue
				var col := SURFACE
				if depth == 0:
					col = INK
				elif depth == 1:
					col = CREAM
				elif depth == 2:
					col = LINE
				if a == 4 and b == 4:
					col = GOLD
				img.set_pixel(x, y, col)
		img.resize(side * 2, side * 2, Image.INTERPOLATE_NEAREST)
		_frame_box = StyleBoxTexture.new()
		_frame_box.texture = ImageTexture.create_from_image(img)
		for edge in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
			_frame_box.set_texture_margin(edge, 20)
			_frame_box.set_content_margin(edge, 6)
	panel.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	panel.add_theme_stylebox_override("panel", _frame_box)

static func inset(panel: PanelContainer) -> void:
	apply_chamfer_panel(panel, 2, 2, WELL, LINE, 10, 8)

static func accent_button(button: Button) -> void:
	button.add_theme_stylebox_override("normal", make_chamfer_panel(2, 2, MINT, Color("#d8efd0"), 12, 6))
	button.add_theme_stylebox_override("hover", make_chamfer_panel(2, 2, Color("#d1eab7"), CREAM, 12, 6))
	button.add_theme_stylebox_override("pressed", make_chamfer_panel(2, 2, Color("#9cc88b"), LINE, 12, 6))
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		button.add_theme_color_override(state, INK)

static func symbol_button(button: Button) -> void:
	var backgrounds := {"normal": Color("#345840"), "hover": Color("#42694e"), "pressed": WELL}
	for state in backgrounds:
		var bg: Color = backgrounds[state]
		button.add_theme_stylebox_override(state, make_chamfer_panel(2, 2, bg, MINT, 12, 6))
		button.add_theme_color_override("font_color" if state == "normal" else "font_" + state + "_color", CREAM)

# Theme widgets size themselves from the icon. Trim the standard tile padding.
static func _control_symbol(id: String, size: Vector2i) -> AtlasTexture:
	var tile := Icons.get_light_symbol(id) as AtlasTexture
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
	var btn := make_chamfer_panel(2, 2, SURFACE, LINE, 9, 5)
	var hovered := make_chamfer_panel(2, 2, Color("#374e3d"), MINT, 9, 5)
	var pressed := make_chamfer_panel(2, 2, Color("#344e3e"), GOLD, 9, 5)
	var disabled := make_chamfer_panel(2, 2, WELL, Color("#465c50"), 9, 5)
	var focus := make_chamfer_panel(2, 2, Color.TRANSPARENT, MINT, 0, 0)
	var boxes := {"normal":btn, "hover":hovered, "pressed":pressed, "disabled":disabled, "focus":focus, "hover_pressed":pressed}
	for cls in ["Button", "MenuButton", "OptionButton", "CheckButton"]:
		for state in boxes:
			t.set_stylebox(state, cls, boxes[state])
		for key in ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color"]:
			t.set_color(key, cls, CREAM)
		t.set_color("font_disabled_color", cls, MUTED.darkened(0.22))
		for key in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color", "icon_focus_color", "icon_disabled_color"]:
			t.set_color(key, cls, Color.WHITE)
		t.set_constant("h_separation", cls, 8)
	t.set_color("font_color", "Label", CREAM)
	var inset_box := make_chamfer_panel(2, 2, WELL, LINE, 8, 6)
	t.set_stylebox("panel", "PanelContainer", inset_box)
	t.set_stylebox("panel", "PopupMenu", inset_box)
	t.set_stylebox("panel", "TooltipPanel", make_chamfer_panel(2, 2, WELL, LINE, 10, 6))
	t.set_font_size("font_size", "TooltipLabel", 16)
	t.set_color("font_color", "TooltipLabel", CREAM)
	t.set_stylebox("hover", "PopupMenu", hovered)
	t.set_color("font_color", "PopupMenu", CREAM)
	t.set_constant("v_separation", "PopupMenu", 6)
	var track := make_chamfer_panel(1, 2, INK, LINE, 4, 4)
	var fill := make_chamfer_panel(1, 2, MINT, MINT, 4, 4)
	t.set_stylebox("background", "ProgressBar", track)
	t.set_stylebox("fill", "ProgressBar", fill)
	t.set_stylebox("slider", "HSlider", make_chamfer_panel(1, 2, INK, LINE, 4, 4))
	t.set_stylebox("grabber_area", "HSlider", make_chamfer_panel(1, 2, MINT, MINT, 4, 4))
	t.set_stylebox("grabber_area_highlight", "HSlider", make_chamfer_panel(1, 2, MINT, MINT, 4, 4))
	var grip := _control_symbol("slider_grip", Vector2i(16, 12))
	t.set_icon("grabber", "HSlider", grip)
	t.set_icon("grabber_highlight", "HSlider", grip)
	t.set_icon("arrow", "OptionButton", _control_symbol("dropdown", Vector2i(10, 6)))
	t.set_icon("checked", "CheckButton", _control_symbol("checked", Vector2i(16, 12)))
	t.set_icon("unchecked", "CheckButton", _control_symbol("unchecked", Vector2i(16, 12)))
	for cls in ["VScrollBar", "HScrollBar"]:
		t.set_stylebox("scroll", cls, make_chamfer_panel(1, 1, INK, INK, 4, 4))
		for key in ["grabber","grabber_highlight","grabber_pressed"]:
			t.set_stylebox(key, cls, make_chamfer_panel(1, 1, LINE, MUTED, 4, 4))
	var line := StyleBoxLine.new()
	line.color = LINE
	line.thickness = 2
	t.set_stylebox("separator", "HSeparator", line)
	_pixel_theme = t
	return t

static func apply_pixel_theme_overrides(ctrl: Control) -> void:
	if ctrl == null:
		return
	ctrl.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ctrl.theme = get_pixel_theme()

static func apply_pixel_button_theme(ctrl: Control) -> void:
	apply_pixel_theme_overrides(ctrl)
