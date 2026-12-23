class_name HoverTooltip
extends PanelContainer

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")
const Terms = preload("res://scripts/ui/term_database.gd")
const TermCards = preload("res://scripts/ui/term_cards.gd")

const PortalRuin := preload("res://scripts/world/portal_ruin.gd")

signal repair_requested(portal: PortalRuin)

var repair_target: PortalRuin
var _repair_button: Button
var _title_lbl: RichTextLabel
var _body_lbl: RichTextLabel
var _properties_lbl: RichTextLabel
var _hint_lbl: Label
var _notes := TermCards.new()
var _render_key: Array = []
var _bounds := Rect2()

var _last_info: Dictionary = {}
var _last_target: WeakRef = null
var _pinned: bool = false
var _pinned_info: Dictionary = {}
var _pinned_target: WeakRef = null
var _pinned_pos: Vector2 = Vector2.ZERO

func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 100
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	# Dark slate card with paper text so it reads over the paper panels and the 3D world.
	_UIPanelStyle.apply_chamfer_panel(self, 2, 2, _UIPanelStyle.TIP_BG, _UIPanelStyle.TIP_BG, 10, 6)

	var vbox := VBoxContainer.new()
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 3)
	add_child(vbox)

	_title_lbl = rich_label(18, _UIPanelStyle.TIP_TEXT)
	vbox.add_child(_title_lbl)
	_properties_lbl = rich_label(16, _UIPanelStyle.TIP_SOFT)
	_properties_lbl.hide()
	vbox.add_child(_properties_lbl)

	_body_lbl = rich_label(16, _UIPanelStyle.TIP_TEXT)
	vbox.add_child(_body_lbl)

	_hint_lbl = Label.new()
	_hint_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_lbl.add_theme_font_size_override("font_size", 14)
	_hint_lbl.add_theme_color_override("font_color", _UIPanelStyle.TIP_SOFT)
	vbox.add_child(_hint_lbl)

	_repair_button = Button.new()
	_repair_button.text = "修复"
	_UIPanelStyle.accent_button(_repair_button)
	_repair_button.pressed.connect(func(): repair_requested.emit(repair_target))
	_repair_button.hide()
	vbox.add_child(_repair_button)
	add_child(_notes)

static func rich_label(font_size: int, color: Color) -> RichTextLabel:
	var label := RichTextLabel.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.bbcode_enabled = true
	label.fit_content = true
	label.scroll_active = false
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("normal_font_size", font_size)
	label.add_theme_color_override("default_color", color)
	label.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	return label

func show_repair_offer(portal: PortalRuin, inventory: Inventory, cursor: Vector2) -> void:
	if _pinned:
		unpin()
	var new_offer := not visible or repair_target != portal
	repair_target = portal
	var body := "金属矿物  %d / %d\n纯跃迁燃料  %s / %s（容器内）" % [
		inventory.portal_repair_metal_count(), Inventory.PORTAL_METAL_COST,
		ItemInstance.format_units(inventory.get_total_fuel_units()), ItemInstance.format_units(Inventory.PORTAL_FUEL_COST)]
	_repair_button.show()
	_repair_button.disabled = not inventory.can_pay_portal_repair()
	mouse_filter = Control.MOUSE_FILTER_STOP
	show()
	_apply_info({"title": "破损传送门", "accent": Color("#b4b89e"), "body": body}, true, false)
	if new_offer:
		_position_at_cursor(cursor)

func is_pinned() -> bool:
	return _pinned

func get_pinned_target() -> Object:
	if not _pinned or _pinned_target == null:
		return null
	var ref: Object = _pinned_target.get_ref()
	return ref if is_instance_valid(ref) else null

func get_pinned_info() -> Dictionary:
	return _pinned_info

func pin_current(target: Object = null) -> void:
	if repair_target != null:
		return
	if _pinned:
		if target != null and (_pinned_target == null or not is_instance_valid(_pinned_target.get_ref())):
			_pinned_target = weakref(target)
		return
	if not visible or _last_info.is_empty():
		return
	_pinned = true
	_pinned_info = _last_info.duplicate(true)
	_pinned_target = weakref(target) if target != null else _last_target
	_pinned_pos = position
	_apply_info(_pinned_info, true, true)
	visible = true
	_pinned_pos = _place(_pinned_pos, Vector2(-100, -100))
	position = _pinned_pos

func unpin() -> void:
	_pinned = false
	_pinned_info = {}
	_pinned_target = null
	_pinned_pos = Vector2.ZERO

func clear_pin() -> void:
	unpin()

func update_pinned_info(info: Dictionary) -> void:
	if not _pinned:
		return
	var title := String(info.get("title", ""))
	if title.is_empty():
		return
	if info == _pinned_info and _bounds == get_viewport_rect().grow(-8):
		return
	_pinned_info = info.duplicate(true)
	_last_info = _pinned_info
	_apply_info(_pinned_info, true, true)
	visible = true
	_pinned_pos = _place(_pinned_pos, Vector2(-100, -100))
	position = _pinned_pos

func show_info(info: Dictionary, detailed: bool, screen_pos: Vector2, target: Object = null, bounds := Rect2()) -> void:
	if _pinned:
		# Keep the pinned box frozen in place and preserve its pinned content.
		visible = true
		position = _pinned_pos
		return
	_clear_repair_offer()
	var title := String(info.get("title", ""))
	if title.is_empty():
		hide_tooltip()
		return

	if _last_info != info:
		_last_info = info.duplicate(true)
	_last_target = weakref(target) if target != null else null
	visible = true
	_apply_info(info, detailed, false, bounds)
	_position_at_cursor(screen_pos)

