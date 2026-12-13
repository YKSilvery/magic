class_name CraftingMinigame
extends Control

const Workshop = preload("res://scripts/ui/workshop_ui.gd")
const Icons = preload("res://scripts/ui/pixel_icons.gd")
const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")
const _CraftChain = preload("res://scripts/systems/craft_chain_resolver.gd")

const WORKBENCH_PROXIMITY_RADIUS: float = 4.5
const WORKBENCH_CRAFT_WEAR: float = 20.0
const STRIKE_HINT := "按住左键或空格蓄力，在浅绿区松开落锤。\n越接近中心，成品耐久越高。"

signal item_crafted(item_id: String, count: int, durability: float)
signal workbench_broken(wb_pos: Vector3)
signal hammer_sfx()
signal switch_to_brewing_requested()
signal closed()

var inventory: Inventory
var player_node: Node3D = null
var embedded_mode: bool = false

var _main_frame: PanelContainer
var _backdrop_bands: Control
var _close_btn: Button
var _close_pad: Control
var _tab_strip: VBoxContainer
var _tab_craft_btn: Button
var _tab_brew_btn: Button
var _recipe_list: GridContainer
var _selected_station: PhysicalItem
var _station_check_time := 0.0
var _station_ids := PackedInt64Array()
var _workbench_icon: TextureRect
var _recipe_title_lbl: Label
var _start_btn: Button
var _blueprint_icon: TextureRect
var _stage_camera: Camera3D
var _ingredient_frame: StyleBox
var _timing_frame: StyleBox
var _ingredient_list: VBoxContainer
var _chain_note_lbl: Label
var _mass_icon: TextureRect
var _output_count_icon: TextureRect
var _bar_canvas: Control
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
var _vp_container: SubViewportContainer
var _viewport: SubViewport
var _scene_root: Node3D
var _anvil_root: Node3D
var _item_holder: Node3D
var _hammer_pivot: Node3D
var _fx_parent: Node3D
var _current_preview_id: String = ""

var _selected_recipe: Dictionary = {}
var _is_forging: bool = false
var _mouse_held: bool = false
var _is_charging: bool = false
var _charge_val: float = 0.0 # 0..1
var _charge_dir: float = 1.0
var _perfect_pos: float = 0.65 # random 0.24..0.84
var _hammer_angle: float = -0.25 # radians
var _strike_flash: float = 0.0
var _item_bounce: float = 0.0
var _last_result_text: String = ""
var _last_result_color: Color = Color.WHITE
var _last_cursor: float = -1.0
var _fx_sparks: Array[Dictionary] = [] # { "node": MeshInstance3D, "vel": Vector3, "life": float }

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_PASS if embedded_mode else Control.MOUSE_FILTER_STOP
	visible = false
	_build_ui()
	_apply_embedded_layout()

func set_embedded_mode(enabled: bool) -> void:
	embedded_mode = enabled
	if _main_frame != null:
		_apply_embedded_layout()

func _apply_embedded_layout() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_PASS if embedded_mode else Control.MOUSE_FILTER_STOP
	if _main_frame != null:
		if embedded_mode:
			_main_frame.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
		else:
			_UIPanelStyle.frame(_main_frame)
	if _backdrop_bands != null:
		_backdrop_bands.visible = not embedded_mode
	if _tab_strip != null:
		_tab_strip.visible = not embedded_mode
	if _close_btn != null:
		_close_btn.visible = not embedded_mode
	if _close_pad != null:
		_close_pad.visible = not embedded_mode
	_fit_main_frame()
	if not embedded_mode:
		_sync_tab_strip()

func _fit_main_frame() -> void:
	if _main_frame == null:
		return
	if embedded_mode:
		_main_frame.scale = Vector2.ONE
		_main_frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		return
	if size.x < 1.0 or size.y < 1.0:
		return
	_main_frame.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	var limit := Vector2(940, 490)
	var factor := clampf(minf(size.x / 1280.0, size.y / 720.0), 0.65, 3.0)
	_main_frame.scale = Vector2.ONE * factor
	var available := Vector2(minf(limit.x, size.x * 0.93 / factor), minf(limit.y, size.y * 0.89 / factor))
	_main_frame.size = available.floor()
	_main_frame.position = ((size - _main_frame.size * factor) * 0.5).round()

func setup(p_inv: Inventory, p_player: Node3D = null) -> void:
	if inventory != null and inventory != p_inv:
		if inventory.inventory_changed.is_connected(_on_inventory_changed):
			inventory.inventory_changed.disconnect(_on_inventory_changed)
	inventory = p_inv
	player_node = p_player
	if inventory != null and not inventory.inventory_changed.is_connected(_on_inventory_changed):
		inventory.inventory_changed.connect(_on_inventory_changed)

func _on_inventory_changed() -> void:
	if not visible:
		return
	if _recipe_list != null:
		_rebuild_recipe_list()
	if _start_btn != null:
		_refresh_ui()

func _nearby_stations() -> Array[PhysicalItem]:
	var nearby: Array[PhysicalItem] = []
	if not is_inside_tree() or not is_instance_valid(player_node) or not player_node.is_inside_tree():
		return nearby
	for station: PhysicalItem in get_tree().get_nodes_in_group("crafting_stations"):
		if station.is_claimed or station.is_queued_for_deletion() or station.durability <= 0.001:
			continue
		if station.global_position.distance_squared_to(player_node.global_position) <= WORKBENCH_PROXIMITY_RADIUS ** 2:
			nearby.append(station)
	return nearby

