extends RefCounted

# The same contour carves tile heights, locates the water surface, and marks the
# sandy apron. Each pond occupies a small bounding box in the world tile grid.
const LEVEL := -0.10
const PondBlocks = preload("res://scripts/world/pond_blocks.gd")
const FishSchoolFieldScript = preload("res://scripts/world/fish_school_field.gd")
const Spring = preload("res://scripts/world/liquid_spring.gd")
var springs := {}
var blocks := PondBlocks.new()

class Basin:
	var center: Vector2
	var axes: Vector2
	var rotation: float
	var depth: float
	var phase: float
	var spring_effects := {}

	func contour(angle: float) -> float:
		return 1.0 + 0.092 * sin(3.0 * angle + phase) + 0.052 * cos(5.0 * angle - phase) + 0.024 * sin(7.0 * angle + phase * 2.0)

	func point(angle: float, fraction: float) -> Vector2:
		return center + (Vector2.from_angle(angle) * axes * contour(angle) * fraction).rotated(rotation)

	func fraction_at(p: Vector2) -> float:
		var local := (p - center).rotated(-rotation) / axes
		return local.length() / contour(local.angle())

var basins: Array[Basin] = []
var _cells := {}
const CELL := 12.0

const ISLAND_CELL := 32.0
const ARCHIPELAGO_BEACH_WIDTH := 7.5
const ARCHIPELAGO_SHELF_WIDTH := 13.0
const ARCHIPELAGO_SEA_CHUNKS := 8

var is_archipelago := false
var islands: Array[Island] = []
var _island_cells := {}
var _archipelago_radius := 352.0
var _archipelago_rim = null
var _archipelago_seed := 0

class Island:
	var center: Vector2
	var axes: Vector2
	var rotation: float
	var phase: float
	var amp3: float
	var amp5: float
	var amp7: float
	var kind: String
	var max_radius: float

	func contour(angle: float) -> float:
		return 1.0 + amp3 * sin(3.0 * angle + phase) + amp5 * cos(5.0 * angle - phase) + amp7 * sin(7.0 * angle + phase * 2.0)

	func point(angle: float, fraction: float) -> Vector2:
		return center + (Vector2.from_angle(angle) * axes * contour(angle) * fraction).rotated(rotation)

	func signed_distance(p: Vector2) -> float:
		var local := (p - center).rotated(-rotation)
		var scaled := Vector2(local.x / axes.x, local.y / axes.y)
		var r_norm := scaled.length()
		var c := contour(scaled.angle()) if r_norm > 0.0001 else contour(0.0)
		return (r_norm - c) * ((axes.x + axes.y) * 0.5)

class ArchipelagoSeaBasin extends Basin:
	var _field_ref: WeakRef

	func _init(field) -> void:
		_field_ref = weakref(field)

	func fraction_at(p: Vector2) -> float:
		var field = _field_ref.get_ref()
		if field == null:
			return 2.0
		return field.fraction_at(p.x, p.y)

