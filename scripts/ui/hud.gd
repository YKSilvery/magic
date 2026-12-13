class_name GameHUD
extends Control

const _UIPanelStyle = preload("res://scripts/ui/hud_legacy_style.gd")
const _SlimeMassBarHUD = preload("res://scripts/ui/slime_mass_bar_hud.gd")
const _CompassHUD = preload("res://scripts/ui/compass_hud.gd")
const _CollapseBarHUD = preload("res://scripts/ui/collapse_bar_hud.gd")
const _BlindVignetteOverlay = preload("res://scripts/ui/blind_vignette_overlay.gd")

signal toggle_inventory_pressed()
signal open_crafting_pressed()
signal open_mortar_pressed()
signal restart_pressed()
signal leave_room_pressed()
signal spectate_prev_pressed()
signal spectate_next_pressed()
signal quick_use_item(item_id: String)

var slime_stats: SlimeStats
var inventory: Inventory
var clock: SimulationClock
var collapse_controller: CollapseController
var warp_controller: WarpController
var persistent_base: PersistentBase
var cargo_tracker: CargoTracker
var world_controller: WorldController
var camera_rig: CameraRig

var _stats_lbl: Label
var _buff_lbl: Label
var _clock_lbl: Label
var _world_lbl: Label
var _collapse_banner: Label
var _warp_banner: Label
var _milestone_banner: PanelContainer
var _toast_lbl: Label
var _hotbar_gel_btn: Button
var _hotbar_potion_btn: Button
var _death_overlay: PanelContainer
var _death_is_client_wipe: bool = false
var _spectator_banner: PanelContainer = null
var _spectator_title_lbl: Label = null
var _spectator_hint_lbl: Label = null
var _spectator_prev_btn: Button = null
var _spectator_next_btn: Button = null
var _toast_timer: float = 0.0

var mass_bar_hud: _SlimeMassBarHUD = null
var compass_hud: _CompassHUD = null
var collapse_bar_hud: _CollapseBarHUD = null
var blind_vignette: _BlindVignetteOverlay = null

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if get_node_or_null("TopLeftPanel") != null:
		_bind_existing_ui()
	else:
		_build_ui()
	_ensure_gameplay_hud()

func _bind_existing_ui() -> void:
	_stats_lbl = get_node_or_null("TopLeftPanel/VBox/StatsLabel") as Label
	_buff_lbl = get_node_or_null("TopLeftPanel/VBox/BuffLabel") as Label
	_world_lbl = get_node_or_null("TopCenterBox/ClockPanel/VBox/WorldLabel") as Label
	_clock_lbl = get_node_or_null("TopCenterBox/ClockPanel/VBox/ClockLabel") as Label
	_collapse_banner = get_node_or_null("TopCenterBox/CollapseBanner") as Label
	_warp_banner = get_node_or_null("TopCenterBox/WarpBanner") as Label
	_milestone_banner = get_node_or_null("TopCenterBox/MilestoneBanner") as PanelContainer
	_toast_lbl = get_node_or_null("BottomCenterBox/ToastLabel") as Label
	_hotbar_gel_btn = get_node_or_null("BottomCenterBox/Hotbar/GelButton") as Button
	_hotbar_potion_btn = get_node_or_null("BottomCenterBox/Hotbar/PotionButton") as Button
	_death_overlay = get_node_or_null("DeathOverlay") as PanelContainer

	var mb_close := get_node_or_null("TopCenterBox/MilestoneBanner/HBox/CloseButton") as Button
	if mb_close != null and not mb_close.pressed.is_connected(_on_milestone_close):
		mb_close.pressed.connect(_on_milestone_close)
	var inv_btn := get_node_or_null("TopRightPanel/VBox/Buttons/InventoryButton") as Button
	if inv_btn != null and not inv_btn.pressed.is_connected(_on_inv_btn):
		inv_btn.pressed.connect(_on_inv_btn)
	var craft_btn := get_node_or_null("TopRightPanel/VBox/Buttons/CraftButton") as Button
	if craft_btn != null and not craft_btn.pressed.is_connected(_on_craft_btn):
		craft_btn.pressed.connect(_on_craft_btn)
	var mortar_btn := get_node_or_null("TopRightPanel/VBox/Buttons/MortarButton") as Button
	if mortar_btn != null and not mortar_btn.pressed.is_connected(_on_mortar_btn):
		mortar_btn.pressed.connect(_on_mortar_btn)
	var rst_btn := get_node_or_null("TopRightPanel/VBox/Buttons/RestartButton") as Button
	if rst_btn != null and not rst_btn.pressed.is_connected(_on_rst_btn):
		rst_btn.pressed.connect(_on_rst_btn)
	if _hotbar_gel_btn != null and not _hotbar_gel_btn.pressed.is_connected(_on_gel_btn):
		_hotbar_gel_btn.pressed.connect(_on_gel_btn)
	if _hotbar_potion_btn != null and not _hotbar_potion_btn.pressed.is_connected(_on_potion_btn):
		_hotbar_potion_btn.pressed.connect(_on_potion_btn)
	var drst := get_node_or_null("DeathOverlay/VBox/RestartButton") as Button
	if drst != null and not drst.pressed.is_connected(_on_rst_btn):
		drst.pressed.connect(_on_rst_btn)
	_hide_top_and_bottom_hud()
	_style_death_overlay()
	_ensure_spectator_banner()

