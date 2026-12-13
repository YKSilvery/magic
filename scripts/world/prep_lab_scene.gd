class_name PrepLabScene
extends Node3D

# ==============================================================================
# Opening Preparation Lab — 20 m × 18 m metallic-tiled chamber with Base Docking Bay
# ==============================================================================

const FLOOR_W := 20.0
const FLOOR_D := 18.0
const FLOOR_CENTER_Z := 1.0
const FLOOR_HALF_W := FLOOR_W * 0.5
const FLOOR_HALF_D := FLOOR_D * 0.5
const FLOOR_MIN_Z := FLOOR_CENTER_Z - FLOOR_HALF_D
const FLOOR_MAX_Z := FLOOR_CENTER_Z + FLOOR_HALF_D

const LIGHT_METAL_SHADER := preload("res://shaders/light_metal_base.gdshader")
const TRAINING_DUMMY_SCENE := preload("res://scenes/world/training_dummy.tscn")

var _radar_dish: Node3D = null
var _vial_glow_mats: Array[StandardMaterial3D] = []
var _anim_time: float = 0.0
var _stations: Dictionary = {}
var _tutorial_arena_active: bool = false
var _tutorial_hidden_nodes: Array[Node3D] = []
var _saved_collision_disabled: Dictionary = {}
var _tutorial_props_root: Node3D = null


class LabStation extends StaticBody3D:
	var station_type: String = ""
	var hover_title: String = ""
	var hover_hint: String = ""
	var hover_detail: String = ""
	var hover_accent: Color = Color(0.56, 0.90, 0.98)

	func get_hover_info(detailed: bool) -> Dictionary:
		var body_txt := hover_hint
		if detailed and not hover_detail.is_empty():
			body_txt = hover_hint + "\n" + hover_detail
		return {
			"title": hover_title,
			"hint": hover_hint,
			"body": body_txt,
			"accent": hover_accent,
		}


func _ready() -> void:
	name = "PrepLabScene"
	_build_floor_and_deck()
	_build_walls_and_windows()
	_build_overhead_lighting()
	_build_stations()
	_build_training_dummy()


func _process(delta: float) -> void:
	_anim_time += delta
	if _radar_dish != null and is_instance_valid(_radar_dish):
		_radar_dish.rotation.y += delta * 0.65
	for i in range(_vial_glow_mats.size()):
		var mat := _vial_glow_mats[i]
		if mat != null:
			mat.emission_energy_multiplier = 1.15 + 0.35 * sin(_anim_time * 2.2 + float(i) * 2.1)


func get_spawn_position() -> Vector3:
	return Vector3(0.0, 0.15, 0.8)


func get_station(station_type: String) -> StaticBody3D:
	if _tutorial_arena_active:
		return null
	return _stations.get(station_type, null) as StaticBody3D


func get_all_stations() -> Array[StaticBody3D]:
	if _tutorial_arena_active:
		return []
	var out: Array[StaticBody3D] = []
	for s in _stations.values():
		if s is StaticBody3D and is_instance_valid(s):
			out.append(s)
	return out


func is_tutorial_arena_active() -> bool:
	return _tutorial_arena_active


func get_tutorial_props_root() -> Node3D:
	if _tutorial_props_root != null and is_instance_valid(_tutorial_props_root):
		return _tutorial_props_root
	return null


func set_tutorial_arena_mode(active: bool) -> void:
	if active:
		for node in _tutorial_hidden_nodes:
			if node == null or not is_instance_valid(node):
				continue
			node.visible = false
			var shapes: Array[CollisionShape3D] = []
			_collect_collision_shapes(node, shapes)
			for cs in shapes:
				var cid := cs.get_instance_id()
				if not _saved_collision_disabled.has(cid):
					_saved_collision_disabled[cid] = cs.disabled
				cs.disabled = true
		if _tutorial_props_root == null or not is_instance_valid(_tutorial_props_root):
			_tutorial_props_root = Node3D.new()
			_tutorial_props_root.name = "TutorialPropsRoot"
			add_child(_tutorial_props_root)
		_tutorial_arena_active = true
	else:
		if _tutorial_props_root != null and is_instance_valid(_tutorial_props_root):
			for child in _tutorial_props_root.get_children():
				_tutorial_props_root.remove_child(child)
				child.queue_free()
			if _tutorial_props_root.get_parent() == self:
				remove_child(_tutorial_props_root)
			_tutorial_props_root.queue_free()
		_tutorial_props_root = null
		for node in _tutorial_hidden_nodes:
			if node == null or not is_instance_valid(node):
				continue
			node.visible = true
			var shapes: Array[CollisionShape3D] = []
			_collect_collision_shapes(node, shapes)
			for cs in shapes:
				var cid := cs.get_instance_id()
				if _saved_collision_disabled.has(cid):
					cs.disabled = bool(_saved_collision_disabled[cid])
				else:
					cs.disabled = false
		_saved_collision_disabled.clear()
		_tutorial_arena_active = false


