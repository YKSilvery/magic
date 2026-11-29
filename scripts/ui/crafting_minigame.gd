class_name CraftingMinigame
extends Control

const Workshop = preload("res://scripts/ui/workshop_ui.gd")
const Icons = preload("res://scripts/ui/pixel_icons.gd")
const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")

const WORKBENCH_PROXIMITY_RADIUS: float = 4.5
const WORKBENCH_CRAFT_WEAR: float = 20.0
const STRIKE_HINT := "按住左键或空格蓄力，在浅绿区松开落锤。\n越接近中心，成品耐久越高。"

signal item_crafted(item_id: String, count: int, durability: float)
signal workbench_broken(wb_pos: Vector3)
signal hammer_sfx()
signal closed()

var inventory: Inventory
var player_node: Node3D = null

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
var _mass_icon: TextureRect
var _output_count_icon: TextureRect
var _bar_canvas: Control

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
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build_ui()

func setup(p_inv: Inventory, p_player: Node3D = null) -> void:
	inventory = p_inv
	player_node = p_player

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

func _needs_station(recipe: Dictionary) -> bool:
	var tier := int(recipe.get("station_tier", 1 if recipe.get("requires_workbench", false) else 0))
	return tier > 0 and not has_available_workbench(tier)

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
	visible = true
	_bar_canvas.queue_redraw()

func close_panel() -> void:
	_is_forging = false
	_is_charging = false
	_mouse_held = false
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

func _build_ui() -> void:
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	var frame := PanelContainer.new()
	_UIPanelStyle.frame(frame)
	add_child(frame)
	Workshop.fit_frame(self, frame, Vector2(940, 490))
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
	header.add_theme_constant_override("separation", 12)
	root_v.add_child(header)
	Workshop.icon(header, Icons.get_symbol("hammer"), 32, "制作台 · 选择配方并锻造")
	header.add_spacer(false)
	_workbench_icon = Workshop.icon(header, Icons.get_symbol("station"), 28, "工作台")
	var close_btn := Button.new()
	Workshop.action_button(close_btn, "close", "关闭制作台（Esc）")
	close_btn.pressed.connect(func():
		close_panel()
		closed.emit()
	)
	header.add_child(close_btn)
	root_v.add_child(HSeparator.new())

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
	info.add_child(HSeparator.new())
	_ingredient_frame = _UIPanelStyle.make_chamfer_panel(2, 2, _UIPanelStyle.WELL, _UIPanelStyle.LINE, 3, 3)
	_ingredient_list = VBoxContainer.new()
	_ingredient_list.add_theme_constant_override("separation", 6)
	info.add_child(_ingredient_list)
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
	stage_holder.add_child(_blueprint_icon)
	var size_blueprint := func():
		var pixels := maxf(32.0, floorf(minf(stage_holder.size.x, stage_holder.size.y) * 0.58 / 32.0) * 32.0)
		_blueprint_icon.size = Vector2.ONE * pixels
		_blueprint_icon.position = ((stage_holder.size - _blueprint_icon.size) * 0.5).round()
	stage_holder.resized.connect(size_blueprint)


	# Bottom long charge bar canvas (drawn cleanly over bottom strip)
	_timing_frame = _UIPanelStyle.make_chamfer_panel(2, 2, _UIPanelStyle.WELL, _UIPanelStyle.LINE, 0, 0)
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

func _rebuild_recipe_list() -> void:
	for c in _recipe_list.get_children():
		c.queue_free()
	for r in RecipeUnlockManager.get_unlocked_craft_recipes():
		var locked := _needs_station(r)
		var has_mat := inventory != null and inventory.has_ingredients(r["inputs"])
		var selected: bool = _selected_recipe.get("id", "") == r["id"]
		var btn := Workshop.recipe_button(_recipe_list, String(r["output_id"]), String(r["name"]), selected)
		btn.disabled = _is_forging
		if locked:
			btn.tooltip_text += " · 需要工作台"
		elif not has_mat:
			btn.tooltip_text += " · 材料不足"
		var rec: Dictionary = r
		btn.pressed.connect(func():
			if not _is_forging:
				_selected_recipe = rec
				_last_cursor = -1.0
				_last_result_text = ""
				_rebuild_recipe_list()
				_refresh_ui()
		)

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
	var near_wb := find_nearby_workbench()
	if near_wb != null:
		_workbench_icon.tooltip_text = "工作台耐久  %d%%" % int(round(near_wb.durability))
	else:
		_workbench_icon.tooltip_text = "附近无工作台"
	_workbench_icon.self_modulate.a = 1.0 if near_wb != null else 0.45

