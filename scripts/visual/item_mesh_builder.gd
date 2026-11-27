class_name ItemMeshBuilder
extends RefCounted

# Builds rich multi-part 3D Node3D models for every item_id in ItemDatabase.
# Uses crisp binary 2-tone cel shading consistently in the 3D world (PhysicalItem),
# inventory slots/previews, crafting previews, and brewing minigame ingredients!
static var _toon_shader: Shader = null
static var _toon_alpha_shader: Shader = null

static func get_toon_shader() -> Shader:
	if _toon_shader == null:
		_toon_shader = load("res://shaders/item_toon.gdshader") as Shader
	return _toon_shader

static func get_toon_alpha_shader() -> Shader:
	if _toon_alpha_shader == null:
		_toon_alpha_shader = load("res://shaders/item_toon_alpha.gdshader") as Shader
	return _toon_alpha_shader

static func make_toon_material(
		col: Color,
		emission_col: Color = Color.BLACK,
		emission_strength: float = 0.0,
		spec_strength: float = 0.25,
		rim_strength: float = 0.18) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = get_toon_shader()
	mat.set_shader_parameter("albedo_color", Color(col.r, col.g, col.b, 1.0))
	mat.set_shader_parameter("emission_color", Color(emission_col.r, emission_col.g, emission_col.b, 1.0))
	mat.set_shader_parameter("emission_strength", emission_strength)
	mat.set_shader_parameter("spec_strength", spec_strength)
	mat.set_shader_parameter("rim_strength", rim_strength)
	return mat

static func make_toon_alpha_material(
		col: Color,
		emission_col: Color = Color.BLACK,
		emission_strength: float = 0.0,
		spec_strength: float = 0.55,
		rim_strength: float = 0.35) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = get_toon_alpha_shader()
	mat.set_shader_parameter("albedo_color", col)
	mat.set_shader_parameter("emission_color", Color(emission_col.r, emission_col.g, emission_col.b, 1.0))
	mat.set_shader_parameter("emission_strength", emission_strength)
	mat.set_shader_parameter("spec_strength", spec_strength)
	mat.set_shader_parameter("rim_strength", rim_strength)
	return mat