func _register_tutorial_hidden_node(node: Node3D) -> void:
	if node != null and not _tutorial_hidden_nodes.has(node):
		_tutorial_hidden_nodes.append(node)


func _collect_collision_shapes(node: Node, out: Array[CollisionShape3D]) -> void:
	if node is CollisionShape3D:
		out.append(node as CollisionShape3D)
	for child in node.get_children():
		_collect_collision_shapes(child, out)


# --- Materials ---

func _make_metal_tile_mat(
	albedo: Color = Color(0.86, 0.90, 0.94, 1.0),
	seam: Color = Color(0.46, 0.55, 0.66, 1.0),
	p_scale: float = 0.6667,
	seam_str: float = 0.54,
	bevel_str: float = 0.36,
	rivet_str: float = 0.45,
	sheen: float = 0.65
) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = LIGHT_METAL_SHADER
	mat.set_shader_parameter("albedo_color", albedo)
	mat.set_shader_parameter("seam_color", seam)
	mat.set_shader_parameter("sheen_color", Color(0.96, 0.99, 1.0, 1.0))
	mat.set_shader_parameter("panel_scale", p_scale)
	mat.set_shader_parameter("seam_strength", seam_str)
	mat.set_shader_parameter("bevel_strength", bevel_str)
	mat.set_shader_parameter("rivet_strength", rivet_str)
	mat.set_shader_parameter("metallic_sheen", sheen)
	return mat


func _make_solid_mat(col: Color, roughness: float = 0.38, metallic: float = 0.35) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = roughness
	m.metallic = metallic
	return m


func _make_emissive_mat(col: Color, energy: float = 1.6) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = energy
	m.roughness = 0.25
	return m


func _make_glass_mat(col: Color = Color(0.52, 0.80, 0.95, 0.24)) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.roughness = 0.12
	m.metallic = 0.15
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


# --- Geometry Helpers ---

