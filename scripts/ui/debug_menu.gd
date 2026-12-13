class_name DebugMenu
extends PanelContainer

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")

signal restart_requested()
signal spawn_physical_requested(item_id: String, count: int)
signal pixel_snap_toggled(enabled: bool)

var slime_stats: SlimeStats
var inventory: Inventory
var persistent_base: PersistentBase
var cargo_tracker: CargoTracker
var clock: SimulationClock
var collapse_controller: CollapseController
var world_controller: WorldController

var _info_lbl: Label
var _preset_btn: Button
var _speed_btn: Button
var _pixel_snap_btn: Button
var _pixel_snap_enabled: bool = true

func _ready() -> void:
	visible = false
	custom_minimum_size = Vector2(540, 520)
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	_UIPanelStyle.frame(self)
	# One paper sheet; roomier padding than the shared frame's default.
	var sheet := get_theme_stylebox("panel").duplicate() as StyleBox
	sheet.content_margin_left = 20
	sheet.content_margin_right = 20
	sheet.content_margin_top = 16
	sheet.content_margin_bottom = 16
	add_theme_stylebox_override("panel", sheet)
	_build_ui()

func setup(
	p_stats: SlimeStats,
	p_inv: Inventory,
	p_base: PersistentBase,
	p_tracker: CargoTracker,
	p_clock: SimulationClock,
	p_collapse: CollapseController,
	p_world: WorldController
) -> void:
	slime_stats = p_stats
	inventory = p_inv
	persistent_base = p_base
	cargo_tracker = p_tracker
	clock = p_clock
	collapse_controller = p_collapse
	world_controller = p_world

func toggle() -> void:
	visible = not visible
	if visible:
		_refresh()

func _process(_delta: float) -> void:
	if visible:
		_refresh()

func _build_ui() -> void:
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	add_child(vbox)

	var title := Label.new()
	title.text = "开发调试菜单 (F3) — 仅测试用途"
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", _UIPanelStyle.GOLD)
	vbox.add_child(title)

	_info_lbl = Label.new()
	_info_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	_info_lbl.add_theme_font_size_override("font_size", 16)
	_info_lbl.add_theme_color_override("font_color", _UIPanelStyle.MUTED)
	vbox.add_child(_info_lbl)

	# Row 1: Mass & Damage
	var r1 := HBoxContainer.new()
	vbox.add_child(r1)
	_add_btn(r1, "质量=100", func(): slime_stats.set_mass_direct(100.0))
	_add_btn(r1, "质量=40", func(): slime_stats.set_mass_direct(40.0))
	_add_btn(r1, "直接伤害-20", func(): InteractionResolver.apply_damage_points(slime_stats, 20.0, {"direct": true, "source": "调试伤害"}))
	_add_btn(r1, "致死(M=0)", func(): slime_stats.set_mass_direct(0.0))

	# Row 2: Give Items to Inventory
	var r2 := HBoxContainer.new()
	vbox.add_child(r2)
	_add_btn(r2, "+4辉能晶", func(): inventory.add_item("mat_crystal", 4))
	_add_btn(r2, "+4树脂", func(): inventory.add_item("mat_resin", 4))
	_add_btn(r2, "+2凝胶果", func(): inventory.add_item("mat_gel", 2))
	_add_btn(r2, "+2份瓶装轻跃药", func(): inventory.add_instance(ItemInstance.new("glass_vial", 1, 100.0, {"potion_jump": 2.0})))

	# Row 3: Fuel & Physical Spawn
	var r3 := HBoxContainer.new()
	vbox.add_child(r3)
	_add_btn(r3, "+6核心燃料", func(): persistent_base.add_core_fuel(6.0))
	_add_btn(r3, "生成物理晶×1", func(): spawn_physical_requested.emit("mat_crystal", 1))
	_add_btn(r3, "生成20个物理物", func():
		for _i in range(20):
			spawn_physical_requested.emit("mat_resin", 1)
	)

	# Row 4: Device Durability
	var r4 := HBoxContainer.new()
	vbox.add_child(r4)
	_add_btn(r4, "核心耐久=0", func(): persistent_base.set_device_durability("warp_core", 0.0))
	_add_btn(r4, "核心耐久=100", func(): persistent_base.set_device_durability("warp_core", 100.0))

	# Row 5: Clock & Collapse Pacing
	var r5 := HBoxContainer.new()
	vbox.add_child(r5)
	_add_btn(r5, "时钟+30s", func(): clock.advance_time(30.0))
	_add_btn(r5, "时钟+180s", func(): clock.advance_time(180.0))
	_speed_btn = _add_btn(r5, "倍速: 1x", func():
		clock.time_scale = 4.0 if clock.time_scale < 2.0 else 1.0
	)

	var r6 := HBoxContainer.new()
	vbox.add_child(r6)
	_preset_btn = _add_btn(r6, "预设: 快速(180/90s)", func():
		clock.set_preset(not clock.is_fast_preset)
	)
	_pixel_snap_btn = _add_btn(r6, "像素防抖动(F6): 开启", func():
		_pixel_snap_enabled = not _pixel_snap_enabled
		_update_pixel_snap_label()
		pixel_snap_toggled.emit(_pixel_snap_enabled)
	)

	var r7 := HBoxContainer.new()
	vbox.add_child(r7)
	if OS.is_debug_build():
		_add_btn(r7, "解锁全部配方", func(): RecipeUnlockManager.unlock_all())
	_add_btn(r7, "重开本局", func(): restart_requested.emit())
	_add_btn(r7, "关闭", func(): visible = false)

func set_pixel_snap_state(enabled: bool) -> void:
	_pixel_snap_enabled = enabled
	_update_pixel_snap_label()

func _update_pixel_snap_label() -> void:
	if _pixel_snap_btn != null:
		_pixel_snap_btn.text = "像素防抖动(F6): %s" % ("开启" if _pixel_snap_enabled else "关闭")

func _add_btn(parent: HBoxContainer, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 38)
	b.add_theme_font_size_override("font_size", 18)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b

func _refresh() -> void:
	if cargo_tracker == null or clock == null:
		return
	var p := cargo_tracker.compute_payload(slime_stats, inventory, persistent_base.core_fuel_units)
	var phys_count := get_tree().get_nodes_in_group("physical_items").size()
	_info_lbl.text = (
		"世界: %s | 时钟: %.1fs | 安全半径 R=%.1fm | 物理体数: %d\n"
		+ "载荷 L=%.2fkg (M=%.1f + W=%.1f + 舱货=%.1f + 油=%.2f) => 需燃料 F=%d (当前 %.2f)\n"
		+ "舱内:%d | 跨边界:%d | 舱外:%d"
	) % [
		world_controller.get_current_world_id(),
		clock.world_time,
		collapse_controller.current_radius,
		phys_count,
		p["total_L"],
		p["body_mass"],
		p["carried_mass"],
		p["cargo_mass"],
		p["core_fuel_mass"],
		p["required_F"],
		persistent_base.core_fuel_units,
		(p["inside_items"] as Array).size(),
		(p["overlapping_items"] as Array).size(),
		(p["outside_items"] as Array).size(),
	]
	_preset_btn.text = "预设: 快速(180/90s)" if clock.is_fast_preset else "预设: 作者(3600/1200s)"
	_speed_btn.text = "倍速: %.0fx" % clock.time_scale
