class_name BrewingMinigame
extends Control

const LiquidAmountDialog = preload("res://scripts/ui/liquid_amount_dialog.gd")
var _pour_dialog: LiquidAmountDialog

const Mix = preload("res://scripts/data/mixture.gd")
const Workshop = preload("res://scripts/ui/workshop_ui.gd")
const Icons = preload("res://scripts/ui/pixel_icons.gd")
const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")
const _InventoryGridWidget = preload("res://scripts/ui/inventory_grid_widget.gd")

const POUND_MIN_VEL_Y: float = 210.0
const POUND_COOLDOWN_SEC: float = 0.22
const POUND_VEL_SCALE: float = 0.022
const POUND_MIN_CHUNK: float = 10.0
const POUND_MAX_CHUNK: float = 22.0
const HORIZ_GRIND_PX_SCALE: float = 0.011
const HORIZ_GRIND_MAX_RATE: float = 13.0 # Progress/sec cap so rapid horizontal grinding never outpaces pounding

signal craft_completed(recipe_id: String, yield_count: int, output_id: String)
signal mortar_sfx(kind: String)
signal status_message(msg: String)
signal drop_requested(stack_index: int, count: int)
signal closed()

var inventory: Inventory
var persistent_base: PersistentBase
var warp_controller: WarpController = null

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
var _inv_grid_widget: Control
var _mode_icon: TextureRect
var _durability_meter: ProgressBar
var _durability_icon: TextureRect
var _recipe_list: VBoxContainer
var _alchemy_box: VBoxContainer
var _product_icon: TextureRect
var _recipe_title_lbl: Label
var _input_row: HBoxContainer
var _bowl_status_lbl: Label
var _progress_bar: ProgressBar
var _stage_input: Control
var _start_btn: Button
var _stop_btn: Button
var _store_box: HBoxContainer
var _container_opt: OptionButton
var _store_btn: Button
var _empty_bowl_btn: Button
var _overflow_icon: TextureRect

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
var _mystery_mode: bool = false
var _active_recipe_is_locked: bool = false
var _active_inputs: Array[ItemInstance] = []
var _network_refining := false
var _is_grinding: bool = false
var _progress: float = 0.0 # 0..100
var _produced_this_batch: float = 0.0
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
var _inventory_dirty := false

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build_ui()
	_pour_dialog = LiquidAmountDialog.new()
	add_child(_pour_dialog)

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

func _open_common() -> void:
	if _is_grinding or not _active_inputs.is_empty():
		_stop_and_return_active_inputs(true)
	_is_grinding = false
	_pestle_grabbed = false
	_mystery_mode = false
	_active_recipe = {}
	_active_recipe_is_locked = false
	_progress = 0.0
	_produced_this_batch = 0.0
	_impact_flash = 0.0
	_overflow_flash = 0.0
	_clear_3d_ingredients()
	var recipes := RecipeUnlockManager.get_unlocked_mortar_recipes()
	if (_selected_recipe.is_empty() or not RecipeUnlockManager.is_unlocked(String(_selected_recipe.get("id", "")))) and not recipes.is_empty():
		_selected_recipe = recipes[0]
	elif recipes.is_empty():
		_selected_recipe = {}
	_rebuild_recipe_list()
	_refresh_ui()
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
	_flush_grinding_update()
	if _is_grinding or not _active_inputs.is_empty():
		_stop_and_return_active_inputs(false)
	_is_grinding = false
	_pestle_grabbed = false
	_mystery_mode = false
	_active_recipe = {}
	_active_recipe_is_locked = false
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
			return maxf(0.10, def.mortar_efficiency)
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
	if not visible:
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

