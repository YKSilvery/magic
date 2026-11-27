class_name StylizedTreeLibrary
extends RefCounted

# ==============================================================================
# Stylized Tree Asset Loader & Canopy Normal Unifier
# - Loads CC0 Quaternius Stylized Nature trees (CommonTree_1, CommonTree_2)
#   which have separate Trunk/Bark (surface 0) and Leaf Canopy (surface 1).
# - Recomputes canopy leaf normals via spherical dome normal transfer so leaf
#   cards shade as a cohesive painterly volume instead of noisy chaotic planes.
# - Applies our tgj-26-inspired two-tone + fresh-shadow shaders.
# ==============================================================================

const TREE_PATHS := [
	"res://assets/models/nature/CommonTree_1.gltf",
	"res://assets/models/nature/CommonTree_2.gltf",
]
const BARK_TEX_PATH := "res://assets/models/nature/Bark_NormalTree.png"
const LEAVES_TEX_PATH := "res://assets/models/nature/Leaves_NormalTree_C.png"

static var _cached_entries: Array[Dictionary] = []
static var _bark_tex: Texture2D
static var _leaves_tex: Texture2D
static var _bark_shader: Shader
static var _leaf_shader: Shader
static var _cap_shader: Shader
static var _cap_mat_shared: ShaderMaterial
static var _initialized: bool = false

static func ensure_loaded() -> void:
	if _initialized:
		return
	_initialized = true
	_bark_tex = _load_texture(BARK_TEX_PATH)
	_leaves_tex = _load_texture(LEAVES_TEX_PATH)
	_bark_shader = load("res://shaders/collapse_world.gdshader") as Shader
	_leaf_shader = load("res://shaders/foliage_canopy.gdshader") as Shader
	_cap_shader = load("res://shaders/wood_rings_cut.gdshader") as Shader
	if _cap_shader != null:
		_cap_mat_shared = ShaderMaterial.new()
		_cap_mat_shared.shader = _cap_shader
	for path in TREE_PATHS:
		var entry := _load_and_process_tree(path)
		if not entry.is_empty():
			_cached_entries.append(entry)

static func get_bark_shader() -> Shader:
	ensure_loaded()
	return _bark_shader

static func get_cap_shader() -> Shader:
	ensure_loaded()
	return _cap_shader

static func get_shared_cap_material() -> ShaderMaterial:
	ensure_loaded()
	return _cap_mat_shared

static func get_variant_count() -> int:
	ensure_loaded()
	return _cached_entries.size()

static func create_tree_mesh_instance(
		variant_idx: int,
		target_height: float,
		leaf_tint: Color,
		leaf_tip_tint: Color,
		bark_tint: Color = Color(0.84, 0.72, 0.60, 1.0)) -> MeshInstance3D:
	ensure_loaded()
	var mi := MeshInstance3D.new()
	mi.name = "OccluderMesh"
	if _cached_entries.is_empty():
		return mi

	var entry: Dictionary = _cached_entries[posmod(variant_idx, _cached_entries.size())]
	var mesh: ArrayMesh = entry["mesh"]
	var raw_height: float = maxf(float(entry["height"]), 0.5)
	var canopy_center: Vector3 = entry["canopy_center"]
	var bark_surf: int = int(entry["bark_surface"])
	var leaf_surf: int = int(entry["leaf_surface"])

	mi.mesh = mesh
	var scale_f := target_height / raw_height
	mi.scale = Vector3.ONE * scale_f

	var bark_mat := ShaderMaterial.new()
	bark_mat.shader = _bark_shader
	bark_mat.set_shader_parameter("albedo_color", bark_tint)
	if _bark_tex != null:
		bark_mat.set_shader_parameter("albedo_tex", _bark_tex)
		bark_mat.set_shader_parameter("use_albedo_tex", true)

	var leaf_mat := ShaderMaterial.new()
	leaf_mat.shader = _leaf_shader
	leaf_mat.set_shader_parameter("leaf_tint", leaf_tint)
	leaf_mat.set_shader_parameter("leaf_tip_tint", leaf_tip_tint)
	leaf_mat.set_shader_parameter("canopy_center", canopy_center)
	leaf_mat.set_shader_parameter("normal_sphere_blend", 0.90)
	leaf_mat.set_shader_parameter("upward_normal_bias", 0.38)
	if _leaves_tex != null:
		leaf_mat.set_shader_parameter("albedo_tex", _leaves_tex)
		leaf_mat.set_shader_parameter("use_albedo_tex", true)
	else:
		leaf_mat.set_shader_parameter("use_albedo_tex", false)

	if bark_surf >= 0 and bark_surf < mesh.get_surface_count():
		mi.set_surface_override_material(bark_surf, bark_mat)
	if leaf_surf >= 0 and leaf_surf < mesh.get_surface_count():
		mi.set_surface_override_material(leaf_surf, leaf_mat)

	mi.set_meta("tree_variant_idx", variant_idx)
	mi.set_meta("tree_target_height", target_height)
	mi.set_meta("tree_leaf_tint", leaf_tint)
	mi.set_meta("tree_leaf_tip_tint", leaf_tip_tint)
	mi.set_meta("tree_bark_tint", bark_tint)

	return mi

