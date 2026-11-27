class_name UIPanelStyle
extends RefCounted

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

static func get_pixel_theme() -> Theme:
	if _pixel_theme != null:
		return _pixel_theme
	var base := load("res://assets/themes/pixel_ui_theme.tres") as Theme
	var t: Theme = base.duplicate() as Theme if base != null else Theme.new()

	var panel_sb := make_chamfer_panel(4, 4, Color(0.08, 0.10, 0.14, 0.92), Color(1.0, 1.0, 1.0, 0.96), 14.0, 10.0)
	t.set_stylebox("panel", "PanelContainer", panel_sb)

	var btn_normal := make_chamfer_panel(3, 3, Color(0.12, 0.15, 0.22, 0.96), Color(0.92, 0.95, 1.0, 0.90), 12.0, 8.0)
	var btn_hover := make_chamfer_panel(3, 3, Color(0.20, 0.26, 0.36, 0.98), Color(1.0, 1.0, 1.0, 1.0), 12.0, 8.0)
	var btn_pressed := make_chamfer_panel(3, 3, Color(0.08, 0.11, 0.16, 1.0), Color(1.0, 1.0, 1.0, 1.0), 12.0, 8.0)
	var btn_disabled := make_chamfer_panel(3, 3, Color(0.09, 0.10, 0.13, 0.72), Color(0.55, 0.58, 0.65, 0.55), 12.0, 8.0)

	for cls_name: String in ["Button", "OptionButton", "CheckButton"]:
		t.set_stylebox("normal", cls_name, btn_normal)
		t.set_stylebox("hover", cls_name, btn_hover)
		t.set_stylebox("pressed", cls_name, btn_pressed)
		t.set_stylebox("disabled", cls_name, btn_disabled)
		t.set_stylebox("focus", cls_name, btn_hover)

	_pixel_theme = t
	return _pixel_theme

static func apply_pixel_theme_overrides(ctrl: Control) -> void:
	if ctrl == null:
		return
	ctrl.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ctrl.theme = get_pixel_theme()

static func apply_pixel_button_theme(ctrl: Control) -> void:
	apply_pixel_theme_overrides(ctrl)