func find_nearby_workbench(minimum_tier: int = 1) -> PhysicalItem:
	var best: PhysicalItem
	var best_dist_sq := INF
	for station in _nearby_stations():
		if station.get_def().station_tier < minimum_tier:
			continue
		if station == _selected_station:
			return station
		var distance := station.global_position.distance_squared_to(player_node.global_position)
		if distance < best_dist_sq:
			best_dist_sq = distance
			best = station
	return best

func has_available_workbench(minimum_tier: int = 1) -> bool:
	return find_nearby_workbench(minimum_tier) != null

func _required_station_tier(recipe: Dictionary) -> int:
	return int(recipe.get("station_tier", 1 if recipe.get("requires_workbench", false) else 0))

func _required_station_name(recipe: Dictionary) -> String:
	return ItemDatabase.get_station_tier_name(_required_station_tier(recipe))

func _needs_station(recipe: Dictionary) -> bool:
	var tier := _required_station_tier(recipe)
	return tier > 0 and not has_available_workbench(tier)

func _available_station_tier() -> int:
	var best_tier := 0
	for station in _nearby_stations():
		var def := station.get_def()
		if def != null:
			best_tier = maxi(best_tier, def.station_tier)
	return best_tier

func _resolve_recipe(recipe: Dictionary) -> Dictionary:
	return _CraftChain.resolve(recipe, inventory, _available_station_tier(), true)

func _item_display_name(item_id: String) -> String:
	var def := ItemDatabase.get_item(item_id)
	return def.display_name if def != null else item_id

func _format_chain_summary(plan: Dictionary) -> String:
	var expanded_parts := PackedStringArray()
	for step in plan.get("expanded_steps", []):
		var sid := String(step.get("item_id", ""))
		var scnt := int(step.get("count", 0))
		if not sid.is_empty() and scnt > 0:
			expanded_parts.append("%s×%d" % [_item_display_name(sid), scnt])
	var consume_parts := PackedStringArray()
	for item in plan.get("consume_items", []):
		var cid := String(item.get("item_id", ""))
		var ccnt := int(item.get("count", 0))
		if not cid.is_empty() and ccnt > 0:
			consume_parts.append("%s×%d" % [_item_display_name(cid), ccnt])
	if expanded_parts.is_empty():
		return ""
	var text := "链式补齐：%s → 消耗：%s" % ["、".join(expanded_parts), "、".join(consume_parts)]
	var leftover_parts := PackedStringArray()
	for extra in plan.get("leftover_outputs", []):
		var lid := String(extra.get("item_id", ""))
		var lcnt := int(extra.get("count", 0))
		if not lid.is_empty() and lcnt > 0:
			leftover_parts.append("%s×%d" % [_item_display_name(lid), lcnt])
	if not leftover_parts.is_empty():
		text += "（余料：%s）" % "、".join(leftover_parts)
	return text

func open_panel(station: PhysicalItem = null) -> void:
	_selected_station = station
	_station_check_time = 0.0
	_is_forging = false
	_is_charging = false
	_mouse_held = false
	_charge_val = 0.0
	_hammer_angle = -0.25
	_strike_flash = 0.0
	_item_bounce = 0.0
	_last_cursor = -1.0
	_last_result_text = ""
	var recipes := RecipeUnlockManager.get_unlocked_craft_recipes()
	if (_selected_recipe.is_empty() or not RecipeUnlockManager.is_unlocked(String(_selected_recipe.get("id", "")))) and not recipes.is_empty():
		_selected_recipe = recipes[0]
	elif recipes.is_empty():
		_selected_recipe = {}
	_rebuild_recipe_list()
	_refresh_ui()
	_sync_tab_strip()
	visible = true
	_bar_canvas.queue_redraw()

func select_recipe_by_id(recipe_id: String) -> bool:
	if recipe_id.is_empty() or _is_forging:
		return false
	for r in RecipeUnlockManager.get_unlocked_craft_recipes():
		if String(r.get("id", "")) == recipe_id:
			_selected_recipe = r
			_last_cursor = -1.0
			_last_result_text = ""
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

func close_panel() -> void:
	_is_forging = false
	_is_charging = false
	_mouse_held = false
	_clear_item_hover()
	visible = false

var _console_input_blocked := false

func set_console_input_blocked(blocked: bool) -> void:
	_console_input_blocked = blocked
	if blocked and _is_charging:
		_is_charging = false
		_mouse_held = false
		_charge_val = 0.0
		_charge_dir = 1.0
		_hammer_angle = -0.25
		_bar_canvas.queue_redraw()

