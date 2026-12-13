class_name TutorialDialog
extends PanelContainer

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")

signal typing_finished()
signal exit_requested()
signal dismissed()

var dialog_width: float = 372.0:
	set(value):
		dialog_width = maxf(200.0, value)
		_sync_width_constraints()
		_request_resize()

var chars_per_sec: float = 44.0

var show_close_button: bool = false:
	set(value):
		show_close_button = value
		if _close_btn != null:
			_close_btn.visible = value
			_request_resize()

var show_tail: bool = true:
	set(value):
		if show_tail == value:
			return
		show_tail = value
		queue_redraw()

var _vbox: VBoxContainer
var _header_row: HBoxContainer
var _badge_lbl: Label
var _title_lbl: Label
var _close_btn: Button
var _accent_bar: ColorRect
var _body_lbl: Label
var _checkpoints_box: VBoxContainer
var _actions_row: HBoxContainer
var _exit_btn: Button

var _current_accent: Color = _UIPanelStyle.MINT
var _is_alert_mode: bool = false

var _full_text: String = ""
var _revealed_chars: int = 0
var _char_accum: float = 0.0
var _typing: bool = false

var _auto_dismiss_pending: bool = false
var _auto_dismiss_remaining: float = 0.0

var _checkpoint_items: Array[Dictionary] = []
var _checkpoint_map: Dictionary = {}

func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 95
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	_UIPanelStyle.apply_chamfer_panel(self, 2, 2, _UIPanelStyle.TIP_BG, _UIPanelStyle.TIP_BG, 14, 10)

	_vbox = VBoxContainer.new()
	_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vbox.add_theme_constant_override("separation", 8)
	add_child(_vbox)

	# Header row: badge + title + optional close button.
	_header_row = HBoxContainer.new()
	_header_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_header_row.add_theme_constant_override("separation", 8)
	_header_row.alignment = BoxContainer.ALIGNMENT_BEGIN
	_vbox.add_child(_header_row)

	_badge_lbl = Label.new()
	_badge_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_badge_lbl.add_theme_font_size_override("font_size", 13)
	_badge_lbl.add_theme_color_override("font_color", _UIPanelStyle.MINT)
	_badge_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_badge_lbl.visible = false
	_header_row.add_child(_badge_lbl)

	_title_lbl = Label.new()
	_title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_lbl.add_theme_font_size_override("font_size", 18)
	_title_lbl.add_theme_color_override("font_color", _UIPanelStyle.TIP_TEXT)
	_title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_header_row.add_child(_title_lbl)

	_close_btn = Button.new()
	_close_btn.mouse_filter = Control.MOUSE_FILTER_STOP
	_close_btn.text = "×"
	_close_btn.focus_mode = Control.FOCUS_NONE
	_close_btn.custom_minimum_size = Vector2(26, 26)
	_close_btn.add_theme_font_size_override("font_size", 15)
	_close_btn.visible = show_close_button
	_close_btn.pressed.connect(_on_close_pressed)
	_header_row.add_child(_close_btn)

	# Thin colored accent separator bar.
	_accent_bar = ColorRect.new()
	_accent_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_accent_bar.custom_minimum_size = Vector2(0.0, 2.0)
	_accent_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_accent_bar.color = _UIPanelStyle.MINT
	_vbox.add_child(_accent_bar)

	# Typewriter body label (auto-wrap, auto-grow height via substr updates).
	_body_lbl = Label.new()
	_body_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body_lbl.add_theme_font_size_override("font_size", 16)
	_body_lbl.add_theme_color_override("font_color", _UIPanelStyle.TIP_TEXT)
	_vbox.add_child(_body_lbl)

	# Checkpoints list (hidden when empty).
	_checkpoints_box = VBoxContainer.new()
	_checkpoints_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_checkpoints_box.add_theme_constant_override("separation", 4)
	_checkpoints_box.visible = false
	_vbox.add_child(_checkpoints_box)

	# Footer action button row (hidden unless completion/exit button is shown).
	_actions_row = HBoxContainer.new()
	_actions_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_actions_row.add_theme_constant_override("separation", 6)
	_actions_row.alignment = BoxContainer.ALIGNMENT_END
	_actions_row.visible = false
	_vbox.add_child(_actions_row)

	_exit_btn = Button.new()
	_exit_btn.mouse_filter = Control.MOUSE_FILTER_STOP
	_exit_btn.text = "完成并返回准备空间"
	_exit_btn.focus_mode = Control.FOCUS_NONE
	_exit_btn.add_theme_font_size_override("font_size", 14)
	_exit_btn.visible = false
	_exit_btn.pressed.connect(func(): exit_requested.emit())
	_actions_row.add_child(_exit_btn)

	_sync_width_constraints()
	_request_resize()