class ArchipelagoBlocks extends PondBlocks:
	var _field_ref: WeakRef
	var _rim = null
	var _grid_count := 0
	var _depth_grid := PackedByteArray()

	func _init(field, rim = null) -> void:
		_field_ref = weakref(field)
		_rim = rim

	func generate(_basins: Array, p_radius: float, grid_count: int, seed_value: int) -> void:
		spacing = 2.0 * p_radius / grid_count
		half_size = p_radius
		_grid_count = grid_count
		levels.clear()
		by_pond.clear()
		_corners.clear()
		_quads.clear()
		_pieces.clear()
		_depth_grid.resize(grid_count * grid_count)
		_depth_grid.fill(0)

		var field = _field_ref.get_ref()
		if field == null:
			by_pond.append([])
			return

		var noise := FastNoiseLite.new()
		noise.seed = seed_value ^ 0x7EA5
		noise.frequency = 0.065
		var fallback_r := p_radius - 2.0 * spacing

		for z in range(grid_count):
			var cz := (float(z) + 0.5) * spacing - p_radius
			var row := z * grid_count
			for x in range(grid_count):
				var key := Vector2i(x, z)
				if _rim != null:
					if not _rim.has_cell(key):
						continue
				var cx := (float(x) + 0.5) * spacing - p_radius
				if _rim == null and cx * cx + cz * cz >= fallback_r * fallback_r:
					continue
				var r: float = field.fraction_at(cx, cz)
				if r >= 1.0:
					continue
				var shelf := r + noise.get_noise_2d(cx, cz) * 0.20
				var depth := 1 if shelf > 0.72 else (2 if shelf > 0.42 else 3)
				_depth_grid[row + x] = depth

		# Ensure adjacent depth tiers differ by at most 1 step.
		for _pass in range(2):
			for z in range(grid_count):
				var row := z * grid_count
				for x in range(grid_count):
					var d := _depth_grid[row + x]
					if d <= 1:
						continue
					var min_n := 3
					min_n = mini(min_n, _depth_grid[row - grid_count + x] if z > 0 else 0)
					min_n = mini(min_n, _depth_grid[row + grid_count + x] if z + 1 < grid_count else 0)
					min_n = mini(min_n, _depth_grid[row + x - 1] if x > 0 else 0)
					min_n = mini(min_n, _depth_grid[row + x + 1] if x + 1 < grid_count else 0)
					if d > min_n + 1:
						_depth_grid[row + x] = min_n + 1

		var cells: Array[Vector2i] = []
		for z in range(grid_count):
			var row := z * grid_count
			for x in range(grid_count):
				var d := _depth_grid[row + x]
				if d > 0:
					var key := Vector2i(x, z)
					levels[key] = d
					cells.append(key)
		by_pond.append(cells)

	func is_wet_corner(key: Vector2i) -> bool:
		if _grid_count <= 0:
			return false
		for dz in range(-1, 1):
			var cz := key.y + dz
			if cz < 0 or cz >= _grid_count:
				continue
			var row := cz * _grid_count
			for dx in range(-1, 1):
				var cx := key.x + dx
				if cx >= 0 and cx < _grid_count and _depth_grid[row + cx] > 0:
					return true
		return false

	func map_point(p: Vector2) -> Vector2:
		return p

	func logical_at(p: Vector2) -> Vector2:
		return (p + Vector2.ONE * half_size) / spacing

	func depth_at(p: Vector2) -> float:
		if _grid_count <= 0:
			return 0.0
		var gx := floori((p.x + half_size) / spacing)
		var gz := floori((p.y + half_size) / spacing)
		if gx < 0 or gz < 0 or gx >= _grid_count or gz >= _grid_count:
			return 0.0
		return STEP_HEIGHT * float(_depth_grid[gz * _grid_count + gx])

	func bank_distance(p: Vector2) -> float:
		if _grid_count <= 0:
			return 10.0
		var cell := Vector2i(((p + Vector2.ONE * half_size) / spacing).floor())
		var best := 100.0
		for dz in range(-2, 3):
			var cz := cell.y + dz
			if cz < 0 or cz >= _grid_count:
				continue
			var row := cz * _grid_count
			for dx in range(-2, 3):
				var cx := cell.x + dx
				if cx < 0 or cx >= _grid_count or _depth_grid[row + cx] == 0:
					continue
				var lo := Vector2(cx, cz) * spacing - Vector2.ONE * half_size
				var hi := lo + Vector2.ONE * spacing
				best = minf(best, p.distance_squared_to(p.clamp(lo, hi)))
		return sqrt(best)

	func grid_depth(x: int, z: int) -> int:
		if x < 0 or z < 0 or x >= _grid_count or z >= _grid_count:
			return 0
		return _depth_grid[z * _grid_count + x]

	func grid_count() -> int:
		return _grid_count

func generate(world_seed: int, radius: float) -> void:
	var target := PI * radius * radius * WorldDefinition.DEFAULT_POND_AREA_SHARE
	begin(world_seed, radius, target)
	fill_area(world_seed, radius, target, [])

func begin(world_seed: int, radius: float, target: float) -> void:
	is_archipelago = false
	islands.clear()
	_island_cells.clear()
	_archipelago_rim = null
	_archipelago_seed = 0
	if blocks is ArchipelagoBlocks:
		blocks = PondBlocks.new()
	basins.clear()
	springs.clear()
	_cells.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0xC0A57
	if radius >= 38.0 and target >= 90.0:
		_add(Vector2(18, 9), Vector2(8.8, 6.3), 2.2, rng)

