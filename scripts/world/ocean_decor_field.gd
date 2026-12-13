class_name OceanDecorField
extends Node3D

const PondField = preload("res://scripts/world/pond_field.gd")
const SwayFloraShader = preload("res://shaders/ocean_sway_flora.gdshader")
const BubblesShader = preload("res://shaders/ocean_bubbles.gdshader")

const MIN_UNDERWATER_DEPTH := 0.25
const KELP_MIN_DEPTH := 0.50
const KELP_MAX_DEPTH := 4.50
const FLORA_MIN_DEPTH := 0.30
const FLORA_MAX_DEPTH := 3.60
const CORAL_MIN_DEPTH := 0.45
const CORAL_MAX_DEPTH := 3.40

const KELP_CLEARANCE := 0.16
const FLORA_CLEARANCE := 0.12
const CORAL_CLEARANCE := 0.14
const BUBBLE_BASE_OFFSET := 0.08
const BUBBLE_SURFACE_CLEARANCE := 0.20

const CORAL_PALETTE: Array[Color] = [
	Color(0.98, 0.52, 0.62), # vibrant pastel coral-pink
	Color(1.00, 0.68, 0.48), # warm sea-peach
	Color(0.76, 0.58, 0.95), # vibrant pastel lilac-violet
	Color(0.40, 0.88, 0.76), # bright seafoam-jade
]

const FLORA_PALETTE: Array[Color] = [
	Color(0.34, 0.86, 0.82), # vibrant sea-teal
	Color(0.58, 0.98, 0.82), # luminous mint
	Color(0.72, 0.64, 0.96), # vibrant soft lilac-kelp
]

const KELP_PALETTE: Array[Color] = [
	Color(0.22, 0.54, 0.48),
	Color(0.18, 0.48, 0.46),
	Color(0.24, 0.52, 0.56),
]

const BUBBLE_PALETTE: Array[Color] = [
	Color(0.56, 0.78, 0.86),
	Color(0.50, 0.74, 0.80),
	Color(0.60, 0.74, 0.86),
]

var stats: Dictionary = {
	"kelp": 0,
	"undersea_flora": 0,
	"staghorn_coral": 0,
	"fan_coral": 0,
	"corals": 0,
	"bubbles": 0,
	"total": 0,
}

# Lightweight placement snapshots (Vector4(x, y, z, vertical_extent)) per layer for queries/tests.
var placements: Dictionary = {}

var _kelp_mmi: MultiMeshInstance3D = null
var _flora_mmi: MultiMeshInstance3D = null
var _staghorn_mmi: MultiMeshInstance3D = null
var _fan_mmi: MultiMeshInstance3D = null
var _bubbles_mmi: MultiMeshInstance3D = null


