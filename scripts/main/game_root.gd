class_name GameRoot
extends Node3D

# ==============================================================================
# Main Prototype Orchestrator (binds to editable scenes/main.tscn hierarchy)
# ==============================================================================

const PortalRuin := preload("res://scripts/world/portal_ruin.gd")
const Fixture := preload("res://scripts/world/world_fixture.gd")
const TreasureChest = preload("res://scripts/world/treasure_chest.gd")
const SUBPIXEL_COMP_SHADER_PATH := "res://shaders/pixel_subpixel_compensate.gdshader"
const HoverOutlineControllerScript := preload("res://scripts/visual/hover_outline_controller.gd")
const LootBeaconControllerScript := preload("res://scripts/visual/loot_beacon_controller.gd")
const ResearchPanel := preload("res://scripts/ui/research_panel.gd")
const ExplorationMap := preload("res://scripts/ui/exploration_map.gd")
const OUTLINE_LAYER_BIT: int = 1 << 19

@export_group("Screen Edge Blur")
@export var edge_blur_enabled: bool = true:
	set(v):
		edge_blur_enabled = v
		apply_edge_blur_params()
@export_range(0.0, 1.0, 0.01) var edge_blur_strength: float = 0.85:
	set(v):
		edge_blur_strength = v
		apply_edge_blur_params()
@export_range(0.0, 12.0, 0.1) var edge_blur_radius_px: float = 2.6:
	set(v):
		edge_blur_radius_px = v
		apply_edge_blur_params()
@export_range(0.0, 1.5, 0.01) var edge_blur_start: float = 0.46:
	set(v):
		edge_blur_start = v
		apply_edge_blur_params()
@export_range(0.1, 2.0, 0.01) var edge_blur_end: float = 1.0:
	set(v):
		edge_blur_end = v
		apply_edge_blur_params()

var world_viewport: SubViewport
var world_display: TextureRect
var world_display_material: ShaderMaterial
var outline_mask_viewport: SubViewport
var outline_mask_camera: Camera3D
var hover_outline_controller: Node
var loot_beacon_controller: Node3D
var sun_light: DirectionalLight3D
var world_env: WorldEnvironment

var persistent_base: PersistentBase
var _pending_placement: ItemInstance
var _pointer_position := Vector2.INF
@onready var vial_aim := preload("res://scripts/interaction/vial_aim.gd").new()
var player: PlayerController
var persistent_cargo: Node3D
var world_container: Node3D
var camera_rig: CameraRig
var art_style_controller: ArtStyleController

var clock: SimulationClock
var slime_stats: SlimeStats
var inventory: Inventory
var cargo_tracker: CargoTracker
var world_controller: WorldController
var collapse_controller: CollapseController
var warp_controller: WarpController
var interaction_controller: InteractionController
var audio_synth: AudioSynth
var recipe_unlock_manager: RecipeUnlockManager

var menu_shade: ColorRect
var ui_layer: CanvasLayer
var exploration_map: ExplorationMap
var hud: GameHUD
var main_hand_hud: MainHandHUD
var hover_tooltip: HoverTooltip
var inventory_ui: InventoryUI
var brewing_ui: BrewingMinigame
var crafting_ui: CraftingMinigame
var research_ui: ResearchPanel
var core_ui: CoreUI
var esc_menu: EscMenu
var debug_menu: DebugMenu
var loading_screen: WorldLoadingScreen
var _developer_console: CanvasLayer

var is_generating_world: bool = false
var _shaders_prewarmed: bool = false
var _hurt_pulse := 0.0

func _ready() -> void:
	add_to_group("portal_travel")
	ItemDatabase.ensure_init()
	_bind_scene_nodes()
	add_child(vial_aim)
	_wire_systems()
	_connect_signals()
	var coop := preload("res://scripts/net/coop_session.gd").new()
	coop.name = "CoopSession"
	add_child(coop)
	if OS.is_debug_build():
		_developer_console = load("res://scripts/ui/developer_console.gd").new()
		_developer_console.set("game", self)
		add_child(_developer_console)
	call_deferred("_start_new_run", false)

func _bind_scene_nodes() -> void:
	world_viewport = get_node("WorldViewport") as SubViewport
	world_display = get_node("DisplayLayer/PixelWorldDisplay") as TextureRect
	# Ensure ViewportTexture is bound live to WorldViewport
	if world_display.texture == null or not (world_display.texture is ViewportTexture):
		world_display.texture = world_viewport.get_texture()
	world_display.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	world_display.mouse_filter = Control.MOUSE_FILTER_IGNORE
	world_display.stretch_mode = TextureRect.STRETCH_SCALE
	_setup_subpixel_display_material()
	_update_world_display_layout()
	if not get_viewport().size_changed.is_connected(_update_world_display_layout):
		get_viewport().size_changed.connect(_update_world_display_layout)

	sun_light = get_node("SunLight") as DirectionalLight3D
	world_env = get_node("WorldEnv") as WorldEnvironment
	art_style_controller = get_node_or_null("ArtStyleController") as ArtStyleController
	world_container = get_node("WorldContainer") as Node3D
	persistent_base = get_node("PersistentBase") as PersistentBase
	persistent_cargo = get_node("PersistentCargo") as Node3D
	player = get_node("Player") as PlayerController
	camera_rig = world_viewport.get_node("CameraRig") as CameraRig

	var sys := get_node("Systems")
	clock = sys.get_node("SimulationClock") as SimulationClock
	slime_stats = sys.get_node("SlimeStats") as SlimeStats
	inventory = sys.get_node("Inventory") as Inventory
	cargo_tracker = sys.get_node("CargoTracker") as CargoTracker
	world_controller = sys.get_node("WorldController") as WorldController
	collapse_controller = sys.get_node("CollapseController") as CollapseController
	warp_controller = sys.get_node("WarpController") as WarpController
	interaction_controller = sys.get_node("InteractionController") as InteractionController
	audio_synth = sys.get_node("AudioSynth") as AudioSynth

	recipe_unlock_manager = RecipeUnlockManager.new()
	recipe_unlock_manager.name = "RecipeUnlockManager"
	add_child(recipe_unlock_manager)

	hover_outline_controller = HoverOutlineControllerScript.new()
	hover_outline_controller.name = "HoverOutlineController"
	add_child(hover_outline_controller)
	_setup_outline_mask_viewport()

	loot_beacon_controller = LootBeaconControllerScript.new()
	loot_beacon_controller.name = "LootBeaconController"
	world_viewport.add_child(loot_beacon_controller)

	ui_layer = get_node("UILayer") as CanvasLayer
	menu_shade = ui_layer.get_node("MenuShade") as ColorRect
	exploration_map = ExplorationMap.new()
	exploration_map.name = "ExplorationMap"
	ui_layer.add_child(exploration_map)
	hud = ui_layer.get_node("HUD") as GameHUD
	main_hand_hud = ui_layer.get_node_or_null("MainHandHUD") as MainHandHUD
	if main_hand_hud == null:
		main_hand_hud = MainHandHUD.new()
		main_hand_hud.name = "MainHandHUD"
		ui_layer.add_child(main_hand_hud)
		if hud != null:
			ui_layer.move_child(main_hand_hud, hud.get_index() + 1)
	hover_tooltip = ui_layer.get_node("HoverTooltip") as HoverTooltip
	inventory_ui = ui_layer.get_node_or_null("InventoryUI") as InventoryUI
	if inventory_ui == null:
		inventory_ui = ui_layer.get_node("ModalCenter/InventoryUI") as InventoryUI
	brewing_ui = ui_layer.get_node_or_null("BrewingMinigame") as BrewingMinigame
	if brewing_ui == null:
		brewing_ui = ui_layer.get_node_or_null("ModalCenter/BrewingMinigame") as BrewingMinigame
	crafting_ui = ui_layer.get_node_or_null("CraftingMinigame") as CraftingMinigame
	if crafting_ui == null:
		crafting_ui = CraftingMinigame.new()
		crafting_ui.name = "CraftingMinigame"
		ui_layer.add_child(crafting_ui)
	research_ui = ResearchPanel.new()
	ui_layer.add_child(research_ui)
	core_ui = ui_layer.get_node("ModalCenter/CoreUI") as CoreUI
	esc_menu = ui_layer.get_node_or_null("ModalCenter/EscMenu") as EscMenu
	if esc_menu == null:
		esc_menu = EscMenu.new()
		esc_menu.name = "EscMenu"
		ui_layer.get_node("ModalCenter").add_child(esc_menu)
	debug_menu = ui_layer.get_node("DebugMenu") as DebugMenu
	loading_screen = ui_layer.get_node_or_null("WorldLoadingScreen") as WorldLoadingScreen
	if loading_screen == null:
		loading_screen = WorldLoadingScreen.new()
		loading_screen.name = "WorldLoadingScreen"
		ui_layer.add_child(loading_screen)

