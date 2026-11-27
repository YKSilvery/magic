class_name GrassFringeEmbedder
extends Node3D

# ==============================================================================
# Object-Base Grass Fringe Embedder ("毛边效果")
# - Generates lightweight serrated grass collar ribbons around the bottom
#   perimeter of 3D objects sitting on grass:
#   1. PersistentBase exterior perimeter (skipping front doorway/ramp & dirt)
#   2. ResourceNodes (crystals, resin, gel, wood, moss — hides cleanly on deplete)
#   3. World props (trees, crystal spires, ruin pillars)
# - Shares the exact TurfMap tile_value_tex & grass_color_ramp with terrain_turf
#   so the fringe matches the grass floor underneath with zero color or lighting seam.
# ==============================================================================

const FRINGE_SHADER_PATH := "res://shaders/grass_fringe.gdshader"
const BASE_SINK_Y: float = -0.025 # Slight sink below ground so slopes never show gaps
const TOP_FLARE_OUT: float = 0.05 # Gentle outward flare so blades stand clear of walls/plinths
const MIN_OBJECT_HEIGHT: float = 0.22 # Auto-apply fringe to all static objects taller than grass

var fringe_material: ShaderMaterial
var static_mesh_instance: MeshInstance3D
var resource_collars_root: Node3D

var base_segment_count: int = 0
var prop_collar_count: int = 0
var resource_collar_count: int = 0
var total_collar_count: int = 0

static func create_fringe_material(
		turf_map: TurfMap,
		terrain_mat: ShaderMaterial = null,
		is_world_a: bool = true,
		fringe_height: float = 0.18,
		fringe_density: float = 14.0) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load(FRINGE_SHADER_PATH) as Shader

	if terrain_mat != null:
		for pname in [
			"tile_value_tex", "world_size", "tile_size", "dirt_threshold", "noise_seed_offset",
			"grass_color_ramp", "world_pixel_density", "edge_noise_scale", "edge_breakup_strength",
			"hf_breakup_scale", "hf_island_strength",
			"lit_base_color", "lit_highlight_color", "terminator", "softness",
			"shadow_saturation", "shadow_hue_shift",
			"collapsed_tint", "edge_glow_color", "wireframe_color",
		]:
			var val: Variant = terrain_mat.get_shader_parameter(pname)
			if val != null:
				mat.set_shader_parameter(pname, val)
	else:
		mat.set_shader_parameter("grass_color_ramp", TurfMap.wrap_gradient_texture(TurfMap.create_default_grass_gradient(is_world_a)))

	if turf_map != null:
		TurfMap.apply_turf_map_to_material(mat, turf_map)

	mat.set_shader_parameter("blade_density", clampf(fringe_density, 6.0, 24.0))
	mat.set_shader_parameter("height_scale", clampf(fringe_height / 0.18, 0.25, 2.5))
	return mat

