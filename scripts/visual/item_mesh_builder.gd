class_name ItemMeshBuilder
extends RefCounted

# Builds rich multi-part 3D Node3D models for every item_id in ItemDatabase.
# Uses crisp binary 2-tone cel shading consistently in the 3D world (PhysicalItem),
# inventory slots/previews, crafting previews, and brewing minigame ingredients!
static var _toon_shader: Shader = null
static var _toon_alpha_shader: Shader = null
static var _canvas: StandardMaterial3D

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

# Shared world proportions for a loose stack or the single item in a Slime's grip.
static func build_world_visual(item_id: String, count := 1) -> Node3D:
	const ResourceArt := preload("res://scripts/world/magic_resource_art.gd")
	var def := ItemDatabase.get_item(item_id)
	var volume := maxf(0.15, def.volume_units * count)
	var scale_factor := clampf(pow(volume, 1.0 / 3.0) * 1.365, 0.88, 2.55)
	if def.is_melee() or def.is_wand():
		# Keep long tools about a metre tall across tiers, independent of inventory volume.
		scale_factor = 2.1
	elif def.category in ["tool", "weapon"]:
		scale_factor *= 1.35
	elif def.category == "material":
		scale_factor *= 1.30
	if item_id in ["perfect_seed", "thorn_seed"]:
		scale_factor *= 0.68
	if item_id == "old_backpack":
		scale_factor = 1.0 # The imported satchel and its hanging strap are in metres.
	if item_id in ResourceArt.IDS:
		var root := Node3D.new()
		ResourceArt.build(root, item_id, true)
		root.scale = Vector3.ONE * scale_factor
		return root
	return build_item_visual(item_id, scale_factor)