static func create_felled_tree_parts(
		variant_idx: int,
		target_height: float,
		leaf_tint: Color,
		leaf_tip_tint: Color,
		bark_tint: Color = Color(0.84, 0.72, 0.60, 1.0)) -> Dictionary:
	ensure_loaded()
	if _cached_entries.is_empty():
		return {}

	var entry: Dictionary = _cached_entries[posmod(variant_idx, _cached_entries.size())]
	var raw_height: float = maxf(float(entry["height"]), 0.5)
	var scale_f := target_height / raw_height
	var cut_y: float = float(entry["cut_y"])
	var cut_radius: float = float(entry["cut_radius"])
	var canopy_center: Vector3 = entry["canopy_center"]

	var bark_mat := ShaderMaterial.new()
	bark_mat.shader = _bark_shader
	bark_mat.set_shader_parameter("albedo_color", bark_tint)
	if _bark_tex != null:
		bark_mat.set_shader_parameter("albedo_tex", _bark_tex)
		bark_mat.set_shader_parameter("use_albedo_tex", true)

	var cap_mat := _cap_mat_shared
	if cap_mat == null:
		cap_mat = ShaderMaterial.new()
		cap_mat.shader = _cap_shader

	var leaf_mat := ShaderMaterial.new()
	leaf_mat.shader = _leaf_shader
	leaf_mat.set_shader_parameter("leaf_tint", leaf_tint)
	leaf_mat.set_shader_parameter("leaf_tip_tint", leaf_tip_tint)
	leaf_mat.set_shader_parameter("canopy_center", canopy_center - Vector3(0.0, cut_y, 0.0))
	leaf_mat.set_shader_parameter("normal_sphere_blend", 0.90)
	leaf_mat.set_shader_parameter("upward_normal_bias", 0.38)
	if _leaves_tex != null:
		leaf_mat.set_shader_parameter("albedo_tex", _leaves_tex)
		leaf_mat.set_shader_parameter("use_albedo_tex", true)
	else:
		leaf_mat.set_shader_parameter("use_albedo_tex", false)

	var stump_mesh: ArrayMesh = entry["stump_mesh"]
	var stump_bark_surf: int = int(entry["stump_bark_surf"])
	var stump_cap_surf: int = int(entry["stump_cap_surf"])

	var stump_mi := MeshInstance3D.new()
	stump_mi.name = "StumpMesh"
	stump_mi.mesh = stump_mesh
	stump_mi.scale = Vector3.ONE * scale_f
	if stump_bark_surf >= 0 and stump_bark_surf < stump_mesh.get_surface_count():
		stump_mi.set_surface_override_material(stump_bark_surf, bark_mat)
	if stump_cap_surf >= 0 and stump_cap_surf < stump_mesh.get_surface_count():
		stump_mi.set_surface_override_material(stump_cap_surf, cap_mat)

	var upper_mesh: ArrayMesh = entry["upper_mesh"]
	var upper_bark_surf: int = int(entry["upper_bark_surf"])
	var upper_leaf_surf: int = int(entry["upper_leaf_surf"])
	var upper_cap_surf: int = int(entry["upper_cap_surf"])

	var upper_mi := MeshInstance3D.new()
	upper_mi.name = "UpperTreeMesh"
	upper_mi.mesh = upper_mesh
	upper_mi.scale = Vector3.ONE * scale_f
	if upper_bark_surf >= 0 and upper_bark_surf < upper_mesh.get_surface_count():
		upper_mi.set_surface_override_material(upper_bark_surf, bark_mat)
	if upper_leaf_surf >= 0 and upper_leaf_surf < upper_mesh.get_surface_count():
		upper_mi.set_surface_override_material(upper_leaf_surf, leaf_mat)
	if upper_cap_surf >= 0 and upper_cap_surf < upper_mesh.get_surface_count():
		upper_mi.set_surface_override_material(upper_cap_surf, cap_mat)

	return {
		"stump_mi": stump_mi,
		"upper_mi": upper_mi,
		"cut_height_world": cut_y * scale_f,
		"upper_length_world": maxf(1.5, (raw_height - cut_y) * scale_f),
		"cut_radius_world": maxf(0.18, cut_radius * scale_f),
	}

