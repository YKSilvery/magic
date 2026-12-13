class_name PrepLabTutorialController
extends Node

# ==============================================================================
# Prep Lab Interactive 7-Step Tutorial Controller
# Orchestrates live checkpoints, tutorial props, and anti-softlock recovery.
# ==============================================================================

signal tutorial_started()
signal tutorial_finished(completed: bool)

const _TutorialDialogScript := preload("res://scripts/ui/tutorial_dialog.gd")
const _TRAINING_DUMMY_SCENE := preload("res://scenes/world/training_dummy.tscn")

const STEP_VIEW_MAP := 0
const STEP_HARVEST_BAG := 1
const STEP_WORKBENCH_FORGE := 2
const STEP_MORTAR_HEAL := 3
const STEP_MIX_INFUSE := 4
const STEP_COMBAT_DUMMY := 5
const STEP_WARP_CORE := 6
const TOTAL_STEPS := 7

const DIALOG_WIDTH := 376.0
const DIALOG_ORIGIN := Vector2(18.0, 86.0)
const ALERT_GAP_Y := 10.0
const VIEWPORT_MARGIN := 12.0
const DRONE_BUBBLE_OFFSET_Y := 0.72
const DRONE_BUBBLE_GAP_PX := 14.0
const AUTO_ADVANCE_DELAY_SEC := 1.0

const WATCHDOG_INTERVAL_SEC := 0.6
const RECOVERY_COOLDOWN_SEC := 2.5

const ACCENT_CYAN := Color(0.45, 0.88, 0.98)
const ACCENT_GREEN := Color(0.46, 0.90, 0.62)
const ACCENT_AMBER := Color(0.96, 0.78, 0.38)
const ACCENT_VIOLET := Color(0.76, 0.60, 0.98)
const ACCENT_CORAL := Color(0.98, 0.56, 0.46)
const ACCENT_GOLD := Color(0.98, 0.84, 0.44)

var is_active: bool = false

var _game: Node = null
var _canvas_layer: CanvasLayer = null
var _main_dialog: Control = null
var _alert_dialog: Control = null
var _confirm_layer: CanvasLayer = null

var _current_step: int = -1
var _is_completed_card: bool = false
var _step_elapsed: float = 0.0
var _watchdog_timer: float = 0.0
var _last_recovery_time: float = -10.0
var _step_checkpoints_done: Dictionary = {}
var _auto_advance_pending: bool = false
var _auto_advance_timer: float = 0.0
var _suppressed_by_overlay: bool = false
var _alert_hidden_by_overlay: bool = false

# 3D floating Guide Drone state
var _guide_drone: Node3D = null
var _drone_halo: MeshInstance3D = null
var _drone_base_pos: Vector3 = Vector3(2.2, 1.45, 5.2)
var _drone_target_pos: Vector3 = Vector3(2.2, 1.45, 5.2)
var _drone_bob_t: float = 0.0

# Pre-tutorial state snapshot for clean restoration
var _saved_mass: float = GameConfig.SLIME_INITIAL_MASS
var _saved_core_fuel: float = GameConfig.INITIAL_CORE_FUEL
var _saved_player_pos: Vector3 = Vector3(0.0, 0.15, 4.2)
var _pre_existing_world_items: Dictionary = {}

# Step-local tracking state
var _step_start_yaw: float = 0.0
var _step1_start_harvest_count: int = 0
var _tutorial_resource_nodes: Array[ResourceNode] = []
var _heal_baseline_mass: float = 0.0
var _tutorial_dummy: Node3D = null
var _dummy_start_hits: int = 0
var _fuel_baseline: float = 0.0


func setup(game_root: Node) -> void:
	_game = game_root
	_ensure_ui()


func is_warp_core_fuel_step() -> bool:
	return is_active and _current_step == STEP_WARP_CORE and not _is_completed_card


func request_start_confirmation() -> void:
	if is_active:
		return
	_ensure_confirmation_ui()
	_confirm_layer.visible = true


func close_confirmation() -> void:
	if _confirm_layer != null and is_instance_valid(_confirm_layer):
		_confirm_layer.visible = false


func is_confirmation_open() -> bool:
	return _confirm_layer != null and is_instance_valid(_confirm_layer) and _confirm_layer.visible


func _ensure_confirmation_ui() -> void:
	if _confirm_layer != null and is_instance_valid(_confirm_layer):
		return
	_confirm_layer = CanvasLayer.new()
	_confirm_layer.name = "PrepLabTutorialConfirmLayer"
	_confirm_layer.layer = 30
	_confirm_layer.visible = false
	add_child(_confirm_layer)

	var backdrop := ColorRect.new()
	backdrop.name = "Backdrop"
	backdrop.color = Color(0.05, 0.07, 0.09, 0.45)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_confirm_layer.add_child(backdrop)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_STOP
	backdrop.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(460.0, 0.0)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	UIPanelStyle.apply_pixel_theme_overrides(card)
	UIPanelStyle.frame(card)
	center.add_child(card)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 20)
	margin.add_theme_constant_override("margin_right", 20)
	margin.add_theme_constant_override("margin_top", 18)
	margin.add_theme_constant_override("margin_bottom", 18)
	card.add_child(margin)

	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 14)
	margin.add_child(content)

	var title_lbl := Label.new()
	title_lbl.text = "启动外勤实操教程？"
	title_lbl.add_theme_font_size_override("font_size", 22)
	title_lbl.add_theme_color_override("font_color", UIPanelStyle.INK)
	content.add_child(title_lbl)

	var body_lbl := Label.new()
	body_lbl.text = "确认进入交互式实操教程吗？\n进入后准备空间外部装置将临时收起，全程约 2–3 分钟，可随时点击气泡右上角 × 退出并还原。"
	body_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body_lbl.add_theme_font_size_override("font_size", 15)
	body_lbl.add_theme_color_override("font_color", UIPanelStyle.MUTED)
	content.add_child(body_lbl)

	var btn_row := HBoxContainer.new()
	btn_row.alignment = BoxContainer.ALIGNMENT_END
	btn_row.add_theme_constant_override("separation", 10)
	content.add_child(btn_row)

	var cancel_btn := Button.new()
	cancel_btn.text = "取消"
	cancel_btn.custom_minimum_size = Vector2(96.0, 36.0)
	cancel_btn.pressed.connect(close_confirmation)
	btn_row.add_child(cancel_btn)

	var confirm_btn := Button.new()
	confirm_btn.text = "确认进入"
	confirm_btn.custom_minimum_size = Vector2(124.0, 36.0)
	UIPanelStyle.accent_button(confirm_btn)
	confirm_btn.pressed.connect(_on_confirm_start_pressed)
	btn_row.add_child(confirm_btn)


func _on_confirm_start_pressed() -> void:
	close_confirmation()
	start_tutorial()