func _build_ui() -> void:
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	_main_frame = PanelContainer.new()
	_UIPanelStyle.frame(_main_frame)
	add_child(_main_frame)
	Workshop.fit_frame(self, _main_frame)
	var root_v := VBoxContainer.new()
	root_v.add_theme_constant_override("separation", 10)
	var inset := MarginContainer.new()
	inset.add_theme_constant_override("margin_left", 14)
	inset.add_theme_constant_override("margin_right", 14)
	inset.add_theme_constant_override("margin_top", 8)
	inset.add_theme_constant_override("margin_bottom", 10)
	_main_frame.add_child(inset)
	inset.add_child(root_v)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	root_v.add_child(header)
	_mode_icon = Workshop.icon(header, Icons.get_symbol("mortar"), 40, "炼药台")
	header.add_child(VSeparator.new())
	_durability_icon = Workshop.icon(header, Icons.get_symbol("shield"), 24, "耐久")
	_durability_meter = ProgressBar.new()
	_durability_meter.show_percentage = false
	_durability_meter.custom_minimum_size = Vector2(76, 8)
	_durability_meter.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(_durability_meter)
	header.add_spacer(false)
	var close_btn := Button.new()
	Workshop.action_button(close_btn, "close", "关闭（Esc）")
	close_btn.pressed.connect(func():
		close_panel()
		closed.emit()
	)
	header.add_child(close_btn)
	root_v.add_child(HSeparator.new())

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 12)
	root_v.add_child(body)
	var inv_strip_panel := PanelContainer.new()
	inv_strip_panel.custom_minimum_size = Vector2(108, 0)
	_UIPanelStyle.inset(inv_strip_panel)
	body.add_child(inv_strip_panel)
	var inv_strip_v := VBoxContainer.new()
	inv_strip_v.add_theme_constant_override("separation", 6)
	inv_strip_panel.add_child(inv_strip_v)
	Workshop.icon(inv_strip_v, Icons.get_symbol("bag"), 28, "背包。将一份原料拖到研钵中。")
	_inv_grid_widget = _InventoryGridWidget.new()
	_inv_grid_widget.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_inv_grid_widget.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_inv_grid_widget.configure(1, 68, _main_frame, false)
	_inv_grid_widget.item_dragged_outside.connect(func(stack_index: int, count: int):
		drop_requested.emit(stack_index, count)
	)
	_inv_grid_widget.item_dropped_at.connect(_on_grid_item_dropped_at)
	inv_strip_v.add_child(_inv_grid_widget)
	if inventory != null:
		_inv_grid_widget.setup(inventory, warp_controller)

	var left_panel := PanelContainer.new()
	left_panel.custom_minimum_size = Vector2(84, 0)
	_UIPanelStyle.inset(left_panel)
	body.add_child(left_panel)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left_panel.add_child(scroll)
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
	_product_icon = Workshop.icon(selected_row, Icons.get_symbol("mystery"), 40, "配方产物")
	_recipe_title_lbl = Workshop.label(selected_row, "", 22, _UIPanelStyle.CREAM)
	_recipe_title_lbl.clip_text = true
	_recipe_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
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

	var prog_row := HBoxContainer.new()
	prog_row.add_theme_constant_override("separation", 8)
	right_v.add_child(prog_row)
	_progress_bar = ProgressBar.new()
	_progress_bar.custom_minimum_size = Vector2(40, 22)
	_progress_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_progress_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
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

	right_v.add_child(HSeparator.new())
	_store_box = HBoxContainer.new()
	_store_box.add_theme_constant_override("separation", 8)
	right_v.add_child(_store_box)
	Workshop.icon(_store_box, Icons.get_symbol("capacity"), 24, "碗内用量 / 容量")
	_bowl_status_lbl = Workshop.label(_store_box, "", 17, _UIPanelStyle.MINT)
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
	var is_wood := (_mode == "portable" and _mortar_tool != null and (_mortar_tool.item_id == "wood_bowl" or _mortar_tool.item_id == "reinforced_bowl"))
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

func _on_grid_item_dropped_at(info: Dictionary, global_pos: Vector2) -> void:
	if inventory == null:
		return
	var over_bowl := (_vp_container != null and _vp_container.get_global_rect().has_point(global_pos)) \
		or (_stage_holder != null and _stage_holder.get_global_rect().has_point(global_pos))
	if not over_bowl:
		return
	if _mode == "station" and not _station_available():
		status_message.emit("炼药台已不可用。")
		return
	if _mode == "portable" and (_mortar_tool == null or _mortar_tool.durability <= 0.001 or not inventory.owns_instance(_mortar_tool)):
		status_message.emit("当前捣药工具已损坏，无法投入原料。")
		return

	var stack_idx := int(info.get("stack_index", -1))
	if stack_idx < 0 or stack_idx >= inventory.stacks.size():
		return
	var stack_inst := inventory.stacks[stack_idx]
	var def := stack_inst.get_def()
	if def == null or def.is_container or def.is_mortar_tool or def.category == "station" or not stack_inst.contents.is_empty() or not stack_inst.surface_channels.is_empty():
		status_message.emit("该物品不能作为原料投入捣药碗")
		return

	var was_empty := _active_inputs.is_empty()
	var taken := inventory.take_one_unit_from_stack(stack_idx)
	if taken == null:
		return
	_active_inputs.append(taken)
	_spawn_single_3d_ingredient(taken.item_id, _active_inputs.size() - 1)
	_is_grinding = true
	if was_empty:
		_progress = 0.0
		_produced_this_batch = 0.0
	_evaluate_active_inputs_recipe()
	_rebuild_recipe_list()
	_refresh_ui()

