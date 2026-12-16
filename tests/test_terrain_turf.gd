extends SceneTree

var passed: int = 0
var failed: int = 0
var _ran: bool = false

func _assert(cond: bool, msg: String) -> void:
	if cond:
		passed += 1
		print("[PASS] ", msg)
	else:
		failed += 1
		printerr("[FAIL] ", msg)

# Walk the logical dirt component out from the doorstep. A short scuff can
# stay isolated, while another seed connects the same exit to natural soil.
func _door_wear_extent(turf: TurfMap) -> float:
	var step := TurfMap.WORLD_SIZE / turf.grid_res
	var start := Vector2i(((Vector2(0, 4) + Vector2.ONE * TurfMap.HALF_WORLD) / step).floor())
	var frontier: Array[Vector2i] = [start]
	var seen := {start: true}
	var extent := 0.0
	while not frontier.is_empty():
		var cell := frontier.pop_back() as Vector2i
		extent = maxf(extent, Vector2(cell - start).length() * step)
		for direction: Vector2i in [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]:
			var next := cell + direction
			if seen.has(next) or Vector2(next - start).length() * step > 12.0:
				continue
			var pos := (Vector2(next) + Vector2(0.5, 0.5)) * step - Vector2.ONE * TurfMap.HALF_WORLD
			if turf.get_turf_at(pos.x, pos.y) == TurfMap.TurfType.DIRT:
				seen[next] = true
				frontier.append(next)
	return extent

