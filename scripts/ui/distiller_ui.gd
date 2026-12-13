class_name DistillerUI
extends Control

const Icons = preload("res://scripts/ui/pixel_icons.gd")
const Workshop = preload("res://scripts/ui/workshop_ui.gd")
const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")
const _InventoryGridWidget = preload("res://scripts/ui/inventory_grid_widget.gd")

signal closed()
signal status_message(msg: String)
signal drop_requested(stack_index: int, count: int)

const UNBOUNDED_CHANNELS := ["damage_strength", "heal_fraction", "heal"]

const CHANNEL_ORDER := [
	"damage_strength",
	"heal_fraction",
	"heal",
	"burning",
	"flammable",
	"wet",
	"adhesion",
	"agility",
	"extension",
	"contraction",
]

const CHANNEL_META := {
	"damage_strength": ["伤害", Color("#e46a5e")],
	"heal_fraction": ["恢复", Color("#6cc77f")],
	"heal": ["恢复", Color("#6cc77f")],
	"wet": ["潮湿", Color("#4fa9d8")],
	"burning": ["燃烧", Color("#ee8a3a")],
	"flammable": ["易燃", Color("#f2c84b")],
	"adhesion": ["黏附", Color("#b58fe0")],
	"agility": ["敏捷", Color("#5fcfbf")],
	"extension": ["延展", Color("#9fd86b")],
	"contraction": ["收缩", Color("#d98ad4")],
}

var inventory: Inventory = null
var warp_controller: WarpController = null

var _station: PhysicalItem = null
var _displayed_channels: Dictionary = {}
var _last_snapshot: Dictionary = {}
var _channel_list: Array = []

# UI Nodes
var _backdrop: ColorRect
var _main_frame: PanelContainer
var _stage: DistillerStage
var _inv_grid_widget: InventoryGridWidget
var _volume_lbl: Label
var _liquid_slot: DistillerSlot
var _fuel_slot: DistillerSlot
var _item_tooltip: HoverTooltip
var _hovered_grid_info: Dictionary = {}
var _hovered_slot: DistillerSlot = null


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build_ui()


func setup(p_inv: Inventory, p_warp: WarpController = null) -> void:
	if inventory != null and inventory != p_inv:
		if inventory.inventory_changed.is_connected(_on_inventory_changed):
			inventory.inventory_changed.disconnect(_on_inventory_changed)
		if inventory.inventory_reset.is_connected(_on_inventory_reset):
			inventory.inventory_reset.disconnect(_on_inventory_reset)
	inventory = p_inv
	warp_controller = p_warp
	if inventory != null:
		if not inventory.inventory_changed.is_connected(_on_inventory_changed):
			inventory.inventory_changed.connect(_on_inventory_changed)
		if not inventory.inventory_reset.is_connected(_on_inventory_reset):
			inventory.inventory_reset.connect(_on_inventory_reset)
	if _inv_grid_widget != null and inventory != null:
		_inv_grid_widget.setup(inventory, warp_controller)
		_inv_grid_widget.set_category("container")


func open_panel(station: PhysicalItem) -> void:
	if not _is_station_valid(station):
		return
	_station = station
	visible = true
	if _inv_grid_widget != null:
		_inv_grid_widget.set_category("container")
		_inv_grid_widget.refresh(true)
	_refresh_all()


func open_station_panel(station: PhysicalItem) -> void:
	open_panel(station)


func close_panel() -> void:
	if _inv_grid_widget != null:
		_inv_grid_widget.cancel_drag()
	_clear_item_hover()
	visible = false
	_station = null
	_last_snapshot = {}
	_displayed_channels.clear()


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_clear_item_hover()


func force_interrupt() -> void:
	close_panel()


func get_station() -> PhysicalItem:
	return _station


func get_displayed_channels() -> Dictionary:
	return _displayed_channels.duplicate()


func _is_station_valid(station: PhysicalItem) -> bool:
	return is_instance_valid(station) \
		and not station.is_queued_for_deletion() \
		and not station.is_claimed \
		and station.durability > 0.001


func _on_inventory_changed() -> void:
	if _inv_grid_widget != null:
		_inv_grid_widget.refresh()
	if visible:
		_refresh_all()


func _on_inventory_reset() -> void:
	close_panel()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.pressed and not ke.echo and ke.keycode == KEY_ESCAPE:
			close_panel()
			closed.emit()
			get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if not visible:
		return
	if not _is_station_valid(_station):
		close_panel()
		closed.emit()
		return
	_refresh_all()
	if _stage != null:
		_stage.step(delta)
	if _hovered_slot != null or not _hovered_grid_info.is_empty():
		_update_item_tooltip()


# --- Public & Headless-Testable Slot Operations ---

func insert_liquid_from_inventory(inst: ItemInstance) -> bool:
	if not _is_station_valid(_station) or inventory == null or inst == null:
		return false
	if not PhysicalItem.is_distillable_vessel(inst):
		status_message.emit("容器内液体不足")
		return false
	return _insert_into_slot(inst, true)


func insert_fuel_from_inventory(inst: ItemInstance) -> bool:
	if not _is_station_valid(_station) or inventory == null or inst == null:
		return false
	if not PhysicalItem.is_pure_fuel_vessel(inst):
		status_message.emit("需要纯燃料")
		return false
	return _insert_into_slot(inst, false)


func eject_liquid() -> bool:
	return _eject_from_slot(true)


func eject_fuel() -> bool:
	return _eject_from_slot(false)


