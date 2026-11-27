class_name GameRoot
extends Node3D

# ==============================================================================
# Main Prototype Orchestrator (binds to editable scenes/main.tscn hierarchy)
# ==============================================================================

const TreasureChest = preload("res://scripts/world/treasure_chest.gd")
const SUBPIXEL_COMP_SHADER_PATH := "res://shaders/pixel_subpixel_compensate.gdshader"
const HoverOutlineControllerScript := preload("res://scripts/visual/hover_outline_controller.gd")
const LootBeaconControllerScript := preload("res://scripts/visual/loot_beacon_controller.gd")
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

var ui_layer: CanvasLayer
var exploration_map: ExplorationMap
var hud: GameHUD
var main_hand_hud: MainHandHUD
var hover_tooltip: HoverTooltip
var inventory_ui: InventoryUI
var brewing_ui: BrewingMinigame
var crafting_ui: CraftingMinigame
var core_ui: CoreUI
var esc_menu: EscMenu
var debug_menu: DebugMenu
var loading_screen: WorldLoadingScreen

var is_generating_world: bool = false
var _shaders_prewarmed: bool = false

func _ready() -> void:
	ItemDatabase.ensure_init()
	_bind_scene_nodes()
	_wire_systems()
	_connect_signals()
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
	camera_rig.setup(player, persistent_base, cargo_tracker)
	camera_rig.bind_display(world_viewport, world_display_material)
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
	inventory.items_auto_ejected.connect(_on_items_auto_ejected)
	if recipe_unlock_manager != null:
		recipe_unlock_manager.recipe_unlocked.connect(func(recipe_id: String, _kind: String):
			var rec := ItemDatabase.get_recipe(recipe_id)
			var rname := String(rec.get("name", recipe_id)) if not rec.is_empty() else recipe_id
			hud.show_toast("探索解锁新配方：%s！" % rname, 4.0)
		)
	inventory.item_destroyed_by_durability.connect(func(iid: String, cnt: int):
		var def := ItemDatabase.get_item(iid)
		var nm := def.display_name if def != null else iid
		hud.show_toast("体内 %s ×%d 因耐久归零损毁！" % [nm, cnt])
	)
	slime_stats.direct_damage_taken.connect(func(amt: float, src: String):
		audio_synth.play("hurt")
		hud.show_toast("受到伤害 -%.1f kg（来源：%s）" % [amt, src])
	)
	slime_stats.died.connect(func():
		clock.is_running = false
		_close_all_modals()
		audio_synth.play("hurt")
	)

	player.jumped.connect(func(_q): audio_synth.play("jump"))
	player.landed.connect(func(_fd): audio_synth.play("land"))

	interaction_controller.status_message.connect(func(msg: String): hud.show_toast(msg))
	interaction_controller.harvest_attack_performed.connect(_on_harvest_attack_performed)
	interaction_controller.prop_attack_performed.connect(_on_prop_attack_performed)
	interaction_controller.fallen_tree_spawned.connect(_on_fallen_tree_spawned)
	interaction_controller.fallen_log_attack_performed.connect(_on_fallen_log_attack_performed)
	interaction_controller.open_crafting_requested.connect(_open_crafting_panel)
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
		loading_screen.update_progress(0.96, "预热砍树截面与特效着色器...")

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

	# Render 2 frames while still covered by WorldLoadingScreen so GPU compiles pipelines now
	await get_tree().process_frame
	await get_tree().process_frame
	if is_instance_valid(rig):
		rig.queue_free()

func _process(delta: float) -> void:
	if clock != null and clock.is_running:
		slime_stats.tick(delta * clock.time_scale)

	if player != null and is_instance_valid(player):
		RenderingServer.global_shader_parameter_set("player_world_pos", player.global_position)

	var blocking_modal := _has_blocking_modal()
	player.input_locked_by_ui = blocking_modal
	if main_hand_hud != null:
		main_hand_hud.visible = not blocking_modal
	if hud != null:
		hud.set_gameplay_hud_visible(not blocking_modal)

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
		if not _is_pointer_over_ui() and not _has_blocking_modal():
			_update_hover_tooltip(vp_pos, mouse_win)
		else:
			hover_tooltip.hide_tooltip()
			_clear_hover_outline()
	else:
		hover_tooltip.hide_tooltip()
		_clear_hover_outline()

	_update_outline_mask_pass()

