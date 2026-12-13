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
const WorldHPBar := preload("res://scripts/visual/world_hp_bar.gd")
const LootBeaconControllerScript := preload("res://scripts/visual/loot_beacon_controller.gd")
const ResearchPanel := preload("res://scripts/ui/research_panel.gd")
const ExplorationMap := preload("res://scripts/ui/exploration_map.gd")
const PixelCursor := preload("res://scripts/ui/pixel_cursor.gd")
const SaveManagerScript := preload("res://scripts/persistence/save_manager.gd")
const PrepLabSceneScript := preload("res://scripts/world/prep_lab_scene.gd")
const LabDepartureDialogScript := preload("res://scripts/ui/lab_departure_dialog.gd")
const ChatHUDScript := preload("res://scripts/ui/chat_hud.gd")
const RecipeUnlockBannerScript := preload("res://scripts/ui/recipe_unlock_banner.gd")
const PlacementGhostScript := preload("res://scripts/world/placement_ghost.gd")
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
var _pending_remote_teleport_item: ItemInstance
var placement_ghost: PlacementGhostScript = null
var _pointer_position := Vector2.INF
@onready var vial_aim := preload("res://scripts/interaction/vial_aim.gd").new()
var _wand_fire_held: bool = false
var _wand_fire_item: ItemInstance = null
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
const DayNightControllerScript = preload("res://scripts/core/day_night_controller.gd")
var day_night_controller: DayNightControllerScript

var menu_shade: ColorRect
var ui_layer: CanvasLayer
var exploration_map: ExplorationMap
var hud: GameHUD
var main_hand_hud: MainHandHUD
var hover_tooltip: HoverTooltip
var inventory_ui: InventoryUI
const DistillerUIScript := preload("res://scripts/ui/distiller_ui.gd")
var brewing_ui: BrewingMinigame
var distiller_ui: Control
var crafting_ui: CraftingMinigame
var wand_assembly_ui: WandAssemblyUI
var research_ui: ResearchPanel
var core_ui: CoreUI
var esc_menu: EscMenu
var debug_menu: DebugMenu
var loading_screen: WorldLoadingScreen
var lab_departure_dialog: LabDepartureDialogScript = null
var slime_color_panel: Control = null
var chat_hud: ChatHUDScript = null
var recipe_unlock_banner: RecipeUnlockBannerScript = null
var _developer_console: CanvasLayer

const AUTOSAVE_INTERVAL_SEC := 90.0

var save_manager: SaveManagerScript = SaveManagerScript.new()
var current_save_id: String = ""
var _autosave_elapsed: float = 0.0
var _initial_enemy_ids: Dictionary = {}
var _quit_save_flushed: bool = false

var in_prep_lab: bool = false
var prep_lab: Node3D = null
const PrepLabTutorialScript := preload("res://scripts/world/prep_lab_tutorial_controller.gd")
var prep_lab_tutorial: PrepLabTutorialScript = null
var _base_collider_states: Dictionary = {}
var _persistent_base_active: bool = true

var is_generating_world: bool = false
var _shaders_prewarmed: bool = false
var _hurt_pulse := 0.0
var _is_spectating: bool = false
var prep_lab_return_pending: bool = false
var _spectate_peer_id: int = -1
var _coop_state_sync_timer: float = 0.0
var _ui_drag_active: bool = false
var _ui_drag_item: ItemInstance = null
var _ui_drag_pos: Vector2 = Vector2.ZERO
var _ui_drag_can_use_on_player: bool = false

func _ready() -> void:
	PixelCursor.install()
	add_to_group("portal_travel")
	ItemDatabase.ensure_init()
	get_tree().set_auto_accept_quit(false)
	_bind_scene_nodes()
	add_child(vial_aim)
	_wire_systems()
	_connect_signals()
	prep_lab_tutorial = PrepLabTutorialScript.new()
	prep_lab_tutorial.name = "PrepLabTutorialController"
	add_child(prep_lab_tutorial)
	prep_lab_tutorial.setup(self)
	if esc_menu != null:
		esc_menu.set_save_context(save_manager, current_save_id)
	var coop := preload("res://scripts/net/coop_session.gd").new()
	coop.name = "CoopSession"
	add_child(coop)
	if coop.has_signal("restored_player_state_received"):
		coop.restored_player_state_received.connect(_on_coop_player_state_restored)
	if chat_hud != null:
		chat_hud.message_submitted.connect(func(msg: String):
			if coop != null and coop.has_method("send_chat_message"):
				coop.call("send_chat_message", msg)
		)
		if coop.has_signal("chat_message_received"):
			coop.connect("chat_message_received", func(sender_name: String, text: String, is_system: bool, sender_color: Color):
				if chat_hud != null:
					chat_hud.add_message(sender_name, text, is_system, sender_color)
			)
	if OS.is_debug_build():
		_developer_console = load("res://scripts/ui/developer_console.gd").new()
		_developer_console.set("game", self)
		add_child(_developer_console)
	call_deferred("_start_initial_session")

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
	placement_ghost = PlacementGhostScript.new()
	placement_ghost.name = "PlacementGhost"
	add_child(placement_ghost)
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

	day_night_controller = DayNightControllerScript.new()
	day_night_controller.name = "DayNightController"
	add_child(day_night_controller)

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
	distiller_ui = ui_layer.get_node_or_null("DistillerUI") as Control
	if distiller_ui == null:
		distiller_ui = DistillerUIScript.new()
		distiller_ui.name = "DistillerUI"
		ui_layer.add_child(distiller_ui)
	crafting_ui = ui_layer.get_node_or_null("CraftingMinigame") as CraftingMinigame
	if crafting_ui == null:
		crafting_ui = CraftingMinigame.new()
		crafting_ui.name = "CraftingMinigame"
		ui_layer.add_child(crafting_ui)
	wand_assembly_ui = ui_layer.get_node_or_null("WandAssemblyUI") as WandAssemblyUI
	if wand_assembly_ui == null:
		wand_assembly_ui = WandAssemblyUI.new()
		wand_assembly_ui.name = "WandAssemblyUI"
		ui_layer.add_child(wand_assembly_ui)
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
	lab_departure_dialog = LabDepartureDialogScript.new()
	lab_departure_dialog.name = "LabDepartureDialog"
	ui_layer.add_child(lab_departure_dialog)
	chat_hud = ChatHUDScript.new()
	chat_hud.name = "ChatHUD"
	ui_layer.add_child(chat_hud)
	recipe_unlock_banner = RecipeUnlockBannerScript.new()
	recipe_unlock_banner.name = "RecipeUnlockBanner"
	ui_layer.add_child(recipe_unlock_banner)
	_ensure_slime_color_panel()

func _wire_systems() -> void:
	exploration_map.setup(world_controller, player)
	inventory.setup(slime_stats)
	day_night_controller.setup(sun_light, world_env)
	world_controller.setup(world_container, sun_light, world_env, persistent_base, art_style_controller, day_night_controller)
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
	if hud != null and hud.compass_hud != null and hud.compass_hud.has_method("set_player"):
		hud.compass_hud.call("set_player", player)
	if main_hand_hud != null:
		main_hand_hud.setup(inventory)
	inventory_ui.setup(slime_stats, inventory, warp_controller)
	brewing_ui.setup(inventory, persistent_base, warp_controller)
	distiller_ui.setup(inventory, warp_controller)
	crafting_ui.setup(inventory, player)
	wand_assembly_ui.setup(inventory)
	inventory_ui.attach_workspaces(brewing_ui, crafting_ui, wand_assembly_ui, main_hand_hud)
	inventory_ui.is_point_over_player_cb = _is_window_point_over_player
	inventory_ui.get_player_screen_pos_cb = _get_player_window_pos
	core_ui.setup(persistent_base, cargo_tracker, slime_stats, inventory, warp_controller, world_controller)
	esc_menu.setup(audio_synth, camera_rig)
	debug_menu.setup(slime_stats, inventory, persistent_base, cargo_tracker, clock, collapse_controller, world_controller)