func _process(delta: float) -> void:
	if not visible:
		return
	_station_check_time -= delta
	if _station_check_time <= 0.0 and is_instance_valid(player_node):
		_station_check_time = 0.25
		var nearby := PackedInt64Array()
		for station in _nearby_stations():
			nearby.append(station.get_instance_id())
		if nearby != _station_ids:
			_station_ids = nearby
			_rebuild_recipe_list()
			_refresh_ui()
		else:
			_refresh_station_indicator()
	var dirty := false
	if _strike_flash > 0.0:
		_strike_flash = maxf(0.0, _strike_flash - delta * 2.5)
		if _strike_flash == 0.0:
			_sync_stage_visibility()
		dirty = true
	if _item_bounce > 0.0:
		_item_bounce = maxf(0.0, _item_bounce - delta * 4.0)

	# Rotate & bounce the 3D crafted item in preview mode
	if _item_holder != null and _item_holder.visible:
		_item_holder.rotation.y += delta * 0.55
		_item_holder.position.y = 0.62 + sin(_item_bounce * PI) * 0.28

	# Update 3D hammer rotation
	if _hammer_pivot != null:
		_hammer_pivot.rotation.z = lerpf(_hammer_pivot.rotation.z, _hammer_angle, minf(1.0, delta * 22.0))

	# Update 3D forging sparks with gravity
	for i in range(_fx_sparks.size() - 1, -1, -1):
		var sp := _fx_sparks[i]
		var n: Node3D = sp["node"]
		var vel: Vector3 = sp["vel"]
		vel.y -= 11.0 * delta
		sp["vel"] = vel
		sp["life"] = float(sp["life"]) - delta
		if is_instance_valid(n):
			n.position += vel * delta
		if float(sp["life"]) <= 0.0:
			if is_instance_valid(n):
				n.queue_free()
			_fx_sparks.remove_at(i)

	if _is_forging and not _console_input_blocked:
		var holding := _mouse_held or Input.is_key_pressed(KEY_SPACE)
		if holding:
			if not _is_charging:
				_is_charging = true
			_charge_val += _charge_dir * 0.85 * delta
			if _charge_val >= 1.0:
				_charge_val = 1.0
				_charge_dir = -1.0
			elif _charge_val <= 0.0:
				_charge_val = 0.0
				_charge_dir = 1.0
			_hammer_angle = lerpf(-0.25, -1.35, _charge_val)
			dirty = true
		elif _is_charging:
			_release_strike()
			dirty = true

	if dirty:
		_bar_canvas.queue_redraw()

	if not _unread_glow_overlays.is_empty():
		_unread_pulse_time += delta
		var pulse := 0.5 + 0.5 * sin(_unread_pulse_time * 4.0)
		var alpha := lerpf(0.62, 1.0, pulse)
		for rid in _unread_glow_overlays.keys():
			var overlay: Control = _unread_glow_overlays[rid]
			if is_instance_valid(overlay):
				overlay.modulate.a = alpha

	if _hovered_locked or not _hovered_item_id.is_empty():
		if not is_instance_valid(_hovered_control) or not _hovered_control.is_visible_in_tree() or not Rect2(Vector2.ZERO, _hovered_control.size).has_point(_hovered_control.get_local_mouse_position()):
			_clear_item_hover()
		else:
			_update_item_tooltip()

