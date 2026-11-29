class_name HoverTooltip
extends PanelContainer

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")

const PortalRuin := preload("res://scripts/world/portal_ruin.gd")

signal repair_requested(portal: PortalRuin)

var repair_target: PortalRuin
var _repair_button: Button
var _title_lbl: Label
var _body_lbl: Label
var _hint_lbl: Label

func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 100
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	_UIPanelStyle.apply_chamfer_panel(self, 3, 2, Color("#1c2b29ed"), _UIPanelStyle.MUTED, 9, 6)

	var vbox := VBoxContainer.new()
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 3)
	add_child(vbox)

	_title_lbl = Label.new()
	_title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_lbl.add_theme_font_size_override("font_size", 18)
	vbox.add_child(_title_lbl)

	_body_lbl = Label.new()
	_body_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body_lbl.add_theme_font_size_override("font_size", 16)
	_body_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body_lbl.custom_minimum_size = Vector2(268, 0)
	vbox.add_child(_body_lbl)

	_hint_lbl = Label.new()
	_hint_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_lbl.add_theme_font_size_override("font_size", 14)
	_hint_lbl.add_theme_color_override("font_color", Color(0.75, 0.82, 0.90))
	vbox.add_child(_hint_lbl)

	_repair_button = Button.new()
	_repair_button.text = "修复"
	_UIPanelStyle.accent_button(_repair_button)
	_repair_button.pressed.connect(func(): repair_requested.emit(repair_target))
	_repair_button.hide()
	vbox.add_child(_repair_button)

func show_repair_offer(portal: PortalRuin, inventory: Inventory, cursor: Vector2) -> void:
	var new_offer := not visible or repair_target != portal
	repair_target = portal
	_title_lbl.text = "破损传送门"
	_title_lbl.add_theme_color_override("font_color", Color("#b4b89e"))
	_body_lbl.text = "金属矿物  %d / %d\n纯跃迁燃料  %s / %s（容器内）" % [
		inventory.portal_repair_metal_count(), Inventory.PORTAL_METAL_COST,
		ItemInstance.format_units(inventory.get_total_fuel_units()), ItemInstance.format_units(Inventory.PORTAL_FUEL_COST)]
	_body_lbl.show()
	_hint_lbl.hide()
	_repair_button.show()
	_repair_button.disabled = not inventory.can_pay_portal_repair()
	mouse_filter = Control.MOUSE_FILTER_STOP
	show()
	if new_offer:
		_position_at_cursor(cursor)

func show_info(info: Dictionary, detailed: bool, screen_pos: Vector2) -> void:
	_clear_repair_offer()
	var title := String(info.get("title", ""))
	var body := String(info.get("body", ""))
	var accent: Color = info.get("accent", Color(0.92, 0.96, 1.0))

	if title.is_empty():
		hide_tooltip()
		return

	_title_lbl.text = title
	_title_lbl.add_theme_color_override("font_color", accent)
	if detailed and not body.is_empty():
		_body_lbl.text = body
		_body_lbl.visible = true
	else:
		_body_lbl.text = ""
		_body_lbl.visible = false
	_hint_lbl.text = "[松开 Shift 收起]" if detailed else "[按住 Shift 查看详情]"

	visible = true
	_position_at_cursor(screen_pos)

func _position_at_cursor(screen_pos: Vector2) -> void:
	reset_size()

	# Position near cursor and clamp inside native viewport bounds
	var vp_size := get_viewport_rect().size
	var pos := screen_pos + Vector2(12, 14)
	var sz := get_combined_minimum_size()
	if pos.x + sz.x + 12.0 > vp_size.x:
		pos.x = screen_pos.x - sz.x - 14.0
	if pos.y + sz.y + 12.0 > vp_size.y:
		pos.y = screen_pos.y - sz.y - 14.0
	position = Vector2(maxf(8.0, pos.x), maxf(8.0, pos.y))

func _clear_repair_offer() -> void:
	repair_target = null
	_repair_button.hide()
	_hint_lbl.show()
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func hide_tooltip() -> void:
	_clear_repair_offer()
	visible = false