func start_tutorial() -> void:
	close_confirmation()
	if _game == null or is_active:
		return
	ItemDatabase.ensure_init()
	_ensure_ui()

	var stats := _get_slime_stats()
	var base := _get_persistent_base()
	var player := _get_player()
	var inv := _get_inventory()
	var prep_lab := _get_prep_lab()
	var exp_map := _get_exploration_map()

	# Snapshot pre-tutorial state
	_saved_mass = stats.mass if stats != null else GameConfig.SLIME_INITIAL_MASS
	_saved_core_fuel = base.core_fuel_units if base != null else GameConfig.INITIAL_CORE_FUEL
	_saved_player_pos = player.global_position if player != null else Vector3(0.0, 0.15, 4.2)
	_pre_existing_world_items.clear()
	var items_parent := _get_world_items_parent()
	if items_parent != null:
		for child in items_parent.get_children():
			_pre_existing_world_items[child.get_instance_id()] = true

	# Clean bag and close any stray panels
	_close_open_panels()
	if inv != null:
		inv.reset()

	# Configure tutorial arena & mini-map chart
	if prep_lab != null and prep_lab.has_method("set_tutorial_arena_mode"):
		prep_lab.call("set_tutorial_arena_mode", true)
	if exp_map != null and exp_map.has_method("setup_tutorial_chart"):
		exp_map.call("setup_tutorial_chart", 28.0)

	# Position player just outside the open base ramp
	_place_player(Vector3(0.0, 0.15, 4.6))

	_connect_game_signals()
	is_active = true
	_is_completed_card = false
	_auto_advance_pending = false
	_auto_advance_timer = 0.0
	_suppressed_by_overlay = false
	_alert_hidden_by_overlay = false
	_tutorial_resource_nodes.clear()
	_tutorial_dummy = null

	_spawn_guide_drone()
	_enter_step(STEP_VIEW_MAP)
	tutorial_started.emit()


func stop_tutorial(completed: bool = false) -> void:
	close_confirmation()
	if not is_active:
		return
	is_active = false
	_is_completed_card = false
	_current_step = -1
	_auto_advance_pending = false
	_auto_advance_timer = 0.0
	_suppressed_by_overlay = false
	_alert_hidden_by_overlay = false

	_disconnect_game_signals()

	if _main_dialog != null and is_instance_valid(_main_dialog):
		_main_dialog.visible = false
	if _alert_dialog != null and is_instance_valid(_alert_dialog):
		_alert_dialog.visible = false

	_despawn_guide_drone()
	_close_open_panels()

	# Free all tutorial-spawned world items & nodes
	var items_parent := _get_world_items_parent()
	if items_parent != null:
		for child in items_parent.get_children():
			if not _pre_existing_world_items.has(child.get_instance_id()):
				child.queue_free()
	_pre_existing_world_items.clear()
	_tutorial_resource_nodes.clear()
	if _tutorial_dummy != null and is_instance_valid(_tutorial_dummy):
		_tutorial_dummy.queue_free()
	_tutorial_dummy = null

	var prep_lab := _get_prep_lab()
	if prep_lab != null and prep_lab.has_method("set_tutorial_arena_mode"):
		prep_lab.call("set_tutorial_arena_mode", false)

	var exp_map := _get_exploration_map()
	if exp_map != null and exp_map.has_method("clear_tutorial_chart"):
		exp_map.call("clear_tutorial_chart")

	var inv := _get_inventory()
	if inv != null:
		inv.reset()

	var stats := _get_slime_stats()
	if stats != null:
		stats.effects.reset()
		stats.set_mass_direct(maxf(GameConfig.SLIME_EMERGENCY_REGEN_THRESHOLD + 5.0, _saved_mass))

	var base := _get_persistent_base()
	if base != null:
		base.core_fuel_units = _saved_core_fuel
		base.fuel_changed.emit(base.core_fuel_units)

	_place_player(Vector3(0.0, 0.15, 4.2))
	tutorial_finished.emit(completed)


func _process(delta: float) -> void:
	if not is_active:
		return
	_update_guide_drone(delta)
	_sync_overlay_visibility()
	_sync_dialog_positions()
	if _is_completed_card:
		return

	_step_elapsed += delta
	_poll_live_checkpoints()

	if _auto_advance_pending:
		_auto_advance_timer -= delta
		if _auto_advance_timer <= 0.0:
			_auto_advance_pending = false
			_auto_advance_timer = 0.0
			if _current_step + 1 < TOTAL_STEPS:
				_enter_step(_current_step + 1)
			else:
				_show_completion_card()
			return

	_watchdog_timer += delta
	if _watchdog_timer >= WATCHDOG_INTERVAL_SEC:
		_watchdog_timer = 0.0
		_run_recovery_watchdog()


# ==============================================================================
# UI Setup & Dialog Wiring
# ==============================================================================

func _ensure_ui() -> void:
	if _canvas_layer != null and is_instance_valid(_canvas_layer):
		return
	_canvas_layer = CanvasLayer.new()
	_canvas_layer.name = "PrepLabTutorialLayer"
	_canvas_layer.layer = 5
	add_child(_canvas_layer)

	_main_dialog = _TutorialDialogScript.new()
	_main_dialog.name = "TutorialMainDialog"
	_main_dialog.position = DIALOG_ORIGIN
	_main_dialog.custom_minimum_size = Vector2(DIALOG_WIDTH, 0.0)
	_main_dialog.size = Vector2(DIALOG_WIDTH, 180.0)
	_main_dialog.visible = false
	_canvas_layer.add_child(_main_dialog)

	_alert_dialog = _TutorialDialogScript.new()
	_alert_dialog.name = "TutorialAlertDialog"
	_alert_dialog.position = DIALOG_ORIGIN + Vector2(0.0, 220.0)
	_alert_dialog.custom_minimum_size = Vector2(DIALOG_WIDTH, 0.0)
	_alert_dialog.size = Vector2(DIALOG_WIDTH, 96.0)
	_alert_dialog.visible = false
	_canvas_layer.add_child(_alert_dialog)

	if _main_dialog.has_signal("exit_requested"):
		_main_dialog.connect("exit_requested", _on_exit_requested)


func _is_fullscreen_overlay_open() -> bool:
	var exp_map := _get_exploration_map()
	if exp_map != null and is_instance_valid(exp_map) and exp_map.visible:
		return true
	var esc_menu := _get_esc_menu()
	if esc_menu != null and is_instance_valid(esc_menu) and esc_menu.visible:
		return true
	return false


func _sync_overlay_visibility() -> void:
	if _main_dialog == null or not is_instance_valid(_main_dialog):
		return
	var suppressed := _is_fullscreen_overlay_open()
	if suppressed:
		if _main_dialog.visible:
			_main_dialog.visible = false
		if _alert_dialog != null and is_instance_valid(_alert_dialog) and _alert_dialog.visible:
			_alert_dialog.visible = false
			_alert_hidden_by_overlay = true
		_suppressed_by_overlay = true
	elif _suppressed_by_overlay:
		_suppressed_by_overlay = false
		_main_dialog.visible = true
		if _alert_hidden_by_overlay and _alert_dialog != null and is_instance_valid(_alert_dialog):
			_alert_dialog.visible = true
		_alert_hidden_by_overlay = false


