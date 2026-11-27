class_name CraftingMinigame
extends Control

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")

const WORKBENCH_PROXIMITY_RADIUS: float = 4.5
const WORKBENCH_CRAFT_WEAR: float = 20.0

signal item_crafted(item_id: String, count: int, durability: float)
signal workbench_broken(wb_pos: Vector3)
signal hammer_sfx()
signal closed()

var inventory: Inventory
var player_node: Node3D = null

var _recipe_list: VBoxContainer
var _wb_lbl: Label
var _recipe_title_lbl: Label
var _recipe_desc_lbl: Label
var _status_lbl: Label
var _start_btn: Button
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

func find_nearby_workbench() -> PhysicalItem:
	if get_tree() == null:
		return null
	if player_node == null or not is_instance_valid(player_node):
		return null
	var ppos := player_node.global_position if player_node.is_inside_tree() else player_node.position
	var best: PhysicalItem = null
	var best_dist_sq := WORKBENCH_PROXIMITY_RADIUS * WORKBENCH_PROXIMITY_RADIUS
	for n in get_tree().get_nodes_in_group("physical_items"):
		if not (n is PhysicalItem):
			continue
		var pi := n as PhysicalItem
		if not is_instance_valid(pi) or pi.is_claimed:
			continue
		if pi.item_id != "simple_workbench" or pi.durability <= 0.001:
			continue
		var wb_pos := pi.global_position if pi.is_inside_tree() else pi.position
		var d := wb_pos - ppos
		var d_xz_sq := d.x * d.x + d.z * d.z
		if d_xz_sq <= best_dist_sq:
			best_dist_sq = d_xz_sq
			best = pi
	return best

func has_available_workbench() -> bool:
	return find_nearby_workbench() != null or (inventory != null and inventory.has_workbench())

func open_panel() -> void:
	_is_forging = false
	_is_charging = false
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
	visible = false