func _unhandled_input(event: InputEvent) -> void:
	if is_generating_world:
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
				KEY_1:
					_on_quick_use_item("mat_gel")
					return
				KEY_2:
					_on_quick_use_item("mat_moss")
					return
				KEY_ESCAPE:
					if player.state == PlayerController.MoveState.CHARGING:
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
	# 1. Check Interactables (Layer 5: PhysicalItems, ResourceNodes, Devices — bodies only so HazardZone Area doesn't block movement!)
	var hit_i := camera_rig.raycast_from_viewport_pos(vp_pos, (1 << 4), false)
	if not hit_i.is_empty():
		var col = hit_i["collider"]
		if col is HarvestableProp and (col as HarvestableProp).is_collapsed_disabled:
			hud.show_toast("该物体已被空间褪色覆盖，无法交互")
			return
		if col is FallenTreeLog and (col as FallenTreeLog).is_collapsed_disabled:
			hud.show_toast("该树干已被空间褪色覆盖，无法劈砍")
			return
		if col is ResourceNode and (col as ResourceNode).is_collapsed_disabled:
			hud.show_toast("该资源已被空间褪色覆盖，无法采集")
			return
		if col is Node3D:
			player.command_interact_with(col as Node3D)
			_update_selected_outline()
			return

	# 2. Check Walkable Ground / Ship Floor (Layer 1)
	var hit_g := camera_rig.raycast_from_viewport_pos(vp_pos, (1 << 0), false)
	if not hit_g.is_empty():
		if interaction_controller.active_kind == "harvest":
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
	if n3 is PhysicalItem and (n3 as PhysicalItem).is_claimed:
		return false
	if n3 is ResourceNode and not (n3 as ResourceNode).is_harvestable():
		return false
	if n3 is HarvestableProp:
		var hp := n3 as HarvestableProp
		if hp.is_collapsed_disabled:
			return false
		if hp.is_depleted and hp.prop_kind != "stump":
			return false
	if n3 is FallenTreeLog and ((n3 as FallenTreeLog).is_depleted or (n3 as FallenTreeLog).is_falling or (n3 as FallenTreeLog).is_collapsed_disabled):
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

# Only shows tooltip for the single front-most object under the cursor; Shift toggles detailed info.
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
		var cargo_st := ""
		if detailed and cargo_tracker != null:
			var box := pi.get_world_aabb()
			if cargo_tracker.is_aabb_fully_inside(box):
				cargo_st = "舱内（跃迁保留，计入载荷）"
			elif cargo_tracker.is_aabb_overlapping_boundary(box):
				cargo_st = "跨边界（不计入，跃迁丢弃）"
			else:
				cargo_st = "舱外（跃迁丢弃）"
		info = pi.get_hover_info(detailed, cargo_st)
	elif col is ResourceNode:
		var rn := col as ResourceNode
		if not rn.is_collapsed_disabled:
			outline_target = rn
		info = rn.get_hover_info(detailed)
	elif col is HarvestableProp:
		var hp := col as HarvestableProp
		if not hp.is_collapsed_disabled:
			outline_target = hp
		info = hp.get_hover_info(detailed)
	elif col is FallenTreeLog:
		var fl := col as FallenTreeLog
		if not fl.is_collapsed_disabled:
			outline_target = fl
		info = fl.get_hover_info(detailed)
	elif col is TreasureChest:
		outline_target = col
		info = col.get_hover_info(detailed)
	elif col is HazardZone:
		info = (col as HazardZone).get_hover_info(detailed)
	elif col is PlayerController:
		info = (col as PlayerController).get_hover_info(detailed)
	elif col is Node and col.has_meta("interact_type"):
		if col is Node3D:
			outline_target = col as Node3D
		var t := String(col.get_meta("interact_type"))
		var payload := cargo_tracker.compute_payload(slime_stats, inventory, persistent_base.core_fuel_units) if detailed else {}
		info = persistent_base.get_device_hover_info(t, detailed, payload)

	if hover_outline_controller != null:
		if outline_target != null and not info.is_empty():
			hover_outline_controller.call("set_hovered_target", outline_target)
		else:
			hover_outline_controller.call("clear_hovered")

	if info.is_empty():
		hover_tooltip.hide_tooltip()
	else:
		hover_tooltip.show_info(info, detailed, screen_pos)