func populate(ponds: PondField, world_seed: int, world_radius: float, rim = null) -> void:
	for child in get_children():
		child.queue_free()

	if ponds == null or not ponds.is_archipelago:
		return

	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0x0CEA4DEC

	var kelp_entries: Array[Dictionary] = []
	var flora_entries: Array[Dictionary] = []
	var staghorn_entries: Array[Dictionary] = []
	var fan_entries: Array[Dictionary] = []
	var bubble_entries: Array[Dictionary] = []

	var inner_limit: float = float(rim.inner_radius) - 3.0 if rim != null else world_radius - 6.0

	# 1. Coastal shelves around every island (extra lush around the starting island)
	for isl_idx in range(ponds.islands.size()):
		var isl: PondField.Island = ponds.islands[isl_idx]
		var is_start: bool = (isl.kind == "start")
		var reef_clusters: int = 36 if is_start else (16 if isl.kind == "large" else (11 if isl.kind == "medium" else 7))
		var kelp_beds: int = 38 if is_start else (17 if isl.kind == "large" else (11 if isl.kind == "medium" else 7))
		var flora_patches: int = 40 if is_start else (18 if isl.kind == "large" else (12 if isl.kind == "medium" else 8))

		# Reef coral clusters + rising bubble streams above them
		for _c in range(reef_clusters):
			var base_ang := rng.randf_range(0.0, TAU)
			var base_frac := rng.randf_range(1.05, 1.48 if is_start else 1.42)
			var cluster_center := isl.point(base_ang, base_frac)
			var members := rng.randi_range(4, 7)
			var placed_any := false
			for _m in range(members):
				var p := cluster_center + Vector2(rng.randf_range(-3.4, 3.4), rng.randf_range(-3.4, 3.4))
				if _try_add_coral(staghorn_entries, fan_entries, ponds, p, inner_limit, rng):
					placed_any = true

			if placed_any and rng.randf() < (0.75 if is_start else 0.45):
				_append_bubble_stream(bubble_entries, ponds, cluster_center, inner_limit, rng, rng.randi_range(3, 6))

		# Swaying kelp beds + occasional bubble streams
		for _k in range(kelp_beds):
			var base_ang := rng.randf_range(0.0, TAU)
			var base_frac := rng.randf_range(1.08, 1.65 if is_start else 1.56)
			var bed_center := isl.point(base_ang, base_frac)
			var clumps := rng.randi_range(5, 9)
			var placed_any := false
			for _m in range(clumps):
				var p := bed_center + Vector2(rng.randf_range(-4.2, 4.2), rng.randf_range(-4.2, 4.2))
				if _try_add_kelp(kelp_entries, ponds, p, inner_limit, rng, false):
					placed_any = true

			if placed_any and rng.randf() < (0.55 if is_start else 0.32):
				_append_bubble_stream(bubble_entries, ponds, bed_center, inner_limit, rng, rng.randi_range(3, 5))

		# Crossed-card underwater flora meadow patches
		for _f in range(flora_patches):
			var base_ang := rng.randf_range(0.0, TAU)
			var base_frac := rng.randf_range(1.04, 1.48 if is_start else 1.40)
			var patch_center := isl.point(base_ang, base_frac)
			var tufts := rng.randi_range(5, 8)
			var patch_variant := float(rng.randi_range(0, 2))
			var patch_col := FLORA_PALETTE[rng.randi_range(0, FLORA_PALETTE.size() - 1)]
			for _m in range(tufts):
				var p := patch_center + Vector2(rng.randf_range(-3.8, 3.8), rng.randf_range(-3.8, 3.8))
				_try_add_flora(flora_entries, ponds, p, inner_limit, rng, patch_variant, patch_col)

	# 2. Guaranteed rich ring around starting island (r = 34..90 m)
	var start_ring_outer := minf(90.0, inner_limit - 4.0)
	if start_ring_outer > 38.0:
		# Deep-sea Kelp Groves in starting ring
		for _g in range(22):
			var ang := rng.randf_range(0.0, TAU)
			var dist := sqrt(rng.randf_range(34.0 * 34.0, start_ring_outer * start_ring_outer))
			var center := Vector2(cos(ang) * dist, sin(ang) * dist)
			_spawn_kelp_grove(kelp_entries, bubble_entries, ponds, center, inner_limit, rng, 6, 9, 4.8, 0.48)

		# Submerged Reef Patches in starting ring
		for _r in range(16):
			var ang := rng.randf_range(0.0, TAU)
			var dist := sqrt(rng.randf_range(34.0 * 34.0, start_ring_outer * start_ring_outer))
			var center := Vector2(cos(ang) * dist, sin(ang) * dist)
			_spawn_submerged_reef(staghorn_entries, fan_entries, flora_entries, bubble_entries, ponds, center, inner_limit, rng, 4, 6, 4, 6, 4.4, 0.68)

		# Seabed Bubble Vents in starting ring
		for _v in range(18):
			var ang := rng.randf_range(0.0, TAU)
			var dist := sqrt(rng.randf_range(34.0 * 34.0, start_ring_outer * start_ring_outer))
			var center := Vector2(cos(ang) * dist, sin(ang) * dist)
			if _sample_submerged_depth(ponds, center.x, center.y, 0.70, 4.50, inner_limit, 0.35) >= 0.70:
				_append_bubble_stream(bubble_entries, ponds, center, inner_limit, rng, rng.randi_range(5, 8))

	# 3. Open-sea / channel biomes across the entire archipelago sea disk
	var area_scale := clampf((world_radius * world_radius) / (WorldDefinition.WORLD_RADIUS * WorldDefinition.WORLD_RADIUS), 0.12, 1.0)
	var open_min_r := 36.0
	if inner_limit > open_min_r + 6.0:
		# 3a. Deep-sea Kelp Groves rising from deep channels
		var grove_attempts := roundi(200.0 * area_scale)
		for _g in range(grove_attempts):
			var ang := rng.randf_range(0.0, TAU)
			var dist := sqrt(rng.randf_range(open_min_r * open_min_r, inner_limit * inner_limit))
			var center := Vector2(cos(ang) * dist, sin(ang) * dist)
			_spawn_kelp_grove(kelp_entries, bubble_entries, ponds, center, inner_limit, rng, 6, 10, 5.6, 0.35)

		# 3b. Submerged Reef Patches on mid-sea shelves and shoals
		var reef_attempts := roundi(140.0 * area_scale)
		for _r in range(reef_attempts):
			var ang := rng.randf_range(0.0, TAU)
			var dist := sqrt(rng.randf_range(open_min_r * open_min_r, inner_limit * inner_limit))
			var center := Vector2(cos(ang) * dist, sin(ang) * dist)
			_spawn_submerged_reef(staghorn_entries, fan_entries, flora_entries, bubble_entries, ponds, center, inner_limit, rng, 4, 7, 4, 7, 4.8, 0.58)

		# 3c. Seabed Bubble Vents scattered throughout open channels
		var vent_attempts := roundi(200.0 * area_scale)
		for _v in range(vent_attempts):
			var ang := rng.randf_range(0.0, TAU)
			var dist := sqrt(rng.randf_range(open_min_r * open_min_r, inner_limit * inner_limit))
			var center := Vector2(cos(ang) * dist, sin(ang) * dist)
			if _sample_submerged_depth(ponds, center.x, center.y, 0.80, 4.50, inner_limit, 0.35) >= 0.80:
				_append_bubble_stream(bubble_entries, ponds, center, inner_limit, rng, rng.randi_range(5, 9))

	# 4. Build shared meshes & materials, then populate MultiMeshInstance3D nodes (zero collision)
	var kelp_mat := ShaderMaterial.new()
	kelp_mat.shader = SwayFloraShader
	kelp_mat.set_shader_parameter("use_texture", false)
	kelp_mat.set_shader_parameter("sway_amp", 0.20)
	kelp_mat.set_shader_parameter("sway_speed", 1.15)
	kelp_mat.set_shader_parameter("base_color", Color(0.16, 0.44, 0.42))
	kelp_mat.set_shader_parameter("tip_color", Color(0.26, 0.58, 0.52))
	kelp_mat.set_shader_parameter("alt_tip_color", Color(0.24, 0.52, 0.58))
	kelp_mat.set_shader_parameter("gradient_strength", 0.35)
	kelp_mat.set_shader_parameter("instance_color_strength", 0.65)
	kelp_mat.set_shader_parameter("tip_glow", 0.0)
	kelp_mat.set_shader_parameter("upward_normal", false)
	_kelp_mmi = _create_multimesh_node("KelpField", _build_kelp_cluster_mesh(), kelp_mat, kelp_entries)

	var flora_mat := ShaderMaterial.new()
	flora_mat.shader = SwayFloraShader
	flora_mat.set_shader_parameter("use_texture", true)
	flora_mat.set_shader_parameter("flora_tex", _build_flora_atlas())
	flora_mat.set_shader_parameter("atlas_columns", 3.0)
	flora_mat.set_shader_parameter("alpha_scissor", 0.48)
	flora_mat.set_shader_parameter("sway_amp", 0.09)
	flora_mat.set_shader_parameter("sway_speed", 1.05)
	flora_mat.set_shader_parameter("base_color", Color(0.75, 0.90, 0.90))
	flora_mat.set_shader_parameter("tip_color", Color(0.95, 1.00, 0.98))
	flora_mat.set_shader_parameter("gradient_strength", 0.0)
	flora_mat.set_shader_parameter("instance_color_strength", 0.85)
	flora_mat.set_shader_parameter("tip_glow", 0.0)
	flora_mat.set_shader_parameter("upward_normal", true)
	_flora_mmi = _create_multimesh_node("UnderseaFloraField", _build_crossed_card_mesh(), flora_mat, flora_entries)

	var coral_mat := ShaderMaterial.new()
	coral_mat.shader = SwayFloraShader
	coral_mat.set_shader_parameter("use_texture", false)
	coral_mat.set_shader_parameter("sway_amp", 0.0)
	coral_mat.set_shader_parameter("sway_speed", 0.0)
	coral_mat.set_shader_parameter("base_color", Color(0.65, 0.70, 0.76))
	coral_mat.set_shader_parameter("tip_color", Color(0.98, 0.98, 1.00))
	coral_mat.set_shader_parameter("alt_tip_color", Color(0.96, 0.94, 1.00))
	coral_mat.set_shader_parameter("gradient_strength", 0.0)
	coral_mat.set_shader_parameter("instance_color_strength", 1.0)
	coral_mat.set_shader_parameter("tip_glow", 0.0)
	coral_mat.set_shader_parameter("upward_normal", false)
	_staghorn_mmi = _create_multimesh_node("StaghornCoralField", _build_staghorn_coral_mesh(), coral_mat, staghorn_entries)
	_fan_mmi = _create_multimesh_node("FanCoralField", _build_fan_coral_mesh(), coral_mat, fan_entries)

	var bubble_mat := ShaderMaterial.new()
	bubble_mat.shader = BubblesShader
	_bubbles_mmi = _create_multimesh_node("BubbleField", _build_bubble_mesh(), bubble_mat, bubble_entries)

	stats["kelp"] = kelp_entries.size()
	stats["undersea_flora"] = flora_entries.size()
	stats["staghorn_coral"] = staghorn_entries.size()
	stats["fan_coral"] = fan_entries.size()
	stats["corals"] = staghorn_entries.size() + fan_entries.size()
	stats["bubbles"] = bubble_entries.size()
	stats["total"] = kelp_entries.size() + flora_entries.size() + staghorn_entries.size() + fan_entries.size() + bubble_entries.size()