func _draw() -> void:
	if not show_tail or size.x < 24.0 or size.y <= 0.0:
		return
	var cx := roundf(size.x * 0.5)
	var by := size.y
	# Pixel-stepped downward speech-bubble pointer (14px wide x 8px tall + 2px accent tip).
	draw_rect(Rect2(cx - 7.0, by - 1.0, 14.0, 3.0), _UIPanelStyle.TIP_BG)
	draw_rect(Rect2(cx - 5.0, by + 2.0, 10.0, 2.0), _UIPanelStyle.TIP_BG)
	draw_rect(Rect2(cx - 3.0, by + 4.0, 6.0, 2.0), _UIPanelStyle.TIP_BG)
	draw_rect(Rect2(cx - 1.0, by + 6.0, 2.0, 2.0), _current_accent)

func _process(delta: float) -> void:
	if not visible:
		return
	if _typing:
		_char_accum += delta * maxf(1.0, chars_per_sec)
		var next_chars := mini(_full_text.length(), int(_char_accum))
		if next_chars > _revealed_chars:
			_revealed_chars = next_chars
			_body_lbl.text = _full_text.substr(0, _revealed_chars)
			_request_resize()
		if _revealed_chars >= _full_text.length():
			_typing = false
			typing_finished.emit()
	elif _auto_dismiss_pending:
		_auto_dismiss_remaining -= delta
		if _auto_dismiss_remaining <= 0.0:
			_auto_dismiss_pending = false
			hide()
			dismissed.emit()

func _on_close_pressed() -> void:
	if _is_alert_mode:
		_auto_dismiss_pending = false
		_auto_dismiss_remaining = 0.0
		hide()
		dismissed.emit()
	else:
		exit_requested.emit()

func is_typing() -> bool:
	return _typing

func finish_typing() -> void:
	if not _typing:
		return
	_typing = false
	_revealed_chars = _full_text.length()
	_char_accum = float(_revealed_chars)
	if _body_lbl != null:
		_body_lbl.text = _full_text
	_request_resize()
	typing_finished.emit()

func show_message(title: String, body: String, badge: String = "", accent: Color = _UIPanelStyle.MINT, instant: bool = false) -> void:
	_is_alert_mode = false
	_auto_dismiss_pending = false
	_auto_dismiss_remaining = 0.0
	_apply_header(title, badge, accent)
	_sync_width_constraints()

	_full_text = body
	if instant or body.is_empty():
		_revealed_chars = body.length()
		_char_accum = float(_revealed_chars)
		_typing = false
		_body_lbl.text = body
		_body_lbl.visible = not body.is_empty()
	else:
		_revealed_chars = 0
		_char_accum = 0.0
		_typing = true
		_body_lbl.text = ""
		_body_lbl.visible = true

	visible = true
	_request_resize()

func show_alert(title: String, body: String, badge: String = "补给提示", accent: Color = _UIPanelStyle.HAZARD, auto_dismiss_sec: float = 6.5) -> void:
	set_checkpoints([])
	set_footer_button(false)
	show_close_button = true
	show_message(title, body, badge, accent, false)
	_is_alert_mode = true
	_auto_dismiss_pending = auto_dismiss_sec > 0.0
	_auto_dismiss_remaining = maxf(0.0, auto_dismiss_sec)