func generate_archipelago(world_seed: int, radius: float, rim = null) -> void:
	is_archipelago = true
	_archipelago_radius = radius
	_archipelago_rim = rim
	_archipelago_seed = world_seed
	basins.clear()
	springs.clear()
	_cells.clear()
	islands.clear()
	_island_cells.clear()
	blocks = ArchipelagoBlocks.new(self, rim)

	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0xA2C419E0

	# 1. Safe starting island around (0, 0): radius ~34-40m, guaranteeing r <= 25m is dry.
	var start_major := minf(rng.randf_range(35.0, 40.5), maxf(28.0, radius * 0.38))
	var start_minor := minf(rng.randf_range(33.5, 38.5), start_major)
	_add_island(Vector2.ZERO, Vector2(start_major, start_minor), rng.randf_range(-PI, PI),
		rng.randf_range(0.0, TAU), 0.055, 0.032, 0.015, "start")

	var usable_r: float = float(rim.inner_radius) if rim != null else radius - 8.0
	var area_scale := clampf((radius * radius) / (WorldDefinition.WORLD_RADIUS * WorldDefinition.WORLD_RADIUS), 0.12, 1.0)
	var rot_offset := rng.randf_range(0.0, TAU)

	# 2. Mid-ring stratified islands (8 angular sectors) so every bearing has rich island land
	# in r = 20..180m for resource exploration and island hopping.
	var mid_outer := minf(165.0, usable_r - 24.0)
	if mid_outer > start_major + 22.0:
		for sector in range(8):
			var ang_lo := rot_offset + TAU * float(sector) / 8.0
			var ang_hi := rot_offset + TAU * float(sector + 1) / 8.0
			# One large island per mid-ring sector
			_try_place_island(rng, 29.0, 39.0, 0.74, 0.96, maxf(start_major + 34.0, 82.0), mid_outer,
				ang_lo, ang_hi, 11.0, usable_r, "large", 48)
			# One medium island per mid-ring sector for channel/shoal variety
			_try_place_island(rng, 17.5, 25.0, 0.72, 0.95, maxf(start_major + 18.0, 56.0), mid_outer + 6.0,
				ang_lo, ang_hi, 8.5, usable_r, "medium", 48)

	# 3. Outer-ring large islands (~28-45m)
	var outer_large := roundi(10.0 * area_scale)
	var outer_lo := minf(182.0, usable_r - 48.0)
	var outer_hi := usable_r - 42.0
	if outer_hi > outer_lo + 10.0:
		for i in range(outer_large):
			var ang_lo := rot_offset + TAU * float(i) / float(maxi(1, outer_large))
			var ang_hi := rot_offset + TAU * float(i + 1) / float(maxi(1, outer_large))
			_try_place_island(rng, 30.0, 45.0, 0.74, 0.96, outer_lo, outer_hi,
				ang_lo, ang_hi, 10.0, usable_r, "large", 56)

	# 4. Additional medium islands (~16-26m) scattered across outer and mid-outer waters
	var extra_medium := roundi(24.0 * area_scale)
	for _i in range(extra_medium):
		_try_place_island(rng, 16.5, 26.0, 0.72, 0.96, maxf(start_major + 22.0, 70.0), usable_r - 26.0,
			-PI, PI, 7.5, usable_r, "medium", 48)

	# 5. Small islands / islets (~8.5-15m) forming archipelagic stepping stones and shoals
	var small_count := roundi(52.0 * area_scale)
	for _i in range(small_count):
		_try_place_island(rng, 8.5, 15.0, 0.70, 0.98, maxf(start_major + 14.0, 50.0), usable_r - 15.0,
			-PI, PI, 5.0, usable_r, "small", 40)

	# Register a single sea basin covering the world so TurfMap & PondBlocks integrate seamlessly.
	var sea := ArchipelagoSeaBasin.new(self)
	sea.center = Vector2.ZERO
	sea.axes = Vector2(radius, radius)
	sea.rotation = 0.0
	sea.depth = 3.0
	sea.phase = 0.0
	basins.append(sea)