static func _load_texture(res_path: String) -> Texture2D:
	if ResourceLoader.exists(res_path):
		var res := load(res_path)
		if res is Texture2D:
			return res as Texture2D
	var abs_path := ProjectSettings.globalize_path(res_path)
	if FileAccess.file_exists(abs_path):
		var img := Image.load_from_file(abs_path)
		if img != null and not img.is_empty():
			return ImageTexture.create_from_image(img)
	return null

static func _load_and_process_tree(res_path: String) -> Dictionary:
	var src_mesh: Mesh = _extract_first_mesh(res_path)
	if src_mesh == null:
		return {}

	var bark_surf := 0
	var leaf_surf := 1 if src_mesh.get_surface_count() > 1 else -1

	# Identify leaf vs bark surface by material name if available
	for s in range(src_mesh.get_surface_count()):
		var smat := src_mesh.surface_get_material(s)
		if smat != null:
			var mname := smat.resource_name.to_lower()
			if mname.contains("leaf") or mname.contains("leaves"):
				leaf_surf = s
			elif mname.contains("bark") or mname.contains("trunk"):
				bark_surf = s

	var out_mesh := ArrayMesh.new()
	var full_aabb := src_mesh.get_aabb()
	var canopy_center := Vector3(0.0, full_aabb.position.y + full_aabb.size.y * 0.68, 0.0)

	for s in range(src_mesh.get_surface_count()):
		var mdt := MeshDataTool.new()
		var err := mdt.create_from_surface(src_mesh, s)
		if err != OK:
			continue

		if s == leaf_surf:
			# Compute canopy bounding box center and transfer smooth dome normals
			# to every leaf vertex so lighting is unified and never chaotic.
			var vcount := mdt.get_vertex_count()
			if vcount > 0:
				var min_v := mdt.get_vertex(0)
				var max_v := min_v
				for i in range(1, vcount):
					var v := mdt.get_vertex(i)
					min_v = min_v.min(v)
					max_v = max_v.max(v)
				var c := (min_v + max_v) * 0.5
				# Shift dome origin slightly down so upper crown faces sun & lower crown catches cool shadow
				var dome_origin := Vector3(c.x, c.y - (max_v.y - min_v.y) * 0.16, c.z)
				canopy_center = dome_origin
				for i in range(vcount):
					var v := mdt.get_vertex(i)
					var radial := v - dome_origin
					var rlen := maxf(radial.length(), 0.25)
					var smooth_n := (radial + Vector3(0.0, 0.35 * rlen, 0.0)).normalized()
					mdt.set_vertex_normal(i, smooth_n)

		mdt.commit_to_surface(out_mesh)

	var cut_y: float = full_aabb.position.y + full_aabb.size.y * 0.14
	var lower_clip: Dictionary = _clip_surface_by_y(out_mesh, bark_surf, cut_y, false, 0.0)
	var upper_clip: Dictionary = _clip_surface_by_y(out_mesh, bark_surf, cut_y, true, -cut_y)

	var cut_points: PackedVector2Array = lower_clip["cut_points"]
	if cut_points.is_empty():
		cut_points = upper_clip["cut_points"]

	var cut_center_xz := Vector2(
		full_aabb.position.x + full_aabb.size.x * 0.5,
		full_aabb.position.z + full_aabb.size.z * 0.5
	)
	var cut_radius := 0.32
	if not cut_points.is_empty():
		var sum_xz := Vector2.ZERO
		for pt in cut_points:
			sum_xz += pt
		cut_center_xz = sum_xz / float(cut_points.size())
		var sum_dist := 0.0
		for pt in cut_points:
			sum_dist += pt.distance_to(cut_center_xz)
		cut_radius = clampf(sum_dist / float(cut_points.size()), 0.18, 1.2)

	var stump_mesh := ArrayMesh.new()
	var lower_arrays: Array = lower_clip["arrays"]
	if lower_arrays.is_empty():
		lower_arrays = _build_cylinder_arrays(cut_center_xz, full_aabb.position.y, cut_y, cut_radius, 16)
	var stump_bark_surf := stump_mesh.get_surface_count()
	stump_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, lower_arrays)
	var stump_cap_surf := stump_mesh.get_surface_count()
	var stump_cap_arrays := _build_cut_cap_arrays(cut_center_xz, cut_y, cut_radius, true, 18)
	stump_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, stump_cap_arrays)

	var upper_mesh := ArrayMesh.new()
	var upper_arrays: Array = upper_clip["arrays"]
	if upper_arrays.is_empty():
		upper_arrays = _build_cylinder_arrays(cut_center_xz, 0.0, maxf(full_aabb.size.y - cut_y, 0.5), cut_radius * 0.85, 16)
	var upper_bark_surf := upper_mesh.get_surface_count()
	upper_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, upper_arrays)

	var upper_leaf_surf := -1
	if leaf_surf >= 0 and leaf_surf < out_mesh.get_surface_count():
		var shifted_leaf_arrays := _shift_surface_y(out_mesh, leaf_surf, -cut_y)
		if not shifted_leaf_arrays.is_empty():
			upper_leaf_surf = upper_mesh.get_surface_count()
			upper_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, shifted_leaf_arrays)

	var upper_cap_surf := upper_mesh.get_surface_count()
	var upper_cap_arrays := _build_cut_cap_arrays(cut_center_xz, 0.0, cut_radius, false, 18)
	upper_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, upper_cap_arrays)

	return {
		"mesh": out_mesh,
		"height": full_aabb.size.y,
		"canopy_center": canopy_center,
		"bark_surface": bark_surf,
		"leaf_surface": leaf_surf,
		"stump_mesh": stump_mesh,
		"upper_mesh": upper_mesh,
		"cut_y": cut_y,
		"cut_radius": cut_radius,
		"stump_bark_surf": stump_bark_surf,
		"stump_cap_surf": stump_cap_surf,
		"upper_bark_surf": upper_bark_surf,
		"upper_leaf_surf": upper_leaf_surf,
		"upper_cap_surf": upper_cap_surf,
	}