static func build_item_visual(item_id: String, scale_factor: float = 1.0) -> Node3D:
	var root := Node3D.new()
	root.name = "ItemVisual_" + item_id
	var def := ItemDatabase.get_item(item_id)
	var col := def.color if def != null else Color.WHITE
	var shape_type := def.shape_type if def != null else "box"

	var main_mat := make_toon_material(col)

	match item_id:
		"mat_crystal":
			main_mat = make_toon_material(col, col, 0.35, 0.65, 0.36)
			_add_prism(root, Vector3(0, 0.16, 0), Vector3(0.0, 0.0, 0.0), 0.11, 0.34, main_mat)
			_add_prism(root, Vector3(0.11, 0.10, 0.04), Vector3(0.18, 0.4, -0.35), 0.075, 0.24, main_mat)
			_add_prism(root, Vector3(-0.10, 0.09, -0.05), Vector3(-0.22, -0.5, 0.30), 0.07, 0.21, main_mat)
		"mat_resin":
			main_mat = make_toon_material(col, col, 0.18, 0.52, 0.28)
			var s1 := SphereMesh.new(); s1.radius = 0.14; s1.height = 0.28
			_add_mesh(root, s1, Vector3(0, 0.12, 0), Vector3.ZERO, main_mat)
			var c1 := CylinderMesh.new(); c1.top_radius = 0.02; c1.bottom_radius = 0.12; c1.height = 0.20
			_add_mesh(root, c1, Vector3(0, 0.25, 0), Vector3.ZERO, main_mat)
			var s2 := SphereMesh.new(); s2.radius = 0.08; s2.height = 0.16
			_add_mesh(root, s2, Vector3(0.11, 0.08, 0.06), Vector3.ZERO, main_mat)
		"mat_gel":
			main_mat = make_toon_material(col, col, 0.24, 0.48, 0.28)
			var berry := SphereMesh.new(); berry.radius = 0.17; berry.height = 0.30
			_add_mesh(root, berry, Vector3(0, 0.15, 0), Vector3.ZERO, main_mat)
			var stem_mat := make_toon_material(Color(0.16, 0.48, 0.26), Color.BLACK, 0.0, 0.15, 0.12)
			var cap := CylinderMesh.new(); cap.top_radius = 0.04; cap.bottom_radius = 0.10; cap.height = 0.08
			_add_mesh(root, cap, Vector3(0, 0.30, 0), Vector3.ZERO, stem_mat)
		"mat_moss":
			main_mat = make_toon_material(col, Color.BLACK, 0.0, 0.08, 0.14)
			var offsets := [
				Vector3(0, 0.10, 0), Vector3(0.11, 0.07, 0.05),
				Vector3(-0.11, 0.07, 0.04), Vector3(0.03, 0.07, -0.10),
				Vector3(-0.06, 0.12, -0.04),
			]
			for i in range(offsets.size()):
				var sm := SphereMesh.new()
				var r := 0.11 if i == 0 else 0.085
				sm.radius = r
				sm.height = r * 1.4
				_add_mesh(root, sm, offsets[i], Vector3.ZERO, main_mat)
		"mat_wood":
			main_mat = make_toon_material(col, Color.BLACK, 0.0, 0.08, 0.10)
			var log_m := CylinderMesh.new(); log_m.top_radius = 0.10; log_m.bottom_radius = 0.12; log_m.height = 0.44
			_add_mesh(root, log_m, Vector3(0, 0.11, 0), Vector3(0, 0.25, PI * 0.5), main_mat)
			var cut_mat := make_toon_material(Color(0.84, 0.68, 0.45), Color.BLACK, 0.0, 0.08, 0.10)
			var cap_m := CylinderMesh.new(); cap_m.top_radius = 0.085; cap_m.bottom_radius = 0.085; cap_m.height = 0.45
			_add_mesh(root, cap_m, Vector3(0, 0.11, 0), Vector3(0, 0.25, PI * 0.5), cut_mat)
			var knot := CylinderMesh.new(); knot.top_radius = 0.035; knot.bottom_radius = 0.055; knot.height = 0.14
			_add_mesh(root, knot, Vector3(-0.05, 0.18, 0.04), Vector3(0.3, 0, 0.6), main_mat)
		"mat_pebble":
			main_mat = make_toon_material(col, Color.BLACK, 0.0, 0.12, 0.12)
			var dark_stone := make_toon_material(col.darkened(0.14), Color.BLACK, 0.0, 0.10, 0.10)
			var light_stone := make_toon_material(col.lightened(0.08), Color.BLACK, 0.0, 0.16, 0.14)
			var p1 := SphereMesh.new()
			p1.radius = 0.10; p1.height = 0.13; p1.radial_segments = 8; p1.rings = 4
			_add_mesh(root, p1, Vector3(-0.04, 0.065, -0.02), Vector3(0.08, 0.42, -0.06), main_mat)
			var p2 := SphereMesh.new()
			p2.radius = 0.078; p2.height = 0.10; p2.radial_segments = 7; p2.rings = 4
			_add_mesh(root, p2, Vector3(0.09, 0.05, 0.035), Vector3(-0.10, 1.25, 0.12), dark_stone)
			var p3 := SphereMesh.new()
			p3.radius = 0.058; p3.height = 0.074; p3.radial_segments = 7; p3.rings = 3
			_add_mesh(root, p3, Vector3(-0.01, 0.037, 0.095), Vector3(0.12, -0.72, 0.05), light_stone)
		"gel_paste":
			main_mat = make_toon_material(col, col, 0.28, 0.55, 0.30)
			var blob := SphereMesh.new(); blob.radius = 0.16; blob.height = 0.20
			_add_mesh(root, blob, Vector3(0, 0.09, 0), Vector3.ZERO, main_mat)
		"fuel":
			main_mat = make_toon_material(col, col, 0.50, 0.55, 0.32)
			var core := CylinderMesh.new(); core.top_radius = 0.09; core.bottom_radius = 0.09; core.height = 0.28
			_add_mesh(root, core, Vector3(0, 0.16, 0), Vector3.ZERO, main_mat)
			var cap_mat := make_toon_material(Color(0.28, 0.32, 0.38), Color.BLACK, 0.0, 0.55, 0.25)
			var cap_b := CylinderMesh.new(); cap_b.top_radius = 0.11; cap_b.bottom_radius = 0.11; cap_b.height = 0.05
			_add_mesh(root, cap_b, Vector3(0, 0.03, 0), Vector3.ZERO, cap_mat)
			_add_mesh(root, cap_b, Vector3(0, 0.29, 0), Vector3.ZERO, cap_mat)
		"potion_jump", "potion_heal", "glass_vial":
			var glass_mat := make_toon_alpha_material(Color(0.75, 0.92, 1.0, 0.45), Color.BLACK, 0.0, 0.70, 0.45)
			var body := SphereMesh.new(); body.radius = 0.14; body.height = 0.26
			_add_mesh(root, body, Vector3(0, 0.13, 0), Vector3.ZERO, glass_mat)
			# Alpha-blended glass does not cast shadows in Godot 4; add a grounded shadow proxy
			# so potions & glass vials cast a solid shadow attached to their base rather than only the cork.
			var shadow_proxy := MeshInstance3D.new()
			shadow_proxy.name = "BottleShadowProxy"
			var sp_mesh := SphereMesh.new(); sp_mesh.radius = 0.135; sp_mesh.height = 0.25
			shadow_proxy.mesh = sp_mesh
			shadow_proxy.position = Vector3(0, 0.13, 0)
			shadow_proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			root.add_child(shadow_proxy)
			var neck := CylinderMesh.new(); neck.top_radius = 0.055; neck.bottom_radius = 0.065; neck.height = 0.14
			_add_mesh(root, neck, Vector3(0, 0.28, 0), Vector3.ZERO, glass_mat)
			var cork_mat := make_toon_material(Color(0.62, 0.44, 0.26), Color.BLACK, 0.0, 0.10, 0.10)
			var cork := CylinderMesh.new(); cork.top_radius = 0.05; cork.bottom_radius = 0.042; cork.height = 0.07
			_add_mesh(root, cork, Vector3(0, 0.37, 0), Vector3.ZERO, cork_mat)
			if item_id != "glass_vial":
				main_mat = make_toon_material(col, col, 0.38, 0.45, 0.25)
				var liq := SphereMesh.new(); liq.radius = 0.115; liq.height = 0.20
				_add_mesh(root, liq, Vector3(0, 0.11, 0), Vector3.ZERO, main_mat)
		"wood_bowl", "reinforced_bowl", "stone_mortar":
			main_mat = make_toon_material(col, Color.BLACK, 0.0, 0.18 if item_id == "stone_mortar" else 0.12, 0.16)
			# Base disc
			var base_m := CylinderMesh.new(); base_m.top_radius = 0.16; base_m.bottom_radius = 0.13; base_m.height = 0.05
			_add_mesh(root, base_m, Vector3(0, 0.025, 0), Vector3.ZERO, main_mat)
			# Segmented rim walls forming a real hollow 3D bowl!
			var segs := 10
			for i in range(segs):
				var ang := float(i) * TAU / float(segs)
				var wall := BoxMesh.new(); wall.size = Vector3(0.11, 0.16, 0.035)
				var pos := Vector3(cos(ang) * 0.165, 0.11, sin(ang) * 0.165)
				_add_mesh(root, wall, pos, Vector3(0.0, -ang + PI * 0.5, 0.0), main_mat)
			if item_id == "reinforced_bowl":
				var band_mat := make_toon_material(Color(0.95, 0.68, 0.22), Color.BLACK, 0.0, 0.55, 0.28)
				var band := TorusMesh.new(); band.inner_radius = 0.16; band.outer_radius = 0.195
				_add_mesh(root, band, Vector3(0, 0.12, 0), Vector3.ZERO, band_mat)
		"simple_workbench":
			main_mat = make_toon_material(col, Color.BLACK, 0.0, 0.12, 0.14)
			var top := BoxMesh.new(); top.size = Vector3(0.44, 0.06, 0.30)
			_add_mesh(root, top, Vector3(0, 0.26, 0), Vector3.ZERO, main_mat)
			var leg_mat := make_toon_material(col.darkened(0.22), Color.BLACK, 0.0, 0.10, 0.10)
			var leg := BoxMesh.new(); leg.size = Vector3(0.05, 0.24, 0.05)
			for lx in [-0.17, 0.17]:
				for lz in [-0.10, 0.10]:
					_add_mesh(root, leg, Vector3(lx, 0.12, lz), Vector3.ZERO, leg_mat)
			var vice_mat := make_toon_material(Color(0.45, 0.50, 0.58), Color.BLACK, 0.0, 0.55, 0.25)
			var vice := BoxMesh.new(); vice.size = Vector3(0.10, 0.07, 0.08)
			_add_mesh(root, vice, Vector3(0.12, 0.31, 0.06), Vector3.ZERO, vice_mat)
		"crude_axe":
			var axe_pivot := Node3D.new()
			axe_pivot.name = "CrudeAxePivot"
			axe_pivot.rotation = Vector3(0.0, 0.0, 0.24)
			root.add_child(axe_pivot)

			var wood_mat := make_toon_material(Color(0.56, 0.37, 0.21), Color.BLACK, 0.0, 0.10, 0.12)
			var stone_mat := make_toon_material(Color(0.58, 0.60, 0.59), Color.BLACK, 0.0, 0.18, 0.16)
			var edge_mat := make_toon_material(Color(0.70, 0.72, 0.71), Color.BLACK, 0.0, 0.35, 0.22)
			var lash_mat := make_toon_material(Color(0.76, 0.50, 0.22), Color.BLACK, 0.0, 0.14, 0.14)

			# Wooden shaft/handle
			var shaft := CylinderMesh.new()
			shaft.top_radius = 0.025
			shaft.bottom_radius = 0.031
			shaft.height = 0.48
			shaft.radial_segments = 10
			_add_mesh(axe_pivot, shaft, Vector3(0.0, 0.24, 0.0), Vector3.ZERO, wood_mat)

			# Lower grip wrap
			var grip := CylinderMesh.new()
			grip.top_radius = 0.033
			grip.bottom_radius = 0.034
			grip.height = 0.075
			grip.radial_segments = 10
			_add_mesh(axe_pivot, grip, Vector3(0.0, 0.085, 0.0), Vector3.ZERO, lash_mat)

			# Faceted stone axe head body + rear poll
			var head_body := BoxMesh.new()
			head_body.size = Vector3(0.115, 0.11, 0.066)
			_add_mesh(axe_pivot, head_body, Vector3(0.042, 0.39, 0.0), Vector3.ZERO, stone_mat)

			var head_poll := BoxMesh.new()
			head_poll.size = Vector3(0.052, 0.082, 0.058)
			_add_mesh(axe_pivot, head_poll, Vector3(-0.040, 0.39, 0.0), Vector3.ZERO, stone_mat)

			# Beveled wedge cutting edge pointing along +X
			var blade_edge := PrismMesh.new()
			blade_edge.left_to_right = 0.5
			blade_edge.size = Vector3(0.064, 0.078, 0.126)
			_add_mesh(axe_pivot, blade_edge, Vector3(0.132, 0.39, 0.0), Vector3(PI * 0.5, 0.0, -PI * 0.5), edge_mat)

			# Warm amber/brown lashing wrap around the head-shaft joint
			var collar_bot := CylinderMesh.new()
			collar_bot.top_radius = 0.042
			collar_bot.bottom_radius = 0.039
			collar_bot.height = 0.038
			collar_bot.radial_segments = 10
			_add_mesh(axe_pivot, collar_bot, Vector3(0.0, 0.335, 0.0), Vector3.ZERO, lash_mat)

			var collar_top := CylinderMesh.new()
			collar_top.top_radius = 0.037
			collar_top.bottom_radius = 0.041
			collar_top.height = 0.030
			collar_top.radial_segments = 10
			_add_mesh(axe_pivot, collar_top, Vector3(0.0, 0.445, 0.0), Vector3.ZERO, lash_mat)

			var cross_lash := BoxMesh.new()
			cross_lash.size = Vector3(0.105, 0.022, 0.078)
			_add_mesh(axe_pivot, cross_lash, Vector3(0.005, 0.39, 0.0), Vector3(0.0, 0.0, 0.52), lash_mat)
			_add_mesh(axe_pivot, cross_lash, Vector3(0.005, 0.39, 0.0), Vector3(0.0, 0.0, -0.52), lash_mat)
		_:
			var fallback: Mesh
			if shape_type == "sphere":
				var sm := SphereMesh.new(); sm.radius = 0.16; sm.height = 0.32
				fallback = sm
			else:
				var bm := BoxMesh.new(); bm.size = Vector3(0.26, 0.26, 0.26)
				fallback = bm
			_add_mesh(root, fallback, Vector3(0, 0.15, 0), Vector3.ZERO, main_mat)

	# Normalize all child meshes so the combined visual AABB bottom sits flush at y = 0.0
	var local_aabb := compute_local_aabb(root, false)
	if local_aabb.size != Vector3.ZERO and absf(local_aabb.position.y) > 0.0001:
		var y_shift := -local_aabb.position.y
		for child in root.get_children():
			if child is Node3D:
				(child as Node3D).position.y += y_shift

	if absf(scale_factor - 1.0) > 0.001:
		root.scale = Vector3.ONE * scale_factor
	return root