func _connect_signals() -> void:
	exploration_map.portal_selected.connect(_on_portal_selected)
	exploration_map.hidden.connect(func(): _pending_remote_teleport_item = null)
	if exploration_map.has_signal("local_waypoint_changed"):
		exploration_map.connect("local_waypoint_changed", func(active: bool, world_xz: Vector2, color: Color):
			if hud != null and hud.compass_hud != null and hud.compass_hud.has_method("set_waypoint"):
				hud.compass_hud.call("set_waypoint", active, world_xz, color)
		)
	world_controller.world_loaded.connect(func(world: WorldDefinition): RecipeUnlockManager.enter_layer(world.layer))
	inventory.items_auto_ejected.connect(_on_items_auto_ejected)
	inventory.item_broken_by_durability.connect(_on_item_broken_by_durability)
	inventory.main_hand_changed.connect(func(item: ItemInstance):
		if _wand_fire_held and item != _wand_fire_item:
			_stop_wand_autofire()
	)
	if recipe_unlock_manager != null:
		recipe_unlock_manager.recipe_unlocked.connect(func(recipe_id: String, kind: String):
			if recipe_unlock_banner != null and not in_prep_lab:
				recipe_unlock_banner.show_unlock(recipe_id, kind)
			else:
				var rec := ItemDatabase.get_recipe(recipe_id)
				var rname := String(rec.get("name", recipe_id)) if not rec.is_empty() else recipe_id
				hud.show_toast("已学会配方：%s！" % rname, 4.0)
		)
	if recipe_unlock_banner != null:
		recipe_unlock_manager.first_win.connect(func(enemy: String, ids: Array[String]):
			if not in_prep_lab and not ids.is_empty():
				recipe_unlock_banner.show_first_win(enemy, ids)
		)
		recipe_unlock_banner.jump_requested.connect(_on_recipe_unlock_banner_jump)
	if crafting_ui != null and crafting_ui.has_signal("switch_to_brewing_requested"):
		crafting_ui.connect("switch_to_brewing_requested", func(): _open_workshop_brewing_tab())
	if brewing_ui != null and brewing_ui.has_signal("switch_to_crafting_requested"):
		brewing_ui.connect("switch_to_crafting_requested", func(target_recipe_id: String): _open_workshop_crafting_tab(target_recipe_id))
	inventory.cracked_vial_shattered.connect(_on_cracked_vial_shattered)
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
		if is_instance_valid(player):
			player.trigger_hit_flash()
		if not _is_spectating and camera_rig != null:
			var shake_amp := clampf(0.06 + 0.22 * amt / GameConfig.SLIME_INITIAL_MASS, 0.06, 0.24)
			camera_rig.add_camera_shake(shake_amp, 0.16, 24.0, 2.0)
		hud.show_toast("受到伤害 -%.1f kg（来源：%s）" % [amt, src])
	)
	slime_stats.died.connect(func():
		if in_prep_lab or prep_lab_return_pending:
			return
		var session := get_node_or_null("CoopSession")
		clock.is_running = session != null and session.active()
		_close_all_modals()
		audio_synth.play("hurt")
		if session == null or not session.has_room():
			request_return_to_prep_lab()
			return
		session.notify_local_death()
		_update_spectator_mode()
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
		hover_tooltip.hide_tooltip(true)
	)
	interaction_controller.status_message.connect(func(msg: String): hud.show_toast(msg))
	interaction_controller.harvest_attack_performed.connect(_on_harvest_attack_performed)
	interaction_controller.prop_attack_performed.connect(_on_prop_attack_performed)
	interaction_controller.fallen_tree_spawned.connect(_on_fallen_tree_spawned)
	interaction_controller.fallen_log_attack_performed.connect(_on_fallen_log_attack_performed)
	interaction_controller.open_crafting_requested.connect(_open_crafting_panel)
	interaction_controller.open_brewing_requested.connect(_open_brewing_station)
	interaction_controller.open_distiller_requested.connect(_open_distiller_station)
	interaction_controller.open_research_requested.connect(func(altar: Node3D):
		_close_all_modals()
		player.stop_movement()
		research_ui.open_for(altar, inventory, player)
	)
	interaction_controller.waystone_lantern_interacted.connect(_on_waystone_lantern_interacted)
	interaction_controller.open_core_requested.connect(func():
		if in_prep_lab:
			if is_prep_lab_tutorial_active():
				if prep_lab_tutorial.is_warp_core_fuel_step():
					_close_all_modals()
					core_ui.open_panel()
				else:
					interaction_controller.clear_active()
					if hud != null:
						hud.show_toast("请先按提示完成当前教程步骤，最后一步将体验跃迁核心充能！", 3.5)
				return
			interaction_controller.clear_active()
			_on_lab_station_interacted("lab_departure")
			return
		_close_all_modals()
		core_ui.open_panel()
	)
	interaction_controller.lab_station_interacted.connect(_on_lab_station_interacted)
	if lab_departure_dialog != null:
		lab_departure_dialog.continue_save_requested.connect(func(sid: String):
			load_saved_game(sid)
		)
		lab_departure_dialog.new_game_requested.connect(func(seed_val: int):
			_start_new_run(false, seed_val)
		)
		lab_departure_dialog.delete_save_requested.connect(func(sid: String):
			delete_saved_game(sid)
			if lab_departure_dialog != null and lab_departure_dialog.visible:
				lab_departure_dialog.refresh_saves(save_manager.list_saves())
		)
	interaction_controller.interaction_interrupted.connect(func(_reason: String):
		brewing_ui.force_interrupt()
		if distiller_ui != null:
			distiller_ui.close_panel()
		if wand_assembly_ui != null:
			wand_assembly_ui.close_panel()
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
	distiller_ui.status_message.connect(func(msg: String): hud.show_toast(msg))
	distiller_ui.closed.connect(func(): interaction_controller.clear_active())

	crafting_ui.item_crafted.connect(_on_equipment_crafted)
	crafting_ui.workbench_broken.connect(_on_workbench_broken)
	crafting_ui.hammer_sfx.connect(func(): audio_synth.play("craft_ok"))
	crafting_ui.closed.connect(func(): interaction_controller.clear_active())

	wand_assembly_ui.closed.connect(func(): interaction_controller.clear_active())
	wand_assembly_ui.status_message.connect(func(msg: String): hud.show_toast(msg))
	wand_assembly_ui.sfx_requested.connect(func(sfx: String): audio_synth.play(sfx))

	core_ui.status_message.connect(func(msg: String): hud.show_toast(msg))
	core_ui.closed.connect(func(): interaction_controller.clear_active())

	inventory_ui.drop_requested.connect(_on_inventory_drop_requested)
	inventory_ui.main_hand_drop_requested.connect(_on_main_hand_drop_requested)
	inventory_ui.hotbar_drop_requested.connect(_on_hotbar_drop_requested)
	main_hand_hud.action_requested.connect(_on_hand_action)
	main_hand_hud.slot_right_clicked.connect(_on_main_hand_slot_right_clicked)
	inventory_ui.use_requested.connect(_on_inventory_use_requested)
	inventory_ui.main_hand_use_requested.connect(_on_main_hand_use_requested)
	inventory_ui.mortar_requested.connect(_on_inventory_mortar_requested)
	inventory_ui.empty_container_requested.connect(_on_inventory_empty_container)
	inventory_ui.open_crafting_requested.connect(_open_crafting_panel)
	inventory_ui.wand_assembly_requested.connect(_open_wand_assembly)
	inventory_ui.drag_world_state_changed.connect(_on_inventory_drag_world_state_changed)
	inventory_ui.closed.connect(func(): interaction_controller.clear_active())

	hud.toggle_inventory_pressed.connect(func():
		if not _is_lab_gameplay_blocked() and not slime_stats.is_dead:
			inventory_ui.toggle()
	)
	hud.open_crafting_pressed.connect(_open_crafting_panel)
	hud.open_mortar_pressed.connect(_open_portable_mortar)
	hud.restart_pressed.connect(func(): _start_new_run(false))
	hud.leave_room_pressed.connect(func():
		var session := get_node_or_null("CoopSession")
		if session != null and session.has_method("leave_game"):
			session.call("leave_game", false)
		enter_prep_lab(false)
	)
	hud.spectate_prev_pressed.connect(func(): _cycle_spectate_target(-1))
	hud.spectate_next_pressed.connect(func(): _cycle_spectate_target(1))
	hud.quick_use_item.connect(_on_quick_use_item)
	esc_menu.restart_requested.connect(func():
		save_current_game(true)
		_start_new_run(false)
	)
	esc_menu.save_requested.connect(func():
		save_current_game(false)
		if esc_menu != null:
			esc_menu.refresh_saves(current_save_id)
	)
	esc_menu.load_save_requested.connect(func(sid: String):
		load_saved_game(sid)
	)
	esc_menu.delete_save_requested.connect(func(sid: String):
		delete_saved_game(sid)
	)
	esc_menu.return_to_lab_requested.connect(func():
		if not in_prep_lab and not is_generating_world:
			save_current_game(false)
		var session := get_node_or_null("CoopSession")
		if session != null and session.has_room():
			session.leave_game(false)
		enter_prep_lab(false)
	)
	esc_menu.quit_requested.connect(_flush_save_and_quit)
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
	warp_controller.warp_world_swapped.connect(func(_seed: int):
		_capture_initial_enemy_ids()
	)
	if warp_controller.has_signal("warp_swap_requested"):
		warp_controller.connect("warp_swap_requested", _on_warp_swap_requested)
	warp_controller.warp_completed.connect(func(_wid):
		audio_synth.play("warp_done")
		if not prep_lab_return_pending:
			save_current_game(true)
	)

func _on_warp_swap_requested(next_seed: int) -> void:
	warp_to_layer_async(2, next_seed, false)

func build_world_definition_for_layer(target_layer: int, seed_val: int) -> WorldDefinition:
	var layer_num := maxi(1, target_layer)
	var world_def: WorldDefinition
	if layer_num == 1:
		world_def = WorldDefinition.create_world_a(seed_val)
	else:
		world_def = WorldDefinition.create_world_b(seed_val)
		world_def.layer = layer_num
		if layer_num > 2:
			world_def.display_name = "第 %d 层 · 晶原遗迹大世界" % layer_num
	return world_def

func _format_layer_loading_title(target_layer: int, world_def: WorldDefinition) -> String:
	var layer_num := maxi(1, target_layer)
	if world_def == null:
		return "正在前往第 %d 层..." % layer_num
	if world_def.display_name.begins_with("第 "):
		return world_def.display_name
	return "第 %d 层 · %s" % [layer_num, world_def.display_name]

func warp_to_layer_async(target_layer: int, seed_override: int = -1, from_console: bool = false) -> void:
	if is_generating_world or prep_lab_return_pending or world_controller == null:
		return
	var layer_num := maxi(1, target_layer)
	var seed_val := seed_override if seed_override > 0 else world_controller.pick_random_seed()
	var world_def := build_world_definition_for_layer(layer_num, seed_val)
	var was_in_prep_lab := in_prep_lab

	is_generating_world = true
	if was_in_prep_lab:
		_exit_prep_lab()
		day_night_controller.reset_for_new_run()
	_exit_spectator_mode()
	_close_all_modals()
	if interaction_controller != null:
		interaction_controller.clear_active()
	if hover_tooltip != null:
		hover_tooltip.hide_tooltip(true)
	if camera_rig != null:
		camera_rig.clear_camera_shakes()
	if from_console and warp_controller != null:
		warp_controller.reset()
	if player != null and is_instance_valid(player):
		if player.has_method("cancel_charge"):
			player.cancel_charge()
		if player.has_method("stop_movement"):
			player.stop_movement()
		player.set_physics_frozen(true)
	if from_console and slime_stats != null and slime_stats.is_dead:
		slime_stats.reset()

	var coop_session := get_node_or_null("CoopSession")
	if from_console and coop_session != null and coop_session.has_method("is_host") and coop_session.call("is_host"):
		if coop_session.has_method("host_notify_world_transfer_started"):
			coop_session.call("host_notify_world_transfer_started", seed_val, layer_num, "正在前往第 %d 层..." % layer_num)

	if loading_screen != null:
		loading_screen.show_loading(_format_layer_loading_title(layer_num, world_def), seed_val)
		loading_screen.visible = true
	if not from_console and warp_controller != null and warp_controller.has_method("hide_whiteout_for_loading"):
		warp_controller.call("hide_whiteout_for_loading")

	await get_tree().process_frame
	if persistent_base != null and persistent_base.has_method("reset_entry_doors_closed"):
		persistent_base.call("reset_entry_doors_closed")

	var progress_cb := func(ratio: float, msg: String):
		if loading_screen != null:
			loading_screen.update_progress(ratio, msg)
	await world_controller._generate_async(world_def, progress_cb)
	RecipeUnlockManager.enter_layer(layer_num)

	var wdef := world_controller.get_current_world_def()
	if clock != null:
		clock.reset_world_clock()
		clock.is_running = not prep_lab_return_pending
	if collapse_controller != null:
		collapse_controller.reset_for_world(wdef.collapse_r0 if wdef != null else WorldDefinition.COLLAPSE_START_RADIUS, Vector3.ZERO)
	if from_console:
		if player != null and is_instance_valid(player):
			if player.has_method("reset_position"):
				player.reset_position(Vector3(0.0, 0.15, 0.8))
			else:
				player.global_position = Vector3(0.0, 0.15, 0.8)
		_capture_initial_enemy_ids()
		if was_in_prep_lab and current_save_id.is_empty() and save_manager != null:
			current_save_id = save_manager.make_save_id(wdef.id if wdef != null else world_def.id, seed_val)
			if esc_menu != null:
				esc_menu.set_save_context(save_manager, current_save_id)
		if hud != null:
			hud.reset_overlays()

	await _prewarm_runtime_shaders_async()
	if loading_screen != null:
		loading_screen.hide_loading()
	is_generating_world = false
	if player != null and is_instance_valid(player):
		player.set_physics_frozen(false)
	if not from_console and warp_controller != null and warp_controller.has_method("finish_async_world_swap"):
		warp_controller.call("finish_async_world_swap")
	if persistent_base != null and persistent_base.has_method("play_entry_opening"):
		persistent_base.call("play_entry_opening")
	if from_console:
		if coop_session != null and coop_session.has_method("is_host") and coop_session.call("is_host"):
			if coop_session.has_method("host_notify_world_transfer_ready"):
				coop_session.call("host_notify_world_transfer_ready", seed_val, layer_num)
		if hud != null:
			hud.show_toast("已强制跃迁至第 %d 层：%s（种子 #%d）" % [layer_num, world_def.display_name, seed_val], 4.0)

func _run_layer2_warp_async(next_seed: int) -> void:
	await warp_to_layer_async(2, next_seed, false)

func _start_new_run(_reuse_initial_world: bool = false, custom_seed: int = 0) -> void:
	if is_generating_world or prep_lab_return_pending:
		return
	var session := get_node_or_null("CoopSession")
	if session != null and session.has_room() and session.is_client():
		hud.show_toast("仅房主可以创建并开启大世界，请等待房主出发！", 3.5)
		return
	_start_new_run_async(custom_seed)

func _start_new_run_async(custom_seed: int = 0, target_layer: int = 1) -> void:
	_exit_spectator_mode()
	if player != null and is_instance_valid(player):
		player.set_physics_frozen(true)
	_exit_prep_lab()
	is_generating_world = true
	_close_all_modals()
	hover_tooltip.hide_tooltip(true)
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
	day_night_controller.reset_for_new_run()
	warp_controller.reset()
	hud.reset_overlays()

	var seed_val := custom_seed if custom_seed != 0 else world_controller.pick_random_seed()
	var layer_num := maxi(1, target_layer)
	var world_def := build_world_definition_for_layer(layer_num, seed_val)
	var coop_session := get_node_or_null("CoopSession")
	if coop_session != null and coop_session.has_method("is_host") and coop_session.call("is_host"):
		if coop_session.has_method("clear_saved_peer_states"):
			coop_session.call("clear_saved_peer_states")
		if coop_session.has_method("host_notify_world_transfer_started"):
			coop_session.call("host_notify_world_transfer_started", seed_val, layer_num, "正在接收房主大世界数据...")
	if loading_screen != null:
		loading_screen.show_loading(_format_layer_loading_title(layer_num, world_def), seed_val)

	await world_controller._generate_async(world_def, func(ratio: float, txt: String):
		if loading_screen != null:
			loading_screen.update_progress(ratio, txt)
	)
	RecipeUnlockManager.enter_layer(layer_num)

	var wdef := world_controller.get_current_world_def()
	collapse_controller.reset_for_world(wdef.collapse_r0 if wdef != null else WorldDefinition.COLLAPSE_START_RADIUS, Vector3.ZERO)
	slime_stats.reset()
	player.reset_position(Vector3(0, 0.15, 0.8))
	_grant_starter_kit()
	_capture_initial_enemy_ids()
	current_save_id = save_manager.make_save_id(wdef.id if wdef != null else "world_a", seed_val)
	_autosave_elapsed = 0.0
	if esc_menu != null:
		esc_menu.set_save_context(save_manager, current_save_id)
	await _prewarm_runtime_shaders_async()
	clock.is_running = not prep_lab_return_pending
	if loading_screen != null:
		loading_screen.hide_loading()
	persistent_base.play_entry_opening()
	is_generating_world = false
	if player != null and is_instance_valid(player):
		player.set_physics_frozen(false)
	if coop_session != null and coop_session.has_method("is_host") and coop_session.call("is_host"):
		if coop_session.has_method("host_notify_world_transfer_ready"):
			coop_session.call("host_notify_world_transfer_ready", seed_val, layer_num)

	var st := world_controller.get_generator_stats()
	hud.show_toast(
		"大世界已生成（种子 #%d | %d 处资源点）！按生物群系探索收集，左键移动/交互。" % [
			seed_val, int(st.get("resources", 0))
		],
		5.5
	)

func _start_initial_session() -> void:
	if is_generating_world or in_prep_lab:
		return
	if not DisplayServer.get_name().to_lower().contains("headless"):
		enter_prep_lab(false)
		return
	_start_new_run(false)


func request_return_to_prep_lab() -> void:
	if in_prep_lab or prep_lab_return_pending:
		return
	prep_lab_return_pending = true
	clock.is_running = false


func enter_prep_lab(auto_save_first: bool = false) -> void:
	if is_generating_world or in_prep_lab:
		return
	prep_lab_return_pending = false
	_exit_spectator_mode()
	if auto_save_first:
		save_current_game(false)
	_close_all_modals()
	_pending_placement = null
	if placement_ghost != null:
		placement_ghost.hide_ghost()
	_stop_wand_autofire()
	if vial_aim != null and vial_aim.has_method("cancel"):
		vial_aim.cancel()
	if hover_tooltip != null:
		hover_tooltip.hide_tooltip(true)
	if interaction_controller != null:
		interaction_controller.clear_active()
	if camera_rig != null:
		camera_rig.clear_camera_shakes()
	if player != null:
		player.stop_movement()
	if world_controller != null:
		world_controller.clear_active_world()
	for c in world_container.get_children():
		world_container.remove_child(c)
		c.queue_free()
	prep_lab = null
	_set_persistent_base_active(true)
	if persistent_cargo != null and is_instance_valid(persistent_cargo):
		for c in persistent_cargo.get_children():
			persistent_cargo.remove_child(c)
			c.queue_free()
		persistent_cargo.visible = false
	if persistent_base != null and is_instance_valid(persistent_base):
		persistent_base.reset()
		persistent_base.set_entry_open_immediate()
	_hurt_pulse = 0.0
	_coop_state_sync_timer = 0.0
	if slime_stats != null:
		slime_stats.reset()
	if inventory != null:
		inventory.reset()
	RecipeUnlockManager.reset_defaults()
	if collapse_controller != null:
		collapse_controller.reset_for_world(WorldDefinition.COLLAPSE_START_RADIUS, Vector3.ZERO)
	if warp_controller != null:
		warp_controller.reset()
	if clock != null:
		clock.reset_all()
		clock.is_running = false
	if hud != null:
		hud.reset_overlays()
	if recipe_unlock_banner != null:
		recipe_unlock_banner.hide_banner()

	prep_lab = PrepLabSceneScript.new()
	world_container.add_child(prep_lab)
	in_prep_lab = true
	_autosave_elapsed = 0.0

	if world_env != null and world_env.environment != null:
		world_env.environment.background_mode = Environment.BG_COLOR
		world_env.environment.background_color = Color(0.05, 0.09, 0.16, 1.0)
	if sun_light != null:
		sun_light.light_color = Color(0.95, 0.97, 1.0)
		sun_light.light_energy = 1.15
	if day_night_controller != null:
		day_night_controller.reset_for_new_run()
		day_night_controller.apply_indoor_override()

	if player != null and prep_lab.has_method("get_spawn_position"):
		player.reset_position(prep_lab.get_spawn_position())
		player.set_physics_frozen(false)
	if esc_menu != null:
		esc_menu.set_in_prep_lab(true)
	if hud != null:
		hud.show_toast("欢迎来到观测实验室 — 与基地内的跃迁核心交互即可开始探险", 5.0)


func is_prep_lab_tutorial_active() -> bool:
	return prep_lab_tutorial != null and prep_lab_tutorial.is_active


func _is_lab_gameplay_blocked() -> bool:
	return in_prep_lab and not is_prep_lab_tutorial_active()


func _exit_prep_lab() -> void:
	if is_prep_lab_tutorial_active():
		prep_lab_tutorial.stop_tutorial(false)
	in_prep_lab = false
	if prep_lab != null and is_instance_valid(prep_lab):
		if prep_lab.get_parent() != null:
			prep_lab.get_parent().remove_child(prep_lab)
		prep_lab.queue_free()
	prep_lab = null
	_set_persistent_base_active(true)
	if persistent_cargo != null and is_instance_valid(persistent_cargo):
		persistent_cargo.visible = true
	if esc_menu != null:
		esc_menu.set_in_prep_lab(false)


func _set_persistent_base_active(active: bool) -> void:
	if _persistent_base_active == active:
		if persistent_base != null and is_instance_valid(persistent_base):
			persistent_base.visible = active
		if persistent_cargo != null and is_instance_valid(persistent_cargo):
			persistent_cargo.visible = active
		return
	_persistent_base_active = active
	if persistent_base != null and is_instance_valid(persistent_base):
		persistent_base.visible = active
		if not active:
			_toggle_base_colliders_recursive(persistent_base, false)
		else:
			_toggle_base_colliders_recursive(persistent_base, true)
			_base_collider_states.clear()
	if persistent_cargo != null and is_instance_valid(persistent_cargo):
		persistent_cargo.visible = active


func _toggle_base_colliders_recursive(node: Node, active: bool) -> void:
	for child in node.get_children():
		if child is CollisionShape3D:
			var cs := child as CollisionShape3D
			var cid := cs.get_instance_id()
			if not active:
				if not _base_collider_states.has(cid):
					_base_collider_states[cid] = cs.disabled
				cs.disabled = true
			else:
				if _base_collider_states.has(cid):
					cs.disabled = bool(_base_collider_states[cid])
				else:
					cs.disabled = false
		_toggle_base_colliders_recursive(child, active)


func _ensure_slime_color_panel() -> void:
	if slime_color_panel != null and is_instance_valid(slime_color_panel):
		return
	var script_path := "res://scripts/ui/slime_color_panel.gd"
	if not ResourceLoader.exists(script_path):
		return
	var panel_script := load(script_path)
	if panel_script != null:
		slime_color_panel = panel_script.new()
		slime_color_panel.name = "SlimeColorPanel"
		if ui_layer != null:
			ui_layer.add_child(slime_color_panel)


func _on_lab_station_interacted(station_type: String) -> void:
	if is_generating_world:
		return
	match station_type:
		"lab_departure":
			var session := get_node_or_null("CoopSession")
			if session != null and session.has_room() and session.is_client():
				if hud != null:
					hud.show_toast("仅房主可以操作跃迁出发台开启大世界，请等待房主出发！", 3.5)
				return
			_close_all_modals()
			if player != null:
				player.stop_movement()
			if lab_departure_dialog != null:
				lab_departure_dialog.open_dialog(save_manager.list_saves())
		"lab_color_pod":
			_close_all_modals()
			if player != null:
				player.stop_movement()
			_ensure_slime_color_panel()
			if slime_color_panel != null and slime_color_panel.has_method("open_panel"):
				slime_color_panel.call("open_panel", player, get_node_or_null("CoopSession"))
			elif hud != null:
				hud.show_toast("凝胶调色舱正在校准中，请稍候再试。", 3.0)
		"lab_coop_terminal":
			_close_all_modals()
			if player != null:
				player.stop_movement()
			if esc_menu != null:
				esc_menu.focus_coop_section()
		"lab_briefing":
			_close_all_modals()
			if player != null:
				player.stop_movement()
			if prep_lab_tutorial != null:
				if prep_lab_tutorial.has_method("request_start_confirmation"):
					prep_lab_tutorial.call("request_start_confirmation")
				else:
					prep_lab_tutorial.start_tutorial()
			elif hud != null:
				hud.show_toast("【第 07 号外勤简报】实验体 #07：前往第 1 层失落林地采集矿物、炼制纯跃迁燃料，在空间坍缩吞噬飞船前启动跃迁核心！", 6.5)


func _try_interact_nearest_lab_station() -> bool:
	if not in_prep_lab or prep_lab == null or not is_instance_valid(prep_lab) or player == null:
		return false
	if not prep_lab.has_method("get_all_stations"):
		return false
	var nearest_type := ""
	var best_dist := INF
	for st in prep_lab.call("get_all_stations"):
		if not (st is Node3D) or not is_instance_valid(st):
			continue
		var n3 := st as Node3D
		var bonus := float(n3.get_meta("interact_radius_bonus", 0.0)) if n3.has_meta("interact_radius_bonus") else 0.0
		var d := Vector2(player.global_position.x - n3.global_position.x, player.global_position.z - n3.global_position.z).length()
		if d <= 2.4 + bonus and d < best_dist:
			best_dist = d
			nearest_type = String(n3.get_meta("interact_type", ""))
	if persistent_base != null and is_instance_valid(persistent_base) and persistent_base.warp_core != null and is_instance_valid(persistent_base.warp_core):
		var core_node := persistent_base.warp_core as Node3D
		var d_core := Vector2(player.global_position.x - core_node.global_position.x, player.global_position.z - core_node.global_position.z).length()
		if d_core <= 2.4 + 1.2 and d_core < best_dist:
			best_dist = d_core
			nearest_type = "lab_departure"
	if nearest_type.is_empty():
		return false
	_on_lab_station_interacted(nearest_type)
	return true

func _capture_initial_enemy_ids() -> void:
	_initial_enemy_ids.clear()
	for enemy in get_tree().get_nodes_in_group("network_enemies"):
		if is_instance_valid(enemy) and not enemy.is_queued_for_deletion() and enemy.has_method("enemy_network_id"):
			_initial_enemy_ids[String(enemy.enemy_network_id())] = true

func save_current_game(is_autosave: bool = false) -> Dictionary:
	if in_prep_lab:
		return {"ok": false, "skipped": true, "reason": "in_prep_lab"}
	if is_generating_world or world_controller == null or world_controller.get_current_world_def() == null:
		return {"ok": false, "reason": "not_ready"}
	if SaveManagerScript.is_multiplayer_client(self):
		if not is_autosave and hud != null:
			hud.show_toast("联机客户端由房主统一存档。", 2.5)
		return {"ok": false, "skipped": true, "reason": "client_no_save"}
	if current_save_id.is_empty():
		var wdef := world_controller.get_current_world_def()
		current_save_id = save_manager.make_save_id(wdef.id, wdef.world_seed)
	var result := save_manager.save_game(self, current_save_id, _initial_enemy_ids)
	_autosave_elapsed = 0.0
	if bool(result.get("ok", false)):
		if esc_menu != null:
			esc_menu.set_save_context(save_manager, current_save_id)
		if hud != null:
			hud.show_toast("已自动存档" if is_autosave else "存档已保存", 2.0 if is_autosave else 2.5)
	elif not is_autosave and hud != null:
		hud.show_toast("存档失败：%s" % String(result.get("reason", "unknown")), 3.0)
	return result

func load_saved_game(save_id: String) -> bool:
	if is_generating_world:
		return false
	var session := get_node_or_null("CoopSession")
	if session != null and session.has_room() and session.is_client():
		if hud != null:
			hud.show_toast("仅房主可以读取存档并开启大世界。")
		return false
	if not save_manager.has_save(save_id):
		if hud != null:
			hud.show_toast("未找到指定存档。")
		return false
	load_saved_game_async(save_id)
	return true

func load_saved_game_async(save_id: String) -> bool:
	if is_generating_world or prep_lab_return_pending:
		return false
	var loaded := save_manager.load_save_data(save_id)
	if not bool(loaded.get("ok", false)):
		if hud != null:
			hud.show_toast("读取存档失败：%s" % String(loaded.get("reason", "corrupt")))
		return false
	var state: Dictionary = loaded["state"]
	var meta: Dictionary = loaded.get("meta", {})
	var world_data: Dictionary = state.get("world", {})
	var world_id := String(world_data.get("world_id", "world_a"))
	var seed_val := int(world_data.get("world_seed", 0))
	if seed_val == 0:
		seed_val = world_controller.pick_random_seed()

	_exit_spectator_mode()
	if player != null and is_instance_valid(player):
		player.set_physics_frozen(true)
	_exit_prep_lab()
	is_generating_world = true
	_close_all_modals()
	hover_tooltip.hide_tooltip(true)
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

	var display_title := String(meta.get("world_name", "菌林大世界（世界 A）" if world_id == "world_a" else "晶原遗迹大世界（世界 B）"))
	var layer_num := 2 if world_id == "world_b" else 1
	var coop_session := get_node_or_null("CoopSession")
	if coop_session != null and coop_session.has_method("is_host") and coop_session.call("is_host"):
		if coop_session.has_method("host_notify_world_transfer_started"):
			coop_session.call("host_notify_world_transfer_started", seed_val, layer_num, "正在接收房主大世界存档数据...")
	if loading_screen != null:
		loading_screen.show_loading(display_title, seed_val)

	var progress_cb := func(ratio: float, txt: String):
		if loading_screen != null:
			loading_screen.update_progress(ratio, txt)
	if world_id == "world_b":
		await world_controller.load_world_b_async(seed_val, progress_cb)
	else:
		await world_controller.load_world_a_async(seed_val, progress_cb)

	_capture_initial_enemy_ids()
	save_manager.apply_state(self, state)
	current_save_id = String(loaded.get("save_id", save_id))
	_autosave_elapsed = 0.0
	if esc_menu != null:
		esc_menu.set_save_context(save_manager, current_save_id)

	await _prewarm_runtime_shaders_async()
	clock.is_running = not slime_stats.is_dead
	if loading_screen != null:
		loading_screen.hide_loading()
	persistent_base.play_entry_opening()
	is_generating_world = false
	if player != null and is_instance_valid(player):
		player.set_physics_frozen(false)
	if coop_session != null and coop_session.has_method("is_host") and coop_session.call("is_host"):
		if coop_session.has_method("host_notify_world_transfer_ready"):
			coop_session.call("host_notify_world_transfer_ready", seed_val, layer_num)

	if hud != null:
		hud.show_toast("已读取存档：%s" % String(meta.get("display_name", current_save_id)), 3.5)
	return true

func delete_saved_game(save_id: String) -> bool:
	var ok := save_manager.delete_save(save_id)
	if ok:
		if current_save_id == save_id:
			current_save_id = ""
		if esc_menu != null:
			esc_menu.set_save_context(save_manager, current_save_id)
		if hud != null:
			hud.show_toast("已删除存档。", 2.0)
	return ok

func _flush_save_and_quit() -> void:
	if not _quit_save_flushed:
		_quit_save_flushed = true
		save_current_game(true)
	var coop := get_node_or_null("CoopSession")
	if coop != null and coop.has_method("disconnect_session"):
		coop.call("disconnect_session")
	get_tree().set_auto_accept_quit(true)
	get_tree().quit()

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

	# 2. Prewarm WorldHPBar overhead HP bar shader
	var hp_quad := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(0.05, 0.05)
	hp_quad.mesh = qm
	hp_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hp_quad.material_override = WorldHPBar.create_material()
	hp_quad.extra_cull_margin = 100.0
	rig.add_child(hp_quad)

	# 3. Prewarm HarvestableProp shared falling leaf shader, WorldParticles harvest_chips &
	#    impact_dust MultiMesh pipelines, unshaded alpha FX, and item cel shaders.
	var leaf_mi := MeshInstance3D.new()
	leaf_mi.mesh = HarvestableProp.get_leaf_quad_mesh()
	leaf_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	leaf_mi.material_override = HarvestableProp.get_shared_leaf_material()
	leaf_mi.set_instance_shader_parameter("leaf_tint", Color(0.45, 0.78, 0.42, 0.85))
	leaf_mi.scale = Vector3.ONE * 0.02
	leaf_mi.extra_cull_margin = 100.0
	rig.add_child(leaf_mi)

	var chip_box := BoxMesh.new()
	chip_box.size = Vector3.ONE * 0.02
	var chip_mat := StandardMaterial3D.new()
	chip_mat.vertex_color_use_as_albedo = true
	chip_mat.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
	chip_mat.roughness = 1.0
	chip_box.material = chip_mat
	var chip_mm := MultiMesh.new()
	chip_mm.transform_format = MultiMesh.TRANSFORM_3D
	chip_mm.use_colors = true
	chip_mm.mesh = chip_box
	chip_mm.instance_count = 1
	chip_mm.visible_instance_count = 1
	chip_mm.set_instance_transform(0, Transform3D.IDENTITY)
	chip_mm.set_instance_color(0, Color(0.65, 0.48, 0.30, 1.0))
	var chip_mmi := MultiMeshInstance3D.new()
	chip_mmi.multimesh = chip_mm
	chip_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	chip_mmi.extra_cull_margin = 100.0
	rig.add_child(chip_mmi)

	var dust_sh := load("res://shaders/impact_dust.gdshader") as Shader
	if dust_sh != null:
		var dust_quad := QuadMesh.new()
		dust_quad.size = Vector2(0.02, 0.02)
		var dust_mat := ShaderMaterial.new()
		dust_mat.shader = dust_sh
		dust_quad.material = dust_mat
		var dust_mm := MultiMesh.new()
		dust_mm.transform_format = MultiMesh.TRANSFORM_3D
		dust_mm.use_colors = true
		dust_mm.use_custom_data = true
		dust_mm.mesh = dust_quad
		dust_mm.instance_count = 1
		dust_mm.visible_instance_count = 1
		dust_mm.set_instance_transform(0, Transform3D.IDENTITY)
		dust_mm.set_instance_color(0, Color(0.80, 0.75, 0.65, 1.0))
		dust_mm.set_instance_custom_data(0, Color(0.25, 0.5, 0.0, 0.0))
		var dust_mmi := MultiMeshInstance3D.new()
		dust_mmi.multimesh = dust_mm
		dust_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		dust_mmi.extra_cull_margin = 100.0
		rig.add_child(dust_mmi)

	var fx_quad := MeshInstance3D.new()
	fx_quad.mesh = qm
	fx_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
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
	if _is_spectating:
		world_display_material.set_shader_parameter("low_health", 0.0)
		return
	var ratio := clampf(new_mass / GameConfig.SLIME_INITIAL_MASS, 0.0, 1.0)
	world_display_material.set_shader_parameter("low_health", 1.0 - smoothstep(0.0, 0.70, ratio))

func _process(delta: float) -> void:
	if prep_lab_return_pending:
		if not is_generating_world:
			enter_prep_lab(false)
		return
	if interaction_controller != null and interaction_controller.active_kind == "melee" and _has_any_panel_open():
		interaction_controller.clear_active()
	if _is_spectating:
		_hurt_pulse = 0.0
		world_display_material.set_shader_parameter("low_health", 0.0)
		world_display_material.set_shader_parameter("hurt_pulse", 0.0)
	else:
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
		if not in_prep_lab and not is_generating_world and not slime_stats.is_dead and (warp_controller == null or not warp_controller.is_warping):
			_autosave_elapsed += delta
			if _autosave_elapsed >= AUTOSAVE_INTERVAL_SEC:
				_autosave_elapsed = 0.0
				save_current_game(true)

	if day_night_controller != null:
		day_night_controller.tick(delta, clock != null and clock.is_running and not in_prep_lab and not is_generating_world)

	if slime_stats != null and slime_stats.is_dead:
		_update_spectator_mode()
	elif _is_spectating:
		_exit_spectator_mode()

	var coop_session := get_node_or_null("CoopSession")
	if coop_session != null and coop_session.active() and coop_session.is_client() and not in_prep_lab and not is_generating_world:
		_coop_state_sync_timer += delta
		if _coop_state_sync_timer >= 1.5:
			_coop_state_sync_timer = 0.0
			if coop_session.has_method("submit_local_player_state"):
				coop_session.call("submit_local_player_state", capture_local_coop_player_state())
	else:
		_coop_state_sync_timer = 0.0

	var focus_node: Node3D = camera_rig.target if (_is_spectating and camera_rig != null and is_instance_valid(camera_rig.target)) else player
	if focus_node != null and is_instance_valid(focus_node):
		RenderingServer.global_shader_parameter_set("player_world_pos", focus_node.global_position)

	if _pending_placement != null and (slime_stats.is_dead or warp_controller.is_warping or _has_any_panel_open() or not inventory.owns_instance(_pending_placement)):
		_pending_placement = null
	if _pending_placement == null and placement_ghost != null:
		placement_ghost.hide_ghost()
	var chat_open: bool = chat_hud != null and chat_hud.is_chat_open()
	var blocking_modal := _has_blocking_modal()
	player.input_locked_by_ui = blocking_modal or _has_inventory_subpanel() or chat_open or _is_spectating
	if player.input_locked_by_ui:
		player.cancel_charge()
	var brewing_modal := brewing_ui.visible and not brewing_ui.embedded_mode
	var crafting_modal := crafting_ui.visible and not crafting_ui.embedded_mode
	var wand_modal := wand_assembly_ui != null and wand_assembly_ui.visible and not wand_assembly_ui.embedded_mode
	menu_shade.visible = research_ui.visible or brewing_modal or distiller_ui.visible or crafting_modal or wand_modal or esc_menu.visible or (lab_departure_dialog != null and lab_departure_dialog.visible) or (slime_color_panel != null and slime_color_panel.visible)
	var show_gameplay_hud := not blocking_modal
	if main_hand_hud != null:
		main_hand_hud.visible = show_gameplay_hud and not _is_lab_gameplay_blocked() and not slime_stats.is_dead and not _is_spectating
		main_hand_hud.set_inventory_mode(inventory_ui.is_open())
	if hud != null:
		hud.set_gameplay_hud_visible(show_gameplay_hud)

	_update_collapse_camera_shake()
	_update_waystone_lantern_collapse()
	_update_selected_outline()
	if loot_beacon_controller != null:
		var show_beacons := Input.is_key_pressed(KEY_CTRL) and not _has_blocking_modal()
		loot_beacon_controller.call("set_beacons_active", show_beacons)

	var mouse_win := get_viewport().get_mouse_position()
	var vp_pos := _window_to_subviewport_pos(mouse_win)
	if vp_pos.x >= 0.0 and player.state == PlayerController.MoveState.CHARGING:
		var aim_pt := camera_rig.raycast_horizontal_plane(vp_pos, player.global_position.y)
		player.update_charge_aim(aim_pt)

	var shift_held := Input.is_key_pressed(KEY_SHIFT)
	if not shift_held and hover_tooltip.is_pinned():
		hover_tooltip.unpin()
	elif shift_held and not hover_tooltip.is_pinned() and hover_tooltip.visible and hover_tooltip.repair_target == null and not blocking_modal:
		hover_tooltip.pin_current()

	if _ui_drag_active:
		hover_tooltip.hide_tooltip(true)
		if hover_outline_controller != null:
			if _ui_drag_can_use_on_player and _is_window_point_over_player(_ui_drag_pos) and is_instance_valid(player) and player._visual_root != null:
				hover_outline_controller.call("set_hovered_target", player._visual_root)
			else:
				_clear_hover_outline()
	elif blocking_modal:
		hover_tooltip.hide_tooltip(true)
		_clear_hover_outline()
	elif hover_tooltip.is_pinned():
		_refresh_pinned_hover_tooltip()
	elif vp_pos.x >= 0.0:
		var gate := hover_tooltip.repair_target
		if is_instance_valid(gate) and _can_offer_portal_repair(gate) and hover_tooltip.get_global_rect().grow(16.0).has_point(mouse_win):
			hover_tooltip.show_repair_offer(gate, inventory, mouse_win)
		elif not _is_pointer_over_ui():
			_update_hover_tooltip(vp_pos, mouse_win)
		else:
			hover_tooltip.hide_tooltip()
			_clear_hover_outline()
	else:
		hover_tooltip.hide_tooltip()
		_clear_hover_outline()

	_update_placement_ghost(vp_pos, delta)
	_update_outline_mask_pass()

func _update_placement_ghost(vp_pos: Vector2, delta: float) -> void:
	if placement_ghost == null:
		return
	if _pending_placement == null or _has_any_panel_open() or slime_stats.is_dead or warp_controller.is_warping or _is_lab_gameplay_blocked():
		placement_ghost.hide_ghost()
		return
	var def := _pending_placement.get_def()
	if def == null or def.placed_scene == null or vp_pos.x < 0.0:
		placement_ghost.hide_ghost()
		return
	var hit := camera_rig.raycast_from_viewport_pos(vp_pos, 1 | 2 | 4 | 8 | 16, false)
	var target_pos: Vector3
	var valid := false
	if not hit.is_empty():
		target_pos = hit["position"]
		valid = not collapse_controller.is_position_collapsed(target_pos) and world_controller.can_place_fixture(hit, player.global_position)
	else:
		target_pos = camera_rig.raycast_horizontal_plane(vp_pos, player.global_position.y)
		valid = false
	placement_ghost.update_preview(def.placed_scene, target_pos, player.global_position, valid, delta)

func _can_use_field_weapon() -> bool:
	return not slime_stats.is_dead and not warp_controller.is_warping and not _player_controls_blocked() \
		and not debug_menu.visible and not _ui_drag_active and (player == null or not player.is_paralyzed())

func _vial_cursor() -> Vector2:
	var pos := _pointer_position if _pointer_position.is_finite() else get_viewport().get_mouse_position()
	if _is_pointer_over_ui(pos):
		return Vector2(-1.0, -1.0)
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
	_process_wand_autofire()
	if vial_aim.held == null:
		return
	if not _can_use_field_weapon() or inventory.get_main_hand_item() != vial_aim.held:
		vial_aim.cancel()
		return
	var cursor := _vial_cursor()
	if cursor.x < 0:
		vial_aim.hide()
		return
	vial_aim.refresh(delta, player, _vial_target(cursor), world_controller)

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_stop_wand_autofire()
		if is_instance_valid(vial_aim):
			vial_aim.cancel()
	elif what == NOTIFICATION_WM_CLOSE_REQUEST:
		_flush_save_and_quit()

func _input(event: InputEvent) -> void:
	if event is InputEventMouse:
		_pointer_position = event.position
	if _wand_fire_held and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and not event.pressed:
		_stop_wand_autofire()
	if vial_aim.held != null and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and not event.pressed:
		var cursor := _vial_cursor()
		if _can_use_field_weapon() and cursor.x >= 0.0:
			var held := inventory.get_main_hand_item()
			var remainder: ItemInstance = null
			if held != null and held.count > 1:
				var single := held.duplicate_split(1)
				remainder = held
				inventory.main_hand_item = single
				vial_aim.held = single
			if vial_aim.release(inventory, player, _vial_target(cursor), world_controller):
				if remainder != null:
					inventory.main_hand_item = remainder
					inventory.main_hand_changed.emit(remainder)
					inventory.inventory_changed.emit()
				inventory.wear_active_tool_belt(Inventory.TOOL_BELT_ACTION_WEAR)
				audio_synth.play("drop")
			elif remainder != null:
				remainder.count += 1
				inventory.main_hand_item = remainder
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
	if chat_hud != null and chat_hud.is_chat_open():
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
				KEY_T:
					if chat_hud != null and not _has_any_panel_open():
						player.cancel_charge()
						player.stop_movement()
						chat_hud.open_chat()
						get_viewport().set_input_as_handled()
						return
				KEY_A, KEY_LEFT:
					if _is_spectating and not _has_any_panel_open():
						_cycle_spectate_target(-1)
						get_viewport().set_input_as_handled()
						return
				KEY_D, KEY_RIGHT:
					if _is_spectating and not _has_any_panel_open():
						_cycle_spectate_target(1)
						get_viewport().set_input_as_handled()
						return
				KEY_M:
					if not _is_lab_gameplay_blocked() and not slime_stats.is_dead and not _has_any_panel_open():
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
					if not _is_lab_gameplay_blocked() and not slime_stats.is_dead:
						inventory_ui.toggle()
					return
				KEY_C:
					if not _is_lab_gameplay_blocked() and not slime_stats.is_dead:
						if inventory_ui.is_open() and inventory_ui.get_right_mode() in ["crafting", "brewing"]:
							inventory_ui.close_panel()
							interaction_controller.clear_active()
						else:
							_open_crafting_panel()
					return
				KEY_R:
					if not _is_lab_gameplay_blocked() and not _has_any_panel_open() and not slime_stats.is_dead and not warp_controller.is_warping:
						var vp := _window_to_subviewport_pos(get_viewport().get_mouse_position())
						if vp.x >= 0.0:
							_throw_main_hand_at(camera_rig.raycast_horizontal_plane(vp, player.global_position.y))
					return
				KEY_1, KEY_KP_1:
					if not _is_lab_gameplay_blocked() and not _player_controls_blocked():
						_select_hotbar_slot(0)
					return
				KEY_2, KEY_KP_2:
					if not _is_lab_gameplay_blocked() and not _player_controls_blocked():
						_select_hotbar_slot(1)
					return
				KEY_3, KEY_KP_3:
					if not _is_lab_gameplay_blocked() and not _player_controls_blocked():
						_select_hotbar_slot(2)
					return
				KEY_4, KEY_KP_4:
					if not _is_lab_gameplay_blocked() and not _player_controls_blocked():
						_select_hotbar_slot(3)
					return
				KEY_ESCAPE:
					_stop_wand_autofire()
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
					if not _player_controls_blocked() and not slime_stats.is_dead:
						var vp_pos := _window_to_subviewport_pos(get_viewport().get_mouse_position())
						var aim_pt := camera_rig.raycast_horizontal_plane(vp_pos, player.global_position.y) if vp_pos.x >= 0.0 else player.global_position + Vector3(0, 0, 1)
						player.handle_space_pressed(aim_pt)
					return
		elif not ke.pressed and ke.keycode == KEY_SPACE:
			if player.state == PlayerController.MoveState.CHARGING:
				if _player_controls_blocked():
					player.cancel_charge()
				else:
					player.handle_space_released()
			return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			return
		if mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			if _is_pointer_over_ui(mb.position) or not _can_use_field_weapon():
				return
			if player.state == PlayerController.MoveState.CHARGING:
				player.cancel_charge()
				return
			var held := inventory.get_main_hand_item()
			var definition := held.get_def() if held != null else null
			if definition != null and definition.is_wand():
				_begin_wand_fire_hold(held)
			elif definition != null and definition.is_sling():
				_fire_main_hand_sling()
			elif definition != null and held.item_id == "simple_teleport_device":
				_begin_remote_portal_teleport(held)
			elif definition != null and definition.shatter_radius > 0.0:
				vial_aim.begin(held)
				var cursor := _vial_cursor()
				if cursor.x >= 0.0:
					vial_aim.refresh(0.0, player, _vial_target(cursor), world_controller)
			return
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			if _is_pointer_over_ui(mb.position) or _player_controls_blocked() or slime_stats.is_dead:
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
	var ov: Vector2 = camera_rig.current_overscan_px if camera_rig != null else Vector2.ZERO
	var sp := camera_rig.subpixel_offset if camera_rig != null else Vector2.ZERO
	return map_normalized_to_subviewport_pos(rel, ov, sp)

static func map_normalized_to_subviewport_pos(rel: Vector2, overscan_px, subpixel_offset: Vector2) -> Vector2:
	var ov: Vector2 = overscan_px if overscan_px is Vector2 else Vector2(float(overscan_px), float(overscan_px))
	return Vector2(
		ov.x + rel.x * float(GameConfig.RENDER_WIDTH) + subpixel_offset.x,
		ov.y + rel.y * float(GameConfig.RENDER_HEIGHT) - subpixel_offset.y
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
	world_display_material.set_shader_parameter("overscan_px", CameraRig.compute_overscan_px(true))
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
	var ref_pos: Vector3
	if _is_spectating:
		if not is_instance_valid(camera_rig.target) or camera_rig.target == player:
			camera_rig.set_continuous_camera_shake("collapse_edge", 0.0)
			return
		ref_pos = camera_rig.target.global_position
	else:
		ref_pos = player.global_position
	var d := Vector2(
		ref_pos.x - collapse_controller.center.x,
		ref_pos.z - collapse_controller.center.z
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

func _update_waystone_lantern_collapse() -> void:
	if collapse_controller == null or not collapse_controller.is_collapsing:
		return
	for node in get_tree().get_nodes_in_group("waystone_lanterns"):
		if not (node is Node3D) or not is_instance_valid(node) or node.is_queued_for_deletion():
			continue
		var lantern := node as Node3D
		if lantern.has_method("is_collapsed") and bool(lantern.call("is_collapsed")):
			continue
		if collapse_controller.is_position_collapsed(lantern.global_position):
			if lantern.has_method("set_collapsed"):
				lantern.call("set_collapsed", true)

func _on_waystone_lantern_interacted(lantern: Node3D) -> void:
	if lantern == null or not is_instance_valid(lantern) or lantern.is_queued_for_deletion():
		return
	if lantern.has_method("is_collapsed") and bool(lantern.call("is_collapsed")):
		return
	var fixtures := get_tree().get_first_node_in_group("shared_fixtures")
	if fixtures != null and fixtures.has_method("request_light_lantern") and bool(fixtures.call("request_light_lantern", lantern)):
		return
	lantern.set_meta("waystone_was_lit", true)
	var result: Dictionary = {}
	if lantern.has_method("light_lantern"):
		result = lantern.call("light_lantern", player, true)
	if not bool(result.get("lit", true)):
		return
	var first_time := bool(result.get("first_time", false))
	var variant := String(result.get("variant", lantern.get("lantern_variant")))
	on_waystone_lantern_lit_synced(lantern, first_time, variant, true, true)

func on_waystone_lantern_lit_synced(lantern: Node3D, first_time: bool, variant: String, is_actor: bool, spawn_world_loot: bool) -> void:
	if lantern == null or not is_instance_valid(lantern):
		return
	if exploration_map != null and exploration_map.has_method("reveal_around_world_pos"):
		exploration_map.reveal_around_world_pos(lantern.global_position, 30.0)
	if audio_synth != null and (is_actor or (is_instance_valid(player) and player.global_position.distance_squared_to(lantern.global_position) <= 24.0 * 24.0)):
		audio_synth.play("circuit_ready" if first_time else "pickup")
	if not first_time:
		return
	match variant:
		"normal", "":
			if is_actor and slime_stats != null and not slime_stats.is_dead:
				slime_stats.effects.stack("agility", 4.0 / GameConfig.AGILITY_DECAY_SECONDS)
		"swift":
			if is_actor and slime_stats != null and not slime_stats.is_dead:
				slime_stats.effects.stack("agility", 18.0 / GameConfig.AGILITY_DECAY_SECONDS)
		"vital":
			if is_actor and slime_stats != null and not slime_stats.is_dead:
				slime_stats.heal_mass(12.0)
		"cache":
			if spawn_world_loot and interaction_controller != null:
				var cache_pool := ["mat_pebble", "mat_resin", "mat_crystal", "mat_parts"]
				var drop_count := randi_range(1, 2)
				for _i in range(drop_count):
					var item_id: String = cache_pool[randi() % cache_pool.size()]
					if ItemDatabase.get_item(item_id) != null:
						interaction_controller.spawn_burst_loot(item_id, 1, lantern.global_position)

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
	if interaction_controller.active_kind == "melee":
		interaction_controller.clear_active()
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
			if col.is_in_group("enemies") and interaction_controller.can_command_melee():
				if player != null and player.is_paralyzed():
					return
				interaction_controller.command_melee(col)
			else:
				player.command_interact_with(col)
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

# Shift expands and pins the inspection text in place for the current target.
func _build_hover_info(col: Object, detailed: bool) -> Dictionary:
	var info: Dictionary = {}
	var outline_target: Node3D = null
	if col == null or not is_instance_valid(col):
		return {"info": info, "outline_target": outline_target}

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
		if t == "waystone_lantern":
			var title := String(col.call("get_hover_title")) if col.has_method("get_hover_title") else "路标石灯"
			var desc := String(col.call("get_hover_description")) if col.has_method("get_hover_description") else ""
			var collapsed := col.has_method("is_collapsed") and bool(col.call("is_collapsed"))
			var lit := col.has_method("is_lit") and bool(col.call("is_lit"))
			info = {
				"title": title,
				"body": desc,
				"accent": Color("#8b949e") if collapsed else (Color("#ffcf6e") if lit else Color("#d6c9a5")),
			}
		elif in_prep_lab and t == "warp_core" and not (is_prep_lab_tutorial_active() and prep_lab_tutorial.is_warp_core_fuel_step()):
			info = persistent_base.get_lab_core_hover_info(detailed)
		else:
			var payload := cargo_tracker.compute_payload(slime_stats, inventory, persistent_base.core_fuel_units) if (detailed or t == "warp_core") else {}
			info = persistent_base.get_device_hover_info(t, detailed, payload)

	if (Fixture.disabled(col) or (col.has_method("is_collapsed") and bool(col.call("is_collapsed")))) and not info.is_empty():
		if not (col is Node and String(col.get_meta("interact_type", "")) == "waystone_lantern"):
			info["body"] = "已被空间褪色覆盖，无法使用。"
		outline_target = null
	return {"info": info, "outline_target": outline_target}

func _refresh_pinned_hover_tooltip() -> void:
	var target := hover_tooltip.get_pinned_target()
	if target == null or not is_instance_valid(target):
		return
	var built := _build_hover_info(target, true)
	var fresh_info: Dictionary = built["info"]
	if not fresh_info.is_empty():
		hover_tooltip.update_pinned_info(fresh_info)

func _update_hover_tooltip(vp_pos: Vector2, screen_pos: Vector2) -> void:
	var hit := camera_rig.raycast_hover_frontmost(vp_pos)
	if hit.is_empty():
		hover_tooltip.hide_tooltip()
		_clear_hover_outline()
		return
	var col = hit["collider"]
	var shift_held := Input.is_key_pressed(KEY_SHIFT)
	var detailed := shift_held or (esc_menu != null and esc_menu.always_detailed_tooltip)
	var built := _build_hover_info(col, detailed)
	var info: Dictionary = built["info"]
	var outline_target: Node3D = built["outline_target"]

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
		hover_tooltip.show_info(info, detailed, screen_pos, col)
		if shift_held:
			hover_tooltip.pin_current(col)

func _can_offer_portal_repair(gate: PortalRuin) -> bool:
	return is_instance_valid(gate) and gate.is_in_repair_reach(player) and not slime_stats.is_dead and not warp_controller.is_warping and not _has_any_panel_open()

func _is_pointer_over_ui(at := Vector2.INF) -> bool:
	if not at.is_finite():
		at = get_viewport().get_mouse_position()
	if inventory_ui.is_open() and inventory_ui._is_point_in_ui_panels(at):
		return true
	var hovered := get_viewport().gui_get_hovered_control()
	return hovered != null

func _has_inventory_subpanel() -> bool:
	return inventory_ui.is_open() and inventory_ui.get_right_mode() != "details"

func _player_controls_blocked() -> bool:
	return _has_blocking_modal() or _has_inventory_subpanel() or _is_spectating \
		or (chat_hud != null and chat_hud.is_chat_open())

func _has_blocking_modal() -> bool:
	if _developer_console != null and _developer_console.visible:
		return true
	var brewing_modal := brewing_ui.visible and not brewing_ui.embedded_mode
	var crafting_modal := crafting_ui != null and crafting_ui.visible and not crafting_ui.embedded_mode
	var wand_modal := wand_assembly_ui != null and wand_assembly_ui.visible and not wand_assembly_ui.embedded_mode
	return is_generating_world or research_ui.visible or (exploration_map != null and exploration_map.visible) or brewing_modal or (distiller_ui != null and distiller_ui.visible) or crafting_modal or wand_modal or core_ui.visible or (esc_menu != null and esc_menu.visible) or (lab_departure_dialog != null and lab_departure_dialog.visible) or (slime_color_panel != null and slime_color_panel.visible) or (prep_lab_tutorial != null and prep_lab_tutorial.has_method("is_confirmation_open") and bool(prep_lab_tutorial.call("is_confirmation_open")))

func _has_any_panel_open() -> bool:
	return _has_blocking_modal() or inventory_ui.is_open() or debug_menu.visible

func _close_non_inventory_modals() -> void:
	if _developer_console != null and _developer_console.visible:
		_developer_console.call("close")
	if prep_lab_tutorial != null and prep_lab_tutorial.has_method("close_confirmation"):
		prep_lab_tutorial.call("close_confirmation")
	research_ui.close_panel()
	if exploration_map != null:
		exploration_map.hide()
	if distiller_ui != null:
		distiller_ui.close_panel()
	core_ui.close_panel()
	if lab_departure_dialog != null:
		lab_departure_dialog.close_dialog()
	if slime_color_panel != null and slime_color_panel.has_method("close_panel"):
		slime_color_panel.call("close_panel")
	if esc_menu != null:
		esc_menu.close_panel()
	if chat_hud != null and chat_hud.is_chat_open():
		chat_hud.close_chat()

func _close_all_modals() -> void:
	_close_non_inventory_modals()
	brewing_ui.force_interrupt()
	if crafting_ui != null:
		crafting_ui.close_panel()
	if wand_assembly_ui != null:
		wand_assembly_ui.close_panel()
	inventory_ui.close_panel()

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

func _has_available_remote_portal() -> bool:
	if exploration_map == null:
		return false
	for gate: Node3D in get_tree().get_nodes_in_group("portal_ruins"):
		if _portal_available(gate) and exploration_map.is_portal_discovered(gate):
			return true
	return false

func _begin_remote_portal_teleport(item: ItemInstance) -> bool:
	if slime_stats.is_dead or warp_controller.is_warping or _is_lab_gameplay_blocked():
		hud.show_toast("当前无法使用简易传送仪。")
		return false
	if not inventory.has_teleport_device(item):
		return false
	if not _has_available_remote_portal():
		hud.show_toast("暂无已发现且已开启的传送门。")
		return false
	inventory_ui.close_panel()
	_close_non_inventory_modals()
	player.cancel_charge()
	player.stop_movement()
	vial_aim.cancel()
	interaction_controller.clear_active()
	_pending_remote_teleport_item = item
	exploration_map.open_remote_portal_map()
	return true

func _on_portal_selected(source: Node3D, destination: Node3D) -> void:
	if not exploration_map.visible or slime_stats.is_dead or warp_controller.is_warping:
		return
	var is_remote := source == null
	if is_remote:
		if not inventory.has_teleport_device(_pending_remote_teleport_item):
			exploration_map.hide()
			return
	else:
		if not _portal_available(source) or not source.contains_player(player):
			exploration_map.hide()
			return
		if source == destination:
			return
	if not _portal_available(destination) or not exploration_map.is_portal_discovered(destination):
		return
	var front: Vector3 = destination.get_arrival_position()
	var center := destination.global_position
	var landing := find_safe_landing(Vector2(center.x, center.z), Vector2(front.x, front.z), 8)
	if not landing.is_finite():
		hud.show_toast("这座门前没有安全落点。")
		return
	if is_remote:
		if not inventory.consume_teleport_device(_pending_remote_teleport_item):
			exploration_map.hide()
			return
		_pending_remote_teleport_item = null
	exploration_map.hide()
	interaction_controller.clear_active()
	player.reset_position(landing)
	audio_synth.play("warp_done")

func _open_crafting_panel(station: PhysicalItem = null) -> void:
	if _is_lab_gameplay_blocked() or is_generating_world or slime_stats.is_dead:
		return
	if inventory_ui.is_open() and inventory_ui.get_right_mode() == "crafting" and station == null:
		inventory_ui.close_panel()
		interaction_controller.clear_active()
		return
	_close_non_inventory_modals()
	player.stop_movement()
	inventory_ui.open_crafting(station)

func _open_brewing_station(station: PhysicalItem) -> void:
	if is_generating_world or slime_stats.is_dead or warp_controller.is_warping:
		return
	_close_non_inventory_modals()
	player.stop_movement()
	inventory_ui.open_brewing_station(station)

func _open_distiller_station(station: PhysicalItem) -> void:
	if is_generating_world or slime_stats.is_dead or warp_controller.is_warping:
		return
	_close_all_modals()
	player.stop_movement()
	distiller_ui.open_station_panel(station)

func _open_portable_mortar() -> void:
	_open_workshop_brewing_tab()

func _open_workshop_crafting_tab(target_recipe_id: String = "") -> void:
	if _is_lab_gameplay_blocked() or is_generating_world or slime_stats.is_dead:
		return
	_close_non_inventory_modals()
	player.stop_movement()
	inventory_ui.open_crafting(null, target_recipe_id)

func _open_workshop_brewing_tab(target_recipe_id: String = "") -> void:
	if _is_lab_gameplay_blocked() or is_generating_world or slime_stats.is_dead:
		return
	_close_non_inventory_modals()
	player.stop_movement()
	var tools := inventory.get_mortar_tools()
	if not tools.is_empty():
		inventory_ui.open_portable_mortar(tools[0])
		if not target_recipe_id.is_empty() and brewing_ui.has_method("select_recipe_by_id"):
			brewing_ui.call("select_recipe_by_id", target_recipe_id)
		return
	inventory_ui.open_brewing_browse(target_recipe_id)

func _on_recipe_unlock_banner_jump(recipe_id: String, kind: String) -> void:
	if in_prep_lab or is_generating_world or slime_stats.is_dead:
		return
	if kind in ["mortar", "alchemy"]:
		_open_workshop_brewing_tab(recipe_id)
	else:
		_open_workshop_crafting_tab(recipe_id)

func _grant_starter_kit() -> void:
	if in_prep_lab or inventory == null:
		return
	var wand := WandAssembly.create_starter_simple_wand()
	if inventory.add_instance(wand):
		var idx := inventory.stacks.find(wand)
		if idx >= 0 and inventory.get_main_hand_item() == null:
			inventory.equip_to_main_hand_from_stack(idx)

func _open_wand_assembly(wand: ItemInstance) -> void:
	if wand == null or is_generating_world or slime_stats.is_dead or warp_controller.is_warping:
		return
	_close_non_inventory_modals()
	player.stop_movement()
	inventory_ui.open_wand_assembly(wand)

func _on_cracked_vial_shattered(event: Dictionary) -> void:
	const CrackedVialScript := preload("res://scripts/data/cracked_vial.gd")
	audio_synth.play("weapon_break")
	hud.show_toast(CrackedVialScript.describe_event(event), 4.0)
	if is_instance_valid(player) and player.is_inside_tree():
		CrackedVialScript.play_shatter_fx(get_tree(), player.global_position + Vector3.UP * 0.5, event.get("liquid_color", CrackedVialScript.GLASS_TINT), float(event.get("units", 0.0)))

func _on_item_broken_by_durability(item_id: String, _count: int) -> void:
	var def := ItemDatabase.get_item(item_id)
	var item_name := def.display_name if def != null else item_id
	audio_synth.play("weapon_break")
	if def != null and def.is_wand():
		hud.show_toast("%s 已损坏！可打开装配面板取出药瓶与构件" % item_name)
	else:
		hud.show_toast("%s 已损坏" % item_name)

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
		hud.show_toast("制作设施耐久耗尽，已损毁。", 4.0)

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

func _stop_wand_autofire() -> void:
	_wand_fire_held = false
	_wand_fire_item = null

func _can_continue_wand_autofire() -> bool:
	return inventory != null and _can_use_field_weapon() \
		and (player == null or player.state != PlayerController.MoveState.CHARGING)

func _begin_wand_fire_hold(held: ItemInstance) -> void:
	if held == null or held.get_def() == null or not held.get_def().is_wand():
		_stop_wand_autofire()
		return
	if not _can_continue_wand_autofire():
		_stop_wand_autofire()
		return
	_wand_fire_held = true
	_wand_fire_item = held
	_cast_main_hand_wand()

func _process_wand_autofire() -> void:
	if not _wand_fire_held:
		return
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		_stop_wand_autofire()
		return
	if not _can_continue_wand_autofire():
		_stop_wand_autofire()
		return
	var held := inventory.get_main_hand_item()
	var def := held.get_def() if held != null else null
	if held == null or held != _wand_fire_item or def == null or not def.is_wand():
		_stop_wand_autofire()
		return
	if inventory.is_wand_cooling_down():
		return
	_cast_main_hand_wand()

func _cast_main_hand_wand() -> void:
	if not _can_continue_wand_autofire():
		_stop_wand_autofire()
		return
	if inventory.is_wand_cooling_down():
		return
	var cursor := _vial_cursor()
	var parent := world_controller.get_world_items_parent()
	if cursor.x < 0.0 or parent == null:
		return
	var flight := preload("res://scripts/world/wand_bolt.gd")
	var start := flight.cast_origin(player.global_position, world_controller.get_water_depth_at(player.global_position) > 0.0)
	var aim := flight.resolve_aim_point(get_tree(), camera_rig, cursor, start, player)
	var direction := start.direction_to(aim)
	if direction.is_zero_approx():
		return
	var held := inventory.get_main_hand_item()
	if held == null or held.get_def() == null or not held.get_def().is_wand():
		_stop_wand_autofire()
		return
	var cast_res := inventory.take_wand_cast()
	if not bool(cast_res.get("ok", false)):
		var reason := str(cast_res.get("reason", ""))
		if reason != "cooldown":
			_stop_wand_autofire()
			if reason != "":
				hud.show_toast(reason)
		return
	if bool(cast_res.get("accumulator_skipped", false)):
		player.animate_wand_cast(direction)
		audio_synth.play("module_snap")
		var charge := int(cast_res.get("accumulator_charge", 1))
		var period := maxi(1, int(cast_res.get("accumulator_period", 3)))
		hud.show_toast("蓄压阀充能中 (%d/%d)" % [charge, period])
		return
	var sample: Dictionary = cast_res.get("sample", {})
	var streams: Array = cast_res.get("streams", [])
	var cast_plan: Dictionary = cast_res.get("cast_plan", {})
	if cast_plan.is_empty():
		cast_plan = {"deliveries": streams if not streams.is_empty() else [{}]}
	var effect_ctx: Dictionary = cast_res.get("effect_context", {})
	var ancient := bool(cast_res.get("ancient", held.item_id == "ancient_wand"))
	var visible_origin := map_normalized_to_subviewport_pos(Vector2.ZERO, camera_rig.current_overscan_px, camera_rig.subpixel_offset)
	var visible := Rect2(visible_origin, Vector2(GameConfig.RENDER_WIDTH, GameConfig.RENDER_HEIGHT))
	player.animate_wand_cast(direction)
	var payload_bundle := {
		"total_sample": sample,
		"samples_by_inlet": cast_res.get("samples_by_inlet", {}),
		"contexts_by_inlet": cast_res.get("contexts_by_inlet", {}),
		"effect_context": effect_ctx,
	}
	var aim_ctx := {
		"start": start,
		"direction": direction,
		"aim_point": aim,
		"camera": camera_rig.camera,
		"visible_rect": visible,
		"ancient": ancient,
		"world_controller": world_controller,
	}
	var delivery_runner := preload("res://scripts/world/wand_delivery_runner.gd")
	delivery_runner.execute(parent, player, cast_plan, payload_bundle, aim_ctx)

func _fire_main_hand_sling() -> void:
	if inventory.is_sling_cooling_down() or not _can_use_field_weapon():
		return
	var cursor := _vial_cursor()
	var parent := world_controller.get_world_items_parent()
	if cursor.x < 0.0 or parent == null:
		return
	var held := inventory.get_main_hand_item()
	if held == null or held.get_def() == null or not held.get_def().is_sling():
		return
	if held.is_broken():
		hud.show_toast("投石包已损坏")
		return
	var shot := inventory.take_sling_shot()
	if not shot.get("ok", false):
		var reason := String(shot.get("reason", ""))
		if reason == "no_ammo":
			hud.show_toast("背包内没有碎石，无法使用投石包")
		elif reason == "broken":
			hud.show_toast("投石包已损坏")
		return
	var SlingStone := preload("res://scripts/world/sling_stone.gd")
	var start := vial_aim.launch_point(player)
	var aim := _vial_target(cursor)
	var velocity := SlingStone.launch_velocity(start, aim)
	var dir := Vector3(velocity.x, 0.0, velocity.z)
	if not dir.is_zero_approx():
		player.animate_wand_cast(dir.normalized())
	var stone := SlingStone.new()
	parent.add_child(stone)
	stone.launch(player, start, velocity, shot.get("base_effects", {}), world_controller)
	audio_synth.play("drop")

func _on_dose_consumed(sample: Dictionary, vessel_radius: float, effect_context: Dictionary = {}) -> void:
	var combustion := preload("res://scripts/interaction/combustion.gd")
	var effects := InteractionResolver.dose_effects(sample, effect_context)
	var radius := vessel_radius if vessel_radius > 0.0 else ItemDatabase.get_item("glass_vial").shatter_radius
	var area := combustion.profile(sample, radius, effects)
	if area.explosive and player.is_inside_tree():
		combustion.burst(player, player.global_position, effects, area, player)

func _throw_main_hand_at(aim: Vector3) -> void:
	var held := inventory.get_main_hand_item()
	if held == null or held.get_def().shatter_radius > 0.0 or player.state == PlayerController.MoveState.CHARGING or player.is_paralyzed():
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
	inventory.wear_active_tool_belt(Inventory.TOOL_BELT_ACTION_WEAR)
	var speed := clampf(9.0 / sqrt(maxf(1.0, item.mass)), 3.0, 9.0)
	item.linear_velocity = direction * speed + Vector3.UP * 2.2
	audio_synth.play("drop")

func _select_hotbar_slot(slot_index: int) -> void:
	if slime_stats.is_dead or inventory == null:
		return
	if slot_index >= inventory.get_hotbar_size():
		return
	if slot_index != inventory.active_hotbar_index:
		_stop_wand_autofire()
		if vial_aim.held != null:
			vial_aim.cancel()
	inventory.select_hotbar_slot(slot_index)

func _on_main_hand_drop_requested() -> void:
	_on_hotbar_drop_requested(inventory.active_hotbar_index if inventory != null else 0)

func _on_hotbar_drop_requested(slot_index: int) -> void:
	if warp_controller.is_warping:
		hud.show_toast("跃迁倒计时中禁止吐出物品")
		return
	var inst := inventory.drop_hotbar_slot(slot_index)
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
	player.stop_movement()
	inventory_ui.open_portable_mortar(inst)

func _on_inventory_empty_container(stack_index: int) -> void:
	if inventory.empty_container_at(stack_index):
		audio_synth.play("drop")
		hud.show_toast("已倒空容器内容物。")

func _on_inventory_use_requested(stack_index: int) -> void:
	if slime_stats.is_dead:
		return
	_show_item_use(inventory.use_item_at(stack_index))

func _on_main_hand_use_requested(slot_index: int) -> void:
	if slime_stats.is_dead or inventory == null:
		return
	if slot_index >= 0 and slot_index < inventory.get_hotbar_size() and slot_index != inventory.active_hotbar_index:
		inventory.select_hotbar_slot(slot_index)
	_show_item_use(inventory.use_main_hand_item())

func _on_main_hand_slot_right_clicked(_slot_index: int, item: ItemInstance) -> void:
	if item == null or inventory_ui.is_open() or _has_blocking_modal() or slime_stats.is_dead or warp_controller.is_warping or _is_lab_gameplay_blocked():
		return
	var def := item.get_def()
	if def == null:
		return
	if def.is_mortar_tool:
		player.stop_movement()
		inventory_ui.open_portable_mortar(item)
	elif def.is_wand():
		_open_wand_assembly(item)
	elif item.item_id == "simple_teleport_device":
		_begin_remote_portal_teleport(item)

func _on_inventory_drag_world_state_changed(active: bool, item: ItemInstance, global_pos: Vector2, can_use_on_player: bool) -> void:
	_ui_drag_active = active
	_ui_drag_item = item if active else null
	_ui_drag_pos = global_pos if active else Vector2.ZERO
	_ui_drag_can_use_on_player = active and can_use_on_player
	if not active:
		_clear_hover_outline()

const PLAYER_FEED_SNAP_RADIUS_PX: float = 96.0

func _subviewport_to_window_pos(vp_pos: Vector2) -> Vector2:
	var rect := world_display.get_global_rect()
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		rect = get_viewport().get_visible_rect()
	var ov: Vector2 = camera_rig.current_overscan_px if camera_rig != null else Vector2.ZERO
	var sp := camera_rig.subpixel_offset if camera_rig != null else Vector2.ZERO
	var rel := Vector2(
		(vp_pos.x - ov.x - sp.x) / float(GameConfig.RENDER_WIDTH),
		(vp_pos.y - ov.y + sp.y) / float(GameConfig.RENDER_HEIGHT)
	)
	return rect.position + rel * rect.size

func _get_player_window_pos() -> Vector2:
	if player == null or not is_instance_valid(player) or camera_rig == null or camera_rig.camera == null:
		return Vector2(-1, -1)
	var center_world := player.global_position + Vector3(0.0, 0.35, 0.0)
	if camera_rig.camera.is_position_behind(center_world):
		return Vector2(-1, -1)
	var vp_pos := camera_rig.camera.unproject_position(center_world)
	return _subviewport_to_window_pos(vp_pos)

func _is_window_point_over_player(window_pos: Vector2) -> bool:
	if player == null or not is_instance_valid(player) or camera_rig == null:
		return false
	var player_win := _get_player_window_pos()
	if player_win.x >= 0.0 and window_pos.distance_to(player_win) <= PLAYER_FEED_SNAP_RADIUS_PX:
		return true
	var vp_pos := _window_to_subviewport_pos(window_pos)
	if vp_pos.x < 0.0:
		return false
	var hit := camera_rig.raycast_from_viewport_pos(vp_pos, 1 << 2, false)
	return not hit.is_empty() and hit.get("collider") == player

func _on_hand_action(action: String) -> void:
	if slime_stats.is_dead or _has_any_panel_open() or warp_controller.is_warping:
		return
	var held := inventory.main_hand_item
	if held == null:
		return
	if action == "assemble":
		_open_wand_assembly(held)
		return
	var def := held.get_def()
	if action == "mortar" and def != null and def.is_mortar_tool:
		player.stop_movement()
		inventory_ui.open_portable_mortar(held)
	elif action == "use":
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
	if eff == "remote_portal_teleport":
		_begin_remote_portal_teleport(res.get("item") as ItemInstance)
		return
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


func _update_spectator_mode() -> void:
	if in_prep_lab or is_generating_world or prep_lab_return_pending:
		return
	if slime_stats == null or not slime_stats.is_dead:
		if _is_spectating:
			_exit_spectator_mode()
		return
	var session := get_node_or_null("CoopSession")
	if session == null or not session.has_room():
		request_return_to_prep_lab()
		return
	var alive_peers: Array = session.call("get_alive_spectate_peers") if session.has_method("get_alive_spectate_peers") else []
	if alive_peers.is_empty():
		# A missing avatar is not proof of death. Wait for the host's decision.
		if _is_spectating:
			_exit_spectator_mode()
		return
	if not alive_peers.has(_spectate_peer_id):
		_spectate_peer_id = int(alive_peers[0])
	var target_avatar = session.avatars.get(_spectate_peer_id)
	if not is_instance_valid(target_avatar):
		return
	_is_spectating = true
	_hurt_pulse = 0.0
	if world_display_material != null:
		world_display_material.set_shader_parameter("low_health", 0.0)
		world_display_material.set_shader_parameter("hurt_pulse", 0.0)
	if clock != null:
		clock.is_running = true
	if camera_rig != null and camera_rig.target != target_avatar:
		camera_rig.target = target_avatar
	if hud != null:
		var peer_name: String = String(session.call("get_peer_name", _spectate_peer_id)) if session.has_method("get_peer_name") else ("玩家#%d" % _spectate_peer_id)
		hud.set_spectating(true, peer_name, alive_peers.size() > 1)


func _cycle_spectate_target(step: int) -> void:
	if not _is_spectating:
		return
	var session := get_node_or_null("CoopSession")
	if session == null or not session.has_method("get_alive_spectate_peers"):
		return
	var alive_peers: Array = session.call("get_alive_spectate_peers")
	if alive_peers.size() <= 1:
		return
	var idx := alive_peers.find(_spectate_peer_id)
	if idx < 0:
		idx = 0
	else:
		idx = posmod(idx + step, alive_peers.size())
	_spectate_peer_id = int(alive_peers[idx])
	_update_spectator_mode()


func _exit_spectator_mode() -> void:
	_is_spectating = false
	_spectate_peer_id = -1
	if camera_rig != null and player != null and is_instance_valid(player):
		camera_rig.target = player
	if hud != null and hud.has_method("set_spectating"):
		hud.set_spectating(false)


func capture_local_coop_player_state() -> Dictionary:
	if save_manager == null:
		return {}
	var state := save_manager.capture_player_bundle(player, slime_stats, inventory)
	if not in_prep_lab and exploration_map != null:
		state["exploration_map"] = save_manager.serialize_exploration_map(exploration_map)
		if world_controller != null and world_controller.get_current_world_def() != null:
			state["exploration_world_id"] = world_controller.get_current_world_id()
			state["exploration_world_seed"] = world_controller.get_current_world_def().world_seed
	return state


func _on_coop_player_state_restored(state: Dictionary) -> void:
	if in_prep_lab or is_generating_world or prep_lab_return_pending or state.is_empty():
		return
	if save_manager != null:
		save_manager.apply_player_bundle(player, slime_stats, inventory, state)
		if state.has("exploration_map") and state["exploration_map"] is Dictionary and exploration_map != null:
			var world_matches := true
			var wdef := world_controller.get_current_world_def() if world_controller != null else null
			if state.has("exploration_world_seed") and wdef != null:
				world_matches = int(state["exploration_world_seed"]) == wdef.world_seed
			if world_matches and state.has("exploration_world_id") and world_controller != null:
				world_matches = String(state["exploration_world_id"]) == world_controller.get_current_world_id()
			if world_matches:
				save_manager.restore_exploration_map(exploration_map, world_controller, state["exploration_map"])
	if slime_stats != null and slime_stats.is_dead:
		_close_all_modals()
		_update_spectator_mode()
	elif _is_spectating:
		_exit_spectator_mode()
	if main_hand_hud != null and main_hand_hud.has_method("refresh"):
		main_hand_hud.refresh()
	if inventory_ui != null and inventory_ui.has_method("refresh"):
		inventory_ui.refresh(true)
	if hud != null:
		hud.show_toast("已从房主恢复你的角色数据与物品")
