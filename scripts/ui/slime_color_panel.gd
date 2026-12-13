class_name SlimeColorPanel
extends Control

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")

signal color_changed(new_color: Color)
signal panel_closed()

const PRESETS: Array[Dictionary] = [
	{"name": "经典翠绿", "color": Color("#78e692")},
	{"name": "湖水青", "color": Color("#4fd9d6")},
	{"name": "珊瑚粉", "color": Color("#ff7f9e")},
	{"name": "琥珀金", "color": Color("#f5bd42")},
	{"name": "星云紫", "color": Color("#a678f2")},
	{"name": "冰霜白", "color": Color("#eef6ff")},
	{"name": "樱桃红", "color": Color("#e84a5f")},
	{"name": "深海蓝", "color": Color("#3a7bd5")},
	{"name": "岩浆橙", "color": Color("#ff7832")},
	{"name": "曜石黑", "color": Color("#2a303c")},
]

var _player: PlayerController = null
var _coop_session: Node = null
var _current_color: Color = PlayerController.DEFAULT_SLIME_COLOR
var _syncing_ui: bool = false

var _card: PanelContainer
var _swatch_panel: PanelContainer
var _hex_label: Label
var _preset_name_label: Label
var _preset_buttons: Array[Button] = []
var _hue_slider: HSlider
var _sat_slider: HSlider
var _val_slider: HSlider
var _hue_val_label: Label
var _sat_val_label: Label
var _val_val_label: Label
var _reset_button: Button
var _confirm_button: Button

func _ready() -> void:
	visible = false
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	_build_ui()
	_sync_ui_from_color(_current_color)

func open_panel(player: PlayerController, coop_session: Node = null) -> void:
	_player = player
	_coop_session = coop_session
	if _player != null:
		_current_color = _player.get_slime_color()
	else:
		_current_color = PlayerController.DEFAULT_SLIME_COLOR
	_sync_ui_from_color(_current_color)
	visible = true

func close_panel() -> void:
	if not visible:
		return
	visible = false
	panel_closed.emit()

func select_preset(index: int) -> void:
	if index < 0 or index >= PRESETS.size():
		return
	var col: Color = PRESETS[index]["color"]
	_apply_color(col, true)

func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey:
		var key_ev := event as InputEventKey
		if key_ev.pressed and not key_ev.echo and key_ev.keycode == KEY_ESCAPE:
			close_panel()
			get_viewport().set_input_as_handled()

func _build_ui() -> void:
	var dim := ColorRect.new()
	dim.name = "Backdrop"
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(0.06, 0.08, 0.11, 0.28)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	_card = PanelContainer.new()
	_card.name = "ColorCard"
	_card.custom_minimum_size = Vector2(560, 0)
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_UIPanelStyle.frame(_card, 18)
	center.add_child(_card)

	var root_vbox := VBoxContainer.new()
	root_vbox.add_theme_constant_override("separation", 12)
	_card.add_child(root_vbox)

	# Header
	var title := _make_label("凝胶调色舱 · 史莱姆配色", 22, _UIPanelStyle.INK)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root_vbox.add_child(title)

	root_vbox.add_child(HSeparator.new())

	# Preview well: color swatch + hex readout
	var preview_well := PanelContainer.new()
	_UIPanelStyle.inset(preview_well)
	root_vbox.add_child(preview_well)

	var preview_row := HBoxContainer.new()
	preview_row.add_theme_constant_override("separation", 14)
	preview_row.alignment = BoxContainer.ALIGNMENT_CENTER
	preview_well.add_child(preview_row)

	_swatch_panel = PanelContainer.new()
	_swatch_panel.name = "ColorSwatch"
	_swatch_panel.custom_minimum_size = Vector2(72, 46)
	preview_row.add_child(_swatch_panel)

	var info_vbox := VBoxContainer.new()
	info_vbox.add_theme_constant_override("separation", 4)
	info_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_row.add_child(info_vbox)

	_hex_label = _make_label("#78E692", 20, _UIPanelStyle.INK)
	info_vbox.add_child(_hex_label)

	_preset_name_label = _make_label("预设：经典翠绿", 14, _UIPanelStyle.MUTED)
	info_vbox.add_child(_preset_name_label)

	# Preset grid (10 curated presets, 5x2)
	var preset_heading := _make_label("精选配色预设", 16, _UIPanelStyle.INK)
	root_vbox.add_child(preset_heading)

	var grid := GridContainer.new()
	grid.columns = 5
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	root_vbox.add_child(grid)

	_preset_buttons.clear()
	for i in range(PRESETS.size()):
		var entry := PRESETS[i]
		var preset_name: String = entry["name"]
		var preset_col: Color = entry["color"]
		var btn := Button.new()
		btn.name = "Preset_%d" % i
		btn.text = preset_name
		btn.custom_minimum_size = Vector2(96, 38)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.icon = _make_swatch_icon(preset_col)
		btn.add_theme_font_size_override("font_size", 14)
		btn.pressed.connect(select_preset.bind(i))
		grid.add_child(btn)
		_preset_buttons.append(btn)

	# HSV sliders
	var slider_heading := _make_label("自定义 HSV 调色", 16, _UIPanelStyle.INK)
	root_vbox.add_child(slider_heading)

	var slider_well := PanelContainer.new()
	_UIPanelStyle.inset(slider_well)
	root_vbox.add_child(slider_well)

	var slider_vbox := VBoxContainer.new()
	slider_vbox.add_theme_constant_override("separation", 10)
	slider_well.add_child(slider_vbox)

	var hue_row := _build_slider_row("色相", 0.0, 1.0, 0.002)
	_hue_slider = hue_row["slider"]
	_hue_val_label = hue_row["value_label"]
	_hue_slider.value_changed.connect(_on_hsv_slider_changed)
	slider_vbox.add_child(hue_row["container"])

	var sat_row := _build_slider_row("饱和度", 0.0, 1.0, 0.005)
	_sat_slider = sat_row["slider"]
	_sat_val_label = sat_row["value_label"]
	_sat_slider.value_changed.connect(_on_hsv_slider_changed)
	slider_vbox.add_child(sat_row["container"])

	var val_row := _build_slider_row("明度", 0.0, 1.0, 0.005)
	_val_slider = val_row["slider"]
	_val_val_label = val_row["value_label"]
	_val_slider.value_changed.connect(_on_hsv_slider_changed)
	slider_vbox.add_child(val_row["container"])

	# Footer action buttons
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	footer.alignment = BoxContainer.ALIGNMENT_END
	root_vbox.add_child(footer)

	_reset_button = Button.new()
	_reset_button.name = "ResetButton"
	_reset_button.text = "恢复默认"
	_reset_button.custom_minimum_size = Vector2(120, 40)
	_reset_button.pressed.connect(_on_reset_pressed)
	footer.add_child(_reset_button)

	_confirm_button = Button.new()
	_confirm_button.name = "ConfirmButton"
	_confirm_button.text = "确认关闭"
	_confirm_button.custom_minimum_size = Vector2(130, 40)
	_UIPanelStyle.accent_button(_confirm_button)
	_confirm_button.pressed.connect(close_panel)
	footer.add_child(_confirm_button)