func build_for_world(
		world_root: Node3D,
		turf_map: TurfMap,
		height_fn: Callable,
		terrain_mat: ShaderMaterial,
		is_world_a: bool = true,
		art_style: ArtStyleController = null) -> void:
	if turf_map == null:
		return

	var enabled := art_style.fringe_enabled if art_style != null else true
	var f_height := art_style.fringe_height if art_style != null else 0.18
	var f_density := art_style.fringe_density if art_style != null else 14.0

	fringe_material = create_fringe_material(turf_map, terrain_mat, is_world_a, f_height, f_density)
	visible = enabled
	if art_style != null and is_world_a:
		art_style.bind_runtime_fringe(fringe_material, self)

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	var indices := PackedInt32Array()

	base_segment_count = 0
	prop_collar_count = 0
	resource_collar_count = 0

	# 1. PersistentBase exterior perimeter (centered at world origin, outside corner buttresses & plinth)
	base_segment_count = _append_persistent_base_fringe(
		verts, norms, uvs, cols, indices, turf_map, height_fn, 0.28)

	# 2. All tall static structures, buildings, trees, Ghibli rocks, and props (height > 0.22m)
	var static_containers: Array[Node] = []
	for group_name in ["Props", "Buildings", "Structures"]:
		var grp := world_root.get_node_or_null(group_name)
		if grp != null:
			static_containers.append(grp)
	# Also scan any other static structure containers under world_root that aren't terrain/nav/foliage/resources
	var skip_names := {
		"Props": true, "Buildings": true, "Structures": true,
		"Resources": true, "Hazards": true, "Navigation": true, "Nav": true,
		"Terrain": true, "Ground": true, "Turf": true,
		"Grass": true, "GrassField": true, "GrassFringeEmbedder": true,
		"Foliage": true, "Items": true, "Loot": true,
	}
	for child in world_root.get_children():
		if child is Node3D and not skip_names.has(child.name):
			if child is StaticBody3D:
				static_containers.append(world_root)
				break
			elif child.get_child_count() > 0:
				var has_static := false
				for sub in child.get_children():
					if sub is StaticBody3D or sub is MeshInstance3D:
						has_static = true
						break
				if has_static and not child.name.contains("Terrain") and not child.name.contains("Grass") and not child.name.contains("Nav"):
					static_containers.append(child)

	var visited := {}
	var idx := 0
	for container in static_containers:
		for child in container.get_children():
			if not (child is Node3D):
				continue
			if visited.has(child.get_instance_id()):
				continue
			if container == world_root and skip_names.has(child.name):
				continue
			visited[child.get_instance_id()] = true
			var n3 := child as Node3D
			var seed_val := fmod(float(idx) * 0.371 + 0.13, 1.0)
			if _append_prop_fringe(verts, norms, uvs, cols, indices, n3, turf_map, height_fn, seed_val):
				prop_collar_count += 1
			idx += 1

	# Commit static combined ArrayMesh (base + all trees/rocks = 1 draw call)
	if not verts.is_empty():
		var mesh := _commit_mesh(verts, norms, uvs, cols, indices)
		static_mesh_instance = MeshInstance3D.new()
		static_mesh_instance.name = "StaticObjectFringes"
		static_mesh_instance.mesh = mesh
		static_mesh_instance.material_override = fringe_material
		static_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(static_mesh_instance)

	# 3. ResourceNodes -> individual lightweight collars that hide cleanly when depleted
	resource_collars_root = Node3D.new()
	resource_collars_root.name = "ResourceFringes"
	add_child(resource_collars_root)

	var res_grp := world_root.get_node_or_null("Resources")
	if res_grp != null:
		var r_idx := 0
		for child in res_grp.get_children():
			if not (child is ResourceNode):
				continue
			var rn := child as ResourceNode
			if not _is_grass_at(turf_map, rn.position.x, rn.position.z):
				continue
			var seed_val := fmod(float(r_idx) * 0.419 + 0.29, 1.0)
			var collar := _build_resource_collar(rn, turf_map, height_fn, seed_val)
			if collar != null:
				resource_collars_root.add_child(collar)
				rn.depleted.connect(func(_node: ResourceNode) -> void:
					if is_instance_valid(collar):
						collar.visible = false
				)
				resource_collar_count += 1
			r_idx += 1

	total_collar_count = (1 if base_segment_count > 0 else 0) + prop_collar_count + resource_collar_count