static func build_item_visual(item_id: String, scale_factor: float = 1.0, broken_distiller := false) -> Node3D:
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
		"mat_bubble_fruit", "mat_adhesive_fruit", "mat_extension_leaf", "mat_flame_petal", "mat_night_frost_fruit", "mat_ink_sac", "mat_reef_shell", "mat_gravity_stone", "mat_purification_leaf":
			preload("res://scripts/world/magic_resource_art.gd").build(root, item_id, true)
		"mat_float_sac":
			var sac_mat := make_toon_alpha_material(Color(col.r, col.g, col.b, 0.56), col, 0.22, 0.65, 0.48)
			var sac_body := SphereMesh.new(); sac_body.radius = 0.16; sac_body.height = 0.28
			_add_mesh(root, sac_body, Vector3(0, 0.14, 0), Vector3.ZERO, sac_mat)
			var shadow_proxy := MeshInstance3D.new()
			shadow_proxy.name = "FloatSacShadowProxy"
			var sp_mesh := SphereMesh.new(); sp_mesh.radius = 0.15; sp_mesh.height = 0.26
			shadow_proxy.mesh = sp_mesh
			shadow_proxy.position = Vector3(0, 0.14, 0)
			shadow_proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			root.add_child(shadow_proxy)
			var inner_mat := make_toon_alpha_material(Color(0.86, 0.98, 1.0, 0.38), Color(0.86, 0.98, 1.0), 0.28, 0.45, 0.30)
			var inner_bubble := SphereMesh.new(); inner_bubble.radius = 0.095; inner_bubble.height = 0.16
			_add_mesh(root, inner_bubble, Vector3(-0.02, 0.16, 0.02), Vector3.ZERO, inner_mat)
			var stem_mat := make_toon_material(Color("#4c8e99"), Color.BLACK, 0.0, 0.20, 0.15)
			var neck := CylinderMesh.new(); neck.top_radius = 0.032; neck.bottom_radius = 0.055; neck.height = 0.055
			_add_mesh(root, neck, Vector3(0, 0.285, 0), Vector3.ZERO, stem_mat)
			var tie_band := TorusMesh.new(); tie_band.inner_radius = 0.024; tie_band.outer_radius = 0.044
			_add_mesh(root, tie_band, Vector3(0, 0.28, 0), Vector3.ZERO, make_toon_material(Color("#366b78"), Color.BLACK, 0.0, 0.18, 0.12))
			var stem_tip := CylinderMesh.new(); stem_tip.top_radius = 0.014; stem_tip.bottom_radius = 0.026; stem_tip.height = 0.065
			_add_mesh(root, stem_tip, Vector3(0.015, 0.335, 0), Vector3(0.0, 0.0, -0.32), stem_mat)
		"mat_blaze_core":
			var ember := SphereMesh.new()
			ember.radius = 0.095
			ember.height = 0.25
			_add_mesh(root, ember, Vector3.UP * 0.15, Vector3.ZERO, make_toon_material(Color("#fff295"), col, 1.1))
			var lobe := CylinderMesh.new()
			lobe.bottom_radius = 0.065
			lobe.top_radius = 0.003
			lobe.height = 0.24
			var petal_mat := make_toon_material(Color("#ea4917"), col, 0.3)
			for i in 5:
				var angle := TAU * i / 5.0
				_add_mesh(root, lobe, Vector3(0, 0.12, 0.09).rotated(Vector3.UP, angle), Vector3(0.35, angle, 0), petal_mat)
		"mat_rhino_horn":
			var base := CylinderMesh.new()
			base.bottom_radius = 0.095
			base.top_radius = 0.06
			base.height = 0.15
			_add_mesh(root, base, Vector3.UP * 0.075, Vector3.ZERO, make_toon_material(col))
			var prong := CylinderMesh.new()
			prong.bottom_radius = 0.045
			prong.top_radius = 0.005
			prong.height = 0.22
			var ivory := make_toon_material(Color("#f5dfaa"))
			for side in [-1, 1]:
				_add_mesh(root, prong, Vector3(side * 0.065, 0.23, 0), Vector3(0, 0, -side * 0.42), ivory)
		"mat_tiger_elytron":
			var wing := SphereMesh.new()
			wing.radius = 0.115
			wing.height = 0.36
			var wing_mat := make_toon_material(col, Color.BLACK, 0.0, 0.65)
			var band := make_toon_material(Color("#ffb53c"), Color("#d5751c"), 0.18)
			var shell := MeshInstance3D.new()
			shell.mesh = wing
			shell.material_override = wing_mat
			shell.position.y = 0.074
			shell.rotation.x = PI * 0.5
			shell.scale.z = 0.48
			root.add_child(shell)
			for i in [-1, 0, 1]:
				var bar := BoxMesh.new()
				bar.size = Vector3(0.19 if i == 0 else 0.165, 0.028, 0.024)
				_add_mesh(root, bar, Vector3(0, 0.116 - absf(i) * 0.006, i * 0.075), Vector3(0, -0.45, 0), band)
		"mat_spore_sac":
			var pod_mat := make_toon_material(col, Color("#6e1a2e"), 0.14, 0.34, 0.26)
			var pod_dark := make_toon_material(Color("#7a2238"), Color.BLACK, 0.0, 0.20, 0.18)
			var pore_mat := make_toon_material(Color("#f4cf7a"), Color("#f4b856"), 0.58, 0.42, 0.30)
			var stem_mat := make_toon_material(Color("#4f5d38"), Color.BLACK, 0.0, 0.14, 0.12)
			var pod_body := SphereMesh.new(); pod_body.radius = 0.155; pod_body.height = 0.27
			_add_mesh(root, pod_body, Vector3(0, 0.14, 0), Vector3.ZERO, pod_mat)
			var pod_base := SphereMesh.new(); pod_base.radius = 0.135; pod_base.height = 0.14
			_add_mesh(root, pod_base, Vector3(0, 0.075, 0), Vector3.ZERO, pod_dark)
			var pore_positions := [
				Vector3(0.115, 0.175, 0.065),
				Vector3(-0.11, 0.165, 0.075),
				Vector3(0.025, 0.195, -0.12),
				Vector3(-0.085, 0.115, -0.105),
				Vector3(0.095, 0.105, -0.075),
				Vector3(-0.015, 0.135, 0.138),
			]
			for i in range(pore_positions.size()):
				var pore := SphereMesh.new()
				var pr := 0.028 if (i % 2 == 0) else 0.022
				pore.radius = pr
				pore.height = pr * 1.6
				_add_mesh(root, pore, pore_positions[i], Vector3.ZERO, pore_mat)
			var calyx := CylinderMesh.new(); calyx.top_radius = 0.036; calyx.bottom_radius = 0.072; calyx.height = 0.055
			_add_mesh(root, calyx, Vector3(0, 0.275, 0), Vector3.ZERO, stem_mat)
			var stalk := CylinderMesh.new(); stalk.top_radius = 0.016; stalk.bottom_radius = 0.026; stalk.height = 0.075
			_add_mesh(root, stalk, Vector3(0.014, 0.33, 0.0), Vector3(0.0, 0.0, -0.28), stem_mat)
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
		"potion_jump", "potion_heal", "bubble_water", "adhesion_juice", "extension_juice", "burning_juice", "frost_juice", "gravity_juice", "blind_juice", "armor_juice", "armor_elixir", "crystal_slurry", "crystal_thorn_liquid", "frost_shard_mixture", "flame_oil", "shadow_corrosion_liquid", "spore_toxin", "concentrated_spore_elixir", "magic_glycerin", "glass_vial", "cracked_glass_vial":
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
			if item_id == "cracked_glass_vial":
				apply_crack_overlay(root, 0)
			elif item_id != "glass_vial":
				main_mat = make_toon_material(col, col, 0.38, 0.45, 0.25)
				var liq := SphereMesh.new(); liq.radius = 0.115; liq.height = 0.20
				_add_mesh(root, liq, Vector3(0, 0.11, 0), Vector3.ZERO, main_mat)
		"resin_flask":
			var glass_mat := make_toon_alpha_material(Color(0.80, 0.93, 0.98, 0.45), Color.BLACK, 0.0, 0.70, 0.45)
			var resin_mat := make_toon_material(Color("#d9a252"), Color("#d9a252"), 0.12, 0.48, 0.28)
			var resin_dark := make_toon_material(Color("#b37a32"), Color.BLACK, 0.0, 0.36, 0.22)
			var body := SphereMesh.new(); body.radius = 0.165; body.height = 0.29
			_add_mesh(root, body, Vector3(0, 0.145, 0), Vector3.ZERO, glass_mat)
			var shadow_proxy := MeshInstance3D.new()
			shadow_proxy.name = "BottleShadowProxy"
			var sp_mesh := SphereMesh.new(); sp_mesh.radius = 0.16; sp_mesh.height = 0.28
			shadow_proxy.mesh = sp_mesh
			shadow_proxy.position = Vector3(0, 0.145, 0)
			shadow_proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			root.add_child(shadow_proxy)
			# Flared wide neck
			var neck := CylinderMesh.new(); neck.top_radius = 0.088; neck.bottom_radius = 0.068; neck.height = 0.13
			_add_mesh(root, neck, Vector3(0, 0.305, 0), Vector3.ZERO, glass_mat)
			# Amber resin shoulder collar, belly reinforcing band, and base rim
			var shoulder_ring := TorusMesh.new(); shoulder_ring.inner_radius = 0.064; shoulder_ring.outer_radius = 0.095
			_add_mesh(root, shoulder_ring, Vector3(0, 0.255, 0), Vector3.ZERO, resin_mat)
			var belly_band := TorusMesh.new(); belly_band.inner_radius = 0.148; belly_band.outer_radius = 0.174
			_add_mesh(root, belly_band, Vector3(0, 0.145, 0), Vector3.ZERO, resin_dark)
			var base_rim := CylinderMesh.new(); base_rim.top_radius = 0.122; base_rim.bottom_radius = 0.135; base_rim.height = 0.036
			_add_mesh(root, base_rim, Vector3(0, 0.018, 0), Vector3.ZERO, resin_dark)
			# Warm wide cork
			var cork_mat := make_toon_material(Color(0.68, 0.46, 0.25), Color.BLACK, 0.0, 0.10, 0.10)
			var cork := CylinderMesh.new(); cork.top_radius = 0.076; cork.bottom_radius = 0.064; cork.height = 0.075
			_add_mesh(root, cork, Vector3(0, 0.39, 0), Vector3.ZERO, cork_mat)
		"reef_flask":
			var glass_mat := make_toon_alpha_material(Color(0.72, 0.92, 0.96, 0.46), Color.BLACK, 0.0, 0.72, 0.46)
			var reef_mat := make_toon_material(Color("#5fa8a6"), Color("#5fa8a6"), 0.08, 0.42, 0.30)
			var reef_dark := make_toon_material(Color("#3b787a"), Color.BLACK, 0.0, 0.32, 0.22)
			var brass_mat := make_toon_material(Color("#d4a45a"), Color("#d4a45a"), 0.08, 0.60, 0.34)
			var coral_mat := make_toon_material(Color("#d97b66"), Color.BLACK, 0.0, 0.28, 0.20)
			# Larger pressure-vessel glass bulb
			var body := SphereMesh.new(); body.radius = 0.185; body.height = 0.32
			_add_mesh(root, body, Vector3(0, 0.165, 0), Vector3.ZERO, glass_mat)
			var shadow_proxy := MeshInstance3D.new()
			shadow_proxy.name = "BottleShadowProxy"
			var sp_mesh := SphereMesh.new(); sp_mesh.radius = 0.18; sp_mesh.height = 0.31
			shadow_proxy.mesh = sp_mesh
			shadow_proxy.position = Vector3(0, 0.165, 0)
			shadow_proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			root.add_child(shadow_proxy)
			# Stout reinforced neck
			var neck := CylinderMesh.new(); neck.top_radius = 0.078; neck.bottom_radius = 0.088; neck.height = 0.11
			_add_mesh(root, neck, Vector3(0, 0.335, 0), Vector3.ZERO, glass_mat)
			# Teal reef-shell base cradle, equatorial pressure band, protective ribs, and shoulder collar
			var base_cradle := CylinderMesh.new(); base_cradle.top_radius = 0.155; base_cradle.bottom_radius = 0.175; base_cradle.height = 0.048
			_add_mesh(root, base_cradle, Vector3(0, 0.024, 0), Vector3.ZERO, reef_dark)
			var eq_band := TorusMesh.new(); eq_band.inner_radius = 0.166; eq_band.outer_radius = 0.198
			_add_mesh(root, eq_band, Vector3(0, 0.165, 0), Vector3.ZERO, reef_mat)
			var shoulder_collar := TorusMesh.new(); shoulder_collar.inner_radius = 0.078; shoulder_collar.outer_radius = 0.118
			_add_mesh(root, shoulder_collar, Vector3(0, 0.295, 0), Vector3.ZERO, reef_mat)
			for i in range(4):
				var angle := float(i) * PI * 0.5 + PI * 0.25
				var rib := CylinderMesh.new(); rib.top_radius = 0.018; rib.bottom_radius = 0.022; rib.height = 0.23
				_add_mesh(root, rib, Vector3(cos(angle) * 0.172, 0.165, sin(angle) * 0.172), Vector3.ZERO, reef_dark)
			# Brass rim + metallic/coral-capped stopper
			var brass_rim := TorusMesh.new(); brass_rim.inner_radius = 0.068; brass_rim.outer_radius = 0.094
			_add_mesh(root, brass_rim, Vector3(0, 0.388, 0), Vector3.ZERO, brass_mat)
			var stopper := CylinderMesh.new(); stopper.top_radius = 0.068; stopper.bottom_radius = 0.058; stopper.height = 0.072
			_add_mesh(root, stopper, Vector3(0, 0.422, 0), Vector3.ZERO, brass_mat)
			var cap := CylinderMesh.new(); cap.top_radius = 0.052; cap.bottom_radius = 0.062; cap.height = 0.024
			_add_mesh(root, cap, Vector3(0, 0.464, 0), Vector3.ZERO, coral_mat)
		"float_raft":
			var wood_mat := make_toon_material(col, Color.BLACK, 0.0, 0.12, 0.14)
			var wood_dark := make_toon_material(col.darkened(0.20), Color.BLACK, 0.0, 0.10, 0.12)
			var rope_mat := make_toon_material(Color("#9689bf"), Color.BLACK, 0.0, 0.12, 0.14)
			var sac_mat := make_toon_alpha_material(Color(0.56, 0.85, 0.90, 0.68), Color("#8fd8e6"), 0.25, 0.62, 0.42)
			# Four lashed timber logs forming the raft deck
			for lx in [-0.15, -0.05, 0.05, 0.15]:
				var log_mesh := CylinderMesh.new()
				log_mesh.top_radius = 0.044
				log_mesh.bottom_radius = 0.046
				log_mesh.height = 0.48
				_add_mesh(root, log_mesh, Vector3(lx, 0.055, 0.0), Vector3(PI * 0.5, 0.0, 0.0), wood_mat if absf(lx) < 0.1 else wood_dark)
			# Two cross-battens + fiber rope lashings
			for lz in [-0.14, 0.14]:
				var batten := BoxMesh.new()
				batten.size = Vector3(0.40, 0.028, 0.048)
				_add_mesh(root, batten, Vector3(0.0, 0.105, lz), Vector3.ZERO, wood_dark)
				for rx in [-0.15, 0.15]:
					var tie := TorusMesh.new()
					tie.inner_radius = 0.036
					tie.outer_radius = 0.052
					_add_mesh(root, tie, Vector3(rx, 0.085, lz), Vector3(0.0, 0.0, PI * 0.5), rope_mat)
			# Two side-mounted buoyant float sacs
			for sx in [-0.23, 0.23]:
				var sac := SphereMesh.new()
				sac.radius = 0.085
				sac.height = 0.24
				_add_mesh(root, sac, Vector3(sx, 0.075, 0.0), Vector3(PI * 0.5, 0.0, 0.0), sac_mat)
				var shadow_proxy := MeshInstance3D.new()
				shadow_proxy.mesh = sac
				shadow_proxy.position = Vector3(sx, 0.075, 0.0)
				shadow_proxy.rotation = Vector3(PI * 0.5, 0.0, 0.0)
				shadow_proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
				root.add_child(shadow_proxy)
		"wood_bowl", "stone_mortar":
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
		"distiller":
			var frame_mat := make_toon_material(Color("#475554"), Color.BLACK, 0.0, 0.35, 0.25)
			var copper_mat := make_toon_material(Color("#c97e48"), Color.BLACK, 0.0, 0.58, 0.28)
			var brass_mat := make_toon_material(Color("#dfb560"), Color.BLACK, 0.0, 0.62, 0.25)
			var firebox_glow := Color("#ff8a36")
			var glow_mat := make_toon_material(firebox_glow, firebox_glow, 0.72)
			var glass_mat := make_toon_material(Color("#8be2f0"), Color("#56b8cc"), 0.28, 0.15, 0.12)
			if broken_distiller:
				frame_mat = make_toon_material(Color("#593932"))
				copper_mat = make_toon_material(Color("#995337"))
				brass_mat = make_toon_material(Color("#488276"))
				glow_mat = make_toon_material(Color("#251f24"))
				glass_mat = make_toon_material(Color("#869891"))
			var base := BoxMesh.new(); base.size = Vector3(0.46, 0.07, 0.32)
			_add_mesh(root, base, Vector3(0, 0.20, 0), Vector3.ZERO, frame_mat)
			var leg := BoxMesh.new(); leg.size = Vector3(0.055, 0.18, 0.055)
			for lx in [-0.18, 0.18]:
				for lz in [-0.11, 0.11]:
					_add_mesh(root, leg, Vector3(lx, 0.09, lz), Vector3.ZERO, frame_mat)
			# Firebox beneath boiler
			var firebox := CylinderMesh.new(); firebox.top_radius = 0.095; firebox.bottom_radius = 0.105; firebox.height = 0.11
			_add_mesh(root, firebox, Vector3(-0.09, 0.28, 0.0), Vector3.ZERO, frame_mat)
			var ember := SphereMesh.new(); ember.radius = 0.048; ember.height = 0.07
			_add_mesh(root, ember, Vector3(-0.09, 0.27, 0.065), Vector3.ZERO, glow_mat)
			# Copper boiler dome
			var boiler := SphereMesh.new(); boiler.radius = 0.105; boiler.height = 0.20
			_add_mesh(root, boiler, Vector3(-0.09, 0.40, 0.0), Vector3.ZERO, copper_mat)
			var neck := CylinderMesh.new(); neck.top_radius = 0.036; neck.bottom_radius = 0.052; neck.height = 0.09
			_add_mesh(root, neck, Vector3(-0.09, 0.51, 0.0), Vector3.ZERO, brass_mat)
			# Condenser coil arm leading to receiving crystal flask
			_rod(root, Vector3(-0.09, 0.545, 0.0), Vector3(0.03, 0.585, 0.0), 0.024, 0.022, copper_mat)
			if broken_distiller:
				# Snapped condenser, verdigris, and a listing splint across the rusty stand.
				_rod(root, Vector3(0.13, 0.40, 0.0), Vector3(0.19, 0.49, 0.0), 0.022, 0.018, brass_mat)
				_rod(root, Vector3(-0.09, 0.37, 0), Vector3(-0.09, 0.40, 0), 0.105, 0.11, brass_mat, 12)
				_block(root, Vector3(0, 0.12, 0.141), Vector3(0.43, 0.06, 0.03), Vector3(0, 0, -0.32), make_toon_material(Color("#ac794a")))
				for x in [-0.17, 0.17]:
					_block(root, Vector3(x, 0.12 - x * 0.33, 0.149), Vector3.ONE * 0.022, Vector3.ZERO, frame_mat)
			else:
				_rod(root, Vector3(0.03, 0.585, 0.0), Vector3(0.13, 0.44, 0.0), 0.022, 0.018, copper_mat)
			var flask := SphereMesh.new(); flask.radius = 0.072; flask.height = 0.15
			_add_mesh(root, flask, Vector3(0.13, 0.32, 0.0), Vector3.ZERO, glass_mat)
			var collar := TorusMesh.new(); collar.inner_radius = 0.042; collar.outer_radius = 0.058
			_add_mesh(root, collar, Vector3(0.13, 0.39, 0.0), Vector3.ZERO, brass_mat)
		"simple_workbench", "alchemy_workbench":
			main_mat = make_toon_material(col, Color.BLACK, 0.0, 0.12, 0.14)
			var top := BoxMesh.new(); top.size = Vector3(0.44, 0.06, 0.30)
			_add_mesh(root, top, Vector3(0, 0.26, 0), Vector3.ZERO, main_mat)
			var leg_mat := make_toon_material(col.darkened(0.22), Color.BLACK, 0.0, 0.10, 0.10)
			var leg := BoxMesh.new(); leg.size = Vector3(0.05, 0.24, 0.05)
			for lx in [-0.17, 0.17]:
				for lz in [-0.10, 0.10]:
					_add_mesh(root, leg, Vector3(lx, 0.12, lz), Vector3.ZERO, leg_mat)
			var vice_mat := make_toon_material(Color(0.45, 0.50, 0.58), Color.BLACK, 0.0, 0.55, 0.25)
			if item_id == "alchemy_workbench":
				var basin := CylinderMesh.new()
				basin.top_radius = 0.108
				basin.bottom_radius = 0.072
				basin.height = 0.075
				_add_mesh(root, basin, Vector3(-0.064, 0.327, 0.01), Vector3.ZERO, vice_mat)
				var rim := TorusMesh.new()
				rim.inner_radius = 0.091
				rim.outer_radius = 0.116
				_add_mesh(root, rim, Vector3(-0.064, 0.362, 0.01), Vector3.ZERO, main_mat)
				var crystal := SphereMesh.new()
				crystal.radius = 0.047
				crystal.height = 0.15
				crystal.radial_segments = 5
				crystal.rings = 2
				var glow := Color("#72e0eb")
				_add_mesh(root, crystal, Vector3(0.135, 0.362, -0.045), Vector3(0, 0, 0.24),
						make_toon_material(glow, glow, 0.45))
			else:
				var vice := BoxMesh.new()
				vice.size = Vector3(0.10, 0.07, 0.08)
				_add_mesh(root, vice, Vector3(0.12, 0.31, 0.06), Vector3.ZERO, vice_mat)
		"perfect_seed", "thorn_seed":
			var nut := SphereMesh.new()
			nut.radius = 0.14
			nut.height = 0.34
			nut.radial_segments = 7
			nut.rings = 3
			_add_mesh(root, nut, Vector3(0, 0.15, 0), Vector3(0, 0, 0.4), main_mat)
			_rod(root, Vector3(-0.05, 0.29, 0), Vector3(-0.13, 0.36, 0.02), 0.035, 0.005, make_toon_material(Color("#cb9ed7") if item_id == "thorn_seed" else Color("#90af66")))
		"ancient_wand":
			var bronze := make_toon_material(Color("#a78954"))
			var haft := make_toon_material(Color("#3f5a5e"))
			var grip := Vector3(-0.13, 0.023, 0)
			var crown := Vector3(0.09, 0.43, 0)
			_add_grip(root, grip.lerp(crown, 0.25))
			_rod(root, grip, crown, 0.037, 0.025, haft)
			var axis := (crown - grip).normalized()
			for band in [0.10, 0.34, 0.39]:
				var at := grip + axis * float(band)
				_rod(root, at, at + axis * 0.022, 0.043, 0.043, bronze)
			var gem := SphereMesh.new()
			gem.radius = 0.073
			gem.height = 0.20
			gem.radial_segments = 5
			gem.rings = 2
			_add_mesh(root, gem, crown + axis * 0.056, Vector3(0, 0, -0.49), main_mat)
		"perfect_branch", "simple_wand":
			var bark := make_toon_material(Color("#9e7551"))
			var tip := make_toon_material(Color("#cbac79"))
			var base := Vector3(-0.10, 0.023, 0)
			var fork := Vector3(0.04, 0.32, 0.02)
			_rod(root, base, fork, 0.032, 0.025, bark)
			_rod(root, fork, Vector3(0.15, 0.49, -0.01), 0.026, 0.009, tip)
			_rod(root, fork, Vector3(0.008, 0.44, 0.055), 0.019, 0.004, bark)
			if item_id == "simple_wand":
				_add_grip(root, base.lerp(fork, 0.35))
				var fiber := make_toon_material(Color("#b19bc1"))
				var axis := (fork - base).normalized()
				for i in 4:
					var at := fork - axis * (0.024 * i)
					_rod(root, at, at + axis * 0.018, 0.034, 0.033, fiber)
				_rod(root, fork, Vector3(0.19, 0.22, 0.012), 0.013, 0.005, fiber)
		"crude_pick", "refined_pick":
			var refined := item_id.begins_with("refined_")
			var haft := make_toon_material(Color("#956b46"))
			var binding := make_toon_material(Color("#c29762"))
			var flint := make_toon_material(Color("#708b95") if refined else Color("#7c8887"))
			var bright := make_toon_material(Color("#bacbd1") if refined else Color("#a5b1a5"))
			var grip := Vector3(-0.085, 0.012, 0)
			var joint := Vector3(0.045, 0.39, 0)
			_add_grip(root, grip.lerp(joint, 0.25))
			var axis := (joint - grip).normalized()
			_rod(root, grip, joint + axis * 0.055, 0.031, 0.026, haft)
			var elbow := joint + Vector3(0.13, -0.018, 0)
			_rod(root, joint - Vector3(0.13, 0.045, 0), joint, 0.014, 0.048, flint, 5)
			_rod(root, joint, elbow, 0.054, 0.034, bright, 5)
			_rod(root, elbow, elbow + Vector3(0.062, -0.096, 0), 0.034, 0.003, flint, 5)
			for offset in [-0.064, -0.032]:
				_rod(root, joint + axis * offset, joint + axis * (offset + 0.022), 0.04, 0.04, binding)
			if refined:
				var crystal := make_toon_material(Color("#75d9bf"), Color("#42f2c4"), 0.25)
				_block(root, joint + Vector3(0.0, 0.0, 0.047), Vector3(0.056, 0.056, 0.031), Vector3(0.0, 0.0, PI * 0.25), crystal)
		"mat_fiber":
			var fiber := make_toon_material(Color("#9989ab"))
			var pale := make_toon_material(Color("#cab2d0"))
			for i in 5:
				var angle := i * TAU / 5.0
				var offset := Vector3(0, sin(angle), cos(angle))
				var tip := Vector3(0.16 + i * 0.008, 0.09, 0) - offset * 0.055
				var middle := Vector3(0, 0.06, 0) + offset * 0.022
				var strand := pale if i % 2 == 0 else fiber
				_rod(root, Vector3(-0.18, 0.035, 0) + offset * 0.055, middle, 0.006, 0.019, strand, 5)
				_rod(root, middle, tip, 0.019, 0.004, strand, 5)
			_rod(root, Vector3(-0.03, 0.061, 0), Vector3(0.012, 0.064, 0), 0.045, 0.043, make_toon_material(Color("#ae885b")))
		"mat_metal":
			var ore := make_toon_material(Color("#707f81"))
			var copper := make_toon_material(Color("#c1956e"))
			_add_prism(root, Vector3(0, 0.058, 0), Vector3(0.24, 0.51, 0.56), 0.145, 0.18, ore)
			_add_prism(root, Vector3(0.085, 0.052, 0.04), Vector3(0.38, 0.19, -0.36), 0.092, 0.135, ore)
			_rod(root, Vector3(-0.065, 0.104, 0.041), Vector3(0.048, 0.154, -0.025), 0.025, 0.012, copper, 4)
			_rod(root, Vector3(0.057, 0.092, 0.095), Vector3(0.102, 0.116, 0.038), 0.018, 0.008, copper, 4)
		"mat_parts":
			var bronze := make_toon_material(Color("#ad8d61"))
			var ring := TorusMesh.new()
			ring.inner_radius = 0.06
			ring.outer_radius = 0.134
			ring.rings = 12
			ring.ring_segments = 6
			_add_mesh(root, ring, Vector3(0, 0.044, 0), Vector3.ZERO, bronze)
			for i in 8:
				var angle := TAU * i / 8.0
				_block(root, Vector3(cos(angle), 0.35, -sin(angle)) * 0.132, Vector3(0.056, 0.052, 0.047), Vector3(0, angle, 0), bronze)
		"cognition_crystal":
			var stone := make_toon_material(Color("#84cdc1"), Color("#6cb1ae"), 0.20)
			var frame := make_toon_material(Color("#be9e68"))
			var foot := Vector3(0, 0.05, 0)
			var waist := Vector3(0, 0.16, 0)
			_rod(root, foot, waist, 0.018, 0.099, stone, 5)
			_rod(root, waist, Vector3(0.018, 0.34, 0), 0.099, 0.008, stone, 5)
			var ring := TorusMesh.new()
			ring.inner_radius = 0.095
			ring.outer_radius = 0.113
			ring.rings = 12
			ring.ring_segments = 5
			_add_mesh(root, ring, waist, Vector3(0.25, 0, -0.36), frame)
		"advanced_platform":
			var iron := make_toon_material(Color("#566661"))
			var deck := make_toon_material(Color("#95a495"))
			var trim := make_toon_material(Color("#ba945c"))
			_block(root, Vector3(0, 0.38, 0), Vector3(0.82, 0.085, 0.54), Vector3.ZERO, deck)
			for x in [-0.31, 0.31]:
				_block(root, Vector3(x, 0.17, 0), Vector3(0.10, 0.34, 0.42), Vector3.ZERO, iron)
				_block(root, Vector3(x, 0.039, 0), Vector3(0.17, 0.078, 0.46), Vector3.ZERO, trim)
			_block(root, Vector3(0, 0.43, 0), Vector3(0.44, 0.035, 0.35), Vector3.ZERO, iron)
			_block(root, Vector3(0, 0.455, 0), Vector3(0.29, 0.024, 0.22), Vector3.ZERO, trim)
			for x in [-0.31, 0.31]:
				_rod(root, Vector3(x, 0.426, -0.13), Vector3(x, 0.51, -0.13), 0.055, 0.043, trim)
		"old_backpack":
			var pack := preload("res://assets/models/items/old_backpack.glb").instantiate()
			var satchel := pack.get_node("Satchel") as MeshInstance3D
			if _canvas == null:
				_canvas = satchel.get_active_material(0).duplicate()
				# Compensate for the green cast of the canopy without making the cloth glow at night.
				_canvas.albedo_color = Color(1.24, 1.12, 1.0)
				_canvas.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
			satchel.material_override = _canvas
			root.add_child(pack)
		"old_electronic_record":
			var shell := make_toon_material(Color("#65736d"))
			var bezel := make_toon_material(Color("#273942"))
			var screen := make_toon_material(Color("#439993"))
			var text := make_toon_material(Color("#b6fbda"), Color("#69daa0"), 0.55)
			var brass := make_toon_material(Color("#cea662"))
			_block(root, Vector3(0, 0.043, 0), Vector3(0.245, 0.086, 0.33), Vector3.ZERO, shell)
			_block(root, Vector3(0, 0.085, -0.028), Vector3(0.215, 0.025, 0.225), Vector3.ZERO, bezel)
			_block(root, Vector3(0, 0.099, -0.028), Vector3(0.18, 0.01, 0.189), Vector3.ZERO, screen)
			for i in 4:
				var width := 0.085 if i == 3 else 0.137
				_block(root, Vector3(-0.068 + width * 0.5, 0.106, -0.087 + i * 0.035), Vector3(width, 0.006, 0.012), Vector3.ZERO, text)
			for x in [-0.075, -0.025, 0.025, 0.075]:
				_block(root, Vector3(x, 0.09, 0.123), Vector3(0.033, 0.018, 0.031), Vector3.ZERO, brass if x > 0.05 else bezel)
		"recipe_scroll":
			var parchment := make_toon_material(Color("#d6c397"))
			var seal := make_toon_material(Color("#9e6653"))
			_block(root, Vector3(0, 0.04, 0), Vector3(0.205, 0.026, 0.26), Vector3.ZERO, parchment)
			for z in [-0.125, 0.125]:
				_rod(root, Vector3(-0.116, 0.049, z), Vector3(0.116, 0.049, z), 0.042, 0.042, parchment, 8)
			_block(root, Vector3(0.018, 0.057, 0), Vector3(0.033, 0.009, 0.24), Vector3.ZERO, seal)
			_rod(root, Vector3(0.012, 0.061, 0.02), Vector3(0.012, 0.076, 0.02), 0.037, 0.035, seal, 8)
		"crude_axe", "refined_axe":
			var refined := item_id == "refined_axe"
			var axe_pivot := Node3D.new()
			axe_pivot.name = "AxePivot" if refined else "CrudeAxePivot"
			axe_pivot.rotation = Vector3(0.0, 0.0, 0.24)
			root.add_child(axe_pivot)
			_add_grip(root, axe_pivot.transform * Vector3(0.0, 0.085, 0.0))

			var wood_mat := make_toon_material(Color(0.56, 0.37, 0.21), Color.BLACK, 0.0, 0.10, 0.12)
			var stone_mat := make_toon_material(Color("#8298a7") if refined else Color(0.58, 0.60, 0.59), Color.BLACK, 0.0, 0.18, 0.16)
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
			if refined:
				var crystal := make_toon_material(Color("#75d9bf"), Color("#42f2c4"), 0.25)
				_block(axe_pivot, Vector3(0.03, 0.39, 0.045), Vector3(0.056, 0.056, 0.026), Vector3(0.0, 0.0, PI * 0.25), crystal)
		"mat_ancient_core":
			var core_glow := make_toon_material(Color("#ffcf6e"), Color("#ff8f28"), 0.72, 0.55, 0.25)
			var frame_mat := make_toon_material(Color("#5a5d54"), Color.BLACK, 0.0, 0.42, 0.22)
			var bronze_mat := make_toon_material(Color("#a88b52"), Color.BLACK, 0.0, 0.52, 0.28)
			var core_sphere := SphereMesh.new()
			core_sphere.radius = 0.095
			core_sphere.height = 0.20
			core_sphere.radial_segments = 6
			core_sphere.rings = 3
			_add_mesh(root, core_sphere, Vector3(0.0, 0.14, 0.0), Vector3.ZERO, core_glow)
			var ring_h := TorusMesh.new()
			ring_h.inner_radius = 0.105
			ring_h.outer_radius = 0.138
			ring_h.rings = 10
			ring_h.ring_segments = 6
			_add_mesh(root, ring_h, Vector3(0.0, 0.14, 0.0), Vector3.ZERO, frame_mat)
			_add_mesh(root, ring_h, Vector3(0.0, 0.14, 0.0), Vector3(PI * 0.5, 0.0, PI * 0.25), bronze_mat)
			_block(root, Vector3(0.0, 0.265, 0.0), Vector3(0.045, 0.045, 0.045), Vector3(0.0, PI * 0.25, 0.0), bronze_mat)
			_block(root, Vector3(0.0, 0.015, 0.0), Vector3(0.045, 0.045, 0.045), Vector3(0.0, PI * 0.25, 0.0), bronze_mat)
		"mat_beetle_shell":
			var shell_mat := make_toon_material(col, Color.BLACK, 0.0, 0.44, 0.28)
			var ridge_mat := make_toon_material(col.lightened(0.14), Color.BLACK, 0.0, 0.36, 0.24)
			var seam_mat := make_toon_material(col.darkened(0.32), Color.BLACK, 0.0, 0.16, 0.10)
			var dome := SphereMesh.new()
			dome.radius = 0.17
			dome.height = 0.20
			dome.radial_segments = 14
			dome.rings = 8
			_add_mesh(root, dome, Vector3(0.0, 0.10, 0.0), Vector3.ZERO, shell_mat)
			var pronotum := SphereMesh.new()
			pronotum.radius = 0.11
			pronotum.height = 0.12
			pronotum.radial_segments = 12
			pronotum.rings = 6
			_add_mesh(root, pronotum, Vector3(0.0, 0.08, -0.14), Vector3(0.18, 0.0, 0.0), ridge_mat)
			_block(root, Vector3(0.0, 0.185, 0.02), Vector3(0.022, 0.032, 0.27), Vector3.ZERO, seam_mat)
			_block(root, Vector3(0.0, 0.155, -0.05), Vector3(0.28, 0.024, 0.035), Vector3.ZERO, ridge_mat)
			_block(root, Vector3(0.0, 0.135, 0.06), Vector3(0.26, 0.022, 0.032), Vector3.ZERO, ridge_mat)
		"advanced_tool_belt":
			var strap_mat := make_toon_material(Color("#55416e"), Color.BLACK, 0.0, 0.22, 0.16)
			var shell_mat := make_toon_material(Color("#476251"), Color.BLACK, 0.0, 0.38, 0.22)
			var trim_mat := make_toon_material(Color("#e6b85c"), Color.BLACK, 0.0, 0.60, 0.28)
			var core_glow := Color("#ffae42")
			var core_mat := make_toon_material(core_glow, core_glow, 0.65)
			var strap := TorusMesh.new()
			strap.inner_radius = 0.145
			strap.outer_radius = 0.198
			strap.rings = 16
			strap.ring_segments = 8
			_add_mesh(root, strap, Vector3(0.0, 0.10, 0.0), Vector3.ZERO, strap_mat)
			# Ancient core centerpiece clasp
			_block(root, Vector3(0.0, 0.10, 0.19), Vector3(0.10, 0.088, 0.04), Vector3.ZERO, trim_mat)
			var gem := SphereMesh.new(); gem.radius = 0.032; gem.height = 0.064; gem.radial_segments = 6; gem.rings = 3
			_add_mesh(root, gem, Vector3(0.0, 0.10, 0.215), Vector3.ZERO, core_mat)
			# Four armored pouches representing 4 hotbar slots
			for angle in [-1.4, -0.72, 0.72, 1.4]:
				var dir := Vector3(sin(angle), 0.0, cos(angle))
				var rot := Vector3(0.0, angle, 0.0)
				_block(root, dir * 0.195 + Vector3(0.0, 0.09, 0.0), Vector3(0.088, 0.118, 0.066), rot, shell_mat)
				_block(root, dir * 0.20 + Vector3(0.0, 0.138, 0.0), Vector3(0.094, 0.030, 0.072), rot, trim_mat)
		"tool_belt":
			var leather_mat := make_toon_material(col, Color.BLACK, 0.0, 0.18, 0.15)
			var pouch_mat := make_toon_material(col.darkened(0.18), Color.BLACK, 0.0, 0.16, 0.14)
			var flap_mat := make_toon_material(col.lightened(0.12), Color.BLACK, 0.0, 0.20, 0.16)
			var brass_mat := make_toon_material(Color("#d4a94e"), Color.BLACK, 0.0, 0.55, 0.30)
			var strap := TorusMesh.new()
			strap.inner_radius = 0.14
			strap.outer_radius = 0.19
			strap.rings = 16
			strap.ring_segments = 8
			_add_mesh(root, strap, Vector3(0.0, 0.10, 0.0), Vector3.ZERO, leather_mat)
			_block(root, Vector3(0.0, 0.10, 0.185), Vector3(0.085, 0.075, 0.035), Vector3.ZERO, brass_mat)
			for angle in [-1.25, 1.25, PI]:
				var dir := Vector3(sin(angle), 0.0, cos(angle))
				var rot := Vector3(0.0, angle, 0.0)
				_block(root, dir * 0.19 + Vector3(0.0, 0.09, 0.0), Vector3(0.095, 0.115, 0.065), rot, pouch_mat)
				_block(root, dir * 0.195 + Vector3(0.0, 0.135, 0.0), Vector3(0.10, 0.032, 0.07), rot, flap_mat)
				_block(root, dir * 0.228 + Vector3(0.0, 0.115, 0.0), Vector3(0.022, 0.024, 0.018), rot, brass_mat)
		"simple_teleport_device":
			var body_mat := make_toon_material(Color("#4c596b"), Color.BLACK, 0.0, 0.32, 0.20)
			var brass_mat := make_toon_material(Color("#d4a756"), Color.BLACK, 0.0, 0.58, 0.30)
			var core_col := Color("#6ce0ff")
			var core_mat := make_toon_material(core_col, core_col, 0.72, 0.60, 0.35)
			# Compact pocket relay casing
			_block(root, Vector3(0.0, 0.11, 0.0), Vector3(0.20, 0.20, 0.10), Vector3.ZERO, body_mat)
			# Brass bezel frame
			_block(root, Vector3(0.0, 0.215, 0.0), Vector3(0.17, 0.025, 0.11), Vector3.ZERO, brass_mat)
			_block(root, Vector3(0.0, 0.015, 0.0), Vector3(0.17, 0.025, 0.11), Vector3.ZERO, brass_mat)
			_block(root, Vector3(-0.105, 0.11, 0.0), Vector3(0.025, 0.16, 0.09), Vector3.ZERO, brass_mat)
			_block(root, Vector3(0.105, 0.11, 0.0), Vector3(0.025, 0.16, 0.09), Vector3.ZERO, brass_mat)
			# Glowing cyan portal crystal core & brass ring
			var ring := TorusMesh.new()
			ring.inner_radius = 0.046
			ring.outer_radius = 0.066
			ring.rings = 14
			ring.ring_segments = 8
			_add_mesh(root, ring, Vector3(0.0, 0.11, 0.048), Vector3(PI * 0.5, 0.0, 0.0), brass_mat)
			var core := SphereMesh.new()
			core.radius = 0.046
			core.height = 0.092
			core.radial_segments = 10
			core.rings = 6
			_add_mesh(root, core, Vector3(0.0, 0.11, 0.042), Vector3.ZERO, core_mat)
			# Top antenna mast & glowing beacon tip
			var mast := CylinderMesh.new()
			mast.top_radius = 0.014
			mast.bottom_radius = 0.020
			mast.height = 0.085
			mast.radial_segments = 8
			_add_mesh(root, mast, Vector3(0.0, 0.265, 0.0), Vector3.ZERO, brass_mat)
			var tip := SphereMesh.new()
			tip.radius = 0.026
			tip.height = 0.052
			tip.radial_segments = 8
			tip.rings = 5
			_add_mesh(root, tip, Vector3(0.0, 0.315, 0.0), Vector3.ZERO, core_mat)
		"sling_pouch":
			var sack_mat := make_toon_material(col, Color.BLACK, 0.0, 0.18, 0.16)
			var shell_plate_mat := make_toon_material(Color("#4c6452"), Color.BLACK, 0.0, 0.38, 0.24)
			var cord_mat := make_toon_material(Color("#544738"), Color.BLACK, 0.0, 0.14, 0.12)
			var body := SphereMesh.new()
			body.radius = 0.135
			body.height = 0.25
			body.radial_segments = 12
			body.rings = 8
			_add_mesh(root, body, Vector3(0.0, 0.125, 0.0), Vector3.ZERO, sack_mat)
			var neck := CylinderMesh.new()
			neck.top_radius = 0.055
			neck.bottom_radius = 0.062
			neck.height = 0.045
			neck.radial_segments = 10
			_add_mesh(root, neck, Vector3(0.0, 0.245, 0.0), Vector3.ZERO, cord_mat)
			var lip := CylinderMesh.new()
			lip.top_radius = 0.088
			lip.bottom_radius = 0.052
			lip.height = 0.055
			lip.radial_segments = 10
			_add_mesh(root, lip, Vector3(0.0, 0.285, 0.0), Vector3.ZERO, sack_mat)
			_block(root, Vector3(0.11, 0.10, 0.0), Vector3(0.035, 0.11, 0.12), Vector3(0.0, 0.0, -0.22), shell_plate_mat)
			_block(root, Vector3(-0.11, 0.10, 0.0), Vector3(0.035, 0.11, 0.12), Vector3(0.0, 0.0, 0.22), shell_plate_mat)
			var loop := TorusMesh.new()
			loop.inner_radius = 0.055
			loop.outer_radius = 0.072
			loop.rings = 12
			loop.ring_segments = 6
			_add_mesh(root, loop, Vector3(0.06, 0.27, 0.0), Vector3(0.35, 0.0, -0.55), cord_mat)
		_:
			if def != null and def.category == "wand_module":
				var brass_mat := make_toon_material(Color("#b69258"), Color.BLACK, 0.0, 0.55, 0.25)
				var core_mat := make_toon_material(col, col, 0.28, 0.45, 0.28)
				var pipe := CylinderMesh.new()
				pipe.top_radius = 0.068
				pipe.bottom_radius = 0.068
				pipe.height = 0.26
				pipe.radial_segments = 10
				_add_mesh(root, pipe, Vector3(0.0, 0.095, 0.0), Vector3(0.0, 0.0, PI * 0.5), core_mat)
				for fx in [-0.11, 0.11]:
					var flange := CylinderMesh.new()
					flange.top_radius = 0.092
					flange.bottom_radius = 0.092
					flange.height = 0.042
					flange.radial_segments = 10
					_add_mesh(root, flange, Vector3(fx, 0.095, 0.0), Vector3(0.0, 0.0, PI * 0.5), brass_mat)
				var band := TorusMesh.new()
				band.inner_radius = 0.062
				band.outer_radius = 0.088
				band.rings = 10
				band.ring_segments = 6
				_add_mesh(root, band, Vector3(0.0, 0.095, 0.0), Vector3(0.0, 0.0, PI * 0.5), brass_mat)
			else:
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