func _build_ui() -> void:
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	_main_frame = PanelContainer.new()
	var frame := _main_frame
	_UIPanelStyle.frame(frame)
	add_child(frame)
	_backdrop_bands = _UIPanelStyle.add_backdrop_bands(self, frame)
	resized.connect(_fit_main_frame)
	_fit_main_frame()
	_build_side_tabs()
	resized.connect(_sync_tab_strip)
	frame.item_rect_changed.connect(_sync_tab_strip)
	var root_v := VBoxContainer.new()
	root_v.add_theme_constant_override("separation", 12)
	var inset := MarginContainer.new()
	inset.add_theme_constant_override("margin_left", 14)
	inset.add_theme_constant_override("margin_right", 14)
	inset.add_theme_constant_override("margin_top", 8)
	inset.add_theme_constant_override("margin_bottom", 10)
	frame.add_child(inset)
	inset.add_child(root_v)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	root_v.add_child(header)
	Workshop.icon(header, Icons.get_symbol("hammer"), 32, "制作台 · 选择配方并锻造")
	var help_btn := _UIPanelStyle.make_help_button(STRIKE_HINT)
	help_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(help_btn)
	header.add_spacer(false)
	_workbench_icon = Workshop.icon(header, Icons.get_symbol("station"), 28, "制作设施")
	_close_pad = Control.new()
	_close_pad.custom_minimum_size = Vector2(36, 1)
	_close_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(_close_pad)
	_close_btn = Button.new()
	Workshop.action_button(_close_btn, "close", "关闭制作台（Esc）")
	_close_btn.pressed.connect(func():
		close_panel()
		closed.emit()
	)
	header.add_child(_close_btn)
	_UIPanelStyle.pin_close(_close_btn, frame)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 18)
	root_v.add_child(body)
	var shelf := PanelContainer.new()
	shelf.custom_minimum_size = Vector2(150, 0)
	_UIPanelStyle.inset(shelf)
	body.add_child(shelf)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	shelf.add_child(scroll)
	_recipe_list = GridContainer.new()
	_recipe_list.columns = 2
	_recipe_list.add_theme_constant_override("h_separation", 6)
	_recipe_list.add_theme_constant_override("v_separation", 6)
	_recipe_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_recipe_list)

	var right_v := VBoxContainer.new()
	right_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_v.add_theme_constant_override("separation", 12)
	body.add_child(right_v)
	var overview := HBoxContainer.new()
	overview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	overview.add_theme_constant_override("separation", 12)
	right_v.add_child(overview)
	var info := VBoxContainer.new()
	info.custom_minimum_size.x = 120
	info.alignment = BoxContainer.ALIGNMENT_CENTER
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.size_flags_stretch_ratio = 0.80
	info.add_theme_constant_override("separation", 8)
	overview.add_child(info)
	_recipe_title_lbl = Workshop.label(info, "", 28, _UIPanelStyle.CREAM)
	_recipe_title_lbl.mouse_filter = Control.MOUSE_FILTER_STOP
	_recipe_title_lbl.mouse_entered.connect(func():
		if not _selected_recipe.is_empty():
			_set_item_hover(String(_selected_recipe.get("output_id", "")), -1, -1, _recipe_title_lbl)
	)
	_recipe_title_lbl.mouse_exited.connect(func(): _on_item_hover_exited(_recipe_title_lbl))
	_ingredient_frame = _UIPanelStyle.well_box(4, 4)
	_ingredient_list = VBoxContainer.new()
	_ingredient_list.add_theme_constant_override("separation", 6)
	info.add_child(_ingredient_list)
	_chain_note_lbl = Workshop.label(info, "", 12, _UIPanelStyle.MINT)
	_chain_note_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_chain_note_lbl.visible = false
	var measures := HBoxContainer.new()
	measures.add_theme_constant_override("separation", 12)
	info.add_child(measures)
	_output_count_icon = Workshop.icon(measures, Icons.get_symbol("container"), 24, "产出数量")
	_mass_icon = Workshop.icon(measures, Icons.get_symbol("capacity"), 24, "单件重量")
	Workshop.icon(measures, Icons.get_symbol("shield"), 24, "成品耐久 25–100%，取决于落锤时机。")
	var stage_holder := Control.new()
	stage_holder.custom_minimum_size = Vector2(142, 106)
	stage_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stage_holder.size_flags_stretch_ratio = 1.30
	overview.add_child(stage_holder)
	Workshop.ring_stage(stage_holder)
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
	_vp_container.mouse_filter = Control.MOUSE_FILTER_STOP
	_vp_container.gui_input.connect(_on_stage_input)
	stage_holder.add_child(_vp_container)

	_viewport = SubViewport.new()
	_viewport.own_world_3d = true
	_viewport.transparent_bg = true
	_viewport.handle_input_locally = false
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_viewport.msaa_3d = Viewport.MSAA_DISABLED
	_vp_container.add_child(_viewport)

	_build_3d_anvil_stage()
	_blueprint_icon = TextureRect.new()
	_blueprint_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_blueprint_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_blueprint_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_blueprint_icon.mouse_filter = Control.MOUSE_FILTER_STOP
	_blueprint_icon.mouse_entered.connect(func():
		if not _selected_recipe.is_empty():
			_set_item_hover(String(_selected_recipe.get("output_id", "")), -1, -1, _blueprint_icon)
	)
	_blueprint_icon.mouse_exited.connect(func(): _on_item_hover_exited(_blueprint_icon))
	stage_holder.add_child(_blueprint_icon)
	var size_blueprint := func():
		var pixels := maxf(32.0, floorf(minf(stage_holder.size.x, stage_holder.size.y) * 0.58 / 32.0) * 32.0)
		_blueprint_icon.size = Vector2.ONE * pixels
		_blueprint_icon.position = ((stage_holder.size - _blueprint_icon.size) * 0.5).round()
	stage_holder.resized.connect(size_blueprint)


	# Bottom long charge bar canvas (drawn cleanly over bottom strip)
	_timing_frame = _UIPanelStyle.well_box(0, 0)
	_bar_canvas = Control.new()
	_bar_canvas.custom_minimum_size = Vector2(0, 66)
	_bar_canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	_bar_canvas.draw.connect(_on_bar_draw)
	_bar_canvas.gui_input.connect(_on_stage_input)
	var bottom_bar := HBoxContainer.new()
	bottom_bar.add_theme_constant_override("separation", 12)
	right_v.add_child(bottom_bar)
	_bar_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom_bar.add_child(_bar_canvas)
	_start_btn = Button.new()
	Workshop.action_button(_start_btn, "hammer", "开始锻造")
	_start_btn.custom_minimum_size = Vector2(54, 50)
	_start_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_UIPanelStyle.symbol_button(_start_btn)
	_start_btn.pressed.connect(_on_start_forging)
	bottom_bar.add_child(_start_btn)

	_item_tooltip = HoverTooltip.new()
	_item_tooltip.top_level = true
	add_child(_item_tooltip)
	_item_tooltip.z_index = 220
	_item_tooltip.visible = false

func _build_side_tabs() -> void:
	_tab_strip = VBoxContainer.new()
	_tab_strip.name = "WorkshopSideTabs"
	_tab_strip.add_theme_constant_override("separation", 6)
	add_child(_tab_strip)
	if _main_frame != null:
		move_child(_tab_strip, _main_frame.get_index())

	_tab_craft_btn = _make_bookmark_tab("制作", true)
	_tab_strip.add_child(_tab_craft_btn)

	_tab_brew_btn = _make_bookmark_tab("捣药", false)
	_tab_brew_btn.pressed.connect(func(): switch_to_brewing_requested.emit())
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
	if embedded_mode or _tab_strip == null or _main_frame == null:
		return
	var s := _main_frame.scale
	_tab_strip.scale = s
	var tab_w := 62.0
	var x := maxf(2.0, _main_frame.position.x - (tab_w - 8.0) * s.x)
	var y := _main_frame.position.y + 34.0 * s.y
	_tab_strip.position = Vector2(x, y).round()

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
		_item_tooltip.hide_tooltip()