func _sample_submerged_depth(ponds: PondField, x: float, z: float, min_depth: float, max_depth: float, inner_limit: float, pad: float) -> float:
	if x * x + z * z > inner_limit * inner_limit:
		return -1.0
	var d := ponds.blocks.depth_at(Vector2(x, z))
	if d <= MIN_UNDERWATER_DEPTH or d < min_depth or d > max_depth:
		return -1.0
	if pad > 0.0:
		if ponds.blocks.depth_at(Vector2(x + pad, z)) <= MIN_UNDERWATER_DEPTH:
			return -1.0
		if ponds.blocks.depth_at(Vector2(x - pad, z)) <= MIN_UNDERWATER_DEPTH:
			return -1.0
		if ponds.blocks.depth_at(Vector2(x, z + pad)) <= MIN_UNDERWATER_DEPTH:
			return -1.0
		if ponds.blocks.depth_at(Vector2(x, z - pad)) <= MIN_UNDERWATER_DEPTH:
			return -1.0
	return d


func _try_add_coral(staghorn_entries: Array[Dictionary], fan_entries: Array[Dictionary], ponds: PondField, p: Vector2, inner_limit: float, rng: RandomNumberGenerator) -> bool:
	var depth := _sample_submerged_depth(ponds, p.x, p.y, CORAL_MIN_DEPTH, CORAL_MAX_DEPTH, inner_limit, 0.42)
	if depth < 0.0:
		return false
	var max_h := depth - CORAL_CLEARANCE
	if max_h < 0.28:
		return false
	var h := rng.randf_range(minf(0.45, max_h), minf(1.30, max_h))
	var xz_scale := h * rng.randf_range(0.88, 1.32)
	var col := CORAL_PALETTE[rng.randi_range(0, CORAL_PALETTE.size() - 1)]
	var entry := {
		"pos": Vector3(p.x, PondField.LEVEL - depth, p.y),
		"rot_y": rng.randf_range(0.0, TAU),
		"scale": Vector3(xz_scale, h, xz_scale),
		"color": col,
		"custom": Color(0.0, 1.0, rng.randf(), 0.0),
	}
	if rng.randf() < 0.54:
		staghorn_entries.append(entry)
	else:
		fan_entries.append(entry)
	return true


