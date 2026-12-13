class_name BrewingMinigame
extends Control

const LiquidAmountDialog = preload("res://scripts/ui/liquid_amount_dialog.gd")
var _pour_dialog: LiquidAmountDialog

const Mix = preload("res://scripts/data/mixture.gd")
const Workshop = preload("res://scripts/ui/workshop_ui.gd")
const Icons = preload("res://scripts/ui/pixel_icons.gd")
const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")
const _InventoryGridWidget = preload("res://scripts/ui/inventory_grid_widget.gd")

const POUND_MIN_VEL_Y: float = 200.0
const POUND_COOLDOWN_SEC: float = 0.16
const POUND_VEL_SCALE: float = 0.042
const POUND_MIN_CHUNK: float = 24.0
const POUND_MAX_CHUNK: float = 44.0
const HORIZ_GRIND_PX_SCALE: float = 0.022
const HORIZ_GRIND_MAX_RATE: float = 26.0 # Progress/sec cap so rapid horizontal grinding never outpaces pounding

signal craft_completed(recipe_id: String, yield_count: int, output_id: String)
signal mortar_sfx(kind: String)
signal status_message(msg: String)
signal drop_requested(stack_index: int, count: int)
signal switch_to_crafting_requested(target_recipe_id: String)
signal closed()

var inventory: Inventory
var persistent_base: PersistentBase
var warp_controller: WarpController = null
var embedded_mode: bool = false

var _mode: String = "station"
var _mortar_tool: ItemInstance = null
const REFINEMENT_WEAR := 10.0
const STATION_SYNC_INTERVAL := 0.12
var _station: PhysicalItem
var _shared_station: Node
var _station_bowl_contents: Dictionary = {}
var _station_durability := 0.0
var _station_session := 0
var _station_start_applied_wear := 0.0
var _station_durability_before_session_wear := 0.0
var _station_session_wear := 0.0
var _station_pending_wear := 0.0
var _station_sync_elapsed := 0.0

# UI nodes
var _main_frame: PanelContainer
var _main_inset: MarginContainer
var _backdrop_bands: Control
var _close_btn: Button
var _tab_strip: VBoxContainer
var _tab_craft_btn: Button
var _tab_brew_btn: Button
var _inv_strip_panel: PanelContainer
var _inv_grid_widget: Control
var _left_recipe_panel: PanelContainer
var _recipe_drawer_btn: Button
var _recipe_drawer_panel: PanelContainer
var _recipe_drawer_list: VBoxContainer
var _recipe_drawer_open: bool = false
var _mode_icon: TextureRect
var _tool_opt: OptionButton
var _durability_meter: ProgressBar
var _durability_icon: TextureRect
var _recipe_list: VBoxContainer
var _alchemy_box: VBoxContainer
var _product_icon: TextureRect
var _recipe_title_lbl: Label
var _input_row: HBoxContainer
var _bowl_status_lbl: Label
var _embedded_bowl_bar: HBoxContainer
var _embedded_bowl_status_lbl: Label
var _embedded_bowl_hint_lbl: Label
var _embedded_empty_btn: Button
var _progress_bar: ProgressBar
var _stage_input: Control
var _start_btn: Button
var _stop_btn: Button
var _mix_preview_panel: PanelContainer
var _mix_preview_bottle_row: HBoxContainer
var _mix_preview_bottle_icon: TextureRect
var _mix_preview_name_lbl: Label
var _mix_preview_breakdown_lbl: Label
var _mix_preview_leftover_lbl: Label
var _mix_preview_props_title_lbl: Label
var _mix_preview_props_rows: VBoxContainer
var _mix_preview_effort_lbl: Label
var _browse_bar: HBoxContainer
var _browse_status_lbl: Label
var _goto_craft_bowl_btn: Button
var _store_box: HBoxContainer
var _container_opt: OptionButton
var _store_btn: Button
var _empty_bowl_btn: Button
var _overflow_icon: TextureRect
var _item_tooltip: HoverTooltip
var _hovered_item_id: String = ""
var _hovered_have: int = -1
var _hovered_need: int = -1
var _hovered_locked: bool = false
var _hovered_extra_note: String = ""
var _hovered_control: Control = null
var _unread_glow_overlays: Dictionary = {} # recipe_id -> Panel
var _unread_pulse_time: float = 0.0

# 3D-in-2D SubViewport Stage
var _stage_holder: Control
var _vp_container: SubViewportContainer
var _viewport: SubViewport
var _scene_root: Node3D
var _camera: Camera3D
var _bowl_mat: ShaderMaterial
var _bowl_front_mat: ShaderMaterial
var _liquid_mesh: MeshInstance3D
var _liquid_mat: ShaderMaterial
var _pestle_node: Node3D
var _ingredients_parent: Node3D
var _fx_parent: Node3D

# Active grinding state
var _selected_recipe: Dictionary = {}
var _active_recipe: Dictionary = {}
var _active_plan: Dictionary = {}
var _mystery_mode: bool = false
var _active_recipe_is_locked: bool = false
var _active_inputs: Array[ItemInstance] = []
var _network_refining := false
var _is_grinding: bool = false
var _progress: float = 0.0 # 0..100
var _progress_base: float = 0.0 # Progress offset when ingredients are added mid-grind
var _plan_pct_done: float = 0.0 # 0..100 of current _active_plan
var _produced_this_batch: float = 0.0
var _produced_mix_this_batch: Dictionary = {}
var _pestle_pos_3d: Vector3 = Vector3(0.0, 1.55, 0.0)
var _pestle_target_3d: Vector3 = Vector3(0.0, 1.55, 0.0)
var _pestle_grabbed: bool = false
var _prev_mouse_pos: Vector2 = Vector2.ZERO
var _pound_cooldown: float = 0.0
var _grind_sfx_cd: float = 0.0
var _grind_agitate_cd: float = 0.0
var _horiz_gain_budget: float = 3.5
var _impact_flash: float = 0.0
var _overflow_flash: float = 0.0
var _ingredient_bodies: Array[RigidBody3D] = []
var _fx_particles: Array[Dictionary] = [] # { "node": MeshInstance3D, "vel": Vector3, "life": float }
var _container_refs: Array[ItemInstance] = []
var _tool_refs: Array[ItemInstance] = []
var _inventory_dirty := false

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_PASS if embedded_mode else Control.MOUSE_FILTER_STOP
	visible = false
	_build_ui()
	_pour_dialog = LiquidAmountDialog.new()
	add_child(_pour_dialog)
	_apply_embedded_mode()

func _exit_tree() -> void:
	_clear_item_hover()

func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_clear_item_hover()

func set_embedded_mode(enabled: bool) -> void:
	embedded_mode = enabled
	if _main_frame != null:
		_apply_embedded_mode()

func is_actively_grinding() -> bool:
	return _is_grinding

func _apply_embedded_mode() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_PASS if embedded_mode else Control.MOUSE_FILTER_STOP
	if _tab_strip != null:
		_tab_strip.visible = not embedded_mode
	if _close_btn != null:
		_close_btn.visible = not embedded_mode
	if _backdrop_bands != null:
		_backdrop_bands.visible = not embedded_mode
	if _inv_strip_panel != null:
		_inv_strip_panel.visible = not embedded_mode
	if _left_recipe_panel != null:
		_left_recipe_panel.visible = not embedded_mode
	if _recipe_drawer_btn != null:
		_recipe_drawer_btn.visible = embedded_mode
	if _recipe_drawer_panel != null:
		_recipe_drawer_panel.visible = embedded_mode and _recipe_drawer_open
	if _main_frame != null:
		if embedded_mode:
			var flat := StyleBoxEmpty.new()
			_main_frame.add_theme_stylebox_override("panel", flat)
		else:
			_UIPanelStyle.frame(_main_frame)
	if _main_inset != null:
		var mx := 6 if embedded_mode else 14
		var my := 4 if embedded_mode else 8
		var mb := 4 if embedded_mode else 10
		_main_inset.add_theme_constant_override("margin_left", mx)
		_main_inset.add_theme_constant_override("margin_right", mx)
		_main_inset.add_theme_constant_override("margin_top", my)
		_main_inset.add_theme_constant_override("margin_bottom", mb)
	_fit_main_frame()
	_sync_tab_strip()
	if inventory != null:
		_rebuild_recipe_list()
		_refresh_ui()

func _fit_main_frame() -> void:
	if _main_frame == null:
		return
	if embedded_mode:
		_main_frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_main_frame.scale = Vector2.ONE
		_main_frame.position = Vector2.ZERO
		if size.x >= 1.0 and size.y >= 1.0:
			_main_frame.size = size
		return
	_main_frame.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	if size.x < 1.0 or size.y < 1.0:
		return
	var factor := clampf(minf(size.x / 1280.0, size.y / 720.0), 0.65, 3.0)
	_main_frame.scale = Vector2.ONE * factor
	var available := Vector2(minf(1300.0, size.x * 0.93 / factor), minf(710.0, size.y * 0.89 / factor))
	_main_frame.size = available.floor()
	_main_frame.position = ((size - _main_frame.size * factor) * 0.5).round()

func setup(p_inv: Inventory, p_base: PersistentBase, p_warp: WarpController = null) -> void:
	if inventory != null and inventory != p_inv:
		if inventory.inventory_changed.is_connected(_on_inventory_changed):
			inventory.inventory_changed.disconnect(_on_inventory_changed)
		if inventory.inventory_reset.is_connected(_on_inventory_reset):
			inventory.inventory_reset.disconnect(_on_inventory_reset)
	inventory = p_inv
	persistent_base = p_base
	warp_controller = p_warp
	if inventory != null and not inventory.inventory_changed.is_connected(_on_inventory_changed):
		inventory.inventory_changed.connect(_on_inventory_changed)
	if inventory != null and not inventory.inventory_reset.is_connected(_on_inventory_reset):
		inventory.inventory_reset.connect(_on_inventory_reset)
	if _inv_grid_widget != null and inventory != null:
		_inv_grid_widget.setup(inventory, warp_controller)

func _on_inventory_reset() -> void:
	_active_inputs.clear()
	_is_grinding = false
	_mortar_tool = null
	close_panel()

func advance_states(dt: float) -> void:
	for inst in _active_inputs:
		if not inst.states.is_empty():
			inst.advance_states(dt)

func _on_inventory_changed() -> void:
	if _inv_grid_widget != null:
		_inv_grid_widget.refresh()
	if visible and not _inventory_dirty:
		_inventory_dirty = true
		_refresh_changed_inventory.call_deferred()

func _refresh_changed_inventory() -> void:
	if _inventory_dirty and visible:
		_rebuild_recipe_list()
		_refresh_ui()

func open_station_panel(station: PhysicalItem) -> void:
	if not is_instance_valid(station) or station.is_claimed or not station.get_def().is_brewing_station:
		return
	close_panel()
	var session := _station_session
	var shared := get_tree().get_first_node_in_group("shared_items")
	if shared != null and shared.is_online():
		shared.open_brewing_station(station, func(contents: Dictionary, durability: float, applied_wear: float):
			if session != _station_session or not is_instance_valid(station):
				if is_instance_valid(station) and durability > 0.0:
					shared.close_brewing_station(station)
				return
			if durability <= 0.0:
				status_message.emit("炼药台正在使用或已离开可用范围。")
				return
			_shared_station = shared
			_activate_station(station, contents, durability, applied_wear))
	else:
		_activate_station(station, station.contents, station.durability, station.brewing_wear_applied)

func _activate_station(station: PhysicalItem, contents: Dictionary, durability: float, applied_wear: float) -> void:
	_mode = "station"
	_station = station
	_station_bowl_contents = contents.duplicate(true)
	_station_durability = durability
	_station_start_applied_wear = applied_wear
	_station_durability_before_session_wear = durability
	_station_session_wear = 0.0
	_station_pending_wear = 0.0
	_station_sync_elapsed = 0.0
	_mortar_tool = null
	_open_common()

func _station_available() -> bool:
	return is_instance_valid(_station) and not _station.is_queued_for_deletion() \
			and not _station.is_claimed and _station_durability > 0.001

func _is_station_replica() -> bool:
	return is_instance_valid(_shared_station) and not multiplayer.is_server()

func _sync_station_durability() -> void:
	if not is_instance_valid(_station):
		return
	if not _is_station_replica():
		_station_durability = _station.durability
		return
	var acknowledged_wear := _station.brewing_wear_applied - _station_start_applied_wear
	if acknowledged_wear >= 0.0:
		# Snapshot durability includes acknowledged grinding and any environmental wear.
		_station_durability_before_session_wear = minf(_station_durability_before_session_wear,
				_station.durability + acknowledged_wear)
	_station_durability = maxf(0.0, _station_durability_before_session_wear - _station_session_wear)

func _flush_grinding_update() -> void:
	if _station_pending_wear > 0.0 and is_instance_valid(_station) and _is_station_replica():
		_shared_station.update_brewing_station(_station, _station_bowl_contents, _station_pending_wear)
	_station_pending_wear = 0.0
	_station_sync_elapsed = 0.0

func _update_station(wear: float = 0.0, batch: bool = false) -> void:
	if not _station_available():
		return
	if _is_station_replica():
		_station_session_wear += wear
		if batch:
			_station_pending_wear += wear
		else:
			# Transfer publishes the final bowl state and all grinding since the previous send.
			_shared_station.update_brewing_station(_station, _station_bowl_contents, wear + _station_pending_wear)
			_station_pending_wear = 0.0
			_station_sync_elapsed = 0.0
	elif is_instance_valid(_shared_station):
		_shared_station.update_brewing_station(_station, _station_bowl_contents, wear)
	else:
		_station.apply_brewing_update(_station_bowl_contents, wear)
	_sync_station_durability()
	if _station_durability <= 0.001:
		close_panel()
		closed.emit()
		status_message.emit("炼药台耐久耗尽，碎裂并洒落了研钵内容物。")

func open_portable_panel(tool_inst: ItemInstance) -> void:
	if tool_inst == null:
		return
	close_panel()
	_mode = "portable"
	_mortar_tool = tool_inst
	_open_common()
	_refresh_mortar_tools()

func is_using_portable_mortar(tool: ItemInstance) -> bool:
	return is_visible_in_tree() and _mode == "portable" and _mortar_tool == tool

func open_browse_panel(target_recipe_id: String = "") -> void:
	close_panel()
	_mode = "browse"
	_mortar_tool = null
	_station = null
	_open_common()
	if not target_recipe_id.is_empty():
		select_recipe_by_id(target_recipe_id)

func _is_alchemy_recipe(recipe: Dictionary) -> bool:
	return String(recipe.get("kind", "")) == "alchemy"

func select_recipe_by_id(recipe_id: String) -> bool:
	if recipe_id.is_empty() or _is_grinding or not _active_inputs.is_empty():
		return false
	for r in RecipeUnlockManager.get_unlocked_mortar_recipes():
		if String(r.get("id", "")) == recipe_id:
			_selected_recipe = r
			_mystery_mode = false
			_mark_recipe_viewed(recipe_id)
			_rebuild_recipe_list()
			_refresh_ui()
			return true
	for ar in ItemDatabase.get_alchemy_recipes():
		if String(ar.get("id", "")) == recipe_id and RecipeUnlockManager.is_unlocked(recipe_id):
			_selected_recipe = ar
			_mystery_mode = false
			_mark_recipe_viewed(recipe_id)
			_rebuild_recipe_list()
			_refresh_ui()
			return true
	return false

func _mark_recipe_viewed(recipe_id: String) -> void:
	if recipe_id.is_empty():
		return
	RecipeUnlockManager.mark_viewed(recipe_id)
	if _unread_glow_overlays.has(recipe_id):
		var overlay: Control = _unread_glow_overlays[recipe_id]
		_unread_glow_overlays.erase(recipe_id)
		if is_instance_valid(overlay):
			overlay.queue_free()

func _open_common() -> void:
	if _is_grinding or not _active_inputs.is_empty():
		_stop_and_return_active_inputs(true)
	_is_grinding = false
	_pestle_grabbed = false
	_mystery_mode = false
	_active_recipe = {}
	_active_plan = {}
	_active_recipe_is_locked = false
	_progress = 0.0
	_progress_base = 0.0
	_plan_pct_done = 0.0
	_produced_this_batch = 0.0
	_produced_mix_this_batch.clear()
	_impact_flash = 0.0
	_overflow_flash = 0.0
	_clear_3d_ingredients()
	var recipes := RecipeUnlockManager.get_unlocked_mortar_recipes()
	if recipes.is_empty():
		for ar in ItemDatabase.get_alchemy_recipes():
			if RecipeUnlockManager.is_unlocked(String(ar.get("id", ""))):
				recipes.append(ar)
	if (_selected_recipe.is_empty() or not RecipeUnlockManager.is_unlocked(String(_selected_recipe.get("id", "")))) and not recipes.is_empty():
		_selected_recipe = recipes[0]
	elif recipes.is_empty():
		_selected_recipe = {}
	_rebuild_recipe_list()
	_refresh_ui()
	_sync_tab_strip()
	if _inv_grid_widget != null:
		_inv_grid_widget.refresh()
	_reset_pestle_pos()
	visible = true