func _process(_delta: float) -> bool:
	if _ran:
		return true
	_ran = true

	# 1. Shader loads
	var sh := load("res://shaders/terrain_turf.gdshader") as Shader
	_assert(sh != null and not sh.code.is_empty(), "terrain_turf.gdshader loaded")

	# 2. Tilemap-discretized TurfMap + real 3D stepped mesh with vertical side walls
	var tm1 := TurfMap.new()
	tm1.generate(779340, true, 1.25, 0.055, 0.28)
	var tm2 := TurfMap.new()
	tm2.generate(779340, true, 1.25, 0.055, 0.28)
	_assert(tm1.get_turf_texture() != null and tm1.get_turf_texture().get_width() == tm1.grid_res, "TurfMap generates tile-grid texture (%dx%d)" % [tm1.grid_res, tm1.grid_res])
	var ratio := tm1.get_dirt_ratio()
	_assert(ratio > 0.05 and ratio < 0.50, "TurfMap has balanced grass/dirt ratio (dirt=%.1f%%)" % (ratio * 100.0))
	_assert(tm1.get_turf_at(0.0, 4.0) == TurfMap.TurfType.DIRT and tm1.get_tile_value_at(0.0, 4.0) < tm1.dirt_threshold, "Doorway apron tile has value < dirt_threshold -> DIRT")
	_assert(tm1.get_turf_at(0.0, 0.0) == TurfMap.TurfType.GRASS and tm1.get_tile_value_at(0.0, 0.0) >= tm1.dirt_threshold, "Base interior tile has value >= dirt_threshold -> GRASS")

	var doorstep_tones := {}
	var min_extent := INF
	var max_extent := 0.0
	for test_seed in [315817, 482656, 345322]:
		var turf := TurfMap.new()
		turf.generate(test_seed)
		var extent := _door_wear_extent(turf)
		min_extent = minf(min_extent, extent)
		max_extent = maxf(max_extent, extent)
		var step := TurfMap.WORLD_SIZE / turf.grid_res
		var key := Vector2i(((Vector2(0, 4) + Vector2.ONE * TurfMap.HALF_WORLD) / step).floor())
		var idx := key.y * turf.grid_res + key.x
		if turf._tile_values[idx] < turf.dirt_threshold and turf._grass_values[idx] > turf.dirt_threshold:
			doorstep_tones[roundi(turf._grass_values[idx] * 255.0)] = true
	_assert(min_extent < 2.5 and max_extent > 6.0, "Doorstep wear can stay local or connect to a seeded dirt patch")
	_assert(doorstep_tones.size() == 3, "Exposed doorstep cells retain distinct local meadow colours for surviving grass")

	var step_h := 0.06
	var step_mesh := tm1.build_stepped_terrain_mesh(-16.0, -16.0, 32.0, 32.0, step_h)
	var arrays := step_mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var has_grass_top := false
	var has_dirt_recess := false
	var vertical_wall_verts := 0
	for i in range(verts.size()):
		if absf(norms[i].y) < 0.1:
			vertical_wall_verts += 1
		elif is_equal_approx(verts[i].y, 0.0):
			has_grass_top = true
		elif is_equal_approx(verts[i].y, -step_h):
			has_dirt_recess = true
	_assert(has_grass_top and has_dirt_recess and vertical_wall_verts > 0, "3D stepped mesh has raised grass top (0.0), recessed dirt (-%.2f), and %d vertical wall verts" % [step_h, vertical_wall_verts])
	# Verify grass-edge overhanging fringe peninsula quads (flush with grass height, ground-parallel normal)
	tm1.grass_edge_fringe = 0.0
	var no_fringe_verts := (tm1.build_stepped_terrain_mesh(-16.0, -16.0, 32.0, 32.0, step_h).surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	tm1.grass_edge_fringe = 0.90
	var fringe_added := verts.size() - no_fringe_verts
	_assert(fringe_added > 100 and (fringe_added % 4) == 0, "Grass-edge overhanging fringe peninsulas emit %d flush grass-normal verts (%d tufts)" % [fringe_added, fringe_added / 4])

	var same := true
	for pt in [Vector2(5, 5), Vector2(-12, 18), Vector2(24, -15), Vector2(-33, -21)]:
		if not is_equal_approx(tm1.get_tile_value_at(pt.x, pt.y), tm2.get_tile_value_at(pt.x, pt.y)):
			same = false
	_assert(same, "Tilemap discretization is 100% deterministic for same seed")

	# 3. Saved Inspector material presets (vertical side-wall shading, no fake 2D lip ring)
	for path in [
		"res://assets/materials/terrain_turf_world_a.tres",
		"res://assets/materials/terrain_turf_world_b.tres",
	]:
		var mat := load(path) as ShaderMaterial
		_assert(mat != null and mat.shader.resource_path.ends_with("terrain_turf.gdshader"), "Preset loaded: " + path)
		if mat != null:
			var g_ramp = mat.get_shader_parameter("grass_color_ramp")
			var d_ramp = mat.get_shader_parameter("dirt_color_ramp")
			var wall_shade := float(mat.get_shader_parameter("side_wall_shade"))
			_assert(g_ramp is GradientTexture1D and d_ramp is GradientTexture1D, "Independent grass & dirt Color Ramps exposed in " + path.get_file())
			_assert(wall_shade > 0.2 and wall_shade < 0.95, "Vertical side-wall shadow configured (%.2f) in %s" % [wall_shade, path.get_file()])

	# 4. Main scene has ArtStyleController (@tool) with Grass Elevation Step exports
	var main_ps := load("res://scenes/main.tscn") as PackedScene
	var main_inst := main_ps.instantiate()
	var art_ctrl := main_inst.get_node_or_null("ArtStyleController") as ArtStyleController
	var sun := main_inst.get_node_or_null("SunLight") as DirectionalLight3D
	_assert(art_ctrl != null and art_ctrl.grass_color_ramp != null and art_ctrl.dirt_color_ramp != null, "Main scene contains @tool ArtStyleController with exported Color Ramps")
	_assert(art_ctrl != null and art_ctrl.grass_step_height > 0.02 and art_ctrl.side_wall_shade < 0.95, "ArtStyleController exposes real 3D grass_step_height (%.2fm) & side_wall_shade (%.2f)" % [art_ctrl.grass_step_height, art_ctrl.side_wall_shade])
	_assert(art_ctrl != null and art_ctrl.hf_island_strength > 0.1 and art_ctrl.hf_breakup_scale > 1.0, "ArtStyleController exposes high-frequency island breakup (scale=%.1f, str=%.2f)" % [art_ctrl.hf_breakup_scale, art_ctrl.hf_island_strength])
	var sc := main_inst.get_node_or_null("Player/VisualRoot/ShadowCaster") as MeshInstance3D
	_assert(sc != null and sc.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY, "Player has invisible ShadowCaster for crisp directional shadow")
	_assert(sun != null and sun.rotation_degrees.x > -42.0 and sun.shadow_enabled, "SunLight uses oblique angle (%.1f deg) with shadows enabled" % (sun.rotation_degrees.x if sun != null else 0.0))
	main_inst.free()

	# 5. BiomeWorldGenerator builds all chunks with stepped visuals + smooth physics collider
	var container := Node3D.new()
	root.add_child(container)
	var gen := BiomeWorldGenerator.new()
	gen.configure(WorldDefinition.create_world_a(779340), 779340)
	var world_node := gen.build_world_sync(container, null, false)
	var chunks := world_node.get_node("TerrainChunks").get_children()
	_assert(chunks.size() == BiomeWorldGenerator.CHUNK_GRID ** 2, "All terrain chunks built")
	var first_mat: Material = (chunks[0].get_node("MeshInstance3D") as MeshInstance3D).material_override
	var all_shared := first_mat is ShaderMaterial and (first_mat as ShaderMaterial).shader.resource_path.ends_with("terrain_turf.gdshader")
	for c in chunks:
		var mi := c.get_node("MeshInstance3D") as MeshInstance3D
		if mi.material_override != first_mat:
			all_shared = false
	_assert(all_shared, "All terrain chunks share one GPU terrain_turf ShaderMaterial")
	# The centre chunk begins at the origin; the landing clearing must stay flat.
	var middle := floori(BiomeWorldGenerator.CHUNK_GRID * 0.5)
	var center_chunk := world_node.get_node("TerrainChunks/TerrainChunk_%d_%d" % [middle, middle]) as StaticBody3D
	var col_shape := (center_chunk.get_node("CollisionShape3D") as CollisionShape3D).shape as ConcavePolygonShape3D
	var faces := col_shape.get_faces()
	var smooth_clearing := true
	for v in faces:
		if v.x < 5.0 and v.z < 5.0 and absf(v.y) > 0.001:
			smooth_clearing = false
	_assert(smooth_clearing, "Physics collider stays smooth/flat across grass-dirt steps so player glides effortlessly")

	var wall := world_node.get_node("CircularBoundary") as StaticBody3D
	_assert(gen.turf_map.rim.segments.size() >= 128 and wall.get_child(0).shape is ConcavePolygonShape3D and wall.collision_layer == (1 << 1), "Closed circular wall uses the solid-obstacle layer")
	var at_pond := Vector3(18, 0, 9)
	_assert(world_node.get_node("Ponds").get_child_count() == gen.ponds.basins.size(), "Each generated basin has a water surface")
	_assert(gen.get_turf_at(at_pond) == TurfMap.TurfType.WATER and gen.water_depth(18, 9) > 2.0, "Starter pond has water tiles and a submerged bed")
	_assert(is_equal_approx(gen.sample_height(18, 9) + gen.water_depth(18, 9), BiomeWorldGenerator.WATER_LEVEL), "Water level agrees with pond bed and depth sampling")
	_assert(is_zero_approx(gen.water_depth(0, 0)) and gen.sample_height(0, 0) == 0.0, "Landing site stays dry and level")
	# The meadow threshold should reach the water in some places and leave
	# genuinely wide sandy openings in others, without enforcing a fixed band.
	var variable_banks := 0
	for basin in gen.ponds.basins:
		if not basin.spring_effects.is_empty():
			continue
		# A pocket pond only a few tiles across can have a single-tile beach.
		var cove_width := minf(2.0, basin.axes.y * 0.4)
		var touches_water := false
		var wide_sand := false
		for ray in range(128):
			var angle := TAU * ray / 128.0
			var p := basin.point(angle, 1.0)
			var dir := (p - basin.center).normalized()
			touches_water = touches_water or gen.turf_map.get_tile_value_at(p.x, p.y) >= gen.turf_map.dirt_threshold
			var sand_width := 0.0
			while sand_width <= cove_width:
				var q := p + dir * sand_width
				if gen.turf_map.get_tile_value_at(q.x, q.y) >= gen.turf_map.dirt_threshold:
					break
				sand_width += 0.25
			wide_sand = wide_sand or sand_width > cove_width
			if touches_water and wide_sand:
				variable_banks += 1
				break
	_assert(variable_banks == gen.stats.ponds, "Every seeded pond has shore grass tongues and sandy coves proportional to its size")
	# Bed tops and complete vertical faces must be the same triangles as physics.
	var bed_ok := true
	var bed_shadow_ok := true
	var water_ok := true
	var levels_seen := {}
	var tops := 0
	var sides := 0
	for water: MeshInstance3D in world_node.get_node("Ponds").get_children():
		var is_spring := water.find_child("LiquidSpring_*", false, false) != null
		var stepped_bed := water.get_node("SteppedBed") as MeshInstance3D
		bed_shadow_ok = bed_shadow_ok and stepped_bed != null and stepped_bed.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mesh: Mesh = stepped_bed.mesh
		var col: ConcavePolygonShape3D = water.get_node("BedCollision/CollisionShape3D").shape
		var bed_faces := mesh.get_faces()
		var solid_faces := col.get_faces()
		bed_ok = bed_ok and bed_faces.size() == solid_faces.size()
		for i in range(0, bed_faces.size(), 3):
			var p := (bed_faces[i] + bed_faces[i + 1] + bed_faces[i + 2]) / 3.0
			if is_equal_approx(bed_faces[i].y, bed_faces[i + 1].y) and is_equal_approx(bed_faces[i].y, bed_faces[i + 2].y):
				var level := gen.water_depth(p.x, p.z)
				if is_spring:
					bed_ok = bed_ok and is_equal_approx(level, gen.ponds.blocks.SPRING_DEPTH)
				else:
					levels_seen[roundi(level)] = true
					bed_ok = bed_ok and level >= 1.0
				bed_ok = bed_ok and absf(gen.sample_height(p.x, p.z) - p.y) < 0.001
				tops += 1
			else:
				var face_normal := (bed_faces[i + 1] - bed_faces[i]).cross(bed_faces[i + 2] - bed_faces[i]).normalized()
				bed_ok = bed_ok and absf(face_normal.y) < 0.0001
				sides += 1
			for j in range(3):
				bed_ok = bed_ok and bed_faces[i + j].distance_to(solid_faces[i + j]) < 0.0002
		var water_faces := water.mesh.get_faces()
		for i in range(0, water_faces.size(), 3):
			var p := (water_faces[i] + water_faces[i + 1] + water_faces[i + 2]) / 3.0
			water_ok = water_ok and is_equal_approx(p.y, gen.WATER_LEVEL) and gen.water_depth(p.x, p.z) >= (gen.ponds.blocks.SPRING_DEPTH if is_spring else 1.0)
	var step_ok := true
	for cell: Vector2i in gen.ponds.blocks.levels:
		for dir: Vector2i in gen.ponds.blocks.NEIGHBORS:
			var other := int(gen.ponds.blocks.levels.get(cell + dir, 0))
			step_ok = step_ok and absi(int(gen.ponds.blocks.levels[cell]) - other) <= 1
	_assert(bed_ok and levels_seen.size() == 3 and tops > 1000 and sides > 100, "All pond decks are horizontal, walls vertical and collision matches (%d tops, %d wall faces)" % [tops, sides])
	_assert(bed_shadow_ok, "Pond SteppedBed disables shadow casting to prevent vertical sidewall shadow-acne moire")
	_assert(water_ok and step_ok, "Water covers wet blocks exactly and neighbours differ by at most one level")
	var all_inside := true
	for c in chunks:
		var shape := (c.get_node("CollisionShape3D") as CollisionShape3D).shape as ConcavePolygonShape3D
		for vertex in shape.get_faces():
			var ground_point: Vector3 = c.position + vertex
			if Vector2(ground_point.x, ground_point.z).length() > WorldDefinition.WORLD_RADIUS + 0.001:
				all_inside = false
				break
	_assert(all_inside, "All terrain collision triangles stay inside the circular boundary")

	# 6. Verify no lowpoly cylinder+frustum mushroom props remain, trees are scaled up, and camera fade keeps solid shadows
	var props_node := world_node.get_node_or_null("Props")
	var has_lowpoly_mushroom := false
	var tree_count := 0
	var sample_tree_mi: MeshInstance3D = null
	if props_node != null:
		for p in props_node.get_children():
			if p.name.begins_with("GiantMushroom") or p.name.begins_with("RelicFungus"):
				has_lowpoly_mushroom = true
			if p.name.contains("Tree_"):
				tree_count += 1
				if sample_tree_mi == null:
					sample_tree_mi = p.get_node_or_null("OccluderMesh") as MeshInstance3D
	_assert(not has_lowpoly_mushroom and tree_count > 0, "No lowpoly cylinder+frustum trees remain; %d stylized asset trees spawned" % tree_count)
	if sample_tree_mi != null:
		CameraRig.set_mesh_camera_fade(sample_tree_mi, true, 0.28)
		var proxy := sample_tree_mi.get_meta("_shadow_proxy", null) as MeshInstance3D
		var proxy_bark := proxy.get_surface_override_material(0) as ShaderMaterial if proxy != null else null
		var fade_ok := sample_tree_mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF \
			and proxy != null and proxy.visible \
			and proxy.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY \
			and proxy_bark != null and is_equal_approx(float(proxy_bark.get_shader_parameter("alpha_override")), 1.0)
		_assert(fade_ok, "Camera fade hides visible mesh from shadow map while SHADOWS_ONLY proxy keeps full solid shadow")
		CameraRig.set_mesh_camera_fade(sample_tree_mi, false, 1.0)
		_assert(sample_tree_mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON and not proxy.visible, "Restoring camera fade re-enables direct shadow casting and hides proxy")
	container.queue_free()

	print("=== Terrain 3D Step & Color Fidelity Verification: %d passed, %d failed ===" % [passed, failed])
	quit(0 if failed == 0 else 1)
	return true