func _is_pointer_over_ui() -> bool:
	var hovered := get_viewport().gui_get_hovered_control()
	return hovered != null

func _has_blocking_modal() -> bool:
	return is_generating_world or (exploration_map != null and exploration_map.visible) or brewing_ui.visible or (crafting_ui != null and crafting_ui.visible) or core_ui.visible or (esc_menu != null and esc_menu.visible)

func _has_any_panel_open() -> bool:
	return _has_blocking_modal() or inventory_ui.visible or debug_menu.visible

func _close_all_modals() -> void:
	if exploration_map != null:
		exploration_map.hide()
	brewing_ui.force_interrupt()
	if crafting_ui != null:
		crafting_ui.close_panel()
	core_ui.close_panel()
	inventory_ui.close_panel()
	if esc_menu != null:
		esc_menu.close_panel()

func _open_crafting_panel() -> void:
	if is_generating_world or slime_stats.is_dead:
		return
	if crafting_ui.visible:
		crafting_ui.close_panel()
		return
	_close_all_modals()
	player.stop_movement()
	crafting_ui.open_panel()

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
	interaction_controller.spawn_burst_loot(item_id, dropped, node.global_position)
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
			camera_rig.add_camera_shake(0.14, 0.28, 22.0, 2.0)
	else:
		audio_synth.play("pull")
		if camera_rig != null:
			camera_rig.add_camera_shake(0.06, 0.14, 24.0, 2.2)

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
		camera_rig.add_camera_shake(0.34, 0.45, 22.0, 1.8)
	if audio_synth != null:
		audio_synth.play("drop")
	if interaction_controller != null:
		var hits := interaction_controller.apply_physical_rect_impact(
			rect_origin, fall_dir, length, half_width, damage, "倒木砸击"
		)
		if hits.has(player) and hud != null:
			hud.show_toast("被倒下的树木砸中！受到 %.0f 点物理伤害" % damage, 3.5)

func _on_fallen_log_attack_performed(log_node: FallenTreeLog, result: Dictionary) -> void:
	if log_node == null or not is_instance_valid(log_node) or not bool(result.get("hit", false)):
		return
	var mid_pos := log_node.global_position + log_node.fall_dir * (log_node.log_length * 0.45)
	if player != null and is_instance_valid(player):
		player.play_attack_anim(mid_pos)
	if bool(result.get("depleted", false)):
		audio_synth.play("craft_ok")
		if camera_rig != null:
			camera_rig.add_camera_shake(0.12, 0.22, 22.0, 2.0)
	else:
		audio_synth.play("pull")
		if camera_rig != null:
			camera_rig.add_camera_shake(0.05, 0.12, 24.0, 2.2)

func _on_workbench_broken(_wb_pos: Vector3) -> void:
	if audio_synth != null:
		audio_synth.play("hurt")
	if camera_rig != null:
		camera_rig.add_camera_shake(0.22, 0.30, 24.0, 2.0)
	if hud != null:
		hud.show_toast("简易工作台耐久耗尽爆裂损毁！", 4.0)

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
	var res := inventory.use_item_at(stack_index)
	if not bool(res.get("ok", false)):
		var r := String(res.get("reason", ""))
		if r == "mass_full":
			hud.show_toast("质量已满，无需恢复。")
		elif not r.is_empty():
			hud.show_toast(r)
		return
	audio_synth.play("pickup")
	var eff := String(res.get("effect", ""))
	if eff == "container_use":
		hud.show_toast(String(res.get("message", "已饮用容器内容物")))
	elif eff == "heal":
		hud.show_toast("食用成功！恢复 +%.1f kg 质量" % float(res.get("amount", 0.0)))
	elif eff == "buff":
		var bid := String(res.get("buff_id", ""))
		if bid == "buff_moss_raw":
			hud.show_toast("生吃轻跃苔！获得微量跳跃增益（15s）")
		else:
			hud.show_toast("使用轻跃药水！跳跃能力大幅提升（60s）")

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