func _reset_pestle_pos() -> void:
	_pestle_pos_3d = Vector3(0.0, 1.55, 0.0)
	_pestle_target_3d = _pestle_pos_3d
	if _pestle_node != null:
		_pestle_node.position = _pestle_pos_3d
		_pestle_node.rotation = Vector3(0.0, 0.0, -0.18)

func close_panel() -> void:
	_clear_item_hover()
	_flush_grinding_update()
	if _is_grinding or not _active_inputs.is_empty():
		_stop_and_return_active_inputs(false)
	_is_grinding = false
	_pestle_grabbed = false
	_mystery_mode = false
	_active_recipe = {}
	_active_plan = {}
	_active_recipe_is_locked = false
	_progress_base = 0.0
	_plan_pct_done = 0.0
	_produced_mix_this_batch.clear()
	_clear_3d_ingredients()
	visible = false
	_station_session += 1
	if is_instance_valid(_shared_station) and is_instance_valid(_station):
		_shared_station.close_brewing_station(_station)
	_station = null
	_shared_station = null
	_station_bowl_contents = {}
	_station_durability = 0.0

func force_interrupt() -> void:
	close_panel()

func _is_dual_container_tool() -> bool:
	if _mode != "portable" or _mortar_tool == null:
		return false
	var def := _mortar_tool.get_def()
	return def != null and def.is_container

func _get_active_efficiency() -> float:
	if _mode == "portable" and _mortar_tool != null:
		var def := _mortar_tool.get_def()
		if def != null:
			# Softened curve so wood_bowl feels snappy (~4-6 pounds) while preserving tier progression.
			return lerpf(0.42, 1.0, clampf(def.mortar_efficiency, 0.0, 1.0))
	return 1.0

func _get_active_bowl_contents() -> Dictionary:
	if _mode == "portable":
		return _mortar_tool.contents if _mortar_tool != null else {}
	return _station_bowl_contents

func _get_active_bowl_capacity() -> float:
	if _mode == "portable":
		return _mortar_tool.get_channel_capacity() if _mortar_tool != null else 0.0
	return _station.to_item_instance().get_channel_capacity() if is_instance_valid(_station) else 0.0

func _get_bowl_total_units() -> float:
	return Mix.total(_get_active_bowl_contents())

func _process(delta: float) -> void:
	if not is_visible_in_tree():
		if _hovered_locked or not _hovered_item_id.is_empty() or (_item_tooltip != null and _item_tooltip.visible):
			_clear_item_hover()
		return
	if _mode == "station":
		var previous_durability := _station_durability
		_sync_station_durability()
		if not _station_available():
			close_panel()
			closed.emit()
			return
		if previous_durability != _station_durability:
			_refresh_ui()
		if _station_pending_wear > 0.0:
			_station_sync_elapsed += delta
			if _station_sync_elapsed >= STATION_SYNC_INTERVAL:
				_flush_grinding_update()
	if _pound_cooldown > 0.0:
		_pound_cooldown = maxf(0.0, _pound_cooldown - delta)
	if _grind_sfx_cd > 0.0:
		_grind_sfx_cd = maxf(0.0, _grind_sfx_cd - delta)
	if _grind_agitate_cd > 0.0:
		_grind_agitate_cd = maxf(0.0, _grind_agitate_cd - delta)
	_horiz_gain_budget = minf(3.5, _horiz_gain_budget + HORIZ_GRIND_MAX_RATE * delta)
	if _impact_flash > 0.0:
		_impact_flash = maxf(0.0, _impact_flash - delta * 3.0)
	if _overflow_flash > 0.0:
		_overflow_flash = maxf(0.0, _overflow_flash - delta * 1.4)
		if _overflow_icon != null:
			_overflow_icon.visible = _overflow_flash > 0.05
			_overflow_icon.modulate.a = clampf(_overflow_flash, 0.0, 1.0)
	elif _overflow_icon != null and _overflow_icon.visible:
		_overflow_icon.visible = false

	# Smoothly drive 3D pestle toward target
	if _pestle_node != null:
		var prev_x := _pestle_pos_3d.x
		_pestle_pos_3d = _pestle_pos_3d.lerp(_pestle_target_3d, minf(1.0, delta * 26.0))
		_pestle_node.position = _pestle_pos_3d
		var tilt_z := clampf((_pestle_pos_3d.x - prev_x) * -6.0 - 0.14, -0.55, 0.45)
		_pestle_node.rotation = Vector3(0.0, 0.0, lerpf(_pestle_node.rotation.z, tilt_z, minf(1.0, delta * 16.0)))

	# Keep 3D ingredients firmly inside bowl & scale down as grinding progresses
	var rem_scale := clampf(1.0 - (_progress / 100.0) * 0.72, 0.25, 1.0)
	for rb in _ingredient_bodies:
		if not is_instance_valid(rb):
			continue
		# Clamp linear velocity so ingredients never launch out of the mortar
		var lv := rb.linear_velocity
		lv.x = clampf(lv.x, -1.75, 1.75)
		lv.y = clampf(lv.y, -5.5, 2.0)
		lv.z = 0.0
		if rb.position.y > 1.02 and lv.y > 0.0:
			lv.y *= 0.25
		if absf(rb.position.x) > 0.84:
			rb.position.x = clampf(rb.position.x, -0.84, 0.84)
			lv.x *= -0.2
		rb.linear_velocity = lv
		if rb.position.y < -0.5 or rb.position.y > 2.65 or Vector2(rb.position.x, rb.position.z).length() > 1.15:
			rb.position = Vector3(randf_range(-0.35, 0.35), 0.58, 0.0)
			rb.linear_velocity = Vector3.ZERO
		var vis := rb.get_node_or_null("Visual") as Node3D
		if vis != null:
			vis.scale = vis.scale.lerp(Vector3.ONE * 1.35 * rem_scale, minf(1.0, delta * 8.0))

	# Update 3D splash / overflow particles with gravity
	for i in range(_fx_particles.size() - 1, -1, -1):
		var p := _fx_particles[i]
		var n: Node3D = p["node"]
		var vel: Vector3 = p["vel"]
		vel.y -= 9.5 * delta
		p["vel"] = vel
		p["life"] = float(p["life"]) - delta
		if is_instance_valid(n):
			n.position += vel * delta
		if float(p["life"]) <= 0.0:
			if is_instance_valid(n):
				n.queue_free()
			_fx_particles.remove_at(i)

	if not _unread_glow_overlays.is_empty():
		_unread_pulse_time += delta
		var pulse := 0.5 + 0.5 * sin(_unread_pulse_time * 4.0)
		var alpha := lerpf(0.62, 1.0, pulse)
		for rid in _unread_glow_overlays.keys():
			var overlay: Control = _unread_glow_overlays[rid]
			if is_instance_valid(overlay):
				overlay.modulate.a = alpha

	if _hovered_locked or not _hovered_item_id.is_empty():
		if _pestle_grabbed or not is_instance_valid(_hovered_control) or not _hovered_control.is_visible_in_tree() or not Rect2(Vector2.ZERO, _hovered_control.size).has_point(_hovered_control.get_local_mouse_position()):
			_clear_item_hover()
		else:
			_update_item_tooltip()
	elif _item_tooltip != null and _item_tooltip.visible:
		_item_tooltip.hide_tooltip(true)

func _build_ui() -> void:
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	_main_frame = PanelContainer.new()
	_UIPanelStyle.frame(_main_frame)
	add_child(_main_frame)
	_backdrop_bands = _UIPanelStyle.add_backdrop_bands(self, _main_frame)
	resized.connect(_fit_main_frame)
	_fit_main_frame()
	_build_side_tabs()
	resized.connect(_sync_tab_strip)
	_main_frame.item_rect_changed.connect(_sync_tab_strip)
	var root_v := VBoxContainer.new()
	root_v.add_theme_constant_override("separation", 10)
	_main_inset = MarginContainer.new()
	_main_inset.add_theme_constant_override("margin_left", 14)
	_main_inset.add_theme_constant_override("margin_right", 14)
	_main_inset.add_theme_constant_override("margin_top", 8)
	_main_inset.add_theme_constant_override("margin_bottom", 10)
	_main_frame.add_child(_main_inset)
	_main_inset.add_child(root_v)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	root_v.add_child(header)
	_mode_icon = Workshop.icon(header, Icons.get_symbol("mortar"), 40, "炼药台")
	_tool_opt = OptionButton.new()
	_tool_opt.fit_to_longest_item = false
	_tool_opt.clip_text = true
	_tool_opt.custom_minimum_size = Vector2(190, 36)
	_tool_opt.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_tool_opt.visible = false
	_tool_opt.item_selected.connect(_on_mortar_tool_selected)
	header.add_child(_tool_opt)
	_durability_icon = Workshop.icon(header, Icons.get_symbol("shield"), 24, "耐久")
	_durability_meter = ProgressBar.new()
	_durability_meter.show_percentage = false
	_durability_meter.custom_minimum_size = Vector2(76, 8)
	_durability_meter.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_UIPanelStyle.style_thin_progress_bar(_durability_meter, _UIPanelStyle.SLIME_DEEP, _UIPanelStyle.PAPER_SHADOW, 8)
	header.add_child(_durability_meter)
	header.add_spacer(false)
	_recipe_drawer_btn = Button.new()
	_recipe_drawer_btn.name = "RecipeDrawerToggleButton"
	_recipe_drawer_btn.text = "配方参考"
	_recipe_drawer_btn.toggle_mode = true
	_recipe_drawer_btn.button_pressed = false
	_recipe_drawer_btn.custom_minimum_size = Vector2(96, 34)
	_recipe_drawer_btn.add_theme_font_size_override("font_size", 14)
	_UIPanelStyle.symbol_button(_recipe_drawer_btn)
	_recipe_drawer_btn.visible = false
	_recipe_drawer_btn.toggled.connect(func(pressed: bool):
		_recipe_drawer_open = pressed
		if _recipe_drawer_panel != null:
			_recipe_drawer_panel.visible = embedded_mode and _recipe_drawer_open
		if _recipe_drawer_open:
			_rebuild_recipe_drawer()
	)
	header.add_child(_recipe_drawer_btn)
	_close_btn = Button.new()
	Workshop.action_button(_close_btn, "close", "关闭（Esc）")
	_close_btn.pressed.connect(func():
		close_panel()
		closed.emit()
	)
	header.add_child(_close_btn)
	_UIPanelStyle.pin_close(_close_btn, _main_frame)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 12)
	root_v.add_child(body)
	_inv_strip_panel = PanelContainer.new()
	_inv_strip_panel.custom_minimum_size = Vector2(108, 0)
	_UIPanelStyle.inset(_inv_strip_panel)
	body.add_child(_inv_strip_panel)
	var inv_strip_v := VBoxContainer.new()
	inv_strip_v.add_theme_constant_override("separation", 6)
	_inv_strip_panel.add_child(inv_strip_v)
	Workshop.icon(inv_strip_v, Icons.get_symbol("bag"), 28, "背包。将一份原料拖到研钵中。")
	_inv_grid_widget = _InventoryGridWidget.new()
	_inv_grid_widget.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_inv_grid_widget.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_inv_grid_widget.configure(1, 68, _main_frame, false)
	_inv_grid_widget.item_dragged_outside.connect(func(stack_index: int, count: int):
		drop_requested.emit(stack_index, count)
	)
	_inv_grid_widget.item_dropped_at.connect(_on_grid_item_dropped_at)
	_inv_grid_widget.item_drag_started.connect(func(_info): _clear_item_hover())
	_inv_grid_widget.item_drag_ended.connect(_clear_item_hover)
	inv_strip_v.add_child(_inv_grid_widget)
	if inventory != null:
		_inv_grid_widget.setup(inventory, warp_controller)

	_left_recipe_panel = PanelContainer.new()
	_left_recipe_panel.custom_minimum_size = Vector2(84, 0)
	_UIPanelStyle.inset(_left_recipe_panel)
	body.add_child(_left_recipe_panel)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_left_recipe_panel.add_child(scroll)
	var left_v := VBoxContainer.new()
	left_v.add_theme_constant_override("separation", 10)
	left_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(left_v)
	Workshop.icon(left_v, Icons.get_symbol("mortar"), 28, "捣药配方。点选已知配方，或从背包拖入原料探索新配方。")
	_recipe_list = VBoxContainer.new()
	_recipe_list.add_theme_constant_override("separation", 6)
	left_v.add_child(_recipe_list)
	_alchemy_box = VBoxContainer.new()
	_alchemy_box.add_theme_constant_override("separation", 6)
	left_v.add_child(_alchemy_box)

	var right_v := VBoxContainer.new()
	right_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_v.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_v.add_theme_constant_override("separation", 8)
	body.add_child(right_v)
	var selected_row := HBoxContainer.new()
	selected_row.add_theme_constant_override("separation", 8)
	right_v.add_child(selected_row)
	_product_icon = Workshop.icon(selected_row, Icons.get_symbol("mystery"), 40, "")
	_product_icon.mouse_filter = Control.MOUSE_FILTER_STOP
	_product_icon.mouse_entered.connect(func(): _hover_selected_product(_product_icon))
	_product_icon.mouse_exited.connect(func(): _on_item_hover_exited(_product_icon))
	_recipe_title_lbl = Workshop.label(selected_row, "", 22, _UIPanelStyle.CREAM)
	_recipe_title_lbl.clip_text = true
	_recipe_title_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_recipe_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_recipe_title_lbl.mouse_filter = Control.MOUSE_FILTER_STOP
	_recipe_title_lbl.mouse_entered.connect(func(): _hover_selected_product(_recipe_title_lbl))
	_recipe_title_lbl.mouse_exited.connect(func(): _on_item_hover_exited(_recipe_title_lbl))
	_input_row = HBoxContainer.new()
	_input_row.add_theme_constant_override("separation", 10)
	selected_row.add_child(_input_row)

	var stage_panel := PanelContainer.new()
	_UIPanelStyle.inset(stage_panel)
	stage_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_v.add_child(stage_panel)
	_stage_holder = Control.new()
	_stage_holder.custom_minimum_size.y = 122
	_stage_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stage_holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage_panel.add_child(_stage_holder)
	Workshop.ring_stage(_stage_holder)
	_vp_container = SubViewportContainer.new()
	_vp_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_vp_container.stretch = true
	_vp_container.stretch_shrink = 7
	_vp_container.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var pix_shader := load("res://shaders/pixelate_3d_ui.gdshader") as Shader
	if pix_shader != null:
		var smat := ShaderMaterial.new()
		smat.shader = pix_shader
		smat.set_shader_parameter("color_steps", 12.0)
		smat.set_shader_parameter("enable_outline", true)
		_vp_container.material = smat
	_vp_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage_holder.add_child(_vp_container)

	_viewport = SubViewport.new()
	_viewport.own_world_3d = true
	_viewport.transparent_bg = true
	_viewport.handle_input_locally = false
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_viewport.msaa_3d = Viewport.MSAA_DISABLED
	_vp_container.add_child(_viewport)

	_build_3d_mortar_stage()

	# Keep pointer coordinates in stage pixels and let the main viewport own its tooltip.
	_stage_input = Control.new()
	_stage_input.mouse_filter = Control.MOUSE_FILTER_STOP
	_stage_input.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stage_input.gui_input.connect(_on_viewport_input)
	_stage_holder.add_child(_stage_input)
	_overflow_icon = Workshop.icon(_stage_holder, Icons.get_symbol("pour"), 32)
	_overflow_icon.position = Vector2(12, 12)
	_overflow_icon.visible = false

	_mix_preview_panel = PanelContainer.new()
	_mix_preview_panel.name = "MixPreviewPanel"
	_UIPanelStyle.inset(_mix_preview_panel)
	_mix_preview_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mix_preview_panel.visible = false
	right_v.add_child(_mix_preview_panel)
	var mix_prev_v := VBoxContainer.new()
	mix_prev_v.add_theme_constant_override("separation", 4)
	mix_prev_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mix_preview_panel.add_child(mix_prev_v)
	_mix_preview_bottle_row = HBoxContainer.new()
	_mix_preview_bottle_row.name = "MixPreviewBottleRow"
	_mix_preview_bottle_row.add_theme_constant_override("separation", 8)
	_mix_preview_bottle_row.alignment = BoxContainer.ALIGNMENT_BEGIN
	_mix_preview_bottle_row.visible = false
	mix_prev_v.add_child(_mix_preview_bottle_row)
	_mix_preview_bottle_icon = Workshop.icon(_mix_preview_bottle_row, Icons.get_icon("glass_vial"), 32, "")
	_mix_preview_bottle_icon.name = "MixPreviewBottleIcon"
	_mix_preview_name_lbl = Workshop.label(_mix_preview_bottle_row, "", 14, _UIPanelStyle.INK)
	_mix_preview_name_lbl.name = "MixPreviewNameLabel"
	_mix_preview_name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mix_preview_name_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_mix_preview_breakdown_lbl = Workshop.label(mix_prev_v, "", 13, _UIPanelStyle.CREAM)
	_mix_preview_breakdown_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mix_preview_breakdown_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_mix_preview_leftover_lbl = Workshop.label(mix_prev_v, "", 12, _UIPanelStyle.GOLD)
	_mix_preview_leftover_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mix_preview_leftover_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_mix_preview_leftover_lbl.visible = false
	_mix_preview_props_title_lbl = Workshop.label(mix_prev_v, "预期浓度", 12, _UIPanelStyle.MUTED)
	_mix_preview_props_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mix_preview_props_title_lbl.visible = false
	_mix_preview_props_rows = VBoxContainer.new()
	_mix_preview_props_rows.name = "MixPreviewPropsRows"
	_mix_preview_props_rows.add_theme_constant_override("separation", 3)
	_mix_preview_props_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mix_prev_v.add_child(_mix_preview_props_rows)
	_mix_preview_effort_lbl = Workshop.label(mix_prev_v, "", 12, _UIPanelStyle.MUTED)
	_mix_preview_effort_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mix_preview_effort_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_mix_preview_effort_lbl.visible = false

	var prog_row := HBoxContainer.new()
	prog_row.add_theme_constant_override("separation", 8)
	right_v.add_child(prog_row)
	_progress_bar = ProgressBar.new()
	_progress_bar.show_percentage = false
	_progress_bar.custom_minimum_size = Vector2(40, 10)
	_progress_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_progress_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_UIPanelStyle.style_thin_progress_bar(_progress_bar, _UIPanelStyle.MINT, _UIPanelStyle.PAPER_SHADOW, 10)
	prog_row.add_child(_progress_bar)
	_start_btn = Button.new()
	Workshop.action_button(_start_btn, "mortar", "开始捣药")
	_UIPanelStyle.symbol_button(_start_btn)
	_start_btn.pressed.connect(_on_start_grinding)
	prog_row.add_child(_start_btn)
	_stop_btn = Button.new()
	Workshop.action_button(_stop_btn, "unequip", "停止研磨并取回剩余原料")
	_stop_btn.pressed.connect(func(): _stop_and_return_active_inputs(false))
	prog_row.add_child(_stop_btn)

	_store_box = HBoxContainer.new()
	_store_box.add_theme_constant_override("separation", 8)
	right_v.add_child(_store_box)
	Workshop.icon(_store_box, Icons.get_symbol("capacity"), 24, "碗内用量 / 容量")
	_bowl_status_lbl = Workshop.label(_store_box, "", 17, _UIPanelStyle.CREAM)
	_store_box.add_spacer(false)
	_container_opt = OptionButton.new()
	_container_opt.fit_to_longest_item = false
	_container_opt.custom_minimum_size = Vector2(68, 40)
	_container_opt.item_selected.connect(_update_recipient)
	_store_box.add_child(_container_opt)
	_store_btn = Button.new()
	Workshop.action_button(_store_btn, "pour", "分装到所选容器")
	_store_btn.pressed.connect(_on_store_into_container)
	_store_box.add_child(_store_btn)
	_empty_bowl_btn = Button.new()
	Workshop.action_button(_empty_bowl_btn, "empty", "倒空碗内产物")
	_empty_bowl_btn.pressed.connect(_on_empty_bowl)
	_store_box.add_child(_empty_bowl_btn)

	_embedded_bowl_bar = HBoxContainer.new()
	_embedded_bowl_bar.name = "EmbeddedBowlBar"
	_embedded_bowl_bar.add_theme_constant_override("separation", 8)
	_embedded_bowl_bar.visible = false
	right_v.add_child(_embedded_bowl_bar)
	Workshop.icon(_embedded_bowl_bar, Icons.get_symbol("capacity"), 24, "碗内用量 / 容量")
	_embedded_bowl_status_lbl = Workshop.label(_embedded_bowl_bar, "", 16, _UIPanelStyle.CREAM)
	_embedded_bowl_hint_lbl = Workshop.label(_embedded_bowl_bar, "拖放碗到左侧容器可分装", 13, _UIPanelStyle.MUTED)
	_embedded_bowl_hint_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_embedded_bowl_hint_lbl.clip_text = true
	_embedded_bowl_hint_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_embedded_empty_btn = Button.new()
	Workshop.action_button(_embedded_empty_btn, "empty", "倒空碗内产物")
	_embedded_empty_btn.pressed.connect(_on_empty_bowl)
	_embedded_bowl_bar.add_child(_embedded_empty_btn)

	_browse_bar = HBoxContainer.new()
	_browse_bar.name = "BrowseModeBar"
	_browse_bar.add_theme_constant_override("separation", 10)
	_browse_bar.visible = false
	right_v.add_child(_browse_bar)
	_browse_status_lbl = Workshop.label(_browse_bar, "需木碗或晶石研钵", 15, _UIPanelStyle.GOLD)
	_browse_status_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_browse_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_goto_craft_bowl_btn = Button.new()
	_goto_craft_bowl_btn.name = "GotoCraftBowlButton"
	_goto_craft_bowl_btn.text = "前往制作木碗"
	_goto_craft_bowl_btn.custom_minimum_size = Vector2(132, 36)
	_goto_craft_bowl_btn.add_theme_font_size_override("font_size", 15)
	_UIPanelStyle.symbol_button(_goto_craft_bowl_btn)
	_goto_craft_bowl_btn.pressed.connect(func(): switch_to_crafting_requested.emit("craft_wood_bowl"))
	_browse_bar.add_child(_goto_craft_bowl_btn)

	_recipe_drawer_panel = PanelContainer.new()
	_recipe_drawer_panel.name = "RecipeReferenceDrawer"
	_recipe_drawer_panel.custom_minimum_size = Vector2(236, 0)
	_recipe_drawer_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_UIPanelStyle.inset(_recipe_drawer_panel)
	_recipe_drawer_panel.visible = false
	body.add_child(_recipe_drawer_panel)
	var drawer_v := VBoxContainer.new()
	drawer_v.add_theme_constant_override("separation", 6)
	drawer_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	drawer_v.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_recipe_drawer_panel.add_child(drawer_v)
	var drawer_hdr := Workshop.label(drawer_v, "配方参考（点击 +1 投料）", 14, _UIPanelStyle.GOLD)
	drawer_hdr.clip_text = true
	var drawer_scroll := ScrollContainer.new()
	drawer_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	drawer_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	drawer_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	drawer_v.add_child(drawer_scroll)
	_recipe_drawer_list = VBoxContainer.new()
	_recipe_drawer_list.add_theme_constant_override("separation", 6)
	_recipe_drawer_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	drawer_scroll.add_child(_recipe_drawer_list)

	_item_tooltip = HoverTooltip.new()
	_item_tooltip.top_level = true
	_item_tooltip.visible = false
	add_child(_item_tooltip)
	_item_tooltip.z_index = 220