func _hide_top_and_bottom_hud() -> void:
	for node_name: String in ["TopLeftPanel", "TopCenterBox", "TopRightPanel", "BottomCenterBox"]:
		var n := get_node_or_null(node_name) as Control
		if n != null:
			n.visible = false
			n.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _milestone_banner != null:
		_milestone_banner.visible = false
	if _collapse_banner != null:
		_collapse_banner.visible = false
	if _warp_banner != null:
		_warp_banner.visible = false
	if _toast_lbl != null:
		_toast_lbl.visible = false

func _style_death_overlay() -> void:
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	if _death_overlay != null:
		_UIPanelStyle.apply_chamfer_panel(_death_overlay, 5, 4, Color(0.08, 0.10, 0.14, 0.94), Color(1.0, 1.0, 1.0, 0.96), 24.0, 20.0)

func _on_milestone_close() -> void:
	if _milestone_banner != null:
		_milestone_banner.visible = false

func _on_inv_btn() -> void:
	toggle_inventory_pressed.emit()

func _on_craft_btn() -> void:
	open_crafting_pressed.emit()

func _on_mortar_btn() -> void:
	open_mortar_pressed.emit()

func _on_rst_btn() -> void:
	if _death_is_client_wipe:
		leave_room_pressed.emit()
	else:
		restart_pressed.emit()

func _on_gel_btn() -> void:
	quick_use_item.emit("mat_gel")

func _on_potion_btn() -> void:
	quick_use_item.emit("mat_moss")

func setup(
	p_stats: SlimeStats,
	p_inv: Inventory,
	p_clock: SimulationClock,
	p_collapse: CollapseController,
	p_warp: WarpController,
	p_base: PersistentBase,
	p_tracker: CargoTracker,
	p_world: WorldController,
	p_camera_rig: CameraRig = null
) -> void:
	slime_stats = p_stats
	inventory = p_inv
	clock = p_clock
	collapse_controller = p_collapse
	warp_controller = p_warp
	persistent_base = p_base
	cargo_tracker = p_tracker
	world_controller = p_world
	if p_camera_rig != null:
		camera_rig = p_camera_rig

	_ensure_gameplay_hud()
	if mass_bar_hud != null:
		mass_bar_hud.setup(slime_stats, inventory)
	if compass_hud != null and camera_rig != null:
		compass_hud.setup(camera_rig)
	if collapse_bar_hud != null:
		collapse_bar_hud.setup(collapse_controller, slime_stats)

	if slime_stats != null and not slime_stats.died.is_connected(_on_player_died):
		slime_stats.died.connect(_on_player_died)
	if collapse_controller != null and not collapse_controller.collapse_started.is_connected(_on_collapse_started):
		collapse_controller.collapse_started.connect(_on_collapse_started)
	if warp_controller != null and not warp_controller.warp_completed.is_connected(_on_warp_completed):
		warp_controller.warp_completed.connect(_on_warp_completed)

