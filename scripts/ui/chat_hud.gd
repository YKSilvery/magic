class_name ChatHUD
extends Control

const _HudStyle = preload("res://scripts/ui/hud_legacy_style.gd")

signal message_submitted(text: String)
signal chat_opened()
signal chat_closed()

const MAX_MESSAGES := 50
const PASSIVE_VISIBLE_SEC := 8.5
const PASSIVE_FADE_SEC := 1.5
const ROW_BG_COLOR := Color(0.06, 0.09, 0.08, 0.62)
const ACTIVE_PANEL_BG := Color(0.06, 0.09, 0.08, 0.84)
const ACTIVE_PANEL_BORDER := Color(0.39, 0.47, 0.42, 0.88)

var _messages: Array[Dictionary] = []
var _is_open: bool = false

var _root_vbox: VBoxContainer
var _passive_box: VBoxContainer
var _active_panel: PanelContainer
var _history_scroll: ScrollContainer
var _history_box: VBoxContainer
var _input_edit: LineEdit
var _send_button: Button
var _row_style: StyleBoxTexture

func _ready() -> void:
	anchor_left = 0.0
	anchor_top = 1.0
	anchor_right = 0.0
	anchor_bottom = 1.0
	offset_left = 18.0
	offset_right = 438.0
	offset_bottom = -96.0
	offset_top = -360.0
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_HudStyle.apply_pixel_theme_overrides(self)
	_build_ui()

func _build_ui() -> void:
	_row_style = _HudStyle.make_chamfer_panel(1, 2, ROW_BG_COLOR, ROW_BG_COLOR, 6.0, 3.0)

	_root_vbox = VBoxContainer.new()
	_root_vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root_vbox.alignment = BoxContainer.ALIGNMENT_END
	_root_vbox.add_theme_constant_override("separation", 6)
	_root_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root_vbox)

	_passive_box = VBoxContainer.new()
	_passive_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_passive_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_passive_box.alignment = BoxContainer.ALIGNMENT_END
	_passive_box.add_theme_constant_override("separation", 3)
	_passive_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root_vbox.add_child(_passive_box)

	_active_panel = PanelContainer.new()
	_active_panel.visible = false
	_active_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_active_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_active_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_HudStyle.apply_chamfer_panel(_active_panel, 2, 2, ACTIVE_PANEL_BG, ACTIVE_PANEL_BORDER, 8.0, 8.0)
	_root_vbox.add_child(_active_panel)

	var active_vbox := VBoxContainer.new()
	active_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	active_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	active_vbox.add_theme_constant_override("separation", 6)
	_active_panel.add_child(active_vbox)

	_history_scroll = ScrollContainer.new()
	_history_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_history_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_history_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_history_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	active_vbox.add_child(_history_scroll)

	_history_box = VBoxContainer.new()
	_history_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_history_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_history_box.alignment = BoxContainer.ALIGNMENT_END
	_history_box.add_theme_constant_override("separation", 3)
	_history_scroll.add_child(_history_box)

	var input_row := HBoxContainer.new()
	input_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input_row.add_theme_constant_override("separation", 6)
	active_vbox.add_child(input_row)

	_input_edit = LineEdit.new()
	_input_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input_edit.custom_minimum_size = Vector2(0, 32)
	_input_edit.placeholder_text = "输入消息..."
	_input_edit.max_length = 160
	_input_edit.add_theme_font_size_override("font_size", 16)
	_input_edit.add_theme_stylebox_override("normal", _HudStyle.make_chamfer_panel(1, 2, _HudStyle.WELL, _HudStyle.LINE, 8.0, 4.0))
	_input_edit.add_theme_stylebox_override("focus", _HudStyle.make_chamfer_panel(1, 2, _HudStyle.INK, _HudStyle.MINT, 8.0, 4.0))
	_input_edit.add_theme_color_override("font_color", _HudStyle.CREAM)
	_input_edit.add_theme_color_override("font_placeholder_color", _HudStyle.MUTED)
	_input_edit.add_theme_color_override("caret_color", _HudStyle.CREAM)
	_input_edit.add_theme_color_override("selection_color", Color(_HudStyle.MINT, 0.45))
	_input_edit.add_theme_color_override("font_selected_color", _HudStyle.CREAM)
	_input_edit.text_submitted.connect(_on_text_submitted)
	input_row.add_child(_input_edit)

	_send_button = Button.new()
	_send_button.text = "发送"
	_send_button.custom_minimum_size = Vector2(64, 32)
	_send_button.add_theme_font_size_override("font_size", 16)
	_HudStyle.accent_button(_send_button)
	_send_button.pressed.connect(_submit_current_input)
	input_row.add_child(_send_button)

func open_chat() -> void:
	if _is_open:
		if _input_edit != null:
			_input_edit.grab_focus()
		return
	_is_open = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	if _passive_box != null:
		_passive_box.visible = false
	if _active_panel != null:
		_active_panel.visible = true
	if _input_edit != null:
		_input_edit.text = ""
		_input_edit.grab_focus()
	call_deferred("_scroll_history_to_bottom")
	chat_opened.emit()