func _try_place_island(rng: RandomNumberGenerator, r_min: float, r_max: float, aspect_min: float, aspect_max: float,
		dist_min: float, dist_max: float, ang_lo: float, ang_hi: float, channel_gap: float,
		usable_r: float, kind: String, max_attempts: int) -> bool:
	if dist_max <= dist_min:
		return false
	for attempt in range(max_attempts):
		var major := rng.randf_range(r_min, r_max)
		var minor := major * rng.randf_range(aspect_min, aspect_max)
		var eff_max := minf(dist_max, usable_r - major * 1.18 - 4.0)
		if eff_max <= dist_min:
			continue
		var a_lo := ang_lo if attempt < int(max_attempts * 0.75) else -PI
		var a_hi := ang_hi if attempt < int(max_attempts * 0.75) else PI
		var angle := rng.randf_range(a_lo, a_hi)
		var dist := sqrt(rng.randf_range(dist_min * dist_min, eff_max * eff_max))
		var center := Vector2.from_angle(angle) * dist
		var candidate_r := major * 1.16
		var blocked := false
		for other in islands:
			var min_sep := candidate_r + other.max_radius + channel_gap
			if center.distance_squared_to(other.center) < min_sep * min_sep:
				blocked = true
				break
		if not blocked:
			_add_island(center, Vector2(major, minor), rng.randf_range(-PI, PI),
				rng.randf_range(0.0, TAU), rng.randf_range(0.06, 0.11),
				rng.randf_range(0.03, 0.065), rng.randf_range(0.015, 0.035), kind)
			return true
	return false

func _add_island(center: Vector2, axes: Vector2, rotation: float, phase: float,
		amp3: float, amp5: float, amp7: float, kind: String) -> void:
	var isl := Island.new()
	isl.center = center
	isl.axes = axes
	isl.rotation = rotation
	isl.phase = phase
	isl.amp3 = amp3
	isl.amp5 = amp5
	isl.amp7 = amp7
	isl.kind = kind
	isl.max_radius = maxf(axes.x, axes.y) * (1.0 + absf(amp3) + absf(amp5) + absf(amp7))
	islands.append(isl)
	_index_island(isl)

func _index_island(isl: Island) -> void:
	var margin := Vector2.ONE * (isl.max_radius + ARCHIPELAGO_SHELF_WIDTH + 4.0)
	var lo := Vector2i(((isl.center - margin) / ISLAND_CELL).floor())
	var hi := Vector2i(((isl.center + margin) / ISLAND_CELL).floor())
	for z in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			var key := Vector2i(x, z)
			if not _island_cells.has(key):
				_island_cells[key] = []
			_island_cells[key].append(isl)

func fill_area(world_seed: int, radius: float, target: float, courts: Array) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0x3BB71
	# Integrating 1/2 r² around the Fourier shoreline gives this area factor.
	const CONTOUR_AREA := PI * (1.0 + (0.092**2 + 0.052**2 + 0.024**2) * 0.5)
	var used := 0.0
	for basin in basins:
		used += basin.axes.x * basin.axes.y * CONTOUR_AREA
	var misses := 0
	for attempt in range(ceili(target / 100.0) * 80):
		misses += 1
		var roll := rng.randf()
		var major := rng.randf_range(3.4, 4.9)
		if roll >= 0.75:
			major = rng.randf_range(13.0, 17.0)
		elif roll >= 0.40:
			major = rng.randf_range(8.1, 9.6)
		var axes := Vector2(major, major * rng.randf_range(0.64, 0.80))
		var area := CONTOUR_AREA * axes.x * axes.y
		var remaining := target - used
		if remaining < 22.0:
			break
		if area > remaining:
			axes *= sqrt(remaining / area)
			area = remaining
		var shore := axes.x * 1.25 + 2.0
		var farthest := radius - shore - 6.0
		if farthest <= 0.0:
			break
		var p := Vector2.from_angle(rng.randf_range(-PI, PI)) * sqrt(rng.randf()) * farthest
		if p.length() < 13.0 + shore:
			continue
		var blocked := false
		for site in courts:
			var delta: Vector2 = (site.inverse * p).abs() - site.RESERVE_HALF
			if delta.max(Vector2.ZERO).length() < shore + 2.5:
				blocked = true
				break
		if blocked:
			continue
		for basin in basins:
			var separation := shore + basin.axes.x * 1.25 + 2.5
			if misses > 64:
				# In crowded gaps, use the bounding ellipse along the line of
				# centres; the harmonic shoreline extends by at most 16.8%.
				var axis := (p - basin.center).normalized().rotated(-basin.rotation)
				separation = 1.168 * (axes.x + (basin.axes * axis).length()) + 1.5
			if p.distance_squared_to(basin.center) < separation * separation:
				blocked = true
				break
		if not blocked:
			misses = 0
			_add(p, axes, rng.randf_range(1.5, 2.15), rng)
			used += area

