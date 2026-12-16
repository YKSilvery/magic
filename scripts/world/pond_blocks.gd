extends RefCounted

# Surface, bed, collision, and point queries use these same indexed columns.
const STEP_HEIGHT := 1.0
const NEIGHBORS := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
const CORNERS := [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.ONE, Vector2i.DOWN]

var spacing := 1.0
var half_size := WorldDefinition.WORLD_RADIUS
var levels := {}
var spring_cells := {}
const SPRING_DEPTH := 0.34
const SPRING_WIDTH_SCALE := 1.30
var by_pond: Array = []
var _corners := {}
var _quads := {}
var _pieces := {}

func generate(basins: Array, radius: float, grid_count: int, seed_value: int) -> void:
	spacing = 2.0 * radius / grid_count
	half_size = radius
	levels.clear()
	by_pond.clear()
	spring_cells.clear()
	_corners.clear()
	_quads.clear()
	_pieces.clear()
	var noise := FastNoiseLite.new()
	noise.seed = seed_value ^ 0x7EA
	noise.frequency = 0.23
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value ^ 0x7A11
	for basin in basins:
		var cells: Array[Vector2i] = []
		var margin: Vector2 = Vector2.ONE * basin.axes.x * 1.30
		var lo := Vector2i(((basin.center - margin + Vector2.ONE * radius) / spacing).floor())
		var hi := Vector2i(((basin.center + margin + Vector2.ONE * radius) / spacing).ceil())
		for z in range(lo.y, hi.y + 1):
			for x in range(lo.x, hi.x + 1):
				var key := Vector2i(x, z)
				var center := (Vector2(key) + Vector2(0.5, 0.5)) * spacing - Vector2.ONE * radius
				var r: float = basin.fraction_at(center)
				if r >= 1.0 or levels.has(key):
					continue
				var shelf := r + noise.get_noise_2d(center.x, center.y) * 0.23
				var depth := 1 if shelf > 0.73 else (2 if shelf > 0.41 else 3)
				levels[key] = depth
				cells.append(key)
				_seed_corners(key, rng)
		if not basin.spring_effects.is_empty():
			# One centred cell, with a shallow floor so the player can jump
			# out even when there is no buoyancy left.
			assert(cells.size() == 1)
			spring_cells[cells[0]] = true
			for corner_offset in CORNERS:
				var k: Vector2i = cells[0] + corner_offset
				# Stretch the shared shoreline, including the adjoining dry terrain.
				var offset := Vector2(corner_offset) - Vector2.ONE * 0.5
				_corners[k] = basin.center + offset * spacing * SPRING_WIDTH_SCALE
		by_pond.append(cells)
	# One exposed face is exactly one level. Thin fingers of water receive a
	# first shelf even where the centre samples on opposite sides jump a tier.
	for pass_index in range(2):
		for cell: Vector2i in levels:
			for dir: Vector2i in NEIGHBORS:
				levels[cell] = mini(int(levels[cell]), int(levels.get(cell + dir, 0)) + 1)
	_build_contours()

# Dry excavations and raised foundations use the same shared corners,
# triangulation and inverse lookup as the stepped water basins.
func generate_dry_columns(columns: Dictionary, radius: float, grid_count: int, seed_value: int) -> void:
	spacing = 2.0 * radius / grid_count
	half_size = radius
	levels = columns.duplicate()
	by_pond.clear()
	spring_cells.clear()
	_corners.clear()
	_quads.clear()
	_pieces.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	for key: Vector2i in levels:
		_seed_corners(key, rng)
	_build_contours()

func _seed_corners(cell: Vector2i, rng: RandomNumberGenerator) -> void:
	for offset: Vector2i in CORNERS:
		var k := cell + offset
		if not _corners.has(k):
			var jitter := Vector2(rng.randf_range(-0.19, 0.19), rng.randf_range(-0.19, 0.19))
			_corners[k] = (Vector2(k) + jitter) * spacing - Vector2.ONE * half_size