func _insert_into_slot(inst: ItemInstance, is_liquid_slot: bool) -> bool:
	var idx := inventory.stacks.find(inst)
	if idx < 0:
		return false

	var taken: ItemInstance = null
	var was_split := false
	if inst.count > 1:
		taken = inst.duplicate_split(1)
		was_split = true
		if taken == null:
			return false
	else:
		taken = inst
		inventory.stacks.remove_at(idx)

	var existing: ItemInstance = _station.get_distiller_liquid() if is_liquid_slot else _station.get_distiller_fuel()
	if existing != null:
		if not inventory.add_instance(existing):
			# Roll back removal if backpack cannot carry the swapped-out vessel.
			if was_split:
				inst.count += 1
			else:
				inventory.stacks.insert(mini(idx, inventory.stacks.size()), taken)
			status_message.emit("背包负重已满")
			return false

	if is_liquid_slot:
		_station.set_distiller_liquid(taken)
	else:
		_station.set_distiller_fuel(taken)

	inventory.inventory_changed.emit()
	_refresh_all()
	return true


func _eject_from_slot(is_liquid_slot: bool) -> bool:
	if not _is_station_valid(_station) or inventory == null:
		return false
	var existing: ItemInstance = _station.get_distiller_liquid() if is_liquid_slot else _station.get_distiller_fuel()
	if existing == null:
		return false
	if not inventory.add_instance(existing):
		status_message.emit("背包负重已满")
		return false
	if is_liquid_slot:
		_station.set_distiller_liquid(null)
	else:
		_station.set_distiller_fuel(null)
	_refresh_all()
	return true


# --- UI Construction ---
# One paper sheet in pixel units (1 art px = 2 UI px). The stage draws the shell, collage,
# apparatus and gauges; real controls (container list, slots, close) sit on top of it.

const U := 2
const PANEL_ART := Vector2i(410, 218)

func _build_ui() -> void:
	_UIPanelStyle.apply_pixel_theme_overrides(self)

	# Full-rect dark translucent backdrop; clicking outside closes panel.
	_backdrop = ColorRect.new()
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backdrop.color = Color(0.04, 0.06, 0.08, 0.68)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_backdrop.gui_input.connect(_on_backdrop_gui_input)
	add_child(_backdrop)

	_main_frame = PanelContainer.new()
	_UIPanelStyle.frame(_main_frame, 0)
	_main_frame.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_main_frame)
	_UIPanelStyle.add_backdrop_bands(self, _main_frame)
	Workshop.fit_frame(self, _main_frame, Vector2(PANEL_ART * U))

	_stage = DistillerStage.new()
	_main_frame.add_child(_stage)

	# Container column: only vessels, flat paper wells.
	_inv_grid_widget = _InventoryGridWidget.new()
	_inv_grid_widget.light_palette = true
	_inv_grid_widget.suppress_native_tooltips = true
	_inv_grid_widget.position = Vector2(12, 52) * U
	_inv_grid_widget.size = Vector2(42, 160) * U
	_inv_grid_widget.configure(1, 36 * U, _main_frame, true)
	_inv_grid_widget.set_category("container")
	_inv_grid_widget.item_clicked.connect(_on_grid_item_clicked)
	_inv_grid_widget.item_dropped_at.connect(_on_grid_item_dropped_at)
	_inv_grid_widget.item_drag_started.connect(func(_info: Dictionary): _clear_item_hover())
	_inv_grid_widget.item_dragged_outside.connect(func(stack_index: int, count: int):
		drop_requested.emit(stack_index, count)
	)
	_inv_grid_widget.item_hovered.connect(_on_grid_item_hovered)
	_inv_grid_widget.item_hover_ended.connect(_on_grid_item_hover_ended)
	_stage.add_child(_inv_grid_widget)
	if inventory != null:
		_inv_grid_widget.setup(inventory, warp_controller)
		_inv_grid_widget.set_category("container")

	_liquid_slot = DistillerSlot.new(DistillerSlot.SlotKind.LIQUID)
	_liquid_slot.position = Vector2(62, 80) * U
	_liquid_slot.slot_clicked.connect(func(): eject_liquid())
	_liquid_slot.slot_hovered.connect(_on_slot_hovered)
	_liquid_slot.slot_hover_ended.connect(_on_slot_hover_ended)
	_stage.add_child(_liquid_slot)

	_fuel_slot = DistillerSlot.new(DistillerSlot.SlotKind.FUEL)
	_fuel_slot.position = Vector2(62, 128) * U
	_fuel_slot.slot_clicked.connect(func(): eject_fuel())
	_fuel_slot.slot_hovered.connect(_on_slot_hovered)
	_fuel_slot.slot_hover_ended.connect(_on_slot_hover_ended)
	_stage.add_child(_fuel_slot)

	_volume_lbl = Label.new()
	_volume_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_volume_lbl.position = Vector2(262, 30) * U
	_volume_lbl.size = Vector2(130, 30) * U
	_volume_lbl.add_theme_font_size_override("font_size", 48)
	_volume_lbl.add_theme_color_override("font_color", _UIPanelStyle.SLATE)
	_volume_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage.add_child(_volume_lbl)

	var close_btn := Button.new()
	close_btn.tooltip_text = "关闭 (Esc)"
	close_btn.accessibility_name = "关闭"
	close_btn.pressed.connect(func():
		close_panel()
		closed.emit()
	)
	_stage.add_child(close_btn)
	_UIPanelStyle.pin_close(close_btn, _main_frame)

	_item_tooltip = HoverTooltip.new()
	_item_tooltip.top_level = true
	add_child(_item_tooltip)
	_item_tooltip.z_index = 220
	_item_tooltip.visible = false


# Hovering a vessel in the column marks the slot it would go into.
func _on_grid_item_hovered(info: Dictionary) -> void:
	var inst := _resolve_inst_from_info(info)
	var to_fuel := inst != null and PhysicalItem.is_pure_fuel_vessel(inst)
	var to_liquid := inst != null and not to_fuel and PhysicalItem.is_distillable_vessel(inst)
	if _fuel_slot != null:
		_fuel_slot.set_target(to_fuel)
	if _liquid_slot != null:
		_liquid_slot.set_target(to_liquid)
	_hovered_slot = null
	_hovered_grid_info = info.duplicate()
	_update_item_tooltip()