func set_checkpoints(items: Array) -> void:
	_checkpoint_items.clear()
	_checkpoint_map.clear()
	if _checkpoints_box == null:
		return
	for child in _checkpoints_box.get_children():
		child.queue_free()

	var content_w := _content_width()
	for raw in items:
		if not (raw is Dictionary):
			continue
		var d := raw as Dictionary
		var cid := String(d.get("id", ""))
		var label_text := String(d.get("label", ""))
		var done := bool(d.get("done", false))
		var row := Label.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.custom_minimum_size = Vector2(content_w, 0.0)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_theme_font_size_override("font_size", 14)
		_style_checkpoint_label(row, label_text, done)
		_checkpoints_box.add_child(row)
		var entry := {
			"id": cid,
			"label": label_text,
			"done": done,
			"node": row,
		}
		_checkpoint_items.append(entry)
		if not cid.is_empty():
			_checkpoint_map[cid] = entry

	_checkpoints_box.visible = not _checkpoint_items.is_empty()
	_request_resize()

func update_checkpoint(id: String, done: bool) -> void:
	if not _checkpoint_map.has(id):
		return
	var entry: Dictionary = _checkpoint_map[id]
	entry["done"] = done
	var row := entry.get("node") as Label
	if is_instance_valid(row):
		_style_checkpoint_label(row, String(entry.get("label", "")), done)
	_request_resize()

func are_all_checkpoints_done() -> bool:
	for entry in _checkpoint_items:
		if not bool(entry.get("done", false)):
			return false
	return true

func set_footer_button(visible_flag: bool, label: String = "完成并返回准备空间", highlighted: bool = true) -> void:
	if _actions_row == null or _exit_btn == null:
		return
	_exit_btn.text = label
	_exit_btn.visible = visible_flag
	if highlighted:
		_UIPanelStyle.accent_button(_exit_btn)
	else:
		_reset_button_style(_exit_btn)
	_actions_row.visible = visible_flag
	_request_resize()

func _apply_header(title: String, badge: String, accent: Color) -> void:
	_current_accent = accent
	if _badge_lbl != null:
		_badge_lbl.text = badge
		_badge_lbl.visible = not badge.is_empty()
		_badge_lbl.add_theme_color_override("font_color", accent)
	if _title_lbl != null:
		_title_lbl.text = title
		_title_lbl.add_theme_color_override("font_color", accent.lerp(_UIPanelStyle.TIP_TEXT, 0.45))
	if _accent_bar != null:
		_accent_bar.color = accent
	queue_redraw()

func _style_checkpoint_label(row: Label, label_text: String, done: bool) -> void:
	row.text = ("✓ " if done else "○ ") + label_text
	row.add_theme_color_override("font_color", _UIPanelStyle.MINT if done else _UIPanelStyle.TIP_SOFT)

func _reset_button_style(btn: Button) -> void:
	for key in ["normal", "hover", "pressed", "focus"]:
		if btn.has_theme_stylebox_override(key):
			btn.remove_theme_stylebox_override(key)
	for key in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		if btn.has_theme_color_override(key):
			btn.remove_theme_color_override(key)

func _content_width() -> float:
	return maxf(120.0, dialog_width - 28.0)

func _sync_width_constraints() -> void:
	var content_w := _content_width()
	if _body_lbl != null:
		_body_lbl.custom_minimum_size = Vector2(content_w, 0.0)
	for entry in _checkpoint_items:
		var row := entry.get("node") as Label
		if is_instance_valid(row):
			row.custom_minimum_size = Vector2(content_w, 0.0)

func _request_resize() -> void:
	reset_size()
	call_deferred("reset_size")
	queue_redraw()