func _is_always_detailed_tooltip() -> bool:
	if not is_inside_tree():
		return false
	var parent := get_parent()
	var esc: Node = parent.get_node_or_null("ModalCenter/EscMenu") if parent != null else null
	if esc == null:
		esc = get_tree().root.find_child("EscMenu", true, false)
	return esc != null and bool(esc.get("always_detailed_tooltip"))

func _build_item_tooltip_info(item_id: String, have: int, need: int) -> Dictionary:
	var def := ItemDatabase.get_item(item_id)
	var title := def.display_name if def != null else item_id
	if need > 0:
		title += "  (%d / %d)" % [have, need]
		# Only the title is visible before Shift is held.
		if item_id == "mat_parts" and have < need and RecipeUnlockManager.current_layer == 1:
			title += "\n还缺 %d 个 · 拆残骸或夜战石柱" % (need - have)
	var lines := PackedStringArray()
	if def != null:
		if not def.description.is_empty():
			lines.append(def.description)
		for prop in def.get_inspection_properties():
			lines.append(prop)
		var meta := "单件重量：%.2f kg" % def.mass_kg
		if def.max_stack > 1:
			meta += " · 上限 %d" % def.max_stack
		lines.append(meta)
	elif not _selected_recipe.is_empty() and String(_selected_recipe.get("output_id", "")) == item_id:
		var fallback_desc := String(_selected_recipe.get("description", ""))
		if not fallback_desc.is_empty():
			lines.append(fallback_desc)
	var accent := _UIPanelStyle.GOLD if need <= 0 else (Color("#78e692") if have >= need else Color("#f08070"))
	if not _hovered_extra_note.is_empty():
		lines.insert(0, _hovered_extra_note)
	return {
		"title": title,
		"body": "\n".join(lines),
		"accent": accent,
	}

func _update_item_tooltip() -> void:
	if _item_tooltip == null:
		return
	if _hovered_locked:
		var cursor := get_viewport().get_mouse_position() if is_inside_tree() else Vector2.ZERO
		_item_tooltip.show_info({
			"title": "未解锁的合成表",
			"body": RecipeUnlockManager.unlock_hint(String(_hovered_control.get_meta("locked_recipe_id", ""))),
			"accent": _UIPanelStyle.GOLD,
		}, true, cursor)
		return
	if _hovered_item_id.is_empty():
		_item_tooltip.hide_tooltip()
		return
	var detailed := Input.is_key_pressed(KEY_SHIFT) or _is_always_detailed_tooltip()
	_show_hovered_item_tooltip(detailed)

func _show_hovered_item_tooltip(detailed: bool) -> void:
	if _item_tooltip == null or _hovered_item_id.is_empty():
		return
	var info := _build_item_tooltip_info(_hovered_item_id, _hovered_have, _hovered_need)
	var cursor := get_viewport().get_mouse_position() if is_inside_tree() else Vector2.ZERO
	_item_tooltip.show_info(info, detailed, cursor)

func _build_3d_anvil_stage() -> void:
	_scene_root = Node3D.new()
	_viewport.add_child(_scene_root)

	var wenv := WorldEnvironment.new()
	var env := Environment.new()
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.68, 0.64, 0.60)
	env.ambient_light_energy = 0.95
	wenv.environment = env
	_scene_root.add_child(wenv)

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-35.0, 26.0, 0.0)
	light.light_energy = 1.15
	light.shadow_enabled = true
	_scene_root.add_child(light)

	# Pure Orthographic 2D-plane camera projecting 3D anvil, item & hammer onto 2D plane!
	var cam := Camera3D.new()
	_stage_camera = cam
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 2.55
	cam.position = Vector3(0.0, 0.88, 6.0)
	cam.rotation = Vector3.ZERO
	_scene_root.add_child(cam)

	# 3D Heavy Iron Anvil (shown during forging, hidden during item preview)
	_anvil_root = Node3D.new()
	_anvil_root.name = "AnvilRoot"
	_anvil_root.visible = false
	_scene_root.add_child(_anvil_root)

	var anvil_mat := ItemMeshBuilder.make_toon_material(Color(0.30, 0.34, 0.40), Color.BLACK, 0.0, 0.48, 0.22)
	_add_mesh(_anvil_root, _box(Vector3(1.5, 0.22, 0.72)), Vector3(0, 0.11, 0), anvil_mat)
	_add_mesh(_anvil_root, _box(Vector3(0.75, 0.30, 0.52)), Vector3(0, 0.34, 0), anvil_mat)
	_add_mesh(_anvil_root, _box(Vector3(1.75, 0.24, 0.78)), Vector3(0, 0.54, 0), anvil_mat)
	var horn := CylinderMesh.new(); horn.top_radius = 0.06; horn.bottom_radius = 0.20; horn.height = 0.65
	var hmi := MeshInstance3D.new(); hmi.mesh = horn; hmi.position = Vector3(-1.12, 0.56, 0.0); hmi.rotation = Vector3(0, 0, PI * 0.5); hmi.material_override = anvil_mat
	_anvil_root.add_child(hmi)

	# Rotating 3D Target Item Holder (shown during preview, hidden during forging)
	_item_holder = Node3D.new()
	_item_holder.position = Vector3(0.0, 0.62, 0.0)
	_item_holder.visible = true
	_scene_root.add_child(_item_holder)

	# 3D Blacksmith Hammer Pivoting from right side (hidden during preview, shown during forging)
	_hammer_pivot = Node3D.new()
	_hammer_pivot.position = Vector3(1.15, 0.92, 0.0)
	_hammer_pivot.rotation = Vector3(0.0, 0.0, _hammer_angle)
	_hammer_pivot.visible = false
	_scene_root.add_child(_hammer_pivot)

	var handle_mat := ItemMeshBuilder.make_toon_material(Color(0.55, 0.35, 0.18), Color.BLACK, 0.0, 0.10, 0.12)
	_add_mesh(_hammer_pivot, _box(Vector3(1.15, 0.11, 0.11)), Vector3(-0.52, 0.0, 0.0), handle_mat)

	var head_mat := ItemMeshBuilder.make_toon_material(Color(0.52, 0.58, 0.66), Color.BLACK, 0.0, 0.55, 0.26)
	_add_mesh(_hammer_pivot, _box(Vector3(0.32, 0.52, 0.32)), Vector3(-1.10, 0.0, 0.0), head_mat)

	_fx_parent = Node3D.new()
	_scene_root.add_child(_fx_parent)