func _on_grid_item_hover_ended() -> void:
	if _fuel_slot != null:
		_fuel_slot.set_target(false)
	if _liquid_slot != null:
		_liquid_slot.set_target(false)
	_hovered_grid_info = {}
	if _hovered_slot == null and _item_tooltip != null:
		_item_tooltip.hide_tooltip()


func _on_slot_hovered(slot: DistillerSlot) -> void:
	_hovered_grid_info = {}
	_hovered_slot = slot
	_update_item_tooltip()


func _on_slot_hover_ended(slot: DistillerSlot) -> void:
	if _hovered_slot == slot:
		_hovered_slot = null
		if _hovered_grid_info.is_empty() and _item_tooltip != null:
			_item_tooltip.hide_tooltip()


func _clear_item_hover() -> void:
	_hovered_grid_info = {}
	_hovered_slot = null
	if _item_tooltip != null:
		_item_tooltip.hide_tooltip()


func _is_always_detailed_tooltip() -> bool:
	if not is_inside_tree():
		return false
	var parent := get_parent()
	var esc: Node = parent.get_node_or_null("ModalCenter/EscMenu") if parent != null else null
	if esc == null:
		esc = get_tree().root.find_child("EscMenu", true, false)
	return esc != null and bool(esc.get("always_detailed_tooltip"))


func _build_vessel_tooltip_info(inst: ItemInstance, slot_prefix: String = "", footer_hint: String = "") -> Dictionary:
	if inst == null:
		return {}
	var def := inst.get_def()
	var name_str := def.display_name if def != null else inst.item_id
	var cap := inst.get_channel_capacity("contents")
	var units := inst.get_contents_total_units()
	var title := name_str
	if not slot_prefix.is_empty():
		title = "%s · %s" % [slot_prefix, name_str]
	if cap > 0.0:
		title += " (%s / %s)" % [DistillerSlot._fmt_num(units), DistillerSlot._fmt_num(cap)]

	var lines := PackedStringArray()
	if not footer_hint.is_empty():
		lines.append(footer_hint)
	if def != null:
		if def.is_container or def.is_chargeable_weapon():
			lines.append(inst.get_inspection_contents())
			if inst.has_method("get_inspection_mixture_properties"):
				var mix_props: String = inst.get_inspection_mixture_properties()
				if not mix_props.is_empty():
					lines.append(mix_props)
		for prop in def.get_inspection_properties():
			lines.append(prop)
		if not def.description.is_empty():
			lines.append("")
			lines.append(def.description)
	var accent := _UIPanelStyle.EMBER if PhysicalItem.is_pure_fuel_vessel(inst) else _InventoryGridWidget.LIQUID_HIGHLIGHT_COLOR
	return {
		"title": title,
		"body": "\n".join(lines),
		"accent": accent,
	}


func _build_slot_tooltip_info(slot: DistillerSlot) -> Dictionary:
	if slot == null:
		return {}
	if slot._vessel != null:
		var prefix := "液体槽" if slot.kind == DistillerSlot.SlotKind.LIQUID else "燃料槽"
		return _build_vessel_tooltip_info(slot._vessel, prefix, "点击取回至背包")
	if slot.kind == DistillerSlot.SlotKind.LIQUID:
		return {
			"title": "液体槽 · 空",
			"body": "放入装有药液的容器，蒸馏可浓缩单位药效。\n从左侧容器栏点击或拖入容器。",
			"accent": _InventoryGridWidget.LIQUID_HIGHLIGHT_COLOR,
		}
	return {
		"title": "燃料槽 · 空",
		"body": "需要仅含易燃 100% 的液体驱动酒精灯。\n从左侧容器栏点击或拖入纯燃料容器。",
		"accent": _UIPanelStyle.EMBER,
	}


func _update_item_tooltip() -> void:
	if _item_tooltip == null:
		return
	var tip_info: Dictionary = {}
	if _hovered_slot != null:
		tip_info = _build_slot_tooltip_info(_hovered_slot)
	elif not _hovered_grid_info.is_empty():
		var inst := _resolve_inst_from_info(_hovered_grid_info)
		if inst != null:
			var action_hint := "点击或拖入燃料槽" if PhysicalItem.is_pure_fuel_vessel(inst) else ("点击或拖入液体槽" if PhysicalItem.is_distillable_vessel(inst) else "液体不足，无法蒸馏")
			tip_info = _build_vessel_tooltip_info(inst, "", action_hint)
	if tip_info.is_empty():
		_item_tooltip.hide_tooltip()
		return
	var detailed := Input.is_key_pressed(KEY_SHIFT) or _is_always_detailed_tooltip()
	var cursor := get_viewport().get_mouse_position() if is_inside_tree() else Vector2.ZERO
	_item_tooltip.show_info(tip_info, detailed, cursor)


# --- Input Handlers ---

func _on_backdrop_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			var mpos := get_viewport().get_mouse_position()
			if _main_frame == null or not _main_frame.get_global_rect().has_point(mpos):
				close_panel()
				closed.emit()


func _resolve_inst_from_info(info: Dictionary) -> ItemInstance:
	var inst: ItemInstance = info.get("inst", null) as ItemInstance
	if inst != null and inventory != null and inventory.stacks.has(inst):
		return inst
	var stack_idx := int(info.get("stack_index", -1))
	if inventory != null and stack_idx >= 0 and stack_idx < inventory.stacks.size():
		return inventory.stacks[stack_idx]
	return null