func add_spring(center: Vector2, step: float, profile: Dictionary) -> void:
	var basin := Basin.new()
	basin.center = center
	# At the centre of a tile this contour covers exactly one grid sample.
	basin.axes = Vector2.ONE * step * 0.62
	basin.depth = PondBlocks.SPRING_DEPTH
	basin.spring_effects = profile
	basins.append(basin)
	_index_basin(basin)


func spring_at(point: Vector2) -> Spring:
	if springs.is_empty():
		return null
	var spring: Spring = springs.get(Vector2i(blocks.logical_at(point).floor()))
	return spring if is_instance_valid(spring) else null


func _add(center: Vector2, axes: Vector2, depth: float, rng: RandomNumberGenerator) -> void:
	var basin := Basin.new()
	basin.center = center
	basin.axes = axes
	basin.rotation = rng.randf_range(-0.65, 0.65)
	basin.phase = rng.randf_range(0.0, TAU)
	basin.depth = depth
	basins.append(basin)
	_index_basin(basin)

func _index_basin(basin: Basin) -> void:
	var margin := Vector2.ONE * basin.axes.x * 1.9
	var lo := Vector2i(((basin.center - margin) / CELL).floor())
	var hi := Vector2i(((basin.center + margin) / CELL).floor())
	for z in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			var key := Vector2i(x, z)
			if not _cells.has(key):
				_cells[key] = []
			_cells[key].append(basin)

# The continuous outline guides the meadow and sand distribution. Physical
# depths come exclusively from the indexed, deformed pond columns.
func navigation_drop(pos: Vector2) -> float:
	# Deep ponds use a broad proxy slope. On a one-cell pool that same drop
	# exceeds the walkable slope and erodes the entire basin from the mesh.
	if is_archipelago:
		return 2.6 * (1.0 - smoothstep(0.0, 1.15, _archipelago_fraction_at(pos)))
	var drop := 0.0
	var key := Vector2i((pos / CELL).floor())
	if _cells.has(key):
		for basin: Basin in _cells[key]:
			var depth := basin.depth if basin.depth < PondBlocks.STEP_HEIGHT else 2.6
			drop = maxf(drop, depth * (1.0 - smoothstep(0.0, 1.15, basin.fraction_at(pos))))
	return drop

func fraction_at(x: float, z: float) -> float:
	if is_archipelago:
		return _archipelago_fraction_at(Vector2(x, z))
	var pos := Vector2(x, z)
	var key := Vector2i((pos / CELL).floor())
	var nearest := 2.0
	if _cells.has(key):
		for basin: Basin in _cells[key]:
			nearest = minf(nearest, basin.fraction_at(pos))
	return nearest

func _archipelago_fraction_at(pos: Vector2) -> float:
	var key := Vector2i((pos / ISLAND_CELL).floor())
	if not _island_cells.has(key):
		return 0.0
	var min_sd := 1e9
	for isl: Island in _island_cells[key]:
		var sd := isl.signed_distance(pos)
		if sd < min_sd:
			min_sd = sd
	if min_sd <= 0.0:
		# Inside an island: 1.0 at shoreline rising smoothly to 2.0 inland.
		return 1.0 + clampf(-min_sd / ARCHIPELAGO_BEACH_WIDTH, 0.0, 1.0)
	# Offshore: 0.999 just off the beach falling to 0.0 in deep open sea.
	return clampf(1.0 - min_sd / ARCHIPELAGO_SHELF_WIDTH, 0.0, 0.999)