func _box(sz: Vector3) -> BoxMesh:
	var bm := BoxMesh.new()
	bm.size = sz
	return bm

func _add_mesh(parent: Node3D, mesh: Mesh, pos: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)

func _update_3d_preview_item(item_id: String) -> void:
	if _item_holder == null or item_id == _current_preview_id:
		return
	_current_preview_id = item_id
	if _blueprint_icon != null:
		_blueprint_icon.texture = Icons.get_icon(item_id)
		_sync_stage_visibility()
	for c in _item_holder.get_children():
		c.queue_free()
	if not item_id.is_empty():
		var vis := ItemMeshBuilder.build_item_visual(item_id, 2.2)
		_item_holder.add_child(vis)

func _spawn_3d_sparks() -> void:
	if _fx_parent == null:
		return
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.85, 0.25)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.72, 0.15) * 1.4
	var sm := SphereMesh.new(); sm.radius = 0.045; sm.height = 0.09
	for _i in range(20):
		var mi := MeshInstance3D.new()
		mi.mesh = sm
		mi.material_override = mat
		mi.position = Vector3(randf_range(-0.22, 0.22), 0.72, randf_range(-0.18, 0.18))
		_fx_parent.add_child(mi)
		_fx_sparks.append({
			"node": mi,
			"vel": Vector3(randf_range(-2.6, 2.6), randf_range(2.2, 5.0), randf_range(-1.8, 1.8)),
			"life": randf_range(0.28, 0.62),
		})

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
	_unread_glow_overlays.clear()
	for c in _recipe_list.get_children():
		_recipe_list.remove_child(c)
		c.queue_free()
	for r in RecipeUnlockManager.get_unlocked_craft_recipes():
		var rid := String(r["id"])
		var out_id := String(r["output_id"])
		var locked := _needs_station(r)
		var plan := _resolve_recipe(r)
		var has_mat := bool(plan.get("can_craft", false))
		var used_chain := bool(plan.get("used_chain", false))
		var selected: bool = _selected_recipe.get("id", "") == rid
		var btn := Workshop.recipe_button(_recipe_list, out_id, String(r["name"]), selected)
		btn.set_meta("recipe_id", rid)
		btn.disabled = _is_forging
		btn.tooltip_text = ""
		var note := ""
		if locked:
			note = "需要" + _required_station_name(r)
		elif not has_mat:
			note = "材料不足"
		elif used_chain:
			note = _format_chain_summary(plan)
		_attach_unread_glow(btn, rid)
		btn.mouse_entered.connect(func(): _set_item_hover(out_id, -1, -1, btn, note))
		btn.mouse_exited.connect(func(): _on_item_hover_exited(btn))
		var rec: Dictionary = r
		btn.pressed.connect(func():
			if not _is_forging:
				_selected_recipe = rec
				_last_cursor = -1.0
				_last_result_text = ""
				_mark_recipe_viewed(rid)
				_rebuild_recipe_list()
				_refresh_ui()
		)
	for r in RecipeUnlockManager.get_locked_craft_recipes():
		_recipe_list.add_child(_make_locked_recipe_row(r))

func _sync_stage_visibility() -> void:
	if _blueprint_icon != null:
		_blueprint_icon.visible = not _is_forging and _strike_flash <= 0.0 and _blueprint_icon.texture != null
		_vp_container.visible = not _blueprint_icon.visible
	if _stage_camera != null:
		_stage_camera.position = Vector3(0.0, 0.88, 6.0) if _is_forging else Vector3(0.0, 4.5, 6.0)
		_stage_camera.look_at_from_position(_stage_camera.position, Vector3(0.0, 0.88, 0.0))
	if _anvil_root != null:
		_anvil_root.visible = _is_forging
	if _hammer_pivot != null:
		_hammer_pivot.visible = _is_forging
	if _item_holder != null:
		_item_holder.visible = not _is_forging