func _evaluate_active_inputs_recipe() -> void:
	if _active_inputs.is_empty():
		_mystery_mode = false
		_active_recipe = {}
		_active_recipe_is_locked = false
		return

	var present_ids: Dictionary = {}
	for inst in _active_inputs:
		if inst != null and not inst.item_id.is_empty():
			present_ids[inst.item_id] = true

	for r in ItemDatabase.get_mortar_recipes():
		var req_ids: Dictionary = {}
		for inp in r.get("inputs", []):
			req_ids[String(inp["item_id"])] = true
		if req_ids.size() == present_ids.size():
			var all_match := true
			for k in req_ids.keys():
				if not present_ids.has(k):
					all_match = false
					break
			if all_match:
				if RecipeUnlockManager.is_unlocked(String(r["id"])):
					_mystery_mode = false
					_active_recipe = r
					_selected_recipe = r
					_active_recipe_is_locked = false
				else:
					_mystery_mode = true
					_active_recipe = r
					_active_recipe_is_locked = true
				return

	_mystery_mode = true
	_active_recipe = {}
	_active_recipe_is_locked = false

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

func _rebuild_recipe_list() -> void:
	_clear_row(_recipe_list)
	for recipe in RecipeUnlockManager.get_unlocked_mortar_recipes():
		var selected: bool = not _mystery_mode and String(_selected_recipe.get("id", "")) == String(recipe.id)
		var product := ItemDatabase.get_item(String(recipe.output_id))
		var title := product.display_name if product != null else String(recipe.name)
		var button := Workshop.recipe_button(_recipe_list, String(recipe.output_id), title, selected)
		var hint := title + "。 " + String(recipe.get("description", ""))
		if inventory != null and not inventory.has_ingredients(recipe.inputs):
			hint += "\n背包中可直接使用的原料不足，可选择配方查看数量。"
		_action_state(button, hint, "先取回碗内余料，再更换配方。" if not _active_inputs.is_empty() else "")
		button.pressed.connect(func():
			_selected_recipe = recipe
			_rebuild_recipe_list()
			_refresh_ui()
		)

	if _mystery_mode:
		var mystery := Button.new()
		Workshop.action_button(mystery, "mystery", "未知配方。研磨已投入的原料，探索它们的反应。")
		_UIPanelStyle.symbol_button(mystery)
		mystery.disabled = true
		_recipe_list.add_child(mystery)

	_clear_row(_alchemy_box)
	_alchemy_box.visible = _mode == "station"
	if not _alchemy_box.visible:
		return
	_alchemy_box.add_child(HSeparator.new())
	Workshop.icon(_alchemy_box, Icons.get_symbol("station"), 28, "炼药台精炼。使用容器中的液体与所需原料炼制药剂。")
	for recipe in ItemDatabase.get_alchemy_recipes():
		if not RecipeUnlockManager.is_unlocked(recipe.id):
			continue
		var input_id := String(recipe.liquid_input.item_id)
		var input_name := ItemDatabase.get_item(input_id).display_name
		var liquid_have := inventory.get_total_container_content(input_id) if inventory != null else 0.0
		var solid_inputs: Array = recipe.get("inputs", [])
		var product := ItemDatabase.get_item(String(recipe.output_id))
		var title := product.display_name if product != null else String(recipe.name)
		var button := Workshop.recipe_button(_alchemy_box, String(recipe.output_id), title, false)
		var hint := "精炼%s。%s\n每批消耗炼药台 %s 点耐久。\n%s %s / %s（持有 / 所需）" % [
			title, String(recipe.get("description", "")), ItemInstance.format_units(REFINEMENT_WEAR), input_name, ItemInstance.format_units(liquid_have),
			ItemInstance.format_units(float(recipe.liquid_input.units))]
		for ingredient: Dictionary in solid_inputs:
			var item := ItemDatabase.get_item(String(ingredient.item_id))
			var held := inventory.get_item_count(ingredient.item_id) if inventory != null else 0
			hint += "\n%s %d / %d" % [item.display_name, held, ingredient.count]
		var reason := ""
		if _network_refining: reason = "正在等待主机确认精炼。"
		elif _is_grinding: reason = "正在研磨，取回余料后可精炼。"
		elif not _station_available(): reason = "炼药台已不可用。"
		elif _station_durability < REFINEMENT_WEAR: reason = "炼药台耐久不足。"
		elif liquid_have < float(recipe.liquid_input.units): reason = "容器中的%s不足。" % input_name
		elif inventory == null or not inventory.has_ingredients(solid_inputs): reason = "背包中的固体原料不足。"
		elif not _refine_batch_fits(_plan_refinement(recipe)): reason = "研钵空间不足，请先分装。"
		_action_state(button, hint, reason)
		button.pressed.connect(func(): _on_alchemy_refine(recipe))

