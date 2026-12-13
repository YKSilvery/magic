class_name LabDepartureDialog
extends Control

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")
const Icons = preload("res://scripts/ui/pixel_icons.gd")

signal continue_save_requested(save_id: String)
signal new_game_requested(seed_value: int)
signal delete_save_requested(save_id: String)
signal closed()

var _panel: PanelContainer
var _continue_btn: Button
var _continue_meta_lbl: Label
var _seed_input: LineEdit
var _launch_new_btn: Button
var _saves_list_box: VBoxContainer
var _saves_scroll: ScrollContainer
var _latest_save_id: String = ""


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui()


func open_dialog(saves: Array[Dictionary] = []) -> void:
	refresh_saves(saves)
	visible = true
	if _seed_input != null:
		_seed_input.text = ""


func close_dialog() -> void:
	if visible:
		visible = false
		closed.emit()


func refresh_saves(saves: Array[Dictionary]) -> void:
	_latest_save_id = ""
	if not saves.is_empty():
		var latest := saves[0]
		_latest_save_id = String(latest.get("save_id", ""))
		if _continue_btn != null:
			_continue_btn.disabled = _latest_save_id.is_empty()
		if _continue_meta_lbl != null:
			var wname := String(latest.get("display_name", latest.get("world_name", _latest_save_id)))
			var layer_num := int(latest.get("layer", 1))
			var seed_val := int(latest.get("world_seed", 0))
			var saved_txt := String(latest.get("saved_at_text", ""))
			var seed_part := " · 种子 #%d" % seed_val if seed_val != 0 else ""
			_continue_meta_lbl.text = "%s · 第 %d 层%s · %s" % [wname, layer_num, seed_part, saved_txt]
	else:
		if _continue_btn != null:
			_continue_btn.disabled = true
		if _continue_meta_lbl != null:
			_continue_meta_lbl.text = "暂无存档记录"

	if _saves_list_box == null:
		return
	for child in _saves_list_box.get_children():
		child.queue_free()

	if saves.is_empty():
		_saves_list_box.add_child(_label("暂无本地存档", 16, _UIPanelStyle.MUTED))
		return

	for meta in saves:
		var sid := String(meta.get("save_id", ""))
		if sid.is_empty():
			continue
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		_saves_list_box.add_child(row)

		var badge := "[联机] " if bool(meta.get("is_coop_host", false)) else ""
		var wname := String(meta.get("display_name", sid))
		var layer_num := int(meta.get("layer", 1))
		var seed_val := int(meta.get("world_seed", 0))
		var saved_txt := String(meta.get("saved_at_text", ""))
		var seed_str := " #%d" % seed_val if seed_val != 0 else ""
		var info := _label(
			"%s%s%s · 第%d层\n%s" % [badge, wname, seed_str, layer_num, saved_txt],
			15,
			_UIPanelStyle.GOLD if sid == _latest_save_id else _UIPanelStyle.CREAM
		)
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(info)

		var load_btn := Button.new()
		load_btn.text = "读取"
		load_btn.pressed.connect(func():
			close_dialog()
			continue_save_requested.emit(sid)
		)
		row.add_child(load_btn)

		var del_btn := Button.new()
		del_btn.text = "删除"
		del_btn.pressed.connect(func():
			delete_save_requested.emit(sid)
		)
		row.add_child(del_btn)


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.pressed and not ke.echo and ke.keycode == KEY_ESCAPE:
			close_dialog()
			get_viewport().set_input_as_handled()


func _label(text_value: String, font_size: int, color: Color = _UIPanelStyle.CREAM) -> Label:
	var lbl := Label.new()
	lbl.text = text_value
	lbl.add_theme_font_size_override("font_size", font_size)
	lbl.add_theme_color_override("font_color", color)
	return lbl