func _wire_systems() -> void:
	exploration_map.setup(world_controller, player)
	inventory.setup(slime_stats)
	world_controller.setup(world_container, sun_light, world_env, persistent_base, art_style_controller)
	collapse_controller.setup(clock, player, slime_stats, inventory, persistent_base)
	warp_controller.setup(
		persistent_base, persistent_cargo, cargo_tracker,
		world_controller, player, slime_stats, inventory, clock, collapse_controller
	)
	interaction_controller.setup(
		player, slime_stats, inventory, persistent_base,
		warp_controller, world_controller, collapse_controller
	)

	player.setup(slime_stats, inventory, camera_rig)
	inventory.dose_consumed.connect(_on_dose_consumed)
	camera_rig.setup(player, persistent_base, cargo_tracker)
	camera_rig.bind_display(world_viewport, world_display_material)
	camera_rig.bind_sun_light(get_node_or_null("SunLight") as DirectionalLight3D)
	camera_rig.bind_outline_mask(outline_mask_viewport, outline_mask_camera)
	if art_style_controller != null:
		camera_rig.set_pitch_deg(art_style_controller.camera_pitch_deg)

	hud.setup(slime_stats, inventory, clock, collapse_controller, warp_controller, persistent_base, cargo_tracker, world_controller, camera_rig)
	if main_hand_hud != null:
		main_hand_hud.setup(inventory)
	inventory_ui.setup(slime_stats, inventory, warp_controller)
	brewing_ui.setup(inventory, persistent_base, warp_controller)
	crafting_ui.setup(inventory, player)
	core_ui.setup(persistent_base, cargo_tracker, slime_stats, inventory, warp_controller, world_controller)
	esc_menu.setup(audio_synth, camera_rig)
	debug_menu.setup(slime_stats, inventory, persistent_base, cargo_tracker, clock, collapse_controller, world_controller)

func _connect_signals() -> void:
	exploration_map.portal_selected.connect(_on_portal_selected)
	world_controller.world_loaded.connect(func(world: WorldDefinition): RecipeUnlockManager.enter_layer(world.layer))
	inventory.items_auto_ejected.connect(_on_items_auto_ejected)
	if recipe_unlock_manager != null:
		recipe_unlock_manager.recipe_unlocked.connect(func(recipe_id: String, _kind: String):
			var rec := ItemDatabase.get_recipe(recipe_id)
			var rname := String(rec.get("name", recipe_id)) if not rec.is_empty() else recipe_id
			hud.show_toast("已学会配方：%s！" % rname, 4.0)
		)
	inventory.item_destroyed_by_durability.connect(func(iid: String, cnt: int):
		var def := ItemDatabase.get_item(iid)
		var nm := def.display_name if def != null else iid
		hud.show_toast("%s ×%d 因耐久归零损毁！" % [nm, cnt])
	)
	slime_stats.mass_changed.connect(_on_feedback_mass_changed)
	slime_stats.direct_damage_taken.connect(func(amt: float, src: String):
		research_ui.close_panel()
		var hit_strength := clampf(0.32 + 2.4 * amt / GameConfig.SLIME_INITIAL_MASS, 0.0, 0.85)
		_hurt_pulse += (1.0 - _hurt_pulse) * hit_strength
		audio_synth.play("hurt")
		hud.show_toast("受到伤害 -%.1f kg（来源：%s）" % [amt, src])
	)
	slime_stats.died.connect(func():
		var session := get_node_or_null("CoopSession")
		clock.is_running = session != null and session.active()
		_close_all_modals()
		audio_synth.play("hurt")
	)

	player.jumped.connect(func(_q): audio_synth.play("jump"))
	player.landed.connect(func(_fd): audio_synth.play("land"))

	interaction_controller.portal_repair_offered.connect(func(gate: PortalRuin):
		if _can_offer_portal_repair(gate):
			hover_tooltip.show_repair_offer(gate, inventory, get_viewport().get_mouse_position())
	)
	hover_tooltip.repair_requested.connect(func(gate: PortalRuin):
		if _can_offer_portal_repair(gate):
			var fixtures := get_tree().get_first_node_in_group("shared_fixtures")
			if fixtures == null or not fixtures.request_repair(gate):
				var message := gate.repair(player, inventory)
				if not message.is_empty():
					hud.show_toast(message)
		hover_tooltip.hide_tooltip()
	)
	interaction_controller.status_message.connect(func(msg: String): hud.show_toast(msg))
	interaction_controller.harvest_attack_performed.connect(_on_harvest_attack_performed)
	interaction_controller.prop_attack_performed.connect(_on_prop_attack_performed)
	interaction_controller.fallen_tree_spawned.connect(_on_fallen_tree_spawned)
	interaction_controller.fallen_log_attack_performed.connect(_on_fallen_log_attack_performed)
	interaction_controller.open_crafting_requested.connect(_open_crafting_panel)
	interaction_controller.open_brewing_requested.connect(_open_brewing_station)
	interaction_controller.open_research_requested.connect(func(altar: Node3D):
		_close_all_modals()
		player.stop_movement()
		research_ui.open_for(altar, inventory, player)
	)
	interaction_controller.open_core_requested.connect(func():
		_close_all_modals()
		core_ui.open_panel()
	)
	interaction_controller.interaction_interrupted.connect(func(_reason: String):
		brewing_ui.force_interrupt()
		core_ui.close_panel()
	)

	brewing_ui.craft_completed.connect(_on_craft_completed)
	brewing_ui.mortar_sfx.connect(func(kind: String):
		if kind == "pound":
			audio_synth.play("land")
		elif kind == "grind":
			audio_synth.play("pull")
		else:
			audio_synth.play("craft_ok")
	)
	brewing_ui.status_message.connect(func(msg: String): hud.show_toast(msg))
	brewing_ui.drop_requested.connect(_on_inventory_drop_requested)
	brewing_ui.closed.connect(func(): interaction_controller.clear_active())

	crafting_ui.item_crafted.connect(_on_equipment_crafted)
	crafting_ui.workbench_broken.connect(_on_workbench_broken)
	crafting_ui.hammer_sfx.connect(func(): audio_synth.play("craft_ok"))
	crafting_ui.closed.connect(func(): interaction_controller.clear_active())

	core_ui.status_message.connect(func(msg: String): hud.show_toast(msg))
	core_ui.closed.connect(func(): interaction_controller.clear_active())

	inventory_ui.drop_requested.connect(_on_inventory_drop_requested)
	inventory_ui.main_hand_drop_requested.connect(_on_main_hand_drop_requested)
	main_hand_hud.action_requested.connect(_on_hand_action)
	inventory_ui.use_requested.connect(_on_inventory_use_requested)
	inventory_ui.mortar_requested.connect(_on_inventory_mortar_requested)
	inventory_ui.empty_container_requested.connect(_on_inventory_empty_container)
	inventory_ui.open_crafting_requested.connect(_open_crafting_panel)

	hud.toggle_inventory_pressed.connect(func(): inventory_ui.toggle())
	hud.open_crafting_pressed.connect(_open_crafting_panel)
	hud.open_mortar_pressed.connect(_open_portable_mortar)
	hud.restart_pressed.connect(func(): _start_new_run(false))
	hud.quick_use_item.connect(_on_quick_use_item)
	esc_menu.restart_requested.connect(func(): _start_new_run(false))
	debug_menu.restart_requested.connect(func(): _start_new_run(false))
	debug_menu.pixel_snap_toggled.connect(func(enabled: bool): set_pixel_snap_enabled(enabled, true))
	debug_menu.spawn_physical_requested.connect(func(iid: String, cnt: int):
		var inst := ItemInstance.new(iid, cnt, 100.0)
		interaction_controller.spawn_physical_item(inst, player.global_position)
	)

	collapse_controller.collapse_started.connect(func():
		audio_synth.play("collapse_warn")
		if camera_rig != null:
			camera_rig.add_camera_shake(0.45, 2.4, 16.0, 1.6)
	)
	warp_controller.warp_countdown_started.connect(func(_d, fuel_spent, snap_l):
		audio_synth.play("warp_start")
		hud.show_toast("跃迁已锁定！扣除 %d 单位燃料（快照载荷 %.1f kg），10秒后跃迁。" % [fuel_spent, snap_l], 4.5)
	)
	warp_controller.warp_completed.connect(func(_wid):
		audio_synth.play("warp_done")
	)