func _build_contours() -> void:
	# Keep an undeformed border around each patch for inverse point lookup.
	for key: Vector2i in levels:
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				var near := key + Vector2i(dx, dz)
				if not _quads.has(near):
					_quads[near] = PackedVector2Array([corner(near), corner(near + Vector2i.RIGHT),
							corner(near + Vector2i.ONE), corner(near + Vector2i.DOWN)])

	# Split every shared side at its centre. At each change of direction pull the
	# common corner onto the short cut between those two midpoints. This removes
	# orthogonal stair - teeth without introducing ramps in the vertical dimension.
	var adjusted := {}
	for k: Vector2i in _corners:
		var around := [absi(int(levels.get(k - Vector2i.ONE, 0))), absi(int(levels.get(k - Vector2i.DOWN, 0))),
				absi(int(levels.get(k, 0))), absi(int(levels.get(k - Vector2i.RIGHT, 0)))]
		for tier in range(1, 4):
			var neighbors := PackedVector2Array()
			for side in range(4):
				if (around[side] >= tier) != (around[(side + 1)%4] >= tier):
					neighbors.append(corner(k + Vector2i(NEIGHBORS[side])))
			if neighbors.size() == 2:
				adjusted[k] = corner(k).lerp((neighbors[0] + neighbors[1]) * 0.5, 0.48)
				break
	for cell: Vector2i in _quads:
		var original: PackedVector2Array = _quads[cell]
		var nodes := PackedVector2Array()
		nodes.resize(9)
		nodes[0] = adjusted.get(cell, original[0])
		nodes[2] = adjusted.get(cell + Vector2i.RIGHT, original[1])
		nodes[8] = adjusted.get(cell + Vector2i.ONE, original[2])
		nodes[6] = adjusted.get(cell + Vector2i.DOWN, original[3])
		nodes[1] = (original[0] + original[1]) * 0.5
		nodes[5] = (original[1] + original[2]) * 0.5
		nodes[7] = (original[2] + original[3]) * 0.5
		nodes[3] = (original[3] + original[0]) * 0.5
		nodes[4] = (original[0] + original[1] + original[2] + original[3]) * 0.25
		for z in range(2):
			for x in range(2):
				var i := z * 3 + x
				_pieces[cell * 2 + Vector2i(x, z)] = PackedVector2Array([nodes[i], nodes[i + 1], nodes[i + 4], nodes[i + 3]])
	for k: Vector2i in adjusted:
		_corners[k] = adjusted[k]

func corner(key: Vector2i) -> Vector2:
	return _corners.get(key, Vector2(key) * spacing - Vector2.ONE * half_size)

func is_wet_corner(key: Vector2i) -> bool:
	return _corners.has(key)

# Unwarped metre distance to nearby wet tiles. Grass / dirt steps and decorative
# edge displacements taper to zero at the exact lip of the vertical bank.
func bank_distance(p: Vector2) -> float:
	var g := (p + Vector2.ONE * half_size) / spacing
	var k := Vector2i(g.floor())
	if not _quads.has(k):
		return spacing
	var distance := spacing
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var n := k + Vector2i(dx, dz)
			if levels.has(n):
				var lo := Vector2(n)
				distance = minf(distance, g.distance_to(g.clamp(lo, lo + Vector2.ONE)) * spacing)
	return distance

func quad(key: Vector2i) -> PackedVector2Array:
	return PackedVector2Array([corner(key), corner(key + Vector2i.RIGHT), corner(key + Vector2i.ONE), corner(key + Vector2i.DOWN)])

func has_patch(key: Vector2i) -> bool:
	return _quads.has(key)

func pieces(key: Vector2i) -> Array[PackedVector2Array]:
	var result: Array[PackedVector2Array] = []
	for z in range(2):
		for x in range(2):
			result.append(_pieces[key * 2 + Vector2i(x, z)])
	return result

func map_point(p: Vector2) -> Vector2:
	var g := (p + Vector2.ONE * half_size) * (2.0 / spacing)
	var cell := Vector2i(g.floor())
	if not _pieces.has(cell):
		return p
	var q: PackedVector2Array = _pieces[cell]
	var f := g - Vector2(cell)
	if f.x >= f.y:
		return q[0] * (1.0 - f.x) + q[1] * (f.x - f.y) + q[2] * f.y
	return q[0] * (1.0 - f.y) + q[2] * f.x + q[3] * (f.y - f.x)