func bind_camera_rig(p_camera_rig: CameraRig) -> void:
	camera_rig = p_camera_rig
	_ensure_gameplay_hud()
	if compass_hud != null:
		compass_hud.setup(camera_rig)

func set_gameplay_hud_visible(show_hud: bool) -> void:
	if mass_bar_hud != null:
		mass_bar_hud.visible = show_hud
	if compass_hud != null:
		compass_hud.visible = show_hud
	if collapse_bar_hud != null:
		collapse_bar_hud.set_hud_allowed(show_hud)

func _ensure_gameplay_hud() -> void:
	if blind_vignette == null:
		blind_vignette = get_node_or_null("BlindVignetteOverlay") as _BlindVignetteOverlay
		if blind_vignette == null:
			blind_vignette = _BlindVignetteOverlay.new()
			blind_vignette.name = "BlindVignetteOverlay"
			add_child(blind_vignette)
			move_child(blind_vignette, 0)

	if mass_bar_hud == null:
		mass_bar_hud = get_node_or_null("SlimeMassBarHUD") as _SlimeMassBarHUD
		if mass_bar_hud == null:
			mass_bar_hud = _SlimeMassBarHUD.new()
			mass_bar_hud.name = "SlimeMassBarHUD"
			mass_bar_hud.anchor_left = 0.0
			mass_bar_hud.anchor_top = 0.0
			mass_bar_hud.anchor_right = 0.0
			mass_bar_hud.anchor_bottom = 0.0
			mass_bar_hud.offset_left = 20.0
			mass_bar_hud.offset_top = 18.0
			mass_bar_hud.offset_right = 480.0
			mass_bar_hud.offset_bottom = 82.0
			add_child(mass_bar_hud)
			if _death_overlay != null and _death_overlay.get_parent() == self:
				move_child(mass_bar_hud, _death_overlay.get_index())

	if compass_hud == null:
		compass_hud = get_node_or_null("CompassHUD") as _CompassHUD
		if compass_hud == null:
			compass_hud = _CompassHUD.new()
			compass_hud.name = "CompassHUD"
			var compass_px := float(_CompassHUD.GRID_SIZE * _CompassHUD.PX)
			compass_hud.anchor_left = 1.0
			compass_hud.anchor_top = 0.0
			compass_hud.anchor_right = 1.0
			compass_hud.anchor_bottom = 0.0
			compass_hud.offset_left = -(compass_px + 20.0)
			compass_hud.offset_right = -20.0
			compass_hud.offset_top = 16.0
			compass_hud.offset_bottom = 16.0 + compass_px
			add_child(compass_hud)
			if _death_overlay != null and _death_overlay.get_parent() == self:
				move_child(compass_hud, _death_overlay.get_index())

	if collapse_bar_hud == null:
		collapse_bar_hud = get_node_or_null("CollapseBarHUD") as _CollapseBarHUD
		if collapse_bar_hud == null:
			collapse_bar_hud = _CollapseBarHUD.new()
			collapse_bar_hud.name = "CollapseBarHUD"
			var bar_w := float((_CollapseBarHUD.BAR_WIDTH_UNITS + _CollapseBarHUD.PAD_X_UNITS * 2) * _CollapseBarHUD.PX)
			var bar_h := float((_CollapseBarHUD.BAR_HEIGHT_UNITS + _CollapseBarHUD.PAD_TOP_UNITS + _CollapseBarHUD.PAD_BOTTOM_UNITS) * _CollapseBarHUD.PX)
			collapse_bar_hud.anchor_left = 0.5
			collapse_bar_hud.anchor_top = 0.0
			collapse_bar_hud.anchor_right = 0.5
			collapse_bar_hud.anchor_bottom = 0.0
			collapse_bar_hud.offset_left = -bar_w * 0.5
			collapse_bar_hud.offset_right = bar_w * 0.5
			collapse_bar_hud.offset_top = 18.0
			collapse_bar_hud.offset_bottom = 18.0 + bar_h
			add_child(collapse_bar_hud)
			if _death_overlay != null and _death_overlay.get_parent() == self:
				move_child(collapse_bar_hud, _death_overlay.get_index())