func _start_new_run(_reuse_initial_world: bool = false, custom_seed: int = 0) -> void:
	if is_generating_world:
		return
	var session := get_node_or_null("CoopSession")
	if session != null and session.has_room():
		hud.show_toast("请先离开联机房间，再开始新一局。")
		return
	_start_new_run_async(custom_seed)

func _start_new_run_async(custom_seed: int = 0) -> void:
	is_generating_world = true
	_close_all_modals()
	hover_tooltip.hide_tooltip()
	if camera_rig != null:
		camera_rig.clear_camera_shakes()
	player.stop_movement()
	for c in persistent_cargo.get_children():
		c.queue_free()
	_hurt_pulse = 0.0
	slime_stats.reset()
	inventory.reset()
	RecipeUnlockManager.reset_defaults()
	persistent_base.reset()
	clock.reset_all()
	clock.is_running = false
	warp_controller.reset()
	hud.reset_overlays()

	var seed_val := custom_seed if custom_seed != 0 else world_controller.pick_random_seed()
	if loading_screen != null:
		loading_screen.show_loading("菌林大世界（世界 A）", seed_val)

	await world_controller.load_world_a_async(seed_val, func(ratio: float, txt: String):
		if loading_screen != null:
			loading_screen.update_progress(ratio, txt)
	)

	var wdef := world_controller.get_current_world_def()
	collapse_controller.reset_for_world(wdef.collapse_r0 if wdef != null else WorldDefinition.COLLAPSE_START_RADIUS, Vector3.ZERO)
	player.reset_position(Vector3(0, 0.15, 0.8))
	await _prewarm_runtime_shaders_async()
	clock.is_running = true
	if loading_screen != null:
		loading_screen.hide_loading()
	persistent_base.play_entry_opening()
	is_generating_world = false

	var st := world_controller.get_generator_stats()
	hud.show_toast(
		"大世界已生成（种子 #%d | %d 处资源点）！按生物群系探索收集，左键移动/交互。" % [
			seed_val, int(st.get("resources", 0))
		],
		5.5
	)

func _prewarm_runtime_shaders_async() -> void:
	if _shaders_prewarmed:
		return
	_shaders_prewarmed = true
	StylizedTreeLibrary.ensure_loaded()
	FallenTreeLog.get_hp_bar_shader()
	if DisplayServer.get_name() == "headless" or world_container == null:
		return
	if loading_screen != null:
		loading_screen.update_progress(0.96, "正在准备采集与宝箱特效…")

	var rig := Node3D.new()
	rig.name = "ShaderPrewarmRig"
	world_container.add_child(rig)
	var base_pos := player.global_position if (player != null and is_instance_valid(player)) else Vector3(0.0, 0.15, 0.8)
	rig.global_position = base_pos + Vector3(0.0, 0.45, 0.0)

	# 1. Prewarm felled tree stump + upper trunk/canopy (wood_rings_cut + bark + foliage + shadow pass)
	var vcount := StylizedTreeLibrary.get_variant_count()
	for v in range(vcount):
		var parts := StylizedTreeLibrary.create_felled_tree_parts(
			v, 1.0, Color(0.42, 0.76, 0.42), Color(0.68, 0.88, 0.44)
		)
		var stump_mi := parts.get("stump_mi", null) as MeshInstance3D
		var upper_mi := parts.get("upper_mi", null) as MeshInstance3D
		if stump_mi != null:
			stump_mi.scale = Vector3.ONE * 0.02
			stump_mi.extra_cull_margin = 100.0
			rig.add_child(stump_mi)
		if upper_mi != null:
			upper_mi.scale = Vector3.ONE * 0.02
			upper_mi.extra_cull_margin = 100.0
			rig.add_child(upper_mi)

	# 2. Prewarm FallenTreeLog overhead HP bar shader
	var hp_quad := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(0.05, 0.05)
	hp_quad.mesh = qm
	var hp_mat := ShaderMaterial.new()
	hp_mat.shader = FallenTreeLog.get_hp_bar_shader()
	hp_quad.material_override = hp_mat
	hp_quad.extra_cull_margin = 100.0
	rig.add_child(hp_quad)

	# 3. Prewarm unshaded alpha-fading leaf & debris StandardMaterial3D pipeline
	#    plus binary 2-tone item cel shaders (opaque & glass/liquid alpha)
	var fx_quad := MeshInstance3D.new()
	fx_quad.mesh = qm
	var fx_mat := StandardMaterial3D.new()
	fx_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fx_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	fx_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fx_mat.albedo_color = Color(0.5, 0.78, 0.42, 0.5)
	fx_quad.material_override = fx_mat
	fx_quad.extra_cull_margin = 100.0
	rig.add_child(fx_quad)

	for item_mat in [
		ItemMeshBuilder.make_toon_material(Color(0.8, 0.8, 0.8)),
		ItemMeshBuilder.make_toon_alpha_material(Color(0.75, 0.92, 1.0, 0.45)),
	]:
		var imi := MeshInstance3D.new()
		imi.mesh = qm
		imi.material_override = item_mat
		imi.extra_cull_margin = 100.0
		rig.add_child(imi)

	# 4. Prewarm Layer 20 silhouette outline shaders on OutlineMaskViewport
	if outline_mask_viewport != null and is_instance_valid(outline_mask_viewport):
		var out_sh := load("res://shaders/white_outline.gdshader") as Shader
		var out_fol_sh := load("res://shaders/white_outline_foliage.gdshader") as Shader
		for sh in [out_sh, out_fol_sh]:
			if sh == null:
				continue
			var omi := MeshInstance3D.new()
			omi.mesh = qm
			omi.layers = 1 << 19
			omi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var omat := ShaderMaterial.new()
			omat.shader = sh
			omat.render_priority = 60
			omi.material_override = omat
			omi.extra_cull_margin = 100.0
			rig.add_child(omi)
		outline_mask_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE

	TreasureChest.prewarm_loot_visuals(rig)
	# Wait for submitted draws, including the particle multimesh.
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	if is_instance_valid(rig):
		rig.queue_free()

func _on_feedback_mass_changed(new_mass: float, _old_mass: float) -> void:
	var ratio := clampf(new_mass / GameConfig.SLIME_INITIAL_MASS, 0.0, 1.0)
	world_display_material.set_shader_parameter("low_health", 1.0 - smoothstep(0.0, 0.70, ratio))