func _project_drone_bubble_screen_pos() -> Vector2:
	var screen_pos := Vector2(360.0, 260.0)
	if _guide_drone == null or not is_instance_valid(_guide_drone) or not _guide_drone.is_inside_tree():
		return screen_pos
	var anchor_world := _guide_drone.global_position + Vector3(0.0, DRONE_BUBBLE_OFFSET_Y, 0.0)
	var cam_rig := _get_camera_rig()
	var cam: Camera3D = cam_rig.camera if cam_rig != null else null
	if cam != null and not cam.is_position_behind(anchor_world):
		var vp_pos := cam.unproject_position(anchor_world)
		var ov: Vector2 = cam_rig.current_overscan_px
		var sp: Vector2 = cam_rig.subpixel_offset
		var rel := Vector2(
			(vp_pos.x - ov.x - sp.x) / float(GameConfig.RENDER_WIDTH),
			(vp_pos.y - ov.y + sp.y) / float(GameConfig.RENDER_HEIGHT)
		)
		var wd := _get_world_display()
		var rect: Rect2 = wd.get_global_rect() if wd != null else get_viewport().get_visible_rect()
		if rect.size.x <= 0.0 or rect.size.y <= 0.0:
			rect = get_viewport().get_visible_rect()
		screen_pos = rect.position + rel * rect.size
	return screen_pos


func _sync_dialog_positions() -> void:
	if _main_dialog == null or not is_instance_valid(_main_dialog):
		return
	var vp := get_viewport()
	if vp == null:
		return
	var vp_size := vp.get_visible_rect().size
	if vp_size.x <= 0.0 or vp_size.y <= 0.0:
		return

	var screen_pos := _project_drone_bubble_screen_pos()
	var main_w := maxf(_main_dialog.size.x, DIALOG_WIDTH)
	var main_h := maxf(_main_dialog.size.y, _main_dialog.get_combined_minimum_size().y)

	var main_x := clampf(
		screen_pos.x - main_w * 0.5,
		VIEWPORT_MARGIN,
		maxf(VIEWPORT_MARGIN, vp_size.x - main_w - VIEWPORT_MARGIN)
	)
	var main_y := clampf(
		screen_pos.y - main_h - DRONE_BUBBLE_GAP_PX,
		VIEWPORT_MARGIN,
		maxf(VIEWPORT_MARGIN, vp_size.y - main_h - VIEWPORT_MARGIN)
	)
	_main_dialog.position = Vector2(main_x, main_y)

	if _alert_dialog != null and is_instance_valid(_alert_dialog) and _alert_dialog.visible:
		var alert_w := maxf(_alert_dialog.size.x, DIALOG_WIDTH)
		var alert_h := maxf(_alert_dialog.size.y, _alert_dialog.get_combined_minimum_size().y)
		var alert_x := clampf(
			main_x + (main_w - alert_w) * 0.5,
			VIEWPORT_MARGIN,
			maxf(VIEWPORT_MARGIN, vp_size.x - alert_w - VIEWPORT_MARGIN)
		)
		var above_y := main_y - alert_h - ALERT_GAP_Y
		var alert_y := above_y
		if above_y < VIEWPORT_MARGIN:
			alert_y = main_y + main_h + ALERT_GAP_Y
		alert_y = clampf(
			alert_y,
			VIEWPORT_MARGIN,
			maxf(VIEWPORT_MARGIN, vp_size.y - alert_h - VIEWPORT_MARGIN)
		)
		_alert_dialog.position = Vector2(alert_x, alert_y)


func _show_recovery_alert(title: String, body: String, badge: String = "补给提示", accent: Color = ACCENT_AMBER) -> void:
	if _alert_dialog == null or not is_instance_valid(_alert_dialog):
		return
	_alert_dialog.call("show_alert", title, body, badge, accent, 6.5)
	_sync_overlay_visibility()
	_sync_dialog_positions()


func _on_exit_requested() -> void:
	if not is_active:
		return
	stop_tutorial(_is_completed_card)


# ==============================================================================
# 3D Guide Drone
# ==============================================================================

func _spawn_guide_drone() -> void:
	_despawn_guide_drone()
	var parent: Node = null
	var prep_lab := _get_prep_lab()
	if prep_lab != null and prep_lab.has_method("get_tutorial_props_root"):
		parent = prep_lab.call("get_tutorial_props_root") as Node
	if parent == null:
		parent = _get_world_items_parent()
	if parent == null:
		return

	var drone := Node3D.new()
	drone.name = "TutorialGuideDrone"

	# Dark slate floating orb body
	var body_mesh := MeshInstance3D.new()
	body_mesh.name = "OrbBody"
	var sphere := SphereMesh.new()
	sphere.radius = 0.32
	sphere.height = 0.64
	sphere.radial_segments = 24
	sphere.rings = 12
	body_mesh.mesh = sphere
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.16, 0.20, 0.27)
	body_mat.metallic = 0.45
	body_mat.roughness = 0.32
	body_mesh.material_override = body_mat
	drone.add_child(body_mesh)

	# Glowing cyan visor
	var visor_mesh := MeshInstance3D.new()
	visor_mesh.name = "Visor"
	var visor_box := BoxMesh.new()
	visor_box.size = Vector3(0.36, 0.12, 0.14)
	visor_mesh.mesh = visor_box
	visor_mesh.position = Vector3(0.0, 0.03, 0.26)
	var visor_mat := StandardMaterial3D.new()
	visor_mat.albedo_color = Color(0.35, 0.94, 1.0)
	visor_mat.emission_enabled = true
	visor_mat.emission = Color(0.28, 0.88, 1.0)
	visor_mat.emission_energy_multiplier = 2.4
	visor_mat.roughness = 0.15
	visor_mesh.material_override = visor_mat
	drone.add_child(visor_mesh)

	# Orbiting halo ring
	var halo_mesh := MeshInstance3D.new()
	halo_mesh.name = "HaloRing"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.41
	torus.outer_radius = 0.48
	torus.rings = 24
	torus.ring_segments = 12
	halo_mesh.mesh = torus
	halo_mesh.rotation_degrees = Vector3(14.0, 0.0, -10.0)
	var halo_mat := StandardMaterial3D.new()
	halo_mat.albedo_color = Color(0.45, 0.90, 1.0)
	halo_mat.emission_enabled = true
	halo_mat.emission = Color(0.36, 0.86, 1.0)
	halo_mat.emission_energy_multiplier = 1.6
	halo_mat.metallic = 0.3
	halo_mat.roughness = 0.25
	halo_mesh.material_override = halo_mat
	drone.add_child(halo_mesh)

	# Subtle cyan ambient glow
	var light := OmniLight3D.new()
	light.name = "DroneGlow"
	light.light_color = Color(0.45, 0.90, 1.0)
	light.light_energy = 0.9
	light.omni_range = 3.2
	light.shadow_enabled = false
	drone.add_child(light)

	_drone_target_pos = _get_step_drone_target(STEP_VIEW_MAP)
	_drone_base_pos = _drone_target_pos
	_drone_bob_t = 0.0
	drone.position = _drone_base_pos
	parent.add_child(drone)

	_guide_drone = drone
	_drone_halo = halo_mesh


func _despawn_guide_drone() -> void:
	if _guide_drone != null and is_instance_valid(_guide_drone):
		_guide_drone.queue_free()
	_guide_drone = null
	_drone_halo = null