func _try_add_kelp(kelp_entries: Array[Dictionary], ponds: PondField, p: Vector2, inner_limit: float, rng: RandomNumberGenerator, deep_bias: bool) -> bool:
	var depth := _sample_submerged_depth(ponds, p.x, p.y, KELP_MIN_DEPTH, KELP_MAX_DEPTH, inner_limit, 0.42)
	if depth < 0.0:
		return false
	var max_h := depth - KELP_CLEARANCE
	if max_h < 0.35:
		return false
	var min_h := minf(1.05 if deep_bias else 0.65, max_h)
	var h := rng.randf_range(min_h, minf(2.80, max_h))
	var xz_scale := rng.randf_range(0.90, 1.45)
	kelp_entries.append({
		"pos": Vector3(p.x, PondField.LEVEL - depth, p.y),
		"rot_y": rng.randf_range(0.0, TAU),
		"scale": Vector3(xz_scale, h, xz_scale),
		"color": KELP_PALETTE[rng.randi_range(0, KELP_PALETTE.size() - 1)],
		"custom": Color(
			rng.randf_range(0.0, TAU),
			rng.randf_range(0.78, 1.28),
			rng.randf(),
			rng.randf_range(0.85, 1.30)
		),
	})
	return true


func _try_add_flora(flora_entries: Array[Dictionary], ponds: PondField, p: Vector2, inner_limit: float, rng: RandomNumberGenerator, patch_variant: float, patch_col: Color) -> bool:
	var depth := _sample_submerged_depth(ponds, p.x, p.y, FLORA_MIN_DEPTH, FLORA_MAX_DEPTH, inner_limit, 0.35)
	if depth < 0.0:
		return false
	var max_h := depth - FLORA_CLEARANCE
	if max_h < 0.22:
		return false
	var h := rng.randf_range(minf(0.55, max_h), minf(1.25, max_h))
	var w := h * rng.randf_range(0.95, 1.38)
	var variant := patch_variant if rng.randf() < 0.72 else float(rng.randi_range(0, 2))
	var col := patch_col if rng.randf() < 0.75 else FLORA_PALETTE[rng.randi_range(0, FLORA_PALETTE.size() - 1)]
	flora_entries.append({
		"pos": Vector3(p.x, PondField.LEVEL - depth, p.y),
		"rot_y": rng.randf_range(0.0, TAU),
		"scale": Vector3(w, h, w),
		"color": col,
		"custom": Color(
			rng.randf_range(0.0, TAU),
			rng.randf_range(0.80, 1.22),
			variant,
			rng.randf_range(0.58, 1.05)
		),
	})
	return true


func _spawn_kelp_grove(kelp_entries: Array[Dictionary], bubble_entries: Array[Dictionary], ponds: PondField, center: Vector2, inner_limit: float, rng: RandomNumberGenerator, min_clumps: int, max_clumps: int, spread: float, bubble_chance: float) -> void:
	if _sample_submerged_depth(ponds, center.x, center.y, KELP_MIN_DEPTH, KELP_MAX_DEPTH, inner_limit, 0.42) < 0.0:
		return
	var clumps := rng.randi_range(min_clumps, max_clumps)
	var placed_any := false
	for _m in range(clumps):
		var p := center + Vector2(rng.randf_range(-spread, spread), rng.randf_range(-spread, spread))
		if _try_add_kelp(kelp_entries, ponds, p, inner_limit, rng, true):
			placed_any = true
	if placed_any and rng.randf() < bubble_chance:
		_append_bubble_stream(bubble_entries, ponds, center, inner_limit, rng, rng.randi_range(4, 8))


