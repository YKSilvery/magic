class_name EscMenu
extends PanelContainer

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")

signal closed()
signal restart_requested()
signal settings_changed()

const SETTINGS_PATH := "user://settings.cfg"

var audio_synth: AudioSynth
var camera_rig: CameraRig

var master_volume: float = 0.8
var sfx_muted: bool = false
var fullscreen_enabled: bool = true
var camera_rotate_mult: float = 1.0
var always_detailed_tooltip: bool = false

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
	custom_minimum_size = Vector2(760, 620)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	_UIPanelStyle.apply_chamfer_panel(self, 5, 4, Color(0.08, 0.10, 0.14, 0.94), Color(1.0, 1.0, 1.0, 0.96), 0.0, 0.0)
	_build_ui()
	_load_settings()

func setup(p_audio: AudioSynth, p_cam: CameraRig) -> void:
	audio_synth = p_audio
	camera_rig = p_cam
	_apply_settings(false)
	_sync_ui_from_state()

func open_panel() -> void:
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

func _build_ui() -> void:
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 24)
	margin.add_theme_constant_override("margin_right", 24)
	margin.add_theme_constant_override("margin_top", 20)
	margin.add_theme_constant_override("margin_bottom", 20)
	add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 16)
	margin.add_child(vbox)

	# Header
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	vbox.add_child(header)

	var title := Label.new()
	title.text = "系统菜单 / 基础设置 (Esc)"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 36)
	header.add_child(title)

	var close_btn := Button.new()
	close_btn.text = "返回"
	close_btn.custom_minimum_size = Vector2(116, 48)
	close_btn.add_theme_font_size_override("font_size", 23)
	close_btn.pressed.connect(close_panel)
	header.add_child(close_btn)

	vbox.add_child(HSeparator.new())

	# 1. Master Volume
	var vol_row := HBoxContainer.new()
	vol_row.add_theme_constant_override("separation", 14)
	vbox.add_child(vol_row)

	var vol_lbl := Label.new()
	vol_lbl.text = "主音量"
	vol_lbl.custom_minimum_size = Vector2(180, 0)
	vol_lbl.add_theme_font_size_override("font_size", 23)
	vol_row.add_child(vol_lbl)

	_vol_slider = HSlider.new()
	_vol_slider.min_value = 0.0
	_vol_slider.max_value = 100.0
	_vol_slider.step = 5.0
	_vol_slider.value = master_volume * 100.0
	_vol_slider.custom_minimum_size = Vector2(0, 44)
	_vol_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_vol_slider.value_changed.connect(_on_volume_changed)
	vol_row.add_child(_vol_slider)

	_vol_val_lbl = Label.new()
	_vol_val_lbl.text = "80%"
	_vol_val_lbl.custom_minimum_size = Vector2(68, 0)
	_vol_val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_vol_val_lbl.add_theme_font_size_override("font_size", 23)
	vol_row.add_child(_vol_val_lbl)

	# 2. Mute Toggle
	var mute_row := HBoxContainer.new()
	mute_row.add_theme_constant_override("separation", 14)
	vbox.add_child(mute_row)

	var mute_lbl := Label.new()
	mute_lbl.text = "静音所有音效"
	mute_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mute_lbl.add_theme_font_size_override("font_size", 23)
	mute_row.add_child(mute_lbl)

	_mute_chk = CheckButton.new()
	_mute_chk.text = "关"
	_mute_chk.custom_minimum_size = Vector2(110, 46)
	_mute_chk.add_theme_font_size_override("font_size", 22)
	_mute_chk.toggled.connect(_on_mute_toggled)
	mute_row.add_child(_mute_chk)

	# 3. Display Mode
	var disp_row := HBoxContainer.new()
	disp_row.add_theme_constant_override("separation", 14)
	vbox.add_child(disp_row)

	var disp_lbl := Label.new()
	disp_lbl.text = "显示模式"
	disp_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	disp_lbl.add_theme_font_size_override("font_size", 23)
	disp_row.add_child(disp_lbl)

	_display_opt = OptionButton.new()
	_display_opt.add_item("窗口模式", 0)
	_display_opt.add_item("全屏模式", 1)
	_display_opt.custom_minimum_size = Vector2(210, 46)
	_display_opt.add_theme_font_size_override("font_size", 22)
	_display_opt.item_selected.connect(_on_display_selected)
	disp_row.add_child(_display_opt)

	# 4. Camera Rotation Speed
	var cam_row := HBoxContainer.new()
	cam_row.add_theme_constant_override("separation", 14)
	vbox.add_child(cam_row)

	var cam_lbl := Label.new()
	cam_lbl.text = "镜头旋转速度"
	cam_lbl.custom_minimum_size = Vector2(180, 0)
	cam_lbl.add_theme_font_size_override("font_size", 23)
	cam_row.add_child(cam_lbl)

	_cam_slider = HSlider.new()
	_cam_slider.min_value = 0.5
	_cam_slider.max_value = 2.0
	_cam_slider.step = 0.1
	_cam_slider.value = camera_rotate_mult
	_cam_slider.custom_minimum_size = Vector2(0, 44)
	_cam_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cam_slider.value_changed.connect(_on_cam_speed_changed)
	cam_row.add_child(_cam_slider)

	_cam_val_lbl = Label.new()
	_cam_val_lbl.text = "1.0×"
	_cam_val_lbl.custom_minimum_size = Vector2(68, 0)
	_cam_val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_cam_val_lbl.add_theme_font_size_override("font_size", 23)
	cam_row.add_child(_cam_val_lbl)

	# 5. Always Detailed Tooltip
	var det_row := HBoxContainer.new()
	det_row.add_theme_constant_override("separation", 14)
	vbox.add_child(det_row)

	var det_lbl := Label.new()
	det_lbl.text = "默认展开悬浮详情"
	det_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	det_lbl.add_theme_font_size_override("font_size", 23)
	det_row.add_child(det_lbl)

	_detail_chk = CheckButton.new()
	_detail_chk.text = "关"
	_detail_chk.custom_minimum_size = Vector2(110, 46)
	_detail_chk.add_theme_font_size_override("font_size", 22)
	_detail_chk.toggled.connect(_on_detail_toggled)
	det_row.add_child(_detail_chk)

	vbox.add_child(HSeparator.new())

	# Action Buttons
	var btn_box := VBoxContainer.new()
	btn_box.add_theme_constant_override("separation", 12)
	vbox.add_child(btn_box)

	var resume_btn := Button.new()
	resume_btn.text = "继续游戏 (Esc)"
	resume_btn.custom_minimum_size = Vector2(0, 52)
	resume_btn.add_theme_font_size_override("font_size", 24)
	resume_btn.pressed.connect(close_panel)
	btn_box.add_child(resume_btn)

	var sub_row := HBoxContainer.new()
	sub_row.add_theme_constant_override("separation", 12)
	btn_box.add_child(sub_row)

	var restart_btn := Button.new()
	restart_btn.text = "重新开始本局"
	restart_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	restart_btn.custom_minimum_size = Vector2(0, 48)
	restart_btn.add_theme_font_size_override("font_size", 23)
	restart_btn.pressed.connect(func():
		close_panel()
		restart_requested.emit()
	)
	sub_row.add_child(restart_btn)

	var quit_btn := Button.new()
	quit_btn.text = "退出游戏"
	quit_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	quit_btn.custom_minimum_size = Vector2(0, 48)
	quit_btn.add_theme_font_size_override("font_size", 23)
	quit_btn.pressed.connect(func():
		_save_settings()
		get_tree().quit()
	)
	sub_row.add_child(quit_btn)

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
