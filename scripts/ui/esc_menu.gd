class_name EscMenu
extends PanelContainer

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")

signal closed()
signal restart_requested()
signal settings_changed()
signal save_requested()
signal load_save_requested(save_id: String)
signal delete_save_requested(save_id: String)
signal return_to_lab_requested()
signal quit_requested()

const Icons = preload("res://scripts/ui/pixel_icons.gd")
const SaveManagerScript := preload("res://scripts/persistence/save_manager.gd")

const SETTINGS_PATH := "user://settings.cfg"
const DEFAULT_NICKNAME := "史莱姆"

var audio_synth: AudioSynth
var camera_rig: CameraRig

var master_volume: float = 0.8
var sfx_muted: bool = false
var fullscreen_enabled: bool = true
var camera_rotate_mult: float = 1.0
var always_detailed_tooltip: bool = false
var player_nickname: String = DEFAULT_NICKNAME

var _body_scroll: ScrollContainer
var _nickname_input := LineEdit.new()
var _room_address := LineEdit.new()
var _room_port := LineEdit.new()
var _host_button := Button.new()
var _join_button := Button.new()
var _leave_button := Button.new()
var _restart_button: Button
var _return_lab_button: Button
var _in_prep_lab: bool = false
var _in_developer_lab := false

var _save_manager: SaveManagerScript = null
var _current_save_id: String = ""
var _save_now_button: Button
var _saves_status_lbl: Label
var _saves_list_box: VBoxContainer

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
	_update_panel_height()
	if get_viewport() != null and not get_viewport().size_changed.is_connected(_update_panel_height):
		get_viewport().size_changed.connect(_update_panel_height)

func setup(p_audio: AudioSynth, p_cam: CameraRig) -> void:
	audio_synth = p_audio
	camera_rig = p_cam
	_apply_settings(false)
	_sync_ui_from_state()

func open_panel() -> void:
	_update_panel_height()
	_update_room_buttons()
	_sync_ui_from_state()
	refresh_saves(_current_save_id)
	visible = true

func focus_coop_section() -> void:
	open_panel()
	if _body_scroll != null:
		call_deferred("_scroll_body_to_bottom")
	if _room_address != null and _room_address.editable:
		_room_address.grab_focus()
		_room_address.select_all()

func _scroll_body_to_bottom() -> void:
	if _body_scroll == null:
		return
	var vbar := _body_scroll.get_v_scroll_bar()
	if vbar != null:
		_body_scroll.scroll_vertical = int(ceil(vbar.max_value))

func _update_panel_height() -> void:
	var viewport_h: float = 720.0
	if get_viewport() != null:
		var rect := get_viewport().get_visible_rect()
		if rect.size.y > 0.0:
			viewport_h = rect.size.y
	var max_h: float = maxf(320.0, minf(620.0, viewport_h - 60.0))
	custom_minimum_size = Vector2(620.0, max_h)
	size.y = max_h

func get_player_nickname() -> String:
	if _nickname_input != null and not _nickname_input.text.is_empty():
		player_nickname = _sanitize_nickname(_nickname_input.text)
	return _sanitize_nickname(player_nickname)

func _sanitize_nickname(raw: String) -> String:
	var cleaned := raw.strip_edges()
	if cleaned.length() > 16:
		cleaned = cleaned.substr(0, 16)
	if cleaned.is_empty():
		return DEFAULT_NICKNAME
	return cleaned

func _commit_nickname(notify_session: bool = true) -> void:
	if _is_syncing_ui:
		return
	var raw := _nickname_input.text if _nickname_input != null else player_nickname
	var nick := _sanitize_nickname(raw)
	player_nickname = nick
	if _nickname_input != null and _nickname_input.text != nick:
		_nickname_input.text = nick
	_save_settings()
	if notify_session:
		var session := _session()
		if session != null and session.has_method("notify_local_nickname"):
			session.notify_local_nickname(nick)

func set_in_prep_lab(in_lab: bool, developer := false) -> void:
	_in_prep_lab = in_lab
	_in_developer_lab = developer
	if is_inside_tree():
		_update_room_buttons()