func _apply_info(info: Dictionary, detailed: bool, pinned: bool, bounds := Rect2()) -> void:
	_bounds = get_viewport_rect().grow(-8)
	if _bounds.intersects(bounds):
		_bounds = _bounds.intersection(bounds)
	# Callers refresh every frame, even while only the pointer is moving.
	# Some panels always show the full body. Only Shift expands the glossary.
	var shift_held := Input.is_key_pressed(KEY_SHIFT)
	var key := [info, detailed, pinned, _bounds, _repair_button.visible, _last_target != null, shift_held]
	if key == _render_key:
		return
	_render_key = key.duplicate(true)
	var title := String(info.get("title", ""))
	var full := String(info.get("body", ""))
	var body := full if detailed else String(info.get("summary", ""))
	var accent: Color = info.get("accent", Color(0.92, 0.96, 1.0))
	var ids := []
	_title_lbl.text = Terms.highlight(title, ids)
	_title_lbl.add_theme_color_override("default_color", _title_color(accent))
	var entries: Array = info.get("property_entries", [])
	if not detailed:
		entries = info.get("summary_entries", entries)
	var width := minf(338.0, maxf(210, _bounds.size.x - 20))
	_properties_lbl.visible = not entries.is_empty()
	_properties_lbl.text = Terms.highlight(_property_lines(entries, width), ids)
	# Legacy world actors supply only a body. Show it as soon as it explains
	# a mechanic, but keep the compact name-only view for ordinary scenery.
	if not detailed and not info.has("summary") and not full.is_empty():
		var body_ids := []
		var formatted := Terms.highlight(full, body_ids)
		if not body_ids.is_empty():
			body = full
			for id in body_ids:
				if id not in ids:
					ids.append(id)
		_body_lbl.text = formatted if not body.is_empty() else ""
	else:
		_body_lbl.text = Terms.highlight(body, ids)
	_body_lbl.visible = not body.is_empty()
	var has_details := not full.is_empty() and (not detailed or _last_target != null or pinned or (shift_held and info.has("summary")))
	_hint_lbl.visible = not _repair_button.visible and (has_details or not ids.is_empty())
	if _hint_lbl.visible:
		if pinned:
			_hint_lbl.text = "[松开 Shift 收起 · 已固定]"
		elif shift_held:
			_hint_lbl.text = "[松开 Shift 收起]"
		elif detailed and _last_target != null:
			_hint_lbl.text = "[按住 Shift 固定并查看词条]" if not ids.is_empty() else "[按住 Shift 固定]"
		elif detailed or full.is_empty():
			_hint_lbl.text = "[按住 Shift 查看词条]"
		else:
			_hint_lbl.text = "[按住 Shift 查看详情]"
	if body.is_empty() and entries.is_empty():
		var font := _title_lbl.get_theme_font("normal_font")
		width = minf(width, ceilf(font.get_multiline_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x) + 2)
	for label: RichTextLabel in [_title_lbl, _properties_lbl, _body_lbl]:
		label.custom_minimum_size = Vector2(width, 0)
		label.size = Vector2(width, 0)
		label.custom_minimum_size.y = label.get_content_height()
	reset_size()
	# The shock card already explains paralysis. Keep both words highlighted.
	if "shock" in ids:
		ids.erase("paralyze")
	var fit := _notes.set_terms(ids if shift_held else [], _bounds.size, size)
	scale = Vector2.ONE * fit

# Wrap between properties, never between a channel name and its value. Distilled
# liquids can have much wider values than a standard two-digit percentage.
func _property_lines(entries: Array, width: float) -> String:
	if entries.is_empty():
		return ""
	var font := _properties_lbl.get_theme_font("normal_font")
	var font_size := _properties_lbl.get_theme_font_size("normal_font_size")
	var lines := PackedStringArray(["浓度"])
	var line := ""
	for entry in entries:
		var part := "%s %s" % [entry.label, entry.value_text]
		var next := part if line.is_empty() else line + "  ·  " + part
		if not line.is_empty() and font.get_string_size(next, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > width - 2:
			lines.append(line)
			line = part
		else:
			line = next
	lines.append(line)
	return "\n".join(lines)

# Keep the caller's accent hue but pull it toward paper so it stays legible on the slate card.
func _title_color(accent: Color) -> Color:
	return accent.lerp(_UIPanelStyle.TIP_TEXT, 0.5)

func _position_at_cursor(screen_pos: Vector2) -> void:
	var pos := screen_pos + Vector2(12, 14)
	var sz := size * scale
	if screen_pos.y >= _bounds.end.y:
		# The inspected control is below the available area (e.g. the hotbar).
		position = _place(Vector2(screen_pos.x - sz.x * 0.5, _bounds.end.y - sz.y), screen_pos)
		return
	if pos.x + sz.x > _bounds.end.x:
		pos.x = screen_pos.x - sz.x - 14.0
	if pos.y + sz.y > _bounds.end.y:
		pos.y = screen_pos.y - sz.y - 14.0
	position = _place(pos, screen_pos)

func _place(pos: Vector2, cursor: Vector2) -> Vector2:
	var bounds := Rect2(_bounds.position / scale, _bounds.size / scale)
	return _notes.place(pos / scale, size, bounds, cursor / scale) * scale

func _clear_repair_offer() -> void:
	repair_target = null
	_repair_button.hide()
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func hide_tooltip(force: bool = false) -> void:
	if _pinned and not force:
		return
	unpin()
	_clear_repair_offer()
	_last_info.clear()
	_last_target = null
	visible = false