func _get_step_drone_target(step_index: int) -> Vector3:
	match step_index:
		STEP_VIEW_MAP:
			return Vector3(2.2, 1.45, 5.2)
		STEP_HARVEST_BAG:
			return Vector3(0.0, 1.55, 6.4)
		STEP_WORKBENCH_FORGE:
			var wb := _find_world_workbench()
			if wb != null:
				return wb.global_position + Vector3(1.1, 1.45, -0.4)
			return Vector3(1.8, 1.55, 5.0)
		STEP_MORTAR_HEAL:
			return Vector3(-1.6, 1.55, 5.0)
		STEP_MIX_INFUSE:
			return Vector3(1.6, 1.55, 5.0)
		STEP_COMBAT_DUMMY:
			return Vector3(1.6, 1.75, 6.8)
		STEP_WARP_CORE:
			return Vector3(0.0, 1.85, 1.5)
	return Vector3(0.0, 1.85, 1.5)


func _update_guide_drone(delta: float) -> void:
	if _guide_drone == null or not is_instance_valid(_guide_drone):
		return
	if _current_step == STEP_WORKBENCH_FORGE:
		var wb := _find_world_workbench()
		if wb != null:
			_drone_target_pos = wb.global_position + Vector3(1.1, 1.45, -0.4)

	_drone_bob_t += delta
	_drone_base_pos = _drone_base_pos.lerp(_drone_target_pos, minf(1.0, delta * 4.5))
	var bob_y := sin(_drone_bob_t * 2.6) * 0.12
	_guide_drone.position = _drone_base_pos + Vector3(0.0, bob_y, 0.0)

	if _drone_halo != null and is_instance_valid(_drone_halo):
		_drone_halo.rotate_y(delta * 1.4)

	var player := _get_player()
	if player != null and is_instance_valid(player) and _guide_drone.is_inside_tree():
		var to_player := player.global_position - _guide_drone.global_position
		to_player.y = 0.0
		if to_player.length_squared() > 0.01:
			var target_yaw := atan2(to_player.x, to_player.z)
			_guide_drone.rotation.y = lerp_angle(_guide_drone.rotation.y, target_yaw, minf(1.0, delta * 5.0))


# ==============================================================================
# Step Transitions & Setup
# ==============================================================================

func _enter_step(step_index: int) -> void:
	_current_step = step_index
	_is_completed_card = false
	_step_elapsed = 0.0
	_watchdog_timer = 0.0
	_last_recovery_time = -10.0
	_auto_advance_pending = false
	_auto_advance_timer = 0.0
	_alert_hidden_by_overlay = false
	_step_checkpoints_done.clear()

	if _alert_dialog != null and is_instance_valid(_alert_dialog):
		_alert_dialog.visible = false

	_drone_target_pos = _get_step_drone_target(step_index)

	var badge := "步骤 %d / %d" % [step_index + 1, TOTAL_STEPS]

	match step_index:
		STEP_VIEW_MAP:
			_setup_step_view_map(badge)
		STEP_HARVEST_BAG:
			_setup_step_harvest_bag(badge)
		STEP_WORKBENCH_FORGE:
			_setup_step_workbench_forge(badge)
		STEP_MORTAR_HEAL:
			_setup_step_mortar_heal(badge)
		STEP_MIX_INFUSE:
			_setup_step_mix_infuse(badge)
		STEP_COMBAT_DUMMY:
			_setup_step_combat_dummy(badge)
		STEP_WARP_CORE:
			_setup_step_warp_core(badge)
		_:
			_show_completion_card()
			return

	if _main_dialog != null and is_instance_valid(_main_dialog) and _main_dialog.has_method("set_footer_button"):
		_main_dialog.call("set_footer_button", false)
	_sync_overlay_visibility()
	_sync_dialog_positions()


func _setup_step_view_map(badge: String) -> void:
	var cam := _get_camera_rig()
	_step_start_yaw = cam.yaw_angle if cam != null else 0.0
	_spawn_world_item(ItemInstance.new("mat_crystal", 1, 100.0), Vector3(2.5, 0.3, 5.8))

	_main_dialog.call(
		"show_message",
		"视角观察与小地图标点",
		"欢迎来到准备空间教学！先熟悉观察世界的基本操作：旋转镜头、查看物品详情、高亮附近掉落物，并在小地图上标记路径点。",
		badge,
		ACCENT_CYAN,
		false
	)
	_main_dialog.call("set_checkpoints", [
		{"id": "cam_rotate", "label": "按 Q / E 旋转视角", "done": false},
		{"id": "shift_hover", "label": "鼠标悬停任意物体并按住 Shift 查看详情", "done": false},
		{"id": "ctrl_highlight", "label": "按 Ctrl 高亮附近物品", "done": false},
		{"id": "map_waypoint", "label": "按 M 打开小地图并右键标记路径点", "done": false},
	])


func _setup_step_harvest_bag(badge: String) -> void:
	_tutorial_resource_nodes.clear()
	_spawn_tutorial_resource_node("mat_gel", 2, Vector3(-2.8, 0.0, 6.2))
	_spawn_tutorial_resource_node("mat_wood", 2, Vector3(2.8, 0.0, 6.2))
	_step1_start_harvest_count = _count_owned_item("mat_gel") + _count_owned_item("mat_wood")

	_main_dialog.call(
		"show_message",
		"移动、采集与背包",
		"左键点击地面即可移动（长按空格可蓄力跳跃）。门外已生成两组测试资源点，左键点击采集并将材料收入背包，然后按 I 或 Tab 打开背包查看。",
		badge,
		ACCENT_GREEN,
		false
	)
	_main_dialog.call("set_checkpoints", [
		{"id": "harvest", "label": "左键点击门外资源并采集入包", "done": false},
		{"id": "open_bag", "label": "按 I 或 Tab 打开背包查看物品", "done": false},
	])


func _setup_step_workbench_forge(badge: String) -> void:
	_grant_item_safe("mat_wood", 6)
	_grant_item_safe("mat_resin", 2)
	_grant_item_safe("mat_pebble", 2)

	_main_dialog.call(
		"show_message",
		"工作台与蓄力锻造",
		"已发放木材、树脂与石子。先按 C 制作并放置【简易工作台】，再点击地面工作台，把握蓄力条时机落锤锻造一把工具！",
		badge,
		ACCENT_AMBER,
		false
	)
	_main_dialog.call("set_checkpoints", [
		{"id": "craft_wb", "label": "按 C 打开制作面板，制作【简易工作台】", "done": false},
		{"id": "forge_tool", "label": "点击地面工作台，把握蓄力条时机制作【粗制斧头】", "done": false},
	])
	if _has_world_workbench():
		_mark_checkpoint("craft_wb")


func _setup_step_mortar_heal(badge: String) -> void:
	_grant_item_safe("stone_mortar", 1)
	_grant_item_safe("wood_bowl", 1)
	_grant_item_safe("mat_gel", 3)

	var stats := _get_slime_stats()
	if stats != null:
		var target_mass := maxf(GameConfig.SLIME_EMERGENCY_REGEN_THRESHOLD + 2.5, stats.mass * 0.78)
		stats.set_mass_direct(target_mass)
		_heal_baseline_mass = stats.mass
	else:
		_heal_baseline_mass = 0.0

	_main_dialog.call(
		"show_message",
		"研钵捣药与质量回血",
		"史莱姆的质量就是生命！打开背包使用【晶石研钵】将凝胶果捣成【凝胶】药液，再饮用凝胶恢复质量。",
		badge,
		ACCENT_GREEN,
		false
	)
	_main_dialog.call("set_checkpoints", [
		{"id": "grind_gel", "label": "用【晶石研钵】把凝胶果捣成【凝胶】药液", "done": false},
		{"id": "heal_mass", "label": "饮用【凝胶】恢复史莱姆质量（质量即生命）", "done": false},
	])