func _add_box_mesh(parent: Node3D, node_name: String, pos: Vector3, sz: Vector3, mat: Material, rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var bm := BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.position = pos
	mi.rotation_degrees = rot_deg
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _add_cyl_mesh(parent: Node3D, node_name: String, pos: Vector3, top_r: float, bot_r: float, h: float, mat: Material, segs: int = 24, rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var cm := CylinderMesh.new()
	cm.top_radius = top_r
	cm.bottom_radius = bot_r
	cm.height = h
	cm.radial_segments = segs
	mi.mesh = cm
	mi.position = pos
	mi.rotation_degrees = rot_deg
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _add_floor_guide_strip(parent: Node3D, strip_name: String, p_from: Vector3, p_to: Vector3, width: float, mat: Material) -> MeshInstance3D:
	var delta := Vector3(p_to.x - p_from.x, 0.0, p_to.z - p_from.z)
	var length := delta.length()
	if length < 0.05:
		return null
	var mid := Vector3((p_from.x + p_to.x) * 0.5, 0.008, (p_from.z + p_to.z) * 0.5)
	var yaw := rad_to_deg(atan2(delta.x, delta.z))
	return _add_box_mesh(parent, strip_name, mid, Vector3(width, 0.012, length), mat, Vector3(0.0, yaw, 0.0))


# --- 1. Modern Metallic Floor Tiles, Base Docking Bay & Cyan Guide Lines ---

func _build_floor_and_deck() -> void:
	var floor_body := StaticBody3D.new()
	floor_body.name = "LabFloor"
	floor_body.collision_layer = 1 # Walkable ground (Layer 1)
	floor_body.collision_mask = 0
	add_child(floor_body)

	var floor_shape := CollisionShape3D.new()
	var fbox := BoxShape3D.new()
	fbox.size = Vector3(FLOOR_W, 0.4, FLOOR_D)
	floor_shape.shape = fbox
	floor_shape.position = Vector3(0.0, -0.2, FLOOR_CENTER_Z)
	floor_body.add_child(floor_shape)

	# Bright brushed silver-white / cool-slate interlocking 1.5m metal tiles
	var tile_mat := _make_metal_tile_mat(
		Color(0.84, 0.89, 0.94, 1.0),
		Color(0.42, 0.50, 0.60, 1.0),
		0.6667,
		0.58,
		0.38,
		0.48,
		0.68
	)
	_add_box_mesh(floor_body, "FloorTilesMesh", Vector3(0.0, -0.2, FLOOR_CENTER_Z), Vector3(FLOOR_W, 0.4, FLOOR_D), tile_mat)

	# Outer slate metallic border trim
	var border_mat := _make_metal_tile_mat(
		Color(0.32, 0.38, 0.46, 1.0),
		Color(0.18, 0.22, 0.28, 1.0),
		1.0,
		0.45,
		0.25,
		0.35,
		0.55
	)
	_add_box_mesh(self, "BorderNorth", Vector3(0.0, 0.01, FLOOR_MIN_Z + 0.35), Vector3(FLOOR_W, 0.02, 0.7), border_mat)
	_add_box_mesh(self, "BorderSouth", Vector3(0.0, 0.01, FLOOR_MAX_Z - 0.35), Vector3(FLOOR_W, 0.02, 0.7), border_mat)
	_add_box_mesh(self, "BorderWest", Vector3(-FLOOR_HALF_W + 0.35, 0.01, FLOOR_CENTER_Z), Vector3(0.7, 0.02, FLOOR_D - 1.4), border_mat)
	_add_box_mesh(self, "BorderEast", Vector3(FLOOR_HALF_W - 0.35, 0.01, FLOOR_CENTER_Z), Vector3(0.7, 0.02, FLOOR_D - 1.4), border_mat)

	# Base Docking Bay visual frame around PersistentBase at (0, 0, 0)
	# Strictly outside [-2.75, +2.75] (clears ShipFloor and east crates out to x=+3.4)
	# and leaves the south doorway/ramp path (x in [-1.75, +1.75]) completely clear.
	var bay := Node3D.new()
	bay.name = "BaseDockingBay"
	add_child(bay)

	var dock_frame_mat := _make_metal_tile_mat(
		Color(0.24, 0.30, 0.38, 1.0),
		Color(0.12, 0.16, 0.22, 1.0),
		1.25,
		0.65,
		0.30,
		0.40,
		0.62
	)
	var yellow_mat := _make_solid_mat(Color(0.95, 0.76, 0.18, 1.0), 0.35, 0.25)
	var dark_mat := _make_solid_mat(Color(0.12, 0.14, 0.18, 1.0), 0.45, 0.40)
	var clamp_body_mat := _make_solid_mat(Color(0.22, 0.27, 0.34, 1.0), 0.34, 0.55)
	var clamp_cap_mat := _make_solid_mat(Color(0.74, 0.80, 0.86, 1.0), 0.30, 0.50)
	var dock_glow_mat := _make_emissive_mat(Color(0.28, 0.90, 1.0, 1.0), 1.45)

	# Perimeter frame strips flush at y = 0.007 (x in [-3.3, +3.8], z in [-3.2, +3.2])
	_add_box_mesh(bay, "DockFrameNorth", Vector3(0.25, 0.007, -3.2), Vector3(7.46, 0.014, 0.36), dock_frame_mat)
	_add_box_mesh(bay, "DockFrameWest", Vector3(-3.3, 0.007, 0.0), Vector3(0.36, 0.014, 6.04), dock_frame_mat)
	_add_box_mesh(bay, "DockFrameEast", Vector3(3.8, 0.007, 0.0), Vector3(0.36, 0.014, 6.04), dock_frame_mat)
	_add_box_mesh(bay, "DockFrameSouthWest", Vector3(-2.615, 0.007, 3.2), Vector3(1.73, 0.014, 0.36), dock_frame_mat)
	_add_box_mesh(bay, "DockFrameSouthEast", Vector3(2.865, 0.007, 3.2), Vector3(2.23, 0.014, 0.36), dock_frame_mat)

	# Soft cyan inner docking alignment strips (still strictly outside [-2.75, +2.75])
	_add_box_mesh(bay, "DockGlowNorth", Vector3(0.25, 0.008, -2.98), Vector3(6.66, 0.008, 0.06), dock_glow_mat)
	_add_box_mesh(bay, "DockGlowWest", Vector3(-3.08, 0.008, 0.0), Vector3(0.06, 0.008, 5.96), dock_glow_mat)
	_add_box_mesh(bay, "DockGlowEast", Vector3(3.58, 0.008, 0.0), Vector3(0.06, 0.008, 5.96), dock_glow_mat)
	_add_box_mesh(bay, "DockGlowSouthWest", Vector3(-2.43, 0.008, 2.98), Vector3(1.36, 0.008, 0.06), dock_glow_mat)
	_add_box_mesh(bay, "DockGlowSouthEast", Vector3(2.68, 0.008, 2.98), Vector3(1.86, 0.008, 0.06), dock_glow_mat)

	# Alternating yellow-black hazard stripe segments around the docking perimeter
	for i in range(14):
		var hx := -3.00 + float(i) * 0.50
		var smat := yellow_mat if (i % 2 == 0) else dark_mat
		_add_box_mesh(bay, "HazardNorth_%d" % i, Vector3(hx, 0.012, -3.2), Vector3(0.46, 0.012, 0.20), smat)
	for i in range(12):
		var hz := -2.75 + float(i) * 0.50
		var smat := yellow_mat if (i % 2 == 0) else dark_mat
		_add_box_mesh(bay, "HazardWest_%d" % i, Vector3(-3.3, 0.012, hz), Vector3(0.20, 0.012, 0.46), smat)
		_add_box_mesh(bay, "HazardEast_%d" % i, Vector3(3.8, 0.012, hz), Vector3(0.20, 0.012, 0.46), smat)
	for i in range(3):
		var hx := -2.95 + float(i) * 0.45
		var smat := yellow_mat if (i % 2 == 0) else dark_mat
		_add_box_mesh(bay, "HazardSouthWest_%d" % i, Vector3(hx, 0.012, 3.2), Vector3(0.42, 0.012, 0.20), smat)
	for i in range(4):
		var hx := 2.00 + float(i) * 0.48
		var smat := yellow_mat if (i % 2 == 0) else dark_mat
		_add_box_mesh(bay, "HazardSouthEast_%d" % i, Vector3(hx, 0.012, 3.2), Vector3(0.44, 0.012, 0.20), smat)

	# 4 visual-only corner docking clamps / bollards outside the base walls & east crates
	var clamp_corners := [
		["NW", Vector3(-3.35, 0.0, -3.25)],
		["NE", Vector3(3.85, 0.0, -3.25)],
		["SW", Vector3(-3.35, 0.0, 3.25)],
		["SE", Vector3(3.85, 0.0, 3.25)],
	]
	for corner in clamp_corners:
		var cname: String = corner[0]
		var cpos: Vector3 = corner[1]
		var bollard := Node3D.new()
		bollard.name = "DockClamp_" + cname
		bollard.position = cpos
		bay.add_child(bollard)
		_add_box_mesh(bollard, "Plinth", Vector3(0.0, 0.07, 0.0), Vector3(0.54, 0.14, 0.54), dark_mat)
		_add_box_mesh(bollard, "Column", Vector3(0.0, 0.46, 0.0), Vector3(0.32, 0.72, 0.32), clamp_body_mat)
		_add_box_mesh(bollard, "BeaconBand", Vector3(0.0, 0.72, 0.0), Vector3(0.35, 0.08, 0.35), dock_glow_mat)
		_add_box_mesh(bollard, "Cap", Vector3(0.0, 0.86, 0.0), Vector3(0.38, 0.10, 0.38), clamp_cap_mat)

	# Soft cyan floor guide lines routing cleanly from base ramp entrance (0, 0, 5.8) to each station
	var guide_mat := _make_emissive_mat(Color(0.32, 0.88, 0.98, 1.0), 1.05)
	var ramp_exit := Vector3(0.0, 0.0, 5.8)
	_register_tutorial_hidden_node(_add_floor_guide_strip(self, "GuideHubWest", ramp_exit, Vector3(-2.6, 0.0, 5.8), 0.09, guide_mat))
	_register_tutorial_hidden_node(_add_floor_guide_strip(self, "GuideToBriefing", Vector3(-2.6, 0.0, 5.8), Vector3(-3.9, 0.0, 5.4), 0.08, guide_mat))
	_register_tutorial_hidden_node(_add_floor_guide_strip(self, "GuideToColorPodA", Vector3(-2.6, 0.0, 5.8), Vector3(-2.6, 0.0, 4.2), 0.08, guide_mat))
	_register_tutorial_hidden_node(_add_floor_guide_strip(self, "GuideToColorPodB", Vector3(-2.6, 0.0, 4.2), Vector3(-6.2, 0.0, 4.2), 0.08, guide_mat))
	_register_tutorial_hidden_node(_add_floor_guide_strip(self, "GuideToColorPodC", Vector3(-6.2, 0.0, 4.2), Vector3(-6.2, 0.0, 1.6), 0.08, guide_mat))

	_register_tutorial_hidden_node(_add_floor_guide_strip(self, "GuideHubEast", ramp_exit, Vector3(2.8, 0.0, 5.8), 0.09, guide_mat))
	_register_tutorial_hidden_node(_add_floor_guide_strip(self, "GuideToDummy", Vector3(2.8, 0.0, 5.8), Vector3(4.1, 0.0, 5.4), 0.08, guide_mat))
	_register_tutorial_hidden_node(_add_floor_guide_strip(self, "GuideToCoopA", Vector3(2.8, 0.0, 5.8), Vector3(2.8, 0.0, 4.2), 0.08, guide_mat))
	_register_tutorial_hidden_node(_add_floor_guide_strip(self, "GuideToCoopB", Vector3(2.8, 0.0, 4.2), Vector3(6.8, 0.0, 4.2), 0.08, guide_mat))
	_register_tutorial_hidden_node(_add_floor_guide_strip(self, "GuideToCoopC", Vector3(6.8, 0.0, 4.2), Vector3(6.8, 0.0, 1.5), 0.08, guide_mat))


# --- 2. Sleek Low Metallic Walls + Panoramic Observation Glass ---

func _build_walls_and_windows() -> void:
	var walls := StaticBody3D.new()
	walls.name = "LabWalls"
	walls.add_to_group("world_air_wall")
	walls.collision_layer = 1 << 1 # Layer 2 solid obstacle
	walls.collision_mask = 0
	add_child(walls)

	var wall_mat := _make_metal_tile_mat(
		Color(0.76, 0.82, 0.88, 1.0),
		Color(0.40, 0.48, 0.58, 1.0),
		0.85,
		0.50,
		0.30,
		0.30,
		0.60
	)
	var frame_mat := _make_solid_mat(Color(0.24, 0.30, 0.38, 1.0), 0.35, 0.55)
	var glass_mat := _make_glass_mat(Color(0.38, 0.72, 0.92, 0.22))
	var strip_glow := _make_emissive_mat(Color(0.76, 0.94, 1.0, 1.0), 1.45)

	# Perimeter collision boxes (keep player cleanly inside 20x18 chamber centered at z=1.0)
	var wall_defs := [
		["ColNorth", Vector3(0.0, 1.5, FLOOR_MIN_Z - 0.2), Vector3(FLOOR_W + 0.8, 3.0, 0.4)],
		["ColSouth", Vector3(0.0, 1.5, FLOOR_MAX_Z + 0.2), Vector3(FLOOR_W + 0.8, 3.0, 0.4)],
		["ColWest", Vector3(-FLOOR_HALF_W - 0.2, 1.5, FLOOR_CENTER_Z), Vector3(0.4, 3.0, FLOOR_D + 0.8)],
		["ColEast", Vector3(FLOOR_HALF_W + 0.2, 1.5, FLOOR_CENTER_Z), Vector3(0.4, 3.0, FLOOR_D + 0.8)],
	]
	for wd in wall_defs:
		var cs := CollisionShape3D.new()
		cs.name = wd[0]
		var bs := BoxShape3D.new()
		bs.size = wd[2]
		cs.shape = bs
		cs.position = wd[1]
		walls.add_child(cs)

	# North wall: sleek low dado + tall panoramic observation window + overhead light beam
	_add_box_mesh(walls, "NorthBase", Vector3(0.0, 0.45, FLOOR_MIN_Z), Vector3(FLOOR_W, 0.90, 0.32), wall_mat)
	_add_box_mesh(walls, "NorthGlass", Vector3(0.0, 1.65, FLOOR_MIN_Z), Vector3(FLOOR_W - 1.2, 1.50, 0.08), glass_mat)
	_add_box_mesh(walls, "NorthHeader", Vector3(0.0, 2.55, FLOOR_MIN_Z), Vector3(FLOOR_W, 0.34, 0.36), frame_mat)
	_add_box_mesh(walls, "NorthLightStrip", Vector3(0.0, 2.36, FLOOR_MIN_Z + 0.16), Vector3(FLOOR_W - 2.0, 0.07, 0.06), strip_glow)
	for x in [-9.8, -5.0, 0.0, 5.0, 9.8]:
		_add_box_mesh(walls, "NorthMullion_%d" % int(x * 10), Vector3(x, 1.35, FLOOR_MIN_Z), Vector3(0.22, 2.70, 0.34), frame_mat)

	# West & East walls: medium-low dado + panoramic side glass (clear sightlines)
	for side: float in [-1.0, 1.0]:
		var sname := "West" if side < 0.0 else "East"
		var wx: float = side * FLOOR_HALF_W
		_add_box_mesh(walls, sname + "Base", Vector3(wx, 0.42, FLOOR_CENTER_Z), Vector3(0.30, 0.84, FLOOR_D), wall_mat)
		_add_box_mesh(walls, sname + "Glass", Vector3(wx, 1.25, FLOOR_CENTER_Z), Vector3(0.08, 0.84, FLOOR_D - 1.0), glass_mat)
		_add_box_mesh(walls, sname + "TopRail", Vector3(wx, 1.72, FLOOR_CENTER_Z), Vector3(0.24, 0.14, FLOOR_D), frame_mat)
		_add_box_mesh(walls, sname + "LightStrip", Vector3(wx - side * 0.13, 1.66, FLOOR_CENTER_Z), Vector3(0.05, 0.06, FLOOR_D - 2.4), strip_glow)
		for z: float in [-7.8, -2.0, 4.0, 9.8]:
			_add_box_mesh(walls, "%sPost_%d" % [sname, int(z * 10)], Vector3(wx, 0.90, z), Vector3(0.26, 1.80, 0.26), frame_mat)

	# South wall: very low safety curb + low glass rail so isometric camera is never blocked
	_add_box_mesh(walls, "SouthCurb", Vector3(0.0, 0.18, FLOOR_MAX_Z), Vector3(FLOOR_W, 0.36, 0.28), frame_mat)
	_add_box_mesh(walls, "SouthGlass", Vector3(0.0, 0.52, FLOOR_MAX_Z), Vector3(FLOOR_W - 0.8, 0.34, 0.06), glass_mat)
	_add_box_mesh(walls, "SouthRail", Vector3(0.0, 0.72, FLOOR_MAX_Z), Vector3(FLOOR_W, 0.08, 0.16), wall_mat)


# --- 3. Clean Ceiling Light Strips & Overhead Soft Lights ---

func _build_overhead_lighting() -> void:
	var lights_root := Node3D.new()
	lights_root.name = "OverheadLights"
	add_child(lights_root)

	var main_light := OmniLight3D.new()
	main_light.name = "CenterLabLight"
	main_light.position = Vector3(0.0, 5.6, FLOOR_CENTER_Z)
	main_light.light_color = Color(0.92, 0.96, 1.0)
	main_light.light_energy = 1.4
	main_light.omni_range = 24.0
	main_light.shadow_enabled = false
	lights_root.add_child(main_light)

	var dock_light_n := OmniLight3D.new()
	dock_light_n.name = "DockingLightNorth"
	dock_light_n.position = Vector3(0.25, 2.4, -3.5)
	dock_light_n.light_color = Color(0.40, 0.90, 1.0)
	dock_light_n.light_energy = 0.85
	dock_light_n.omni_range = 8.5
	dock_light_n.shadow_enabled = false
	lights_root.add_child(dock_light_n)

	var dock_light_s := OmniLight3D.new()
	dock_light_s.name = "DockingLightSouth"
	dock_light_s.position = Vector3(0.0, 2.2, 4.6)
	dock_light_s.light_color = Color(0.40, 0.90, 1.0)
	dock_light_s.light_energy = 0.85
	dock_light_s.omni_range = 8.5
	dock_light_s.shadow_enabled = false
	lights_root.add_child(dock_light_s)

	var color_accent := OmniLight3D.new()
	color_accent.name = "ColorPodLight"
	color_accent.position = Vector3(-6.2, 2.2, 0.5)
	color_accent.light_color = Color(0.76, 0.96, 0.92)
	color_accent.light_energy = 0.75
	color_accent.omni_range = 6.5
	color_accent.shadow_enabled = false
	lights_root.add_child(color_accent)

	var coop_accent := OmniLight3D.new()
	coop_accent.name = "CoopTermLight"
	coop_accent.position = Vector3(6.8, 2.2, 0.5)
	coop_accent.light_color = Color(0.64, 0.88, 1.0)
	coop_accent.light_energy = 0.75
	coop_accent.omni_range = 6.5
	coop_accent.shadow_enabled = false
	lights_root.add_child(coop_accent)


# --- 4. Functional Interactive Stations ---

func _create_station(
	node_name: String,
	station_type: String,
	pos: Vector3,
	title: String,
	hint: String,
	detail: String,
	accent: Color,
	col_size: Vector3,
	col_offset: Vector3,
	radius_bonus: float = 0.75
) -> LabStation:
	var st := LabStation.new()
	st.name = node_name
	st.position = pos
	st.station_type = station_type
	st.hover_title = title
	st.hover_hint = hint
	st.hover_detail = detail
	st.hover_accent = accent
	st.collision_layer = (1 << 1) | (1 << 4) # Layer 2 obstacle + Layer 5 interactable
	st.collision_mask = 0
	st.add_to_group("interactables")
	st.set_meta("interact_type", station_type)
	st.set_meta("interact_radius_bonus", radius_bonus)
	add_child(st)

	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = col_size
	cs.shape = bs
	cs.position = col_offset
	st.add_child(cs)

	_stations[station_type] = st
	_register_tutorial_hidden_node(st)
	return st


func _build_stations() -> void:
	var body_metal := _make_metal_tile_mat(
		Color(0.80, 0.85, 0.90, 1.0),
		Color(0.42, 0.50, 0.60, 1.0),
		1.4,
		0.45,
		0.28,
		0.25,
		0.60
	)
	var dark_metal := _make_solid_mat(Color(0.20, 0.25, 0.32, 1.0), 0.35, 0.55)
	var glass_mat := _make_glass_mat(Color(0.55, 0.86, 0.98, 0.28))

	# 1. 凝胶调色舱 (Slime Color Pod) at (-6.2, 0, 0.5)
	var color_pod := _create_station(
		"SlimeColorPod",
		"lab_color_pod",
		Vector3(-6.2, 0.0, 0.5),
		"凝胶调色舱",
		"左键点击自定义史莱姆皮肤颜色",
		"可实时调制凝胶色素配比，改变实验体 #07 的体表色泽（联机可见）。",
		Color(0.62, 0.96, 0.78),
		Vector3(1.8, 2.0, 1.8),
		Vector3(0.0, 1.0, 0.0),
		0.85
	)
	_add_cyl_mesh(color_pod, "PodBase", Vector3(0.0, 0.18, 0.0), 0.88, 0.96, 0.36, dark_metal, 24)
	_add_cyl_mesh(color_pod, "PodRim", Vector3(0.0, 0.38, 0.0), 0.92, 0.92, 0.08, body_metal, 24)
	_add_cyl_mesh(color_pod, "PodGlass", Vector3(0.0, 1.12, 0.0), 0.74, 0.74, 1.42, glass_mat, 24)
	_add_cyl_mesh(color_pod, "PodCap", Vector3(0.0, 1.88, 0.0), 0.86, 0.80, 0.16, dark_metal, 24)
	# 3 glowing cyan-magenta-gold pigment vials inside the pod
	var vial_specs := [
		[Vector3(-0.28, 0.95, 0.16), Color(0.22, 0.92, 0.96)],
		[Vector3(0.28, 1.05, 0.16), Color(0.95, 0.36, 0.78)],
		[Vector3(0.0, 1.12, -0.26), Color(0.98, 0.82, 0.24)],
	]
	_vial_glow_mats.clear()
	for i in range(vial_specs.size()):
		var vpos: Vector3 = vial_specs[i][0]
		var vcol: Color = vial_specs[i][1]
		var vmat := _make_emissive_mat(vcol, 1.35)
		_vial_glow_mats.append(vmat)
		_add_cyl_mesh(color_pod, "Vial_%d" % i, vpos, 0.13, 0.13, 0.72, vmat, 14)
		_add_cyl_mesh(color_pod, "VialCap_%d" % i, vpos + Vector3(0.0, 0.40, 0.0), 0.14, 0.14, 0.08, dark_metal, 14)

	# 2. 联机通讯台 (Co-op Comms Terminal) at (6.8, 0, 0.5)
	var coop_term := _create_station(
		"CoopCommsTerminal",
		"lab_coop_terminal",
		Vector3(6.8, 0.0, 0.5),
		"联机通讯台",
		"左键点击创建或加入联机房间",
		"建立局域网协同观测链路，与同伴共同进入第 1 层世界探险。",
		Color(0.54, 0.84, 1.0),
		Vector3(1.8, 2.0, 1.6),
		Vector3(0.0, 1.0, 0.0),
		0.85
	)
	_add_box_mesh(coop_term, "DeskBase", Vector3(0.0, 0.46, 0.0), Vector3(1.48, 0.92, 0.86), dark_metal)
	_add_box_mesh(coop_term, "DeskTop", Vector3(0.0, 0.95, 0.0), Vector3(1.58, 0.08, 0.94), body_metal)
	var holo_mat := _make_emissive_mat(Color(0.36, 0.82, 1.0, 1.0), 1.4)
	_add_box_mesh(coop_term, "HoloScreen", Vector3(-0.22, 1.42, -0.10), Vector3(0.86, 0.62, 0.05), holo_mat, Vector3(-10.0, -12.0, 0.0))
	# Sleek rotating radar dish mounted on right side of console
	_radar_dish = Node3D.new()
	_radar_dish.name = "RadarDishAssembly"
	_radar_dish.position = Vector3(0.48, 1.02, -0.12)
	coop_term.add_child(_radar_dish)
	_add_cyl_mesh(_radar_dish, "RadarMast", Vector3(0.0, 0.34, 0.0), 0.06, 0.08, 0.68, dark_metal, 12)
	_add_cyl_mesh(_radar_dish, "RadarDish", Vector3(0.0, 0.72, 0.08), 0.42, 0.10, 0.16, body_metal, 18, Vector3(52.0, 0.0, 0.0))
	_add_cyl_mesh(_radar_dish, "RadarTip", Vector3(0.0, 0.82, 0.24), 0.05, 0.05, 0.14, holo_mat, 10, Vector3(52.0, 0.0, 0.0))

	# 3. 外勤实操教程终端 (Lab Briefing / Interactive Tutorial Console) at (-4.6, 0, 5.4)
	var briefing := _create_station(
		"LabBriefingConsole",
		"lab_briefing",
		Vector3(-4.6, 0.0, 5.4),
		"外勤实操教程",
		"左键点击启动交互式实操教程（可随时退出）",
		"启动后将清理实验室外围设施并保留停靠基地，逐步引导掌握视角与地图、资源采集、工作台锻造、研钵研磨、液体调配与魔杖注液、实战对抗以及跃迁核心充能全流程。",
		Color(0.96, 0.84, 0.42),
		Vector3(1.1, 1.4, 1.1),
		Vector3(0.0, 0.7, 0.0),
		0.75
	)
	var warm_glow := _make_emissive_mat(Color(1.0, 0.88, 0.56, 1.0), 1.2)
	_add_cyl_mesh(briefing, "LecternFoot", Vector3(0.0, 0.06, 0.0), 0.36, 0.44, 0.12, dark_metal, 16)
	_add_cyl_mesh(briefing, "LecternPillar", Vector3(0.0, 0.55, 0.0), 0.10, 0.13, 0.90, body_metal, 14)
	_add_box_mesh(briefing, "LecternDesk", Vector3(0.0, 1.04, 0.02), Vector3(0.74, 0.08, 0.54), dark_metal, Vector3(28.0, 20.0, 0.0))
	_add_box_mesh(briefing, "BriefingSheet", Vector3(0.0, 1.08, 0.04), Vector3(0.56, 0.03, 0.40), warm_glow, Vector3(28.0, 20.0, 0.0))


# --- 5. Training Dummy at (4.8, 0, 5.4) ---

func _build_training_dummy() -> void:
	var dummy: Node3D = null
	if TRAINING_DUMMY_SCENE != null:
		dummy = TRAINING_DUMMY_SCENE.instantiate() as Node3D
	else:
		dummy = preload("res://scripts/world/training_dummy.gd").new()
	if dummy != null:
		dummy.name = "LabTrainingDummy"
		dummy.position = Vector3(4.8, 0.0, 5.4)
		dummy.rotation_degrees = Vector3(0.0, -135.0, 0.0)
		add_child(dummy)
		_register_tutorial_hidden_node(dummy)