func _on_grid_item_clicked(info: Dictionary) -> void:
	if not _is_station_valid(_station) or inventory == null:
		return
	var inst := _resolve_inst_from_info(info)
	if inst == null:
		return

	var is_pure_fuel := PhysicalItem.is_pure_fuel_vessel(inst)
	var is_distillable := PhysicalItem.is_distillable_vessel(inst)
	var has_fuel := _station.get_distiller_fuel() != null
	var has_liquid := _station.get_distiller_liquid() != null

	if is_pure_fuel and not has_fuel:
		insert_fuel_from_inventory(inst)
	elif is_distillable and not has_liquid:
		insert_liquid_from_inventory(inst)
	elif is_pure_fuel and not has_liquid:
		insert_liquid_from_inventory(inst)
	elif not is_distillable and not is_pure_fuel:
		status_message.emit("容器内液体不足")
	elif not has_fuel:
		status_message.emit("需要纯燃料")
	else:
		status_message.emit("槽位已满")


func _on_grid_item_dropped_at(info: Dictionary, global_pos: Vector2) -> void:
	if not _is_station_valid(_station) or inventory == null:
		return
	var inst := _resolve_inst_from_info(info)
	if inst == null:
		return

	if _fuel_slot != null and _fuel_slot.get_global_rect().grow(8.0).has_point(global_pos):
		insert_fuel_from_inventory(inst)
	elif _liquid_slot != null and _liquid_slot.get_global_rect().grow(8.0).has_point(global_pos):
		insert_liquid_from_inventory(inst)


# --- Refresh ---

func _refresh_all() -> void:
	if not _is_station_valid(_station):
		return
	var snap: Dictionary = _station.get_distill_status_snapshot()
	_last_snapshot = snap

	var active := bool(snap.get("active", false))
	var liquid_units := float(snap.get("liquid_units", 0.0))
	var liquid_cap := float(snap.get("liquid_cap", 0.0))
	var fuel_units := float(snap.get("fuel_units", 0.0))
	var fuel_cap := float(snap.get("fuel_cap", 0.0))
	var dur := clampf(float(snap.get("durability", _station.durability)), 0.0, 100.0)
	var raw_col: Variant = snap.get("liquid_color", Color("#59b7e8"))
	var liquid_color: Color = raw_col if raw_col is Color else Color("#59b7e8")
	var at_min_volume := bool(snap.get("at_min_volume", false))
	var raw_effects: Variant = snap.get("unit_effects", {})
	var unit_effects: Dictionary = raw_effects if raw_effects is Dictionary else {}

	var liquid_vessel := _station.get_distiller_liquid()
	var fuel_vessel := _station.get_distiller_fuel()
	var has_liq := liquid_vessel != null and liquid_units > 0.0001
	if _liquid_slot != null:
		_liquid_slot.update_vessel(liquid_vessel, liquid_units, liquid_cap, liquid_color, active)
	if _fuel_slot != null:
		_fuel_slot.update_vessel(fuel_vessel, fuel_units, fuel_cap, _UIPanelStyle.EMBER, active)
	if _volume_lbl != null:
		_volume_lbl.text = "%.1f" % liquid_units if has_liq else "—"
		_volume_lbl.add_theme_color_override("font_color", _UIPanelStyle.SLATE if has_liq else _UIPanelStyle.PAPER_HAIR)

	_refresh_channels(unit_effects)
	if _stage != null:
		_stage.set_state({
			"active": active,
			"has_liquid": has_liq,
			"liquid_units": liquid_units,
			"liquid_cap": liquid_cap,
			"fuel_ratio": clampf(fuel_units / fuel_cap, 0.0, 1.0) if fuel_cap > 0.0 else 0.0,
			"liquid_color": liquid_color,
			"at_min": at_min_volume,
			"durability": dur,
			"channels": _channel_list,
		})


func _refresh_channels(unit_effects: Dictionary) -> void:
	_displayed_channels.clear()
	var ordered_keys: Array[String] = []
	for key in CHANNEL_ORDER:
		if unit_effects.has(key) and float(unit_effects[key]) > 0.0005:
			ordered_keys.append(key)
	var extra_keys: Array[String] = []
	for raw_key in unit_effects.keys():
		var k := String(raw_key)
		if not ordered_keys.has(k) and float(unit_effects[raw_key]) > 0.0005:
			extra_keys.append(k)
	extra_keys.sort()
	ordered_keys.append_array(extra_keys)
	_channel_list = []
	for k in ordered_keys:
		_displayed_channels[k] = float(unit_effects[k])
		var meta: Array = CHANNEL_META.get(k, [k.substr(0, 2), _UIPanelStyle.SLATE_SOFT])
		_channel_list.append({"id": k, "name": String(meta[0]), "color": Color(meta[1]), "value": float(unit_effects[k]), "unbounded": UNBOUNDED_CHANNELS.has(k)})


# ==============================================================================
# Pixel drawing helpers shared by the stage and the slots (art units, U = 2).
# ==============================================================================
class Px:
	static func r(ci: CanvasItem, x: float, y: float, w: float, h: float, c: Color) -> void:
		if w > 0.0 and h > 0.0:
			ci.draw_rect(Rect2(roundf(x) * U, roundf(y) * U, roundf(w) * U, roundf(h) * U), c)

	static func hw(rad: int, y: int) -> int:
		var m := -1
		for x in rad + 1:
			if x * x + y * y <= rad * rad + rad * 0.6:
				m = x
		return m

	static func disc(ci: CanvasItem, cx: int, cy: int, rad: int, c: Color) -> void:
		for y in range(-rad, rad + 1):
			var h := hw(rad, y)
			if h >= 0:
				r(ci, cx - h, cy + y, h * 2 + 1, 1, c)

	static func cham(ci: CanvasItem, x: int, y: int, w: int, h: int, k: int, c: Color) -> void:
		for i in h:
			var s := 0
			if i < k:
				s = k - i
			elif i >= h - k:
				s = i - (h - k - 1)
			r(ci, x + s, y + i, w - 2 * s, 1, c)

	static func dashes(ci: CanvasItem, x: int, y: int, w: int, h: int, c: Color, phase: int) -> void:
		var per := (w + h) * 2
		for i in per:
			if ((i + phase) >> 1) % 2 == 1:
				continue
			var p := i
			var pt := Vector2i.ZERO
			if p < w:
				pt = Vector2i(x + p, y)
			else:
				p -= w
				if p < h:
					pt = Vector2i(x + w - 1, y + p)
				else:
					p -= h
					if p < w:
						pt = Vector2i(x + w - 1 - p, y + h - 1)
					else:
						p -= w
						pt = Vector2i(x, y + h - 1 - p)
			r(ci, pt.x, pt.y, 1, 1, c)

	static func noise(x: int, y: int) -> float:
		var h := (x * 374761393 + y * 668265263) & 0xffffffff
		h = ((h ^ (h >> 13)) * 1274126177) & 0xffffffff
		return float(h ^ (h >> 16)) / 4294967296.0


