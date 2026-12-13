extends RefCounted

# Whole terrain cells own the island. The coast uses the same shared half-tile
# corners as a stepped pond; its visible cliff and air wall share each segment.
const Columns := preload("res://scripts/world/pond_blocks.gd")
var blocks := Columns.new()
var _land := PackedByteArray()
var _count := 0
var segments := PackedVector2Array()
var area_m2 := 0.0
var inner_radius := 0.0

func generate(radius: float, count: int, seed_value: int) -> void:
	_count = count
	var step := radius * 2.0 / count
	inner_radius = radius - 6.0 * step
	var field := FastNoiseLite.new()
	field.seed = seed_value ^ 0x5D31
	field.frequency = 0.083
	_land.resize(count*count)
	var band := {}
	for z in count:
		for x in count:
			var p := (Vector2(x,z) + Vector2.ONE * 0.5) * step - Vector2.ONE * radius
			var length := p.length()
			var inside := length < inner_radius
			if not inside and length < radius:
				inside = length < radius - step * (2.0 + 1.20 * field.get_noise_2dv(p))
			_land[z*count+x] = int(inside)
			if inside and length >= radius - 4.4 * step:
				band[Vector2i(x,z)] = 1
	area_m2 = _land.count(1) * step * step
	blocks.generate_dry_columns(band, radius, count, seed_value ^ 0x5D32)
	segments.clear()
	for cell: Vector2i in band:
		var pieces := blocks.pieces(cell)
		for side in 4:
			if has_cell(cell + Columns.NEIGHBORS[side]):
				continue
			# Quadrants NW, NE, SW, SE; follow the top in winding order.
			for i: int in [[0,1],[1,3],[3,2],[2,0]][side]:
				var quad := pieces[i]
				segments.append(quad[side])
				segments.append(quad[(side+1)%4])

func has_cell(k: Vector2i) -> bool:
	return k.x >= 0 and k.y >= 0 and k.x < _count and k.y < _count and _land[k.y*_count+k.x] != 0

func contains(p: Vector2) -> bool:
	return p.length_squared() < inner_radius*inner_radius or has_cell(Vector2i(blocks.logical_at(p).floor()))

func inset_point(p: Vector2, margin: float) -> Vector2:
	if p.length() < inner_radius - margin:
		return p
	var nearest := Vector2.ZERO
	var minimum := INF
	for i in range(0, segments.size(), 2):
		var v := Geometry2D.get_closest_point_to_segment(p, segments[i], segments[i+1])
		if v.distance_squared_to(p) < minimum:
			minimum = v.distance_squared_to(p)
			nearest = v
	if contains(p) and minimum >= margin * margin:
		return p
	# At a concave corner several walls can meet. March radially inward until
	# the complete item footprint clears every nearby segment.
	var dir := p.normalized()
	var at := nearest - dir * margin
	while at.length() > inner_radius - margin:
		if contains(at):
			var clear := true
			for i in range(0, segments.size(), 2):
				if Geometry2D.get_closest_point_to_segment(at, segments[i], segments[i+1]).distance_squared_to(at) < margin*margin:
					clear = false
					break
			if clear:
				return at
		at -= dir * maxf(0.15, margin * 0.5)
	return at

func build(parent: Node3D, ground: Callable, cliff_material: Material) -> void:
	var wall := StaticBody3D.new()
	wall.name = "CircularBoundary"
	wall.add_to_group("world_air_wall")
	wall.collision_layer = 2
	wall.collision_mask = 0
	parent.add_child(wall)
	var fence := PackedVector3Array()
	var skirt := SurfaceTool.new()
	skirt.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(0, segments.size(), 2):
		var a := segments[i]
		var b := segments[i+1]
		var top_a := Vector3(a.x, ground.call(a.x,a.y), a.y)
		var top_b := Vector3(b.x, ground.call(b.x,b.y), b.y)
		var span := top_b-top_a
		var outward := Vector3(span.z,0,-span.x).normalized()
		fence.append_array(Columns.vertices(top_a+Vector3.UP*28,top_b+Vector3.UP*28,top_b+Vector3.DOWN*18,top_a+Vector3.DOWN*18))
		var bottom_a := top_a + Vector3.DOWN * (2.1 + 0.35 * sin(a.x + a.y * 0.30))
		var bottom_b := top_b + Vector3.DOWN * (2.1 + 0.35 * sin(b.x + b.y * 0.30))
		var seam_a := top_a + Vector3.DOWN * (0.19 + 0.085 * sin(a.x * 1.7 - a.y))
		var seam_b := top_b + Vector3.DOWN * (0.19 + 0.085 * sin(b.x * 1.7 - b.y))
		var bed_a := bottom_a.lerp(top_a, 0.33 + 0.12 * cos(a.x * 0.9 + a.y))
		var bed_b := bottom_b.lerp(top_b, 0.33 + 0.12 * cos(b.x * 0.9 + b.y))
		var tint := Color("#97896e").lerp(Color("#7c7668"),0.5+0.45*sin(a.x*0.43+a.y*0.38))
		_cliff_face(skirt, top_a, top_b, seam_a, seam_b, outward, tint.lightened(0.12))
		_cliff_face(skirt, seam_a, seam_b, bed_a, bed_b, outward, tint)
		_cliff_face(skirt, bed_a, bed_b, bottom_a, bottom_b, outward, tint.darkened(0.12))
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(fence)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	wall.add_child(collision)
	var cliffs := MeshInstance3D.new()
	cliffs.mesh = skirt.commit()
	cliffs.material_override = cliff_material
	wall.add_child(cliffs)

func _cliff_face(mesh: SurfaceTool, a: Vector3, b: Vector3, low_a: Vector3, low_b: Vector3, normal: Vector3, tint: Color) -> void:
	for v in Columns.vertices(b, a, low_a, low_b):
		mesh.set_color(tint.srgb_to_linear())
		mesh.set_normal(normal)
		mesh.add_vertex(v)