func sample(x: float, z: float) -> Vector2:
	var depth := blocks.depth_at(Vector2(x, z))
	return Vector2(fraction_at(x, z), LEVEL - depth if depth > 0.0 else 0.0)

func build(parent: Node3D, depth_at: Callable, terrain_mat: Material) -> void:
	var material := ShaderMaterial.new()
	material.shader = preload("res://shaders/pond_surface.gdshader")
	material.render_priority = 2
	if is_archipelago and blocks is ArchipelagoBlocks:
		material.set_shader_parameter("shoal", Color(0.16, 0.45, 0.58, 1.0))
		material.set_shader_parameter("pool", Color(0.045, 0.16, 0.33, 1.0))
		material.set_shader_parameter("glint", Color(0.64, 0.82, 0.90, 1.0))
		material.set_shader_parameter("caustic_color", Color(0.024, 0.085, 0.13, 1.0))
		material.set_shader_parameter("absorption", Vector3(1.65, 0.54, 0.36))
		_build_archipelago_sea(parent, material, terrain_mat)
		var fish_field := FishSchoolFieldScript.new()
		fish_field.name = "FishSchools"
		var fish_seed := _archipelago_seed
		if fish_seed == 0:
			for isl in islands:
				fish_seed = hash([fish_seed, roundi(isl.center.x * 10.0), roundi(isl.center.y * 10.0)])
		fish_field.setup(self, fish_seed)
		parent.add_child(fish_field)
	else:
		for i in range(basins.size()):
			var surface := SurfaceTool.new()
			var bed := SurfaceTool.new()
			surface.begin(Mesh.PRIMITIVE_TRIANGLES)
			bed.begin(Mesh.PRIMITIVE_TRIANGLES)
			var faces := PackedVector3Array()
			var lip := PackedVector3Array()
			blocks.build_pond(blocks.by_pond[i], surface, bed, faces, lip, LEVEL)
			var water := MeshInstance3D.new()
			water.name = "Pond%d" % (i + 1)
			water.mesh = surface.commit()
			water.material_override = material
			water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			parent.add_child(water)
			var solid := MeshInstance3D.new()
			solid.name = "SteppedBed"
			solid.mesh = bed.commit()
			solid.material_override = terrain_mat
			# Pond beds and vertical bank walls sit below ground level; surrounding
			# TerrainChunks already cast rim shadows into the basin, while casting
			# shadows from SteppedBed causes self-shadowing moire on vertical walls.
			solid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			water.add_child(solid)
			_add_solid(water, "BedCollision", 1, faces)
			if not lip.is_empty():
				_add_solid(water, "SubmergedBank", 1 << 6, lip)
			var basin := basins[i]
			if not basin.spring_effects.is_empty():
				var cell: Vector2i = blocks.by_pond[i][0]
				var spring := Spring.new()
				spring.name = "LiquidSpring_%d_%d" % [cell.x, cell.y]
				spring.position = Vector3(basin.center.x, 0, basin.center.y)
				spring.setup(basin.spring_effects, water, blocks, cell, LEVEL)
				springs[cell] = spring
				water.add_child(spring)
	var wake := preload("res://scripts/world/pond_wake.gd").new()
	wake.name = "Wake"
	wake.surface_level = LEVEL
	wake.depth_at = depth_at
	wake.material = material
	parent.add_child(wake, false, Node.INTERNAL_MODE_BACK)