func _append_persistent_base_fringe(
		verts: PackedVector3Array,
		norms: PackedVector3Array,
		uvs: PackedVector2Array,
		cols: PackedColorArray,
		indices: PackedInt32Array,
		turf_map: TurfMap,
		height_fn: Callable,
		blade_h: float) -> int:
	# Hug the true exterior perimeter of the upgraded sci-fi outpost:
	# Corner buttress boots extend to SHIP_HALF + 0.30m (2.80m), plinth skirt to +0.21m (2.71m).
	var hw := GameConfig.SHIP_HALF_W
	var hd := GameConfig.SHIP_HALF_D
	var hx := hw + 0.34
	var hz := hd + 0.34
	var door_half_clear := 1.48 # Skip front doorway & grated entry ramp on +Z side
	var seg_len := 0.55
	var emitted := 0

	# North wall (-Z), facing -Z
	emitted += _append_wall_run(
		verts, norms, uvs, cols, indices,
		Vector2(-hx, -hz), Vector2(hx, -hz), Vector2(0.0, -1.0),
		seg_len, blade_h, 0.11, turf_map, height_fn)
	# East wall (+X), facing +X
	emitted += _append_wall_run(
		verts, norms, uvs, cols, indices,
		Vector2(hx, -hz), Vector2(hx, hz), Vector2(1.0, 0.0),
		seg_len, blade_h, 0.37, turf_map, height_fn)
	# West wall (-X), facing -X
	emitted += _append_wall_run(
		verts, norms, uvs, cols, indices,
		Vector2(-hx, hz), Vector2(-hx, -hz), Vector2(-1.0, 0.0),
		seg_len, blade_h, 0.63, turf_map, height_fn)
	# South wall (+Z) left & right wings, skipping center doorway & ramp
	emitted += _append_wall_run(
		verts, norms, uvs, cols, indices,
		Vector2(-hx, hz), Vector2(-door_half_clear, hz), Vector2(0.0, 1.0),
		seg_len, blade_h, 0.81, turf_map, height_fn)
	emitted += _append_wall_run(
		verts, norms, uvs, cols, indices,
		Vector2(door_half_clear, hz), Vector2(hx, hz), Vector2(0.0, 1.0),
		seg_len, blade_h, 0.93, turf_map, height_fn)

	# Also hug the East exterior cargo crates & amber fuel canister (taller than grass)
	if _append_box_ring(verts, norms, uvs, cols, indices, hw + 0.56, -0.34, 0.40, 0.42, deg_to_rad(4.0), 0.22, 0.24, turf_map, height_fn):
		emitted += 1
	if _append_box_ring(verts, norms, uvs, cols, indices, hw + 0.56, 0.52, 0.36, 0.39, deg_to_rad(-3.0), 0.22, 0.52, turf_map, height_fn):
		emitted += 1
	if _append_circle_ring(verts, norms, uvs, cols, indices, hw + 0.50, 1.26, 0.30, 10, 0.21, 0.77, turf_map, height_fn):
		emitted += 1
	return emitted

func _append_wall_run(
		verts: PackedVector3Array,
		norms: PackedVector3Array,
		uvs: PackedVector2Array,
		cols: PackedColorArray,
		indices: PackedInt32Array,
		p_start: Vector2,
		p_end: Vector2,
		out_dir: Vector2,
		seg_len: float,
		blade_h: float,
		seed_val: float,
		turf_map: TurfMap,
		height_fn: Callable) -> int:
	var total_len := p_start.distance_to(p_end)
	if total_len <= 0.05:
		return 0
	var steps := maxi(int(ceil(total_len / seg_len)), 1)
	var emitted := 0
	var u_cursor := 0.0
	for i in range(steps):
		var t0 := float(i) / float(steps)
		var t1 := float(i + 1) / float(steps)
		var a := p_start.lerp(p_end, t0)
		var b := p_start.lerp(p_end, t1)
		var mid_on := (a + b) * 0.5
		var mid_out := mid_on + out_dir * 0.20
		var seg_d := a.distance_to(b)
		if _is_grass_at(turf_map, mid_out.x, mid_out.y) or _is_grass_at(turf_map, mid_on.x, mid_on.y):
			_emit_fringe_quad(
				verts, norms, uvs, cols, indices,
				a, b, out_dir, u_cursor, u_cursor + seg_d,
				blade_h, seed_val, height_fn)
			emitted += 1
		u_cursor += seg_d
	return emitted