func _process(delta: float) -> void:
	var ambient_hurt := 0.15 if slime_stats.in_collapse_zone and not slime_stats.is_dead else 0.0
	world_display_material.set_shader_parameter("hurt_pulse", maxf(_hurt_pulse, ambient_hurt))
	_hurt_pulse = move_toward(_hurt_pulse, 0.0, delta * 1.5)
	if clock != null and clock.is_running:
		var dt := delta * clock.time_scale
		slime_stats.tick(dt)
		get_tree().call_group("growing_resources", "advance_growth", dt)
		get_tree().call_group("enemies", "tick_status_effects", dt)
		inventory.advance_states(dt)
		brewing_ui.advance_states(dt)
		if get_tree().has_group("timed_item_states"):
			get_tree().call_group("timed_item_states", "advance_states", dt)

	if player != null and is_instance_valid(player):
		RenderingServer.global_shader_parameter_set("player_world_pos", player.global_position)

	if _pending_placement != null and (slime_stats.is_dead or warp_controller.is_warping or _has_any_panel_open() or not inventory.owns_instance(_pending_placement)):
		_pending_placement = null
	var blocking_modal := _has_blocking_modal()
	player.input_locked_by_ui = blocking_modal
	menu_shade.visible = research_ui.visible or inventory_ui.visible or brewing_ui.visible or crafting_ui.visible or esc_menu.visible
	var show_gameplay_hud := not blocking_modal and not inventory_ui.visible
	if main_hand_hud != null:
		main_hand_hud.visible = show_gameplay_hud
	if hud != null:
		hud.set_gameplay_hud_visible(show_gameplay_hud)

	_update_collapse_camera_shake()
	_update_selected_outline()
	if loot_beacon_controller != null:
		var show_beacons := Input.is_key_pressed(KEY_CTRL) and not _has_blocking_modal()
		loot_beacon_controller.call("set_beacons_active", show_beacons)

	var mouse_win := get_viewport().get_mouse_position()
	var vp_pos := _window_to_subviewport_pos(mouse_win)
	if vp_pos.x >= 0.0:
		if player.state == PlayerController.MoveState.CHARGING:
			var aim_pt := camera_rig.raycast_horizontal_plane(vp_pos, player.global_position.y)
			player.update_charge_aim(aim_pt)
		var gate := hover_tooltip.repair_target
		if is_instance_valid(gate) and _can_offer_portal_repair(gate) and hover_tooltip.get_global_rect().grow(16.0).has_point(mouse_win):
			hover_tooltip.show_repair_offer(gate, inventory, mouse_win)
		elif not _is_pointer_over_ui() and not _has_blocking_modal():
			_update_hover_tooltip(vp_pos, mouse_win)
		else:
			hover_tooltip.hide_tooltip()
			_clear_hover_outline()
	else:
		hover_tooltip.hide_tooltip()
		_clear_hover_outline()

	_update_outline_mask_pass()

func _can_aim_vial() -> bool:
	return not slime_stats.is_dead and not warp_controller.is_warping and not _has_any_panel_open()

func _vial_cursor() -> Vector2:
	var pos := _pointer_position if _pointer_position.is_finite() else get_viewport().get_mouse_position()
	return _window_to_subviewport_pos(pos)

func _vial_target(vp: Vector2) -> Vector3:
	var hit := camera_rig.raycast_from_viewport_pos(vp, 1 | 2)
	if hit.is_empty():
		return camera_rig.raycast_horizontal_plane(vp, player.global_position.y)
	var point: Vector3 = hit.position
	if point.y < WorldController.WATER_LEVEL and player.global_position.y >= WorldController.WATER_LEVEL - 0.4:
		var surface := camera_rig.raycast_horizontal_plane(vp, WorldController.WATER_LEVEL)
		if world_controller.get_water_depth_at(surface) > 0.0:
			return surface
	return point

func _physics_process(delta: float) -> void:
	if vial_aim.held == null:
		return
	if not _can_aim_vial() or inventory.get_main_hand_item() != vial_aim.held:
		vial_aim.cancel()
		return
	var cursor := _vial_cursor()
	if cursor.x < 0:
		vial_aim.hide()
		return
	vial_aim.refresh(delta, player, _vial_target(cursor), world_controller)

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and is_instance_valid(vial_aim):
		vial_aim.cancel()

func _input(event: InputEvent) -> void:
	if event is InputEventMouse:
		_pointer_position = event.position
	if vial_aim.held != null and event is InputEventKey and event.keycode == KEY_T and not event.pressed:
		var cursor := _vial_cursor()
		if _can_aim_vial() and cursor.x >= 0.0:
			if vial_aim.release(inventory, player, _vial_target(cursor), world_controller):
				audio_synth.play("drop")
		else:
			vial_aim.cancel()
		get_viewport().set_input_as_handled()

func _unhandled_input(event: InputEvent) -> void:
	if _pending_placement != null and event.is_pressed():
		if (event is InputEventKey and event.keycode == KEY_ESCAPE) or (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT):
			_pending_placement = null
			get_viewport().set_input_as_handled()
			return
	if _developer_console != null and _developer_console.visible:
		get_viewport().set_input_as_handled()
		return
	if is_generating_world:
		return
	if research_ui.visible:
		if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
			research_ui.close_panel()
			get_viewport().set_input_as_handled()
		return
	if exploration_map.visible:
		if event is InputEventKey and event.pressed and not event.echo:
			if event.keycode == KEY_M or event.keycode == KEY_ESCAPE:
				exploration_map.hide()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.pressed and not ke.echo:
			match ke.keycode:
				KEY_M:
					if not slime_stats.is_dead and not _has_any_panel_open():
						player.cancel_charge()
						player.stop_movement()
						exploration_map.show()
						get_viewport().set_input_as_handled()
					return
				KEY_F3:
					debug_menu.toggle()
					return
				KEY_F6:
					toggle_pixel_snap(true)
					return
				KEY_I, KEY_TAB:
					if not slime_stats.is_dead:
						inventory_ui.toggle()
					return
				KEY_C:
					if not slime_stats.is_dead:
						_open_crafting_panel()
					return
				KEY_G:
					if not slime_stats.is_dead:
						_open_portable_mortar()
					return
				KEY_T:
					var held := inventory.get_main_hand_item()
					var definition := held.get_def() if held != null else null
					if definition != null and definition.is_wand():
						_cast_main_hand_wand()
					elif _can_aim_vial():
						vial_aim.begin(held)
					return
				KEY_R:
					if not _has_any_panel_open() and not slime_stats.is_dead and not warp_controller.is_warping:
						var vp := _window_to_subviewport_pos(get_viewport().get_mouse_position())
						if vp.x >= 0.0:
							_throw_main_hand_at(camera_rig.raycast_horizontal_plane(vp, player.global_position.y))
					return
				KEY_1:
					_on_quick_use_item("mat_gel")
					return
				KEY_2:
					_on_quick_use_item("mat_moss")
					return
				KEY_ESCAPE:
					if vial_aim.held != null:
						vial_aim.cancel()
					elif player.state == PlayerController.MoveState.CHARGING:
						player.cancel_charge()
					elif esc_menu != null and esc_menu.visible:
						esc_menu.close_panel()
					elif _has_any_panel_open():
						_close_all_modals()
						interaction_controller.clear_active()
					elif esc_menu != null:
						player.stop_movement()
						esc_menu.open_panel()
					return
				KEY_SPACE:
					if not _has_blocking_modal() and not slime_stats.is_dead:
						var vp_pos := _window_to_subviewport_pos(get_viewport().get_mouse_position())
						var aim_pt := camera_rig.raycast_horizontal_plane(vp_pos, player.global_position.y) if vp_pos.x >= 0.0 else player.global_position + Vector3(0, 0, 1)
						player.handle_space_pressed(aim_pt)
					return
		elif not ke.pressed and ke.keycode == KEY_SPACE:
			if player.state == PlayerController.MoveState.CHARGING:
				player.handle_space_released()
			return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			return
		if mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			if player.state == PlayerController.MoveState.CHARGING:
				player.cancel_charge()
			return
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			if _is_pointer_over_ui() or _has_blocking_modal() or slime_stats.is_dead:
				return
			var vp_pos := _window_to_subviewport_pos(mb.position)
			if vp_pos.x < 0.0:
				return
			_handle_world_left_click(vp_pos)

func _window_to_subviewport_pos(win_pos: Vector2) -> Vector2:
	var win_rect := get_viewport().get_visible_rect()
	if not win_rect.has_point(win_pos):
		return Vector2(-1, -1)
	var rect := world_display.get_global_rect()
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		rect = win_rect
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return Vector2(-1, -1)

	var rel := (win_pos - rect.position) / rect.size
	if rel.x < 0.0 or rel.x > 1.0 or rel.y < 0.0 or rel.y > 1.0:
		return Vector2(-1, -1)
	var ov := camera_rig.current_overscan_px if camera_rig != null else 0
	var sp := camera_rig.subpixel_offset if camera_rig != null else Vector2.ZERO
	return map_normalized_to_subviewport_pos(rel, ov, sp)