func _build_archipelago_sea(parent: Node3D, water_mat: Material, terrain_mat: Material) -> void:
	var arch_blocks := blocks as ArchipelagoBlocks
	var grid_count := arch_blocks.grid_count()
	if grid_count <= 0:
		return
	var step := arch_blocks.spacing
	var half := arch_blocks.half_size
	var tint := Color(0.0, 0.0, 0.9, 1.0)
	var step_h := PondBlocks.STEP_HEIGHT
	var dirs: Array[Vector2i] = [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]

	for cz in range(ARCHIPELAGO_SEA_CHUNKS):
		var z0 := floori(float(cz) * grid_count / ARCHIPELAGO_SEA_CHUNKS)
		var z1 := floori(float(cz + 1) * grid_count / ARCHIPELAGO_SEA_CHUNKS)
		for cx in range(ARCHIPELAGO_SEA_CHUNKS):
			var x0 := floori(float(cx) * grid_count / ARCHIPELAGO_SEA_CHUNKS)
			var x1 := floori(float(cx + 1) * grid_count / ARCHIPELAGO_SEA_CHUNKS)
			var surface := SurfaceTool.new()
			var bed := SurfaceTool.new()
			surface.begin(Mesh.PRIMITIVE_TRIANGLES)
			bed.begin(Mesh.PRIMITIVE_TRIANGLES)
			var faces := PackedVector3Array()
			var lip := PackedVector3Array()
			var has_water := false

			for z in range(z0, z1):
				var wz0 := float(z) * step - half
				var wz1 := wz0 + step
				for x in range(x0, x1):
					var level := arch_blocks.grid_depth(x, z)
					if level <= 0:
						continue
					has_water = true
					var depth := float(level) * step_h
					var h := LEVEL - depth
					var wx0 := float(x) * step - half
					var wx1 := wx0 + step
					var c0 := Vector2(wx0, wz0)
					var c1 := Vector2(wx1, wz0)
					var c2 := Vector2(wx1, wz1)
					var c3 := Vector2(wx0, wz1)
					var corners: Array[Vector2] = [c0, c1, c2, c3]
					var deck := PondBlocks.vertices(
						Vector3(wx0, h, wz0), Vector3(wx1, h, wz0),
						Vector3(wx1, h, wz1), Vector3(wx0, h, wz1))
					faces.append_array(deck)
					for vertex in deck:
						surface.set_uv(Vector2(depth, 0.0))
						surface.set_normal(Vector3.UP)
						surface.add_vertex(Vector3(vertex.x, LEVEL, vertex.z))
						bed.set_color(tint)
						bed.set_normal(Vector3.UP)
						bed.add_vertex(vertex)
					for side in range(4):
						var n: Vector2i = dirs[side]
						var other := arch_blocks.grid_depth(x + n.x, z + n.y)
						if other >= level:
							continue
						var top := LEVEL - float(other) * step_h if other > 0 else 0.0
						var a: Vector2 = corners[side]
						var b: Vector2 = corners[(side + 1) % 4]
						var face := PondBlocks.vertices(
							Vector3(a.x, h, a.y), Vector3(a.x, top, a.y),
							Vector3(b.x, top, b.y), Vector3(b.x, h, b.y))
						var normal := Vector3(a.y - b.y, 0.0, b.x - a.x).normalized()
						for vertex in face:
							bed.set_color(tint)
							bed.set_normal(normal)
							bed.add_vertex(vertex)
						faces.append_array(face)
						if other == 0:
							lip.append_array(PondBlocks.vertices(
								Vector3(a.x, -5.0, a.y), Vector3(a.x, 5.0, a.y),
								Vector3(b.x, 5.0, b.y), Vector3(b.x, -5.0, b.y)))

			if not has_water:
				continue
			var water := MeshInstance3D.new()
			water.name = "SeaChunk_%d_%d" % [cx, cz]
			water.mesh = surface.commit()
			water.material_override = water_mat
			water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			parent.add_child(water)
			var solid := MeshInstance3D.new()
			solid.name = "SteppedBed"
			solid.mesh = bed.commit()
			solid.material_override = terrain_mat
			# Pond beds and vertical bank walls sit below ground level; surrounding
			# TerrainChunks already cast rim shadows into the basin, while casting
			# shadows from SteppedBed causes self-shadowing moire on vertical walls.
			solid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			water.add_child(solid)
			_add_solid(water, "BedCollision", 1, faces)
			if not lip.is_empty():
				_add_solid(water, "SubmergedBank", 1 << 6, lip)

func _add_solid(parent: Node3D, label: String, layer: int, faces: PackedVector3Array) -> void:
	var body := StaticBody3D.new()
	body.name = label
	body.collision_layer = layer
	body.collision_mask = 0
	var col := CollisionShape3D.new()
	col.name = "CollisionShape3D"
	var trimesh := ConcavePolygonShape3D.new()
	trimesh.set_faces(faces)
	col.shape = trimesh
	body.add_child(col)
	parent.add_child(body)