func _setup_step_mix_infuse(badge: String) -> void:
	_grant_filled_container("glass_vial", {"magic_glycerin": 1.5})
	_grant_filled_container("glass_vial", {"adhesion_juice": 1.5})
	var wand := WandAssembly.create_starter_simple_wand()
	WandAssembly.set_inlet_bottle(wand, null, 0)
	_grant_instance_safe(wand)

	_main_dialog.call(
		"show_message",
		"药液混合与法杖注能",
		"不同药液可以自由混合并叠加效果！在背包选中药瓶点击「倾倒」，将两种药液混合并注入【简易法杖】中。",
		badge,
		ACCENT_VIOLET,
		false
	)
	_main_dialog.call("set_checkpoints", [
		{"id": "mix_two", "label": "在背包选中药瓶点「倾倒」，将两种药液混入同一容器或法杖", "done": false},
		{"id": "infuse_wand", "label": "将混合药液（≥2种属性）注能进【简易法杖】", "done": false},
	])
	_evaluate_inventory_checkpoints()


func _setup_step_combat_dummy(badge: String) -> void:
	_spawn_tutorial_dummy()
	if not _has_mixed_charged_wand():
		_grant_filled_wand({"magic_glycerin": 0.8, "adhesion_juice": 0.8})
	_grant_filled_container("glass_vial", {"bubble_water": 0.8, "magic_glycerin": 0.8})

	_main_dialog.call(
		"show_message",
		"混合法杖与药瓶实战",
		"门外已架设【训练假人】！在背包将注能法杖装备至主手后右键施法，或手持药瓶按住右键瞄准投掷，累计命中假人 2 次。",
		badge,
		ACCENT_CORAL,
		false
	)
	_main_dialog.call("set_checkpoints", [
		{"id": "hit_dummy", "label": "用注能法杖施法或按住右键瞄准投掷药瓶命中门外【训练假人】2 次", "done": false},
	])


func _setup_step_warp_core(badge: String) -> void:
	_grant_filled_container("glass_vial", {"fuel": 3.0})
	var base := _get_persistent_base()
	_fuel_baseline = base.core_fuel_units if base != null else 0.0

	_main_dialog.call(
		"show_message",
		"基地跃迁核心与大世界节奏",
		"探索大世界时，你需要采集资源、调制燃料并在坍缩来临前返回基地注入核心跃迁。现在走进基地舱内，点击【跃迁核心】注入这瓶燃料！",
		badge,
		ACCENT_GOLD,
		false
	)
	_main_dialog.call("set_checkpoints", [
		{"id": "fuel_core", "label": "走进基地舱内，点击【跃迁核心】注入【跃迁燃料】", "done": false},
	])


func _show_completion_card() -> void:
	_is_completed_card = true
	_auto_advance_pending = false
	_auto_advance_timer = 0.0
	_alert_hidden_by_overlay = false
	if _alert_dialog != null and is_instance_valid(_alert_dialog):
		_alert_dialog.visible = false
	_main_dialog.call(
		"show_message",
		"恭喜完成准备空间教学！",
		"你已掌握核心生存与炼金循环：\n1. 探索采集资源 → 锻造工具与研钵捣药，维持质量与补给。\n2. 自由混合药液 → 注能法杖或投掷药瓶应对野外威胁。\n3. 赶在世界坍缩前携燃料返回基地 → 注入跃迁核心前往下一世界！",
		"教学完成",
		ACCENT_GOLD,
		false
	)
	_main_dialog.call("set_checkpoints", [])
	if _main_dialog.has_method("set_footer_button"):
		_main_dialog.call("set_footer_button", true, "完成并返回准备空间", true)
	_sync_overlay_visibility()
	_sync_dialog_positions()


func _mark_checkpoint(checkpoint_id: String) -> void:
	if not is_active or _is_completed_card:
		return
	if _step_checkpoints_done.get(checkpoint_id, false):
		return
	_step_checkpoints_done[checkpoint_id] = true
	if _main_dialog != null and is_instance_valid(_main_dialog):
		_main_dialog.call("update_checkpoint", checkpoint_id, true)
		if _current_step == STEP_WARP_CORE and checkpoint_id == "fuel_core":
			_show_completion_card()
			return
		if bool(_main_dialog.call("are_all_checkpoints_done")) and not _auto_advance_pending:
			_auto_advance_pending = true
			_auto_advance_timer = AUTO_ADVANCE_DELAY_SEC


# ==============================================================================
# Live Polling & Signal Handlers
# ==============================================================================

func _poll_live_checkpoints() -> void:
	match _current_step:
		STEP_VIEW_MAP:
			var cam := _get_camera_rig()
			if cam != null and absf(angle_difference(_step_start_yaw, cam.yaw_angle)) >= 0.28:
				_mark_checkpoint("cam_rotate")
			var tooltip := _get_hover_tooltip()
			if Input.is_key_pressed(KEY_SHIFT) and tooltip != null and tooltip.visible:
				_mark_checkpoint("shift_hover")
			if Input.is_key_pressed(KEY_CTRL):
				_mark_checkpoint("ctrl_highlight")
			var exp_map := _get_exploration_map()
			if exp_map != null and exp_map.has_method("has_local_waypoint") and bool(exp_map.call("has_local_waypoint")):
				_mark_checkpoint("map_waypoint")

		STEP_HARVEST_BAG:
			var inv_ui := _get_inventory_ui()
			if inv_ui != null and inv_ui.visible:
				_mark_checkpoint("open_bag")
			if not _step_checkpoints_done.get("harvest", false):
				var cur := _count_owned_item("mat_gel") + _count_owned_item("mat_wood")
				if cur > _step1_start_harvest_count:
					_mark_checkpoint("harvest")

		STEP_WORKBENCH_FORGE:
			if not _step_checkpoints_done.get("craft_wb", false) and _has_world_workbench():
				_mark_checkpoint("craft_wb")

		STEP_MORTAR_HEAL:
			var stats := _get_slime_stats()
			if stats != null and stats.mass > _heal_baseline_mass + 0.15:
				_mark_checkpoint("heal_mass")

		STEP_COMBAT_DUMMY:
			if _tutorial_dummy != null and is_instance_valid(_tutorial_dummy):
				var cur_hits := int(_tutorial_dummy.get("hits"))
				if cur_hits - _dummy_start_hits >= 2:
					_mark_checkpoint("hit_dummy")

		STEP_WARP_CORE:
			var base := _get_persistent_base()
			if base != null and base.core_fuel_units > _fuel_baseline + 0.05:
				_mark_checkpoint("fuel_core")