func _spawn_submerged_reef(staghorn_entries: Array[Dictionary], fan_entries: Array[Dictionary], flora_entries: Array[Dictionary], bubble_entries: Array[Dictionary], ponds: PondField, center: Vector2, inner_limit: float, rng: RandomNumberGenerator, min_corals: int, max_corals: int, min_flora: int, max_flora: int, spread: float, bubble_chance: float) -> void:
	if _sample_submerged_depth(ponds, center.x, center.y, CORAL_MIN_DEPTH, CORAL_MAX_DEPTH, inner_limit, 0.42) < 0.0:
		return
	var placed_any := false
	var coral_n := rng.randi_range(min_corals, max_corals)
	for _c in range(coral_n):
		var p := center + Vector2(rng.randf_range(-spread, spread), rng.randf_range(-spread, spread))
		if _try_add_coral(staghorn_entries, fan_entries, ponds, p, inner_limit, rng):
			placed_any = true
	var flora_n := rng.randi_range(min_flora, max_flora)
	var patch_variant := float(rng.randi_range(0, 2))
	var patch_col := FLORA_PALETTE[rng.randi_range(0, FLORA_PALETTE.size() - 1)]
	for _f in range(flora_n):
		var p := center + Vector2(rng.randf_range(-spread * 1.15, spread * 1.15), rng.randf_range(-spread * 1.15, spread * 1.15))
		if _try_add_flora(flora_entries, ponds, p, inner_limit, rng, patch_variant, patch_col):
			placed_any = true
	if placed_any and rng.randf() < bubble_chance:
		_append_bubble_stream(bubble_entries, ponds, center, inner_limit, rng, rng.randi_range(5, 8))


func _append_bubble_stream(out_entries: Array[Dictionary], ponds: PondField, center: Vector2, inner_limit: float, rng: RandomNumberGenerator, count: int) -> void:
	for i in range(count):
		var p := center + Vector2(rng.randf_range(-0.62, 0.62), rng.randf_range(-0.62, 0.62))
		var depth := _sample_submerged_depth(ponds, p.x, p.y, 0.50, 4.50, inner_limit, 0.28)
		if depth < 0.50:
			continue
		var rise_height := depth - BUBBLE_BASE_OFFSET - BUBBLE_SURFACE_CLEARANCE
		if rise_height < 0.22:
			continue
		var s := rng.randf_range(0.42, 0.82)
		out_entries.append({
			"pos": Vector3(p.x, PondField.LEVEL - depth + BUBBLE_BASE_OFFSET, p.y),
			"rot_y": 0.0,
			"scale": Vector3(s, s, s),
			"color": BUBBLE_PALETTE[rng.randi_range(0, BUBBLE_PALETTE.size() - 1)],
			"custom": Color(
				fmod(float(i) / float(maxi(1, count)) + rng.randf_range(-0.08, 0.08) + 1.0, 1.0),
				rng.randf_range(0.08, 0.16),
				rise_height,
				rng.randf_range(0.04, 0.09)
			),
		})


func _create_multimesh_node(node_name: String, mesh: Mesh, material: Material, entries: Array[Dictionary]) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = entries.size()

	var is_bubble := (node_name == "BubbleField")
	var snap := PackedVector4Array()
	snap.resize(entries.size())

	for i in range(entries.size()):
		var e := entries[i]
		var rot_y: float = float(e["rot_y"])
		var sc: Vector3 = e["scale"]
		var pos: Vector3 = e["pos"]
		var custom: Color = e["custom"]
		var basis := Basis.from_euler(Vector3(0.0, rot_y, 0.0)).scaled(sc)
		mm.set_instance_transform(i, Transform3D(basis, pos))
		mm.set_instance_color(i, e["color"])
		mm.set_instance_custom_data(i, custom)
		var vert_extent: float = custom.b if is_bubble else sc.y
		snap[i] = Vector4(pos.x, pos.y, pos.z, vert_extent)

	placements[node_name] = snap

	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.material_override = material
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.extra_cull_margin = 4.5
	add_child(mmi)
	return mmi


static func _build_kelp_cluster_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var blade_specs := [
		{"yaw": 0.15, "offset": Vector2(0.08, 0.05), "height": 1.00, "width": 0.175, "lean": 0.18, "wave": 0.07},
		{"yaw": 1.72, "offset": Vector2(-0.09, 0.06), "height": 0.88, "width": 0.161, "lean": 0.16, "wave": -0.06},
		{"yaw": 3.25, "offset": Vector2(-0.05, -0.10), "height": 0.94, "width": 0.168, "lean": 0.17, "wave": 0.06},
		{"yaw": 4.88, "offset": Vector2(0.10, -0.06), "height": 0.78, "width": 0.147, "lean": 0.14, "wave": -0.05},
	]
	var segments := 5

	for spec in blade_specs:
		var yaw: float = float(spec["yaw"])
		var offset: Vector2 = spec["offset"]
		var h: float = float(spec["height"])
		var base_w: float = float(spec["width"])
		var lean: float = float(spec["lean"])
		var wave: float = float(spec["wave"])

		var right := Vector3(cos(yaw), 0.0, sin(yaw))
		var fwd := Vector3(-sin(yaw), 0.0, cos(yaw))

		for s in range(segments):
			var t0 := float(s) / float(segments)
			var t1 := float(s + 1) / float(segments)
			var w0 := base_w * (0.62 + 0.45 * sin(t0 * PI)) * (1.0 - 0.78 * t0 * t0)
			var w1 := base_w * (0.62 + 0.45 * sin(t1 * PI)) * (1.0 - 0.78 * t1 * t1)

			var c0 := Vector3(offset.x, t0 * h, offset.y) + fwd * (lean * t0 * t0 + sin(t0 * TAU) * wave)
			var c1 := Vector3(offset.x, t1 * h, offset.y) + fwd * (lean * t1 * t1 + sin(t1 * TAU) * wave)

			var p0l := c0 - right * w0
			var p0r := c0 + right * w0
			var p1l := c1 - right * w1
			var p1r := c1 + right * w1

			st.set_uv(Vector2(0.0, t0))
			st.add_vertex(p0l)
			st.set_uv(Vector2(1.0, t0))
			st.add_vertex(p0r)
			st.set_uv(Vector2(1.0, t1))
			st.add_vertex(p1r)

			st.set_uv(Vector2(0.0, t0))
			st.add_vertex(p0l)
			st.set_uv(Vector2(1.0, t1))
			st.add_vertex(p1r)
			st.set_uv(Vector2(0.0, t1))
			st.add_vertex(p1l)

	st.generate_normals()
	return st.commit()