# ==============================================================================
# Inner Class: Vessel slot. A flat paper well; the vessel is a slate silhouette whose
# lower body is tinted with the liquid, so the fill level reads without numbers.
# ==============================================================================
class DistillerSlot extends Control:
	enum SlotKind { LIQUID, FUEL }

	signal slot_clicked()
	signal slot_hovered(slot: DistillerSlot)
	signal slot_hover_ended(slot: DistillerSlot)

	const SLOT_SIZE := 36 * U

	var kind: SlotKind = SlotKind.LIQUID
	var _vessel: ItemInstance = null
	var _units: float = 0.0
	var _cap: float = 0.0
	var _bar_color: Color = Color("#59b7e8")
	var _active: bool = false
	var _hovered: bool = false
	var _target: bool = false
	var _phase: int = 0
	var _t: float = 0.0

	func _init(p_kind: SlotKind) -> void:
		kind = p_kind
		custom_minimum_size = Vector2(SLOT_SIZE, SLOT_SIZE)
		size = custom_minimum_size
		mouse_filter = Control.MOUSE_FILTER_STOP
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		mouse_entered.connect(func():
			_hovered = true
			queue_redraw()
			slot_hovered.emit(self)
		)
		mouse_exited.connect(func():
			_hovered = false
			queue_redraw()
			slot_hover_ended.emit(self)
		)

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed and _vessel != null:
				slot_clicked.emit()
				accept_event()

	func _process(delta: float) -> void:
		if not _target:
			return
		_t += delta
		if _t >= 0.1:
			_t = 0.0
			_phase += 1
			queue_redraw()

	func set_target(on: bool) -> void:
		if on != _target:
			_target = on
			queue_redraw()

	func update_vessel(vessel: ItemInstance, units: float, cap: float, col: Color, active: bool) -> void:
		_vessel = vessel
		_units = units
		_cap = cap
		_bar_color = col
		_active = active
		var hint := ""
		if _vessel != null:
			var def := ItemDatabase.get_item(_vessel.item_id)
			var nm := def.display_name if def != null else _vessel.item_id
			hint = "%s\n%s / %s\n点击取回" % [nm, _fmt_num(_units), _fmt_num(_cap)]
			if kind == SlotKind.FUEL:
				hint = "纯燃料\n%s / %s\n点击取回" % [_fmt_num(_units), _fmt_num(_cap)]
			mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		else:
			hint = "液体槽\n放入装有药液的容器" if kind == SlotKind.LIQUID else "燃料槽\n需要纯燃料"
			mouse_default_cursor_shape = Control.CURSOR_ARROW
		tooltip_text = ""
		accessibility_name = hint
		queue_redraw()

	static func _fmt_num(v: float) -> String:
		if absf(v - roundf(v)) < 0.05:
			return "%d" % int(roundf(v))
		return "%.1f" % v

	func _draw() -> void:
		var well := _UIPanelStyle.PAPER_WELL_HOT if _hovered else _UIPanelStyle.PAPER_WELL
		Px.cham(self, 0, 0, 36, 36, 3, well)
		if _target:
			Px.dashes(self, -2, -2, 40, 40, _UIPanelStyle.SLATE, _phase)
		if _vessel == null:
			var sym := Icons.get_light_symbol("buff_wet" if kind == SlotKind.LIQUID else "buff_burning")
			if sym != null:
				draw_texture_rect(sym, Rect2(Vector2(10, 10) * U, Vector2(16, 16) * U), false, _UIPanelStyle.PAPER_HAIR)
			return
		var tex := Icons.get_icon(_vessel.item_id)
		var ink := _UIPanelStyle.silhouette(tex, _UIPanelStyle.SLATE)
		if ink.is_empty():
			return
		var origin := Vector2(2, 2) * U
		draw_texture_rect(ink["texture"], Rect2(origin, Vector2(32, 32) * U), false)
		var ratio := clampf(_units / maxf(0.001, _cap), 0.0, 1.0) if _cap > 0.0 else 0.0
		if ratio <= 0.0:
			return
		var white := _UIPanelStyle.silhouette(tex, Color.WHITE)
		var top: int = ink["top"]
		var bottom: int = ink["bottom"]
		var level := bottom - roundi((bottom - top) * 0.68 * ratio) + 1
		var rows := 32 - level
		if rows > 0:
			draw_texture_rect_region(white["texture"], Rect2(origin + Vector2(0, level * U), Vector2(32, rows) * U), Rect2(0, level, 32, rows), _bar_color)