func _evaluate_inventory_checkpoints() -> void:
	if not is_active or _is_completed_card:
		return
	match _current_step:
		STEP_HARVEST_BAG:
			var cur := _count_owned_item("mat_gel") + _count_owned_item("mat_wood")
			if cur > _step1_start_harvest_count:
				_mark_checkpoint("harvest")
		STEP_MORTAR_HEAL:
			if _has_liquid_in_inventory("gel_paste"):
				_mark_checkpoint("grind_gel")
		STEP_MIX_INFUSE:
			for item in _get_all_owned_items():
				var distinct := _distinct_liquid_count(item)
				if distinct >= 2 and item.get_contents_total_units() > 0.05:
					_mark_checkpoint("mix_two")
					if item.item_id == "simple_wand":
						_mark_checkpoint("infuse_wand")


func _on_item_crafted(item_id: String, _count: int, _durability: float) -> void:
	if not is_active or _is_completed_card:
		return
	if _current_step == STEP_WORKBENCH_FORGE:
		if item_id == "simple_workbench":
			_mark_checkpoint("craft_wb")
		else:
			_mark_checkpoint("forge_tool")


func _on_brew_completed(_recipe_id: String, _yield_count: int, output_id: String) -> void:
	if not is_active or _is_completed_card:
		return
	if _current_step == STEP_MORTAR_HEAL:
		if output_id == "gel_paste" or _has_liquid_in_inventory("gel_paste"):
			_mark_checkpoint("grind_gel")


func _on_inventory_changed() -> void:
	_evaluate_inventory_checkpoints()


func _on_dose_consumed(sample: Dictionary, _vessel_radius: float, effect_context: Dictionary) -> void:
	if not is_active or _is_completed_card:
		return
	if _current_step == STEP_MORTAR_HEAL:
		var effects := InteractionResolver.dose_effects(sample, effect_context)
		if float(effects.get("heal_fraction", 0.0)) > 0.0 or float(effects.get("heal", 0.0)) > 0.0:
			_mark_checkpoint("heal_mass")


func _on_fuel_changed(new_fuel: float) -> void:
	if not is_active or _is_completed_card:
		return
	if _current_step == STEP_WARP_CORE and new_fuel > _fuel_baseline + 0.05:
		_mark_checkpoint("fuel_core")


func _on_waypoint_changed(active: bool, _world_xz: Vector2, _color: Color) -> void:
	if not is_active or _is_completed_card:
		return
	if _current_step == STEP_VIEW_MAP and active:
		_mark_checkpoint("map_waypoint")


func _on_mass_changed(new_mass: float, _old_mass: float) -> void:
	if not is_active or _is_completed_card:
		return
	if _current_step == STEP_MORTAR_HEAL and new_mass > _heal_baseline_mass + 0.15:
		_mark_checkpoint("heal_mass")


# ==============================================================================
# Anti-Softlock Recovery Watchdog & Manual Supply
# ==============================================================================

func _run_recovery_watchdog() -> void:
	if _step_elapsed - _last_recovery_time < RECOVERY_COOLDOWN_SEC:
		return

	match _current_step:
		STEP_HARVEST_BAG:
			if not _step_checkpoints_done.get("harvest", false):
				var any_alive := false
				for rn in _tutorial_resource_nodes:
					if is_instance_valid(rn) and rn.is_harvestable():
						any_alive = true
						break
				if not any_alive and not _has_ground_item_ids(["mat_gel", "mat_wood"]):
					_last_recovery_time = _step_elapsed
					_spawn_tutorial_resource_node("mat_gel", 2, Vector3(-2.6, 0.0, 6.2))
					_show_recovery_alert(
						"资源点已重新补充",
						"门外的资源好像采空或弄丢啦？别担心，实验室已为你重新生成了一处凝胶果资源点！"
					)

		STEP_WORKBENCH_FORGE:
			var wb_done := bool(_step_checkpoints_done.get("craft_wb", false))
			var forge_done := bool(_step_checkpoints_done.get("forge_tool", false))
			if not wb_done:
				if (_count_owned_item("mat_wood") < 3 or _count_owned_item("mat_resin") < 2) and not _has_world_workbench():
					_last_recovery_time = _step_elapsed
					_ensure_min_item_count("mat_wood", 6)
					_ensure_min_item_count("mat_resin", 2)
					_show_recovery_alert(
						"材料已补发",
						"制作工作台的材料好像不够或弄丢啦？别担心，实验室已重新补发朽木和树脂！"
					)
			elif not forge_done:
				var need_wb := not _has_world_workbench()
				var need_mats := _count_owned_item("mat_pebble") < 2 or _count_owned_item("mat_wood") < 2
				if need_wb or need_mats:
					_last_recovery_time = _step_elapsed
					if need_wb:
						_spawn_world_workbench(Vector3(0.0, 0.15, 5.8))
					_ensure_min_item_count("mat_pebble", 2)
					_ensure_min_item_count("mat_wood", 2)
					_show_recovery_alert(
						"锻造物资已补齐",
						"工作台敲坏了或材料用完啦？没关系，已为你补齐锻造材料！"
					)

		STEP_MORTAR_HEAL:
			var grind_done := bool(_step_checkpoints_done.get("grind_gel", false))
			var heal_done := bool(_step_checkpoints_done.get("heal_mass", false))
			if not grind_done:
				var has_mortar := _has_mortar_in_inventory()
				var has_container := _has_container_in_inventory()
				var has_gel_source := _count_owned_item("mat_gel") > 0 or _has_liquid_in_inventory("gel_paste")
				if not has_mortar or not has_container or not has_gel_source:
					_last_recovery_time = _step_elapsed
					if not has_mortar:
						_grant_item_safe("stone_mortar", 1)
					if not has_container:
						_grant_item_safe("wood_bowl", 1)
					if _count_owned_item("mat_gel") <= 0:
						_grant_item_safe("mat_gel", 3)
					_show_recovery_alert(
						"捣药工具与凝胶果已补发",
						"凝胶果不小心吃光了，或者研钵/木碗丢在地上啦？已重新补发研钵、木碗与凝胶果！"
					)
			elif not heal_done:
				if not _has_liquid_in_inventory("gel_paste") and _count_owned_item("mat_gel") <= 0:
					_last_recovery_time = _step_elapsed
					_grant_filled_container("wood_bowl", {"gel_paste": 1.0})
					_show_recovery_alert(
						"凝胶药液已补发",
						"凝胶药液好像洒掉了？给你重新补一碗凝胶，喝一口感受回血吧！"
					)

		STEP_MIX_INFUSE:
			if _step_elapsed < 1.0:
				return
			if not _step_checkpoints_done.get("infuse_wand", false):
				var distinct_types := _count_total_distinct_liquids_in_inventory()
				var has_wand := _owns_item_id("simple_wand")
				if distinct_types < 2 or not has_wand:
					_last_recovery_time = _step_elapsed
					if distinct_types < 2:
						_grant_filled_container("glass_vial", {"magic_glycerin": 1.5})
						_grant_filled_container("glass_vial", {"adhesion_juice": 1.5})
					if not has_wand:
						var wand := WandAssembly.create_starter_simple_wand()
						WandAssembly.set_inlet_bottle(wand, null, 0)
						_grant_instance_safe(wand)
					_show_recovery_alert(
						"药液与法杖已补发",
						"哎呀，药水是不是不小心喝掉或洒光了？别慌，实验室立刻给你补发两瓶不同属性的药液和简易法杖！"
					)

		STEP_COMBAT_DUMMY:
			if not _step_checkpoints_done.get("hit_dummy", false):
				if not _has_charged_wand() and not _has_filled_throwable():
					_last_recovery_time = _step_elapsed
					_refill_or_grant_combat_wand()
					_grant_filled_container("glass_vial", {"bubble_water": 0.8, "magic_glycerin": 0.8})
					_show_recovery_alert(
						"混合药液已续杯",
						"法杖药液和药瓶都用空啦！已为你免费续杯混合法杖与投掷药瓶，继续试试看吧！"
					)

		STEP_WARP_CORE:
			if not _step_checkpoints_done.get("fuel_core", false):
				if not _has_liquid_in_inventory("fuel"):
					_last_recovery_time = _step_elapsed
					_grant_filled_container("glass_vial", {"fuel": 3.0})
					_show_recovery_alert(
						"跃迁燃料已补发",
						"跃迁燃料好像不见了？重新给你送来一瓶燃料，回基地舱内注入核心吧！"
					)