func _append_prop_fringe(
		verts: PackedVector3Array,
		norms: PackedVector3Array,
		uvs: PackedVector2Array,
		cols: PackedColorArray,
		indices: PackedInt32Array,
		prop: Node3D,
		turf_map: TurfMap,
		height_fn: Callable,
		seed_val: float) -> bool:
	var fp := _compute_node_footprint(prop)
	var height: float = float(fp["height"])
	if height <= MIN_OBJECT_HEIGHT:
		return false

	var cx := prop.position.x + float(fp["offset_x"])
	var cz := prop.position.z + float(fp["offset_z"])
	var hx: float = float(fp["hx"])
	var hz: float = float(fp["hz"])
	var is_box: bool = bool(fp["is_box"])
	var radius := clampf((hx + hz) * 0.5, 0.30, 3.2)
	var blade_h := clampf(0.18 + minf(height, 2.5) * 0.032, 0.19, 0.27)

	if is_box:
		return _append_box_ring(
			verts, norms, uvs, cols, indices,
			cx, cz, hx + 0.04, hz + 0.04, prop.rotation.y,
			blade_h, seed_val, turf_map, height_fn)
	else:
		var segs := clampi(int(round(radius * 14.0)), 10, 24)
		return _append_circle_ring(
			verts, norms, uvs, cols, indices,
			cx, cz, radius + 0.03, segs, blade_h, seed_val, turf_map, height_fn)

static func _compute_node_footprint(node: Node3D) -> Dictionary:
	# Inspect CollisionShape3D and MeshInstance3D descendants to determine real XZ footprint & height.
	var col_has := false
	var col_is_box := false
	var col_hx := 0.0
	var col_hz := 0.0
	var col_h := 0.0
	var col_off_x := 0.0
	var col_off_z := 0.0

	var mesh_has := false
	var mesh_is_box := false
	var mesh_min := Vector3(1e9, 1e9, 1e9)
	var mesh_max := Vector3(-1e9, -1e9, -1e9)

	var stack: Array[Node] = [node]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		for ch in cur.get_children():
			stack.append(ch)
		if cur is CollisionShape3D:
			var cs := cur as CollisionShape3D
			if cs.shape != null:
				col_has = true
				var sc := cs.scale
				if cs.shape is BoxShape3D:
					var bs := cs.shape as BoxShape3D
					col_is_box = true
					col_hx = maxf(col_hx, bs.size.x * 0.5 * absf(sc.x))
					col_hz = maxf(col_hz, bs.size.z * 0.5 * absf(sc.z))
					col_h = maxf(col_h, bs.size.y * absf(sc.y))
				elif cs.shape is CylinderShape3D:
					var cyl := cs.shape as CylinderShape3D
					col_hx = maxf(col_hx, cyl.radius * absf(sc.x))
					col_hz = maxf(col_hz, cyl.radius * absf(sc.z))
					col_h = maxf(col_h, cyl.height * absf(sc.y))
				elif cs.shape is CapsuleShape3D:
					var cap := cs.shape as CapsuleShape3D
					col_hx = maxf(col_hx, cap.radius * absf(sc.x))
					col_hz = maxf(col_hz, cap.radius * absf(sc.z))
					col_h = maxf(col_h, cap.height * absf(sc.y))
				elif cs.shape is SphereShape3D:
					var sph := cs.shape as SphereShape3D
					col_hx = maxf(col_hx, sph.radius * absf(sc.x))
					col_hz = maxf(col_hz, sph.radius * absf(sc.z))
					col_h = maxf(col_h, sph.radius * 2.0 * absf(sc.y))
				if cs != node:
					col_off_x = cs.position.x
					col_off_z = cs.position.z
		elif cur is MeshInstance3D:
			var mi := cur as MeshInstance3D
			if mi.mesh != null:
				var aabb := mi.mesh.get_aabb()
				var pos_off := mi.position if mi != node else Vector3.ZERO
				var sc := mi.scale
				var p0 := pos_off + aabb.position * sc
				var p1 := pos_off + (aabb.position + aabb.size) * sc
				var lo := p0.min(p1)
				var hi := p0.max(p1)
				mesh_min = mesh_min.min(lo)
				mesh_max = mesh_max.max(hi)
				mesh_has = true
				if mi.mesh is BoxMesh:
					mesh_is_box = true

	var mesh_h := (mesh_max.y - mesh_min.y) if mesh_has else 0.0
	var mesh_hx := ((mesh_max.x - mesh_min.x) * 0.5) if mesh_has else 0.0
	var mesh_hz := ((mesh_max.z - mesh_min.z) * 0.5) if mesh_has else 0.0
	var total_h := maxf(col_h, mesh_h)

	# Trees have wide upper canopies: if collider is much narrower than mesh, hug the trunk collider!
	if col_has and (not mesh_has or (mesh_hx > col_hx * 1.65 and total_h > 3.0)):
		return {
			"height": total_h,
			"hx": maxf(col_hx, 0.30),
			"hz": maxf(col_hz, 0.30),
			"is_box": col_is_box,
			"offset_x": col_off_x,
			"offset_z": col_off_z,
		}
	if mesh_has:
		# For organic boulders/rocks, ground contact footprint is slightly inset from widest belly
		var shrink := 1.0 if (mesh_is_box or col_is_box) else 0.84
		return {
			"height": total_h,
			"hx": maxf(mesh_hx * shrink, col_hx * 0.9),
			"hz": maxf(mesh_hz * shrink, col_hz * 0.9),
			"is_box": mesh_is_box or col_is_box,
			"offset_x": (mesh_min.x + mesh_max.x) * 0.5,
			"offset_z": (mesh_min.z + mesh_max.z) * 0.5,
		}
	return {"height": 0.0, "hx": 0.0, "hz": 0.0, "is_box": false, "offset_x": 0.0, "offset_z": 0.0}

