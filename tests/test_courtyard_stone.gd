extends SceneTree

const Court = preload("res://scripts/world/ancient_courtyard.gd")
const Ponds = preload("res://scripts/world/pond_field.gd")
const Relief = preload("res://scripts/world/ruin_relief.gd")
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
	print("[PASS] " if condition else "[FAIL] ", label)

func _run() -> void:
	var turf := TurfMap.new()
	var court := Court.new()
	var seeds := [1621, 779340, 9482]
	var checksums := PackedInt64Array()
	for world_seed: int in seeds:
		turf.generate(world_seed)
		var ponds := Ponds.new()
		ponds.generate(world_seed, TurfMap.HALF_WORLD)
		court.plan(world_seed, ponds, TurfMap.HALF_WORLD)
		var start := Time.get_ticks_msec()
		turf.set_stone_floor(court)
		print("Stone bake ", world_seed, " · ", Time.get_ticks_msec() - start, " ms")
		var flats := {}
		var correct := true
		var missing_inside := 0
		var outside := 0
		var varied_edges := 0
		var count := 0
		var moss := 0
		var grassy := 0
		var bytes := turf._stone_atlas.get_data()
		var size := turf._stone_atlas.get_size()
		var occupied := BitMap.new()
		occupied.create(Vector2i((Vector2(size) / 3.0).ceil()))
		for y in range(0, size.y - 1, 3):
			for x in range(0, size.x - 1, 3):
				var at := 3 * (y * size.x + x)
				var id := bytes[at + 1]
				var p := turf._stone_origin + (Vector2(x, y) + Vector2(0.5, 0.5)) / turf.STONE_PIXELS_PER_METRE
				var d := court.precinct_distance(court.inverse * p)
				var grid_cell := Vector2i(((p + Vector2.ONE * turf.HALF_WORLD) * (turf.grid_res / turf.WORLD_SIZE)).floor())
				if turf._stone_interior.has(grid_cell.y * turf.grid_res + grid_cell.x) and id == 0:
					missing_inside += 1
				if d > 2.6 and id != 0:
					outside += 1
				correct = correct and (id != 0) == (turf.get_turf_at(p.x, p.y) == TurfMap.TurfType.STONE)
				if id != 0:
					count += 1
					if bytes[at + 2] > 160:
						grassy += 1
					elif bytes[at + 2] > 0:
						moss += 1
					occupied.set_bitv(Vector2i(Vector2(x, y) / 3.0), true)
					flats[bytes[at]] = true
					var right := at + 3
					if id == bytes[right + 1]:
						correct = correct and bytes[at] == bytes[right]
					elif bytes[right + 1] != 0 and bytes[at + 3 * size.x + 1] == bytes[right + 1]:
						varied_edges += 1
		_check(correct and flats.size() > 55, "Tile interiors use a single geological sample and the material query matches every tested texel")
		_check(count > 9500 and missing_inside == 0 and outside == 0, "Interior has no raster cracks and detached stones respect the seeded precinct (%d/%d)" % [missing_inside, outside])
		_check(varied_edges > 95, "Hundreds of shared joints bend across both grid axes")
		var separate := 0
		for contour in occupied.opaque_to_polygons(Rect2i(Vector2i.ZERO, occupied.get_size()), 0.5):
			if contour.size() >= 5:
				separate += 1
		_check(moss > count * 0.012 and grassy > count * 0.008 and moss + grassy < count * 0.25,
				"Moss cushions and grass joints grow in limited patches (%d moss, %d grass of %d)" % [moss, grassy, count])
		_check(separate >= 5, "Actual floor mask preserves detached groups of paving (%d components)" % separate)
		_check_moss_forms(bytes, size)
		checksums.append(hash(bytes))
		turf.set_stone_floor(court)
		_check(checksums[-1] == hash(turf._stone_atlas.get_data()), "Rebuilding the same floor gives identical stone pixels")
	_check(checksums.count(checksums[0]) == 1 and checksums.count(checksums[1]) == 1, "Different seeds change the material map")
	_check_edge_heights(turf, court)
	_check_wall_coatings(court)
	# The replacement tier builder owns every triangle of an excluded patch.
	var grid := roundi(turf.grid_res * 0.5)
	var world_min := -turf.HALF_WORLD + grid * turf.WORLD_SIZE / turf.grid_res
	var step := turf.WORLD_SIZE / turf.grid_res
	var skipped := turf.build_stepped_terrain_mesh(world_min, world_min, step * 1.01, step * 1.01, 0.06, Callable(), {Vector2i(grid, grid): true})
	_check(skipped.get_surface_count() == 0, "Excluded tier cells leave no duplicate turf face")
	var relief := _check_ledge_geometry(turf, court)
	if DisplayServer.get_name() != "headless":
		await _render(turf, court, relief)
	quit(1 if failures else 0)