func _refresh_recipe_preview() -> void:
	var known := not _mystery_mode and not _selected_recipe.is_empty()
	var product := ItemDatabase.get_item(String(_selected_recipe.output_id)) if known else null
	_product_icon.texture = Icons.get_icon(String(_selected_recipe.output_id)) if known else Icons.get_symbol("mystery")
	var title := product.display_name if product != null else "未知配方"
	var hint := title + "。 " + String(_selected_recipe.get("description", "")) if known else "未知配方。将背包中的原料拖入研钵，尝试不同的组合。"
	_recipe_title_lbl.text = title if known else ""
	_hint(_product_icon, hint)
	_hint(_recipe_title_lbl, hint)

	# Keep the hover targets stable as the pestle advances and refreshes the panel.
	var amounts := {}
	var needed := {}
	if not _active_inputs.is_empty():
		for ingredient in _active_inputs:
			amounts[ingredient.item_id] = int(amounts.get(ingredient.item_id, 0)) + 1
	elif known:
		for ingredient in _selected_recipe.inputs:
			var id := String(ingredient.item_id)
			amounts[id] = 0
			needed[id] = int(ingredient.count)
		for stack in inventory.stacks:
			if amounts.has(stack.item_id) and not stack.has_instance_data():
				amounts[stack.item_id] += stack.count
	var i := 0
	for id: String in amounts:
		var chip: HBoxContainer
		if i < _input_row.get_child_count():
			chip = _input_row.get_child(i)
		else:
			chip = HBoxContainer.new()
			_input_row.add_child(chip)
			Workshop.icon(chip, null, 28)
			Workshop.label(chip, "", 16, _UIPanelStyle.MUTED)
		var icon := chip.get_child(0) as TextureRect
		var label := chip.get_child(1) as Label
		icon.texture = Icons.get_icon(id)
		var item := ItemDatabase.get_item(id)
		var name_text := item.display_name if item != null else id
		if needed.has(id):
			label.text = "%d/%d" % [int(amounts[id]), int(needed[id])]
			_hint(chip, "%s。背包可用 %d 份，配方需要 %d 份。" % [name_text, int(amounts[id]), int(needed[id])])
		else:
			label.text = "×%d" % int(amounts[id])
			_hint(chip, "碗内原料。%s ×%d" % [name_text, int(amounts[id])])
		i += 1
	while _input_row.get_child_count() > i:
		var unused := _input_row.get_child(i)
		_input_row.remove_child(unused)
		unused.queue_free()