static func map_normalized_to_subviewport_pos(rel: Vector2, overscan_px: int, subpixel_offset: Vector2) -> Vector2:
	return Vector2(
		float(overscan_px) + rel.x * float(GameConfig.RENDER_WIDTH) + subpixel_offset.x,
		float(overscan_px) + rel.y * float(GameConfig.RENDER_HEIGHT) - subpixel_offset.y
	)

func _setup_subpixel_display_material() -> void:
	if world_display == null:
		return
	var sh := load(SUBPIXEL_COMP_SHADER_PATH) as Shader
	if sh == null:
		return
	world_display_material = ShaderMaterial.new()
	world_display_material.shader = sh
	world_display_material.set_shader_parameter("visible_size", Vector2(float(GameConfig.RENDER_WIDTH), float(GameConfig.RENDER_HEIGHT)))
	world_display_material.set_shader_parameter("overscan_px", float(CameraRig.OVERSCAN_PX))
	world_display_material.set_shader_parameter("subpixel_offset", Vector2.ZERO)
	apply_edge_blur_params()
	world_display.material = world_display_material

func apply_edge_blur_params() -> void:
	if world_display_material == null:
		return
	world_display_material.set_shader_parameter("edge_blur_enabled", edge_blur_enabled)
	world_display_material.set_shader_parameter("edge_blur_strength", clampf(edge_blur_strength, 0.0, 1.0))
	world_display_material.set_shader_parameter("edge_blur_radius_px", clampf(edge_blur_radius_px, 0.0, 12.0))
	world_display_material.set_shader_parameter("edge_blur_start", edge_blur_start)
	world_display_material.set_shader_parameter("edge_blur_end", maxf(edge_blur_end, edge_blur_start + 0.01))

func _update_collapse_camera_shake() -> void:
	if camera_rig == null:
		return
	if collapse_controller == null or not collapse_controller.is_collapsing or player == null or not is_instance_valid(player):
		camera_rig.set_continuous_camera_shake("collapse_edge", 0.0)
		return
	var d := Vector2(
		player.global_position.x - collapse_controller.center.x,
		player.global_position.z - collapse_controller.center.z
	).length()
	var margin := collapse_controller.current_radius - d
	if margin < 10.0:
		var shake_amp := 0.0
		if margin >= 0.0:
			shake_amp = pow(1.0 - margin / 10.0, 1.8) * 0.045
		else:
			shake_amp = 0.045 + clampf(-margin / 12.0, 0.0, 1.0) * 0.105
		camera_rig.set_continuous_camera_shake("collapse_edge", shake_amp, 24.0)
	else:
		camera_rig.set_continuous_camera_shake("collapse_edge", 0.0)

func _update_world_display_layout() -> void:
	if world_display == null:
		return
	var win_size := get_viewport().get_visible_rect().size
	if win_size.x <= 0.0 or win_size.y <= 0.0:
		return
	# Aspect-fill (cover) fullscreen layout: fills 100% of the display without
	# letterboxing bars while preserving 1:1 square pixels and exact raycast UV mapping.
	var target_aspect := float(GameConfig.RENDER_WIDTH) / float(GameConfig.RENDER_HEIGHT)
	var win_aspect := win_size.x / win_size.y
	var draw_size: Vector2
	var draw_pos: Vector2
	if win_aspect > target_aspect:
		draw_size.x = win_size.x
		draw_size.y = draw_size.x / target_aspect
		draw_pos.x = 0.0
		draw_pos.y = (win_size.y - draw_size.y) * 0.5
	else:
		draw_size.y = win_size.y
		draw_size.x = draw_size.y * target_aspect
		draw_pos.x = (win_size.x - draw_size.x) * 0.5
		draw_pos.y = 0.0
	world_display.anchor_left = 0.0
	world_display.anchor_top = 0.0
	world_display.anchor_right = 0.0
	world_display.anchor_bottom = 0.0
	world_display.position = draw_pos
	world_display.size = draw_size

func set_pixel_snap_enabled(enabled: bool, show_toast: bool = true) -> void:
	if camera_rig != null:
		camera_rig.set_pixel_snap_enabled(enabled)
	_sync_outline_mask_camera()
	if debug_menu != null:
		debug_menu.set_pixel_snap_state(enabled)
	if show_toast and hud != null:
		hud.show_toast("像素防抖动：%s（F6切换）" % ("开启" if enabled else "关闭"), 2.5)

func _exit_tree() -> void:
	pass

func _setup_outline_mask_viewport() -> void:
	if world_viewport == null:
		return
	outline_mask_viewport = SubViewport.new()
	outline_mask_viewport.name = "OutlineMaskViewport"
	var shared_world := world_viewport.find_world_3d()
	if shared_world != null:
		outline_mask_viewport.world_3d = shared_world
	outline_mask_viewport.transparent_bg = false
	outline_mask_viewport.msaa_3d = Viewport.MSAA_DISABLED
	outline_mask_viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	outline_mask_viewport.use_taa = false
	outline_mask_viewport.gui_disable_input = true
	outline_mask_viewport.size = world_viewport.size
	outline_mask_viewport.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	outline_mask_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(outline_mask_viewport)

	outline_mask_camera = Camera3D.new()
	outline_mask_camera.name = "OutlineMaskCamera"
	outline_mask_camera.cull_mask = (camera_rig.camera.cull_mask | OUTLINE_LAYER_BIT) if (camera_rig != null and camera_rig.camera != null) else 0xFFFFFFFF
	outline_mask_camera.current = true
	var mask_env := Environment.new()
	mask_env.background_mode = Environment.BG_COLOR
	mask_env.background_color = Color(0.0, 0.0, 0.0, 1.0)
	mask_env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	mask_env.glow_enabled = false
	mask_env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	outline_mask_camera.environment = mask_env
	outline_mask_viewport.add_child(outline_mask_camera)

	# Fullscreen color-clear quad (Layer 20, render_priority = 50): wipes world color to black
	# while preserving the exact opaque hardware depth buffer for depth-tested Layer-20 masks (priority = 60).
	var clear_quad := MeshInstance3D.new()
	clear_quad.name = "OutlineMaskClearQuad"
	var qm := QuadMesh.new()
	qm.size = Vector2(2.0, 2.0)
	clear_quad.mesh = qm
	clear_quad.layers = OUTLINE_LAYER_BIT
	clear_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	clear_quad.extra_cull_margin = 16384.0
	var clear_mat := ShaderMaterial.new()
	var clear_sh := load("res://shaders/outline_mask_clear.gdshader") as Shader
	if clear_sh != null:
		clear_mat.shader = clear_sh
	clear_mat.render_priority = 50
	clear_quad.material_override = clear_mat
	outline_mask_camera.add_child(clear_quad)

	if camera_rig != null and camera_rig.camera != null:
		camera_rig.camera.cull_mask &= ~OUTLINE_LAYER_BIT
		outline_mask_camera.cull_mask = camera_rig.camera.cull_mask | OUTLINE_LAYER_BIT

	if world_display_material != null:
		world_display_material.set_shader_parameter("outline_mask_tex", outline_mask_viewport.get_texture())
		world_display_material.set_shader_parameter("outline_mask_enabled", false)
		world_display_material.set_shader_parameter("outline_color", Color(1.0, 1.0, 1.0, 1.0))

func _update_outline_mask_pass() -> void:
	if outline_mask_viewport == null or world_display_material == null:
		return
	var active: bool = hover_outline_controller != null and bool(hover_outline_controller.call("has_active_targets"))
	if active:
		outline_mask_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		world_display_material.set_shader_parameter("outline_mask_enabled", true)
		_sync_outline_mask_camera()
	else:
		outline_mask_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		world_display_material.set_shader_parameter("outline_mask_enabled", false)

