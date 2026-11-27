class_name HoverTooltip
extends PanelContainer

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")

var _title_lbl: Label
var _body_lbl: Label
var _hint_lbl: Label

func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 100
	custom_minimum_size = Vector2(220, 0)
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	_UIPanelStyle.apply_chamfer_panel(self, 4, 3, Color(0.08, 0.10, 0.14, 0.94), Color(1.0, 1.0, 1.0, 0.96), 8.0, 6.0)

	var margin := MarginContainer.new()
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 6)
	margin.add_child(vbox)

	_title_lbl = Label.new()
	_title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_lbl.add_theme_font_size_override("font_size", 24)
	vbox.add_child(_title_lbl)

	_body_lbl = Label.new()
	_body_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body_lbl.add_theme_font_size_override("font_size", 18)
	_body_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body_lbl.custom_minimum_size = Vector2(340, 0)
	vbox.add_child(_body_lbl)

	_hint_lbl = Label.new()
	_hint_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_lbl.add_theme_font_size_override("font_size", 16)
	_hint_lbl.add_theme_color_override("font_color", Color(0.75, 0.82, 0.90))
	vbox.add_child(_hint_lbl)

func show_info(info: Dictionary, detailed: bool, screen_pos: Vector2) -> void:
	var title := String(info.get("title", ""))
	var body := String(info.get("body", ""))
	var accent: Color = info.get("accent", Color(0.92, 0.96, 1.0))

	if title.is_empty():
		hide_tooltip()
		return

	_title_lbl.text = title
	_title_lbl.add_theme_color_override("font_color", accent)
	if detailed and not body.is_empty():
		_body_lbl.text = body
		_body_lbl.visible = true
	else:
		_body_lbl.text = ""
		_body_lbl.visible = false
	_hint_lbl.text = "[松开 Shift 收起]" if detailed else "[按住 Shift 查看详情]"

	visible = true
	reset_size()

	# Position near cursor and clamp inside native viewport bounds
	var vp_size := get_viewport_rect().size
	var pos := screen_pos + Vector2(18.0, 18.0)
	var sz := get_combined_minimum_size()
	if pos.x + sz.x + 12.0 > vp_size.x:
		pos.x = screen_pos.x - sz.x - 14.0
	if pos.y + sz.y + 12.0 > vp_size.y:
		pos.y = screen_pos.y - sz.y - 14.0
	position = Vector2(maxf(8.0, pos.x), maxf(8.0, pos.y))

func hide_tooltip() -> void:
	visible = false