func _build_3d_mortar_stage() -> void:
	_scene_root = Node3D.new()
	_viewport.add_child(_scene_root)

	var wenv := WorldEnvironment.new()
	var env := Environment.new()
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.68, 0.74, 0.82)
	env.ambient_light_energy = 0.95
	wenv.environment = env
	_scene_root.add_child(wenv)

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-35.0, 22.0, 0.0)
	light.light_energy = 1.15
	light.shadow_enabled = true
	_scene_root.add_child(light)

	# Pure Orthographic 2D-plane camera (Kingdom: Two Crowns 3D-projected-to-2D look!)
	_camera = Camera3D.new()
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.size = 3.1
	_camera.position = Vector3(0.0, 0.98, 6.0)
	_camera.rotation = Vector3.ZERO
	_scene_root.add_child(_camera)

	# Flat 2D-plane table strip at bottom (binary 2-tone cel shaded)
	var table_mat := ItemMeshBuilder.make_toon_material(Color(0.24, 0.18, 0.14), Color.BLACK, 0.0, 0.08, 0.08)
	_add_static_box(_scene_root, Vector3(0.0, -0.22, -0.35), Vector3(7.5, 0.44, 0.8), table_mat)

	# 2D-cutaway U-shaped 3D Mortar Bowl (objects sit on z=0 plane inside!)
	_bowl_mat = ItemMeshBuilder.make_toon_material(Color(0.38, 0.44, 0.52), Color.BLACK, 0.0, 0.22, 0.18)
	_bowl_front_mat = ItemMeshBuilder.make_toon_material(Color(0.22, 0.26, 0.34), Color.BLACK, 0.0, 0.10, 0.10)

	# Bowl back interior plate (behind z = -0.32 so 3D objects pop cleanly in front)
	var back_mi := MeshInstance3D.new()
	var back_m := BoxMesh.new(); back_m.size = Vector3(2.20, 1.02, 0.10)
	back_mi.mesh = back_m
	back_mi.position = Vector3(0.0, 0.56, -0.36)
	back_mi.material_override = _bowl_front_mat
	_scene_root.add_child(back_mi)

	# Bowl bottom floor & angled left/right containment walls on z=0 physics plane
	_add_static_box(_scene_root, Vector3(0.0, 0.08, 0.0), Vector3(2.10, 0.18, 0.80), _bowl_mat)
	var left_wall := StaticBody3D.new()
	left_wall.position = Vector3(-1.12, 0.58, 0.0)
	left_wall.rotation = Vector3(0.0, 0.0, 0.18)
	var lcol := CollisionShape3D.new(); var lbs := BoxShape3D.new(); lbs.size = Vector3(0.20, 1.08, 0.80); lcol.shape = lbs
	left_wall.add_child(lcol)
	var lmi := MeshInstance3D.new(); var lbm := BoxMesh.new(); lbm.size = Vector3(0.20, 1.08, 0.65); lmi.mesh = lbm; lmi.material_override = _bowl_mat
	left_wall.add_child(lmi)
	_scene_root.add_child(left_wall)

	var right_wall := StaticBody3D.new()
	right_wall.position = Vector3(1.12, 0.58, 0.0)
	right_wall.rotation = Vector3(0.0, 0.0, -0.18)
	var rcol := CollisionShape3D.new(); var rbs := BoxShape3D.new(); rbs.size = Vector3(0.20, 1.08, 0.80); rcol.shape = rbs
	right_wall.add_child(rcol)
	var rmi := MeshInstance3D.new(); var rbm := BoxMesh.new(); rbm.size = Vector3(0.20, 1.08, 0.65); rmi.mesh = rbm; rmi.material_override = _bowl_mat
	right_wall.add_child(rmi)
	_scene_root.add_child(right_wall)

	# Rising 2D-plane liquid fill inside the bowl (behind ingredients at z = -0.18)
	_liquid_mesh = MeshInstance3D.new()
	_liquid_mesh.mesh = _build_trapezoid_liquid_mesh(0.92, 0.96, 0.20, 0.24)
	_liquid_mat = ItemMeshBuilder.make_toon_alpha_material(Color(0.2, 0.9, 0.7, 0.86), Color(0.1, 0.4, 0.3), 0.35, 0.45, 0.28)
	_liquid_mesh.material_override = _liquid_mat
	_liquid_mesh.visible = false
	_scene_root.add_child(_liquid_mesh)

	# 3D Pestle (moves strictly in the 2D z=0 plane!) with 2-tone cel shading
	_pestle_node = Node3D.new()
	_pestle_node.name = "PestleNode"
	_pestle_node.position = _pestle_pos_3d
	_scene_root.add_child(_pestle_node)

	var pestle_shader := load("res://shaders/pestle_toon.gdshader") as Shader
	var handle_mat := ShaderMaterial.new()
	handle_mat.shader = pestle_shader
	handle_mat.set_shader_parameter("base_color", Color(0.76, 0.56, 0.36, 1.0))
	handle_mat.set_shader_parameter("top_tint", Color(0.90, 0.72, 0.50, 1.0))
	handle_mat.set_shader_parameter("bottom_tint", Color(0.54, 0.36, 0.22, 1.0))
	handle_mat.set_shader_parameter("shadow_tint", Color(0.42, 0.28, 0.30, 1.0))
	handle_mat.set_shader_parameter("terminator", 0.08)
	handle_mat.set_shader_parameter("softness", 0.035)
	handle_mat.set_shader_parameter("rim_color", Color(1.0, 0.90, 0.72, 1.0))
	handle_mat.set_shader_parameter("rim_strength", 0.36)
	handle_mat.set_shader_parameter("spec_strength", 0.34)

	var head_mat := ShaderMaterial.new()
	head_mat.shader = pestle_shader
	head_mat.set_shader_parameter("base_color", Color(0.84, 0.80, 0.72, 1.0))
	head_mat.set_shader_parameter("top_tint", Color(0.94, 0.90, 0.84, 1.0))
	head_mat.set_shader_parameter("bottom_tint", Color(0.64, 0.60, 0.54, 1.0))
	head_mat.set_shader_parameter("shadow_tint", Color(0.42, 0.44, 0.54, 1.0))
	head_mat.set_shader_parameter("terminator", 0.08)
	head_mat.set_shader_parameter("softness", 0.035)
	head_mat.set_shader_parameter("rim_color", Color(1.0, 0.96, 0.86, 1.0))
	head_mat.set_shader_parameter("rim_strength", 0.32)
	head_mat.set_shader_parameter("spec_strength", 0.42)

	var handle := MeshInstance3D.new()
	handle.name = "HandleMesh"
	var hm := CylinderMesh.new(); hm.top_radius = 0.11; hm.bottom_radius = 0.16; hm.height = 1.45
	handle.mesh = hm
	handle.position = Vector3(0.0, 0.55, 0.0)
	handle.material_override = handle_mat
	_pestle_node.add_child(handle)

	var head := MeshInstance3D.new()
	head.name = "HeadMesh"
	var hsp := SphereMesh.new(); hsp.radius = 0.22; hsp.height = 0.40
	head.mesh = hsp
	head.position = Vector3(0.0, -0.15, 0.0)
	head.material_override = head_mat
	_pestle_node.add_child(head)

	_ingredients_parent = Node3D.new()
	_ingredients_parent.name = "Ingredients3D"
	_scene_root.add_child(_ingredients_parent)

	_fx_parent = Node3D.new()
	_fx_parent.name = "FX3D"
	_scene_root.add_child(_fx_parent)

func _add_static_box(parent: Node3D, pos: Vector3, sz: Vector3, mat: Material) -> void:
	var sb := StaticBody3D.new()
	sb.position = pos
	var col := CollisionShape3D.new()
	var bs := BoxShape3D.new(); bs.size = sz
	col.shape = bs
	sb.add_child(col)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new(); bm.size = sz
	mi.mesh = bm
	mi.material_override = mat
	sb.add_child(mi)
	parent.add_child(sb)

func _clear_3d_ingredients() -> void:
	_ingredient_bodies.clear()
	if _ingredients_parent != null:
		for c in _ingredients_parent.get_children():
			c.queue_free()

func _spawn_single_3d_ingredient(item_id: String, idx: int) -> void:
	if _ingredients_parent == null:
		return
	var rb := RigidBody3D.new()
	rb.mass = 1.35
	rb.gravity_scale = 2.8
	rb.linear_damp = 2.4
	rb.angular_damp = 2.2
	# Constrain movement strictly to the 2D XY plane (z = 0) while allowing full 3D tumbling!
	rb.axis_lock_linear_z = true
	var pm := PhysicsMaterial.new()
	pm.bounce = 0.06
	pm.friction = 0.88
	rb.physics_material_override = pm

	var col := CollisionShape3D.new()
	var sp := SphereShape3D.new(); sp.radius = 0.22
	col.shape = sp
	col.position = Vector3(0.0, 0.16, 0.0)
	rb.add_child(col)

	var vis := ItemMeshBuilder.build_item_visual(item_id, 1.45)
	vis.name = "Visual"
	rb.add_child(vis)

	# Drop from gently above the bowl so they visibly fall under gravity without bouncing out!
	var ox := (float(idx % 3) - 1.0) * 0.34 + randf_range(-0.06, 0.06)
	rb.position = Vector3(ox, 1.45 + float(idx % 4) * 0.24, 0.0)
	rb.angular_velocity = Vector3(randf_range(-2.2, 2.2), randf_range(-2.2, 2.2), randf_range(-2.2, 2.2))
	_ingredients_parent.add_child(rb)
	_ingredient_bodies.append(rb)

func _spawn_3d_ingredients_for_recipe(recipe: Dictionary) -> void:
	_clear_3d_ingredients()
	var inputs: Array = recipe.get("inputs", [])
	var idx := 0
	for inp in inputs:
		var iid := String(inp["item_id"])
		var cnt := maxi(int(inp.get("count", 1)), 1)
		for _c in range(cnt):
			_spawn_single_3d_ingredient(iid, idx)
			idx += 1

func _agitate_3d_ingredients(is_pound: bool, dir_x: float) -> void:
	if not is_pound:
		if _grind_agitate_cd > 0.0:
			return
		_grind_agitate_cd = 0.07
	for rb in _ingredient_bodies:
		if not is_instance_valid(rb):
			continue
		if is_pound:
			rb.apply_central_impulse(Vector3(randf_range(-0.48, 0.48), randf_range(0.55, 1.05), 0.0))
			rb.angular_velocity += Vector3(randf_range(-2.6, 2.6), randf_range(-2.6, 2.6), randf_range(-2.6, 2.6))
		else:
			rb.apply_central_impulse(Vector3(dir_x * 0.22 + randf_range(-0.08, 0.08), randf_range(0.04, 0.14), 0.0))
			rb.angular_velocity += Vector3(0.0, 0.0, -dir_x * 1.4)

