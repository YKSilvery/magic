class_name CoreUI
extends PanelContainer

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")

signal closed()
signal status_message(msg: String)

var persistent_base: PersistentBase
var cargo_tracker: CargoTracker
var slime_stats: SlimeStats
var inventory: Inventory
var warp_controller: WarpController
var world_controller: WorldController

var _title_lbl: Label
var _dur_lbl: Label
var _fuel_lbl: Label
var _payload_lbl: Label
var _warn_lbl: Label
var _add_one_btn: Button
var _add_all_btn: Button
var _repair_btn: Button
var _warp_btn: Button

func _ready() -> void:
	visible = false
	custom_minimum_size = Vector2(740, 560)
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	_UIPanelStyle.apply_chamfer_panel(self, 5, 4, Color(0.08, 0.10, 0.14, 0.94), Color(1.0, 1.0, 1.0, 0.96), 24.0, 20.0)
	_build_ui()

func setup(
	p_base: PersistentBase,
	p_tracker: CargoTracker,
	p_stats: SlimeStats,
	p_inv: Inventory,
	p_warp: WarpController,
	p_world: WorldController
) -> void:
	persistent_base = p_base
	cargo_tracker = p_tracker
	slime_stats = p_stats
	inventory = p_inv
	warp_controller = p_warp
	world_controller = p_world

func open_panel() -> void:
	visible = true
	refresh()

func close_panel() -> void:
	visible = false

func _process(_delta: float) -> void:
	if visible:
		refresh()

func refresh() -> void:
	if persistent_base == null or cargo_tracker == null:
		return
	var check := warp_controller.can_start_warp()
	var payload: Dictionary = check.get("payload", {})
	if payload.is_empty():
		payload = cargo_tracker.compute_payload(slime_stats, inventory, persistent_base.core_fuel_units)
	var body_fuel := inventory.get_total_fuel_units()

	_dur_lbl.text = "核心耐久: %d%%" % int(round(persistent_base.core_durability))
	_fuel_lbl.text = "油箱存量: %.2f 单位（可加注纯燃料: %.2f 单位）" % [persistent_base.core_fuel_units, body_fuel]

	_payload_lbl.text = (
		"实时飞船载荷明细（公式 F = ceil(3 + L / 50)）：\n"
		+ "  • 登船者 (%d 人) 体重 M: %.1f kg\n"
		+ "  • 全体登船者携带物品 W: %.1f kg\n"
		+ "  • 舱内物理货物 (%d 堆): %.1f kg\n"
		+ "  • 核心已加注燃料 (%.2fu × 0.25): %.2f kg\n"
		+ "  ⇒ 总载荷 L = %.2f kg  |  跃迁需求 F = %d 单位"
	) % [
		payload["aboard_count"],
		payload["body_mass"],
		payload["carried_mass"],
		(payload["inside_items"] as Array).size(),
		payload["cargo_mass"],
		payload["core_fuel_units"],
		payload["core_fuel_mass"],
		payload["total_L"],
		payload["required_F"],
	]

	if check["ok"]:
		_warn_lbl.text = "状态就绪：启动后立即扣费并锁定 10 秒不可取消倒计时。下一站未知。"
		_warn_lbl.add_theme_color_override("font_color", Color(0.45, 0.95, 0.58))
	else:
		_warn_lbl.text = "无法跃迁：%s" % String(check["reason"])
		_warn_lbl.add_theme_color_override("font_color", Color(1.0, 0.52, 0.42))

	_add_one_btn.disabled = (body_fuel <= 0.0 or persistent_base.core_durability <= 0.001 or warp_controller.is_warping)
	_add_all_btn.disabled = (body_fuel <= 0.0 or persistent_base.core_durability <= 0.001 or warp_controller.is_warping)
	_repair_btn.disabled = (persistent_base.core_durability >= 99.9 or warp_controller.is_warping)
	_warp_btn.disabled = not check["ok"]

