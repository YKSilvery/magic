extends RefCounted

# All leaves and rush heads in one pond share a single mesh and material.
const BASE := Color("#456644")
const LEAF := Color("#79a54c")
const TIP := Color("#c5c86a")
const STEM := Color("#b4ae62")
const SEED := Color("#96663e")

static func add_stand(mesh: SurfaceTool, origin: Vector2, rng: RandomNumberGenerator, ground: Callable) -> void:
	var run := Vector2.from_angle(rng.randf_range(0.0, TAU))
	var normal := run.orthogonal()
	for tuft in range(rng.randi_range(4, 6)):
		var p := origin + run * rng.randf_range(-0.82, 0.82) + normal * rng.randf_range(-0.35, 0.35)
		var root := Vector3(p.x, float(ground.call(p.x, p.y)) - 0.06, p.y)
		var size := rng.randf_range(0.68, 1.14)
		for leaf in range(rng.randi_range(4, 7)):
			var along := Vector3.RIGHT.rotated(Vector3.UP, rng.randf_range(0.0, TAU))
			var side := along.cross(Vector3.UP) * rng.randf_range(0.026, 0.057) * size
			var h := rng.randf_range(0.49, 0.99) * size
			var bend := along * h * rng.randf_range(0.24, 0.62)
			var middle := root + Vector3.UP * h * 0.53 + bend * 0.23
			var tip := root + Vector3.UP * h + bend
			_triangle(mesh, root - side * 0.42, root + side * 0.42, middle + side, BASE, BASE, LEAF, 0.0, 0.0, 0.55)
			_triangle(mesh, root - side * 0.42, middle + side, middle - side, BASE, LEAF, LEAF, 0.0, 0.55, 0.55)
			_triangle(mesh, middle - side, middle + side, tip, LEAF, LEAF, TIP, 0.55, 0.55, 1.0)
		if tuft % 2 == 0:
			var head := root + Vector3(rng.randf_range(-0.11, 0.11), size * rng.randf_range(0.95, 1.35), rng.randf_range(-0.09, 0.09))
			_tube(mesh, root, head, 0.018, STEM)
			_tube(mesh, head - Vector3.UP * 0.02, head + Vector3.UP * (0.17 * size), 0.041 * size, SEED)

static func _tube(mesh: SurfaceTool, a: Vector3, b: Vector3, radius: float, color: Color) -> void:
	for i in range(5):
		var left := Vector3.RIGHT.rotated(Vector3.UP, TAU * i / 5.0) * radius
		var right := Vector3.RIGHT.rotated(Vector3.UP, TAU * (i + 1) / 5.0) * radius
		var height := 1.0 if color == SEED else 0.0
		_triangle(mesh, a + left, b + left, b + right, color, color, color, height, 1.0, 1.0)
		_triangle(mesh, a + left, b + right, a + right, color, color, color, height, 1.0, height)

static func _triangle(mesh: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, ca: Color, cb: Color, cc: Color, wa: float, wb: float, wc: float) -> void:
	_vertex(mesh, a, ca, wa)
	_vertex(mesh, b, cb, wb)
	_vertex(mesh, c, cc, wc)

static func _vertex(mesh: SurfaceTool, p: Vector3, col: Color, wind: float) -> void:
	mesh.set_normal(Vector3.UP)
	mesh.set_color(col.srgb_to_linear())
	mesh.set_uv(Vector2(0.0, wind))
	mesh.add_vertex(p)