func _spawn_3d_fx(origin: Vector3, col: Color, count: int) -> void:
	if _fx_parent == null:
		return
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.emission_enabled = true
	mat.emission = col * 0.6
	var sm := SphereMesh.new(); sm.radius = 0.055; sm.height = 0.11
	for _i in range(count):
		var mi := MeshInstance3D.new()
		mi.mesh = sm
		mi.material_override = mat
		mi.position = origin + Vector3(randf_range(-0.22, 0.22), randf_range(0.0, 0.12), randf_range(-0.22, 0.22))
		_fx_parent.add_child(mi)
		_fx_particles.append({
			"node": mi,
			"vel": Vector3(randf_range(-1.8, 1.8), randf_range(1.8, 4.2), randf_range(-1.4, 1.4)),
			"life": randf_range(0.28, 0.58),
		})

func _build_trapezoid_liquid_mesh(bottom_half_w: float, top_half_w: float, height: float, depth: float) -> ArrayMesh:
	var bw := maxf(0.05, bottom_half_w)
	var tw := maxf(0.05, top_half_w)
	var h := maxf(0.01, height)
	var hz := maxf(0.01, depth * 0.5)

	var bfl := Vector3(-bw, 0.0, hz)
	var bfr := Vector3(bw, 0.0, hz)
	var tfr := Vector3(tw, h, hz)
	var tfl := Vector3(-tw, h, hz)
	var bbl := Vector3(-bw, 0.0, -hz)
	var bbr := Vector3(bw, 0.0, -hz)
	var tbr := Vector3(tw, h, -hz)
	var tbl := Vector3(-tw, h, -hz)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var add_quad := func(a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3) -> void:
		st.set_normal(n)
		st.add_vertex(a)
		st.set_normal(n)
		st.add_vertex(b)
		st.set_normal(n)
		st.add_vertex(c)
		st.set_normal(n)
		st.add_vertex(a)
		st.set_normal(n)
		st.add_vertex(c)
		st.set_normal(n)
		st.add_vertex(d)

	# Front (+Z)
	add_quad.call(bfl, tfl, tfr, bfr, Vector3(0.0, 0.0, 1.0))
	# Back (-Z)
	add_quad.call(bbr, tbr, tbl, bbl, Vector3(0.0, 0.0, -1.0))
	# Top (+Y)
	add_quad.call(tfl, tbl, tbr, tfr, Vector3(0.0, 1.0, 0.0))
	# Bottom (-Y)
	add_quad.call(bbl, bfl, bfr, bbr, Vector3(0.0, -1.0, 0.0))
	# Left slanted wall
	var n_left := Vector3(-h, -(tw - bw), 0.0).normalized()
	add_quad.call(bbl, tbl, tfl, bfl, n_left)
	# Right slanted wall
	var n_right := Vector3(h, -(tw - bw), 0.0).normalized()
	add_quad.call(bfr, tfr, tbr, bbr, n_right)

	return st.commit()

func _update_3d_bowl_visuals() -> void:
	if _bowl_mat == null or _liquid_mesh == null:
		return
	var is_wood := (_mode == "portable" and _mortar_tool != null and _mortar_tool.item_id == "wood_bowl")
	var bowl_col := Color(0.58, 0.40, 0.22, 1.0) if is_wood else Color(0.38, 0.44, 0.52, 1.0)
	var front_col := Color(0.32, 0.22, 0.13, 1.0) if is_wood else Color(0.20, 0.24, 0.32, 1.0)
	_bowl_mat.set_shader_parameter("albedo_color", bowl_col)
	_bowl_front_mat.set_shader_parameter("albedo_color", front_col)

	var bowl_dict := _get_active_bowl_contents()
	var cap := maxf(0.1, _get_active_bowl_capacity())
	var used := _get_bowl_total_units()
	var fill_ratio := clampf(used / cap, 0.0, 1.0)
	if fill_ratio > 0.005:
		_liquid_mesh.visible = true
		var h := maxf(0.06, 0.80 * fill_ratio)
		var y_bot := 0.17
		var y_top := y_bot + h
		var inner_half_w := func(y: float) -> float:
			return 1.12 - (0.10 / cos(0.18)) + (y - 0.58) * tan(0.18) - 0.02
		var bot_hw: float = inner_half_w.call(y_bot)
		var top_hw: float = inner_half_w.call(y_top)
		_liquid_mesh.mesh = _build_trapezoid_liquid_mesh(bot_hw, top_hw, h, 0.24)
		_liquid_mesh.scale = Vector3.ONE
		_liquid_mesh.position = Vector3(0.0, y_bot, -0.18)
		var lcol := _blend_bowl_color(bowl_dict)
		_liquid_mat.set_shader_parameter("albedo_color", lcol)
		_liquid_mat.set_shader_parameter("emission_color", Color(lcol.r, lcol.g, lcol.b, 1.0))
		_liquid_mat.set_shader_parameter("emission_strength", 0.35)
	else:
		_liquid_mesh.visible = false

func try_drop_external_item(info: Dictionary, global_pos: Vector2) -> bool:
	if not is_visible_in_tree() or inventory == null:
		return false
	var over_bowl := (_stage_holder != null and _stage_holder.get_global_rect().grow(24.0).has_point(global_pos)) \
		or (_main_frame != null and _main_frame.get_global_rect().has_point(global_pos))
	if not over_bowl:
		return false
	return _accept_dropped_item(info)

func _on_grid_item_dropped_at(info: Dictionary, global_pos: Vector2) -> void:
	if inventory == null:
		return
	var over_bowl := (_vp_container != null and _vp_container.get_global_rect().has_point(global_pos)) \
		or (_stage_holder != null and _stage_holder.get_global_rect().has_point(global_pos))
	if not over_bowl:
		return
	_accept_dropped_item(info)

func _accept_dropped_item(info: Dictionary) -> bool:
	var item: ItemInstance = info.get("inst")
	if item == null and inventory != null:
		var stack_idx := int(info.get("stack_index", -1))
		if stack_idx >= 0 and stack_idx < inventory.stacks.size():
			item = inventory.stacks[stack_idx]
	return try_add_ingredient(item)

static func is_mortar_ingredient(item: ItemInstance) -> bool:
	if item == null or item.count <= 0 or item.durability <= 0.001:
		return false
	var def := item.get_def()
	return def != null and not def.is_container and not def.is_mortar_tool and def.category != "station" \
		and item.contents.is_empty() and item.surface_channels.is_empty()

func try_add_ingredient(item: ItemInstance) -> bool:
	if inventory == null:
		return false
	if _mode == "browse":
		status_message.emit("需要木碗或晶石研钵才能捣药（点击下方按钮前往制作木碗）")
		return false
	if _mode == "station" and not _station_available():
		status_message.emit("炼药台已不可用。")
		return false
	if _mode == "portable" and (_mortar_tool == null or _mortar_tool.durability <= 0.001 or not inventory.owns_instance(_mortar_tool)):
		status_message.emit("当前捣药工具已损坏，无法投入原料。")
		return false

	if not inventory.owns_instance(item):
		return false
	if not is_mortar_ingredient(item):
		status_message.emit("该物品不能作为原料投入捣药碗")
		return false

	var was_empty := _active_inputs.is_empty()
	var stack_idx := inventory.stacks.find(item)
	var taken := inventory.take_one_unit_from_stack(stack_idx) if stack_idx >= 0 \
		else inventory.take_one_unit_from_hotbar(inventory.find_hotbar_slot(item))
	if taken == null:
		return false
	_active_inputs.append(taken)
	_spawn_single_3d_ingredient(taken.item_id, _active_inputs.size() - 1)
	_is_grinding = true
	if was_empty:
		_progress = 0.0
		_progress_base = 0.0
		_plan_pct_done = 0.0
		_produced_this_batch = 0.0
		_produced_mix_this_batch.clear()
		_evaluate_active_inputs_recipe()
	else:
		_evaluate_active_inputs_recipe()
		_rebalance_progress_for_added_inputs()
	_rebuild_recipe_list()
	_refresh_ui()
	return true

func _quick_add_recipe_inputs(recipe: Dictionary) -> void:
	if inventory == null or recipe.is_empty():
		return
	if _mode == "browse":
		status_message.emit("需要木碗或晶石研钵才能捣药")
		return
	if _mode == "station" and (_network_refining or not _station_available()):
		status_message.emit("炼药台当前不可用。")
		return
	if _mode == "portable" and (_mortar_tool == null or _mortar_tool.durability <= 0.001 or not inventory.owns_instance(_mortar_tool)):
		status_message.emit("当前捣药工具已损坏，无法投入原料。")
		return
	if not RecipeUnlockManager.is_unlocked(String(recipe.get("id", ""))):
		return
	var inputs: Array = recipe.get("inputs", [])
	var taken := inventory.take_ingredients(inputs)
	if taken.is_empty():
		status_message.emit("背包中缺少该配方所需原料。")
		return
	var was_empty := _active_inputs.is_empty()
	for inst in taken:
		_active_inputs.append(inst)
		_spawn_single_3d_ingredient(inst.item_id, _active_inputs.size() - 1)
	_is_grinding = true
	if was_empty:
		_progress = 0.0
		_progress_base = 0.0
		_plan_pct_done = 0.0
		_produced_this_batch = 0.0
		_produced_mix_this_batch.clear()
		_evaluate_active_inputs_recipe()
	else:
		_evaluate_active_inputs_recipe()
		_rebalance_progress_for_added_inputs()
	_rebuild_recipe_list()
	_refresh_ui()

func _rebalance_progress_for_added_inputs() -> void:
	_plan_pct_done = 0.0
	var rem_out := float(_active_plan.get("total_output_units", 0.0))
	if _produced_this_batch > 0.001 and rem_out > 0.001:
		_progress_base = clampf((_produced_this_batch / (_produced_this_batch + rem_out)) * 100.0, 0.0, 95.0)
	else:
		_progress_base = 0.0
	_progress = _progress_base

func _compute_free_mix_plan() -> Dictionary:
	var avail_units: Dictionary = {}
	for inst in _active_inputs:
		if inst != null and not inst.item_id.is_empty() and inst.durability > 0.001:
			avail_units[inst.item_id] = float(avail_units.get(inst.item_id, 0.0)) + (inst.durability / 100.0)
	return compute_free_mix_plan_from_units(avail_units, ItemDatabase.get_mortar_recipes())


static func _recipe_diversity(recipe: Dictionary) -> int:
	var unique := {}
	for inp in recipe.get("inputs", []):
		if inp is Dictionary:
			unique[String(inp.get("item_id", ""))] = true
	return unique.size()


static func _recipe_priority(recipe: Dictionary) -> int:
	return int(recipe.get("mix_priority", recipe.get("priority", 0)))


static func _sort_recipes_deterministic(recipes: Array[Dictionary]) -> void:
	recipes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var div_a := _recipe_diversity(a)
		var div_b := _recipe_diversity(b)
		if div_a != div_b:
			return div_a > div_b
		var pri_a := _recipe_priority(a)
		var pri_b := _recipe_priority(b)
		if pri_a != pri_b:
			return pri_a > pri_b
		return String(a.get("id", "")) < String(b.get("id", ""))
	)


static func _collect_leftovers(remaining_units: Dictionary) -> Dictionary:
	var leftovers: Dictionary = {}
	var keys := remaining_units.keys()
	keys.sort()
	for k in keys:
		var rem := float(remaining_units.get(k, 0.0))
		if rem > 0.0001:
			leftovers[String(k)] = rem
	return leftovers


static func _compute_expected_effects(outputs: Dictionary, total_output_units: float) -> Dictionary:
	var expected: Dictionary = {}
	if total_output_units <= 0.0001 or outputs.is_empty():
		return expected
	var raw_effects := InteractionResolver.dose_effects(outputs, {})
	var keys := raw_effects.keys()
	keys.sort()
	for k in keys:
		var ch := String(k)
		var val := float(raw_effects[k]) / total_output_units
		if absf(val) > 0.000001:
			expected[ch] = val
	return expected


static func compute_free_mix_plan_from_units(avail_units: Dictionary, mortar_recipes: Array) -> Dictionary:
	var remaining_units: Dictionary = {}
	for k in avail_units:
		var u := float(avail_units[k])
		if u > 0.0001:
			remaining_units[String(k)] = u

	if remaining_units.is_empty():
		return {
			"valid": false,
			"matches": [],
			"leftovers": {},
			"outputs": {},
			"total_output_units": 0.0,
			"expected_effects": {},
			"total_batches": 0.0,
			"linear_work": 0.0,
			"total_work": 0.0,
			"time_saved_ratio": 0.0,
			"total_consumed": {},
			"total_wear": 0.0,
		}

	var multi_recipes: Array[Dictionary] = []
	var single_recipes: Array[Dictionary] = []
	for r in mortar_recipes:
		if not (r is Dictionary):
			continue
		var div := _recipe_diversity(r)
		if div > 1:
			multi_recipes.append(r)
		elif div == 1:
			single_recipes.append(r)

	_sort_recipes_deterministic(multi_recipes)
	_sort_recipes_deterministic(single_recipes)

	var matches: Array[Dictionary] = []

	# 1. Resolve multi-ingredient recipes in strictly descending (diversity, priority) tiers;
	#    within the same tier, recipes sharing an ingredient split supply proportionally.
	var tier_idx := 0
	while tier_idx < multi_recipes.size():
		var tier_div := _recipe_diversity(multi_recipes[tier_idx])
		var tier_pri := _recipe_priority(multi_recipes[tier_idx])
		var tier_recipes: Array[Dictionary] = []
		while tier_idx < multi_recipes.size() \
				and _recipe_diversity(multi_recipes[tier_idx]) == tier_div \
				and _recipe_priority(multi_recipes[tier_idx]) == tier_pri:
			tier_recipes.append(multi_recipes[tier_idx])
			tier_idx += 1

		var active_tier: Array[Dictionary] = []
		var raw_batches_by_id: Dictionary = {}
		var demand_by_item: Dictionary = {}
		for r in tier_recipes:
			var inps: Array = r.get("inputs", [])
			var max_b := INF
			for inp in inps:
				var iid := String(inp["item_id"])
				var req := maxf(1.0, float(inp.get("count", 1)))
				var have := float(remaining_units.get(iid, 0.0))
				max_b = minf(max_b, have / req)
			if max_b > 0.0001 and is_finite(max_b):
				var rid := String(r["id"])
				active_tier.append(r)
				raw_batches_by_id[rid] = max_b
				for inp in inps:
					var iid := String(inp["item_id"])
					var req := maxf(1.0, float(inp.get("count", 1)))
					demand_by_item[iid] = float(demand_by_item.get(iid, 0.0)) + max_b * req

		var tier_supply: Dictionary = remaining_units.duplicate()
		for r in active_tier:
			var rid := String(r["id"])
			var inps: Array = r.get("inputs", [])
			var scale := 1.0
			for inp in inps:
				var iid := String(inp["item_id"])
				var dem := float(demand_by_item.get(iid, 0.0))
				var have := float(tier_supply.get(iid, 0.0))
				if dem > have and dem > 0.0001:
					scale = minf(scale, have / dem)
			var batches := float(raw_batches_by_id[rid]) * scale
			if batches <= 0.0001:
				continue
			var consumed: Dictionary = {}
			for inp in inps:
				var iid := String(inp["item_id"])
				var use_u := batches * maxf(1.0, float(inp.get("count", 1)))
				consumed[iid] = use_u
				remaining_units[iid] = maxf(0.0, float(remaining_units.get(iid, 0.0)) - use_u)
			matches.append({
				"recipe": r,
				"batches": batches,
				"consumed": consumed,
				"output_id": String(r["output_id"]),
				"output_units": float(r["output_units"]) * batches,
				"work_required": maxf(20.0, float(r.get("work_required", 100.0))),
				"bowl_wear": float(r.get("bowl_wear", 8.0)) * batches,
			})

	# 2. Match remaining single-ingredient recipes in deterministic sorted order.
	for r in single_recipes:
		var inp: Dictionary = r.get("inputs", [])[0]
		var iid := String(inp["item_id"])
		var req := maxf(1.0, float(inp.get("count", 1)))
		var rem := float(remaining_units.get(iid, 0.0))
		if rem <= 0.0001:
			continue
		var batches := rem / req
		remaining_units[iid] = 0.0
		matches.append({
			"recipe": r,
			"batches": batches,
			"consumed": {iid: rem},
			"output_id": String(r["output_id"]),
			"output_units": float(r["output_units"]) * batches,
			"work_required": maxf(20.0, float(r.get("work_required", 100.0))),
			"bowl_wear": float(r.get("bowl_wear", 8.0)) * batches,
		})

	var leftovers := _collect_leftovers(remaining_units)
	if matches.is_empty():
		return {
			"valid": false,
			"matches": [],
			"leftovers": leftovers,
			"outputs": {},
			"total_output_units": 0.0,
			"expected_effects": {},
			"total_batches": 0.0,
			"linear_work": 0.0,
			"total_work": 0.0,
			"time_saved_ratio": 0.0,
			"total_consumed": {},
			"total_wear": 0.0,
		}

	var total_batches := 0.0
	var linear_work := 0.0
	var total_wear := 0.0
	var outputs: Dictionary = {}
	var total_output_units := 0.0
	var total_consumed: Dictionary = {}
	for m in matches:
		var b := float(m["batches"])
		total_batches += b
		linear_work += float(m["work_required"]) * b
		total_wear += float(m["bowl_wear"])
		var oid := String(m["output_id"])
		var ounits := float(m["output_units"])
		outputs[oid] = float(outputs.get(oid, 0.0)) + ounits
		total_output_units += ounits
		var cdict: Dictionary = m["consumed"]
		for cid in cdict:
			total_consumed[cid] = float(total_consumed.get(cid, 0.0)) + float(cdict[cid])

	var avg_base_work := linear_work / maxf(0.0001, total_batches)
	var total_work := avg_base_work
	if total_batches > 1.0001:
		# Smooth strictly sub-linear diminishing-returns work curve: f(b) = b^0.58 (f'(b)>0, f''(b)<0).
		total_work = avg_base_work * pow(total_batches, 0.58)
	elif total_batches < 0.9999:
		total_work = maxf(20.0, linear_work)
	var time_saved_ratio := clampf(1.0 - (total_work / linear_work), 0.0, 1.0) if linear_work > 0.0001 else 0.0
	var expected_effects := _compute_expected_effects(outputs, total_output_units)

	return {
		"valid": true,
		"matches": matches,
		"leftovers": leftovers,
		"outputs": outputs,
		"total_output_units": total_output_units,
		"expected_effects": expected_effects,
		"total_batches": total_batches,
		"linear_work": linear_work,
		"total_work": total_work,
		"time_saved_ratio": time_saved_ratio,
		"total_consumed": total_consumed,
		"total_wear": total_wear,
	}