static func _clip_surface_by_y(
		src_mesh: Mesh,
		surf_idx: int,
		cut_y: float,
		keep_above: bool,
		y_offset: float) -> Dictionary:
	var cut_points := PackedVector2Array()
	if src_mesh == null or surf_idx < 0 or surf_idx >= src_mesh.get_surface_count():
		return {"arrays": [], "cut_points": cut_points}

	var mdt := MeshDataTool.new()
	if mdt.create_from_surface(src_mesh, surf_idx) != OK:
		return {"arrays": [], "cut_points": cut_points}

	var out_verts := PackedVector3Array()
	var out_norms := PackedVector3Array()
	var out_uvs := PackedVector2Array()

	var face_count := mdt.get_face_count()
	for f in range(face_count):
		var i0 := mdt.get_face_vertex(f, 0)
		var i1 := mdt.get_face_vertex(f, 1)
		var i2 := mdt.get_face_vertex(f, 2)

		var vs: Array[Vector3] = [mdt.get_vertex(i0), mdt.get_vertex(i1), mdt.get_vertex(i2)]
		var ns: Array[Vector3] = [mdt.get_vertex_normal(i0), mdt.get_vertex_normal(i1), mdt.get_vertex_normal(i2)]
		var uvs: Array[Vector2] = [mdt.get_vertex_uv(i0), mdt.get_vertex_uv(i1), mdt.get_vertex_uv(i2)]

		var inside: Array[bool] = [
			(vs[0].y >= cut_y) == keep_above,
			(vs[1].y >= cut_y) == keep_above,
			(vs[2].y >= cut_y) == keep_above,
		]
		var in_count := (1 if inside[0] else 0) + (1 if inside[1] else 0) + (1 if inside[2] else 0)

		if in_count == 0:
			continue
		elif in_count == 3:
			for k in range(3):
				var p := vs[k]
				p.y += y_offset
				out_verts.append(p)
				out_norms.append(ns[k])
				out_uvs.append(uvs[k])
		elif in_count == 1:
			var a := 0
			if inside[1]:
				a = 1
			elif inside[2]:
				a = 2
			var b := (a + 1) % 3
			var c := (a + 2) % 3

			var ab := _intersect_edge_y(vs[a], ns[a], uvs[a], vs[b], ns[b], uvs[b], cut_y)
			var ac := _intersect_edge_y(vs[a], ns[a], uvs[a], vs[c], ns[c], uvs[c], cut_y)
			var pab: Vector3 = ab["pos"]
			var pac: Vector3 = ac["pos"]
			cut_points.append(Vector2(pab.x, pab.z))
			cut_points.append(Vector2(pac.x, pac.z))

			var pa := vs[a]
			pa.y += y_offset
			pab.y += y_offset
			pac.y += y_offset

			out_verts.append(pa)
			out_norms.append(ns[a])
			out_uvs.append(uvs[a])
			out_verts.append(pab)
			out_norms.append(ab["normal"])
			out_uvs.append(ab["uv"])
			out_verts.append(pac)
			out_norms.append(ac["normal"])
			out_uvs.append(ac["uv"])
		else:
			# in_count == 2: rotate so the single outside vertex is c
			var c := 0
			if not inside[1]:
				c = 1
			elif not inside[2]:
				c = 2
			var a := (c + 1) % 3
			var b := (c + 2) % 3

			var ac := _intersect_edge_y(vs[a], ns[a], uvs[a], vs[c], ns[c], uvs[c], cut_y)
			var bc := _intersect_edge_y(vs[b], ns[b], uvs[b], vs[c], ns[c], uvs[c], cut_y)
			var pac: Vector3 = ac["pos"]
			var pbc: Vector3 = bc["pos"]
			cut_points.append(Vector2(pac.x, pac.z))
			cut_points.append(Vector2(pbc.x, pbc.z))

			var pa := vs[a]
			var pb := vs[b]
			pa.y += y_offset
			pb.y += y_offset
			pac.y += y_offset
			pbc.y += y_offset

			# Triangle 1: (a, b, bc)
			out_verts.append(pa)
			out_norms.append(ns[a])
			out_uvs.append(uvs[a])
			out_verts.append(pb)
			out_norms.append(ns[b])
			out_uvs.append(uvs[b])
			out_verts.append(pbc)
			out_norms.append(bc["normal"])
			out_uvs.append(bc["uv"])

			# Triangle 2: (a, bc, ac)
			out_verts.append(pa)
			out_norms.append(ns[a])
			out_uvs.append(uvs[a])
			out_verts.append(pbc)
			out_norms.append(bc["normal"])
			out_uvs.append(bc["uv"])
			out_verts.append(pac)
			out_norms.append(ac["normal"])
			out_uvs.append(ac["uv"])

	if out_verts.is_empty():
		return {"arrays": [], "cut_points": cut_points}

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = out_verts
	arrays[Mesh.ARRAY_NORMAL] = out_norms
	arrays[Mesh.ARRAY_TEX_UV] = out_uvs
	return {"arrays": arrays, "cut_points": cut_points}

