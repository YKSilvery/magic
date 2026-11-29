extends "res://scripts/world/pond_blocks.gd"

# Signed levels on the terrain's existing grid. Only this patch replaces the
# meadow. Its mesh, collision, navigation bake and height queries share vertices.
var cell_faces: Dictionary[Vector2i, PackedVector3Array] = {}
var mesh: ArrayMesh

const FACE_CORNERS := [0, 1, 2, 0, 2, 3]
const DECK_UV := [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN]
const WALL_UV := [Vector2.ZERO, Vector2.DOWN, Vector2.ONE, Vector2.RIGHT]

func generate_for(court, seed_value: int, radius: float, count: int, ground: Callable) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value ^ 0x52554654
	var phase := rng.randf_range(-PI, PI)
	var step := 2.0 * radius / count
	var columns := {}
	var extent := Vector2.ONE * 25.0
	var lo := Vector2i(((court.origin - extent + Vector2.ONE * radius) / step).floor())
	var hi := Vector2i(((court.origin + extent + Vector2.ONE * radius) / step).ceil())
	for z in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			var center := (Vector2(x,z) + Vector2(0.5,0.5)) * step - Vector2.ONE * radius
			var p: Vector2 = court.inverse * center
			var level := _column_level(p, phase)
			if level != 0:
				columns[Vector2i(x,z)] = level
	# A narrow tip opens on the first tier. Give deeper pockets a shelf
	# before the next drop so the player can jump back up one block at a time.
	for pass_index in 2:
		for k: Vector2i in columns:
			if columns[k] < -1:
				for direction: Vector2i in NEIGHBORS:
					columns[k] = maxi(columns[k], int(columns.get(k + direction, 0)) - 1)
	generate_dry_columns(columns, radius, count, seed_value ^ 0x55F6)
	_bake(ground, seed_value)

func _column_level(p: Vector2, phase: float) -> int:
	var center_x := -6.6 + 0.60 * sin(p.y * 0.48 + phase)
	var width := lerpf(3.30, 1.15, smoothstep(-3.8, 0.6, p.y))
	var pocket := Vector2((p.x-center_x)/width, (p.y+2.5)/6.5).length()
	if pocket < 1.0:
		return -1 if pocket > 0.71 else (-2 if pocket > 0.38 else -3)
	var east := ((p - Vector2(13.0, 9.8)).rotated(0.25 * sin(phase)) / Vector2(3.95, 2.85)).length()
	var west := ((p - Vector2(-15.0, -7.0)).rotated(-0.4) / Vector2(3.10, 2.55)).length()
	var weather := 0.08 * sin(p.x * 1.31 + phase) + 0.09 * cos(p.y * 0.85 + phase)
	return 1 if minf(east, west) < 1.0 + weather else 0

func surface_level(at_world: Vector2) -> int:
	return int(levels.get(Vector2i(logical_at(at_world).floor()), 0))

func _bake(ground: Callable, seed_value: int) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	cell_faces.clear()
	for cell: Vector2i in _quads:
		var faces := PackedVector3Array()
		var level := int(levels.get(cell, 0))
		var scatter := float(posmod(hash(Vector3i(cell.x, cell.y, seed_value)), 97)) / 96.0
		var tone := clampf(0.97 + 0.28 * level + (scatter - 0.5) * 0.08, 0.0, 1.0)
		var deck_tint := Color(tone, 0.0, 0.70 if level < 0 else 0.62, 1.0)
		for sz in 2:
			for sx in 2:
				var piece := cell * 2 + Vector2i(sx, sz)
				var points: PackedVector2Array = _pieces[piece]
				var deck := PackedVector3Array()
				for p in points:
					deck.append(at(p, float(ground.call(p.x, p.y)) + level * STEP_HEIGHT))
				var drop_edges := 0
				var wall_feet := 0
				for side in 4:
					var neighbor := Vector2i((Vector2(piece + NEIGHBORS[side]) * 0.5).floor())
					var rise := int(levels.get(neighbor, 0)) - level
					if rise < 0:
						drop_edges |= 1 << side
					if rise <= 0:
						continue
					wall_feet |= 1 << side
					var a := deck[side]
					var b := deck[(side+1) % 4]
					var up := Vector3.UP * rise * STEP_HEIGHT
					var normal := Vector3(a.z - b.z, 0, b.x - a.x).normalized()
					_face(st, faces, vertices(a, a+up, b+up, b), normal, Color(tone, 0.0, 0.70, 1.0), WALL_UV, Vector2.ZERO)
				# Edge bits come from the real level of each neighbour. Internal
				# triangles and joins between equally high tiles carry no outline.
				_face(st, faces, vertices(deck[0], deck[1], deck[2], deck[3]), Vector3.UP, deck_tint,
						DECK_UV, Vector2(drop_edges, wall_feet))
		cell_faces[cell] = faces
	st.index()
	mesh = st.commit()

func _face(st: SurfaceTool, faces: PackedVector3Array, quad_vertices: PackedVector3Array, normal: Vector3,
		color: Color, uv: Array, edges: Vector2) -> void:
	faces.append_array(quad_vertices)
	for i in quad_vertices.size():
		st.set_normal(normal)
		st.set_color(color)
		st.set_uv(uv[FACE_CORNERS[i]])
		st.set_uv2(edges)
		st.add_vertex(quad_vertices[i])