# ==============================================================================
# Inner Class: the paper sheet. Draws shell, map-cut collage, apparatus, concentration
# columns and progress at 10 fps on the art grid; hover text comes from _get_tooltip.
# ==============================================================================
class DistillerStage extends Control:
	const FX := 160
	const FY := 98
	const FR := 18
	const BASE := 186
	const FULL := 110
	const PROG := Rect2i(108, 196, 136, 1)
	const CHANNEL_GLYPHS := {
		"damage_strength": ["...x...", "...x...", "..xxx..", "xxx.xxx", "..xxx..", "...x...", "...x..."],
		"heal_fraction": ["..xxx..", "..xxx..", "xxxxxxx", "xxxxxxx", "xxxxxxx", "..xxx..", "..xxx.."],
		"heal": ["..xxx..", "..xxx..", "xxxxxxx", "xxxxxxx", "xxxxxxx", "..xxx..", "..xxx.."],
		"burning": ["...x...", "..xx...", "..xxx..", ".xxxxx.", ".xx.xx.", ".xx.xx.", "..xxx.."],
		"flammable": ["...x...", "..x.x..", "..x.x..", ".x...x.", ".x.x.x.", ".x...x.", "..xxx.."],
		"wet": ["...x...", "...x...", "..xxx..", ".xxxxx.", ".xxxxx.", ".xxxxx.", "..xxx.."],
		"adhesion": [".xxxxx.", "xxxxxxx", "xxxxxxx", "x.x.x.x", "x.x.x..", "..x....", "..x...."],
		"agility": ["x...x..", ".x...x.", "..x...x", "..x...x", ".x...x.", "x...x..", "......."],
		"extension": [".......", "x.....x", "xx...xx", "xxxxxxx", "xx...xx", "x.....x", "......."],
		"contraction": [".......", "xx...xx", ".xx.xx.", "..xxx..", ".xx.xx.", "xx...xx", "......."],
	}
	const GLASS := Color("#fbfdfb")
	const GLASS_SHADE := Color("#e2e9e5")

	var _s: Dictionary = {}
	var _frame: int = 0
	var _acc: float = 0.0
	var _collage: ImageTexture

	func _init() -> void:
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		mouse_filter = Control.MOUSE_FILTER_PASS
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_EXPAND_FILL

	func set_state(s: Dictionary) -> void:
		_s = s
		queue_redraw()

	func step(delta: float) -> void:
		_acc += delta
		if _acc >= 0.1:
			_acc = fmod(_acc, 0.1)
			_frame += 1
			queue_redraw()

	# ---------------- static collage (built once, art resolution) ----------------
	func _build_collage() -> void:
		var img := Image.create_empty(PANEL_ART.x, PANEL_ART.y, false, Image.FORMAT_RGBA8)
		var put := func(x: int, y: int, c: Color):
			if x >= 0 and y >= 0 and x < PANEL_ART.x and y < PANEL_ART.y:
				img.set_pixel(x, y, c)
		var block := func(r: Rect2i, c: Color):
			for y in range(r.position.y, r.end.y):
				for x in range(r.position.x, r.end.x):
					put.call(x, y, c)
		var sand := func(r: Rect2i):
			block.call(Rect2i(r.position + Vector2i(3, 3), r.size), _UIPanelStyle.PAPER_SHADOW)
			block.call(r, Color("#f2dfba"))
			for i in r.size.x * r.size.y / 30:
				var x := r.position.x + int(Px.noise(i, 3 + r.position.x) * r.size.x)
				var y := r.position.y + int(Px.noise(i, 9 + r.position.y) * r.size.y)
				put.call(x, y, Color("#d9c29b") if i % 3 else Color("#e6cfa6"))
		sand.call(Rect2i(96, 146, 38, 26))
		sand.call(Rect2i(200, 52, 30, 18))
		var grass := Rect2i(108, 40, 112, 124)
		block.call(Rect2i(grass.position + Vector2i(3, 3), grass.size), _UIPanelStyle.PAPER_SHADOW)
		var pal := [Color("#81bc73"), Color("#a3d27a"), Color("#6ea86b"), Color("#5a9069")]
		for y in grass.size.y:
			for x in grass.size.x:
				var gx := grass.position.x + x
				var gy := grass.position.y + y
				var n := Px.noise(gx >> 3, gy >> 3) * 0.6 + Px.noise(gx, gy) * 0.4
				put.call(gx, gy, pal[2] if n < 0.32 else (pal[0] if n < 0.78 else pal[1]))
		for i in grass.size.x * grass.size.y / 90:
			var tx := grass.position.x + 2 + int(Px.noise(i, 7 + grass.position.x) * (grass.size.x - 6))
			var ty := grass.position.y + 3 + int(Px.noise(i, 13 + grass.position.y) * (grass.size.y - 6))
			for p in [Vector2i(0, 0), Vector2i(2, 0), Vector2i(1, -1), Vector2i(1, 0)]:
				put.call(tx + p.x, ty + p.y, pal[3])
			if i % 4 == 0:
				put.call(tx + 1, ty - 2, Color("#f1a6b8") if i % 8 else Color.WHITE)
		# masking tape over the grass corner
		for x in 34:
			for y in 6:
				put.call(grass.position.x + 10 + x, grass.position.y - 3 + y, _UIPanelStyle.SLATE if ((x + y) >> 1) % 3 == 0 else _UIPanelStyle.HAZARD)
		_collage = ImageTexture.create_from_image(img)

	# ---------------- drawing ----------------
	func _draw() -> void:
		if _collage == null:
			_build_collage()
		draw_texture_rect(_collage, Rect2(Vector2.ZERO, Vector2(PANEL_ART * U)), false)
		if _s.is_empty():
			return
		var act: bool = _s.get("active", false)
		_draw_header()
		_draw_stand(act)
		_draw_flask(act)
		_draw_columns()
		_draw_progress(act)

	func _draw_header() -> void:
		var tex := Icons.get_icon("distiller")
		if tex == null:
			tex = Icons.get_symbol("station")
		var sil := _UIPanelStyle.silhouette(tex, _UIPanelStyle.SLATE)
		if not sil.is_empty():
			draw_texture_rect(sil["texture"], Rect2(Vector2(12, 6) * U, Vector2(32, 32) * U), false)
		var dur: float = _s.get("durability", 100.0)
		var lit := ceili(dur / 20.0)
		for i in 5:
			Px.r(self, 48 + i * 7, 23, 4, 4, (_UIPanelStyle.EMBER if dur < 30.0 else _UIPanelStyle.SLATE) if i < lit else _UIPanelStyle.PAPER_HAIR)

	# Lab stand with clamp, tripod and an alcohol lamp whose glass shows the fuel left.
	func _draw_stand(act: bool) -> void:
		var ink := _UIPanelStyle.SLATE
		var soft := _UIPanelStyle.SLATE_LIGHT
		# ground shadow on the grass
		Px.r(self, 132, 151, 57, 1, Color(0.1, 0.2, 0.12, 0.22))
		Px.r(self, 128, 152, 65, 2, Color(0.1, 0.2, 0.12, 0.22))
		# retort stand: base plate, rod and clamp arm sit behind everything
		Px.r(self, 118, 150, 22, 3, ink)
		Px.r(self, 126, 58, 2, 92, soft)
		Px.r(self, 128, 71, 24, 2, soft)
		# tripod: ring under the flask, two splayed front legs, one back leg in the soft tone
		Px.r(self, 160, 118, 2, 32, soft)
		for y in range(118, 150):
			var d := (y - 118) >> 2
			Px.r(self, 141 - d, y, 2, 1, ink)
			Px.r(self, 179 + d, y, 2, 1, ink)
		Px.r(self, 132, 150, 6, 1, ink)
		Px.r(self, 184, 150, 6, 1, ink)
		Px.r(self, 139, 116, 44, 2, ink)
		# alcohol lamp
		var widths := [6, 8, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 8, 7]
		Px.r(self, 157, 133, 8, 3, ink)
		for i in widths.size():
			var hw: int = widths[i]
			Px.r(self, 161 - hw, 136 + i, hw * 2, 1, ink)
		for i in range(1, widths.size() - 1):
			var hw: int = widths[i] - 1
			Px.r(self, 161 - hw, 136 + i, hw * 2, 1, GLASS)
		var fuel_rows := roundi(11.0 * float(_s.get("fuel_ratio", 0.0)))
		for i in fuel_rows:
			var row := widths.size() - 2 - i
			var hw: int = widths[row] - 1
			Px.r(self, 161 - hw, 136 + row, hw * 2, 1, _UIPanelStyle.EMBER.lightened(0.3) if i == fuel_rows - 1 else _UIPanelStyle.EMBER)
		Px.r(self, 155, 140, 1, 5, Color.WHITE)
		Px.r(self, 160, 130, 2, 3, soft)
		if act:
			_draw_flame(161, 129)

	func _draw_flame(cx: int, base: int) -> void:
		var ws := [9, 9, 7, 7, 7, 5, 5, 3, 3, 1]
		var n := ws.size() + (1 if _frame % 3 == 0 else 0)
		for i in n:
			var w: int = ws[mini(i, ws.size() - 1)]
			var off := ((_frame + (i >> 1)) % 3) - 1 if i > 5 else 0
			var x := cx - (w >> 1) + off
			var y := base - i
			Px.r(self, x, y, w, 1, _UIPanelStyle.EMBER if i < 2 else _UIPanelStyle.HAZARD)
			if w >= 5 and i >= 1 and i < 6:
				Px.r(self, x + 2, y, w - 4, 1, Color("#fff8dc"))

	func _draw_flask(act: bool) -> void:
		var ink := _UIPanelStyle.SLATE
		var ir := FR - 2
		var has_liq: bool = _s.get("has_liquid", false)
		var cap: float = _s.get("liquid_cap", 0.0)
		var units: float = _s.get("liquid_units", 0.0)
		var col: Color = _s.get("liquid_color", Color("#59b7e8"))
		var top := FY + ir - roundi(ir * 2.0 * clampf(units / maxf(0.001, cap), 0.0, 1.0)) if has_liq and cap > 0.0 else FY + ir + 1
		Px.disc(self, FX, FY, FR, ink)
		for y in range(-ir, ir + 1):
			var h := Px.hw(ir, y)
			if h < 0:
				continue
			# split each row into glass / shaded glass / liquid runs
			for x in range(-h, h + 1):
				var gy := FY + y
				var shade := Vector2(x + 4, y + 4).length() > ir + 1
				var c := GLASS_SHADE if shade else GLASS
				if gy >= top:
					c = col.darkened(0.18) if shade else col
					if gy == top:
						c = col.lightened(0.3)
				var hl := Vector2(x, y).length()
				if gy < top and hl >= 12.5 and hl <= 14.2 and x < -3 and y < -2:
					c = Color.WHITE
				Px.r(self, FX + x, gy, 1, 1, c)
		# open neck with a flared lip, held by the clamp
		Px.r(self, 155, 66, 2, 16, ink)
		Px.r(self, 164, 66, 2, 16, ink)
		Px.r(self, 157, 66, 7, 17, GLASS)
		Px.r(self, 153, 63, 15, 3, ink)
		Px.r(self, 158, 68, 1, 10, Color.WHITE)
		Px.r(self, 152, 70, 2, 5, _UIPanelStyle.SLATE_LIGHT)
		Px.r(self, 167, 70, 2, 5, _UIPanelStyle.SLATE_LIGHT)
		if has_liq:
			var at_min: bool = _s.get("at_min", false)
			var mark := FY + ir - roundi(ir * 2.0 * ItemInstance.MIN_DISTILL_UNITS / maxf(0.001, cap))
			Px.r(self, FX + FR, mark, 3, 1, _UIPanelStyle.SLIME_DEEP if at_min else ink)
		if act and has_liq:
			for b in 4:
				var per := 6 + b
				var t := (_frame + b * 3) % per
				var by := FY + ir - 2 - roundi(float(FY + ir - 3 - top) * t / per)
				if by > top + 1:
					Px.r(self, FX - 8 + b * 5, by, 2, 2, GLASS)
			for k in 3:
				var t := (_frame + k * 5) % 15
				if t < 12:
					var x := FX - 1 + (1 if (t >> 2) % 2 else -1) * (k - 1) * 2
					var sz := 2 if t < 6 else 1
					Px.r(self, x, 61 - t * 2, sz, sz, _UIPanelStyle.PAPER_WELL if t >= 8 else GLASS)

	func _channel_slots() -> Array:
		var chans: Array = _s.get("channels", [])
		var n := maxi(chans.size(), 3)
		var x0 := 332 - floori((n * 16 + (n - 1) * 10) / 2.0)
		var out := []
		for i in n:
			out.append({"x": x0 + i * 26, "ch": chans[i] if i < chans.size() else null})
		return out

	func _draw_columns() -> void:
		var x := 268
		while x < 398:
			Px.r(self, x, FULL, 2, 1, _UIPanelStyle.SLATE_SOFT)
			x += 4
		Px.r(self, 268, BASE, 130, 2, _UIPanelStyle.SLATE)
		var unit := BASE - FULL
		for slot in _channel_slots():
			var cx: int = slot["x"]
			var ch = slot["ch"]
			if ch == null:
				Px.r(self, cx, BASE - 4, 16, 4, _UIPanelStyle.PAPER_WELL)
				continue
			var v: float = ch["value"]
			var c: Color = ch["color"]
			var h := roundi(unit * minf(1.0, v))
			Px.r(self, cx, BASE - h, 16, h, c)
			if ch["unbounded"] and v > 1.001:
				var eh := mini(unit - 4, roundi(unit * (v - 1.0)))
				for yy in eh:
					for xx in 16:
						if (xx + yy + _frame) % 4 < 2:
							Px.r(self, cx + xx, FULL - 1 - yy, 1, 1, c)
				Px.r(self, cx, FULL - 1 - eh, 16, 1, c)
			elif not ch["unbounded"] and v >= 0.999:
				Px.r(self, cx - 1, FULL - 4, 18, 3, _UIPanelStyle.HAZARD)
			var rows: Array = CHANNEL_GLYPHS.get(ch["id"], [])
			for j in rows.size():
				var row: String = rows[j]
				for i in row.length():
					if row[i] == "x":
						Px.r(self, cx + 4 + i, BASE + 6 + j, 1, 1, _UIPanelStyle.SLATE)
			if rows.is_empty():
				Px.r(self, cx + 5, BASE + 7, 6, 6, c)

	# Progress toward the minimum volume, with the slime riding the head of the bar.
	func _progress() -> float:
		if not _s.get("has_liquid", false):
			return 0.0
		var cap: float = _s.get("liquid_cap", 0.0)
		var span := cap - ItemInstance.MIN_DISTILL_UNITS
		return clampf((cap - float(_s.get("liquid_units", 0.0))) / span, 0.0, 1.0) if span > 0.0 else 0.0

	func _draw_progress(act: bool) -> void:
		var p := _progress()
		var w := roundi(PROG.size.x * p)
		var done: bool = _s.get("at_min", false)
		Px.r(self, PROG.position.x, PROG.position.y, PROG.size.x, 1, _UIPanelStyle.PAPER_HAIR)
		Px.r(self, PROG.position.x, PROG.position.y - 1, w, 2, _UIPanelStyle.SLIME_DEEP if done else _UIPanelStyle.SLIME)
		var bob := 1 if act and (_frame >> 1) % 2 == 1 else 0
		var sx := PROG.position.x + w - 5
		var sy := PROG.position.y - 8 + bob
		Px.r(self, sx + 2, sy, 6, 1, _UIPanelStyle.SLIME)
		Px.r(self, sx + 1, sy + 1, 8, 1, _UIPanelStyle.SLIME)
		Px.r(self, sx, sy + 2, 10, 4, _UIPanelStyle.SLIME)
		Px.r(self, sx + 1, sy + 1, 2, 1, Color.WHITE)
		Px.r(self, sx + 3, sy + 3, 1, 1, _UIPanelStyle.SLATE)
		Px.r(self, sx + 6, sy + 3, 1, 1, _UIPanelStyle.SLATE)
		Px.r(self, sx, sy + 6 - bob, 10, 1, _UIPanelStyle.SLIME_DEEP)

	# ---------------- hover text ----------------
	func _get_tooltip(at_position: Vector2) -> String:
		if _s.is_empty():
			return ""
		var a := at_position / U
		var has_liq: bool = _s.get("has_liquid", false)
		if Rect2(48, 18, 36, 12).has_point(a):
			return "耐久 %d%%" % roundi(float(_s.get("durability", 0.0)))
		if Rect2(262, 30, 130, 30).has_point(a):
			return "体积 %.2f / %s" % [float(_s.get("liquid_units", 0.0)), DistillerSlot._fmt_num(float(_s.get("liquid_cap", 0.0)))] if has_liq else "未放入液体"
		if Rect2(FX - FR, 60, FR * 2 + 1, 58).has_point(a):
			if not has_liq:
				return "烧瓶\n空"
			var state := "蒸馏中" if _s.get("active", false) else ("已浓缩到最低体积" if _s.get("at_min", false) else "缺少燃料")
			return "烧瓶\n%s" % state
		if Rect2(145, 128, 32, 24).has_point(a):
			return "酒精灯\n燃料 %d%%" % roundi(float(_s.get("fuel_ratio", 0.0)) * 100.0)
		if Rect2(PROG.position.x - 4, PROG.position.y - 10, PROG.size.x + 8, 14).has_point(a):
			return "距最低体积 %d%%" % roundi(_progress() * 100.0) if has_liq else "未放入液体"
		for slot in _channel_slots():
			var ch = slot["ch"]
			if ch == null:
				continue
			if Rect2(int(slot["x"]) - 4, FULL - 40, 24, BASE - FULL + 56).has_point(a):
				var v: float = ch["value"]
				var pct := "%s %d%%" % [ch["name"], roundi(v * 100.0)]
				if ch["unbounded"]:
					return pct + ("\n超过 100%，越浓越强" if v > 1.001 else "\n可超过 100%")
				return pct + ("\n已封顶" if v >= 0.999 else "\n上限 100%")
		return ""
