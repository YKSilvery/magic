class_name EscMenu
extends PanelContainer

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")

signal closed()
signal restart_requested()
signal settings_changed()

const Icons = preload("res://scripts/ui/pixel_icons.gd")

const SETTINGS_PATH := "user://settings.cfg"

var audio_synth: AudioSynth
var camera_rig: CameraRig

var master_volume: float = 0.8
var sfx_muted: bool = false
var fullscreen_enabled: bool = true
var camera_rotate_mult: float = 1.0
var always_detailed_tooltip: bool = false

var _room_address := LineEdit.new()
var _host_button := Button.new()
var _join_button := Button.new()
var _leave_button := Button.new()
var _restart_button: Button

var _vol_slider: HSlider
var _vol_val_lbl: Label
var _mute_chk: CheckButton
var _display_opt: OptionButton
var _cam_slider: HSlider
var _cam_val_lbl: Label
var _detail_chk: CheckButton
var _is_syncing_ui: bool = false

func _ready() -> void:
	visible = false
	custom_minimum_size = Vector2(620, 0)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	_UIPanelStyle.frame(self)
	_build_ui()
	_load_settings()

func setup(p_audio: AudioSynth, p_cam: CameraRig) -> void:
	audio_synth = p_audio
	camera_rig = p_cam
	_apply_settings(false)
	_sync_ui_from_state()

func open_panel() -> void:
	_update_room_buttons()
	_sync_ui_from_state()
	visible = true

func close_panel() -> void:
	if visible:
		visible = false
		closed.emit()

func toggle() -> void:
	if visible:
		close_panel()
	else:
		open_panel()

func _label(text_value: String, font_size: int, color: Color = _UIPanelStyle.CREAM) -> Label:
	var label := Label.new()
	label.text = text_value
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label

func _settings_group(parent: VBoxContainer, title: String, icon_id: String) -> VBoxContainer:
	var panel := PanelContainer.new()
	_UIPanelStyle.inset(panel)
	parent.add_child(panel)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 6)
	panel.add_child(rows)
	var caption := HBoxContainer.new()
	rows.add_child(caption)
	var icon := TextureRect.new()
	icon.texture = Icons.get_symbol(icon_id)
	icon.custom_minimum_size = Vector2(24, 24)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	caption.add_child(icon)
	caption.add_child(_label(title, 18, _UIPanelStyle.MINT))
	rows.add_child(HSeparator.new())
	return rows

func _setting_row(group: VBoxContainer, label_text: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.custom_minimum_size.y = 32
	row.add_theme_constant_override("separation", 12)
	group.add_child(row)
	var label := _label(label_text, 18)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	return row

func _slider(row: HBoxContainer, low: float, high: float, step_size: float, callback: Callable) -> HSlider:
	var slider := HSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.step = step_size
	slider.custom_minimum_size = Vector2(168, 32)
	slider.value_changed.connect(callback)
	row.add_child(slider)
	return slider

func _value_label(row: HBoxContainer) -> Label:
	var label := _label("", 18, _UIPanelStyle.GOLD)
	label.custom_minimum_size.x = 58
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(label)
	return label

func _toggle(row: HBoxContainer, callback: Callable) -> CheckButton:
	var toggle := CheckButton.new()
	toggle.custom_minimum_size.x = 84
	toggle.flat = false
	toggle.toggled.connect(callback)
	row.add_child(toggle)
	return toggle

func _build_ui() -> void:
	var margin := MarginContainer.new()
	for side in ["left","right","top","bottom"]:
		margin.add_theme_constant_override("margin_" + side, 18)
	add_child(margin)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 12)
	margin.add_child(content)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	content.add_child(header)
	var gear := TextureRect.new()
	gear.texture = Icons.get_symbol("settings")
	gear.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	header.add_child(gear)
	var title := _label("设置", 36)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var close_button := Button.new()
	close_button.icon = Icons.get_symbol("close")
	close_button.text = "Esc"
	close_button.tooltip_text = "返回游戏"
	close_button.pressed.connect(close_panel)
	header.add_child(close_button)
	var sound := _settings_group(content, "声音", "audio")
	var volume := _setting_row(sound, "主音量")
	_vol_slider = _slider(volume, 0.0, 100.0, 5.0, _on_volume_changed)
	_vol_val_lbl = _value_label(volume)
	_mute_chk = _toggle(_setting_row(sound, "静音所有音效"), _on_mute_toggled)
	var view := _settings_group(content, "画面与操作", "display")
	var mode := _setting_row(view, "显示模式")
	_display_opt = OptionButton.new()
	_display_opt.add_item("窗口模式", 0)
	_display_opt.add_item("全屏模式", 1)
	_display_opt.custom_minimum_size.x = 148
	_display_opt.item_selected.connect(_on_display_selected)
	mode.add_child(_display_opt)
	var camera := _setting_row(view, "镜头旋转速度")
	_cam_slider = _slider(camera, 0.5, 2.0, 0.1, _on_cam_speed_changed)
	_cam_val_lbl = _value_label(camera)
	_detail_chk = _toggle(_setting_row(view, "默认展开悬浮详情"), _on_detail_toggled)
	var room := _setting_row(content, "局域网联机")
	_room_address.placeholder_text = "房主 IP 地址"
	_room_address.text = "127.0.0.1"
	_room_address.custom_minimum_size.x = 140
	room.add_child(_room_address)
	for entry in [[_host_button, "创建"], [_join_button, "加入"], [_leave_button, "离开"]]:
		var button: Button = entry[0]
		button.text = entry[1]
		room.add_child(button)
		button.pressed.connect(_room_action.bind(button))
	_join_button.tooltip_text = "以新角色加入房主的世界"
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 8)
	content.add_child(footer)
	var restart := Button.new()
	_restart_button = restart
	restart.text = "重新开始本局"
	restart.pressed.connect(func():
		close_panel()
		restart_requested.emit()
	)
	footer.add_child(restart)
	var exit_button := Button.new()
	exit_button.text = "退出游戏"
	exit_button.pressed.connect(func():
		_save_settings()
		get_tree().quit()
	)
	footer.add_child(exit_button)
	footer.add_spacer(false)
	var resume := Button.new()
	resume.text = "继续游戏"
	resume.icon = Icons.get_symbol("back")
	_UIPanelStyle.symbol_button(resume)
	resume.pressed.connect(close_panel)
	footer.add_child(resume)