func set_save_context(p_save_manager: SaveManagerScript, p_current_save_id: String = "") -> void:
	_save_manager = p_save_manager
	_current_save_id = p_current_save_id
	if is_inside_tree():
		refresh_saves(_current_save_id)

func close_panel() -> void:
	if visible:
		_commit_nickname(true)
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
	icon.custom_minimum_size = Vector2(32, 32)
	icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	caption.add_child(icon)
	caption.add_child(_label(title, 18, _UIPanelStyle.MUTED))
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
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side in ["left","right","top","bottom"]:
		margin.add_theme_constant_override("margin_" + side, 18)
	add_child(margin)
	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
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
	_UIPanelStyle.pin_close(close_button, self)

	_body_scroll = ScrollContainer.new()
	_body_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_body_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_body_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_child(_body_scroll)

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 10)
	_body_scroll.add_child(body)

	var profile := _settings_group(body, "玩家档案", "settings")
	var nick_row := _setting_row(profile, "玩家昵称")
	_nickname_input.max_length = 16
	_nickname_input.placeholder_text = "输入你的昵称"
	_nickname_input.text = DEFAULT_NICKNAME
	_nickname_input.custom_minimum_size.x = 220
	_nickname_input.tooltip_text = "多人联机聊天与头顶显示的玩家昵称（最多 16 个字符）"
	_nickname_input.text_submitted.connect(func(_t: String):
		_commit_nickname(true)
		_nickname_input.release_focus()
	)
	_nickname_input.focus_exited.connect(func():
		_commit_nickname(true)
	)
	nick_row.add_child(_nickname_input)

	var sound := _settings_group(body, "声音", "audio")
	var volume := _setting_row(sound, "主音量")
	_vol_slider = _slider(volume, 0.0, 100.0, 5.0, _on_volume_changed)
	_vol_val_lbl = _value_label(volume)
	_mute_chk = _toggle(_setting_row(sound, "静音所有音效"), _on_mute_toggled)
	var view := _settings_group(body, "画面与操作", "display")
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
	var saves_group := _settings_group(body, "存档管理", "settings")
	var save_bar := HBoxContainer.new()
	save_bar.add_theme_constant_override("separation", 8)
	saves_group.add_child(save_bar)
	_save_now_button = Button.new()
	_save_now_button.text = "立即存档"
	_save_now_button.pressed.connect(func(): save_requested.emit())
	save_bar.add_child(_save_now_button)
	_saves_status_lbl = _label("每 90 秒自动存档", 16, _UIPanelStyle.MUTED)
	_saves_status_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	save_bar.add_child(_saves_status_lbl)
	var saves_scroll := ScrollContainer.new()
	saves_scroll.custom_minimum_size = Vector2(0, 124)
	saves_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	saves_group.add_child(saves_scroll)
	_saves_list_box = VBoxContainer.new()
	_saves_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_saves_list_box.add_theme_constant_override("separation", 6)
	saves_scroll.add_child(_saves_list_box)

	var room := _setting_row(body, "多人联机")
	_room_address.placeholder_text = "IP / 域名（支持 IP:端口）"
	_room_address.text = "127.0.0.1"
	_room_address.custom_minimum_size.x = 170
	_room_address.tooltip_text = "输入房主公网/局域网 IP 或域名，也可直接粘贴 IP:端口"
	room.add_child(_room_address)
	var colon_lbl := _label(":", 18, _UIPanelStyle.MUTED)
	room.add_child(colon_lbl)
	_room_port.placeholder_text = "端口"
	_room_port.text = "24861"
	_room_port.custom_minimum_size.x = 76
	_room_port.max_length = 5
	_room_port.tooltip_text = "UDP 端口（1–65535，默认 24861）"
	room.add_child(_room_port)
	for entry in [[_host_button, "创建"], [_join_button, "加入"], [_leave_button, "离开"]]:
		var button: Button = entry[0]
		button.text = entry[1]
		room.add_child(button)
		button.pressed.connect(_room_action.bind(button))
	_host_button.tooltip_text = "以指定 UDP 端口创建联机房间"
	_join_button.tooltip_text = "连接房主 IP 与端口并加入世界"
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
	var return_lab := Button.new()
	_return_lab_button = return_lab
	return_lab.text = "返回准备实验室（自动存档）"
	return_lab.pressed.connect(func():
		close_panel()
		return_to_lab_requested.emit()
	)
	footer.add_child(return_lab)
	var exit_button := Button.new()
	exit_button.text = "退出游戏"
	exit_button.pressed.connect(func():
		_save_settings()
		if quit_requested.get_connections().size() > 0:
			quit_requested.emit()
		else:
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
	if _nickname_input != null:
		_nickname_input.text = _sanitize_nickname(player_nickname)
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
		player_nickname = DEFAULT_NICKNAME
		if _nickname_input != null:
			_nickname_input.text = player_nickname
		return
	master_volume = clampf(float(cfg.get_value("audio", "master_volume", 0.8)), 0.0, 1.0)
	sfx_muted = bool(cfg.get_value("audio", "muted", false))
	camera_rotate_mult = clampf(float(cfg.get_value("camera", "rotate_speed_mult", 1.0)), 0.5, 2.0)
	always_detailed_tooltip = bool(cfg.get_value("ui", "always_detailed_tooltip", false))
	player_nickname = _sanitize_nickname(String(cfg.get_value("profile", "nickname", DEFAULT_NICKNAME)))
	if _nickname_input != null:
		_nickname_input.text = player_nickname
	var saved_addr := String(cfg.get_value("network", "last_address", "")).strip_edges()
	if not saved_addr.is_empty():
		_room_address.text = saved_addr
	var saved_port := int(cfg.get_value("network", "last_port", 24861))
	if saved_port >= 1 and saved_port <= 65535:
		_room_port.text = str(saved_port)

func _save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("audio", "master_volume", master_volume)
	cfg.set_value("audio", "muted", sfx_muted)
	cfg.set_value("camera", "rotate_speed_mult", camera_rotate_mult)
	cfg.set_value("ui", "always_detailed_tooltip", always_detailed_tooltip)
	cfg.set_value("profile", "nickname", get_player_nickname())
	var ep := _parse_endpoint(_room_address.text, _room_port.text)
	if bool(ep.get("ok", false)):
		cfg.set_value("network", "last_address", String(ep.get("host", "127.0.0.1")))
		cfg.set_value("network", "last_port", int(ep.get("port", 24861)))
	cfg.save(SETTINGS_PATH)

func _session() -> Node:
	return get_tree().get_first_node_in_group("network_session")

func _update_room_buttons() -> void:
	var session := _session()
	var connected: bool = session != null and session.has_room()
	var is_client: bool = connected and not multiplayer.is_server()
	_host_button.disabled = connected or _in_developer_lab
	_join_button.disabled = connected or _in_developer_lab
	_leave_button.disabled = not connected
	_room_address.editable = not connected
	_room_port.editable = not connected
	if _restart_button != null:
		_restart_button.disabled = connected
	if _return_lab_button != null:
		_return_lab_button.text = "返回准备实验室" if _in_developer_lab else "返回准备实验室（自动存档）"
		_return_lab_button.visible = (not _in_prep_lab or _in_developer_lab) and not is_client
		_return_lab_button.disabled = not _return_lab_button.visible
	if _save_now_button != null:
		_save_now_button.disabled = is_client or _in_prep_lab
		if _in_prep_lab:
			_save_now_button.tooltip_text = "准备实验室无需存档"
		else:
			_save_now_button.tooltip_text = "联机客户端由房主统一存档" if is_client else "立即保存当前世界进度"
	if _saves_status_lbl != null:
		if _in_prep_lab:
			_saves_status_lbl.text = "当前位于准备实验室"
		elif is_client:
			_saves_status_lbl.text = "联机客户端（由房主存档）"
		elif connected:
			_saves_status_lbl.text = "联机房主 · 每 90 秒自动存档"
		else:
			_saves_status_lbl.text = "每 90 秒自动存档"

func refresh_saves(p_current_save_id: String = "") -> void:
	if not p_current_save_id.is_empty():
		_current_save_id = p_current_save_id
	if _saves_list_box == null:
		return
	for child in _saves_list_box.get_children():
		child.queue_free()
	var sm: SaveManagerScript = _save_manager if _save_manager != null else SaveManagerScript.new()
	var saves := sm.list_saves()
	var session := _session()
	var connected: bool = session != null and session.has_room()
	if saves.is_empty():
		_saves_list_box.add_child(_label("暂无本地存档", 16, _UIPanelStyle.MUTED))
		return
	for meta in saves:
		var sid := String(meta.get("save_id", ""))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		_saves_list_box.add_child(row)

		var badge := ""
		if sid == _current_save_id:
			badge += "[当前] "
		if bool(meta.get("is_coop_host", false)):
			badge += "[联机] "
		var title_txt := "%s%s · 第%d层\n%s" % [
			badge,
			String(meta.get("display_name", sid)),
			int(meta.get("layer", 1)),
			String(meta.get("saved_at_text", "")),
		]
		var info := _label(title_txt, 15, _UIPanelStyle.GOLD if sid == _current_save_id else _UIPanelStyle.CREAM)
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(info)

		var load_btn := Button.new()
		load_btn.text = "读取"
		load_btn.disabled = connected
		load_btn.tooltip_text = "请先离开联机房间再读取存档" if connected else "读取此存档"
		load_btn.pressed.connect(func():
			close_panel()
			load_save_requested.emit(sid)
		)
		row.add_child(load_btn)

		var del_btn := Button.new()
		del_btn.text = "删除"
		del_btn.pressed.connect(func():
			delete_save_requested.emit(sid)
		)
		row.add_child(del_btn)

func _parse_endpoint(raw_address: String, raw_port: String) -> Dictionary:
	var host := raw_address.strip_edges()
	var port_str := raw_port.strip_edges()
	# Support pasting "host:port" or "[ipv6]:port" directly into the address field.
	if host.begins_with("["):
		var close_idx := host.find("]")
		if close_idx > 1:
			var rest := host.substr(close_idx + 1)
			host = host.substr(1, close_idx - 1).strip_edges()
			if rest.begins_with(":") and rest.length() > 1:
				port_str = rest.substr(1).strip_edges()
	elif host.count(":") == 1:
		var parts := host.split(":", false, 1)
		if parts.size() == 2 and parts[1].strip_edges().is_valid_int():
			host = parts[0].strip_edges()
			port_str = parts[1].strip_edges()

	var port := 24861
	if not port_str.is_empty():
		if not port_str.is_valid_int():
			return {"ok": false, "error": "端口号无效（需为 1–65535 的数字）"}
		port = int(port_str)
		if port < 1 or port > 65535:
			return {"ok": false, "error": "端口号超出范围（需为 1–65535）"}
	if host.is_empty():
		host = "127.0.0.1"
	return {"ok": true, "host": host, "port": port}

func _room_action(button: Button) -> void:
	var session := _session()
	if session == null:
		return
	if button == _leave_button:
		session.leave_game(true)
		close_panel()
	else:
		var ep := _parse_endpoint(_room_address.text, _room_port.text)
		if not bool(ep.get("ok", false)):
			session.game.hud.show_toast(String(ep.get("error", "地址或端口格式有误")))
			return
		var host := String(ep["host"])
		var port := int(ep["port"])
		_room_address.text = host
		_room_port.text = str(port)
		_save_settings()
		var result: Error
		if button == _host_button:
			result = session.host_game(port)
		else:
			result = session.join_game(host, port)
		if result != OK:
			session.game.hud.show_toast("无法打开房间：" + error_string(result))
		else:
			if button == _join_button:
				session.game.hud.show_toast("正在连接 %s:%d ..." % [host, port])
			close_panel()
	_update_room_buttons()