# Computes the combined AABB of all MeshInstance3D descendants in `node`'s local space.
# When `apply_root_scale` is true, scales the result by `node.scale` (useful for sizing colliders).
static func compute_local_aabb(node: Node3D, apply_root_scale: bool = true) -> AABB:
	var has_any := false
	var combined := AABB()
	var stack: Array = []
	for child in node.get_children():
		if child is Node3D:
			stack.append({"n": child, "xf": (child as Node3D).transform})
	while not stack.is_empty():
		var item: Dictionary = stack.pop_back()
		var n: Node3D = item["n"]
		var xf: Transform3D = item["xf"]
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh != null and mi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
				var transformed := xf * mi.mesh.get_aabb()
				if not has_any:
					combined = transformed
					has_any = true
				else:
					combined = combined.merge(transformed)
		for c in n.get_children():
			if c is Node3D:
				stack.append({"n": c, "xf": xf * (c as Node3D).transform})
	if not has_any:
		return AABB()
	if apply_root_scale and node.scale != Vector3.ONE:
		combined = Transform3D(Basis.from_scale(node.scale), Vector3.ZERO) * combined
	return combined

static func _add_prism(parent: Node3D, pos: Vector3, rot: Vector3, radius: float, height: float, mat: Material) -> void:
	var cm := CylinderMesh.new()
	cm.radial_segments = 6
	cm.top_radius = radius * 0.25
	cm.bottom_radius = radius
	cm.height = height
	_add_mesh(parent, cm, pos, rot, mat)

static func _add_mesh(parent: Node3D, mesh: Mesh, pos: Vector3, rot: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.rotation = rot
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	parent.add_child(mi)