# Check the growth itself at atlas resolution. Adjacent painted texels with
# distinct owners identify a runner that actually extends across a slab joint.
func _check_moss_forms(bytes: PackedByteArray, size: Vector2i) -> void:
	var mask := BitMap.new()
	mask.create(size)
	var crossings := 0
	for y in range(1, size.y):
		for x in range(1, size.x):
			var i := 3 * (y * size.x + x)
			if bytes[i + 2] == 0:
				continue
			mask.set_bit(x, y, true)
			for delta: int in [3, 3 * size.x]:
				if bytes[i - delta + 2] > 0 and bytes[i + 1] != bytes[i - delta + 1]:
					crossings += 1
	var fringes := 0
	var mats := 0
	var runners := 0
	var notched := 0
	for poly in mask.opaque_to_polygons(Rect2i(Vector2i.ZERO, size), 0.45):
		var area := _polygon_area(poly)
		if area < 4.0:
			continue
		var mean := Vector2.ZERO
		for p in poly:
			mean += p
		mean /= poly.size()
		var inertia := Vector2.ZERO
		for p in poly:
			var rel := p - mean
			inertia += Vector2(rel.x * rel.x - rel.y * rel.y, 2.0 * rel.x * rel.y)
		var axis := Vector2.from_angle(0.5 * inertia.angle())
		var bounds := Rect2(Vector2(poly[0].dot(axis), poly[0].dot(axis.orthogonal())), Vector2.ZERO)
		for p in poly:
			bounds = bounds.expand(Vector2(p.dot(axis), p.dot(axis.orthogonal())))
		var extent := bounds.size
		if area <= 22.0:
			fringes += 1
		if area > 135.0:
			mats += 1
		if maxf(extent.x, extent.y) > 2.35 * minf(extent.x, extent.y) and area > 25.0:
			runners += 1
		if area > 52.0 and area < 0.66 * _polygon_area(Geometry2D.convex_hull(poly)):
			notched += 1
	_check(fringes > 15 and mats > 12 and runners > 9 and notched > 15 and crossings > 150,
			"Growth silhouette: %d fragments, %d broad mats, %d long runners, %d deeply indented, %d shared-edge pixels" % [fringes, mats, runners, notched, crossings])

func _polygon_area(points: PackedVector2Array) -> float:
	var last := points[-1]
	var twice_area := 0.0
	for p in points:
		twice_area += last.cross(p)
		last = p
	return absf(twice_area) * 0.5

# A partly paved dirt cell shares the actual deck height with adjacent stone.
# Uncovered earth still keeps its original recessed top and grass lip.
func _check_edge_heights(turf: TurfMap, court: Court) -> void:
	var corner := (court.frame * Vector2(16, 4)).floor() - Vector2(18, 18)
	var mesh := turf.build_stepped_terrain_mesh(corner.x, corner.y, 36.0, 36.0, 0.06,
			func(_x: float, _z: float) -> float: return 2.0)
	var positions: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var covered := 0
	var sunken_stone := 0
	var recessed_earth := 0
	for v in positions:
		var at := Vector2(v.x, v.z) + corner
		var pixel := (at - turf._stone_origin) * turf.STONE_PIXELS_PER_METRE
		# Ignore samples exactly on a texel boundary after float mesh storage.
		if turf.stone_sample(at).g > 0.0 and minf(absf(pixel.x - roundf(pixel.x)), absf(pixel.y - roundf(pixel.y))) < 0.0005:
			continue
		if turf.stone_sample(at).g > 0.0:
			covered += 1
			if absf(v.y - 2.0) > 0.0001:
				sunken_stone += 1
		elif v.y < 1.99:
			recessed_earth += 1
	_check(covered > 100 and sunken_stone == 0 and recessed_earth > 0,
			"Both sides of paved ground edges meet while ordinary dirt keeps its step (%d covered, %d recessed earth, %d gaps)" % [covered, recessed_earth, sunken_stone])

func _check_wall_coatings(court: Court) -> void:
	var world := Node3D.new()
	root.add_child(world)
	court.build(world, func(_x: float, _z: float) -> float: return 0.18)
	var decorated := 0
	var checked_walls := 0
	var area := 0.0
	var flat := true
	var collision_matches := true
	for body in court.root.get_children():
		if not body is StaticBody3D:
			continue
		var model := body.get_node("OccluderMesh") as MeshInstance3D
		if model.mesh.get_surface_count() != 2:
			continue
		decorated += 1
		var paint := model.mesh.surface_get_arrays(1)
		var vertices: PackedVector3Array = paint[Mesh.ARRAY_VERTEX]
		var ids: PackedInt32Array = paint[Mesh.ARRAY_INDEX]
		for i in range(0, ids.size(), 3):
			var a := vertices[ids[i]]
			var b := vertices[ids[i+1]]
			var c := vertices[ids[i+2]]
			flat = flat and a.y == b.y and b.y == c.y
			area += 0.5 * (b-a).cross(c-a).length()
		if str(body.name).begins_with("GatePier") or str(body.name) == "OuterWall":
			var collider := body.get_child(0) as CollisionShape3D
			var shell := collider.shape as ConcavePolygonShape3D
			var structural: PackedInt32Array = model.mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX]
			collision_matches = collision_matches and shell.get_faces().size() == structural.size()
			checked_walls += 1
	_check(decorated > 1 and checked_walls > 0 and flat and collision_matches and area > 0.12,
			"Thin broken moss on %d masonry modules; wall collisions contain only structural faces" % decorated)
	world.free()