func show_toast(_msg: String, _duration: float = 3.2) -> void:
	# Top/bottom HUD is intentionally hidden to keep the main world view unobstructed.
	_toast_timer = 0.0
	if _toast_lbl != null:
		_toast_lbl.visible = false

func show_milestone(_msg: String = "") -> void:
	if _milestone_banner != null:
		_milestone_banner.visible = false

func update_hud() -> void:
	_hide_top_and_bottom_hud()

func _ensure_spectator_banner() -> void:
	if _spectator_banner != null and is_instance_valid(_spectator_banner):
		return
	_spectator_banner = PanelContainer.new()
	_spectator_banner.name = "SpectatorBanner"
	_spectator_banner.anchor_left = 0.5
	_spectator_banner.anchor_right = 0.5
	_spectator_banner.anchor_top = 0.0
	_spectator_banner.anchor_bottom = 0.0
	_spectator_banner.offset_left = -260.0
	_spectator_banner.offset_right = 260.0
	_spectator_banner.offset_top = 18.0
	_spectator_banner.offset_bottom = 92.0
	_spectator_banner.visible = false
	_spectator_banner.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_spectator_banner)

	var hbox := HBoxContainer.new()
	hbox.alignment = BoxContainer.ALIGNMENT_CENTER
	hbox.add_theme_constant_override("separation", 12)
	_spectator_banner.add_child(hbox)

	_spectator_prev_btn = Button.new()
	_spectator_prev_btn.text = "◀"
	_spectator_prev_btn.custom_minimum_size = Vector2(36, 36)
	_spectator_prev_btn.focus_mode = Control.FOCUS_NONE
	_spectator_prev_btn.pressed.connect(func(): spectate_prev_pressed.emit())
	hbox.add_child(_spectator_prev_btn)

	var vbox := VBoxContainer.new()
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", 3)
	hbox.add_child(vbox)

	_spectator_title_lbl = Label.new()
	_spectator_title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_spectator_title_lbl.add_theme_font_size_override("font_size", 16)
	_spectator_title_lbl.add_theme_color_override("font_color", Color("#8be9d4"))
	_spectator_title_lbl.text = "旁观模式"
	vbox.add_child(_spectator_title_lbl)

	_spectator_hint_lbl = Label.new()
	_spectator_hint_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_spectator_hint_lbl.add_theme_font_size_override("font_size", 12)
	_spectator_hint_lbl.add_theme_color_override("font_color", Color(0.82, 0.86, 0.90, 0.92))
	_spectator_hint_lbl.text = "旁观中"
	vbox.add_child(_spectator_hint_lbl)

	_spectator_next_btn = Button.new()
	_spectator_next_btn.text = "▶"
	_spectator_next_btn.custom_minimum_size = Vector2(36, 36)
	_spectator_next_btn.focus_mode = Control.FOCUS_NONE
	_spectator_next_btn.pressed.connect(func(): spectate_next_pressed.emit())
	hbox.add_child(_spectator_next_btn)

	_UIPanelStyle.apply_chamfer_panel(_spectator_banner, 4, 3, Color(0.07, 0.11, 0.15, 0.92), Color(0.55, 0.90, 0.82, 0.95), 16.0, 10.0)