static func _intersect_edge_y(
		va: Vector3, na: Vector3, uva: Vector2,
		vb: Vector3, nb: Vector3, uvb: Vector2,
		cut_y: float) -> Dictionary:
	var denom := vb.y - va.y
	var t := clampf((cut_y - va.y) / denom, 0.0, 1.0) if absf(denom) > 0.000001 else 0.5
	var pos := va.lerp(vb, t)
	pos.y = cut_y
	var nrm := na.lerp(nb, t)
	nrm = nrm.normalized() if nrm.length_squared() > 0.0001 else Vector3.UP
	var uv := uva.lerp(uvb, t)
	return {"pos": pos, "normal": nrm, "uv": uv}

static func _build_cut_cap_arrays(
		center_xz: Vector2,
		y_val: float,
		radius: float,
		face_up: bool,
		segments: int = 18) -> Array:
	var seg := maxi(segments, 6)
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var nrm := Vector3.UP if face_up else Vector3.DOWN
	var center_pos := Vector3(center_xz.x, y_val, center_xz.y)
	var center_uv := Vector2(0.5, 0.5)

	for i in range(seg):
		var a0 := TAU * float(i) / float(seg)
		var a1 := TAU * float(i + 1) / float(seg)
		var p0 := Vector3(center_xz.x + cos(a0) * radius, y_val, center_xz.y + sin(a0) * radius)
		var p1 := Vector3(center_xz.x + cos(a1) * radius, y_val, center_xz.y + sin(a1) * radius)
		var uv0 := Vector2(0.5, 0.5) + Vector2(cos(a0), sin(a0)) * 0.5
		var uv1 := Vector2(0.5, 0.5) + Vector2(cos(a1), sin(a1)) * 0.5

		if face_up:
			verts.append(center_pos)
			verts.append(p0)
			verts.append(p1)
			uvs.append(center_uv)
			uvs.append(uv0)
			uvs.append(uv1)
		else:
			verts.append(center_pos)
			verts.append(p1)
			verts.append(p0)
			uvs.append(center_uv)
			uvs.append(uv1)
			uvs.append(uv0)
		norms.append(nrm)
		norms.append(nrm)
		norms.append(nrm)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	return arrays