func _refresh_ui() -> void:
	_sync_stage_visibility()
	if inventory == null:
		return
	_refresh_station_indicator()

	if _selected_recipe.is_empty():
		_start_btn.disabled = true
		_start_btn.tooltip_text = "尚未解锁制作配方"
		return
	_update_3d_preview_item(String(_selected_recipe.get("output_id", "")))
	_recipe_title_lbl.text = String(_selected_recipe["name"])
	var product := ItemDatabase.get_item(String(_selected_recipe.output_id))
	var details := product.description if product != null else String(_selected_recipe["description"])
	_blueprint_icon.tooltip_text = _recipe_title_lbl.text + "\n" + details
	_recipe_title_lbl.tooltip_text = _blueprint_icon.tooltip_text
	_recipe_title_lbl.mouse_filter = Control.MOUSE_FILTER_PASS
	_output_count_icon.tooltip_text = "产出数量 ×%d" % int(_selected_recipe.get("output_count", 1))
	_mass_icon.tooltip_text = "单件重量 %.2f kg" % product.mass_kg if product != null else "重量未知"
	for child in _ingredient_list.get_children():
		_ingredient_list.remove_child(child)
		child.queue_free()
	for inp in _selected_recipe["inputs"]:
		var id := String(inp["item_id"])
		var need := int(inp["count"])
		var have := inventory.get_item_count(id)
		var def := ItemDatabase.get_item(id)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		_ingredient_list.add_child(row)
		var slot := PanelContainer.new()
		slot.add_theme_stylebox_override("panel", _ingredient_frame)
		row.add_child(slot)
		Workshop.icon(slot, Icons.get_icon(id), 40)
		var name_text := def.display_name if def != null else id
		row.tooltip_text = "%s · 已有 %d，需要 %d" % [name_text, have, need]
		row.mouse_filter = Control.MOUSE_FILTER_STOP
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var quantity := Workshop.label(row, "%d / %d" % [have, need], 16, _UIPanelStyle.MINT if have >= need else _UIPanelStyle.GOLD)
		quantity.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var locked := _needs_station(_selected_recipe)
	var has_mat := inventory.has_ingredients(_selected_recipe["inputs"])
	_start_btn.disabled = _is_forging or locked or not has_mat

	_start_btn.tooltip_text = "开始锻造" + "\n" + STRIKE_HINT
	if _is_forging:
		_start_btn.tooltip_text = STRIKE_HINT
	elif locked:
		_start_btn.tooltip_text = "需要靠近工作台才能锻造此物品。"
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
	if not inventory.has_ingredients(_selected_recipe["inputs"]):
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
		_last_result_color = Color(1.0, 0.88, 0.25)
	elif diff <= 0.10:
		durability = roundf(lerpf(96.0, 82.0, (diff - 0.035) / 0.065))
		grade = "精良锻造！"
		_last_result_color = Color(0.45, 0.98, 0.65)
	elif diff <= 0.22:
		durability = roundf(lerpf(80.0, 56.0, (diff - 0.10) / 0.12))
		grade = "合格锻造"
		_last_result_color = Color(0.62, 0.84, 1.0)
	else:
		durability = roundf(clampf(lerpf(54.0, 26.0, (diff - 0.22) / 0.35), 25.0, 54.0))
		grade = "粗糙锻造"
		_last_result_color = Color(1.0, 0.55, 0.40)

	if _needs_station(_selected_recipe):
		_last_result_text = "工作台不可用，材料已保留。"
	elif inventory.consume_ingredients(_selected_recipe["inputs"]):
		var out_id := String(_selected_recipe["output_id"])
		var out_cnt := int(_selected_recipe["output_count"])
		_last_result_text = "%s 制成「%s」— 初始耐久 %d%%！" % [grade, String(_selected_recipe["name"]), int(durability)]
		if bool(_selected_recipe.get("requires_workbench", false)):
			var wb := find_nearby_workbench(int(_selected_recipe.get("station_tier", 1)))
			if wb != null:
				var wb_pos := wb.global_position
				var broke := wb.consume_craft_durability(WORKBENCH_CRAFT_WEAR)
				if broke:
					workbench_broken.emit(wb_pos)
					_last_result_text += "（工作台耐久耗尽爆裂了！）"
		item_crafted.emit(out_id, out_cnt, durability)
	else:
		_last_result_text = "材料不足，锻造中止。"
		_last_result_color = Color(1.0, 0.45, 0.45)

	_rebuild_recipe_list()
	_refresh_ui()

func _on_bar_draw() -> void:
	var canvas := _bar_canvas
	var size_px := canvas.size
	canvas.draw_style_box(_timing_frame, Rect2(Vector2.ZERO, size_px))
	var bar := Rect2(22, floorf((size_px.y - 20) * 0.5), maxf(size_px.x - 44, 1.0), 20)
	canvas.draw_rect(bar.grow(2), _UIPanelStyle.CREAM)
	canvas.draw_rect(bar, Color("425257"))
	var center_x := bar.position.x + bar.size.x * _perfect_pos
	var bands := [Color("55765e"), Color("719560"), Color("9fc780")]
	var widths := [0.22, 0.10, 0.035]
	for i in widths.size():
		var half_width: float = bar.size.x * widths[i]
		var band := Rect2(center_x - half_width, bar.position.y, half_width * 2.0, bar.size.y).intersection(bar)
		canvas.draw_rect(band, bands[i])
	canvas.draw_rect(Rect2(center_x - 1, bar.position.y, 2, bar.size.y), _UIPanelStyle.CREAM)
	var charge := _charge_val if _is_forging else (_last_cursor if _last_cursor >= 0.0 else _perfect_pos)
	if charge >= 0.0:
		var x := roundf(bar.position.x + bar.size.x * charge)
		var marker := _UIPanelStyle.CREAM if _last_result_text.is_empty() else _last_result_color
		canvas.draw_rect(Rect2(x - 2, bar.position.y - 6, 4, bar.size.y + 12), marker)
		var tip := Vector2(x, bar.position.y - 5)
		canvas.draw_colored_polygon(PackedVector2Array([tip + Vector2.UP * 6, tip + Vector2.RIGHT * 5, tip + Vector2.DOWN * 5, tip + Vector2.LEFT * 5]), marker)