func _section(parent: VBoxContainer, title: String) -> VBoxContainer:
	var box := PanelContainer.new()
	_UIPanelStyle.inset(box)
	parent.add_child(box)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	box.add_child(vbox)
	vbox.add_child(_label(title, 18, _UIPanelStyle.MUTED))
	return vbox


func _build_ui() -> void:
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(center)

	_panel = PanelContainer.new()
	_panel.custom_minimum_size = Vector2(640, 0)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_UIPanelStyle.apply_pixel_theme_overrides(_panel)
	_UIPanelStyle.frame(_panel)
	center.add_child(_panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 18)
	_panel.add_child(margin)

	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 12)
	margin.add_child(content)

	# Header
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	content.add_child(header)

	var title_box := VBoxContainer.new()
	title_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_box.add_theme_constant_override("separation", 2)
	header.add_child(title_box)

	title_box.add_child(_label("跃迁出发终端 · 目标：第 1 层 失落林地", 24, _UIPanelStyle.INK))

	var top_close := Button.new()
	top_close.icon = Icons.get_symbol("close")
	top_close.text = "Esc"
	top_close.pressed.connect(close_dialog)
	header.add_child(top_close)
	_UIPanelStyle.pin_close(top_close, _panel)

	# 1. Primary Continue Latest Save
	var continue_sec := _section(content, "继续既有观测")
	_continue_btn = Button.new()
	_continue_btn.text = "继续上次探险"
	_continue_btn.custom_minimum_size = Vector2(0, 44)
	_UIPanelStyle.accent_button(_continue_btn)
	_continue_btn.disabled = true
	_continue_btn.pressed.connect(_on_continue_pressed)
	continue_sec.add_child(_continue_btn)

	_continue_meta_lbl = _label("暂无存档记录", 15, _UIPanelStyle.MUTED)
	_continue_meta_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	continue_sec.add_child(_continue_meta_lbl)

	# 2. Start New Expedition
	var new_sec := _section(content, "开始新探险")
	var new_row := HBoxContainer.new()
	new_row.add_theme_constant_override("separation", 10)
	new_sec.add_child(new_row)

	_seed_input = LineEdit.new()
	_seed_input.placeholder_text = "留空则随机种子"
	_seed_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seed_input.custom_minimum_size = Vector2(220, 36)
	new_row.add_child(_seed_input)

	_launch_new_btn = Button.new()
	_launch_new_btn.text = "立即跃迁出发"
	_launch_new_btn.custom_minimum_size = Vector2(168, 36)
	_UIPanelStyle.accent_button(_launch_new_btn)
	_launch_new_btn.pressed.connect(_on_new_game_pressed)
	new_row.add_child(_launch_new_btn)

	# 3. Compact Scrollable Save List
	var saves_sec := _section(content, "本地观测存档列表")
	_saves_scroll = ScrollContainer.new()
	_saves_scroll.custom_minimum_size = Vector2(0, 148)
	_saves_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	saves_sec.add_child(_saves_scroll)

	_saves_list_box = VBoxContainer.new()
	_saves_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_saves_list_box.add_theme_constant_override("separation", 6)
	_saves_scroll.add_child(_saves_list_box)

	# Footer
	var footer := HBoxContainer.new()
	content.add_child(footer)
	footer.add_spacer(false)
	var close_btn := Button.new()
	close_btn.text = "关闭 (Esc)"
	close_btn.pressed.connect(close_dialog)
	footer.add_child(close_btn)


func _on_continue_pressed() -> void:
	if _latest_save_id.is_empty():
		return
	var sid := _latest_save_id
	close_dialog()
	continue_save_requested.emit(sid)


func _on_new_game_pressed() -> void:
	var raw := _seed_input.text.strip_edges() if _seed_input != null else ""
	var seed_val := 0
	if not raw.is_empty():
		if raw.is_valid_int():
			seed_val = absi(int(raw))
		else:
			seed_val = absi(raw.hash())
			if seed_val == 0:
				seed_val = 1
	close_dialog()
	new_game_requested.emit(seed_val)