func set_spectating(active: bool, target_name: String = "", can_switch: bool = false) -> void:
	_ensure_spectator_banner()
	if _spectator_banner != null:
		_spectator_banner.visible = active
	if active:
		if _death_overlay != null:
			_death_overlay.visible = false
		if _spectator_title_lbl != null:
			var label_name := target_name if not target_name.is_empty() else "队友"
			_spectator_title_lbl.text = "旁观模式 — 正在观看 %s" % label_name
		if _spectator_hint_lbl != null:
			if can_switch:
				_spectator_hint_lbl.text = "A/D 切视角 · Q/E 旋转"
			else:
				_spectator_hint_lbl.text = "旁观中 · Q/E 旋转"
		if _spectator_prev_btn != null:
			_spectator_prev_btn.visible = can_switch
		if _spectator_next_btn != null:
			_spectator_next_btn.visible = can_switch


func set_dead(dead: bool, is_multiplayer_wipe: bool = false, is_client: bool = false) -> void:
	_death_is_client_wipe = dead and is_multiplayer_wipe and is_client
	if _death_overlay != null:
		_death_overlay.visible = dead
		if dead:
			if _spectator_banner != null:
				_spectator_banner.visible = false
			var vbox := _death_overlay.get_node_or_null("VBox")
			if vbox != null:
				for c in vbox.get_children():
					if c is Label:
						(c as Label).text = "所有玩家均已阵亡 — 探索失败" if is_multiplayer_wipe else "Slime 质量归零 — 探索失败"
						break
				var btn := vbox.get_node_or_null("RestartButton") as Button
				if btn != null:
					if _death_is_client_wipe:
						btn.text = "返回准备实验室 (离开房间)"
					else:
						btn.text = "重新开始 (返回世界 A)"

func reset_overlays() -> void:
	set_dead(false)
	set_spectating(false)
	_hide_top_and_bottom_hud()
	if collapse_bar_hud != null:
		collapse_bar_hud.reset_state()
	if blind_vignette != null:
		blind_vignette.set_blind_strength(0.0, 0.0)

func _process(delta: float) -> void:
	# Main world top/bottom HUD panels stay hidden; DeathOverlay is driven by set_dead().
	if blind_vignette != null:
		var blind_strength := slime_stats.effects.get_strength("blind") if slime_stats != null and not slime_stats.is_dead else 0.0
		blind_vignette.set_blind_strength(blind_strength, delta)

func _on_collapse_started() -> void:
	pass

func _on_warp_completed(_new_world_id: String) -> void:
	if collapse_bar_hud != null:
		collapse_bar_hud.reset_state()

func _on_player_died() -> void:
	var coop := get_tree().get_first_node_in_group("coop_session")
	if coop == null and get_tree().current_scene != null:
		coop = get_tree().current_scene.get_node_or_null("CoopSession")
	if coop != null and coop.has_method("active") and bool(coop.call("active")):
		# GameRoot handles spectating; the host decides when the team returns to the prep lab.
		return
	set_dead(true, false, false)

func _fmt_time(sec: float) -> String:
	var s := int(ceil(maxf(sec, 0.0)))
	var m := floori(float(s) / 60.0)
	var r := s % 60
	return "%02d:%02d" % [m, r]