func _inside(cell: Vector2i, p: Vector2) -> Vector2:
	var q: PackedVector2Array = _pieces[cell]
	var offset := p - q[0]
	var diagonal := q[2] - q[0]
	var first := diagonal.cross(offset) <= 0.0
	var a := q[1] - q[0] if first else diagonal
	var b := diagonal if first else q[3] - q[0]
	var area := a.cross(b)
	var u := offset.cross(b) / area
	var v := a.cross(offset) / area
	if minf(u, v) < -0.000001 or u + v > 1.000001:
		return Vector2(-1, -1)
	var f := Vector2(u + v, v) if first else Vector2(u, u + v)
	return f.clamp(Vector2.ZERO, Vector2.ONE * 0.999999)

func logical_at(p: Vector2) -> Vector2:
	var g := (p + Vector2.ONE * half_size) * (2.0 / spacing)
	var cell := Vector2i(g.floor())
	if not _pieces.has(cell):
		return g * 0.5
	var f := _inside(cell, p)
	if f.x >= 0.0:
		return (Vector2(cell) + f) * 0.5
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var near := cell + Vector2i(dx, dz)
			if near == cell or not _pieces.has(near):
				continue
			f = _inside(near, p)
			if f.x >= 0.0:
				return (Vector2(near) + f) * 0.5
	return g * 0.5

func depth_at(p: Vector2) -> float:
	return cell_depth(Vector2i(logical_at(p).floor()))

func cell_depth(cell: Vector2i) -> float:
	return SPRING_DEPTH if spring_cells.has(cell) else STEP_HEIGHT * int(levels.get(cell, 0))

static func vertices(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> PackedVector3Array:
	return PackedVector3Array([a, b, c, a, c, d])

static func at(p: Vector2, height: float) -> Vector3:
	return Vector3(p.x, height, p.y)

func build_pond(cells: Array, mesh: SurfaceTool, bed: SurfaceTool, collision: PackedVector3Array,
		lip_barrier: PackedVector3Array, water_y: float) -> void:
	for cell: Vector2i in cells:
		var depth := cell_depth(cell)
		var h := water_y - depth
		# The material samples the shared sand field; blue marks bed geometry.
		var tint := Color(0.0, 0.0, 0.9, 1.0)
		for sz in range(2):
			for sx in range(2):
				var piece := cell * 2 + Vector2i(sx, sz)
				var q: PackedVector2Array = _pieces[piece]
				var deck := vertices(at(q[0], h), at(q[1], h), at(q[2], h), at(q[3], h))
				collision.append_array(deck)
				for vertex in deck:
					mesh.set_uv(Vector2(depth, 0.0))
					mesh.set_normal(Vector3.UP)
					mesh.add_vertex(Vector3(vertex.x, water_y, vertex.z))
					bed.set_color(tint)
					bed.set_normal(Vector3.UP)
					bed.add_vertex(vertex)
				for side in range(4):
					var adjacent := Vector2i((Vector2(piece + Vector2i(NEIGHBORS[side])) / 2.0).floor())
					var other := int(levels.get(adjacent, 0))
					if other >= levels[cell]:
						continue
					var top := water_y - float(other) * STEP_HEIGHT if other > 0 else 0.0
					var a := q[side]
					var b := q[(side + 1) % 4]
					var face := vertices(at(a, h), at(a, top), at(b, top), at(b, h))
					var normal := Vector3(a.y - b.y, 0.0, b.x - a.x).normalized()
					for vertex in face:
						bed.set_color(tint)
						bed.set_normal(normal)
						bed.add_vertex(vertex)
					collision.append_array(face)
					if other == 0 and not spring_cells.has(cell):
						lip_barrier.append_array(vertices(at(a, -5.0), at(a, 5.0), at(b, 5.0), at(b, -5.0)))