func _refresh_ui() -> void:
	_inventory_dirty = false
	if inventory == null:
		return
	var station := _mode == "station"
	var durability := _station_durability if station else (_mortar_tool.durability if _mortar_tool != null else 0.0)
	_mode_icon.texture = Icons.get_symbol("station" if station else "mortar")
	var mode_hint := "炼药台。可捣药或精炼，碗内产物留存在台上。"
	if not station:
		var tool_def := _mortar_tool.get_def() if _mortar_tool != null else null
		mode_hint = "便携捣药 · %s。研磨消耗工具耐久，产物留在此工具中。" % (tool_def.display_name if tool_def != null else "研钵")
	_hint(_mode_icon, mode_hint + "\n研磨效率 %d%%" % roundi(_get_active_efficiency() * 100.0))
	_durability_meter.value = durability
	var condition := "耐久 %d%%。耗尽后无法继续捣药。" % roundi(durability)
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
		var item := ItemDatabase.get_item(id)
		var known := RecipeUnlockManager.is_product_known(id) and item != null
		parts.append("%s ×%s" % [item.display_name if known else "未知药液", ItemInstance.format_units(float(bowl[id]))])
	_hint(_bowl_status_lbl, "碗内用量 / 容量。%s / %s\n%s" % [ItemInstance.format_units(used),
		ItemInstance.format_units(cap), "空碗" if parts.is_empty() else "、".join(parts)])
	_progress_bar.value = _progress
	_hint(_progress_bar, "研磨进度 %d%%" % roundi(_progress))

	var broken := durability <= 0.001 or (not station and not inventory.owns_instance(_mortar_tool))
	var reason := ""
	if broken: reason = "炼药台已不可用。" if station else "便携工具已损坏或不在背包中。"
	elif _is_grinding or not _active_inputs.is_empty(): reason = "碗中已有原料，拖动药杵继续研磨。"
	elif _selected_recipe.is_empty(): reason = "请选择已知配方，或直接拖入原料。"
	elif not inventory.has_ingredients(_selected_recipe.inputs): reason = "背包中缺少可直接用于该配方的原料。"
	_action_state(_start_btn, "按配方投入原料并开始捣药", reason)
	_action_state(_stop_btn, "停止研磨并取回剩余原料", "碗中没有待取回的原料。" if _active_inputs.is_empty() else "")
	var stage_hint := "选择配方开始捣药，或从背包拖入原料。按住药杵向下敲击，或在碗底左右研磨。"
	if broken: stage_hint = reason
	elif _is_grinding and _active_recipe.is_empty(): stage_hint = "这组原料尚未产生反应。可以继续投入原料，或取回余料。"
	elif used >= cap: stage_hint = "碗已满。先分装或倒空，再继续研磨。"
	elif _is_grinding: stage_hint = "按住药杵向下敲击，或在碗底左右研磨。"
	_hint(_stage_input, stage_hint)

	_refresh_recipients()
	_action_state(_empty_bowl_btn, "倒空碗内所有产物", "碗内没有产物。" if used <= 0.0 else "")
	_update_3d_bowl_visuals()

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
			_container_opt.add_icon_item(Icons.get_icon(vessel.item_id), "")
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
	_container_opt.icon = Icons.get_symbol("container") if target == null else Icons.get_icon(target.item_id)
	_action_state(_container_opt, "选择分装容器。 " + caption, "可制作木碗或药瓶。" if target == null else "")
	var reason := ""
	if _get_bowl_total_units() <= 0.0: reason = "碗内没有产物。"
	elif target == null: reason = caption
	elif target.get_contents_total_units() >= target.get_container_capacity(): reason = "所选容器已满，请更换容器。"
	elif _mode == "station" and inventory.get_free_carry_mass() <= 0.0 and ItemInstance.substance_mass(_get_active_bowl_contents()) > 0.0: reason = "背包负重已满。"
	_action_state(_store_btn, "将碗内产物分装到所选容器", reason)

func _on_start_grinding() -> void:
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
	_produced_this_batch = 0.0
	_spawn_3d_ingredients_for_recipe(_selected_recipe)
	_evaluate_active_inputs_recipe()
	_rebuild_recipe_list()
	_refresh_ui()

