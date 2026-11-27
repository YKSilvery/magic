extends RefCounted

# The same contour carves tile heights, locates the water surface, and marks the
# sandy apron. Each pond occupies a small bounding box in the world tile grid.
const LEVEL := -0.10
const PondBlocks = preload("res://scripts/world/pond_blocks.gd")
var blocks := PondBlocks.new()

class Basin:
	var center: Vector2
	var axes: Vector2
	var rotation: float
	var depth: float
	var phase: float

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

func generate(world_seed: int, radius: float) -> void:
	basins.clear()
	_cells.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0xC0A57
	_add(Vector2(18, 9), Vector2(8.8, 6.3), 2.2, rng)
	var offset := rng.randf_range(0.0, TAU)
	for i in range(9):
		var angle := offset + TAU * float(i) / 9.0 + rng.randf_range(-0.10, 0.10)
		var distance := radius * (rng.randf_range(0.40, 0.53) if i % 2 == 0 else rng.randf_range(0.62, 0.78))
		var axes := Vector2(rng.randf_range(6.8, 9.5), rng.randf_range(5.0, 6.8))
		if (Vector2.from_angle(angle) * distance).distance_to(basins[0].center) < 24.0:
			distance += 8.0
		_add(Vector2.from_angle(angle) * distance, axes, rng.randf_range(1.5, 2.15), rng)

func _add(center: Vector2, axes: Vector2, depth: float, rng: RandomNumberGenerator) -> void:
	var basin := Basin.new()
	basin.center = center
	basin.axes = axes
	basin.rotation = rng.randf_range(-0.65, 0.65)
	basin.phase = rng.randf_range(0.0, TAU)
	basin.depth = depth
	basins.append(basin)
	var margin := Vector2.ONE * axes.x * 1.9
	var lo := Vector2i(((center - margin) / CELL).floor())
	var hi := Vector2i(((center + margin) / CELL).floor())
	for z in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			var key := Vector2i(x, z)
			if not _cells.has(key):
				_cells[key] = []
			_cells[key].append(basin)

# The continuous outline guides the meadow and sand distribution. Physical
# depths come exclusively from the indexed, deformed pond columns.
func fraction_at(x: float, z: float) -> float:
	var pos := Vector2(x, z)
	var key := Vector2i((pos / CELL).floor())
	var nearest := 2.0
	if _cells.has(key):
		for basin: Basin in _cells[key]:
			nearest = minf(nearest, basin.fraction_at(pos))
	return nearest

func sample(x: float, z: float) -> Vector2:
	var depth := blocks.depth_at(Vector2(x, z))
	return Vector2(fraction_at(x, z), LEVEL - depth if depth > 0.0 else 0.0)

func build(parent: Node3D, depth_at: Callable, terrain_mat: Material) -> void:
	var material := ShaderMaterial.new()
	material.shader = preload("res://shaders/pond_surface.gdshader")
	material.render_priority = 2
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
		water.add_child(solid)
		_add_solid(water, "BedCollision", 1, faces)
		_add_solid(water, "SubmergedBank", 1 << 6, lip)
	var wake := preload("res://scripts/world/pond_wake.gd").new()
	wake.name = "Wake"
	wake.surface_level = LEVEL
	wake.depth_at = depth_at
	wake.material = material
	parent.add_child(wake, false, Node.INTERNAL_MODE_BACK)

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