func _evaluate_active_inputs_recipe() -> void:
	if _active_inputs.is_empty():
		_mystery_mode = false
		_active_recipe = {}
		_active_plan = {}
		_active_recipe_is_locked = false
		return

	_active_plan = _compute_free_mix_plan()
	if not bool(_active_plan.get("valid", false)):
		_mystery_mode = true
		_active_recipe = {}
		_active_recipe_is_locked = false
		return

	var matches: Array = _active_plan.get("matches", [])
	if matches.size() == 1:
		var r: Dictionary = matches[0]["recipe"]
		if RecipeUnlockManager.is_unlocked(String(r["id"])):
			_mystery_mode = false
			_active_recipe = r
			_selected_recipe = r
			_active_recipe_is_locked = false
		else:
			_mystery_mode = true
			_active_recipe = r
			_active_recipe_is_locked = true
	else:
		# Multi-recipe free-mix: active grinding proceeds across all matched recipes.
		var any_unlocked := false
		for m in matches:
			var r: Dictionary = m["recipe"]
			if RecipeUnlockManager.is_unlocked(String(r["id"])):
				any_unlocked = true
				break
		_active_recipe = matches[0]["recipe"]
		_mystery_mode = not any_unlocked
		_active_recipe_is_locked = not any_unlocked

func _hint(node: Control, message: String) -> void:
	node.mouse_filter = Control.MOUSE_FILTER_STOP
	node.tooltip_text = message
	node.accessibility_name = message

func _action_state(button: Button, action: String, reason: String = "") -> void:
	button.disabled = not reason.is_empty()
	_hint(button, action if reason.is_empty() else action + "。 " + reason)

func _clear_row(row: Container) -> void:
	for child in row.get_children():
		row.remove_child(child)
		child.queue_free()

func _build_side_tabs() -> void:
	_tab_strip = VBoxContainer.new()
	_tab_strip.name = "WorkshopSideTabs"
	_tab_strip.add_theme_constant_override("separation", 6)
	add_child(_tab_strip)
	if _main_frame != null:
		move_child(_tab_strip, _main_frame.get_index())

	_tab_craft_btn = _make_bookmark_tab("制作", false)
	_tab_craft_btn.pressed.connect(func(): switch_to_crafting_requested.emit(""))
	_tab_strip.add_child(_tab_craft_btn)

	_tab_brew_btn = _make_bookmark_tab("捣药", true)
	_tab_strip.add_child(_tab_brew_btn)

	_sync_tab_strip()

func _make_bookmark_tab(caption: String, active: bool) -> Button:
	var btn := Button.new()
	btn.text = caption
	btn.focus_mode = Control.FOCUS_NONE
	btn.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	btn.custom_minimum_size = Vector2(62, 42)
	btn.add_theme_font_size_override("font_size", 16)
	var empty_focus := _UIPanelStyle.make_chamfer_panel(1, 2, Color.TRANSPARENT, Color.TRANSPARENT, 0, 0)
	btn.add_theme_stylebox_override("focus", empty_focus)
	if active:
		var sb := _UIPanelStyle.side_tab_box(_UIPanelStyle.PAPER, true, 10, 6)
		for state in ["normal", "hover", "pressed", "hover_pressed"]:
			btn.add_theme_stylebox_override(state, sb)
		for key in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			btn.add_theme_color_override(key, _UIPanelStyle.INK)
	else:
		var normal_sb := _UIPanelStyle.side_tab_box(_UIPanelStyle.PAPER_WELL.darkened(0.06), false, 10, 6)
		var hover_sb := _UIPanelStyle.side_tab_box(_UIPanelStyle.PAPER_WELL_HOT, false, 10, 6)
		var press_sb := _UIPanelStyle.side_tab_box(_UIPanelStyle.PAPER, true, 10, 6)
		btn.add_theme_stylebox_override("normal", normal_sb)
		btn.add_theme_stylebox_override("hover", hover_sb)
		btn.add_theme_stylebox_override("pressed", press_sb)
		btn.add_theme_stylebox_override("hover_pressed", press_sb)
		btn.add_theme_color_override("font_color", _UIPanelStyle.MUTED)
		for key in ["font_hover_color", "font_pressed_color", "font_focus_color"]:
			btn.add_theme_color_override(key, _UIPanelStyle.INK)
	return btn

func _sync_tab_strip() -> void:
	if _tab_strip == null or _main_frame == null:
		return
	if embedded_mode:
		_tab_strip.visible = false
		return
	var s := _main_frame.scale
	_tab_strip.scale = s
	var tab_w := 62.0
	var x := maxf(2.0, _main_frame.position.x - (tab_w - 8.0) * s.x)
	var y := _main_frame.position.y + 34.0 * s.y
	_tab_strip.position = Vector2(x, y).round()

func _is_always_detailed_tooltip() -> bool:
	var tree := get_tree()
	if tree == null or tree.root == null:
		return false
	var esc := tree.root.find_child("EscMenu", true, false)
	if esc != null and "always_detailed_tooltip" in esc:
		return bool(esc.get("always_detailed_tooltip"))
	return false

func _set_item_hover(item_id: String, have: int, need: int, ctrl: Control, extra_note: String = "") -> void:
	_hovered_locked = false
	_hovered_item_id = item_id
	_hovered_have = have
	_hovered_need = need
	_hovered_extra_note = extra_note
	_hovered_control = ctrl
	_update_item_tooltip()

func _set_locked_hover(ctrl: Control) -> void:
	_hovered_locked = true
	_hovered_item_id = ""
	_hovered_have = -1
	_hovered_need = -1
	_hovered_extra_note = ""
	_hovered_control = ctrl
	_update_item_tooltip()

func _hover_selected_product(ctrl: Control) -> void:
	var known := not _mystery_mode and not _selected_recipe.is_empty()
	if known:
		var out_id := String(_selected_recipe.get("output_id", ""))
		var desc := String(_selected_recipe.get("description", ""))
		_set_item_hover(out_id, -1, -1, ctrl, desc)
	else:
		_hovered_locked = false
		_hovered_item_id = "__mystery__"
		_hovered_have = -1
		_hovered_need = -1
		_hovered_extra_note = ""
		_hovered_control = ctrl
		_update_item_tooltip()

func _on_item_hover_exited(ctrl: Control) -> void:
	if _hovered_control == ctrl:
		_clear_item_hover()

func _clear_item_hover() -> void:
	_hovered_locked = false
	_hovered_item_id = ""
	_hovered_have = -1
	_hovered_need = -1
	_hovered_extra_note = ""
	_hovered_control = null
	if _item_tooltip != null:
		_item_tooltip.hide_tooltip(true)

func _build_item_tooltip_info(item_id: String, have: int, need: int) -> Dictionary:
	if item_id == "__mystery__":
		return {
			"title": "未知配方",
			"body": "将背包中的原料拖入研钵，尝试不同的组合。",
			"accent": _UIPanelStyle.GOLD,
		}
	var def := ItemDatabase.get_item(item_id)
	var title := def.display_name if def != null else item_id
	var lines: PackedStringArray = []
	if not _hovered_extra_note.is_empty():
		lines.append(_hovered_extra_note)
	if have >= 0 and need > 0:
		lines.append("背包可用 %d / 需要 %d" % [have, need])
	elif have >= 0:
		lines.append("碗内数量 ×%d" % have)
	if def != null:
		if not def.description.is_empty():
			lines.append(def.description)
		var stats: PackedStringArray = []
		stats.append("单件重量 %.2f kg" % def.mass_kg)
		if def.is_container and def.container_capacity > 0.0:
			stats.append("容量 %s" % ItemInstance.format_units(def.container_capacity))
		if def.is_mortar_tool:
			stats.append("研磨效率 %d%%" % roundi(def.mortar_efficiency * 100.0))
		if not stats.is_empty():
			lines.append(" · ".join(stats))
	var accent := _UIPanelStyle.GOLD if need <= 0 else (Color("#78e692") if have >= need else Color("#f08070"))
	return {
		"title": title,
		"body": "\n".join(lines),
		"accent": accent,
	}

func _update_item_tooltip() -> void:
	if _item_tooltip == null:
		return
	if not is_visible_in_tree() or _pestle_grabbed:
		_clear_item_hover()
		return
	var cursor := get_viewport().get_mouse_position() if is_inside_tree() else Vector2.ZERO
	if _hovered_locked:
		_item_tooltip.show_info({
			"title": "未解锁的合成表",
			"body": RecipeUnlockManager.unlock_hint(String(_hovered_control.get_meta("locked_recipe_id", ""))),
			"accent": _UIPanelStyle.GOLD,
		}, true, cursor)
		return
	if _hovered_item_id.is_empty():
		_item_tooltip.hide_tooltip(true)
		return
	var detailed := Input.is_key_pressed(KEY_SHIFT) or _is_always_detailed_tooltip()
	_item_tooltip.show_info(_build_item_tooltip_info(_hovered_item_id, _hovered_have, _hovered_need), detailed, cursor)

func _attach_unread_glow(btn: Button, recipe_id: String) -> void:
	if RecipeUnlockManager.is_viewed(recipe_id):
		return
	var badge := _UIPanelStyle.make_unread_badge()
	btn.add_child(badge)
	_unread_glow_overlays[recipe_id] = badge

func _make_locked_recipe_row(recipe: Dictionary) -> PanelContainer:
	var row := PanelContainer.new()
	row.name = "LockedRecipeRow"
	row.set_meta("locked_recipe_id", String(recipe.get("id", "")))
	row.custom_minimum_size = Vector2(54, 58)
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	row.tooltip_text = ""
	var sb := _UIPanelStyle.recessed_slot_box(_UIPanelStyle.PAPER_WELL, 4, 4, 2, 2)
	row.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 1)
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(vb)

	var icon_box := Control.new()
	icon_box.custom_minimum_size = Vector2(36, 36)
	icon_box.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	icon_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(icon_box)

	var sil := TextureRect.new()
	sil.name = "SilhouetteIcon"
	sil.texture = Icons.get_icon(String(recipe.get("output_id", "")))
	sil.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sil.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	sil.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	sil.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	sil.self_modulate = Color(0.22, 0.24, 0.28, 0.88)
	sil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon_box.add_child(sil)

	var qmark := Label.new()
	qmark.name = "QuestionMark"
	qmark.text = "?"
	qmark.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	qmark.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	qmark.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	qmark.add_theme_font_size_override("font_size", 20)
	qmark.add_theme_color_override("font_color", _UIPanelStyle.SLATE_SOFT)
	qmark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon_box.add_child(qmark)

	var lbl := Label.new()
	lbl.name = "LockedTitle"
	lbl.text = "???"
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.add_theme_color_override("font_color", _UIPanelStyle.MUTED)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(lbl)

	row.mouse_entered.connect(func(): _set_locked_hover(row))
	row.mouse_exited.connect(func(): _on_item_hover_exited(row))
	return row

func _rebuild_recipe_list() -> void:
	if _hovered_control != null and (not is_instance_valid(_hovered_control) or _hovered_control.get_parent() == _recipe_list):
		_clear_item_hover()
	_unread_glow_overlays.clear()
	_clear_row(_recipe_list)
	for recipe in RecipeUnlockManager.get_unlocked_mortar_recipes():
		var rid := String(recipe.id)
		var out_id := String(recipe.output_id)
		var selected: bool = not _mystery_mode and String(_selected_recipe.get("id", "")) == rid
		var product := ItemDatabase.get_item(out_id)
		var title := product.display_name if product != null else String(recipe.name)
		var button := Workshop.recipe_button(_recipe_list, out_id, title, selected)
		button.set_meta("recipe_id", rid)
		var note := String(recipe.get("description", ""))
		if inventory != null and not inventory.has_ingredients(recipe.inputs):
			note = (note + "\n" if not note.is_empty() else "") + "背包中可直接使用的原料不足，可选择配方查看数量。"
		var reason := "先取回碗内余料，再更换配方。" if not _active_inputs.is_empty() else ""
		if not reason.is_empty():
			note = (note + "\n" if not note.is_empty() else "") + reason
		button.disabled = not reason.is_empty()
		button.tooltip_text = ""
		button.accessibility_name = title
		_attach_unread_glow(button, rid)
		button.mouse_entered.connect(func(): _set_item_hover(out_id, -1, -1, button, note))
		button.mouse_exited.connect(func(): _on_item_hover_exited(button))
		var rec: Dictionary = recipe
		button.pressed.connect(func():
			_selected_recipe = rec
			_mark_recipe_viewed(rid)
			_rebuild_recipe_list()
			_refresh_ui()
		)

	for recipe in ItemDatabase.get_alchemy_recipes():
		if not RecipeUnlockManager.is_unlocked(recipe.id):
			continue
		var arid := String(recipe.id)
		var out_id := String(recipe.output_id)
		var input_id := String(recipe.liquid_input.item_id)
		var input_item := ItemDatabase.get_item(input_id)
		var input_name := input_item.display_name if input_item != null else input_id
		var liquid_have := inventory.get_total_container_content(input_id) if inventory != null else 0.0
		var solid_inputs: Array = recipe.get("inputs", [])
		var product := ItemDatabase.get_item(out_id)
		var title := product.display_name if product != null else String(recipe.name)
		var selected: bool = not _mystery_mode and String(_selected_recipe.get("id", "")) == arid
		var button := Workshop.recipe_button(_recipe_list, out_id, title, selected)
		button.set_meta("recipe_id", arid)
		var note := "需要炼药台\n" if _mode != "station" else ""
		note += "%s\n每批消耗炼药台 %s 点耐久。\n%s %s / %s（容器内持有 / 所需）" % [
			String(recipe.get("description", "")), ItemInstance.format_units(REFINEMENT_WEAR), input_name,
			ItemInstance.format_units(liquid_have), ItemInstance.format_units(float(recipe.liquid_input.units))]
		for ingredient: Dictionary in solid_inputs:
			var item := ItemDatabase.get_item(String(ingredient.item_id))
			var held := inventory.get_item_count(ingredient.item_id) if inventory != null else 0
			note += "\n%s %d / %d" % [item.display_name if item != null else String(ingredient.item_id), held, ingredient.count]
		var reason := "先取回碗内余料，再更换配方。" if not _active_inputs.is_empty() else ""
		if not reason.is_empty():
			note += "\n" + reason
		button.disabled = not reason.is_empty()
		button.tooltip_text = ""
		button.accessibility_name = title
		_attach_unread_glow(button, arid)
		button.mouse_entered.connect(func(): _set_item_hover(out_id, -1, -1, button, note))
		button.mouse_exited.connect(func(): _on_item_hover_exited(button))
		var arec: Dictionary = recipe
		button.pressed.connect(func():
			_selected_recipe = arec
			_mystery_mode = false
			_mark_recipe_viewed(arid)
			_rebuild_recipe_list()
			_refresh_ui()
		)

	if _mystery_mode:
		var mystery := Button.new()
		Workshop.action_button(mystery, "mystery", "未知配方。研磨已投入的原料，探索它们的反应。")
		_UIPanelStyle.symbol_button(mystery)
		mystery.disabled = true
		_recipe_list.add_child(mystery)

	for locked_r in RecipeUnlockManager.get_locked_mortar_recipes():
		_recipe_list.add_child(_make_locked_recipe_row(locked_r))
	for locked_ar in RecipeUnlockManager.get_locked_alchemy_recipes():
		_recipe_list.add_child(_make_locked_recipe_row(locked_ar))

	_clear_row(_alchemy_box)
	_alchemy_box.visible = false
	if embedded_mode and _recipe_drawer_open:
		_rebuild_recipe_drawer()