func _return_surviving_active_inputs() -> int:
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
	_active_recipe_is_locked = false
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
					Mix.transfer(mixture, vessel.contents, INF, vessel.get_container_capacity())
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
		var available := float(vessel.contents.get(input_id, 0.0))
		if available <= 0.0:
			continue
		var sample := Mix.sample(vessel.contents, minf(1.0, remaining / available) * vessel.get_contents_total_units())
		draws[vessel] = Mix.total(sample)
		remaining -= float(sample.get(input_id, 0.0))
		for id in sample:
			if id != input_id:
				products[id] = float(products.get(id, 0.0)) + float(sample[id])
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
		_is_grinding = false
		_mystery_mode = false
		_active_recipe = {}
		_active_recipe_is_locked = false
		_clear_3d_ingredients()
		_rebuild_recipe_list()
		_refresh_ui()
		return

	# Always agitate 3D ingredients and play feedback SFX/FX
	if _active_recipe.is_empty():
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
	var work_req := maxf(20.0, float(_active_recipe.get("work_required", 100.0)))
	var pct_gain := clampf((delta_progress * eff / work_req) * 100.0, 0.0, 100.0 - _progress)
	if pct_gain <= 0.0001:
		return

	var req_map: Dictionary = {}
	for inp in _active_recipe.get("inputs", []):
		req_map[String(inp["item_id"])] = float(maxi(int(inp.get("count", 1)), 1))

	var actual_map: Dictionary = {}
	for inst in _active_inputs:
		if inst != null:
			actual_map[inst.item_id] = float(actual_map.get(inst.item_id, 0.0)) + 1.0

	var max_pct_from_inputs := 100.0
	for inst in _active_inputs:
		if inst != null:
			var rate := float(req_map.get(inst.item_id, 1.0)) / maxf(1.0, float(actual_map.get(inst.item_id, 0.0)))
			max_pct_from_inputs = minf(max_pct_from_inputs, inst.durability / maxf(0.0001, rate))

	if max_pct_from_inputs <= 0.0001:
		_return_surviving_active_inputs()
		_is_grinding = false
		_pestle_grabbed = false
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
	var active_recipe_id := String(_active_recipe["id"])
	var out_id := String(_active_recipe["output_id"])
	var out_units := float(_active_recipe["output_units"])
	if out_units <= 0.0:
		return
	var produced := out_units * (effective_pct_gain / 100.0)
	var accepted := Mix.total(Mix.add(_get_active_bowl_contents(), {out_id: produced}, _get_active_bowl_capacity()))
	if accepted < produced:
		_overflow_flash = 1.0
	if accepted <= 0.0:
		_hint(_stage_input, "碗已满。先分装或倒空，再继续研磨。")
		return
	effective_pct_gain = minf(effective_pct_gain, 100.0 * accepted / out_units)
	for inst in _active_inputs:
		if inst != null:
			var rate := float(req_map.get(inst.item_id, 1.0)) / maxf(1.0, float(actual_map.get(inst.item_id, 0.0)))
			inst.durability = maxf(0.0, inst.durability - effective_pct_gain * rate)

	_progress = minf(100.0, _progress + effective_pct_gain)
	_produced_this_batch += accepted

	var wear := float(_active_recipe.get("bowl_wear", 8.0)) * (effective_pct_gain / 100.0)
	var broke := false
	if _mode == "station":
		_update_station(wear, true)
		if not visible:
			return
	elif _mortar_tool != null:
		broke = inventory.damage_instance(_mortar_tool, wear)

	_agitate_3d_ingredients(is_pound, dir_x)
	var odef := ItemDatabase.get_item(out_id)
	var fx_col := odef.color if odef != null else Color.WHITE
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
		_clear_3d_ingredients()
		_evaluate_active_inputs_recipe()
		status_message.emit("捣药具碎裂，洒落 %.2f 份内容物。已取出剩余原料。" % lost)
		_rebuild_recipe_list()
		_refresh_ui()
		return

	var any_depleted := false
	for inst in _active_inputs:
		if inst == null or inst.durability <= 0.001:
			any_depleted = true
			break

	var is_unknown := _active_recipe_is_locked or not RecipeUnlockManager.is_product_known(out_id)
	var oname := "未知药液" if is_unknown else (odef.display_name if odef != null else out_id)
	if _progress >= 99.95:
		_flush_grinding_update()
		_return_surviving_active_inputs()
		_progress = 100.0
		_is_grinding = false
		_pestle_grabbed = false
		_clear_3d_ingredients()
		_evaluate_active_inputs_recipe()
		mortar_sfx.emit("complete")
		status_message.emit("捣药完成！产出 %.2f 份 %s" % [_produced_this_batch, oname])
		craft_completed.emit(active_recipe_id, int(round(_produced_this_batch)), out_id)
		_rebuild_recipe_list()
	elif any_depleted:
		_flush_grinding_update()
		_return_surviving_active_inputs()
		_is_grinding = false
		_pestle_grabbed = false
		_clear_3d_ingredients()
		_evaluate_active_inputs_recipe()
		mortar_sfx.emit("complete")
		status_message.emit("原料耐久耗尽，捣药停止！已产出 %.2f 份 %s，剩余原料已退回背包" % [_produced_this_batch, oname])
		_rebuild_recipe_list()
	_refresh_ui()

func _on_store_into_container() -> void:
	if _container_refs.is_empty():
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
	var moved := Mix.transfer(src, target.contents, units, target.get_container_capacity())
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
	if _mode == "station" and _network_refining:
		return
	var src := _get_active_bowl_contents()
	src.clear()
	if _mode == "portable":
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
		var def := ItemDatabase.get_item(String(cid))
		var col := def.color if def != null else Color.WHITE
		r += col.r * amt
		g += col.g * amt
		b += col.b * amt
		total += amt
	if total <= 0.0:
		return Color(0.25, 0.30, 0.36, 0.0)
	return Color(r / total, g / total, b / total, 0.88)
