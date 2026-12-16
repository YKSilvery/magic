class_name HoverTooltip
extends PanelContainer

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")

const PortalRuin := preload("res://scripts/world/portal_ruin.gd")

signal repair_requested(portal: PortalRuin)

var repair_target: PortalRuin
var _repair_button: Button
var _title_lbl: Label
var _body_lbl: Label
var _properties_lbl: Label
var _hint_lbl: Label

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

	_title_lbl = Label.new()
	_title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_lbl.add_theme_font_size_override("font_size", 18)
	_title_lbl.add_theme_color_override("font_color", _UIPanelStyle.TIP_TEXT)
	vbox.add_child(_title_lbl)

	_properties_lbl = Label.new()
	_properties_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_properties_lbl.add_theme_font_size_override("font_size", 16)
	_properties_lbl.add_theme_color_override("font_color", _UIPanelStyle.TIP_SOFT)
	_properties_lbl.hide()
	vbox.add_child(_properties_lbl)

	_body_lbl = Label.new()
	_body_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body_lbl.add_theme_font_size_override("font_size", 16)
	_body_lbl.add_theme_color_override("font_color", _UIPanelStyle.TIP_TEXT)
	_body_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body_lbl.custom_minimum_size = Vector2(268, 0)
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

func show_repair_offer(portal: PortalRuin, inventory: Inventory, cursor: Vector2) -> void:
	if _pinned:
		unpin()
	var new_offer := not visible or repair_target != portal
	repair_target = portal
	_title_lbl.text = "破损传送门"
	_title_lbl.add_theme_color_override("font_color", _title_color(Color("#b4b89e")))
	_body_lbl.text = "金属矿物  %d / %d\n纯跃迁燃料  %s / %s（容器内）" % [
		inventory.portal_repair_metal_count(), Inventory.PORTAL_METAL_COST,
		ItemInstance.format_units(inventory.get_total_fuel_units()), ItemInstance.format_units(Inventory.PORTAL_FUEL_COST)]
	_body_lbl.show()
	_hint_lbl.hide()
	_properties_lbl.hide()
	_repair_button.show()
	_repair_button.disabled = not inventory.can_pay_portal_repair()
	mouse_filter = Control.MOUSE_FILTER_STOP
	show()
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
	_pinned_pos = _clamp_pos_to_viewport(_pinned_pos)
	position = _pinned_pos

func unpin() -> void:
	_pinned = false
	_pinned_info.clear()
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
	_pinned_info = info.duplicate(true)
	_last_info = _pinned_info
	_apply_info(_pinned_info, true, true)
	visible = true
	position = _pinned_pos

func show_info(info: Dictionary, detailed: bool, screen_pos: Vector2, target: Object = null) -> void:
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

	_last_info = info.duplicate(true)
	_last_target = weakref(target) if target != null else null
	_apply_info(info, detailed, false)
	visible = true
	_position_at_cursor(screen_pos)

func _apply_info(info: Dictionary, detailed: bool, pinned: bool) -> void:
	var title := String(info.get("title", ""))
	var body := String(info.get("body", ""))
	var accent: Color = info.get("accent", Color(0.92, 0.96, 1.0))

	_title_lbl.text = title
	_title_lbl.add_theme_color_override("font_color", _title_color(accent))
	var entries: Array = info.get("property_entries", [])
	_properties_lbl.visible = not entries.is_empty()
	if _properties_lbl.visible:
		var parts := PackedStringArray()
		for entry in entries:
			parts.append("%s %s" % [entry.label, entry.value_text])
		_properties_lbl.text = "   ·   ".join(parts)
	if detailed and not body.is_empty():
		_body_lbl.text = body
		_body_lbl.visible = true
	else:
		_body_lbl.text = ""
		_body_lbl.visible = false
	if body.is_empty() or not entries.is_empty():
		_hint_lbl.visible = false
	else:
		_hint_lbl.visible = true
		if pinned:
			_hint_lbl.text = "[松开 Shift 收起 · 已固定]"
		elif detailed:
			_hint_lbl.text = "[松开 Shift 收起]" if Input.is_key_pressed(KEY_SHIFT) else "[按住 Shift 固定]"
		else:
			_hint_lbl.text = "[按住 Shift 查看详情]"

# Keep the caller's accent hue but pull it toward paper so it stays legible on the slate card.
func _title_color(accent: Color) -> Color:
	return accent.lerp(_UIPanelStyle.TIP_TEXT, 0.5)

func _position_at_cursor(screen_pos: Vector2) -> void:
	reset_size()

	# Position near cursor and clamp inside native viewport bounds
	var vp_size := get_viewport_rect().size
	var pos := screen_pos + Vector2(12, 14)
	var sz := get_combined_minimum_size()
	if vp_size.x > 0.0 and pos.x + sz.x + 12.0 > vp_size.x:
		pos.x = screen_pos.x - sz.x - 14.0
	if vp_size.y > 0.0 and pos.y + sz.y + 12.0 > vp_size.y:
		pos.y = screen_pos.y - sz.y - 14.0
	position = Vector2(maxf(8.0, pos.x), maxf(8.0, pos.y))

func _clamp_pos_to_viewport(pos: Vector2) -> Vector2:
	reset_size()
	var vp_size := get_viewport_rect().size
	if vp_size.x <= 0.0 or vp_size.y <= 0.0:
		return pos
	var sz := get_combined_minimum_size()
	return Vector2(
		clampf(pos.x, 8.0, maxf(8.0, vp_size.x - sz.x - 12.0)),
		clampf(pos.y, 8.0, maxf(8.0, vp_size.y - sz.y - 12.0))
	)

func _clear_repair_offer() -> void:
	repair_target = null
	_repair_button.hide()
	_hint_lbl.show()
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func hide_tooltip(force: bool = false) -> void:
	if _pinned and not force:
		return
	unpin()
	_clear_repair_offer()
	_last_info.clear()
	_last_target = null
	visible = false