func _rebuild_recipe_drawer() -> void:
	if _recipe_drawer_list == null:
		return
	_clear_row(_recipe_drawer_list)
	var browse := _mode == "browse"
	var station := _mode == "station"
	var durability := 0.0 if browse else (_station_durability if station else (_mortar_tool.durability if _mortar_tool != null else 0.0))
	var tool_broken := browse or durability <= 0.001 or (not station and (inventory == null or not inventory.owns_instance(_mortar_tool)))

	for recipe in RecipeUnlockManager.get_unlocked_mortar_recipes():
		var rec: Dictionary = recipe
		var out_id := String(rec.get("output_id", ""))
		var product := ItemDatabase.get_item(out_id)
		var title := product.display_name if product != null else String(rec.get("name", ""))
		var inputs: Array = rec.get("inputs", [])
		var has_ing := inventory != null and inventory.has_ingredients(inputs)

		var row_panel := PanelContainer.new()
		_UIPanelStyle.inset(row_panel)
		_recipe_drawer_list.add_child(row_panel)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		row_panel.add_child(row)

		var ic := Workshop.icon(row, Icons.get_icon(out_id), 28, title)
		ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var text_v := VBoxContainer.new()
		text_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text_v.add_theme_constant_override("separation", 1)
		row.add_child(text_v)
		var name_lbl := Workshop.label(text_v, title, 14, _UIPanelStyle.CREAM)
		name_lbl.clip_text = true
		var inp_parts: PackedStringArray = []
		for inp in inputs:
			var iid := String(inp.get("item_id", ""))
			var idef := ItemDatabase.get_item(iid)
			var iname := idef.display_name if idef != null else iid
			inp_parts.append("%s×%d" % [iname, int(inp.get("count", 1))])
		var sub_lbl := Workshop.label(text_v, "+".join(inp_parts), 12, _UIPanelStyle.MUTED)
		sub_lbl.clip_text = true

		var add_btn := Button.new()
		add_btn.text = "+1 投料"
		add_btn.custom_minimum_size = Vector2(68, 30)
		add_btn.add_theme_font_size_override("font_size", 12)
		_UIPanelStyle.symbol_button(add_btn)
		var reason := ""
		if browse:
			reason = "需要捣药工具"
		elif tool_broken:
			reason = "捣药工具不可用"
		elif not has_ing:
			reason = "背包原料不足"
		_action_state(add_btn, "投入一组「%s」原料到研钵" % title, reason)
		add_btn.pressed.connect(func(): _quick_add_recipe_inputs(rec))
		row.add_child(add_btn)

	if station:
		for recipe in ItemDatabase.get_alchemy_recipes():
			var ar: Dictionary = recipe
			if not RecipeUnlockManager.is_unlocked(String(ar.get("id", ""))):
				continue
			var out_id := String(ar.get("output_id", ""))
			var product := ItemDatabase.get_item(out_id)
			var title := product.display_name if product != null else String(ar.get("name", ""))
			var liq: Dictionary = ar.get("liquid_input", {})
			var lid := String(liq.get("item_id", ""))
			var lneed := float(liq.get("units", 0.0))
			var lhave := inventory.get_total_container_content(lid) if inventory != null else 0.0
			var solid_inputs: Array = ar.get("inputs", [])

			var row_panel := PanelContainer.new()
			_UIPanelStyle.inset(row_panel)
			_recipe_drawer_list.add_child(row_panel)
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 6)
			row_panel.add_child(row)

			var ic := Workshop.icon(row, Icons.get_icon(out_id), 28, title)
			ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
			var text_v := VBoxContainer.new()
			text_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			text_v.add_theme_constant_override("separation", 1)
			row.add_child(text_v)
			var name_lbl := Workshop.label(text_v, "精炼 · " + title, 14, _UIPanelStyle.GOLD)
			name_lbl.clip_text = true
			var ldef := ItemDatabase.get_item(lid)
			var lname := ldef.display_name if ldef != null else lid
			var sub_lbl := Workshop.label(text_v, "%s×%s" % [lname, ItemInstance.format_units(lneed)], 12, _UIPanelStyle.MUTED)
			sub_lbl.clip_text = true

			var ref_btn := Button.new()
			ref_btn.text = "精炼"
			ref_btn.custom_minimum_size = Vector2(56, 30)
			ref_btn.add_theme_font_size_override("font_size", 12)
			_UIPanelStyle.symbol_button(ref_btn)
			var reason := ""
			if _network_refining:
				reason = "正在等待主机确认精炼"
			elif _is_grinding or not _active_inputs.is_empty():
				reason = "先完成或取回当前研钵原料"
			elif not _station_available() or _station_durability < REFINEMENT_WEAR:
				reason = "炼药台不可用或耐久不足"
			elif lhave < lneed:
				reason = "容器中液体不足"
			elif inventory == null or not inventory.has_ingredients(solid_inputs):
				reason = "背包固体原料不足"
			elif not _refine_batch_fits(_plan_refinement(ar)):
				reason = "研钵空间不足"
			_action_state(ref_btn, "精炼 %s" % title, reason)
			ref_btn.pressed.connect(func(): _on_alchemy_refine(ar))
			row.add_child(ref_btn)

func _refresh_recipe_preview() -> void:
	var is_multi_mix := bool(_active_plan.get("valid", false)) and (_active_plan.get("matches", []) as Array).size() > 1
	var known := not _mystery_mode and not _selected_recipe.is_empty()
	if is_multi_mix:
		var out_names: PackedStringArray = []
		var first_out_id := ""
		var outs: Dictionary = _active_plan.get("outputs", {})
		for oid in outs:
			if first_out_id.is_empty():
				first_out_id = String(oid)
			var odef := ItemDatabase.get_item(String(oid))
			var known_out := RecipeUnlockManager.is_product_known(String(oid)) and odef != null
			out_names.append(odef.display_name if known_out else "未知药液")
		_product_icon.texture = Icons.get_icon(first_out_id) if not first_out_id.is_empty() else Icons.get_symbol("mortar")
		_recipe_title_lbl.text = "自由混合 · " + " + ".join(out_names)
	else:
		var product := ItemDatabase.get_item(String(_selected_recipe.output_id)) if known else null
		_product_icon.texture = Icons.get_icon(String(_selected_recipe.output_id)) if known else Icons.get_symbol("mystery")
		var title := product.display_name if product != null else "未知配方"
		_recipe_title_lbl.text = title if known else ""
	_product_icon.tooltip_text = ""
	_recipe_title_lbl.tooltip_text = ""

	# Keep the hover targets stable as the pestle advances and refreshes the panel.
	var entries: Array[Dictionary] = []
	if not _active_inputs.is_empty():
		var counts := {}
		for ingredient in _active_inputs:
			counts[ingredient.item_id] = int(counts.get(ingredient.item_id, 0)) + 1
		for id: String in counts:
			entries.append({"id": id, "is_liquid": false, "have": int(counts[id]), "need": -1})
	elif known:
		if _is_alchemy_recipe(_selected_recipe) and _selected_recipe.has("liquid_input"):
			var liq: Dictionary = _selected_recipe.liquid_input
			var lid := String(liq.get("item_id", ""))
			var lneed := float(liq.get("units", 0.0))
			var lhave := inventory.get_total_container_content(lid) if inventory != null else 0.0
			entries.append({"id": lid, "is_liquid": true, "have": lhave, "need": lneed})
		var amounts := {}
		var needed := {}
		for ingredient in _selected_recipe.get("inputs", []):
			var id := String(ingredient.item_id)
			amounts[id] = 0
			needed[id] = int(ingredient.count)
		if inventory != null:
			for stack in inventory.stacks:
				if amounts.has(stack.item_id) and not stack.has_instance_data():
					amounts[stack.item_id] += stack.count
		for id: String in amounts:
			entries.append({"id": id, "is_liquid": false, "have": int(amounts[id]), "need": int(needed[id])})
	var i := 0
	for entry: Dictionary in entries:
		var id := String(entry["id"])
		var is_liq := bool(entry["is_liquid"])
		var chip: HBoxContainer
		if i < _input_row.get_child_count():
			chip = _input_row.get_child(i)
		else:
			chip = HBoxContainer.new()
			chip.mouse_filter = Control.MOUSE_FILTER_STOP
			_input_row.add_child(chip)
			var ic := Workshop.icon(chip, null, 28)
			ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
			var lb := Workshop.label(chip, "", 16, _UIPanelStyle.CREAM)
			lb.mouse_filter = Control.MOUSE_FILTER_IGNORE
			chip.mouse_entered.connect(func():
				_set_item_hover(
					String(chip.get_meta("item_id", "")),
					int(chip.get_meta("have", -1)),
					int(chip.get_meta("need", -1)),
					chip,
					String(chip.get_meta("note", ""))
				)
			)
			chip.mouse_exited.connect(func(): _on_item_hover_exited(chip))
		var icon := chip.get_child(0) as TextureRect
		var label := chip.get_child(1) as Label
		icon.texture = Icons.get_icon(id)
		chip.tooltip_text = ""
		chip.set_meta("item_id", id)
		if is_liq:
			var lhave := float(entry["have"])
			var lneed := float(entry["need"])
			chip.set_meta("have", -1)
			chip.set_meta("need", -1)
			chip.set_meta("note", "容器内液体：%s / %s（持有 / 所需）" % [ItemInstance.format_units(lhave), ItemInstance.format_units(lneed)])
			label.text = "%s/%s" % [ItemInstance.format_units(lhave), ItemInstance.format_units(lneed)]
		else:
			var ihave := int(entry["have"])
			var ineed := int(entry["need"])
			chip.set_meta("have", ihave)
			chip.set_meta("need", ineed)
			chip.set_meta("note", "")
			if ineed >= 0:
				label.text = "%d/%d" % [ihave, ineed]
			else:
				label.text = "×%d" % ihave
		if _hovered_control == chip:
			if _hovered_item_id != id:
				_clear_item_hover()
			else:
				_hovered_have = int(chip.get_meta("have", -1))
				_hovered_need = int(chip.get_meta("need", -1))
				_hovered_extra_note = String(chip.get_meta("note", ""))
		i += 1
	while _input_row.get_child_count() > i:
		var unused := _input_row.get_child(i)
		if _hovered_control == unused:
			_clear_item_hover()
		_input_row.remove_child(unused)
		unused.queue_free()
	_refresh_mix_preview()


func _format_item_units_list(units_dict: Dictionary) -> String:
	var parts: PackedStringArray = []
	var keys := units_dict.keys()
	keys.sort()
	for k in keys:
		var iid := String(k)
		var amt := float(units_dict.get(k, 0.0))
		if amt <= 0.0001:
			continue
		var def := ItemDatabase.get_item(iid)
		var label := def.display_name if def != null else iid
		parts.append("%s ×%s" % [label, ItemInstance.format_units(amt)])
	return "、".join(parts)


func _refresh_mix_preview() -> void:
	if _mix_preview_panel == null:
		return
	var has_active := not _active_inputs.is_empty()
	if has_active:
		_mix_preview_panel.visible = true
		var plan_valid := bool(_active_plan.get("valid", false))
		var leftovers: Dictionary = _active_plan.get("leftovers", {})
		if plan_valid:
			var matches: Array = _active_plan.get("matches", [])
			var total_out := float(_active_plan.get("total_output_units", 0.0))
			var rx_parts: PackedStringArray = []
			for m in matches:
				var oid := String(m.get("output_id", ""))
				var ounits := float(m.get("output_units", 0.0))
				var odef := ItemDatabase.get_item(oid)
				var known_out := RecipeUnlockManager.is_product_known(oid) and odef != null
				var oname := odef.display_name if known_out else "未知药液"
				rx_parts.append("%s ×%s" % [oname, ItemInstance.format_units(ounits)])
			_mix_preview_breakdown_lbl.text = "反应：%s（共 %s 份）" % [" + ".join(rx_parts), ItemInstance.format_units(total_out)]
			if leftovers.is_empty():
				_mix_preview_leftover_lbl.visible = false
				_mix_preview_leftover_lbl.text = ""
			else:
				_mix_preview_leftover_lbl.visible = true
				_mix_preview_leftover_lbl.text = "未反应余料：%s" % _format_item_units_list(leftovers)

			var expected_effects: Dictionary = _active_plan.get("expected_effects", {})
			var pred_name := LiquidNamer.name_for_effects(expected_effects)
			if _mix_preview_bottle_row != null:
				_mix_preview_bottle_row.visible = true
				_mix_preview_bottle_icon.texture = Icons.get_dynamic_bottle_icon(expected_effects, clampf(total_out / 3.0, 0.25, 1.0), false)
				_mix_preview_name_lbl.text = "%s · %s 份" % [pred_name, ItemInstance.format_units(total_out)]
			var entries := ItemInstance.describe_component_entries(expected_effects)
			var prop_data := {
				"title": "预期浓度（共 %s 份）" % ItemInstance.format_units(total_out),
				"entries": entries,
			}
			var has_bars := _UIPanelStyle.populate_property_bars(_mix_preview_props_rows, _mix_preview_props_title_lbl, prop_data, true)
			_mix_preview_props_title_lbl.visible = has_bars
			_mix_preview_props_rows.visible = has_bars

			var total_work := float(_active_plan.get("total_work", 0.0))
			var total_batches := float(_active_plan.get("total_batches", 0.0))
			var saved_ratio := float(_active_plan.get("time_saved_ratio", 0.0))
			_mix_preview_effort_lbl.visible = true
			if saved_ratio > 0.01:
				_mix_preview_effort_lbl.text = "预计研磨量：%d（%.2f 批，多批混捣省时 %d%%）" % [roundi(total_work), total_batches, roundi(saved_ratio * 100.0)]
				_mix_preview_effort_lbl.add_theme_color_override("font_color", _UIPanelStyle.GOLD)
			else:
				_mix_preview_effort_lbl.text = "预计研磨量：%d（%.2f 批）" % [roundi(total_work), total_batches]
				_mix_preview_effort_lbl.add_theme_color_override("font_color", _UIPanelStyle.MUTED)
		else:
			if _mix_preview_bottle_row != null:
				_mix_preview_bottle_row.visible = false
			_mix_preview_breakdown_lbl.text = "当前投料尚无已知反应"
			if leftovers.is_empty():
				var raw_units: Dictionary = {}
				for inst in _active_inputs:
					if inst != null and not inst.item_id.is_empty() and inst.durability > 0.001:
						raw_units[inst.item_id] = float(raw_units.get(inst.item_id, 0.0)) + (inst.durability / 100.0)
				leftovers = raw_units
			_mix_preview_leftover_lbl.visible = not leftovers.is_empty()
			_mix_preview_leftover_lbl.text = ("未反应余料：%s" % _format_item_units_list(leftovers)) if not leftovers.is_empty() else ""
			_UIPanelStyle.populate_property_bars(_mix_preview_props_rows, _mix_preview_props_title_lbl, {}, true)
			_mix_preview_props_title_lbl.visible = false
			_mix_preview_props_rows.visible = false
			_mix_preview_effort_lbl.visible = false
			_mix_preview_effort_lbl.text = ""
		return

	var known := not _mystery_mode and not _selected_recipe.is_empty()
	if not known:
		_mix_preview_panel.visible = false
		return

	_mix_preview_panel.visible = true
	var out_id := String(_selected_recipe.get("output_id", ""))
	var out_units := float(_selected_recipe.get("output_units", 1.0))
	var out_def := ItemDatabase.get_item(out_id)
	var out_name := out_def.display_name if out_def != null else out_id
	var is_alchemy := _is_alchemy_recipe(_selected_recipe)
	_mix_preview_breakdown_lbl.text = ("%s：%s ×%s" % ["精炼产物" if is_alchemy else "预期产物", out_name, ItemInstance.format_units(out_units)])
	_mix_preview_leftover_lbl.visible = false
	_mix_preview_leftover_lbl.text = ""

	var single_effects := _compute_expected_effects({out_id: out_units}, out_units)
	var single_pred_name := LiquidNamer.name_for_effects(single_effects)
	if _mix_preview_bottle_row != null:
		_mix_preview_bottle_row.visible = true
		_mix_preview_bottle_icon.texture = Icons.get_dynamic_bottle_icon(single_effects, clampf(out_units / 3.0, 0.25, 1.0), false)
		_mix_preview_name_lbl.text = "%s · %s 份" % [single_pred_name, ItemInstance.format_units(out_units)]
	var entries := ItemInstance.describe_component_entries(single_effects)
	var prop_data := {
		"title": "预期浓度（共 %s 份）" % ItemInstance.format_units(out_units),
		"entries": entries,
	}
	var has_bars := _UIPanelStyle.populate_property_bars(_mix_preview_props_rows, _mix_preview_props_title_lbl, prop_data, true)
	_mix_preview_props_title_lbl.visible = has_bars
	_mix_preview_props_rows.visible = has_bars

	_mix_preview_effort_lbl.visible = true
	_mix_preview_effort_lbl.add_theme_color_override("font_color", _UIPanelStyle.MUTED)
	if is_alchemy:
		_mix_preview_effort_lbl.text = "炼药台精炼 · 消耗耐久 %s" % ItemInstance.format_units(REFINEMENT_WEAR)
	else:
		var work_req := maxf(20.0, float(_selected_recipe.get("work_required", 100.0)))
		_mix_preview_effort_lbl.text = "预计研磨量：%d（1.00 批）" % roundi(work_req)

