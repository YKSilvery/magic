class_name WorldLoadingScreen
extends Control

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")

var _world_lbl: Label
var _seed_lbl: Label
var _status_lbl: Label
var _bar: ProgressBar
var _pct_lbl: Label
var _hint_lbl: Label

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build_ui()

func show_loading(world_name: String, seed_val: int) -> void:
	visible = true
	if _world_lbl != null:
		_world_lbl.text = "正在生成：%s" % world_name
	if _seed_lbl != null:
		_seed_lbl.text = "世界种子：#%d  |  圆形世界 · 直径 %d 米" % [seed_val, WorldDefinition.WORLD_DIAMETER]
	update_progress(0.0, "正在准备世界生成器...")

func update_progress(ratio: float, status_text: String) -> void:
	var pct := clampf(ratio * 100.0, 0.0, 100.0)
	if _bar != null:
		_bar.value = pct
	if _pct_lbl != null:
		_pct_lbl.text = "%d%%" % int(round(pct))
	if _status_lbl != null:
		_status_lbl.text = status_text

func hide_loading() -> void:
	visible = false

func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.name = "Backdrop"
	bg.color = Color(0.05, 0.07, 0.11, 0.96)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(520, 230)
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	_UIPanelStyle.apply_chamfer_panel(panel, 5, 4, Color(0.08, 0.10, 0.14, 0.94), Color(1.0, 1.0, 1.0, 0.96), 0.0, 0.0)
	center.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 24)
	margin.add_theme_constant_override("margin_right", 24)
	margin.add_theme_constant_override("margin_top", 20)
	margin.add_theme_constant_override("margin_bottom", 20)
	panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	margin.add_child(vbox)

	var title := Label.new()
	title.text = "SLIME // 空间跃迁世界生成"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_color_override("font_color", Color(0.45, 0.95, 0.72))
	vbox.add_child(title)

	_world_lbl = Label.new()
	_world_lbl.text = "正在生成世界..."
	_world_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_world_lbl.add_theme_font_size_override("font_size", 15)
	vbox.add_child(_world_lbl)

	_seed_lbl = Label.new()
	_seed_lbl.text = "世界种子：#000000"
	_seed_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_seed_lbl.add_theme_font_size_override("font_size", 12)
	_seed_lbl.add_theme_color_override("font_color", Color(0.75, 0.85, 0.95))
	vbox.add_child(_seed_lbl)

	var bar_row := HBoxContainer.new()
	bar_row.add_theme_constant_override("separation", 10)
	vbox.add_child(bar_row)

	_bar = ProgressBar.new()
	_bar.min_value = 0.0
	_bar.max_value = 100.0
	_bar.value = 0.0
	_bar.show_percentage = false
	_bar.custom_minimum_size = Vector2(0, 22)
	_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar_row.add_child(_bar)

	_pct_lbl = Label.new()
	_pct_lbl.text = "0%"
	_pct_lbl.custom_minimum_size = Vector2(46, 0)
	_pct_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	bar_row.add_child(_pct_lbl)

	_status_lbl = Label.new()
	_status_lbl.text = "正在初始化..."
	_status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_lbl.add_theme_font_size_override("font_size", 13)
	_status_lbl.add_theme_color_override("font_color", Color(0.95, 0.92, 0.55))
	vbox.add_child(_status_lbl)

	_hint_lbl = Label.new()
	_hint_lbl.text = "提示：不同生物群系产出不同资源脉（荧光菌林 / 琥珀树脂林 / 晶簇高地 / 腐蚀孢子沼）"
	_hint_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	_hint_lbl.add_theme_font_size_override("font_size", 11)
	_hint_lbl.add_theme_color_override("font_color", Color(0.62, 0.68, 0.76))
	vbox.add_child(_hint_lbl)