# ==============================================================================
# Spawning & Inventory Helpers
# ==============================================================================

func _spawn_world_item(inst: ItemInstance, pos: Vector3) -> PhysicalItem:
	var ic := _get_interaction_controller()
	if ic != null and ic.has_method("spawn_physical_item"):
		return ic.spawn_physical_item(inst, pos, Vector3.ZERO)
	return null


func _spawn_world_workbench(pos: Vector3) -> PhysicalItem:
	return _spawn_world_item(ItemInstance.new("simple_workbench", 1, 100.0), pos)


func _spawn_tutorial_resource_node(item_id: String, yield_amt: int, pos: Vector3) -> ResourceNode:
	var parent := _get_world_items_parent()
	if parent == null:
		return null
	var rn := ResourceNode.new()
	rn.item_id = item_id
	rn.max_yield = yield_amt
	rn.position = pos
	parent.add_child(rn)
	rn.setup(item_id, yield_amt)
	_tutorial_resource_nodes.append(rn)
	return rn


func _spawn_tutorial_dummy() -> void:
	if _tutorial_dummy != null and is_instance_valid(_tutorial_dummy):
		_tutorial_dummy.queue_free()
	var parent: Node = null
	var prep_lab := _get_prep_lab()
	if prep_lab != null and prep_lab.has_method("get_tutorial_props_root"):
		parent = prep_lab.call("get_tutorial_props_root") as Node
	if parent == null:
		parent = _get_world_items_parent()
	if parent == null:
		return
	var dummy := _TRAINING_DUMMY_SCENE.instantiate() as Node3D
	if dummy == null:
		return
	dummy.name = "TutorialTrainingDummy"
	dummy.position = Vector3(0.0, 0.0, 6.8)
	dummy.rotation_degrees = Vector3(0.0, 180.0, 0.0)
	parent.add_child(dummy)
	_tutorial_dummy = dummy
	_dummy_start_hits = int(dummy.get("hits"))


func _grant_item_safe(item_id: String, count: int) -> void:
	if count <= 0:
		return
	var inv := _get_inventory()
	if inv == null:
		return
	var added := inv.add_item(item_id, count, 100.0)
	var leftover := count - added
	if leftover > 0:
		var player := _get_player()
		var drop_pos := (player.global_position if player != null else Vector3(0.0, 0.15, 4.6)) + Vector3(0.55, 0.35, 0.55)
		_spawn_world_item(ItemInstance.new(item_id, leftover, 100.0), drop_pos)


func _grant_instance_safe(inst: ItemInstance) -> void:
	if inst == null:
		return
	var inv := _get_inventory()
	if inv != null and inv.add_instance(inst):
		return
	var player := _get_player()
	var drop_pos := (player.global_position if player != null else Vector3(0.0, 0.15, 4.6)) + Vector3(0.55, 0.35, 0.55)
	_spawn_world_item(inst, drop_pos)


func _grant_filled_container(container_id: String, parts: Dictionary) -> void:
	var inst := ItemInstance.new(container_id, 1, 100.0)
	inst.add_mixture(parts)
	_grant_instance_safe(inst)


func _grant_filled_wand(parts: Dictionary) -> void:
	var wand := WandAssembly.create_starter_simple_wand()
	var vial := ItemInstance.new("glass_vial", 1, 100.0)
	vial.add_mixture(parts)
	WandAssembly.set_inlet_bottle(wand, vial, 0)
	_grant_instance_safe(wand)


func _refill_or_grant_combat_wand() -> void:
	var inv := _get_inventory()
	if inv == null:
		return
	for item in _get_all_owned_items():
		if item.item_id == "simple_wand":
			item.durability = 100.0
			var asm := WandAssembly.ensure_assembly(item)
			var eval := WandAssembly.evaluate_circuit(item)
			if not bool(eval.get("structural_connected", false)):
				WandAssembly.remove_all_unlocked_modules(item)
				for col in range(int(asm.get("grid_w", 3))):
					WandAssembly.place_module(item, "pipe_straight", col, 1, 0, false)
			var vial := ItemInstance.new("glass_vial", 1, 100.0)
			vial.add_mixture({"magic_glycerin": 0.8, "adhesion_juice": 0.8})
			WandAssembly.set_inlet_bottle(item, vial, 0)
			inv.inventory_changed.emit()
			return
	_grant_filled_wand({"magic_glycerin": 0.8, "adhesion_juice": 0.8})


func _ensure_min_item_count(item_id: String, min_count: int) -> void:
	var have := _count_owned_item(item_id)
	if have < min_count:
		_grant_item_safe(item_id, min_count - have)


func _get_all_owned_items() -> Array[ItemInstance]:
	var out: Array[ItemInstance] = []
	var inv := _get_inventory()
	if inv == null:
		return out
	for s in inv.stacks:
		if s != null:
			out.append(s)
	for slot in inv.hotbar_slots:
		if slot != null:
			out.append(slot)
	return out


func _count_owned_item(item_id: String) -> int:
	var total := 0
	for item in _get_all_owned_items():
		if item.item_id == item_id:
			total += item.count
	return total


func _owns_item_id(item_id: String) -> bool:
	return _count_owned_item(item_id) > 0


func _has_mortar_in_inventory() -> bool:
	for item in _get_all_owned_items():
		var def := item.get_def()
		if def != null and def.is_mortar_tool and item.durability > 0.001:
			return true
	return false


func _has_container_in_inventory() -> bool:
	for item in _get_all_owned_items():
		if item.get_container_capacity() > 0.0 and item.durability > 0.001:
			return true
	return false


func _get_item_liquid_contents(item: ItemInstance) -> Dictionary:
	if item == null:
		return {}
	return item.get_contents_unit_effects()


func _has_liquid_in_inventory(liquid_id: String) -> bool:
	for item in _get_all_owned_items():
		if liquid_id == "fuel":
			if item.is_warp_fuel():
				return true
		elif item.refinement_units(liquid_id) > 0.01:
			return true
	return false


func _distinct_liquid_count(item: ItemInstance) -> int:
	if item == null:
		return 0
	var liquid_contents := _get_item_liquid_contents(item)
	var count := 0
	for k in liquid_contents:
		if float(liquid_contents[k]) > 0.005:
			count += 1
	return count