func _process(delta: float) -> void:
	if not visible:
		return
	var dirty := false
	if _strike_flash > 0.0:
		_strike_flash = maxf(0.0, _strike_flash - delta * 2.5)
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

	if _is_forging:
		var holding := _is_charging or Input.is_key_pressed(KEY_SPACE)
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
	var dim := ColorRect.new()
	dim.color = Color(0.03, 0.04, 0.07, 0.86)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	var frame := PanelContainer.new()
	frame.anchor_left = 0.03
	frame.anchor_top = 0.04
	frame.anchor_right = 0.97
	frame.anchor_bottom = 0.96
	_UIPanelStyle.apply_pixel_theme_overrides(self)
	_UIPanelStyle.apply_chamfer_panel(frame, 5, 4, Color(0.08, 0.10, 0.14, 0.94), Color(1.0, 1.0, 1.0, 0.96), 0.0, 0.0)
	add_child(frame)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 20)
	margin.add_theme_constant_override("margin_right", 20)
	margin.add_theme_constant_override("margin_top", 16)
	margin.add_theme_constant_override("margin_bottom", 16)
	frame.add_child(margin)

	var root_v := VBoxContainer.new()
	root_v.add_theme_constant_override("separation", 12)
	margin.add_child(root_v)

	# Header
	var header := HBoxContainer.new()
	root_v.add_child(header)

	var title := Label.new()
	title.text = "装备制作 · 3D 铁砧锻造 (C)"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 32)
	header.add_child(title)

	_wb_lbl = Label.new()
	_wb_lbl.add_theme_font_size_override("font_size", 20)
	header.add_child(_wb_lbl)

	var close_btn := Button.new()
	close_btn.text = "关闭 (Esc)"
	close_btn.custom_minimum_size = Vector2(150, 46)
	close_btn.add_theme_font_size_override("font_size", 21)
	close_btn.pressed.connect(func():
		close_panel()
		closed.emit()
	)
	header.add_child(close_btn)

	root_v.add_child(HSeparator.new())

	# Main split: left recipe sidebar + right 3D anvil stage
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 18)
	root_v.add_child(body)

	var left_panel := PanelContainer.new()
	left_panel.custom_minimum_size = Vector2(360, 0)
	_UIPanelStyle.apply_chamfer_panel(left_panel, 4, 4, Color(0.09, 0.11, 0.16, 0.92), Color(1.0, 1.0, 1.0, 0.90), 16.0, 14.0)
	body.add_child(left_panel)

	var left_v := VBoxContainer.new()
	left_v.add_theme_constant_override("separation", 10)
	left_panel.add_child(left_v)

	var l_title := Label.new()
	l_title.text = "制作配方列表"
	l_title.add_theme_font_size_override("font_size", 24)
	left_v.add_child(l_title)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left_v.add_child(scroll)

	_recipe_list = VBoxContainer.new()
	_recipe_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_recipe_list.add_theme_constant_override("separation", 8)
	scroll.add_child(_recipe_list)

	# Right forging area
	var right_v := VBoxContainer.new()
	right_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_v.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_v.add_theme_constant_override("separation", 10)
	body.add_child(right_v)

	_recipe_title_lbl = Label.new()
	_recipe_title_lbl.add_theme_font_size_override("font_size", 26)
	right_v.add_child(_recipe_title_lbl)

	_recipe_desc_lbl = Label.new()
	_recipe_desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	_recipe_desc_lbl.add_theme_font_size_override("font_size", 20)
	_recipe_desc_lbl.add_theme_color_override("font_color", Color(0.84, 0.90, 0.96))
	right_v.add_child(_recipe_desc_lbl)

	# 3D-in-2D Pixelated Orthographic Anvil Viewport (Kingdom: Two Crowns style!)
	var stage_holder := Control.new()
	stage_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stage_holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_v.add_child(stage_holder)

	var stage_bg := ColorRect.new()
	stage_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stage_bg.color = Color(0.08, 0.09, 0.13)
	stage_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stage_holder.add_child(stage_bg)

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

	# Bottom long charge bar canvas (drawn cleanly over bottom strip)
	_bar_canvas = Control.new()
	_bar_canvas.custom_minimum_size = Vector2(0, 118)
	_bar_canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	_bar_canvas.draw.connect(_on_bar_draw)
	_bar_canvas.gui_input.connect(_on_stage_input)
	right_v.add_child(_bar_canvas)

	var bottom_bar := HBoxContainer.new()
	bottom_bar.add_theme_constant_override("separation", 14)
	right_v.add_child(bottom_bar)

	_status_lbl = Label.new()
	_status_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_lbl.add_theme_font_size_override("font_size", 21)
	_status_lbl.add_theme_color_override("font_color", Color(0.95, 0.92, 0.55))
	bottom_bar.add_child(_status_lbl)

	_start_btn = Button.new()
	_start_btn.text = "放上铁砧 · 开始锻造"
	_start_btn.custom_minimum_size = Vector2(260, 50)
	_start_btn.add_theme_font_size_override("font_size", 22)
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
	var has_wb := has_available_workbench()
	for r in RecipeUnlockManager.get_unlocked_craft_recipes():
		var req_wb := bool(r.get("requires_workbench", false))
		var locked := req_wb and not has_wb
		var has_mat := inventory != null and inventory.has_ingredients(r["inputs"])
		var btn := Button.new()
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.custom_minimum_size = Vector2(0, 54)
		btn.add_theme_font_size_override("font_size", 21)
		var tag := " [需工作台]" if locked else (" [可制作]" if has_mat else " [缺料]")
		btn.text = "%s%s" % [String(r["name"]), tag]
		btn.disabled = _is_forging
		if _selected_recipe.get("id", "") == r["id"]:
			btn.add_theme_color_override("font_color", Color(0.45, 1.0, 0.72))
		elif locked:
			btn.add_theme_color_override("font_color", Color(0.60, 0.55, 0.55))
		var rec: Dictionary = r
		btn.pressed.connect(func():
			if not _is_forging:
				_selected_recipe = rec
				_last_cursor = -1.0
				_last_result_text = ""
				_rebuild_recipe_list()
				_refresh_ui()
		)
		_recipe_list.add_child(btn)