func _refresh_ui() -> void:
	_inventory_dirty = false
	if inventory == null:
		return
	var browse := _mode == "browse"
	var station := _mode == "station"
	_refresh_mortar_tools()
	if _browse_bar != null:
		_browse_bar.visible = browse
	if _store_box != null:
		_store_box.visible = (not browse) and (not embedded_mode)
	if _embedded_bowl_bar != null:
		_embedded_bowl_bar.visible = (not browse) and embedded_mode
	var durability := 0.0 if browse else (_station_durability if station else (_mortar_tool.durability if _mortar_tool != null else 0.0))
	_mode_icon.texture = Icons.get_symbol("station" if station else "mortar")
	var mode_hint := "炼药台。可捣药或精炼，碗内产物留存在台上。"
	if browse:
		mode_hint = "捣药配方浏览。需要木碗或晶石研钵才能捣药（点击下方按钮前往制作木碗）。"
	elif not station:
		var tool_def := _mortar_tool.get_def() if _mortar_tool != null else null
		mode_hint = "便携捣药 · %s。研磨消耗工具耐久，产物留在此工具中。" % (tool_def.display_name if tool_def != null else "研钵")
	_hint(_mode_icon, mode_hint + ("" if browse else "\n研磨效率 %d%%" % roundi(_get_active_efficiency() * 100.0)))
	_durability_meter.value = durability
	var condition := "当前无捣药工具。" if browse else "耐久 %d%%。耗尽后无法继续捣药。" % roundi(durability)
	_hint(_durability_icon, condition)
	_hint(_durability_meter, condition)
	_refresh_recipe_preview()
	var bowl := _get_active_bowl_contents()
	var used := _get_bowl_total_units()
	var cap := _get_active_bowl_capacity()
	var fill := "<0.01" if used > 0.0 and used < 0.01 else String.num(used, 2)
	_bowl_status_lbl.text = "%s / %s" % [fill, String.num(cap, 2)]
	var parts: PackedStringArray = []
	for id: String in bowl:
		if float(bowl[id]) <= 0.0: continue
		var item := Mix.substance(id)
		if item != null and id.begins_with(Mix.PROFILE):
			parts.append("%s ×%s" % [LiquidNamer.name_for_effects(item.effects), ItemInstance.format_units(float(bowl[id]))])
			continue
		var known := item != null and RecipeUnlockManager.is_product_known(id)
		parts.append("%s ×%s" % [item.display_name if known else "未知药液", ItemInstance.format_units(float(bowl[id]))])
	var bowl_tooltip := "碗内用量 / 容量。%s / %s\n%s" % [ItemInstance.format_units(used),
		ItemInstance.format_units(cap), "空碗" if parts.is_empty() else "、".join(parts)]
	_hint(_bowl_status_lbl, bowl_tooltip)
	if _embedded_bowl_status_lbl != null:
		_embedded_bowl_status_lbl.text = "%s / %s" % [fill, String.num(cap, 2)]
		_hint(_embedded_bowl_status_lbl, bowl_tooltip)
	if _embedded_bowl_hint_lbl != null:
		_embedded_bowl_hint_lbl.text = "拖放碗到左侧容器可分装" if parts.is_empty() else ("、".join(parts) + " · 拖至左侧容器分装")
	if _embedded_empty_btn != null:
		_action_state(_embedded_empty_btn, "倒空碗内所有产物", "碗内没有产物。" if used <= 0.0 else "")
	_progress_bar.value = _progress
	_hint(_progress_bar, "研磨进度 %d%%" % roundi(_progress))

	var broken := browse or durability <= 0.001 or (not station and not inventory.owns_instance(_mortar_tool))
	var is_alchemy_selected := not _mystery_mode and not _selected_recipe.is_empty() and _is_alchemy_recipe(_selected_recipe)
	var reason := ""
	var start_desc := "按配方投入原料并开始捣药"
	var stage_hint := "选择配方开始捣药，或从背包拖入原料。按住药杵向下敲击，或在碗底左右研磨。"
	if is_alchemy_selected:
		var out_item := ItemDatabase.get_item(String(_selected_recipe.get("output_id", "")))
		var title := out_item.display_name if out_item != null else String(_selected_recipe.get("name", ""))
		start_desc = "精炼 %s（消耗炼药台 %s 点耐久）" % [title, ItemInstance.format_units(REFINEMENT_WEAR)]
		var liq: Dictionary = _selected_recipe.get("liquid_input", {})
		var input_id := String(liq.get("item_id", ""))
		var input_item := ItemDatabase.get_item(input_id)
		var input_name := input_item.display_name if input_item != null else input_id
		var liquid_have := inventory.get_total_container_content(input_id)
		var liquid_need := float(liq.get("units", 0.0))
		var solid_inputs: Array = _selected_recipe.get("inputs", [])
		if not station: reason = "需要炼药台才能精炼该配方"
		elif _network_refining: reason = "正在等待主机确认精炼。"
		elif _is_grinding or not _active_inputs.is_empty(): reason = "正在研磨，取回余料后可精炼。"
		elif not _station_available(): reason = "炼药台已不可用。"
		elif _station_durability < REFINEMENT_WEAR: reason = "炼药台耐久不足。"
		elif liquid_have < liquid_need: reason = "容器中的%s不足。" % input_name
		elif not inventory.has_ingredients(solid_inputs): reason = "背包中的固体原料不足。"
		elif not _refine_batch_fits(_plan_refinement(_selected_recipe)): reason = "研钵空间不足，请先分装。"
		stage_hint = "需要炼药台才能精炼该配方。" if not station else "点击开始按钮直接精炼该药剂（消耗容器中的液体与背包固体原料）。"
	else:
		if browse: reason = "需要木碗或晶石研钵才能捣药（点击下方按钮前往制作木碗）"
		elif broken: reason = "炼药台已不可用。" if station else "便携工具已损坏或不在背包中。"
		elif _is_grinding or not _active_inputs.is_empty(): reason = "碗中已有原料，拖动药杵继续研磨。"
		elif _selected_recipe.is_empty(): reason = "请选择已知配方，或直接拖入原料。"
		elif not inventory.has_ingredients(_selected_recipe.inputs): reason = "背包中缺少可直接用于该配方的原料。"
		if broken: stage_hint = reason
		elif _is_grinding and _active_recipe.is_empty(): stage_hint = "这组原料尚未产生反应。可以继续投入原料，或取回余料。"
		elif used >= cap: stage_hint = "碗已满。先分装或倒空，再继续研磨。"
		elif _is_grinding: stage_hint = "按住药杵向下敲击，或在碗底左右研磨。"
	_action_state(_start_btn, start_desc, reason)
	_action_state(_stop_btn, "停止研磨并取回剩余原料", "碗中没有待取回的原料。" if _active_inputs.is_empty() else "")
	_hint(_stage_input, stage_hint)

	_refresh_recipients()
	_action_state(_empty_bowl_btn, "倒空碗内所有产物", "碗内没有产物。" if used <= 0.0 else "")
	_update_3d_bowl_visuals()

func _refresh_mortar_tools() -> void:
	if _tool_opt == null:
		return
	if _mode != "portable" or inventory == null:
		_tool_refs.clear()
		_tool_opt.clear()
		_tool_opt.visible = false
		return
	var tools := inventory.get_mortar_tools()
	if tools != _tool_refs:
		_tool_opt.clear()
		_tool_refs.assign(tools)
		for tool_inst in _tool_refs:
			_tool_opt.add_icon_item(Icons.get_icon_for_instance(tool_inst), "")
	for i in _tool_refs.size():
		var tool_inst := _tool_refs[i]
		var def := tool_inst.get_def()
		var title := def.display_name if def != null else tool_inst.item_id
		var dur_pct := roundi(tool_inst.durability)
		var label := ""
		if def != null and def.is_container:
			label = "%s (%d%% | %.1f/%.1f)" % [title, dur_pct, tool_inst.get_contents_total_units(), tool_inst.get_channel_capacity()]
		else:
			label = "%s (%d%%)" % [title, dur_pct]
		if _tool_opt.get_item_text(i) != label:
			_tool_opt.set_item_text(i, label)
	var sel_idx := _tool_refs.find(_mortar_tool)
	if sel_idx < 0 and not _tool_refs.is_empty():
		sel_idx = 0
		_mortar_tool = _tool_refs[0]
	if sel_idx >= 0 and _tool_opt.selected != sel_idx:
		_tool_opt.select(sel_idx)
	_tool_opt.visible = _tool_refs.size() > 1
	_hint(_tool_opt, "切换当前使用的便携捣药工具。")

func _on_mortar_tool_selected(index: int) -> void:
	if _mode != "portable" or index < 0 or index >= _tool_refs.size():
		return
	var next_tool := _tool_refs[index]
	if next_tool == _mortar_tool:
		return
	if _is_grinding or not _active_inputs.is_empty():
		_stop_and_return_active_inputs(true)
	_pestle_grabbed = false
	_progress = 0.0
	_progress_base = 0.0
	_plan_pct_done = 0.0
	_produced_this_batch = 0.0
	_produced_mix_this_batch.clear()
	_active_plan = {}
	_mortar_tool = next_tool
	_reset_pestle_pos()
	_rebuild_recipe_list()
	_refresh_ui()

func _refresh_recipients() -> void:
	var choices := inventory.get_containers(true)
	if _is_dual_container_tool():
		choices.erase(_mortar_tool)
	if choices != _container_refs:
		var previous: ItemInstance
		if _container_opt.selected >= 0 and _container_opt.selected < _container_refs.size():
			previous = _container_refs[_container_opt.selected]
		_container_opt.clear()
		_container_refs.assign(choices)
		for vessel in choices:
			_container_opt.add_icon_item(Icons.get_icon_for_instance(vessel), "")
		if previous != null and choices.has(previous):
			_container_opt.select(choices.find(previous))
	for i in _container_refs.size():
		var vessel := _container_refs[i]
		var def := vessel.get_def()
		var title := def.display_name if def != null else vessel.item_id
		if vessel == inventory.main_hand_item:
			title += "（主手）"
		var caption := "%s · %s/%s · %s" % [title, ItemInstance.format_units(vessel.get_contents_total_units()),
			ItemInstance.format_units(vessel.get_container_capacity()), vessel.get_contents_summary()]
		if _container_opt.get_item_text(i) != caption:
			_container_opt.set_item_text(i, caption)
	_update_recipient(_container_opt.selected)

func _update_recipient(index: int) -> void:
	var target: ItemInstance = _container_refs[index] if index >= 0 and index < _container_refs.size() else null
	var caption := "背包里没有可用于分装的容器。"
	if target != null: caption = _container_opt.get_item_text(index)
	_container_opt.text = ""
	_container_opt.icon = Icons.get_symbol("container") if target == null else Icons.get_icon_for_instance(target)
	_action_state(_container_opt, "选择分装容器。 " + caption, "可制作木碗或药瓶。" if target == null else "")
	var reason := ""
	if _get_bowl_total_units() <= 0.0: reason = "碗内没有产物。"
	elif target == null: reason = caption
	elif target.get_contents_total_units() >= target.get_container_capacity(): reason = "所选容器已满，请更换容器。"
	elif _mode == "station" and inventory.get_free_carry_mass() <= 0.0 and ItemInstance.substance_mass(_get_active_bowl_contents()) > 0.0: reason = "背包负重已满。"
	_action_state(_store_btn, "将碗内产物分装到所选容器", reason)

func _on_start_grinding() -> void:
	if not _selected_recipe.is_empty() and _is_alchemy_recipe(_selected_recipe):
		_on_alchemy_refine(_selected_recipe)
		return
	if _mode == "browse":
		return
	if _mode == "station" and _network_refining:
		return
	if _is_grinding or not _active_inputs.is_empty() or _selected_recipe.is_empty() or inventory == null:
		return
	if _mode == "station" and not _station_available():
		return
	if _mode == "portable" and (_mortar_tool == null or _mortar_tool.durability <= 0.001 or not inventory.owns_instance(_mortar_tool)):
		return
	if not RecipeUnlockManager.is_unlocked(_selected_recipe.id):
		return
	var inputs: Array = _selected_recipe.get("inputs", [])
	_active_inputs = inventory.take_ingredients(inputs)
	if _active_inputs.is_empty():
		return

	_is_grinding = true
	_progress = 0.0
	_progress_base = 0.0
	_plan_pct_done = 0.0
	_produced_this_batch = 0.0
	_produced_mix_this_batch.clear()
	_spawn_3d_ingredients_for_recipe(_selected_recipe)
	_evaluate_active_inputs_recipe()
	_rebuild_recipe_list()
	_refresh_ui()

func _return_surviving_active_inputs() -> int:
	_clear_item_hover()
	var returned := 0
	var displaced: Array[ItemInstance] = []
	var inputs := _active_inputs.duplicate()
	_active_inputs.clear()
	for inst: ItemInstance in inputs:
		if inst.durability > 0.001:
			if inventory.add_instance(inst):
				returned += 1
			else:
				displaced.append(inst)
	if not displaced.is_empty():
		inventory.items_auto_ejected.emit(displaced)
		status_message.emit("负重已满，未能收回的原料已落在身旁。")
	return returned

func _stop_and_return_active_inputs(silent: bool = false) -> void:
	_flush_grinding_update()
	var was_grinding := _is_grinding
	var out_id := String(_active_recipe.get("output_id", ""))
	var was_locked := _active_recipe_is_locked
	var returned := _return_surviving_active_inputs()
	_is_grinding = false
	_pestle_grabbed = false
	_mystery_mode = false
	_active_recipe = {}
	_active_plan = {}
	_active_recipe_is_locked = false
	_progress_base = 0.0
	_plan_pct_done = 0.0
	_produced_mix_this_batch.clear()
	_clear_3d_ingredients()
	if not silent and was_grinding:
		var odef := ItemDatabase.get_item(out_id) if not out_id.is_empty() else null
		var oname := "未知药液" if (was_locked or (not out_id.is_empty() and not RecipeUnlockManager.is_product_known(out_id))) else (odef.display_name if odef != null else out_id)
		if _produced_this_batch > 0.001:
			status_message.emit("已停止捣药！碗内已保留 %.2f 份 %s，%d 份剩余原料已按当前耐久退回背包。" % [_produced_this_batch, oname, returned])
		else:
			status_message.emit("已停止捣药，%d 份原料已退回背包。" % returned)
		_rebuild_recipe_list()
		_refresh_ui()

func _on_alchemy_refine(ar: Dictionary) -> void:
	if _mode != "station" or _is_grinding or _network_refining or inventory == null \
			or not _station_available() or _station_durability < REFINEMENT_WEAR \
			or not RecipeUnlockManager.is_unlocked(ar.id):
		return
	var batch := _plan_refinement(ar)
	if batch.is_empty():
		return
	if not _refine_batch_fits(batch):
		status_message.emit("研钵无法容纳整批精炼液，请先分装。")
		return
	var solid_inputs: Array = ar.get("inputs", [])
	var solids := inventory.take_ingredients(solid_inputs, false)
	if not solid_inputs.is_empty() and solids.is_empty():
		return
	var reserved := {}
	for vessel: ItemInstance in batch.draws:
		reserved[vessel] = vessel.take_sample(float(batch.draws[vessel]))
	var contents := _station_bowl_contents.duplicate()
	Mix.add(contents, batch.products, _get_active_bowl_capacity())
	_flush_grinding_update()
	var session := _station_session
	var replica := _is_station_replica()
	var station_position := _station.global_position
	var shared := _shared_station
	var complete := func(committed: bool) -> void:
		_network_refining = false
		if not committed:
			for item: ItemInstance in solids:
				if not inventory.add_instance(item):
					shared.get_parent().game.interaction_controller.spawn_physical_item(item, station_position)
			for vessel: ItemInstance in reserved:
				var mixture: Dictionary = reserved[vessel]
				if inventory.owns_instance(vessel):
					Mix.take(mixture, Mix.total(vessel.add_mixture(mixture)))
				while Mix.total(mixture) > 0.0:
					var bowl := ItemInstance.new("wood_bowl")
					bowl.contents = Mix.take(mixture, bowl.get_container_capacity())
					shared.get_parent().game.interaction_controller.spawn_physical_item(bowl, station_position)
			status_message.emit("精炼未完成，已退回原料。")
		elif session == _station_session:
			_station_bowl_contents = contents
			if replica:
				_station_session_wear += REFINEMENT_WEAR
			_sync_station_durability()
			mortar_sfx.emit("complete")
			if _station_durability <= 0.001:
				close_panel()
				closed.emit()
				status_message.emit("炼药台耐久耗尽，药剂已装入掉落的木碗。")
			else:
				_spawn_3d_fx(Vector3(0, 0.7, 0), Color(0.22, 1.0, 0.78), 14)
				status_message.emit("炼药台精炼完成！%.2f 份药剂已注入研钵。" % float(ar.output_units))
		inventory.inventory_changed.emit()
		_rebuild_recipe_list()
		_refresh_ui()
	if is_instance_valid(shared):
		_network_refining = true
		shared.refine_at_station(_station, _station_bowl_contents, contents, complete)
		if _network_refining:
			_rebuild_recipe_list()
			_refresh_ui()
	else:
		_station.apply_brewing_update(contents, REFINEMENT_WEAR, true)
		complete.call(true)