func _count_total_distinct_liquids_in_inventory() -> int:
	var seen: Dictionary = {}
	for item in _get_all_owned_items():
		var liquid_contents := _get_item_liquid_contents(item)
		for k in liquid_contents:
			if float(liquid_contents[k]) > 0.005:
				seen[k] = true
	return seen.size()


func _has_charged_wand() -> bool:
	for item in _get_all_owned_items():
		var def := item.get_def()
		if def != null and def.is_wand() and not item.is_broken() and item.get_contents_total_units() >= 0.05:
			return true
	return false


func _has_mixed_charged_wand() -> bool:
	for item in _get_all_owned_items():
		var def := item.get_def()
		if def != null and def.is_wand() and not item.is_broken() and item.get_contents_total_units() >= 0.05 and _distinct_liquid_count(item) >= 2:
			return true
	return false


func _has_ground_item_ids(item_ids: Array[String]) -> bool:
	var items_parent := _get_world_items_parent()
	if items_parent == null:
		return false
	for child in items_parent.get_children():
		if is_instance_valid(child) and child is PhysicalItem:
			var pi := child as PhysicalItem
			if pi.item_id in item_ids:
				return true
	return false


func _has_filled_throwable() -> bool:
	for item in _get_all_owned_items():
		if item.item_id == "glass_vial" and item.get_contents_total_units() >= 0.05:
			return true
	return false


func _find_world_workbench() -> Node3D:
	var tree := get_tree()
	if tree == null:
		return null
	for node in tree.get_nodes_in_group("crafting_stations"):
		if is_instance_valid(node) and node is PhysicalItem:
			var pi := node as PhysicalItem
			if pi.item_id == "simple_workbench" and pi.durability > 0.001:
				return pi
	return null


func _has_world_workbench() -> bool:
	return _find_world_workbench() != null


# ==============================================================================
# Signal Connection & GameRoot Accessors
# ==============================================================================

func _connect_game_signals() -> void:
	var crafting_ui := _get_crafting_ui()
	if crafting_ui != null and not crafting_ui.item_crafted.is_connected(_on_item_crafted):
		crafting_ui.item_crafted.connect(_on_item_crafted)

	var brewing_ui := _get_brewing_ui()
	if brewing_ui != null and not brewing_ui.craft_completed.is_connected(_on_brew_completed):
		brewing_ui.craft_completed.connect(_on_brew_completed)

	var inv := _get_inventory()
	if inv != null:
		if not inv.inventory_changed.is_connected(_on_inventory_changed):
			inv.inventory_changed.connect(_on_inventory_changed)
		if not inv.dose_consumed.is_connected(_on_dose_consumed):
			inv.dose_consumed.connect(_on_dose_consumed)

	var base := _get_persistent_base()
	if base != null and not base.fuel_changed.is_connected(_on_fuel_changed):
		base.fuel_changed.connect(_on_fuel_changed)

	var exp_map := _get_exploration_map()
	if exp_map != null and exp_map.has_signal("local_waypoint_changed"):
		if not exp_map.is_connected("local_waypoint_changed", _on_waypoint_changed):
			exp_map.connect("local_waypoint_changed", _on_waypoint_changed)

	var stats := _get_slime_stats()
	if stats != null and not stats.mass_changed.is_connected(_on_mass_changed):
		stats.mass_changed.connect(_on_mass_changed)


func _disconnect_game_signals() -> void:
	var crafting_ui := _get_crafting_ui()
	if crafting_ui != null and crafting_ui.item_crafted.is_connected(_on_item_crafted):
		crafting_ui.item_crafted.disconnect(_on_item_crafted)

	var brewing_ui := _get_brewing_ui()
	if brewing_ui != null and brewing_ui.craft_completed.is_connected(_on_brew_completed):
		brewing_ui.craft_completed.disconnect(_on_brew_completed)

	var inv := _get_inventory()
	if inv != null:
		if inv.inventory_changed.is_connected(_on_inventory_changed):
			inv.inventory_changed.disconnect(_on_inventory_changed)
		if inv.dose_consumed.is_connected(_on_dose_consumed):
			inv.dose_consumed.disconnect(_on_dose_consumed)

	var base := _get_persistent_base()
	if base != null and base.fuel_changed.is_connected(_on_fuel_changed):
		base.fuel_changed.disconnect(_on_fuel_changed)

	var exp_map := _get_exploration_map()
	if exp_map != null and exp_map.has_signal("local_waypoint_changed"):
		if exp_map.is_connected("local_waypoint_changed", _on_waypoint_changed):
			exp_map.disconnect("local_waypoint_changed", _on_waypoint_changed)

	var stats := _get_slime_stats()
	if stats != null and stats.mass_changed.is_connected(_on_mass_changed):
		stats.mass_changed.disconnect(_on_mass_changed)


func _close_open_panels() -> void:
	for panel in [_get_inventory_ui(), _get_crafting_ui(), _get_brewing_ui(), _get_core_ui(), _get_exploration_map()]:
		if panel == null or not is_instance_valid(panel):
			continue
		if not panel.visible:
			continue
		if panel.has_method("close_panel"):
			panel.call("close_panel")
		else:
			panel.visible = false


func _place_player(pos: Vector3) -> void:
	var player := _get_player()
	if player == null:
		return
	if player.has_method("reset_position"):
		player.reset_position(pos)
	else:
		player.global_position = pos
	if player.has_method("stop_movement"):
		player.stop_movement()
	player.velocity = Vector3.ZERO


func _get_player() -> PlayerController:
	return _game.get("player") as PlayerController if _game != null else null


func _get_inventory() -> Inventory:
	return _game.get("inventory") as Inventory if _game != null else null


func _get_slime_stats() -> SlimeStats:
	return _game.get("slime_stats") as SlimeStats if _game != null else null


func _get_persistent_base() -> PersistentBase:
	return _game.get("persistent_base") as PersistentBase if _game != null else null


func _get_prep_lab() -> Node3D:
	return _game.get("prep_lab") as Node3D if _game != null else null


func _get_camera_rig() -> CameraRig:
	return _game.get("camera_rig") as CameraRig if _game != null else null


func _get_interaction_controller() -> InteractionController:
	return _game.get("interaction_controller") as InteractionController if _game != null else null


func _get_world_items_parent() -> Node3D:
	if _game == null:
		return null
	var wc := _game.get("world_controller") as WorldController
	return wc.get_world_items_parent() if wc != null else null


func _get_hover_tooltip() -> Control:
	return _game.get("hover_tooltip") as Control if _game != null else null


func _get_inventory_ui() -> Control:
	return _game.get("inventory_ui") as Control if _game != null else null


func _get_crafting_ui() -> CraftingMinigame:
	return _game.get("crafting_ui") as CraftingMinigame if _game != null else null


func _get_brewing_ui() -> BrewingMinigame:
	return _game.get("brewing_ui") as BrewingMinigame if _game != null else null


func _get_core_ui() -> Control:
	return _game.get("core_ui") as Control if _game != null else null


func _get_exploration_map() -> Control:
	return _game.get("exploration_map") as Control if _game != null else null


func _get_esc_menu() -> Control:
	return _game.get("esc_menu") as Control if _game != null else null


func _get_world_display() -> Control:
	return _game.get("world_display") as Control if _game != null else null