func _build_ui() -> void:
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	add_child(vbox)

	_title_lbl = Label.new()
	_title_lbl.text = "跃迁核心控制台"
	_title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title_lbl.add_theme_font_size_override("font_size", 30)
	vbox.add_child(_title_lbl)

	var top_row := HBoxContainer.new()
	top_row.alignment = BoxContainer.ALIGNMENT_CENTER
	top_row.add_theme_constant_override("separation", 14)
	vbox.add_child(top_row)

	_dur_lbl = Label.new()
	_dur_lbl.add_theme_font_size_override("font_size", 21)
	top_row.add_child(_dur_lbl)
	_repair_btn = Button.new()
	_repair_btn.text = "修理 (+30耐久: 辉能晶×1+树脂×1)"
	_repair_btn.custom_minimum_size = Vector2(0, 44)
	_repair_btn.add_theme_font_size_override("font_size", 21)
	_repair_btn.pressed.connect(_on_repair_pressed)
	top_row.add_child(_repair_btn)

	_fuel_lbl = Label.new()
	_fuel_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_fuel_lbl.add_theme_font_size_override("font_size", 21)
	vbox.add_child(_fuel_lbl)

	var fuel_row := HBoxContainer.new()
	fuel_row.alignment = BoxContainer.ALIGNMENT_CENTER
	fuel_row.add_theme_constant_override("separation", 12)
	vbox.add_child(fuel_row)

	_add_one_btn = Button.new()
	_add_one_btn.text = "注入 1 单位燃料"
	_add_one_btn.custom_minimum_size = Vector2(0, 44)
	_add_one_btn.add_theme_font_size_override("font_size", 21)
	_add_one_btn.pressed.connect(func(): _transfer_fuel(1))
	fuel_row.add_child(_add_one_btn)

	_add_all_btn = Button.new()
	_add_all_btn.text = "注入全部纯燃料"
	_add_all_btn.custom_minimum_size = Vector2(0, 44)
	_add_all_btn.add_theme_font_size_override("font_size", 21)
	_add_all_btn.pressed.connect(func(): _transfer_fuel(9999))
	fuel_row.add_child(_add_all_btn)

	_payload_lbl = Label.new()
	_payload_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	_payload_lbl.add_theme_font_size_override("font_size", 21)
	vbox.add_child(_payload_lbl)

	_warn_lbl = Label.new()
	_warn_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	_warn_lbl.add_theme_font_size_override("font_size", 20)
	vbox.add_child(_warn_lbl)

	var bottom_row := HBoxContainer.new()
	bottom_row.alignment = BoxContainer.ALIGNMENT_CENTER
	bottom_row.add_theme_constant_override("separation", 14)
	vbox.add_child(bottom_row)

	_warp_btn = Button.new()
	_warp_btn.text = "启动跃迁 (10秒倒计时)"
	_warp_btn.custom_minimum_size = Vector2(0, 48)
	_warp_btn.add_theme_font_size_override("font_size", 22)
	_warp_btn.pressed.connect(_on_warp_pressed)
	bottom_row.add_child(_warp_btn)

	var close_btn := Button.new()
	close_btn.text = "关闭 (Esc)"
	close_btn.custom_minimum_size = Vector2(148, 48)
	close_btn.add_theme_font_size_override("font_size", 22)
	close_btn.pressed.connect(func():
		visible = false
		closed.emit()
	)
	bottom_row.add_child(close_btn)

func _transfer_fuel(max_units: int) -> void:
	var shared := get_tree().get_first_node_in_group("shared_base")
	if shared != null and shared.is_replica():
		shared.request_fuel(max_units, _show_network_result)
		return
	if persistent_base.core_durability <= 0.001:
		status_message.emit("核心已损坏，无法加注燃料")
		return
	var avail := inventory.get_total_fuel_units()
	if avail <= 0.0:
		return
	var moved := inventory.consume_fuel_units(float(max_units))
	if moved > 0.0:
		persistent_base.add_core_fuel(moved)
		status_message.emit("已向跃迁核心注入 %.2f 单位燃料" % moved)
	refresh()

func _on_repair_pressed() -> void:
	var shared := get_tree().get_first_node_in_group("shared_base")
	if shared != null and shared.is_replica():
		shared.request_repair(_show_network_result)
		return
	var res := persistent_base.repair_device("warp_core", inventory)
	if res["ok"]:
		status_message.emit("跃迁核心已修理 (+30 耐久)")
	else:
		status_message.emit("修理失败：%s" % String(res["reason"]))
	refresh()

func _on_warp_pressed() -> void:
	var shared := get_tree().get_first_node_in_group("shared_base")
	if shared != null and shared.get_parent().active():
		shared.request_warp(_show_network_warp_result)
		return
	_show_network_warp_result(warp_controller.start_warp())

func _show_network_result(res: Dictionary) -> void:
	status_message.emit(String(res.get("reason", "")))
	refresh()

func _show_network_warp_result(res: Dictionary) -> void:
	if res["ok"]:
		visible = false
		closed.emit()
	else:
		status_message.emit(String(res["reason"]))
		refresh()