func close_chat() -> void:
	if not _is_open:
		return
	_is_open = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _input_edit != null:
		_input_edit.text = ""
		_input_edit.release_focus()
	if _active_panel != null:
		_active_panel.visible = false
	if _passive_box != null:
		_passive_box.visible = true
	_update_passive_fade()
	chat_closed.emit()

func is_chat_open() -> bool:
	return _is_open

func add_message(sender_name: String, text: String, is_system: bool = false, sender_color: Color = Color("#78e692")) -> void:
	var now_sec := _now_sec()
	var entry := {
		"sender": sender_name,
		"text": text,
		"is_system": is_system,
		"color": sender_color,
		"created_at_sec": now_sec,
	}
	_messages.append(entry)
	while _messages.size() > MAX_MESSAGES:
		_messages.remove_at(0)

	if _history_box != null:
		var history_row := _create_message_row(entry)
		_history_box.add_child(history_row)
		while _history_box.get_child_count() > MAX_MESSAGES:
			var oldest := _history_box.get_child(0)
			_history_box.remove_child(oldest)
			oldest.queue_free()
		call_deferred("_scroll_history_to_bottom")

	if _passive_box != null:
		var passive_row := _create_message_row(entry)
		passive_row.set_meta("created_at_sec", now_sec)
		_passive_box.add_child(passive_row)
		while _passive_box.get_child_count() > MAX_MESSAGES:
			var oldest_p := _passive_box.get_child(0)
			_passive_box.remove_child(oldest_p)
			oldest_p.queue_free()

func _process(_delta: float) -> void:
	if not _is_open:
		_update_passive_fade()

func _input(event: InputEvent) -> void:
	if not _is_open:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE:
			close_chat()
			if get_viewport() != null:
				get_viewport().set_input_as_handled()

func _on_text_submitted(raw_text: String) -> void:
	var trimmed := raw_text.strip_edges()
	if not trimmed.is_empty():
		message_submitted.emit(trimmed)
	close_chat()

func _submit_current_input() -> void:
	if _input_edit == null:
		close_chat()
		return
	_on_text_submitted(_input_edit.text)

func _update_passive_fade() -> void:
	if _passive_box == null:
		return
	var now_sec := _now_sec()
	var fade_start := PASSIVE_VISIBLE_SEC - PASSIVE_FADE_SEC
	for child in _passive_box.get_children():
		var created_at := float(child.get_meta("created_at_sec", 0.0))
		var age := now_sec - created_at
		if age >= PASSIVE_VISIBLE_SEC:
			_passive_box.remove_child(child)
			child.queue_free()
		elif age > fade_start:
			var alpha := clampf((PASSIVE_VISIBLE_SEC - age) / PASSIVE_FADE_SEC, 0.0, 1.0)
			(child as CanvasItem).modulate.a = alpha
		else:
			(child as CanvasItem).modulate.a = 1.0

func _scroll_history_to_bottom() -> void:
	if _history_scroll == null:
		return
	var vbar := _history_scroll.get_v_scroll_bar()
	if vbar != null:
		_history_scroll.scroll_vertical = int(ceil(vbar.max_value))

func _create_message_row(entry: Dictionary) -> PanelContainer:
	var row := PanelContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_stylebox_override("panel", _row_style)

	var rtl := RichTextLabel.new()
	rtl.bbcode_enabled = true
	rtl.fit_content = true
	rtl.scroll_active = false
	rtl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rtl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rtl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rtl.add_theme_font_size_override("normal_font_size", 16)
	rtl.add_theme_color_override("default_color", _HudStyle.CREAM)
	rtl.text = _format_message_bbcode(entry)
	row.add_child(rtl)
	return row

func _format_message_bbcode(entry: Dictionary) -> String:
	var sender_name := String(entry.get("sender", ""))
	var text := String(entry.get("text", ""))
	var is_system := bool(entry.get("is_system", false))
	var sender_color: Color = entry.get("color", Color("#78e692"))
	if is_system:
		var body := _escape_bbcode(text)
		var prefix := ""
		if not text.begins_with("["):
			var tag := sender_name.strip_edges()
			if tag.is_empty():
				tag = "系统"
			prefix = "[%s] " % _escape_bbcode(tag)
		return "[color=#%s]%s%s[/color]" % [_HudStyle.GOLD.to_html(false), prefix, body]
	var trimmed_sender := sender_name.strip_edges()
	if trimmed_sender.is_empty():
		trimmed_sender = "玩家"
	var name_hex := _readable_sender_color(sender_color).to_html(false)
	var text_hex := _HudStyle.CREAM.to_html(false)
	return "[color=#%s]<%s>[/color][color=#%s]: %s[/color]" % [
		name_hex,
		_escape_bbcode(trimmed_sender),
		text_hex,
		_escape_bbcode(text),
	]

static func _readable_sender_color(col: Color) -> Color:
	var c := Color(col.r, col.g, col.b, 1.0)
	if c.v < 0.75:
		c.v = 0.75
	if c.s > 0.78:
		c.s = 0.78
	var lum := c.get_luminance()
	if lum < 0.45:
		c = c.lightened(clampf(0.45 - lum, 0.0, 0.65))
	return c

static func _escape_bbcode(s: String) -> String:
	return s.replace("[", "[lb]")

static func _now_sec() -> float:
	return float(Time.get_ticks_msec()) * 0.001