func _refresh_station_indicator() -> void:
	var req_tier := _required_station_tier(_selected_recipe) if not _selected_recipe.is_empty() else 1
	var check_tier := maxi(req_tier, 1)
	var near_wb := find_nearby_workbench(check_tier)
	if near_wb != null:
		_workbench_icon.tooltip_text = "%s耐久  %d%%" % [near_wb.get_def().display_name, int(round(near_wb.durability))]
	else:
		_workbench_icon.tooltip_text = "附近无%s" % ItemDatabase.get_station_tier_name(check_tier)
	_workbench_icon.self_modulate.a = 1.0 if near_wb != null else 0.45

func _refresh_ui() -> void:
	_clear_item_hover()
	_sync_stage_visibility()
	if inventory == null:
		return
	_refresh_station_indicator()

	if _selected_recipe.is_empty():
		_start_btn.disabled = true
		_start_btn.tooltip_text = "尚未解锁制作配方"
		if _chain_note_lbl != null:
			_chain_note_lbl.visible = false
			_chain_note_lbl.text = ""
		return
	_update_3d_preview_item(String(_selected_recipe.get("output_id", "")))
	_recipe_title_lbl.text = String(_selected_recipe["name"])
	var product := ItemDatabase.get_item(String(_selected_recipe.output_id))
	_blueprint_icon.tooltip_text = ""
	_recipe_title_lbl.tooltip_text = ""
	_recipe_title_lbl.mouse_filter = Control.MOUSE_FILTER_STOP
	_output_count_icon.tooltip_text = "产出数量 ×%d" % int(_selected_recipe.get("output_count", 1))
	_mass_icon.tooltip_text = "单件重量 %.2f kg" % product.mass_kg if product != null else "重量未知"
	var plan := _resolve_recipe(_selected_recipe)
	var has_mat := bool(plan.get("can_craft", false))
	var used_chain := bool(plan.get("used_chain", false))
	var expanded_by_item: Dictionary = {}
	for step in plan.get("expanded_steps", []):
		var sid := String(step.get("item_id", ""))
		if not sid.is_empty():
			expanded_by_item[sid] = int(expanded_by_item.get(sid, 0)) + int(step.get("count", 0))
	for child in _ingredient_list.get_children():
		_ingredient_list.remove_child(child)
		child.queue_free()
	for inp in _selected_recipe["inputs"]:
		var id := String(inp["item_id"])
		var need := int(inp["count"])
		var have := inventory.count_craftable_item(id)
		var total_owned := inventory.get_item_count(id)
		var chain_covered := has_mat and have < need and expanded_by_item.has(id)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		_ingredient_list.add_child(row)
		var slot := PanelContainer.new()
		slot.add_theme_stylebox_override("panel", _ingredient_frame)
		row.add_child(slot)
		Workshop.icon(slot, Icons.get_icon(id), 40)
		row.tooltip_text = ""
		row.mouse_filter = Control.MOUSE_FILTER_STOP
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var qty_text := "%d / %d (链)" % [have, need] if chain_covered else "%d / %d" % [have, need]
		var qty_color := _UIPanelStyle.CREAM if have >= need else (_UIPanelStyle.MINT if chain_covered else _UIPanelStyle.GOLD)
		var quantity := Workshop.label(row, qty_text, 16, qty_color)
		quantity.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var note_lines := PackedStringArray()
		var item_def := ItemDatabase.get_item(id)
		if item_def != null and item_def.is_container and total_owned > have:
			note_lines.append("仅统计空容器（已盛液容器不会被消耗）")
		if chain_covered:
			note_lines.append("缺少的 %d 个将通过链式合成自动补齐" % maxi(0, need - have))
		var row_note := "\n".join(note_lines)
		row.mouse_entered.connect(func(): _set_item_hover(id, have, need, row, row_note))
		row.mouse_exited.connect(func(): _on_item_hover_exited(row))

	var chain_summary := _format_chain_summary(plan) if (has_mat and used_chain) else ""
	if _chain_note_lbl != null:
		_chain_note_lbl.visible = not chain_summary.is_empty()
		_chain_note_lbl.text = chain_summary

	var locked := _needs_station(_selected_recipe)
	_start_btn.disabled = _is_forging or locked or not has_mat

	_start_btn.tooltip_text = ("开始锻造（链式合成）\n" + chain_summary + "\n" + STRIKE_HINT) if (used_chain and has_mat) else ("开始锻造\n" + STRIKE_HINT)
	if _is_forging:
		_start_btn.tooltip_text = STRIKE_HINT
	elif locked:
		_start_btn.tooltip_text = "需要靠近%s才能制作此物品。" % _required_station_name(_selected_recipe)
	elif not has_mat:
		_start_btn.tooltip_text = "材料不足。将指针移到原料上可查看所需数量。"
	_bar_canvas.tooltip_text = STRIKE_HINT if _last_result_text.is_empty() else _last_result_text
	_vp_container.tooltip_text = _bar_canvas.tooltip_text
	_bar_canvas.queue_redraw()

func _on_start_forging() -> void:
	if _is_forging or _selected_recipe.is_empty() or inventory == null:
		return
	if not RecipeUnlockManager.is_unlocked(_selected_recipe.id) or _needs_station(_selected_recipe):
		return
	var plan := _resolve_recipe(_selected_recipe)
	if not bool(plan.get("can_craft", false)):
		return

	_is_forging = true
	_is_charging = false
	_mouse_held = false
	_charge_val = 0.0
	_charge_dir = 1.0
	_perfect_pos = randf_range(0.24, 0.84)
	_hammer_angle = -0.25
	_last_cursor = -1.0
	_last_result_text = ""
	_rebuild_recipe_list()
	_refresh_ui()