static func _build_crossed_card_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	for card_idx in range(3):
		var angle := float(card_idx) * (PI / 3.0)
		var right := Vector3(cos(angle), 0.0, sin(angle)) * 0.5
		var bl := -right
		var br := right
		var tl := Vector3(-right.x, 1.0, -right.z)
		var tr := Vector3(right.x, 1.0, right.z)

		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 1.0))
		st.add_vertex(bl)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(1.0, 1.0))
		st.add_vertex(br)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(1.0, 0.0))
		st.add_vertex(tr)

		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 1.0))
		st.add_vertex(bl)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(1.0, 0.0))
		st.add_vertex(tr)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(tl)

	return st.commit()


static func _build_flora_atlas() -> ImageTexture:
	var tile := 48
	var img := Image.create(tile * 3, tile, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))

	# Tile 0: Sea-fern frond (curved stem + alternating serrated leaflets)
	var ox0 := 0
	for y in range(6, tile):
		var t := float(tile - 1 - y) / float(tile - 6)
		var cx := 24.0 + sin(t * 2.6) * 2.8
		var stem_c := Color(0.56 + 0.24 * t, 0.76 + 0.18 * t, 0.74 + 0.18 * t, 1.0)
		_plot_px(img, ox0 + roundi(cx), y, stem_c)
		if t < 0.75:
			_plot_px(img, ox0 + roundi(cx) - 1, y, stem_c.darkened(0.14))
		# Alternating leaflets
		if y % 4 == 0 and t > 0.12 and t < 0.94:
			var span := roundi((1.0 - absf(t - 0.45) * 1.45) * 13.0)
			span = maxi(span, 3)
			for side: int in [-1, 1]:
				for dx in range(1, span + 1):
					var ft := float(dx) / float(span)
					var py: int = y - roundi(ft * 2.6) + (1 if side > 0 else 0)
					var px: int = roundi(cx) + side * dx
					var leaf_c := Color(0.68 + 0.24 * ft, 0.88 + 0.10 * ft, 0.84 + 0.12 * ft, 1.0)
					_plot_px(img, ox0 + px, py, leaf_c)
					if ft < 0.75:
						_plot_px(img, ox0 + px, py + 1, leaf_c.darkened(0.16))

	# Tile 1: Seagrass tuft (9 slender arching pixel blades)
	var ox1 := tile
	var blades := [
		{"bx": 14, "lean": -9.5, "h": 30},
		{"bx": 17, "lean": -6.0, "h": 37},
		{"bx": 20, "lean": -3.2, "h": 41},
		{"bx": 22, "lean": -1.2, "h": 34},
		{"bx": 24, "lean": 0.6, "h": 43},
		{"bx": 26, "lean": 2.4, "h": 38},
		{"bx": 29, "lean": 5.0, "h": 40},
		{"bx": 31, "lean": 7.5, "h": 33},
		{"bx": 34, "lean": 10.0, "h": 27},
	]
	for b in blades:
		var bx: float = float(b["bx"])
		var lean: float = float(b["lean"])
		var bh: int = int(b["h"])
		for step in range(bh):
			var t := float(step) / float(bh)
			var y := tile - 1 - step
			var x := roundi(bx + lean * t * t)
			var col := Color(0.55 + 0.38 * t, 0.80 + 0.18 * t, 0.76 + 0.20 * t, 1.0)
			_plot_px(img, ox1 + x, y, col)
			if t < 0.65:
				_plot_px(img, ox1 + x + 1, y, col.darkened(0.15))

	# Tile 2: Sea-anemone / glowing frond crown
	var ox2 := tile * 2
	# Bulbous rooted base
	for y in range(tile - 12, tile):
		var ty := float(tile - 1 - y) / 12.0
		var half_w := roundi(10.0 - ty * 2.5)
		for dx in range(-half_w, half_w + 1):
			var shade := 0.72 + 0.20 * (1.0 - absf(float(dx)) / maxf(1.0, float(half_w)))
			_plot_px(img, ox2 + 24 + dx, y, Color(0.68 * shade, 0.78 * shade, 0.88 * shade, 1.0))
	# Waving tentacles with bright pixel tips
	for idx in range(9):
		var u := (float(idx) / 8.0) * 2.0 - 1.0
		var base_x := 24.0 + u * 8.5
		var tip_lean := u * 11.5
		var th := 22 + roundi((1.0 - absf(u)) * 12.0)
		for step in range(th):
			var t := float(step) / float(th)
			var y := tile - 10 - step
			var x := roundi(base_x + tip_lean * t * t + sin(t * PI + u * 2.0) * 1.4)
			var col := Color(0.70 + 0.25 * t, 0.84 + 0.14 * t, 0.90 + 0.10 * t, 1.0)
			_plot_px(img, ox2 + x, y, col)
			if t < 0.75:
				_plot_px(img, ox2 + x + 1, y, col.darkened(0.14))
		# Luminous bulb at tentacle tip
		var tip_y := tile - 10 - th
		var tip_x := roundi(base_x + tip_lean)
		var bulb := Color(0.96, 1.00, 0.98, 1.0)
		_plot_px(img, ox2 + tip_x, tip_y, bulb)
		_plot_px(img, ox2 + tip_x + 1, tip_y, bulb)
		_plot_px(img, ox2 + tip_x, tip_y - 1, bulb)

	return ImageTexture.create_from_image(img)