static func _build_cylinder_arrays(
		center_xz: Vector2,
		y_bottom: float,
		y_top: float,
		radius: float,
		segments: int = 16) -> Array:
	var seg := maxi(segments, 6)
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()

	for i in range(seg):
		var u0 := float(i) / float(seg)
		var u1 := float(i + 1) / float(seg)
		var a0 := TAU * u0
		var a1 := TAU * u1
		var n0 := Vector3(cos(a0), 0.0, sin(a0))
		var n1 := Vector3(cos(a1), 0.0, sin(a1))
		var b0 := Vector3(center_xz.x + n0.x * radius, y_bottom, center_xz.y + n0.z * radius)
		var b1 := Vector3(center_xz.x + n1.x * radius, y_bottom, center_xz.y + n1.z * radius)
		var t0 := Vector3(center_xz.x + n0.x * radius, y_top, center_xz.y + n0.z * radius)
		var t1 := Vector3(center_xz.x + n1.x * radius, y_top, center_xz.y + n1.z * radius)

		# Outward facing CW when viewed from outside
		verts.append(b0)
		verts.append(t1)
		verts.append(t0)
		norms.append(n0)
		norms.append(n1)
		norms.append(n0)
		uvs.append(Vector2(u0, 0.0))
		uvs.append(Vector2(u1, 1.0))
		uvs.append(Vector2(u0, 1.0))

		verts.append(b0)
		verts.append(b1)
		verts.append(t1)
		norms.append(n0)
		norms.append(n1)
		norms.append(n1)
		uvs.append(Vector2(u0, 0.0))
		uvs.append(Vector2(u1, 0.0))
		uvs.append(Vector2(u1, 1.0))

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	return arrays

static func _shift_surface_y(src_mesh: Mesh, surf_idx: int, y_offset: float) -> Array:
	if src_mesh == null or surf_idx < 0 or surf_idx >= src_mesh.get_surface_count():
		return []
	var src_arrays := src_mesh.surface_get_arrays(surf_idx)
	if src_arrays.is_empty():
		return []
	var verts: PackedVector3Array = src_arrays[Mesh.ARRAY_VERTEX]
	if verts.is_empty():
		return []
	var shifted := PackedVector3Array()
	shifted.resize(verts.size())
	for i in range(verts.size()):
		var v := verts[i]
		v.y += y_offset
		shifted[i] = v
	var out_arrays := src_arrays.duplicate()
	out_arrays[Mesh.ARRAY_VERTEX] = shifted
	return out_arrays

static func _extract_first_mesh(res_path: String) -> Mesh:
	var root_node: Node = null
	if ResourceLoader.exists(res_path):
		var packed := load(res_path)
		if packed is PackedScene:
			root_node = (packed as PackedScene).instantiate()

	if root_node == null:
		var abs_path := ProjectSettings.globalize_path(res_path)
		if FileAccess.file_exists(abs_path):
			var doc := GLTFDocument.new()
			var state := GLTFState.new()
			if doc.append_from_file(abs_path, state) == OK:
				root_node = doc.generate_scene(state)

	if root_node == null:
		return null

	var found := _find_mesh_recursive(root_node)
	root_node.free()
	return found

static func _find_mesh_recursive(node: Node) -> Mesh:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		return (node as MeshInstance3D).mesh
	for child in node.get_children():
		var m := _find_mesh_recursive(child)
		if m != null:
			return m
	return null