func _on_stage_input(event: InputEvent) -> void:
	if not visible or not _is_forging:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var mb := event as InputEventMouseButton
		_mouse_held = mb.pressed
		if mb.pressed:
			_is_charging = true
			_charge_val = 0.0
			_charge_dir = 1.0
		elif _is_charging and not Input.is_key_pressed(KEY_SPACE):
			_release_strike()

func _release_strike() -> void:
	if not _is_forging:
		return
	_is_charging = false
	_mouse_held = false
	_is_forging = false
	_hammer_angle = 0.14
	_strike_flash = 1.0
	_item_bounce = 1.0
	_last_cursor = _charge_val
	hammer_sfx.emit()
	_spawn_3d_sparks()

	var diff := absf(_charge_val - _perfect_pos)
	var durability := 100.0
	var grade := ""
	if diff <= 0.035:
		durability = 100.0
		grade = "★ 完美锻造！"
		_last_result_color = _UIPanelStyle.GOLD
	elif diff <= 0.10:
		durability = roundf(lerpf(96.0, 82.0, (diff - 0.035) / 0.065))
		grade = "精良锻造！"
		_last_result_color = _UIPanelStyle.SLIME_DEEP
	elif diff <= 0.22:
		durability = roundf(lerpf(80.0, 56.0, (diff - 0.10) / 0.12))
		grade = "合格锻造"
		_last_result_color = Color("#4f8fc9")
	else:
		durability = roundf(clampf(lerpf(54.0, 26.0, (diff - 0.22) / 0.35), 25.0, 54.0))
		grade = "粗糙锻造"
		_last_result_color = _UIPanelStyle.EMBER

	var plan := _resolve_recipe(_selected_recipe)
	if _needs_station(_selected_recipe):
		_last_result_text = "%s不可用，材料已保留。" % _required_station_name(_selected_recipe)
	elif _CraftChain.consume_resolved(inventory, plan):
		var out_id := String(_selected_recipe["output_id"])
		var out_cnt := int(_selected_recipe["output_count"])
		_last_result_text = "%s 制成「%s」— 初始耐久 %d%%！" % [grade, String(_selected_recipe["name"]), int(durability)]
		var req_tier := _required_station_tier(_selected_recipe)
		if req_tier > 0:
			var wb := find_nearby_workbench(req_tier)
			if wb != null:
				var wb_pos := wb.global_position
				var broke := wb.consume_craft_durability(WORKBENCH_CRAFT_WEAR)
				if broke:
					workbench_broken.emit(wb_pos)
					_last_result_text += "（%s耐久耗尽爆裂了！）" % wb.get_def().display_name
		item_crafted.emit(out_id, out_cnt, durability)
		for leftover in plan.get("leftover_outputs", []):
			var lid := String(leftover.get("item_id", ""))
			var lcnt := int(leftover.get("count", 0))
			if not lid.is_empty() and lcnt > 0:
				inventory.add_item(lid, lcnt, durability)
	else:
		_last_result_text = "材料不足，锻造中止。"
		_last_result_color = Color("#d4574a")

	_rebuild_recipe_list()
	_refresh_ui()

func _on_bar_draw() -> void:
	# Flat well, pale track, mint target bands, slate needle; every edge on the 2 px art grid.
	var canvas := _bar_canvas
	var size_px := canvas.size
	var snap := func(v: float) -> float: return roundf(v * 0.5) * 2.0
	canvas.draw_style_box(_timing_frame, Rect2(Vector2.ZERO, size_px))
	var bar := Rect2(22, snap.call((size_px.y - 16) * 0.5), maxf(snap.call(size_px.x - 44), 2.0), 16)
	canvas.draw_rect(bar, _UIPanelStyle.LINE)
	var center_x: float = snap.call(bar.position.x + bar.size.x * _perfect_pos)
	var bands := [_UIPanelStyle.MINT.lerp(_UIPanelStyle.LINE, 0.55), _UIPanelStyle.MINT, _UIPanelStyle.SLIME_DEEP]
	var widths := [0.22, 0.10, 0.035]
	for i in widths.size():
		var half_width: float = maxf(snap.call(bar.size.x * widths[i]), 2.0)
		var band := Rect2(center_x - half_width, bar.position.y, half_width * 2.0, bar.size.y).intersection(bar)
		canvas.draw_rect(band, bands[i])
	canvas.draw_rect(Rect2(center_x - 1, bar.position.y, 2, bar.size.y), _UIPanelStyle.PAPER)
	var charge := _charge_val if _is_forging else (_last_cursor if _last_cursor >= 0.0 else _perfect_pos)
	if charge >= 0.0:
		var x: float = snap.call(bar.position.x + bar.size.x * charge)
		var marker := _UIPanelStyle.SLATE if _last_result_text.is_empty() else _last_result_color
		canvas.draw_rect(Rect2(x - 2, bar.position.y - 6, 4, bar.size.y + 12), marker)
		# Pixel diamond cap above the needle, stacked from 2 px rows.
		var cap_y := bar.position.y - 12
		for row in 5:
			var w := 4 + (2 - absi(row - 2)) * 4
			canvas.draw_rect(Rect2(x - w * 0.5, cap_y + row * 2 - 4, w, 2), marker)