func _plan_refinement(ar: Dictionary) -> Dictionary:
	var input_id := String(ar.liquid_input.item_id)
	var remaining := float(ar.liquid_input.units)
	var draws := {}
	var products := {}
	for vessel in inventory.get_containers():
		var available := vessel.refinement_units(input_id)
		if available <= 0.0:
			continue
		var used := minf(remaining, available)
		var drawn := used / available * vessel.get_contents_total_units()
		draws[vessel] = drawn
		remaining -= used
		var extra := drawn - used
		if extra > 1e-12:
			var input := ItemDatabase.get_item(input_id)
			var residual := vessel.get_contents_unit_effects()
			for key in residual.keys():
				var dose := float(residual[key]) * drawn - float(input.effects.get(key, 0.0)) * used
				if absf(dose) < 1e-12:
					residual.erase(key)
				else:
					residual[key] = dose / extra
			var mass := vessel.get_contents_mass() * drawn / vessel.get_contents_total_units() - input.mass_kg * used
			Mix.add(products, Mix.solution(residual, extra, maxf(0.0, mass / extra)), INF)
		if remaining <= 0.0:
			break
	if remaining > 1e-12:
		return {}
	var out_id := String(ar["output_id"])
	var output_units := float(ar["output_units"])
	products[out_id] = float(products.get(out_id, 0.0)) + output_units
	return {"draws": draws, "products": products}

func _refine_batch_fits(batch: Dictionary) -> bool:
	if batch.is_empty():
		return false
	var candidate := _station_bowl_contents.duplicate()
	return Mix.add(candidate, batch.products, _get_active_bowl_capacity()) == batch.products

func _advance_grinding(delta_progress: float, is_pound: bool, dir_x: float = 0.0) -> void:
	if not _is_grinding or delta_progress <= 0.0:
		return
	if _active_inputs.is_empty():
		_clear_item_hover()
		_is_grinding = false
		_mystery_mode = false
		_active_recipe = {}
		_active_plan = {}
		_active_recipe_is_locked = false
		_clear_3d_ingredients()
		_rebuild_recipe_list()
		_refresh_ui()
		return

	if not bool(_active_plan.get("valid", false)):
		_evaluate_active_inputs_recipe()

	# Always agitate 3D ingredients and play feedback SFX/FX even when no recipe matches yet
	if not bool(_active_plan.get("valid", false)):
		_agitate_3d_ingredients(is_pound, dir_x)
		var neutral_col := Color(0.72, 0.76, 0.82)
		if is_pound:
			_impact_flash = 1.0
			mortar_sfx.emit("pound")
			_spawn_3d_fx(Vector3(_pestle_pos_3d.x, 0.45, 0.0), neutral_col, 6)
		elif _grind_sfx_cd <= 0.0:
			_grind_sfx_cd = 0.22
			mortar_sfx.emit("grind")
			_spawn_3d_fx(Vector3(_pestle_pos_3d.x, 0.38, 0.0), neutral_col, 3)
		return

	var eff := _get_active_efficiency()
	var work_req := maxf(20.0, float(_active_plan.get("total_work", 100.0)))
	var pct_gain := clampf((delta_progress * eff / work_req) * 100.0, 0.0, 100.0 - _plan_pct_done)
	if pct_gain <= 0.0001:
		return

	var total_consumed: Dictionary = _active_plan.get("total_consumed", {})
	var rem_units_by_id: Dictionary = {}
	for inst in _active_inputs:
		if inst != null and inst.durability > 0.001:
			rem_units_by_id[inst.item_id] = float(rem_units_by_id.get(inst.item_id, 0.0)) + (inst.durability / 100.0)

	var max_pct_from_inputs := 100.0
	for iid in total_consumed:
		var need_u := float(total_consumed[iid])
		if need_u <= 0.0001:
			continue
		var rem_u := float(rem_units_by_id.get(iid, 0.0))
		max_pct_from_inputs = minf(max_pct_from_inputs, (rem_u / need_u) * 100.0)

	if max_pct_from_inputs <= 0.0001:
		_return_surviving_active_inputs()
		_is_grinding = false
		_pestle_grabbed = false
		_active_plan = {}
		_clear_3d_ingredients()
		_evaluate_active_inputs_recipe()
		_rebuild_recipe_list()
		_refresh_ui()
		return

	var effective_pct_gain := minf(pct_gain, max_pct_from_inputs)
	if effective_pct_gain <= 0.0001:
		return

	if _mode == "portable" and (_mortar_tool == null or not inventory.owns_instance(_mortar_tool)):
		_stop_and_return_active_inputs()
		return

	var plan_outputs: Dictionary = _active_plan.get("outputs", {})
	var total_plan_out := float(_active_plan.get("total_output_units", 0.0))
	if total_plan_out <= 0.0 or plan_outputs.is_empty():
		return

	var step_outputs: Dictionary = {}
	var desired_total := 0.0
	for oid in plan_outputs:
		var amt := float(plan_outputs[oid]) * (effective_pct_gain / 100.0)
		if amt > 0.0:
			step_outputs[oid] = amt
			desired_total += amt
	if desired_total <= 0.0:
		return

	var accepted_dict := _mortar_tool.add_mixture(step_outputs) if _mode == "portable" else Mix.add(_get_active_bowl_contents(), step_outputs, _get_active_bowl_capacity())
	var accepted := Mix.total(accepted_dict)
	if accepted < desired_total - 1e-6:
		_overflow_flash = 1.0
	if accepted <= 0.0:
		_clear_item_hover()
		_hint(_stage_input, "碗已满。先分装或倒空，再继续研磨。")
		return
	effective_pct_gain = minf(effective_pct_gain, effective_pct_gain * (accepted / desired_total))

	# Drain matched ingredients smoothly from 100 -> 0 across the total batch work.
	for iid in total_consumed:
		var need_u := float(total_consumed[iid])
		if need_u <= 0.0001:
			continue
		var drain_dur := need_u * effective_pct_gain # (units * pct/100) * 100 durability/unit
		var matching_insts: Array[ItemInstance] = []
		var sum_dur := 0.0
		for inst in _active_inputs:
			if inst != null and inst.item_id == String(iid) and inst.durability > 0.001:
				matching_insts.append(inst)
				sum_dur += inst.durability
		if matching_insts.is_empty() or sum_dur <= 0.0001:
			continue
		var rem_plan_need_dur := need_u * maxf(0.0, 100.0 - _plan_pct_done)
		if rem_plan_need_dur >= sum_dur - 0.1:
			# All instances of this item are being consumed: drain proportionally so all shrink smoothly together.
			for inst in matching_insts:
				var share := drain_dur * (inst.durability / sum_dur)
				inst.durability = maxf(0.0, inst.durability - share)
		else:
			# Surplus unmatched instances exist (e.g. 2 crystal + 1 resin): drain lowest-durability first so surplus stays pristine.
			matching_insts.sort_custom(func(a: ItemInstance, b: ItemInstance): return a.durability < b.durability)
			var left_to_drain := drain_dur
			for inst in matching_insts:
				if left_to_drain <= 0.0001:
					break
				var take := minf(inst.durability, left_to_drain)
				inst.durability = maxf(0.0, inst.durability - take)
				left_to_drain -= take

	_plan_pct_done = minf(100.0, _plan_pct_done + effective_pct_gain)
	_progress = clampf(lerpf(_progress_base, 100.0, _plan_pct_done / 100.0), 0.0, 100.0)
	_produced_this_batch += accepted
	for oid in accepted_dict:
		_produced_mix_this_batch[oid] = float(_produced_mix_this_batch.get(oid, 0.0)) + float(accepted_dict[oid])

	var wear := float(_active_plan.get("total_wear", 8.0)) * (effective_pct_gain / 100.0)
	var broke := false
	if _mode == "station":
		_update_station(wear, true)
		if not visible:
			return
	elif _mortar_tool != null:
		broke = inventory.damage_instance(_mortar_tool, wear)

	_agitate_3d_ingredients(is_pound, dir_x)
	var fx_col := _blend_bowl_color(step_outputs)
	if fx_col.a <= 0.01:
		fx_col = Color.WHITE
	if is_pound:
		_impact_flash = 1.0
		mortar_sfx.emit("pound")
		_spawn_3d_fx(Vector3(_pestle_pos_3d.x, 0.45, 0.0), fx_col, 10)
	elif _grind_sfx_cd <= 0.0:
		_grind_sfx_cd = 0.22
		mortar_sfx.emit("grind")
		_spawn_3d_fx(Vector3(_pestle_pos_3d.x, 0.38, 0.0), fx_col, 4)

	if broke:
		var lost := _mortar_tool.get_contents_total_units()
		_mortar_tool.contents.clear()
		_return_surviving_active_inputs()
		_is_grinding = false
		_pestle_grabbed = false
		_mortar_tool = null
		_active_plan = {}
		_clear_3d_ingredients()
		_evaluate_active_inputs_recipe()
		status_message.emit("捣药具碎裂，洒落 %.2f 份内容物。已取出剩余原料。" % lost)
		_rebuild_recipe_list()
		_refresh_ui()
		return

	if _plan_pct_done >= 99.95:
		var completed_matches: Array = _active_plan.get("matches", []).duplicate()
		var produced_mix := _produced_mix_this_batch.duplicate()
		var total_produced := _produced_this_batch
		var was_locked := _active_recipe_is_locked
		_flush_grinding_update()
		var returned := _return_surviving_active_inputs()
		_progress = 100.0
		_plan_pct_done = 100.0
		_is_grinding = false
		_pestle_grabbed = false
		_active_plan = {}
		_clear_3d_ingredients()
		_evaluate_active_inputs_recipe()
		mortar_sfx.emit("complete")
		if produced_mix.size() <= 1:
			var single_out_id := String(produced_mix.keys()[0]) if not produced_mix.is_empty() else String(plan_outputs.keys()[0])
			var odef := ItemDatabase.get_item(single_out_id)
			var is_unknown := was_locked or not RecipeUnlockManager.is_product_known(single_out_id)
			var oname := "未知药液" if is_unknown else (odef.display_name if odef != null else single_out_id)
			var suffix := "，%d 份未参与反应的原料已退回背包" % returned if returned > 0 else ""
			status_message.emit("捣药完成！产出 %.2f 份 %s%s" % [total_produced, oname, suffix])
		else:
			var mix_parts: PackedStringArray = []
			for oid in produced_mix:
				var odef := ItemDatabase.get_item(String(oid))
				var is_unknown := not RecipeUnlockManager.is_product_known(String(oid))
				var oname := "未知药液" if is_unknown else (odef.display_name if odef != null else String(oid))
				mix_parts.append("%.2f 份 %s" % [float(produced_mix[oid]), oname])
			var suffix := "，%d 份余料已退回背包" % returned if returned > 0 else ""
			status_message.emit("自由混合捣药完成！产出 %s%s" % ["、".join(mix_parts), suffix])
		for m in completed_matches:
			var r: Dictionary = m["recipe"]
			var oid := String(m["output_id"])
			var amt := float(produced_mix.get(oid, float(m.get("output_units", 1.0))))
			craft_completed.emit(String(r["id"]), maxi(1, int(round(amt))), oid)
		_rebuild_recipe_list()
	_refresh_ui()

func _on_store_into_container() -> void:
	if _mode == "browse" or _container_refs.is_empty():
		return
	var sel := _container_opt.selected
	if sel < 0 or sel >= _container_refs.size():
		return
	var target := _container_refs[sel]
	var limit := _transfer_limit(target)
	_pour_dialog.choose_from("碗内液体", _get_active_bowl_capacity(), Mix.total(_get_active_bowl_contents()),
		target, limit, func(units: float): _store_portion(target, units))

func _transfer_limit(target: ItemInstance) -> float:
	var src := _get_active_bowl_contents()
	var available := Mix.total(src)
	if _mode == "station":
		# Portable tools already count their contents towards the carried mass.
		var mass := ItemInstance.substance_mass(src)
		if mass > 0.0:
			available *= clampf(inventory.get_free_carry_mass() / mass, 0.0, 1.0)
	return minf(available, target.get_container_capacity() - target.get_contents_total_units())

func _store_portion(target: ItemInstance, units: float) -> void:
	if _mode == "station" and _network_refining:
		return
	if (_mode == "station" and not _station_available()) or not inventory.owns_instance(target) or (_mode == "portable" and (target == _mortar_tool or not inventory.owns_instance(_mortar_tool))):
		return
	var src := _get_active_bowl_contents()
	units = minf(units, _transfer_limit(target))
	var moved := _mortar_tool.transfer_to(target, units) if _mode == "portable" else target.add_mixture(Mix.sample(src, units))
	if _mode == "station":
		Mix.take(src, Mix.total(moved))
	var tdef := target.get_def()
	var tname := tdef.display_name if tdef != null else target.item_id
	if moved.is_empty():
		status_message.emit("未能装入 %s，请检查容器空间与负重。" % tname)
	else:
		inventory.inventory_changed.emit()
		if _mode == "station":
			_update_station()
		status_message.emit("已装入 %s %.2f 份，研钵剩余 %.2f 份。" % [tname, Mix.total(moved), Mix.total(src)])
	_rebuild_recipe_list()
	_refresh_ui()

func _on_empty_bowl() -> void:
	if _mode == "browse" or (_mode == "station" and _network_refining):
		return
	_clear_item_hover()
	var src := _get_active_bowl_contents()
	src.clear()
	if _mode == "portable":
		_mortar_tool.empty_container()
		inventory.inventory_changed.emit()
	else:
		_update_station()
	status_message.emit("已倒空碗内所有内容物。")
	_rebuild_recipe_list()
	_refresh_ui()

func _ray_to_plane_z0(screen_pos: Vector2) -> Vector3:
	if _camera == null or _vp_container == null:
		return Vector3(0, 1.2, 0)
	var shrink := float(maxi(_vp_container.stretch_shrink, 1))
	var vp_pos := screen_pos / shrink
	var orig := _camera.project_ray_origin(vp_pos)
	var dir := _camera.project_ray_normal(vp_pos)
	if absf(dir.z) < 0.0001:
		return Vector3(clampf(orig.x, -0.88, 0.88), clampf(orig.y, 0.34, 2.15), 0.0)
	var t := (0.0 - orig.z) / dir.z
	var pt := orig + dir * t
	pt.x = clampf(pt.x, -0.88, 0.88)
	pt.y = clampf(pt.y, 0.34, 2.15)
	pt.z = 0.0
	return pt

func _on_viewport_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var mb := event as InputEventMouseButton
		if mb.pressed:
			_clear_item_hover()
			_pestle_grabbed = true
			_prev_mouse_pos = mb.position
			_pestle_target_3d = _ray_to_plane_z0(mb.position)
		else:
			_pestle_grabbed = false
	elif event is InputEventMouseMotion and _pestle_grabbed:
		var mm := event as InputEventMouseMotion
		var prev_x := _pestle_target_3d.x
		_pestle_target_3d = _ray_to_plane_z0(mm.position)
		var vel := mm.velocity
		var in_bowl := _pestle_target_3d.y <= 0.92 and absf(_pestle_target_3d.x) <= 0.85

		if _is_grinding:
			# 1. Downward Pound (下砸): fast downward velocity into the bowl (clearly fastest method)
			if in_bowl and vel.y > POUND_MIN_VEL_Y and _pound_cooldown <= 0.0:
				_pound_cooldown = POUND_COOLDOWN_SEC
				var chunk := clampf(vel.y * POUND_VEL_SCALE, POUND_MIN_CHUNK, POUND_MAX_CHUNK)
				_advance_grinding(chunk, true, 0.0)
			# 2. Horizontal Grind (推磨): steady side-to-side rubbing, rate-capped below downward pounding
			elif in_bowl and absf(vel.x) > 35.0 and _horiz_gain_budget > 0.001:
				var dx_px := absf(mm.position.x - _prev_mouse_pos.x)
				var raw_gain := dx_px * HORIZ_GRIND_PX_SCALE
				var gain := minf(raw_gain, _horiz_gain_budget)
				if gain > 0.001:
					_horiz_gain_budget = maxf(0.0, _horiz_gain_budget - gain)
					_advance_grinding(gain, false, signf(_pestle_target_3d.x - prev_x))
		_prev_mouse_pos = mm.position

func _blend_bowl_color(dict: Dictionary) -> Color:
	var total := 0.0
	var r := 0.0
	var g := 0.0
	var b := 0.0
	for cid in dict.keys():
		var amt := float(dict[cid])
		if amt <= 0.0:
			continue
		var def := Mix.substance(String(cid))
		var col := def.color if def != null else Color.WHITE
		r += col.r * amt
		g += col.g * amt
		b += col.b * amt
		total += amt
	if total <= 0.0:
		return Color(0.25, 0.30, 0.36, 0.0)
	return Color(r / total, g / total, b / total, 0.88)