func _sync_stage_visibility() -> void:
	if _anvil_root != null:
		_anvil_root.visible = _is_forging
	if _hammer_pivot != null:
		_hammer_pivot.visible = _is_forging
	if _item_holder != null:
		_item_holder.visible = not _is_forging

func _refresh_ui() -> void:
	_sync_stage_visibility()
	if inventory == null:
		return
	var near_wb := find_nearby_workbench()
	var has_wb := has_available_workbench()
	if near_wb != null:
		_wb_lbl.text = "工作台状态：附近有简易工作台（耐久 %d%%）   " % int(round(near_wb.durability))
	elif inventory.has_workbench():
		_wb_lbl.text = "工作台状态：已持有简易工作台   "
	else:
		_wb_lbl.text = "工作台状态：附近无工作台（靠近地面上的简易工作台解锁高级配方）   "
	_wb_lbl.add_theme_color_override("font_color", Color(0.45, 0.96, 0.65) if has_wb else Color(0.95, 0.78, 0.42))

	if _selected_recipe.is_empty():
		return
	_update_3d_preview_item(String(_selected_recipe.get("output_id", "")))
	_recipe_title_lbl.text = "当前蓝图：%s" % String(_selected_recipe["name"])
	var req_parts: Array[String] = []
	for inp in _selected_recipe["inputs"]:
		var iid := String(inp["item_id"])
		var need := int(inp["count"])
		var have := inventory.get_item_count(iid)
		var def := ItemDatabase.get_item(iid)
		var nm := def.display_name if def != null else iid
		req_parts.append("%s %d/%d" % [nm, have, need])
	_recipe_desc_lbl.text = "%s\n所需材料：%s" % [String(_selected_recipe["description"]), "   |   ".join(req_parts)]

	var req_wb := bool(_selected_recipe.get("requires_workbench", false))
	var locked := req_wb and not has_wb
	var has_mat := inventory.has_ingredients(_selected_recipe["inputs"])
	_start_btn.disabled = _is_forging or locked or not has_mat

	if _is_forging:
		_status_lbl.text = "在上方铁砧区【长按左键或空格】蓄力，靠近金色完美线时【松手】砸下！"
	elif locked:
		_status_lbl.text = "需要先制作并在「简易工作台」周围才能解锁此配方。"
	elif not has_mat:
		_status_lbl.text = "材料不足，请先前往野外采集对应材料。"
	elif not _last_result_text.is_empty():
		_status_lbl.text = _last_result_text
	else:
		_status_lbl.text = "点击右侧「开始锻造」，用敲铁砧小游戏决定 3D 成品耐久度！"
	_bar_canvas.queue_redraw()

func _on_start_forging() -> void:
	if _is_forging or _selected_recipe.is_empty() or inventory == null:
		return
	var req_wb := bool(_selected_recipe.get("requires_workbench", false))
	if req_wb and not has_available_workbench():
		return
	if not inventory.has_ingredients(_selected_recipe["inputs"]):
		return

	_is_forging = true
	_is_charging = false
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
		if mb.pressed:
			_is_charging = true
			_charge_val = 0.0
			_charge_dir = 1.0
		elif _is_charging:
			_release_strike()

func _release_strike() -> void:
	_is_charging = false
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

	if inventory.consume_ingredients(_selected_recipe["inputs"]):
		var out_id := String(_selected_recipe["output_id"])
		var out_cnt := int(_selected_recipe["output_count"])
		_last_result_text = "%s 制成「%s」— 初始耐久 %d%%！" % [grade, String(_selected_recipe["name"]), int(durability)]
		item_crafted.emit(out_id, out_cnt, durability)
		if bool(_selected_recipe.get("requires_workbench", false)):
			var wb := find_nearby_workbench()
			if wb != null:
				var wb_pos := wb.global_position
				var broke := wb.consume_craft_durability(WORKBENCH_CRAFT_WEAR)
				if broke:
					workbench_broken.emit(wb_pos)
					_last_result_text += "（简易工作台耐久耗尽爆裂了！）"
	else:
		_last_result_text = "材料不足，锻造中止。"
		_last_result_color = Color(1.0, 0.45, 0.45)

	_rebuild_recipe_list()
	_refresh_ui()