static func _add_grip(root: Node3D, at: Vector3) -> void:
	var grip := Marker3D.new()
	grip.name = "Grip"
	grip.position = at
	root.add_child(grip)

static func _rod(parent: Node3D, start: Vector3, end: Vector3, base_radius: float, tip_radius: float, mat: Material, sides: int = 6) -> void:
	var mesh := CylinderMesh.new()
	mesh.bottom_radius = base_radius
	mesh.top_radius = tip_radius
	mesh.radial_segments = sides
	mesh.rings = 0
	mesh.height = start.distance_to(end)
	var rotation := Quaternion(Vector3.UP, (end - start).normalized()).get_euler()
	_add_mesh(parent, mesh, (start + end) * 0.5, rotation, mat)

static func _block(parent: Node3D, center: Vector3, size: Vector3, rotation: Vector3, mat: Material) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	_add_mesh(parent, mesh, center, rotation, mat)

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

# Crack lines on the glass-vial body: [azimuth, elevation, tilt, length] on the
# bulb surface. The first N entries are shown for each stage, so cracks spread.
const CRACK_SEGMENTS := [
	[0.55, 0.10, 0.9, 0.10], [0.75, -0.18, -0.6, 0.08], [0.40, 0.38, 1.3, 0.07],
	[-0.65, 0.05, -1.0, 0.09], [-0.40, -0.30, 0.5, 0.08], [1.05, 0.30, 0.2, 0.08],
	[2.60, 0.00, 1.1, 0.10], [-2.30, 0.22, -0.4, 0.09], [0.10, -0.42, 0.0, 0.10], [1.60, -0.10, -1.2, 0.09],
	[-1.30, 0.40, 0.8, 0.08], [3.10, -0.35, 0.3, 0.09], [0.95, 0.55, -0.9, 0.07], [-0.95, -0.55, 1.4, 0.08],
]
const CRACK_STAGE_COUNTS := [3, 6, 10, 14]
static var _crack_mesh: BoxMesh = null
static var _crack_mat: ShaderMaterial = null
static var _crack_chip_mat: ShaderMaterial = null