static func _plot_px(img: Image, x: int, y: int, col: Color) -> void:
	if x >= 0 and x < img.get_width() and y >= 0 and y < img.get_height():
		img.set_pixel(x, y, col)


static func _build_staghorn_coral_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# Rooted central trunk
	_add_tapered_tube(st, Vector3(0.0, 0.0, 0.0), Vector3(0.0, 0.28, 0.0), 0.14, 0.10, 5)

	# 4 primary limbs + 8 forked upper tips
	var limbs := [
		{"dir": Vector3(0.75, 0.85, 0.25), "len": 0.44, "sub_a": Vector3(0.30, 0.95, 0.35), "sub_b": Vector3(0.85, 0.65, -0.30)},
		{"dir": Vector3(-0.68, 0.90, 0.42), "len": 0.48, "sub_a": Vector3(-0.35, 0.95, 0.55), "sub_b": Vector3(-0.80, 0.62, -0.15)},
		{"dir": Vector3(-0.22, 0.88, -0.78), "len": 0.45, "sub_a": Vector3(-0.48, 0.88, -0.55), "sub_b": Vector3(0.32, 0.82, -0.75)},
		{"dir": Vector3(0.45, 0.94, -0.45), "len": 0.42, "sub_a": Vector3(0.18, 0.96, -0.22), "sub_b": Vector3(0.72, 0.70, -0.55)},
	]
	var hub := Vector3(0.0, 0.24, 0.0)
	for limb in limbs:
		var d: Vector3 = (limb["dir"] as Vector3).normalized()
		var p1 := hub + d * float(limb["len"])
		_add_tapered_tube(st, hub, p1, 0.085, 0.055, 5)
		var sa: Vector3 = (limb["sub_a"] as Vector3).normalized()
		var sb: Vector3 = (limb["sub_b"] as Vector3).normalized()
		var tip_a := p1 + sa * 0.36
		var tip_b := p1 + sb * 0.30
		tip_a.y = minf(tip_a.y, 1.0)
		tip_b.y = minf(tip_b.y, 0.94)
		_add_tapered_tube(st, p1, tip_a, 0.052, 0.022, 5)
		_add_tapered_tube(st, p1, tip_b, 0.048, 0.020, 5)

	st.generate_normals()
	return st.commit()


static func _build_fan_coral_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# Sturdy central pedestal
	_add_tapered_tube(st, Vector3(0.0, 0.0, 0.0), Vector3(0.0, 0.72, 0.0), 0.14, 0.07, 6)

	# 3 layered scalloped table/fan plates
	var tiers := [
		{"y": 0.30, "r": 0.48, "thick": 0.075, "tilt": Vector3(0.08, 0.0, -0.06), "offset": Vector3(0.08, 0.0, 0.05), "phase": 0.2},
		{"y": 0.58, "r": 0.62, "thick": 0.080, "tilt": Vector3(-0.07, 0.0, 0.09), "offset": Vector3(-0.09, 0.0, -0.04), "phase": 1.4},
		{"y": 0.86, "r": 0.42, "thick": 0.070, "tilt": Vector3(0.05, 0.0, 0.07), "offset": Vector3(0.04, 0.0, -0.07), "phase": 2.6},
	]
	for tier in tiers:
		_add_coral_plate(
			st,
			Vector3(tier["offset"].x, float(tier["y"]), tier["offset"].z),
			float(tier["r"]),
			float(tier["thick"]),
			tier["tilt"],
			float(tier["phase"]),
			12
		)

	st.generate_normals()
	return st.commit()


static func _add_tapered_tube(st: SurfaceTool, a: Vector3, b: Vector3, r_a: float, r_b: float, sides: int) -> void:
	var axis := (b - a).normalized()
	var ref := Vector3.RIGHT if absf(axis.dot(Vector3.RIGHT)) < 0.9 else Vector3.FORWARD
	var u_vec := axis.cross(ref).normalized()
	var v_vec := axis.cross(u_vec).normalized()

	var ring_a: Array[Vector3] = []
	var ring_b: Array[Vector3] = []
	for i in range(sides):
		var ang := TAU * float(i) / float(sides)
		var radial := u_vec * cos(ang) + v_vec * sin(ang)
		ring_a.append(a + radial * r_a)
		ring_b.append(b + radial * r_b)

	var va := clampf(a.y, 0.0, 1.0)
	var vb := clampf(b.y, 0.0, 1.0)
	for i in range(sides):
		var j := (i + 1) % sides
		var p0 := ring_a[i]
		var p1 := ring_a[j]
		var p2 := ring_b[j]
		var p3 := ring_b[i]

		st.set_uv(Vector2(0.0, va))
		st.add_vertex(p0)
		st.set_uv(Vector2(1.0, va))
		st.add_vertex(p1)
		st.set_uv(Vector2(1.0, vb))
		st.add_vertex(p2)

		st.set_uv(Vector2(0.0, va))
		st.add_vertex(p0)
		st.set_uv(Vector2(1.0, vb))
		st.add_vertex(p2)
		st.set_uv(Vector2(0.0, vb))
		st.add_vertex(p3)

		# Cap tip
		st.set_uv(Vector2(0.5, vb))
		st.add_vertex(b)
		st.set_uv(Vector2(0.0, vb))
		st.add_vertex(p3)
		st.set_uv(Vector2(1.0, vb))
		st.add_vertex(p2)