func _sync_outline_mask_camera() -> void:
	if camera_rig != null and camera_rig.camera != null:
		if (camera_rig.camera.cull_mask & OUTLINE_LAYER_BIT) != 0:
			camera_rig.camera.cull_mask &= ~OUTLINE_LAYER_BIT
		if outline_mask_camera != null:
			outline_mask_camera.cull_mask = camera_rig.camera.cull_mask | OUTLINE_LAYER_BIT
		camera_rig.sync_outline_mask_camera()

func toggle_pixel_snap(show_toast: bool = true) -> void:
	var next_state := not (camera_rig.pixel_snap_enabled if camera_rig != null else true)
	set_pixel_snap_enabled(next_state, show_toast)

func _handle_world_left_click(vp_pos: Vector2) -> void:
	if _pending_placement != null:
		var hit := camera_rig.raycast_from_viewport_pos(vp_pos, 1 | 2 | 4 | 8 | 16, false)
		_try_place_item(hit)
		return
	# 1. Check Interactables (Layer 5: PhysicalItems, ResourceNodes, Devices — bodies only so HazardZone Area doesn't block movement!)
	var hit_i := camera_rig.raycast_interactable(vp_pos)
	if not hit_i.is_empty():
		var col = hit_i["collider"]
		if Fixture.disabled(col):
			hud.show_toast("该物体已褪色，无法交互")
			return
		if col is Node3D:
			player.command_interact_with(col as Node3D)
			_update_selected_outline()
			return

	# 2. Check Walkable Ground / Ship Floor (Layer 1)
	var hit_g := camera_rig.raycast_from_viewport_pos(vp_pos, (1 << 0), false)
	if not hit_g.is_empty():
		if interaction_controller.active_kind in ["harvest", "contact"]:
			interaction_controller.clear_active()
		var pt: Vector3 = hit_g["position"]
		if pt.y < WorldController.WATER_LEVEL and player.can_float_in_water():
			var surface := camera_rig.raycast_horizontal_plane(vp_pos, WorldController.WATER_LEVEL)
			if world_controller.get_water_depth_at(surface) > 0.0:
				pt = surface
		player.command_move_to(pt)
		_update_selected_outline()
		return

	player.stop_movement()
	_update_selected_outline()

func _clear_hover_outline() -> void:
	if hover_outline_controller != null:
		hover_outline_controller.call("clear_hovered")

func _is_outlineable_selected_target(node: Variant) -> bool:
	if node == null or not (node is Node3D) or not is_instance_valid(node):
		return false
	var n3 := node as Node3D
	if not n3.is_inside_tree() or not n3.visible or n3.is_queued_for_deletion():
		return false
	if Fixture.disabled(n3):
		return false
	if n3 is PhysicalItem and (n3 as PhysicalItem).is_claimed:
		return false
	if n3 is ResourceNode and not (n3 as ResourceNode).is_harvestable():
		return false
	if n3 is HarvestableProp:
		var hp := n3 as HarvestableProp
		if hp.is_depleted and hp.prop_kind != "stump":
			return false
	if n3 is FallenTreeLog and ((n3 as FallenTreeLog).is_depleted or (n3 as FallenTreeLog).is_falling):
		return false
	return true

func _update_selected_outline() -> void:
	if hover_outline_controller == null:
		return
	var sel: Node3D = null
	if player != null and is_instance_valid(player) and _is_outlineable_selected_target(player._pending_interact_target):
		sel = player._pending_interact_target
	elif interaction_controller != null and _is_outlineable_selected_target(interaction_controller.active_target):
		sel = interaction_controller.active_target
	hover_outline_controller.call("set_selected_target", sel)

# Shift expands the inspection text for the current target.
func _update_hover_tooltip(vp_pos: Vector2, screen_pos: Vector2) -> void:
	var hit := camera_rig.raycast_hover_frontmost(vp_pos)
	if hit.is_empty():
		hover_tooltip.hide_tooltip()
		_clear_hover_outline()
		return
	var col = hit["collider"]
	var detailed := Input.is_key_pressed(KEY_SHIFT) or (esc_menu != null and esc_menu.always_detailed_tooltip)
	var info: Dictionary = {}
	var outline_target: Node3D = null

	if col is PhysicalItem:
		var pi := col as PhysicalItem
		outline_target = pi
		info = pi.get_hover_info(detailed)
	elif col.has_method("get_hover_info"):
		info = col.get_hover_info(detailed)
		if col is CollisionObject3D and col.get_collision_layer_value(5) and not col is HazardZone:
			outline_target = col
	elif col is Node and col.has_meta("interact_type"):
		if col is Node3D:
			outline_target = col as Node3D
		var t := String(col.get_meta("interact_type"))
		var payload := cargo_tracker.compute_payload(slime_stats, inventory, persistent_base.core_fuel_units) if detailed else {}
		info = persistent_base.get_device_hover_info(t, detailed, payload)

	if Fixture.disabled(col) and not info.is_empty():
		info["body"] = "已被空间褪色覆盖，无法使用。"
		outline_target = null
	if hover_outline_controller != null:
		if outline_target != null and not info.is_empty():
			hover_outline_controller.call("set_hovered_target", outline_target)
		else:
			hover_outline_controller.call("clear_hovered")

	if col is PortalRuin and _can_offer_portal_repair(col):
		hover_tooltip.show_repair_offer(col, inventory, screen_pos)
	elif info.is_empty():
		hover_tooltip.hide_tooltip()
	else:
		hover_tooltip.show_info(info, detailed, screen_pos)

func _can_offer_portal_repair(gate: PortalRuin) -> bool:
	return is_instance_valid(gate) and gate.is_in_repair_reach(player) and not slime_stats.is_dead and not warp_controller.is_warping and not _has_any_panel_open()

func _is_pointer_over_ui() -> bool:
	var hovered := get_viewport().gui_get_hovered_control()
	return hovered != null

func _has_blocking_modal() -> bool:
	if _developer_console != null and _developer_console.visible:
		return true
	return is_generating_world or research_ui.visible or (exploration_map != null and exploration_map.visible) or brewing_ui.visible or (crafting_ui != null and crafting_ui.visible) or core_ui.visible or (esc_menu != null and esc_menu.visible)

func _has_any_panel_open() -> bool:
	return _has_blocking_modal() or inventory_ui.visible or debug_menu.visible

func _close_all_modals() -> void:
	if _developer_console != null and _developer_console.visible:
		_developer_console.call("close")
	research_ui.close_panel()
	if exploration_map != null:
		exploration_map.hide()
	brewing_ui.force_interrupt()
	if crafting_ui != null:
		crafting_ui.close_panel()
	core_ui.close_panel()
	inventory_ui.close_panel()
	if esc_menu != null:
		esc_menu.close_panel()

func on_portal_entered(portal: Node3D) -> void:
	if slime_stats.is_dead or warp_controller.is_warping or _has_any_panel_open():
		return
	if not _portal_available(portal):
		return
	player.cancel_charge()
	player.stop_movement()
	vial_aim.cancel()
	interaction_controller.clear_active()
	exploration_map.open_portal_map(portal)

func _portal_available(portal: Node3D) -> bool:
	return (is_instance_valid(portal) and not portal.is_queued_for_deletion()
			and world_container.is_ancestor_of(portal) and portal.is_in_group("portal_ruins")
			and portal.is_operational() and not collapse_controller.is_position_collapsed(portal.global_position))

func _on_portal_selected(source: Node3D, destination: Node3D) -> void:
	if not exploration_map.visible or slime_stats.is_dead or warp_controller.is_warping:
		return
	if not _portal_available(source) or not source.contains_player(player):
		exploration_map.hide()
		return
	if source == destination or not _portal_available(destination) or not exploration_map.is_portal_discovered(destination):
		return
	var front: Vector3 = destination.get_arrival_position()
	var center := destination.global_position
	var landing := find_safe_landing(Vector2(center.x, center.z), Vector2(front.x, front.z), 8)
	if not landing.is_finite():
		hud.show_toast("这座门前没有安全落点。")
		return
	exploration_map.hide()
	interaction_controller.clear_active()
	player.reset_position(landing)
	audio_synth.play("warp_done")