func _on_bar_draw() -> void:
	var sz := _bar_canvas.size
	_bar_canvas.draw_rect(Rect2(Vector2.ZERO, sz), Color(0.08, 0.10, 0.14))
	_bar_canvas.draw_rect(Rect2(Vector2.ZERO, sz), Color(0.35, 0.46, 0.60), false, 2.0)

	var bar_margin := 36.0
	var bar_w := maxf(240.0, sz.x - bar_margin * 2.0)
	var bar_h := 38.0
	var bar_y := 46.0
	var bar_rect := Rect2(bar_margin, bar_y, bar_w, bar_h)

	_bar_canvas.draw_rect(bar_rect, Color(0.11, 0.14, 0.19))

	# Colored zones around randomized perfect line
	var px := bar_rect.position.x + bar_rect.size.x * _perfect_pos
	var ok_w := bar_rect.size.x * 0.22
	var good_w := bar_rect.size.x * 0.10
	var perf_w := bar_rect.size.x * 0.035
	_bar_canvas.draw_rect(Rect2(maxf(bar_rect.position.x, px - ok_w), bar_y + 2, minf(bar_rect.end.x, px + ok_w) - maxf(bar_rect.position.x, px - ok_w), bar_h - 4), Color(0.22, 0.40, 0.56, 0.55))
	_bar_canvas.draw_rect(Rect2(maxf(bar_rect.position.x, px - good_w), bar_y + 2, minf(bar_rect.end.x, px + good_w) - maxf(bar_rect.position.x, px - good_w), bar_h - 4), Color(0.24, 0.72, 0.44, 0.65))
	_bar_canvas.draw_rect(Rect2(maxf(bar_rect.position.x, px - perf_w), bar_y + 2, minf(bar_rect.end.x, px + perf_w) - maxf(bar_rect.position.x, px - perf_w), bar_h - 4), Color(1.0, 0.84, 0.18, 0.82))

	# Current charge fill
	var show_val := _charge_val if _is_forging else (_last_cursor if _last_cursor >= 0.0 else 0.0)
	if show_val > 0.001:
		_bar_canvas.draw_rect(Rect2(bar_rect.position.x, bar_y + 6, bar_rect.size.x * show_val, bar_h - 12), Color(1.0, 0.62, 0.22, 0.82))

	# Crisp randomized perfect line
	_bar_canvas.draw_line(Vector2(px, bar_y - 10), Vector2(px, bar_y + bar_h + 10), Color(1.0, 0.94, 0.32), 4.0)

	# Cursor needle
	if _is_forging or _last_cursor >= 0.0:
		var cx := bar_rect.position.x + bar_rect.size.x * show_val
		_bar_canvas.draw_line(Vector2(cx, bar_y - 8), Vector2(cx, bar_y + bar_h + 8), Color.WHITE, 4.0)

	_bar_canvas.draw_rect(bar_rect, Color(0.75, 0.84, 0.96), false, 3.0)

	var font := get_theme_default_font()
	if font != null:
		if not _last_result_text.is_empty():
			_bar_canvas.draw_string(font, Vector2(bar_margin, 28), _last_result_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, _last_result_color)
		else:
			var hint := "蓄力中... 靠近金色完美线松手！" if _is_charging else ("按住左键或空格开始蓄力，越接近金色完美线耐久越高" if _is_forging else "点击右下角「开始锻造」在铁砧上敲击 3D 成品")
			_bar_canvas.draw_string(font, Vector2(bar_margin, 28), hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color(0.92, 0.96, 1.0))