func _build_resource_collar(
		rn: ResourceNode,
		turf_map: TurfMap,
		height_fn: Callable,
		seed_val: float) -> MeshInstance3D:
	var radius := _get_resource_radius(rn.item_id)
	var blade_h := 0.14 if rn.item_id == "mat_moss" else 0.16
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	var indices := PackedInt32Array()

	if not _append_circle_ring(
			verts, norms, uvs, cols, indices,
			rn.position.x, rn.position.z, radius, 10, blade_h, seed_val, turf_map, height_fn):
		return null

	var mi := MeshInstance3D.new()
	mi.name = "Fringe_" + rn.name
	mi.mesh = _commit_mesh(verts, norms, uvs, cols, indices)
	mi.material_override = fringe_material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi

static func _get_resource_radius(item_id: String) -> float:
	match item_id:
		"mat_crystal":
			return 0.48
		"mat_resin":
			return 0.38
		"mat_gel":
			return 0.47
		"mat_wood":
			return 0.56
		"mat_moss":
			return 0.46
		_:
			return 0.48

func _append_circle_ring(
		verts: PackedVector3Array,
		norms: PackedVector3Array,
		uvs: PackedVector2Array,
		cols: PackedColorArray,
		indices: PackedInt32Array,
		cx: float,
		cz: float,
		radius: float,
		segments: int,
		blade_h: float,
		seed_val: float,
		turf_map: TurfMap,
		height_fn: Callable) -> bool:
	var emitted := 0
	var u_cursor := 0.0
	for i in range(segments):
		var a0 := (float(i) / float(segments)) * TAU
		var a1 := (float(i + 1) / float(segments)) * TAU
		var p0 := Vector2(cx + cos(a0) * radius, cz + sin(a0) * radius)
		var p1 := Vector2(cx + cos(a1) * radius, cz + sin(a1) * radius)
		var am := (a0 + a1) * 0.5
		var out_dir := Vector2(cos(am), sin(am))
		var seg_d := p0.distance_to(p1)
		var mid := (p0 + p1) * 0.5
		if _is_grass_at(turf_map, mid.x, mid.y):
			_emit_fringe_quad(
				verts, norms, uvs, cols, indices,
				p0, p1, out_dir, u_cursor, u_cursor + seg_d,
				blade_h, seed_val, height_fn)
			emitted += 1
		u_cursor += seg_d
	return emitted > 0