func _build_slider_row(label_text: String, min_v: float, max_v: float, step_v: float) -> Dictionary:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)

	var lbl := _make_label(label_text, 15, _UIPanelStyle.INK)
	lbl.custom_minimum_size = Vector2(60, 0)
	row.add_child(lbl)

	var slider := HSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step_v
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(slider)

	var val_lbl := _make_label("0", 14, _UIPanelStyle.MUTED)
	val_lbl.custom_minimum_size = Vector2(52, 0)
	val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(val_lbl)

	return {"container": row, "slider": slider, "value_label": val_lbl}

func _make_label(text_value: String, font_size: int, color: Color) -> Label:
	var lbl := Label.new()
	lbl.text = text_value
	lbl.add_theme_font_size_override("font_size", font_size)
	lbl.add_theme_color_override("font_color", color)
	return lbl

static func _make_swatch_icon(col: Color) -> ImageTexture:
	var img := Image.create(14, 14, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	for y in range(14):
		for x in range(14):
			var is_corner := (x == 0 or x == 13) and (y == 0 or y == 13)
			if not is_corner:
				img.set_pixel(x, y, col)
	return ImageTexture.create_from_image(img)

func _on_hsv_slider_changed(_value: float) -> void:
	if _syncing_ui:
		return
	var col := Color.from_hsv(_hue_slider.value, _sat_slider.value, _val_slider.value, 1.0)
	_apply_color(col, false)

func _on_reset_pressed() -> void:
	_apply_color(PlayerController.DEFAULT_SLIME_COLOR, true)

func _apply_color(col: Color, update_sliders: bool) -> void:
	_current_color = Color(clampf(col.r, 0.0, 1.0), clampf(col.g, 0.0, 1.0), clampf(col.b, 0.0, 1.0), 1.0)
	if update_sliders:
		_sync_ui_from_color(_current_color)
	else:
		_refresh_preview_display(_current_color)

	if _player != null and is_instance_valid(_player):
		_player.set_slime_color(_current_color, true)
	if _coop_session != null and is_instance_valid(_coop_session) and _coop_session.has_method("notify_local_slime_color"):
		_coop_session.notify_local_slime_color(_current_color)
	color_changed.emit(_current_color)

func _sync_ui_from_color(col: Color) -> void:
	_syncing_ui = true
	if _hue_slider != null:
		_hue_slider.value = col.h
	if _sat_slider != null:
		_sat_slider.value = col.s
	if _val_slider != null:
		_val_slider.value = col.v
	_syncing_ui = false
	_refresh_preview_display(col)

func _refresh_preview_display(col: Color) -> void:
	if _swatch_panel != null:
		_swatch_panel.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_swatch_panel.add_theme_stylebox_override(
			"panel",
			_UIPanelStyle.make_chamfer_panel(2, 2, col, col, 4, 4)
		)
	var hex := "#" + col.to_html(false).to_upper()
	if _hex_label != null:
		_hex_label.text = hex
	if _hue_val_label != null and _hue_slider != null:
		_hue_val_label.text = "%d°" % roundi(_hue_slider.value * 360.0)
	if _sat_val_label != null and _sat_slider != null:
		_sat_val_label.text = "%d%%" % roundi(_sat_slider.value * 100.0)
	if _val_val_label != null and _val_slider != null:
		_val_val_label.text = "%d%%" % roundi(_val_slider.value * 100.0)

	var matched_name := "自定义配色"
	for i in range(PRESETS.size()):
		var p_col: Color = PRESETS[i]["color"]
		var is_match := p_col.to_html(false).to_lower() == col.to_html(false).to_lower()
		if is_match:
			matched_name = "预设：" + String(PRESETS[i]["name"])
		if i < _preset_buttons.size():
			var btn := _preset_buttons[i]
			if is_match:
				btn.add_theme_stylebox_override("normal", _UIPanelStyle.recessed_slot_box(_UIPanelStyle.PAPER_WELL_HOT, 9, 5, 2, 2, _UIPanelStyle.MINT))
			else:
				btn.remove_theme_stylebox_override("normal")
	if _preset_name_label != null:
		_preset_name_label.text = matched_name