func _open_crafting_panel(station: PhysicalItem = null) -> void:
	if is_generating_world or slime_stats.is_dead:
		return
	if crafting_ui.visible:
		crafting_ui.close_panel()
		return
	_close_all_modals()
	player.stop_movement()
	crafting_ui.open_panel(station)

func _open_brewing_station(station: PhysicalItem) -> void:
	if is_generating_world or slime_stats.is_dead or warp_controller.is_warping:
		return
	_close_all_modals()
	player.stop_movement()
	brewing_ui.open_station_panel(station)

func _open_portable_mortar() -> void:
	if is_generating_world or slime_stats.is_dead:
		return
	var tools := inventory.get_mortar_tools()
	if tools.is_empty():
		hud.show_toast("身上没有便携捣药具！请按 C 用朽木制作「木碗」。", 4.0)
		return
	_close_all_modals()
	player.stop_movement()
	brewing_ui.open_portable_panel(tools[0])

func _on_items_auto_ejected(ejected: Array[ItemInstance]) -> void:
	var names: Array[String] = []
	for inst in ejected:
		interaction_controller.spawn_physical_item(inst, player.global_position)
		var def := inst.get_def()
		names.append("%s×%d" % [def.display_name if def != null else inst.item_id, inst.count])
	audio_synth.play("drop")
	hud.show_toast("负重上限缩减（损失质量）！已自动掉落最少数量物品：%s" % ", ".join(names), 4.0)

func _on_harvest_attack_performed(node: ResourceNode, result: Dictionary) -> void:
	if node == null or not is_instance_valid(node) or not bool(result.get("hit", false)):
		return
	if player != null and is_instance_valid(player):
		player.play_attack_anim(node.global_position)
	audio_synth.play("pull")
	var depleted := bool(result.get("depleted", false))
	var dropped := int(result.get("dropped", 0))
	if not depleted or dropped <= 0:
		return
	var item_id := node.item_id
	interaction_controller.spawn_harvest_loot(item_id, dropped, node.global_position)
	var def := ItemDatabase.get_item(item_id)
	var nm := def.display_name if def != null else item_id
	audio_synth.play("pickup")
	hud.show_toast("击碎 %s！爆出一地 ×%d，请手动点击拾取" % [nm, dropped])

func _on_prop_attack_performed(prop: HarvestableProp, result: Dictionary) -> void:
	if prop == null or not is_instance_valid(prop) or not bool(result.get("hit", false)):
		return
	if player != null and is_instance_valid(player):
		player.play_attack_anim(prop.global_position)
	var felled := bool(result.get("depleted", false)) or bool(result.get("felled", false))
	if felled:
		audio_synth.play("craft_ok")
		if camera_rig != null:
			camera_rig.shake_at(prop.global_position, 0.14, 0.28, 22.0, 2.0)
	else:
		audio_synth.play("pull")
		if camera_rig != null:
			camera_rig.shake_at(prop.global_position, 0.06, 0.14, 24.0, 2.2)

func _on_fallen_tree_spawned(log_node: FallenTreeLog) -> void:
	if log_node == null or not is_instance_valid(log_node):
		return
	if not log_node.impact_landed.is_connected(_on_fallen_tree_impact_landed):
		log_node.impact_landed.connect(_on_fallen_tree_impact_landed)

func _on_fallen_tree_impact_landed(
		_log_node: FallenTreeLog,
		rect_origin: Vector3,
		fall_dir: Vector3,
		length: float,
		half_width: float,
		damage: float) -> void:
	if camera_rig != null:
		camera_rig.shake_at(rect_origin + fall_dir * length * 0.5, 0.34, 0.45, 22.0, 1.8)
	if audio_synth != null:
		audio_synth.play("drop")
	if interaction_controller != null:
		var mass_before := slime_stats.mass
		var hits := interaction_controller.apply_physical_rect_impact(
			rect_origin, fall_dir, length, half_width, damage, "倒木砸击"
		)
		if hits.has(player) and hud != null:
			hud.show_toast("被倒下的树木砸中！受到 %.0f 点物理伤害" % (mass_before - slime_stats.mass), 3.5)

func _on_fallen_log_attack_performed(log_node: FallenTreeLog, result: Dictionary) -> void:
	if log_node == null or not is_instance_valid(log_node) or not bool(result.get("hit", false)):
		return
	var mid_pos := log_node.global_position + log_node.fall_dir * (log_node.log_length * 0.45)
	if player != null and is_instance_valid(player):
		player.play_attack_anim(mid_pos)
	if bool(result.get("depleted", false)):
		audio_synth.play("craft_ok")
		if camera_rig != null:
			camera_rig.shake_at(mid_pos, 0.12, 0.22, 22.0, 2.0)
	else:
		audio_synth.play("pull")
		if camera_rig != null:
			camera_rig.shake_at(mid_pos, 0.05, 0.12, 24.0, 2.2)

func _on_workbench_broken(wb_pos: Vector3) -> void:
	if audio_synth != null:
		audio_synth.play("hurt")
	if camera_rig != null:
		camera_rig.shake_at(wb_pos, 0.22, 0.30, 24.0, 2.0)
	if hud != null:
		hud.show_toast("工作台耐久耗尽，已损毁。", 4.0)

func _on_craft_completed(_recipe_id: String, _yield_count: int, _output_id: String) -> void:
	# Mortar outputs stay in the bowl (or directly inside wooden bowl) until stored into a container.
	audio_synth.play("craft_ok")

func _on_equipment_crafted(item_id: String, count: int, durability: float) -> void:
	var def := ItemDatabase.get_item(item_id)
	var nm := def.display_name if def != null else item_id
	if def != null and not def.can_pick_up:
		var inst := ItemInstance.new(item_id, count, durability)
		interaction_controller.spawn_physical_item(inst, player.global_position)
		hud.show_toast("制作完成：%s（耐久 %d%%）无法拾取，已放置于地面！" % [nm, int(round(durability))], 4.2)
		return
	var added := inventory.add_item(item_id, count, durability)
	var overflow := count - added
	if overflow > 0:
		var inst := ItemInstance.new(item_id, overflow, durability)
		interaction_controller.spawn_physical_item(inst, player.global_position)
	if overflow > 0:
		hud.show_toast("制作完成：%s（耐久 %d%%，负重已满落于地面）" % [nm, int(round(durability))], 4.0)
	else:
		hud.show_toast("制作完成：%s（耐久 %d%%）已收入身体！" % [nm, int(round(durability))], 3.8)

func _on_inventory_drop_requested(stack_index: int, count: int) -> void:
	if warp_controller.is_warping:
		hud.show_toast("跃迁倒计时中禁止吐出物品")
		return
	var inst := inventory.remove_from_stack(stack_index, count)
	if inst == null:
		return
	interaction_controller.spawn_physical_item(inst, player.global_position)
	audio_synth.play("drop")

func _cast_main_hand_wand() -> void:
	if inventory.is_wand_cooling_down() or _has_any_panel_open() or slime_stats.is_dead or warp_controller.is_warping:
		return
	var cursor := _vial_cursor()
	var parent := world_controller.get_world_items_parent()
	if cursor.x < 0.0 or parent == null:
		return
	var flight := preload("res://scripts/world/wand_bolt.gd")
	var start := flight.cast_origin(player.global_position, world_controller.get_water_depth_at(player.global_position) > 0.0)
	var aim := camera_rig.raycast_horizontal_plane(cursor, start.y)
	var actor_hit := camera_rig.raycast_from_viewport_pos(cursor, 1 | 2 | 4 | 128)
	if not actor_hit.is_empty() and actor_hit.collider != player and actor_hit.collider.has_method("apply_interaction"):
		aim = actor_hit.position
	var direction := start.direction_to(aim)
	if direction.is_zero_approx():
		return
	var held := inventory.get_main_hand_item()
	if held == null or held.get_def() == null or not held.get_def().is_wand():
		return
	var ancient := held.item_id == "ancient_wand"
	var sample := inventory.take_wand_dose()
	if sample.is_empty():
		hud.show_toast("法杖尚未充能")
		return
	var visible_origin := map_normalized_to_subviewport_pos(Vector2.ZERO, camera_rig.current_overscan_px, camera_rig.subpixel_offset)
	var visible := Rect2(visible_origin, Vector2(GameConfig.RENDER_WIDTH, GameConfig.RENDER_HEIGHT))
	var bolt := flight.new()
	parent.add_child(bolt)
	player.animate_wand_cast(direction)
	bolt.launch(player, sample, start, direction, flight.edge_distance(camera_rig.camera, visible, start, direction), ancient)

