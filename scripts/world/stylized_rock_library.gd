class_name StylizedRockLibrary
extends RefCounted

# ==============================================================================
# Ghibli-Style Rock & Mossy Boulder Asset Library
# - Loads CC0 Quaternius Stylized Nature MegaKit rock glTF assets
#   (Rock_Medium_1, Rock_Medium_2, Rock_Medium_3, Pebble_Round_1) + Rocks_Diffuse.png.
# - Normalizes each mesh so its bottom rests at y = 0.0 and XZ is centered.
# - Falls back to sculpted multi-faceted Ghibli boulder ArrayMeshes if any glTF
#   asset is unavailable, guaranteeing >= 4 distinct variants.
# - Applies shaders/ghibli_moss_rock.gdshader with painterly stone crevices and
#   upward-facing Ghibli moss blankets.
# ==============================================================================

const ROCK_PATHS := [
	"res://assets/models/nature/Rock_Medium_1.gltf",
	"res://assets/models/nature/Rock_Medium_2.gltf",
	"res://assets/models/nature/Rock_Medium_3.gltf",
	"res://assets/models/nature/Pebble_Round_1.gltf",
]
const ROCK_TEX_PATH := "res://assets/models/nature/Rocks_Diffuse.png"
const ROCK_SHADER_PATH := "res://shaders/ghibli_moss_rock.gdshader"

static var _cached_entries: Array[Dictionary] = []
static var _rock_tex: Texture2D
static var _rock_shader: Shader
static var _initialized: bool = false

static func ensure_loaded() -> void:
	if _initialized:
		return
	_initialized = true
	_rock_tex = _load_texture(ROCK_TEX_PATH)
	_rock_shader = load(ROCK_SHADER_PATH) as Shader

	for path in ROCK_PATHS:
		var entry := _load_and_normalize_rock(path)
		if not entry.is_empty():
			_cached_entries.append(entry)

	# Guarantee >= 4 variants even if a glTF fails to load
	var fallback_idx := 0
	while _cached_entries.size() < 4:
		_cached_entries.append(_build_sculpted_fallback_rock(fallback_idx))
		fallback_idx += 1

static func get_variant_count() -> int:
	ensure_loaded()
	return _cached_entries.size()

static func get_variant_aabb(variant_idx: int) -> AABB:
	ensure_loaded()
	if _cached_entries.is_empty():
		return AABB(Vector3(-0.5, 0.0, -0.5), Vector3(1.0, 1.0, 1.0))
	var entry: Dictionary = _cached_entries[posmod(variant_idx, _cached_entries.size())]
	return entry["aabb"]

static func create_rock_mesh_instance(
		variant_idx: int,
		target_scale: float,
		is_mossy: bool = true,
		rock_tint: Color = Color(0.76, 0.78, 0.74, 1.0),
		moss_tint: Color = Color(0.47, 0.65, 0.43, 1.0),
		moss_tip_tint: Color = Color(0.59, 0.74, 0.44, 1.0),
		moss_amount_override: float = -1.0) -> MeshInstance3D:
	ensure_loaded()
	var mi := MeshInstance3D.new()
	if _cached_entries.is_empty():
		mi.name = "RockMesh"
		return mi

	var entry: Dictionary = _cached_entries[posmod(variant_idx, _cached_entries.size())]
	var mesh: ArrayMesh = entry["mesh"]
	var aabb: AABB = entry["aabb"]
	var max_span := maxf(maxf(aabb.size.x, aabb.size.z), maxf(aabb.size.y, 0.5))
	var scale_f := maxf(target_scale, 0.35) / max_span

	mi.mesh = mesh
	mi.scale = Vector3.ONE * scale_f
	var world_h := aabb.size.y * scale_f
	mi.name = "OccluderMesh" if world_h >= 1.35 else "RockMesh"

	var mat := ShaderMaterial.new()
	mat.shader = _rock_shader
	mat.set_shader_parameter("rock_color", rock_tint)
	mat.set_shader_parameter("rock_crevice_color", rock_tint.darkened(0.36).lerp(Color(0.38, 0.44, 0.52), 0.25))
	var m_amt := 0.0
	if is_mossy:
		m_amt = moss_amount_override if moss_amount_override >= 0.0 else 0.68
	mat.set_shader_parameter("moss_amount", clampf(m_amt, 0.0, 1.0))
	mat.set_shader_parameter("moss_color", moss_tint)
	mat.set_shader_parameter("moss_tip_color", moss_tip_tint)
	if _rock_tex != null and not bool(entry.get("is_fallback", false)):
		mat.set_shader_parameter("albedo_tex", _rock_tex)
		mat.set_shader_parameter("use_albedo_tex", true)
	else:
		mat.set_shader_parameter("use_albedo_tex", false)

	mi.material_override = mat
	return mi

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