func _append_box_ring(
		verts: PackedVector3Array,
		norms: PackedVector3Array,
		uvs: PackedVector2Array,
		cols: PackedColorArray,
		indices: PackedInt32Array,
		cx: float,
		cz: float,
		hx: float,
		hz: float,
		rot_y: float,
		blade_h: float,
		seed_val: float,
		turf_map: TurfMap,
		height_fn: Callable) -> bool:
	var cs := cos(rot_y)
	var sn := sin(rot_y)
	var corners := [
		Vector2(-hx, -hz),
		Vector2(hx, -hz),
		Vector2(hx, hz),
		Vector2(-hx, hz),
	]
	var world_corners: Array[Vector2] = []
	for c in corners:
		world_corners.append(Vector2(cx + c.x * cs - c.y * sn, cz + c.x * sn + c.y * cs))
	var out_dirs := [
		Vector2(0.0, -1.0),
		Vector2(1.0, 0.0),
		Vector2(0.0, 1.0),
		Vector2(-1.0, 0.0),
	]
	var emitted := 0
	for side in range(4):
		var a := world_corners[side]
		var b := world_corners[(side + 1) % 4]
		var od_l: Vector2 = out_dirs[side]
		var od := Vector2(od_l.x * cs - od_l.y * sn, od_l.x * sn + od_l.y * cs).normalized()
		emitted += _append_wall_run(
			verts, norms, uvs, cols, indices,
			a, b, od, 0.55, blade_h, fmod(seed_val + float(side) * 0.19, 1.0),
			turf_map, height_fn)
	return emitted > 0

func _emit_fringe_quad(
		verts: PackedVector3Array,
		norms: PackedVector3Array,
		uvs: PackedVector2Array,
		cols: PackedColorArray,
		indices: PackedInt32Array,
		p0: Vector2,
		p1: Vector2,
		out_dir: Vector2,
		u0: float,
		u1: float,
		blade_h: float,
		seed_val: float,
		height_fn: Callable) -> void:
	var y0 := _sample_h(height_fn, p0.x, p0.y)
	var y1 := _sample_h(height_fn, p1.x, p1.y)

	var v0 := Vector3(p0.x, y0 + BASE_SINK_Y, p0.y)
	var v1 := Vector3(p1.x, y1 + BASE_SINK_Y, p1.y)
	var v2 := Vector3(p1.x + out_dir.x * TOP_FLARE_OUT, y1 + blade_h, p1.y + out_dir.y * TOP_FLARE_OUT)
	var v3 := Vector3(p0.x + out_dir.x * TOP_FLARE_OUT, y0 + blade_h, p0.y + out_dir.y * TOP_FLARE_OUT)

	# Point normals mostly upward so fringe blades receive identical sun/shadow lighting
	# to the flat grass ground right beneath them (zero lighting seam!).
	var n := Vector3(out_dir.x * 0.14, 0.99, out_dir.y * 0.14).normalized()
	var vc := Color(seed_val, blade_h, 0.0, 1.0)

	var base_idx := verts.size()
	verts.append(v0); verts.append(v1); verts.append(v2); verts.append(v3)
	norms.append(n); norms.append(n); norms.append(n); norms.append(n)
	uvs.append(Vector2(u0, 0.0))
	uvs.append(Vector2(u1, 0.0))
	uvs.append(Vector2(u1, 1.0))
	uvs.append(Vector2(u0, 1.0))
	cols.append(vc); cols.append(vc); cols.append(vc); cols.append(vc)

	indices.append(base_idx); indices.append(base_idx + 1); indices.append(base_idx + 2)
	indices.append(base_idx); indices.append(base_idx + 2); indices.append(base_idx + 3)

static func _commit_mesh(
		verts: PackedVector3Array,
		norms: PackedVector3Array,
		uvs: PackedVector2Array,
		cols: PackedColorArray,
		indices: PackedInt32Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

static func _is_grass_at(turf_map: TurfMap, wx: float, wz: float) -> bool:
	return turf_map.get_turf_at(wx, wz) == TurfMap.TurfType.GRASS

static func _sample_h(height_fn: Callable, wx: float, wz: float) -> float:
	if height_fn.is_valid():
		return float(height_fn.call(wx, wz))
	return 0.0