# Replaces any previous crack overlay on a glass-vial visual (local, unscaled space).
static func apply_crack_overlay(vis: Node3D, stage: int) -> void:
	if vis == null:
		return
	var old := vis.get_node_or_null("CrackOverlay")
	if old != null:
		vis.remove_child(old)
		old.queue_free()
	if _crack_mesh == null:
		_crack_mesh = BoxMesh.new()
		_crack_mesh.size = Vector3(1.0, 0.018, 0.014)
		_crack_mat = make_toon_material(Color("#f4fdff"), Color("#e8fbff"), 0.55, 0.0, 0.0)
		_crack_chip_mat = make_toon_material(Color("#3a4a58"), Color.BLACK, 0.0, 0.0, 0.0)
	var overlay := Node3D.new()
	overlay.name = "CrackOverlay"
	vis.add_child(overlay)
	var clamped := clampi(stage, 0, CRACK_STAGE_COUNTS.size() - 1)
	var shown: int = CRACK_STAGE_COUNTS[clamped]
	for i in range(mini(shown, CRACK_SEGMENTS.size())):
		var seg: Array = CRACK_SEGMENTS[i]
		var az := float(seg[0])
		var el := float(seg[1])
		var normal := Vector3(cos(el) * sin(az), sin(el), cos(el) * cos(az)).normalized()
		var at := Vector3(0.143 * cos(el) * sin(az), 0.13 + 0.133 * sin(el), 0.143 * cos(el) * cos(az))
		var t1 := Vector3.UP.cross(normal).normalized()
		var t2 := normal.cross(t1).normalized()
		var dir := (t1 * cos(float(seg[2])) + t2 * sin(float(seg[2]))).normalized()
		var length := float(seg[3]) * (1.0 + 0.25 * clamped)
		var basis := Basis(dir * length, normal.cross(dir).normalized(), normal)
		var mi := MeshInstance3D.new()
		mi.mesh = _crack_mesh
		mi.material_override = _crack_mat if i % 4 != 3 or clamped < 3 else _crack_chip_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.transform = Transform3D(basis, at)
		overlay.add_child(mi)

static func apply_bottle_liquid_visual(vis: Node3D, color: Color, fill_ratio: float, shimmer: bool = false, bulb_scale: float = 1.0) -> void:
	if vis == null or fill_ratio <= 0.001:
		return
	var emission_energy := 0.62 if shimmer else 0.36
	var liq_mat := make_toon_material(color, color, emission_energy, 0.45, 0.25)
	var clamped := clampf(fill_ratio, 0.15, 1.0)
	var s := maxf(0.5, bulb_scale)
	var liq := SphereMesh.new()
	liq.radius = lerpf(0.085, 0.115, clamped) * s
	liq.height = lerpf(0.11, 0.20, clamped) * s
	var liq_y := lerpf(0.075, 0.11, clamped) * s
	var mi := MeshInstance3D.new()
	mi.name = "BottleLiquidMesh"
	mi.mesh = liq
	mi.position = Vector3(0.0, liq_y, 0.0)
	mi.material_override = liq_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	vis.add_child(mi)