static func _load_and_normalize_rock(res_path: String) -> Dictionary:
	var src_mesh: Mesh = _extract_first_mesh(res_path)
	if src_mesh == null or src_mesh.get_surface_count() <= 0:
		return {}

	var raw_aabb := src_mesh.get_aabb()
	var offset := Vector3(
		-(raw_aabb.position.x + raw_aabb.size.x * 0.5),
		-raw_aabb.position.y,
		-(raw_aabb.position.z + raw_aabb.size.z * 0.5)
	)

	var out_mesh := ArrayMesh.new()
	for s in range(src_mesh.get_surface_count()):
		var mdt := MeshDataTool.new()
		if mdt.create_from_surface(src_mesh, s) != OK:
			continue
		var vcount := mdt.get_vertex_count()
		for i in range(vcount):
			mdt.set_vertex(i, mdt.get_vertex(i) + offset)
		mdt.commit_to_surface(out_mesh)

	if out_mesh.get_surface_count() <= 0:
		return {}

	return {
		"mesh": out_mesh,
		"aabb": out_mesh.get_aabb(),
		"source": res_path,
		"is_fallback": false,
	}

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

static func _build_sculpted_fallback_rock(seed_idx: int) -> Dictionary:
	# Multi-faceted Ghibli boulder fallback using displaced icosphere/sphere with flat-topped planes
	var sm := SphereMesh.new()
	sm.radius = 0.85
	sm.height = 1.25
	sm.radial_segments = 10
	sm.rings = 6
	var arr := sm.get_mesh_arrays()
	var src := ArrayMesh.new()
	src.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)

	var mdt := MeshDataTool.new()
	mdt.create_from_surface(src, 0)
	var phase := float(seed_idx) * 2.13 + 0.7
	var aspect := Vector3(1.15, 0.78 + float(seed_idx % 2) * 0.25, 0.92 + float((seed_idx + 1) % 2) * 0.22)
	var min_y := 1e9
	for i in range(mdt.get_vertex_count()):
		var v := mdt.get_vertex(i)
		var n1 := sin(v.x * 3.1 + phase) * cos(v.z * 2.7 - phase * 0.5)
		var n2 := sin((v.x + v.z) * 4.5 + v.y * 2.2 + phase)
		var disp := 1.0 + n1 * 0.16 + n2 * 0.08
		v = Vector3(v.x * aspect.x * disp, v.y * aspect.y * disp, v.z * aspect.z * disp)
		if v.y > 0.36:
			v.y = 0.36 + (v.y - 0.36) * 0.45 # Ghibli flat-topped ledge
		min_y = minf(min_y, v.y)
		mdt.set_vertex(i, v)
	for i in range(mdt.get_vertex_count()):
		var v := mdt.get_vertex(i)
		v.y -= min_y
		mdt.set_vertex(i, v)

	var out_mesh := ArrayMesh.new()
	mdt.commit_to_surface(out_mesh)
	var st := SurfaceTool.new()
	st.create_from(out_mesh, 0)
	st.generate_normals()
	var smooth_mesh := st.commit()
	return {
		"mesh": smooth_mesh,
		"aabb": smooth_mesh.get_aabb(),
		"source": "procedural_fallback_%d" % seed_idx,
		"is_fallback": true,
	}