# Fallback UI builder used only if instantiated bare without hud.tscn
func _build_ui() -> void:
	var tl_panel := PanelContainer.new()
	tl_panel.name = "TopLeftPanel"
	tl_panel.position = Vector2(12, 12)
	tl_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(tl_panel)
	var tl_v := VBoxContainer.new()
	tl_v.name = "VBox"
	tl_panel.add_child(tl_v)
	_stats_lbl = Label.new()
	_stats_lbl.name = "StatsLabel"
	_stats_lbl.add_theme_font_size_override("font_size", 16)
	tl_v.add_child(_stats_lbl)
	_buff_lbl = Label.new()
	_buff_lbl.name = "BuffLabel"
	_buff_lbl.add_theme_font_size_override("font_size", 15)
	tl_v.add_child(_buff_lbl)

	var tc_box := VBoxContainer.new()
	tc_box.name = "TopCenterBox"
	tc_box.anchor_left = 0.5
	tc_box.anchor_right = 0.5
	tc_box.offset_left = -280
	tc_box.offset_right = 280
	tc_box.offset_top = 12
	tc_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(tc_box)

	var clock_panel := PanelContainer.new()
	clock_panel.name = "ClockPanel"
	clock_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tc_box.add_child(clock_panel)
	var cp_v := VBoxContainer.new()
	cp_v.name = "VBox"
	cp_v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	clock_panel.add_child(cp_v)
	_world_lbl = Label.new()
	_world_lbl.name = "WorldLabel"
	_world_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_world_lbl.add_theme_font_size_override("font_size", 18)
	cp_v.add_child(_world_lbl)
	_clock_lbl = Label.new()
	_clock_lbl.name = "ClockLabel"
	_clock_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_clock_lbl.add_theme_font_size_override("font_size", 16)
	cp_v.add_child(_clock_lbl)

	_collapse_banner = Label.new()
	_collapse_banner.name = "CollapseBanner"
	_collapse_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_collapse_banner.add_theme_color_override("font_color", Color(1.0, 0.35, 0.55))
	_collapse_banner.visible = false
	tc_box.add_child(_collapse_banner)

	_warp_banner = Label.new()
	_warp_banner.name = "WarpBanner"
	_warp_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_warp_banner.add_theme_font_size_override("font_size", 20)
	_warp_banner.add_theme_color_override("font_color", Color(0.35, 0.92, 1.0))
	_warp_banner.visible = false
	tc_box.add_child(_warp_banner)

	_milestone_banner = PanelContainer.new()
	_milestone_banner.name = "MilestoneBanner"
	_milestone_banner.visible = false
	tc_box.add_child(_milestone_banner)
	var mb_h := HBoxContainer.new()
	mb_h.name = "HBox"
	_milestone_banner.add_child(mb_h)
	var mb_lbl := Label.new()
	mb_lbl.text = "★ 原型核心闭环已达成（已抵达世界 B）！可继续自由探索。"
	mb_lbl.add_theme_color_override("font_color", Color(0.55, 1.0, 0.65))
	mb_h.add_child(mb_lbl)
	var mb_close := Button.new()
	mb_close.name = "CloseButton"
	mb_close.text = "知道了"
	mb_close.pressed.connect(_on_milestone_close)
	mb_h.add_child(mb_close)

	var tr_panel := PanelContainer.new()
	tr_panel.name = "TopRightPanel"
	tr_panel.anchor_left = 1.0
	tr_panel.anchor_right = 1.0
	tr_panel.offset_left = -450
	tr_panel.offset_right = -12
	tr_panel.offset_top = 12
	tr_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(tr_panel)
	var tr_v := VBoxContainer.new()
	tr_v.name = "VBox"
	tr_v.add_theme_constant_override("separation", 6)
	tr_panel.add_child(tr_v)
	var help_lbl := Label.new()
	help_lbl.text = "左键移动/交互 | 右键施法/投掷 | 悬停查看(Shift详情) | 空格蓄力跳\nI储物 | C制作装备 | G便携捣药 | Q/E旋转 | Esc菜单"
	help_lbl.add_theme_font_size_override("font_size", 14)
	tr_v.add_child(help_lbl)
	var tr_btns := HBoxContainer.new()
	tr_btns.name = "Buttons"
	tr_btns.add_theme_constant_override("separation", 8)
	tr_v.add_child(tr_btns)
	var inv_btn := Button.new()
	inv_btn.name = "InventoryButton"
	inv_btn.text = "储物 (I)"
	inv_btn.custom_minimum_size = Vector2(92, 34)
	inv_btn.pressed.connect(_on_inv_btn)
	tr_btns.add_child(inv_btn)
	var craft_btn := Button.new()
	craft_btn.name = "CraftButton"
	craft_btn.text = "制作 (C)"
	craft_btn.custom_minimum_size = Vector2(92, 34)
	craft_btn.pressed.connect(_on_craft_btn)
	tr_btns.add_child(craft_btn)
	var mortar_btn := Button.new()
	mortar_btn.name = "MortarButton"
	mortar_btn.text = "捣药 (G)"
	mortar_btn.custom_minimum_size = Vector2(92, 34)
	mortar_btn.pressed.connect(_on_mortar_btn)
	tr_btns.add_child(mortar_btn)
	var rst_btn := Button.new()
	rst_btn.name = "RestartButton"
	rst_btn.text = "重开"
	rst_btn.custom_minimum_size = Vector2(68, 34)
	rst_btn.pressed.connect(_on_rst_btn)
	tr_btns.add_child(rst_btn)

	var bc_box := VBoxContainer.new()
	bc_box.name = "BottomCenterBox"
	bc_box.anchor_left = 0.5
	bc_box.anchor_right = 0.5
	bc_box.anchor_top = 1.0
	bc_box.anchor_bottom = 1.0
	bc_box.offset_left = -360
	bc_box.offset_right = 360
	bc_box.offset_top = -125
	bc_box.offset_bottom = -14
	bc_box.alignment = BoxContainer.ALIGNMENT_END
	bc_box.add_theme_constant_override("separation", 8)
	bc_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bc_box)

	_toast_lbl = Label.new()
	_toast_lbl.name = "ToastLabel"
	_toast_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast_lbl.add_theme_font_size_override("font_size", 16)
	_toast_lbl.add_theme_color_override("font_color", Color(1.0, 0.92, 0.45))
	_toast_lbl.visible = false
	_toast_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bc_box.add_child(_toast_lbl)

	var hotbar := HBoxContainer.new()
	hotbar.name = "Hotbar"
	hotbar.alignment = BoxContainer.ALIGNMENT_CENTER
	hotbar.add_theme_constant_override("separation", 14)
	hotbar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bc_box.add_child(hotbar)

	_hotbar_gel_btn = Button.new()
	_hotbar_gel_btn.name = "GelButton"
	_hotbar_gel_btn.text = "[1] 凝胶果 ×0 (+4kg)"
	_hotbar_gel_btn.custom_minimum_size = Vector2(210, 40)
	_hotbar_gel_btn.pressed.connect(_on_gel_btn)
	hotbar.add_child(_hotbar_gel_btn)

	_hotbar_potion_btn = Button.new()
	_hotbar_potion_btn.name = "PotionButton"
	_hotbar_potion_btn.text = "[2] 轻跃苔 ×0 (敏捷)"
	_hotbar_potion_btn.custom_minimum_size = Vector2(230, 40)
	_hotbar_potion_btn.pressed.connect(_on_potion_btn)
	hotbar.add_child(_hotbar_potion_btn)

	_death_overlay = PanelContainer.new()
	_death_overlay.name = "DeathOverlay"
	_death_overlay.anchor_left = 0.5
	_death_overlay.anchor_right = 0.5
	_death_overlay.anchor_top = 0.5
	_death_overlay.anchor_bottom = 0.5
	_death_overlay.offset_left = -180
	_death_overlay.offset_right = 180
	_death_overlay.offset_top = -85
	_death_overlay.offset_bottom = 85
	_death_overlay.visible = false
	add_child(_death_overlay)
	var dv := VBoxContainer.new()
	dv.name = "VBox"
	dv.alignment = BoxContainer.ALIGNMENT_CENTER
	dv.add_theme_constant_override("separation", 12)
	_death_overlay.add_child(dv)
	var dlbl := Label.new()
	dlbl.text = "Slime 质量归零 — 探索失败"
	dlbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	dlbl.add_theme_font_size_override("font_size", 20)
	dlbl.add_theme_color_override("font_color", Color(1.0, 0.35, 0.35))
	dv.add_child(dlbl)
	var drst := Button.new()
	drst.name = "RestartButton"
	drst.text = "重新开始 (返回世界 A)"
	drst.pressed.connect(_on_rst_btn)
	dv.add_child(drst)

	_hide_top_and_bottom_hud()
	_style_death_overlay()
	_ensure_spectator_banner()