static func _add_coral_plate(st: SurfaceTool, center: Vector3, radius: float, thickness: float, tilt: Vector3, phase: float, segs: int) -> void:
	var basis := Basis.from_euler(tilt)
	var top_c := center + basis * Vector3(0.0, thickness * 0.5, 0.0)
	var bot_c := center + basis * Vector3(0.0, -thickness * 0.5, 0.0)
	var top_ring: Array[Vector3] = []
	var bot_ring: Array[Vector3] = []

	for i in range(segs):
		var ang := TAU * float(i) / float(segs)
		var scallop := 1.0 + 0.14 * sin(ang * 5.0 + phase) + 0.07 * cos(ang * 3.0 - phase)
		var r := radius * scallop
		var rim_lift := 0.04 * sin(ang * 4.0 + phase)
		var local_top := Vector3(cos(ang) * r, thickness * 0.38 + rim_lift, sin(ang) * r)
		var local_bot := Vector3(cos(ang) * r * 0.88, -thickness * 0.42 + rim_lift * 0.5, sin(ang) * r * 0.88)
		top_ring.append(center + basis * local_top)
		bot_ring.append(center + basis * local_bot)

	for i in range(segs):
		var j := (i + 1) % segs
		var tc_v := clampf(top_c.y, 0.0, 1.0)
		var t0_v := clampf(top_ring[i].y, 0.0, 1.0)
		var t1_v := clampf(top_ring[j].y, 0.0, 1.0)
		var b0_v := clampf(bot_ring[i].y, 0.0, 1.0)
		var b1_v := clampf(bot_ring[j].y, 0.0, 1.0)
		var bc_v := clampf(bot_c.y, 0.0, 1.0)

		# Top disc
		st.set_uv(Vector2(0.5, tc_v))
		st.add_vertex(top_c)
		st.set_uv(Vector2(0.0, t0_v))
		st.add_vertex(top_ring[i])
		st.set_uv(Vector2(1.0, t1_v))
		st.add_vertex(top_ring[j])

		# Bottom disc
		st.set_uv(Vector2(0.5, bc_v))
		st.add_vertex(bot_c)
		st.set_uv(Vector2(1.0, b1_v))
		st.add_vertex(bot_ring[j])
		st.set_uv(Vector2(0.0, b0_v))
		st.add_vertex(bot_ring[i])

		# Rim
		st.set_uv(Vector2(0.0, b0_v))
		st.add_vertex(bot_ring[i])
		st.set_uv(Vector2(1.0, b1_v))
		st.add_vertex(bot_ring[j])
		st.set_uv(Vector2(1.0, t1_v))
		st.add_vertex(top_ring[j])

		st.set_uv(Vector2(0.0, b0_v))
		st.add_vertex(bot_ring[i])
		st.set_uv(Vector2(1.0, t1_v))
		st.add_vertex(top_ring[j])
		st.set_uv(Vector2(0.0, t0_v))
		st.add_vertex(top_ring[i])


static func _build_bubble_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var radius := 0.105
	var rings := 6
	var segs := 8

	for r in range(rings):
		var v0 := float(r) / float(rings)
		var v1 := float(r + 1) / float(rings)
		var phi0 := v0 * PI
		var phi1 := v1 * PI
		for s in range(segs):
			var u0 := float(s) / float(segs)
			var u1 := float(s + 1) / float(segs)
			var th0 := u0 * TAU
			var th1 := u1 * TAU

			var p00 := Vector3(sin(phi0) * cos(th0), cos(phi0), sin(phi0) * sin(th0))
			var p10 := Vector3(sin(phi0) * cos(th1), cos(phi0), sin(phi0) * sin(th1))
			var p01 := Vector3(sin(phi1) * cos(th0), cos(phi1), sin(phi1) * sin(th0))
			var p11 := Vector3(sin(phi1) * cos(th1), cos(phi1), sin(phi1) * sin(th1))

			if r > 0:
				st.set_normal(p00)
				st.add_vertex(p00 * radius)
				st.set_normal(p10)
				st.add_vertex(p10 * radius)
				st.set_normal(p11)
				st.add_vertex(p11 * radius)
			if r < rings - 1:
				st.set_normal(p00)
				st.add_vertex(p00 * radius)
				st.set_normal(p11)
				st.add_vertex(p11 * radius)
				st.set_normal(p01)
				st.add_vertex(p01 * radius)

	return st.commit()