func _sync_ui_from_state() -> void:
	_is_syncing_ui = true
	if _vol_slider != null:
		_vol_slider.value = roundf(master_volume * 100.0)
	if _vol_val_lbl != null:
		_vol_val_lbl.text = "%d%%" % int(round(master_volume * 100.0))
	if _mute_chk != null:
		_mute_chk.button_pressed = sfx_muted
		_mute_chk.text = "开" if sfx_muted else "关"
	if _display_opt != null:
		var is_fs := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN or DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
		fullscreen_enabled = is_fs
		_display_opt.select(1 if fullscreen_enabled else 0)
	if _cam_slider != null:
		_cam_slider.value = camera_rotate_mult
	if _cam_val_lbl != null:
		_cam_val_lbl.text = "%.1f×" % camera_rotate_mult
	if _detail_chk != null:
		_detail_chk.button_pressed = always_detailed_tooltip
		_detail_chk.text = "开" if always_detailed_tooltip else "关"
	_is_syncing_ui = false

func _on_volume_changed(val: float) -> void:
	if _is_syncing_ui:
		return
	master_volume = clampf(val / 100.0, 0.0, 1.0)
	if _vol_val_lbl != null:
		_vol_val_lbl.text = "%d%%" % int(round(val))
	_apply_settings(true)

func _on_mute_toggled(pressed: bool) -> void:
	if _is_syncing_ui:
		return
	sfx_muted = pressed
	if _mute_chk != null:
		_mute_chk.text = "开" if pressed else "关"
	_apply_settings(true)

func _on_display_selected(idx: int) -> void:
	if _is_syncing_ui:
		return
	fullscreen_enabled = (idx == 1)
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_mode(
			DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen_enabled else DisplayServer.WINDOW_MODE_WINDOWED
		)
	_save_settings()
	settings_changed.emit()

func _on_cam_speed_changed(val: float) -> void:
	if _is_syncing_ui:
		return
	camera_rotate_mult = clampf(val, 0.5, 2.0)
	if _cam_val_lbl != null:
		_cam_val_lbl.text = "%.1f×" % camera_rotate_mult
	_apply_settings(true)

func _on_detail_toggled(pressed: bool) -> void:
	if _is_syncing_ui:
		return
	always_detailed_tooltip = pressed
	if _detail_chk != null:
		_detail_chk.text = "开" if pressed else "关"
	_apply_settings(true)

func _apply_settings(save_to_disk: bool) -> void:
	if audio_synth != null:
		audio_synth.set_master_volume(master_volume)
		audio_synth.set_muted(sfx_muted)
	var bus_idx := AudioServer.get_bus_index("Master")
	if bus_idx >= 0:
		AudioServer.set_bus_mute(bus_idx, sfx_muted or master_volume <= 0.001)
		AudioServer.set_bus_volume_db(bus_idx, linear_to_db(maxf(master_volume, 0.001)))
	if camera_rig != null:
		camera_rig.rotate_speed_mult = camera_rotate_mult
	if save_to_disk:
		_save_settings()
		settings_changed.emit()

func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	master_volume = clampf(float(cfg.get_value("audio", "master_volume", 0.8)), 0.0, 1.0)
	sfx_muted = bool(cfg.get_value("audio", "muted", false))
	camera_rotate_mult = clampf(float(cfg.get_value("camera", "rotate_speed_mult", 1.0)), 0.5, 2.0)
	always_detailed_tooltip = bool(cfg.get_value("ui", "always_detailed_tooltip", false))

func _save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("audio", "master_volume", master_volume)
	cfg.set_value("audio", "muted", sfx_muted)
	cfg.set_value("camera", "rotate_speed_mult", camera_rotate_mult)
	cfg.set_value("ui", "always_detailed_tooltip", always_detailed_tooltip)
	cfg.save(SETTINGS_PATH)

func _session() -> Node:
	return get_tree().get_first_node_in_group("network_session")

func _update_room_buttons() -> void:
	var session := _session()
	var connected: bool = session != null and session.has_room()
	_host_button.disabled = connected
	_join_button.disabled = connected
	_leave_button.disabled = not connected
	_room_address.editable = not connected
	if _restart_button != null:
		_restart_button.disabled = connected

func _room_action(button: Button) -> void:
	var session := _session()
	if session == null:
		return
	if button == _leave_button:
		session.leave_game()
	else:
		var result: Error
		if button == _host_button:
			result = session.host_game()
		else:
			result = session.join_game(_room_address.text)
		if result != OK:
			session.game.hud.show_toast("无法打开房间：" + error_string(result))
		else:
			close_panel()
	_update_room_buttons()