func _on_dose_consumed(sample: Dictionary, vessel_radius: float) -> void:
	var combustion := preload("res://scripts/interaction/combustion.gd")
	var effects := InteractionResolver.dose_effects(sample, {})
	var radius := vessel_radius if vessel_radius > 0.0 else ItemDatabase.get_item("glass_vial").shatter_radius
	var area := combustion.profile(sample, radius, effects)
	if area.explosive and player.is_inside_tree():
		combustion.burst(player, player.global_position, effects, area, player)

func _throw_main_hand_at(aim: Vector3) -> void:
	var held := inventory.get_main_hand_item()
	if held == null or held.get_def().shatter_radius > 0.0 or player.state == PlayerController.MoveState.CHARGING:
		return
	var direction := Vector3(aim.x - player.global_position.x, 0, aim.z - player.global_position.z)
	if direction.length_squared() < 0.04:
		return
	direction = direction.normalized()
	var origin := player.global_position + Vector3.UP * 0.55
	var clearance := PhysicsRayQueryParameters3D.create(origin, origin + direction * 1.0, 3)
	if not player.get_world_3d().direct_space_state.intersect_ray(clearance).is_empty():
		return
	var item := interaction_controller.spawn_physical_item(inventory.drop_main_hand(), player.global_position, direction)
	var speed := clampf(9.0 / sqrt(maxf(1.0, item.mass)), 3.0, 9.0)
	item.linear_velocity = direction * speed + Vector3.UP * 2.2
	audio_synth.play("drop")

func _on_main_hand_drop_requested() -> void:
	if warp_controller.is_warping:
		hud.show_toast("跃迁倒计时中禁止吐出物品")
		return
	var inst := inventory.drop_main_hand()
	if inst == null:
		return
	interaction_controller.spawn_physical_item(inst, player.global_position)
	audio_synth.play("drop")

func _on_inventory_mortar_requested(stack_index: int) -> void:
	if stack_index < 0 or stack_index >= inventory.stacks.size():
		return
	var inst := inventory.stacks[stack_index]
	var def := inst.get_def()
	if def == null or not def.is_mortar_tool:
		return
	_close_all_modals()
	player.stop_movement()
	brewing_ui.open_portable_panel(inst)

func _on_inventory_empty_container(stack_index: int) -> void:
	if inventory.empty_container_at(stack_index):
		audio_synth.play("drop")
		hud.show_toast("已倒空容器内容物。")

func _on_inventory_use_requested(stack_index: int) -> void:
	if slime_stats.is_dead:
		return
	_show_item_use(inventory.use_item_at(stack_index))

func _on_hand_action(held: ItemInstance, mortar: bool) -> void:
	if slime_stats.is_dead or _has_any_panel_open() or warp_controller.is_warping or held == null or inventory.main_hand_item != held:
		return
	if mortar and held.get_def().is_mortar_tool:
		player.stop_movement()
		brewing_ui.open_portable_panel(held)
	elif not mortar:
		_show_item_use(inventory.use_main_hand_item())

func _try_place_item(hit: Dictionary) -> void:
	var item := _pending_placement
	if not inventory.owns_instance(item) or slime_stats.is_dead or warp_controller.is_warping:
		_pending_placement = null
		return
	var fixtures := get_tree().get_first_node_in_group("shared_fixtures")
	if fixtures != null and fixtures.request_plant(hit, item):
		return
	if hit.is_empty() or collapse_controller.is_position_collapsed(hit.position) or not world_controller.place_fixture(item.get_def().placed_scene, hit, player.global_position):
		hud.show_toast("请选择身旁一块空旷的草地或泥土。")
		return
	_pending_placement = null
	inventory.consume_placed_item(item)
	audio_synth.play("drop")
	hud.show_toast("已放置：" + item.get_def().display_name)

func _show_item_use(res: Dictionary) -> void:
	if not bool(res.get("ok", false)):
		var r := String(res.get("reason", ""))
		if not r.is_empty():
			hud.show_toast(r)
		return
	var eff := String(res.get("effect", ""))
	if eff == "place":
		if warp_controller.is_warping:
			hud.show_toast("跃迁期间无法放置。")
			return
		inventory_ui.close_panel()
		player.stop_movement()
		interaction_controller.clear_active()
		_pending_placement = res.item
		hud.show_toast("点击身旁空地放置，右键取消。")
		return
	audio_synth.play("pickup")
	if eff == "container_use":
		hud.show_toast(String(res.get("message", "已饮用容器内容物")))
	elif eff == "research" or eff == "dose":
		hud.show_toast(String(res.message))
	elif eff == "heal":
		hud.show_toast("食用成功！将持续恢复 %.1f kg 质量" % float(res.get("amount", 0.0)))
	elif eff == "buff":
		var gained := float(res.effects.get("agility", 0.0))
		if gained > 0.0:
			hud.show_toast("敏捷 +%.1f%% · 当前 %.1f%%" % [gained * 100.0, slime_stats.effects.get_strength("agility") * 100.0])
		elif res.effects.has("agility"):
			hud.show_toast("敏捷已达上限。")
		else:
			hud.show_toast("已使用。")

func _on_quick_use_item(item_id: String) -> void:
	if slime_stats.is_dead:
		return
	for i in range(inventory.stacks.size()):
		if inventory.stacks[i].item_id == item_id:
			_on_inventory_use_requested(i)
			return
	var def := ItemDatabase.get_item(item_id)
	var nm := def.display_name if def != null else item_id
	hud.show_toast("身体内没有 %s" % nm)

func find_safe_landing(target: Vector2, approach_from: Vector2, max_radius := 36) -> Vector3:
	var space := player.get_world_3d().direct_space_state
	var collider := player.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if collider == null or collider.shape == null:
		return Vector3.INF
	var clearance := PhysicsShapeQueryParameters3D.new()
	clearance.shape = collider.shape
	clearance.collision_mask = 2 | 8 | 16
	clearance.collide_with_areas = true
	clearance.exclude = [player.get_rid()]
	var bearing := (approach_from - target).angle()
	for radius in range(2, max_radius + 1, 2):
		for step in 16:
			var point := target + Vector2.from_angle(bearing + step * TAU / 16.0) * radius
			var landing := _landing_on_ground(point, space)
			if not landing.is_finite():
				continue
			clearance.transform = Transform3D(player.global_basis, landing) * collider.transform
			if not space.intersect_shape(clearance, 1).is_empty():
				continue
			if _overlaps_ruin_trigger(landing, collider.position.y + 0.9):
				continue
			return landing
	return Vector3.INF

func _landing_on_ground(point: Vector2, space: PhysicsDirectSpaceState3D) -> Vector3:
	if not world_controller.contains_point(point):
		return Vector3.INF
	var ground := Vector3(point.x, 0.0, point.y)
	if world_controller.get_water_depth_at(ground) > 0.0 or collapse_controller.is_position_collapsed(ground):
		return Vector3.INF
	ground.y = world_controller.get_ground_height_at(ground)
	var ray := PhysicsRayQueryParameters3D.create(ground + Vector3.UP * 1.5, ground + Vector3.DOWN, 1)
	var hit := space.intersect_ray(ray)
	if hit.is_empty() or (hit.normal as Vector3).dot(Vector3.UP) < cos(player.floor_max_angle):
		return Vector3.INF
	return (hit.position as Vector3) + Vector3.UP * 0.08

func _overlaps_ruin_trigger(position: Vector3, clearance: float) -> bool:
	var point := Vector2(position.x, position.z)
	for node: Node3D in get_tree().get_nodes_in_group("ruin_mechanisms"):
		if point.distance_squared_to(Vector2(node.global_position.x, node.global_position.z)) < clearance * clearance:
			return true
	return false