func _check_ledge_geometry(turf: TurfMap, court: Court) -> Relief:
	var relief := Relief.new()
	relief.generate_for(court, turf.world_seed, turf.HALF_WORLD, turf.grid_res,
			func(_x: float, _z: float) -> float: return 0.18)
	var arrays := relief.mesh.surface_get_arrays(0)
	var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var marks: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var correct := true
	var steps := 0
	var unmarked := 0
	for i in range(0, indices.size(), 3):
		if normals[indices[i]].y < 0.9:
			continue
		var mid := (positions[indices[i]] + positions[indices[i+1]] + positions[indices[i+2]]) / 3.0
		var piece := Vector2i((relief.logical_at(Vector2(mid.x, mid.z)) * 2.0).floor())
		var level := roundi(mid.y - 0.18)
		var drop := 0
		var foot := 0
		for side in 4:
			var neighbor := Vector2i((Vector2(piece + relief.NEIGHBORS[side]) * 0.5).floor())
			var adjacent := int(relief.levels.get(neighbor, 0))
			if adjacent < level:
				drop |= 1 << side
			elif adjacent > level:
				foot |= 1 << side
		correct = correct and marks[indices[i]].round() == Vector2(drop, foot)
		if drop or foot:
			steps += 1
		else:
			unmarked += 1
	_check(correct and steps > 30 and unmarked > 50, "Chipped rims and foot shadows follow actual step boundaries")
	return relief

func _render(turf: TurfMap, court: Court, relief: Relief) -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(320, 320)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	root.add_child(viewport)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE * 24.0
	ground.mesh = plane
	var material := TurfMap.build_terrain_material(turf)
	material.set_shader_parameter("courtyard_origin", court.origin)
	material.set_shader_parameter("courtyard_axis_x", court.frame.x.normalized())
	ground.material_override = material
	viewport.add_child(ground)
	var center := court.frame * Vector2(9.0, -4.0)
	ground.position = Vector3(center.x, 0, center.y)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-90, 0, 0)
	viewport.add_child(sun)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 8.0
	viewport.add_child(camera)
	camera.look_at_from_position(ground.position + Vector3.UP * 15, ground.position, Vector3.FORWARD)
	for frame in 5:
		await RenderingServer.frame_post_draw
	var capture := viewport.get_texture().get_image()
	var rendered := {}
	var flat_matches := 0
	var interiors := 0
	for y in range(3, capture.get_height() - 3, 2):
		for x in range(3, capture.get_width() - 3, 2):
			var color := capture.get_pixel(x, y)
			rendered[color.to_rgba32()] = true
			var p := center + ((Vector2(x, y) + Vector2(0.5, 0.5)) / 320.0 - Vector2(0.5,0.5)) * 8.0
			var stone := turf.stone_sample(p)
			if stone.g == 0 or stone.b > 0.0 or minf(color.r, color.g) < 0.20:
				continue
			var away_from_seam := true
			for dx in [-0.16, 0.16]:
				for dy in [-0.16, 0.16]:
					var adjacent := turf.stone_sample(p + Vector2(dx, dy))
					away_from_seam = away_from_seam and adjacent.g == stone.g and adjacent.b == 0.0
			if away_from_seam:
				interiors += 1
				if color == capture.get_pixel(x + 2, y) and color == capture.get_pixel(x, y + 2):
					flat_matches += 1
	_check(rendered.size() >= 12 and interiors > 4000 and flat_matches >= interiors * 0.96,
			"GPU stone faces are flat-coloured at the CPU positions (%d colours, %d/%d flat samples)" % [rendered.size(), flat_matches, interiors])
	ground.position = Vector3.ZERO
	ground.mesh = relief.mesh
	var pit := court.frame * Vector2(-6.6, -2.5)
	camera.size = 16.0
	camera.look_at_from_position(Vector3(pit.x, 15.0, pit.y), Vector3(pit.x, 0.0, pit.y), Vector3.FORWARD)
	for j in 4:
		await RenderingServer.frame_post_draw
	capture = viewport.get_texture().get_image()
	var totals := PackedFloat32Array([0, 0, 0])
	var samples := PackedInt32Array([0, 0, 0])
	for y in range(0, 320, 2):
		for x in range(0, 320, 2):
			var p := pit + ((Vector2(x, y) + Vector2(0.5, 0.5)) / 320.0 - Vector2(0.5, 0.5)) * camera.size
			var level := relief.surface_level(p)
			if level < 0:
				totals[-level - 1] += capture.get_pixel(x, y).get_luminance()
				samples[-level - 1] += 1
	for tier in 3:
		totals[tier] /= maxf(1.0, samples[tier])
	_check(samples[2] > 30 and totals[0] - totals[1] > 0.045 and totals[1] - totals[2] > 0.045,
			"All three excavated levels have visibly distinct rendered luminance %s" % [totals])
	viewport.queue_free()
