extends RefCounted

# Local +Z faces the approach. The courtyard's terrain uses the same local coordinates
# as its masonry, so heights, collision and the navigation bake all agree.
const STONE := [Color("#a7a99d"), Color("#b8b7a8"), Color("#adae9e"), Color("#969b94"), Color("#c2bcaa")]
const MOSS := [Color("#8d9f62"), Color("#82945e"), Color("#9ca767")]
const FOOTPRINT_SCALE := 1.22474487139 # Square root of 1.5.
const HALF_EXTENT := Vector2(27, 23) * FOOTPRINT_SCALE
const BASE_RESERVE_HALF := Vector2(33, 29)
const RESERVE_HALF := BASE_RESERVE_HALF * FOOTPRINT_SCALE
const FRONT := Vector2(0, 21)
const ALTAR := Vector2(0, -1.5)
const BACK := Vector2(12, -14)
const CHEST := Vector2(-16, -14)
const PATROLLER := Vector2(7.0, -0.3)
const PLATE := Vector2(5.2, 3.8)
const SPIKES := Vector2(1.6, 5.3)
const SPRING := Vector2(-9.4, 2.6)
const GATE := Vector2(9.4, 4.8)

var origin := Vector2.ZERO
var yaw := 0.0
var frame := Transform2D.IDENTITY
var inverse := Transform2D.IDENTITY
var root: Node3D
var _height: Callable
var _rng := RandomNumberGenerator.new()
var _stone_material: ShaderMaterial
var _surface: SurfaceTool
var _moss_surface: SurfaceTool
var _boundary_noise := FastNoiseLite.new()
var _phases := Vector4.ZERO
var _spurs: Array[Vector2] = []
var _islets: Array[Vector3] = []
var _inlets: Array[Vector3] = []

func plan(seed_value: int, ponds, radius: float, neighbors: Array = []) -> bool:
	_rng.seed = seed_value ^ 0x4b4f5254
	var start := _rng.randf_range(-PI, PI)
	_boundary_noise.seed = seed_value ^ 0x4F25
	_boundary_noise.frequency = 0.18
	_phases = Vector4(_rng.randf()*TAU, _rng.randf()*TAU, _rng.randf()*TAU, _rng.randf()*TAU)
	_spurs.clear()
	_islets.clear()
	for i in 5:
		var direction := Vector2.from_angle(start + TAU * i / 5.0 + _rng.randf_range(-0.25, 0.25))
		var radius_local := _edge_radius(direction.angle())
		var shore := direction * radius_local * Vector2(1, 0.84)
		var tip := (shore + direction * _rng.randf_range(3.0, 5.0)).clamp(-BASE_RESERVE_HALF+Vector2.ONE*5, BASE_RESERVE_HALF-Vector2.ONE*5)
		_spurs.append(tip)
		var island := (tip + direction * _rng.randf_range(4.4,5.6) + direction.orthogonal()*_rng.randf_range(-1.0,1.0)).clamp(-BASE_RESERVE_HALF+Vector2.ONE*1.6, BASE_RESERVE_HALF-Vector2.ONE*1.6)
		_islets.append(Vector3(island.x, island.y, _rng.randf_range(1.25,1.85)))
	# Erosion takes bites out of the outer courses. Loose satellites group
	# around broken spurs; neither alters the protected axis of the main hall.
	var erosion := RandomNumberGenerator.new()
	erosion.seed = seed_value ^ 0xA28E
	_inlets.clear()
	for i in 9:
		var angle := start + (float(i) + erosion.randf_range(0.15, 0.75)) * TAU / 9.0
		var dir := Vector2.from_angle(angle)
		var edge := dir * (_edge_radius(angle) + erosion.randf_range(-0.3, 1.0)) * Vector2(1, 0.84)
		if absf(edge.x) > 6.5:
			_inlets.append(Vector3(edge.x, edge.y, erosion.randf_range(2.4, 4.3)))
	for i in _spurs.size():
		var source := Vector2(_islets[i].x, _islets[i].y)
		var tangent := _spurs[i].normalized().orthogonal()
		for side: float in [-1.0, 1.0]:
			var at := source + tangent * side * erosion.randf_range(2.7, 4.7)
			if absf(at.x) + 1.5 < BASE_RESERVE_HALF.x and absf(at.y) + 1.5 < BASE_RESERVE_HALF.y:
				_islets.append(Vector3(at.x, at.y, erosion.randf_range(0.80, 1.22)))
	# The gate faces the landing area. Reserve all four corners inside the island
	# and score the nearest shore across the entire building footprint.
	var corner := RESERVE_HALF.length()
	var outer := radius - corner - 6.0
	var inner := maxf(corner + 11.0, radius * 0.60)
	# On smaller islands orient the short side radially for a snug coastal fit.
	if outer < inner:
		outer = sqrt(maxf(0.0, pow(radius - 6.0, 2) - pow(RESERVE_HALF.x, 2))) - RESERVE_HALF.y
		inner = RESERVE_HALF.y + 10.0
	if outer < inner:
		return false
	# If the outer band is crowded, use the rotated reservation rectangles and
	# the exact coastal clearance before allowing sites slightly farther inland.
	for attempt in 1024:
		var crowded := attempt >= 512
		if attempt == 512:
			outer = sqrt(maxf(0.0, (radius - 6.0)**2 - RESERVE_HALF.x**2)) - RESERVE_HALF.y
			inner = maxf(RESERVE_HALF.y + 10.0, radius * 0.50)
			if inner > outer:
				return false
		var heading := start if attempt == 0 else _rng.randf_range(-PI, PI)
		var distance := sqrt(_rng.randf_range(inner * inner, outer * outer))
		var p := Vector2.from_angle(heading) * distance
		var angle := atan2(-p.x, -p.y)
		var candidate := Transform2D(-angle, p)
		var blocked := false
		for other in neighbors:
			if p.distance_squared_to(other.origin) >= pow(2.0 * corner + 4.0, 2):
				continue
			if not crowded or _reservations_overlap(candidate, other.frame):
				blocked = true
				break
		if blocked:
			continue
		var to_local := candidate.affine_inverse()
		for basin in ponds.basins:
			var offset: Vector2 = (to_local * basin.center).abs() - RESERVE_HALF
			if offset.max(Vector2.ZERO).length() < basin.axes.x * 1.22 + 2.5:
				blocked = true
				break
		if not blocked:
			origin = p
			yaw = angle
			frame = candidate
			inverse = to_local
			return true
	return false

static func _reservations_overlap(a: Transform2D, b: Transform2D) -> bool:
	var delta := b.origin - a.origin
	for axis: Vector2 in [a.x, a.y, b.x, b.y]:
		var width_a := absf(a.x.dot(axis)) * RESERVE_HALF.x + absf(a.y.dot(axis)) * RESERVE_HALF.y
		var width_b := absf(b.x.dot(axis)) * RESERVE_HALF.x + absf(b.y.dot(axis)) * RESERVE_HALF.y
		if absf(delta.dot(axis)) >= width_a + width_b + 4.0:
			return false
	return true

# Integrate the irregular paved precinct (including detached islets), not its
# rectangular building reservation. One-metre samples are finer than a turf tile.
func footprint_area() -> float:
	var area := 0.0
	for z in range(-ceili(RESERVE_HALF.y), ceili(RESERVE_HALF.y)):
		for x in range(-ceili(RESERVE_HALF.x), ceili(RESERVE_HALF.x)):
			if is_precinct(Vector2(x + 0.5, z + 0.5)):
				area += 1.0
	return area

func _edge_radius(angle: float) -> float:
	return 24.0 + 2.9 * sin(3.0*angle + _phases.x) + 2.1 * cos(5.0*angle + _phases.y) + 1.15 * sin(8.0*angle + _phases.z)

# Negative inside the surviving floor. Thin causeways and detached groups of
# slabs share this field with vegetation, the map, and building placement.
func precinct_distance(local: Vector2) -> float:
	local /= FOOTPRINT_SCALE
	var q := local / Vector2(1, 0.84)
	var distance := q.length() - _edge_radius(q.angle())
	for tip in _spurs:
		var start := tip * 0.78
		var line := tip - start
		var t := clampf((local-start).dot(line) / maxf(0.01, line.length_squared()), 0, 1)
		distance = minf(distance, local.distance_to(start + line*t) - lerpf(2.6, 1.3, t))
	for inlet in _inlets:
		distance = maxf(distance, inlet.z - local.distance_to(Vector2(inlet.x, inlet.y)))
	for island in _islets:
		distance = minf(distance, local.distance_to(Vector2(island.x, island.y)) - island.z)
	return FOOTPRINT_SCALE * (distance + 1.32 * _boundary_noise.get_noise_2dv(local) + 0.68 * _boundary_noise.get_noise_2dv(local * 2.8 + Vector2(49, 71)))

func is_precinct(local: Vector2, margin: float = 0.0) -> bool:
	var d := local.abs() - RESERVE_HALF
	return maxf(d.x, d.y) <= margin and precinct_distance(local) <= margin

func contains(world_point: Vector2, margin: float = 0.0) -> bool:
	return is_precinct(inverse * world_point, margin)

func terrain_height(p: Vector2, original: float) -> float:
	if origin.distance_squared_to(p) > 2040.0 * FOOTPRINT_SCALE * FOOTPRINT_SCALE:
		return original
	var local := inverse * p
	# Keep the excavated court and the two raised foundations level right
	# through their outermost corners, including on a deeply indented seed.
	var base_edge := local.abs() - Vector2(20.5, 15.5)
	var edge := minf(precinct_distance(local), maxf(base_edge.x, base_edge.y))
	return lerpf(0.18, original, smoothstep(0.3, 4.5, edge))

func build(parent: Node3D, sample_height: Callable) -> void:
	_height = sample_height
	root = Node3D.new()
	root.name = "AncientCourt"
	root.position = Vector3(origin.x, 0.0, origin.y)
	root.rotation.y = yaw
	root.add_to_group("ancient_courtyard")
	parent.add_child(root, true)
	_stone_material = ShaderMaterial.new()
	_stone_material.shader = preload("res://shaders/collapse_world.gdshader")
	_stone_material.set_shader_parameter("use_vertex_color", true)
	_layout.seed = _rng.seed ^ 0x41c4a3
	_occupied.clear()
	# Keep layout draws independent of randomized chips and masonry colours.
	var flank := -1.0 if _layout.randi_range(0,1)==0 else 1.0
	_gatehouse(flank)
	_sanctuary(flank)
	_side_precinct(flank)
	_chapter_house(flank)
	_group = Transform2D.IDENTITY
	_wall("GatePierEast", Vector2(11.8,4.8), 0, [4,5])
	_wall("GatePierWest", Vector2(7.0,4.8), 0, [3,4])
	_debris_fields(flank)
	for gate in ["ApproachArch","GalleryArch","SidePostern"]:
		var body := root.get_node_or_null(gate) as Node3D
		if body != null:
			var passage := Rect2(Vector2(body.position.x,body.position.z),Vector2.ZERO)
			for x: float in [-1.75,1.75]:
				for z: float in [-4.8,4.8]:
					var end := body.transform*Vector3(x,0,z)
					passage = passage.expand(Vector2(end.x,end.z))
			_occupied.append(passage)
	_furnish_outskirts()
	_height = Callable()

func local_ground(point: Vector2, height: Callable) -> Vector3:
	var w := frame * point
	return Vector3(point.x, height.call(w.x, w.y), point.y)

var _layout := RandomNumberGenerator.new()
var _group := Transform2D.IDENTITY
var _occupied: Array[Rect2] = []
var chest_sockets: Array[Vector2] = []
var trap_sockets: Array[Vector2] = []

func overlaps_masonry(world_point: Vector2, margin: float = 0.0) -> bool:
	var local := inverse*world_point
	if absf(local.x)>RESERVE_HALF.x+margin or absf(local.y)>RESERVE_HALF.y+margin:
		return false
	for footprint in _occupied:
		if footprint.grow(margin).has_point(local):
			return true
	return false

func _set_group(pivot: Vector2, at: Vector2, angle: float) -> void:
	_group = Transform2D(-angle, at-pivot.rotated(-angle))

func _foundation(p: Vector2) -> Vector3:
	var world_point := frame * (_group * p)
	return Vector3(p.x,_height.call(world_point.x,world_point.y),p.y)

func _shuffled(choices: Array) -> Array:
	var values := choices.duplicate()
	for i in range(values.size()-1,0,-1):
		var j := _layout.randi_range(0,i)
		var value = values[i]
		values[i] = values[j]
		values[j] = value
	return values

func _gatehouse(flank: float) -> void:
	var gate := Vector2(_layout.randf_range(-4.8,4.8),_layout.randf_range(17.8,20.4))
	var turn := _layout.randf_range(-0.23,0.23)
	_set_group(FRONT,gate,turn)
	_bay("ApproachArch",FRONT,0,7.8,4.0,2.9,2.5,true)
	for side: float in [-1.0,1.0]:
		var tower := FRONT+Vector2(side*7.0,-0.65)
		var large := side==flank
		var name := "WestGateTower" if side < 0 else "EastGateTower"
		if large or (_layout.randf()<0.58 and _site_clear(tower,Vector2(2.3,2.2),0,false,false)):
			_watchtower(name,tower,4.35,4.24,large)
		else:
			_wall(name+"Ruin",tower,0,[3,5,5,3])
		if side==flank or _layout.randf()<0.38:
			var marker := FRONT+Vector2(side*_layout.randf_range(4.2,6.6),-_layout.randf_range(5.2,8.3))
			if _site_clear(marker,Vector2.ONE,0,false):
				_processional_marker("EntryStelaWest" if side<0 else "EntryStelaEast",marker,side==flank)
		if side==flank and _layout.randf()<0.77:
			var at := FRONT+Vector2(side*13.1,_layout.randf_range(-1.6,1.2))
			if _site_clear(at,Vector2(3.6,0.75),0):
				_wall("OuterWall",at,_layout.randf_range(-0.13,0.13),[4,5,4,4,3,2])

func _sanctuary(flank: float) -> void:
	var center := Vector2(_layout.randf_range(-2.9,2.9),_layout.randf_range(-16.9,-14.6))
	var turn := _layout.randf_range(-0.24,0.24)
	_set_group(Vector2(0,-16.25),center,turn)
	_high_front("GalleryArch",Vector2(0,-11.8))
	_bay("SanctumEastWindow",Vector2(0,-20.6),0,5.65,4.25,2.62,1.78,true)
	_nave_vault()
	for side: float in [-1.0,1.0]:
		var aisle := Vector2(side*8.2,-11.8)
		var rear := Vector2(side*7.5,-20.6)
		if (side==flank or _layout.randf()<0.38) and _site_clear(aisle,Vector2(3.3,0.95),0,true,false):
			_bay("NaveAisleWest" if side<0 else "NaveAisleEast",aisle,0,4.5,3.25,2.10,1.80,true)
		if (side==flank or _layout.randf()<0.32) and _site_clear(rear,Vector2(3.35,0.8),0,true,false):
			_bay("SanctumRearWest" if side<0 else "SanctumRearEast",rear,0,4.8,3.1,2.0,1.47,false,side!=flank)
	_group = Transform2D.IDENTITY
	# A surviving lateral annex can face inward from either rear quarter.
	for side: float in [flank,-flank]:
		if side!=flank and _layout.randf()>0.38:
			continue
		var tower := Vector2(side*_layout.randf_range(19.0,22.6),_layout.randf_range(-18.3,-15.5))
		if _site_clear(tower,Vector2(2.3,2.4),0):
			_watchtower("WestArchiveTower" if side<0 else "EastArchiveTower",tower,4.18,4.23,side==flank)
		var wall := Vector2(side*_layout.randf_range(13.0,17),_layout.randf_range(-19.8,-18.4))
		if _site_clear(wall,Vector2(2.8,0.6),0):
			_wall("ArchiveWallWest" if side<0 else "ArchiveWallEast",wall,_layout.randf_range(-0.25,0.25),[6,7,6,4,3])

func _side_precinct(flank: float) -> void:
	var roof_center := Vector2(-20.85,-2.75)
	var sides := [flank,-flank]
	var built := false
	for side: float in sides:
		for z: float in _shuffled([2.5,5.9,8.8,11.9,13.7,-1.6,4.2]):
			var at := Vector2(side*_layout.randf_range(21.4,23.3),z)
			var angle := (PI if side>0 else 0.0)+_layout.randf_range(-0.18,0.18)
			if z>4:
				# In this slot the cloister crosses the forecourt, enclosing a
				# shorter secondary court at nearly a right angle to the nave.
				at = Vector2(side*_layout.randf_range(13.8,15.8),z)
				angle += PI*0.50
			_set_group(roof_center,at,angle)
			# Keep the rear/southern end of the colonnade free of terrace walls.
			if not _site_clear(roof_center,Vector2(2.75,8.4),0):
				continue
			_bay("SidePostern",Vector2(-23,3.0),PI/2,5.0,3.12,2.0,1.68,true)
			_bay("CloisterBreach",Vector2(-23,-4.7),PI/2,5.0,3.12,2.0,1.68,false,true)
			_covered_cloister()
			var extension := Vector2(-23,10.7)
			if _layout.randf()<0.55 and _site_clear(extension,Vector2(3.6,1.0),PI/2):
				_bay("CloisterExtension",extension,PI/2,5.0,3.12,2.0,1.68,false)
			flank=side
			built=true
			break
		if built:
			break
	_group = Transform2D.IDENTITY
	# An isolated crumbling window hints at the missing wing. Its position,
	# heading and presence are independent of the inhabited cloister.
	if _layout.randf()<0.77:
		for z: float in _shuffled([12.2,-11.0,4.0,-2.0]):
			var at := Vector2(-flank*_layout.randf_range(17.0,22.5),z)
			var angle := _layout.randf_range(0.65,2.25)
			if _site_clear(at,Vector2(3.4,0.84),angle):
				_bay("IsolatedArcade",at,angle,4.7,2.85,1.93,1.34,false,true)
				break

func _chapter_house(flank: float) -> void:
	# A separate guard tower or roofless chapter house gives the denser quarter
	# a second building mass. Its annex can align with either of two courts.
	_group = Transform2D.IDENTITY
	var tower := _layout.randf()<0.52
	for hand: float in [flank,-flank]:
		for slot: Vector2 in _shuffled([Vector2(12.2,-5.4),Vector2(14.0,5.5),Vector2(16.3,13.8),Vector2(8.6,-7.2),Vector2(17.3,-1.5)]):
			var center := Vector2(hand*slot.x,slot.y)+Vector2(_layout.randf_range(-1,1),_layout.randf_range(-1,1))
			var heading := _layout.randf_range(-0.75,0.75)
			var half := Vector2(2.0,2.2) if tower else Vector2(3.12,2.62)
			if not _site_clear(center,half,heading):
				continue
			_set_group(Vector2.ZERO,center,heading)
			if tower:
				_watchtower("ChapterWatchtower",Vector2.ZERO,3.20,3.43,false)
				var wall := Vector2(hand*3.30,-1.08)
				if _site_clear(wall,Vector2(1.75,0.6),0):
					_wall("ChapterButtress",wall,0,[3,4,3])
			else:
				_bay("ChapterPorch",Vector2(0,1.48),0,3.7,2.75,1.80,1.05,true)
				_wall("ChapterApse",Vector2(0,-2.15),0,[3,4,5,5,3])
				_wall("ChapterReturn",Vector2(hand*2.68,-0.67),PI/2,[3,4])
			_group = Transform2D.IDENTITY
			return

func _furnish_outskirts() -> void:
	chest_sockets.clear()
	trap_sockets.clear()
	var candidates: Array[Vector2] = []
	for z in range(-24, 25, 3):
		for x in range(-30, 31, 3):
			if Vector2(x, z).length() < 12.0:
				continue
			candidates.append(Vector2(x, z) + Vector2(_layout.randf_range(-0.55, 0.55), _layout.randf_range(-0.55, 0.55)))
	var ordered := candidates.duplicate()
	ordered.sort_custom(func(a: Vector2, b: Vector2) -> bool: return (a / Vector2(1.0, 0.84)).length_squared() > (b / Vector2(1.0, 0.84)).length_squared())
	var buildings := 0
	for center: Vector2 in ordered:
		var heading := _layout.randf_range(-PI, PI)
		var half := Vector2(2.4, 1.0) if buildings % 2 == 0 else Vector2(1.9, 1.9)
		if not _outskirts_clear(center, 2.7) or not _site_clear(center, half + Vector2.ONE * 0.25, heading):
			continue
		_set_group(Vector2.ZERO, center, heading)
		if buildings % 2 == 0:
			_bay("WaysideShelter%d" % buildings, Vector2.ZERO, 0, 3.10, 2.65, 1.55, 1.0, true)
		else:
			_watchtower("OuterWatchtower%d" % buildings, Vector2.ZERO, 2.80, 2.85, false)
		_group = Transform2D.IDENTITY
		buildings += 1
		if buildings == 3:
			break
	var chest_count := _layout.randi_range(1, 3)
	var trap_count := _layout.randi_range(3, 5)
	for center: Vector2 in _shuffled(candidates):
		if not _site_clear(center, Vector2.ONE * 1.1, 0.0) or not _outskirts_clear(center, 1.6):
			continue
		if chest_sockets.size() < chest_count:
			chest_sockets.append(center)
		else:
			trap_sockets.append(center)
		_occupied.append(Rect2(center - Vector2.ONE * 1.3, Vector2.ONE * 2.6))
		if trap_sockets.size() == trap_count:
			break

func _outskirts_clear(center: Vector2, clearance: float) -> bool:
	var h := _foundation(center).y
	for i in 8:
		var edge := center + Vector2.from_angle(i * TAU / 8.0) * clearance
		if not is_precinct(edge, -0.75) or absf(_foundation(edge).y - h) > 0.15:
			return false
	return true

func _site_clear(p: Vector2, half: Vector2, turn: float, need_stone: bool = true, check_occupied: bool = true) -> bool:
	var center := _group*p
	var angle := _group.get_rotation()-turn
	if need_stone and not is_precinct(center):
		return false
	var bounds := Rect2(center,Vector2.ZERO)
	for x: float in [-1.0,1.0]:
		for z: float in [-1.0,1.0]:
			var corner := center+Vector2(half.x*x,half.y*z).rotated(angle)
			if absf(corner.x) > HALF_EXTENT.x + 0.2 or absf(corner.y) > HALF_EXTENT.y + 0.3:
				return false
			bounds = bounds.expand(corner)
	if check_occupied:
		for rect in _occupied:
			if bounds.intersects(rect):
				return false
	for target: Vector2 in [CHEST,BACK,ALTAR,GATE,PLATE,SPIKES,SPRING,PATROLLER,Vector2(-11,5),Vector2(13,9),Vector2(-15,-7),Vector2(-6.3,-0.6)]:
		var offset := (target-center).rotated(-angle).abs()-half
		var clearance := 2.15
		if target==Vector2(13,9) or target==Vector2(-15,-7):
			clearance = 4.5
		elif target==Vector2(-6.3,-0.6):
			clearance = 4.30
		if offset.max(Vector2.ZERO).length_squared() < clearance*clearance:
			return false
	return true

func _begin_mesh() -> void:
	_hulls.clear()
	_moss_surface = null
	_surface = SurfaceTool.new()
	_surface.begin(Mesh.PRIMITIVE_TRIANGLES)

func _finish_mesh(label: String, p: Vector3, heading: float, solid: bool) -> void:
	var model := MeshInstance3D.new()
	model.name = "OccluderMesh" if solid else label
	_surface.index()
	model.mesh = _surface.commit()
	model.material_override = _stone_material
	_surface = null
	var placed := _group*Vector2(p.x,p.z)
	p = Vector3(placed.x,p.y,placed.y)
	heading -= _group.get_rotation()
	if solid:
		var outline := model.mesh.get_aabb()
		var footprint := Rect2(placed,Vector2.ZERO)
		for x: float in [outline.position.x,outline.end.x]:
			for z: float in [outline.position.z,outline.end.z]:
				footprint = footprint.expand(placed+Vector2(x,z).rotated(-heading))
		_occupied.append(footprint)
		var body := StaticBody3D.new()
		body.name = label
		body.position = p
		body.rotation.y = heading
		body.collision_layer = (1 << 1) | (1 << 5)
		body.collision_mask = 0
		var collider := CollisionShape3D.new()
		if _hulls.is_empty():
			collider.shape = model.mesh.create_trimesh_shape()
		else:
			# Bake simple collision prisms into a single static shell per building,
			# independent of the thousands of bevels on its rendered blocks.
			var faces := PackedVector3Array()
			var box := BoxMesh.new()
			box.size = Vector3.ONE
			var corners := box.get_faces()
			faces.resize(corners.size() * _hulls.size())
			var index := 0
			for bounds in _hulls:
				for corner in corners:
					faces[index] = bounds.get_center() + corner * bounds.size
					index += 1
			var shell := ConcavePolygonShape3D.new()
			shell.set_faces(faces)
			collider.shape = shell
		body.add_child(collider)
		body.add_child(model)
		body.set_meta("occluder_mesh", model)
		root.add_child(body)
	else:
		model.name = label
		model.position = p
		model.rotation.y = heading
		root.add_child(model)
	# Decorations use the same camera-fading model. The structural collision
	# and placement bounds above are built solely from the uncoated stone.
	if _moss_surface != null:
		_moss_surface.index()
		_moss_surface.commit(model.mesh)
		_moss_surface = null


func _tri(a: Vector3, b: Vector3, c: Vector3, color: Color, outward: Vector3) -> void:
	var normal := (b-a).cross(c-a)
	if normal.length_squared() < 0.0000001:
		return
	if normal.dot(outward) < 0.0:
		normal = -normal
		var swap := b
		b = c
		c = swap
	normal = normal.normalized()
	var painted := color if normal.y > 0.55 else color.lerp(Color("#7a807d"),0.22)
	for vertex in [a, c, b]:
		_surface.set_normal(normal)
		_surface.set_color(painted.srgb_to_linear())
		_surface.add_vertex(vertex)

# Bevel the front and back of a convex stone. Using one mesh per wall keeps the
# many courses cheap to draw and lets the camera fade just the obstructing wall.
func _stone(outline: PackedVector2Array, z: float, depth: float, color: Color, bevel: float) -> void:
	var center := Vector2.ZERO
	for v in outline:
		center += v
	center /= outline.size()
	var lip := minf(depth * 0.16, bevel)
	var face := z + depth / 2.0
	var back := z - depth / 2.0
	var front_center := Vector3(center.x,center.y,face)
	var back_center := Vector3(center.x,center.y,back)
	for i in outline.size():
		var a := outline[i]
		var b := outline[(i + 1) % outline.size()]
		var inset_a := a.move_toward(center, lip)
		var inset_b := b.move_toward(center, lip)
		var af := Vector3(inset_a.x, inset_a.y, face)
		var bf := Vector3(inset_b.x, inset_b.y, face)
		var mid_a := Vector3(a.x,a.y,face-lip)
		var mid_b := Vector3(b.x,b.y,face-lip)
		var ar := Vector3(a.x,a.y,back)
		var br := Vector3(b.x,b.y,back)
		var side := Vector3((a.y-b.y), b.x-a.x, 0)
		if side.dot(mid_a-front_center)<0: side = -side
		_tri(front_center,af,bf,color,Vector3.BACK)
		_tri(af,mid_a,mid_b,color,side.normalized()+Vector3.BACK)
		_tri(af,mid_b,bf,color,side.normalized()+Vector3.BACK)
		_tri(mid_a,ar,br,color,side)
		_tri(mid_a,br,mid_b,color,side)
		_tri(back_center,br,ar,color,Vector3.FORWARD)

func _block(center: Vector3, size: Vector3, color: Color) -> void:
	var x := center.x - size.x * 0.5
	var y := center.y - size.y * 0.5
	var r := x + size.x
	var t := y + size.y
	var chip := minf(minf(size.x,size.y) * 0.19, _rng.randf_range(0.06,0.17))
	_stone(PackedVector2Array([Vector2(x, y+chip),Vector2(x+chip,y),Vector2(r,y),Vector2(r,t-chip*0.75),Vector2(r-chip,t),Vector2(x+chip*0.5,t),Vector2(x,t-chip)]),center.z,size.z,color,0.055)

# Sample the same irregular growth as the paving, then emit only its painted
# runs flush with the top of the coping. No rectangle or transparent decal is
# left sitting on the stone; untouched notches expose the original cap.
func _coping_moss(center: Vector3, size: Vector2, spread: float, patch_seed: int) -> void:
	const DENSITY := 19.0
	var dims := Vector2i((size * DENSITY).round())
	var pixels := PackedByteArray()
	pixels.resize(dims.x * dims.y * 3)
	for i in range(1, pixels.size(), 3):
		pixels[i] = 1
	var rng := RandomNumberGenerator.new()
	rng.seed = patch_seed
	var noise := FastNoiseLite.new()
	noise.seed = patch_seed
	noise.frequency = 2.4
	noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	var fissure := PackedVector2Array()
	for pos: Vector2 in [Vector2(0.03, 0.29), Vector2(0.30, 0.13), Vector2(0.66, 0.15), Vector2(0.94, 0.39),
			Vector2(0.83, 0.66), Vector2(0.55, 0.88), Vector2(0.22, 0.80), Vector2(0.07, 0.64)]:
		var chip := Vector2(rng.randf_range(-0.13, 0.13), rng.randf_range(-0.11, 0.11))
		fissure.append((pos + chip) * Vector2(dims))
	TurfMap.grow_stone_joint(pixels, dims, fissure, false, minf(dims.x, dims.y) * spread,
			Vector2(center.x, center.z), noise, rng)
	var root_color: Color = MOSS[rng.randi_range(0, MOSS.size()-1)].lerp(Color("#8e9282"), 0.28)
	var pixel_size := size / Vector2(dims)
	var corner := center - Vector3(size.x * 0.5, 0.0, size.y * 0.5)
	for row in dims.y:
		var x := 0
		while x < dims.x:
			var shade := pixels[3 * (row * dims.x + x) + 2]
			var start := x
			x += 1
			while x < dims.x and pixels[3 * (row * dims.x + x) + 2] == shade:
				x += 1
			if shade == 0:
				continue
			if _moss_surface == null:
				_moss_surface = SurfaceTool.new()
				_moss_surface.begin(Mesh.PRIMITIVE_TRIANGLES)
			var a := corner + Vector3(start * pixel_size.x, 0.0, row * pixel_size.y)
			var along := Vector3.RIGHT * (x-start) * pixel_size.x
			var across := Vector3.BACK * pixel_size.y
			var color := root_color.lightened(0.085) if shade > 64 else root_color.darkened(0.07)
			for v: Vector3 in [a, a + along, a + along + across, a, a + along + across, a + across]:
				_moss_surface.set_normal(Vector3.UP)
				_moss_surface.set_color(color.srgb_to_linear())
				_moss_surface.add_vertex(v)

func _tone() -> Color:
	return STONE[_rng.randi_range(0,STONE.size()-1)]

func _wall(label: String, center: Vector2, heading: float, courses: Array) -> void:
	_begin_mesh()
	var at := _foundation(center)
	const WIDTH := 1.12
	var heights: Array[int] = []
	for count in courses:
		heights.append(maxi(1, int(count) - (1 if _rng.randf() < 0.23 else 0)))
	for row in heights.max():
		var start := 0
		while start < heights.size():
			if heights[start] <= row:
				start += 1
				continue
			var end := start + 1
			while end < heights.size() and heights[end] > row:
				end += 1
			var left := (start - heights.size()*0.5)*WIDTH
			var right := (end - heights.size()*0.5)*WIDTH
			var step := WIDTH if row%2==0 else WIDTH*0.54
			while left < right-0.04:
				var span := minf(step,right-left)
				var x := left+span*0.5
				var foot := _foundation(center+Vector2(x,0).rotated(-heading)).y-at.y-0.16
				var pos := Vector3(x,foot+(row+0.5)*0.62,_rng.randf_range(-0.035,0.035))
				_block(pos,Vector3(span-0.018,0.609,0.90),_tone())
				left += span
				step = WIDTH
			start = end
	for col in heights.size():
		if _rng.randf() > 0.54: continue
		var x := (col - (heights.size()-1.0)*0.5)*WIDTH
		var top := _foundation(center+Vector2(x,0).rotated(-heading)).y - at.y - 0.16 + heights[col]*0.62
		var spread := _rng.randf_range(0.43, 0.90)
		var seed_value := int(_rng.randf_range(1.0, 8000000.0))
		_coping_moss(Vector3(x,top+0.002,0), Vector2(WIDTH*0.80,0.66), spread, seed_value)
	_finish_mesh(label,at,heading,true)

# Structural bounds are intentionally much simpler than the carved surfaces.
# Arch bounds follow the vault and leave an actual opening underneath.
var _hulls: Array[AABB] = []

func _hull(center: Vector3, size: Vector3) -> void:
	_hulls.append(AABB(center - size * 0.5, size))

func _beam(center: Vector3, size: Vector3, color: Color) -> void:
	_block(center, size, color)
	_hull(center, size)

func _plinth(center: Vector3, width: float, depth: float) -> void:
	_beam(center + Vector3.UP * 0.22, Vector3(width, 0.82, depth), Color("#737e78"))
	_beam(center + Vector3.UP * 0.72, Vector3(width - 0.14, 0.26, depth - 0.13), Color("#a3a397"))

func _panel(x: float, y: float, z: float, width: float, height: float) -> void:
	# A deep-cut ceremonial tablet, narrow bronze surround and a hollow lozenge.
	_block(Vector3(x,y,z), Vector3(width+0.16,height+0.16,0.10), Color("#666e68"))
	_block(Vector3(x,y,z+0.067), Vector3(width,height,0.07), Color("#ac986e"))
	_block(Vector3(x,y,z+0.112), Vector3(width*0.82,height-0.18,0.055), Color("#beb6a0"))
	var middle := Vector2(x, y)
	var diamond := PackedVector2Array([middle + Vector2(0,height*0.28), middle + Vector2(width*0.32,0), middle - Vector2(0,height*0.28), middle - Vector2(width*0.32,0)])
	_stone(diamond,z+0.162,0.04,Color("#927952"),0.015)
	for i in diamond.size():
		diamond[i] = middle.lerp(diamond[i],0.56)
	_stone(diamond,z+0.195,0.032,Color("#bcb398"),0.012)

func _courses(center: Vector3, width: float, depth: float, height: float, rows: int) -> void:
	# One dark backing stone sets the true joint depth. The frontage is in
	# alternating long and short courses, visible even in the low-res viewport.
	_beam(center+Vector3.UP*height*0.5,Vector3(width-0.15,height,depth-0.18),Color("#717a74"))
	var row_h := height / rows
	for row in rows:
		var left := -width*0.5
		var bond := 1.58 if row%2==0 else 0.82
		while left < width*0.5-0.06:
			var span := minf(bond,width*0.5-left)
			var x := center.x+left+span*0.5
			var y := center.y+(row+0.5)*row_h
			_block(Vector3(x,y,center.z),Vector3(span-0.035,row_h-0.047,depth),_tone())
			left += span
			bond = 1.58

func _vault(center: Vector3, inner: float, rise: float, thickness: float, depth: float, cut: int, solid_spandrel: bool) -> void:
	# Elliptical voussoirs over the spring line. Spandrels run to a common
	# bearing course so upper window arcades are visibly supported.
	var outer_x := inner+thickness
	var outer_y := rise+thickness
	var count := 17 if inner > 2.0 else 11
	for i in count:
		if cut > 0 and i >= count/2-cut and i <= count/2+cut:
			continue
		var a := PI*i/count + 0.006
		var b := PI*(i+1)/count - 0.006
		var lip := 0.15 if i==count/2 else 0.0
		var ia := Vector2(cos(a)*inner,sin(a)*rise)
		var ib := Vector2(cos(b)*inner,sin(b)*rise)
		var oa := Vector2(cos(a)*outer_x,sin(a)*(outer_y+lip))
		var ob := Vector2(cos(b)*outer_x,sin(b)*(outer_y+lip))
		var offset := Vector2(center.x,center.y)
		var arch_tone := Color("#c4bfaa") if i==count/2 else _tone().lightened(0.045)
		_stone(PackedVector2Array([offset+ia,offset+ib,offset+ob,offset+oa]),center.z,depth+lip,arch_tone,0.085)
		if solid_spandrel:
			var top := outer_y+0.28
			var oa_top := Vector2(oa.x,top)
			var ob_top := Vector2(ob.x,top)
			var layers := maxi(1,ceili((top-minf(oa.y,ob.y))/0.78))
			for layer in layers:
				var lo := float(layer)/layers
				var hi := float(layer+1)/layers
				_stone(PackedVector2Array([offset+oa.lerp(oa_top,lo),offset+ob.lerp(ob_top,lo),offset+ob.lerp(ob_top,hi),offset+oa.lerp(oa_top,hi)]),center.z,depth-0.26,_tone().darkened(0.065),0.045)
		# A narrow box across this single wedge leaves the passage clear.
		var x0 := minf(oa.x,ob.x)
		var x1 := maxf(oa.x,ob.x)
		var y0 := minf(ia.y,ib.y)
		var y1 := outer_y+0.28 if solid_spandrel else maxf(oa.y,ob.y)
		_hull(center+Vector3((x0+x1)*0.5,(y1+y0)*0.5,0),Vector3(maxf(0.08,x1-x0),maxf(0.08,y1-y0),depth))

func _bay(label: String, center: Vector2, facing: float, opening: float, spring: float, rise: float, depth: float, crown: bool, breach: bool = false) -> void:
	_begin_mesh()
	var radius := opening * 0.5
	var width := clampf(opening * 0.16,0.56,1.25)
	var head := spring+rise+width+0.28
	for hand: float in [-1.0,1.0]:
		var pier := Vector3(hand*(radius+width*0.5),0.0,0)
		_plinth(pier,width+0.56,depth+0.54)
		_courses(pier+Vector3.UP*0.84,width+0.16,depth,spring-0.85,maxi(2,roundi(spring)))
		_beam(pier+Vector3.UP*(spring-0.15),Vector3(width+0.54,0.32,depth+0.37),Color("#a2a89c"))
	_vault(Vector3.UP*spring,radius,rise,width,depth,1 if breach else 0,crown)
	if crown:
		var total := opening + 2*width
		_beam(Vector3(0,head+0.17,0),Vector3(total+0.25,0.4,depth+0.30),Color("#858d81"))
		_block(Vector3(0,head+0.37,0),Vector3(total+0.40,0.18,depth+0.48),Color("#b5b19e"))
		if opening > 6.0:
			_panel(0,head+0.17,depth*0.5+0.18,0.72,1.08)
	_finish_mesh(label,_foundation(center),facing,true)

func _watchtower(label: String, at: Vector2, width: float, depth: float, tall: bool) -> void:
	_begin_mesh()
	_plinth(Vector3(0,0,0),width+0.98,depth+0.95)
	var base_top := 5.0 if tall else 4.15
	_courses(Vector3.UP*0.84,width,depth,base_top-0.84,5)
	_beam(Vector3.UP*(base_top+0.13),Vector3(width+0.38,0.34,depth+0.35),Color("#8a9185"))
	_block(Vector3.UP*(base_top+0.30),Vector3(width+0.43,0.10,depth+0.37),Color("#b4a178"))
	# Sloped buttress feet carry the outer piers. Setbacks on both fronts
	# give the towers a silhouette at every camera angle.
	for side: float in [-1.0,1.0]:
		for front: float in [-1.0,1.0]:
			var foot := Vector3(side*width*0.45,0.0,front*depth*0.40)
			_beam(foot+Vector3.UP*1.05,Vector3(0.9,2.3,1.22),Color("#889187"))
			_beam(foot+Vector3.UP*2.98,Vector3(0.69,1.65,0.93),_tone())
	var aperture := 0.81
	var flank := width*0.5-aperture
	var gallery_y := base_top+0.34
	var shoulder := 3.65 if tall else 2.28
	for hand: float in [-1.0,1.0]:
		var side := Vector3(hand*(aperture+flank*0.5),gallery_y,0)
		_courses(side,flank,depth-0.17,shoulder,3)
	_vault(Vector3.UP*(gallery_y+shoulder),aperture,1.27,0.46,depth-0.18,0,true)
	var head := gallery_y+shoulder+2.01
	for hand: float in [-1.0,1.0]:
		var fill := width*0.5-aperture-0.46
		if fill > 0.1:
			_courses(Vector3(hand*(width*0.5-fill*0.5),gallery_y+shoulder,0),fill,depth-0.17,2.01,2)
	_beam(Vector3.UP*(head+0.23),Vector3(width+0.32,0.52,depth+0.38),Color("#838d83"))
	_beam(Vector3.UP*(head+0.55),Vector3(width+0.60,0.27,depth+0.63),Color("#adaf9d"))
	for i in 4:
		var x := (i%2-0.5)*(width-0.69)
		var z := (floori(i*0.5)-0.5)*(depth-0.58)
		var peak := 1.08 if tall else (0.66 if i==0 else 0.20)
		_beam(Vector3(x,head+0.68+peak*0.5,z),Vector3(0.88,peak,0.83),_tone())
		if i==0 or i==3:
			var seed_value := int(_rng.randf_range(1.0, 8000000.0))
			_coping_moss(Vector3(x,head+0.688+peak,z), Vector2(0.66,0.64), 0.63, seed_value)
	_panel(0.0,base_top*0.56,depth*0.5+0.07,width*0.29,2.18)
	_finish_mesh(label,_foundation(at),0.0,true)

func _high_front(label: String, at: Vector2) -> void:
	# The central nave opens toward the altar. Its windowed upper storey stands
	# on the springer's continuous cap; the gable has lost its eastern shoulder.
	_bay(label,at,0.0,7.6,4.0,2.95,2.04,true)
	_begin_mesh()
	const SILL := 8.69
	_beam(Vector3(0,SILL-0.08,0),Vector3(9.15,0.48,2.14),Color("#7a8279"))
	for face: float in [-1.0,1.0]:
		for x: float in [-3.89,0.0,3.89]:
			_block(Vector3(x,SILL-0.40,face*1.02),Vector3(0.83,0.43,0.39),Color("#a2a395"))
	for x: float in [-3.89,0.0,3.89]:
		_courses(Vector3(x,SILL,0),1.34,1.56,1.88,2)
	for x: float in [-1.94,1.94]:
		_vault(Vector3(x,SILL+1.89,0),1.26,1.06,0.48,1.60,0,true)
	var top := SILL+3.71
	_beam(Vector3(0,top+0.12,0),Vector3(8.72,0.30,1.74),Color("#989e90"))
	var gable := PackedVector2Array([Vector2(-4.25,top+0.24),Vector2(-0.60,top+1.68),Vector2(0.64,top+1.30),Vector2(0.64,top+0.88),Vector2(1.77,top+0.84),Vector2(1.77,top+0.50),Vector2(2.73,top+0.50),Vector2(2.73,top+0.24)])
	_stone(gable,0.0,1.27,Color("#959b90"),0.08)
	_finish_mesh(label+"Clerestory",_foundation(at),0.0,true)

func _nave_vault() -> void:
	var at := _foundation(Vector2(0,-16.25))
	const SPRING_Y := 6.54
	const RADIUS := 3.80
	const RISE := 3.05
	# The longitudinal arcades tie the sanctuary facade to its rear wall.
	# Their side doors let the two transepts stay connected under the vault.
	for side: float in [-1.0,1.0]:
		var wall_x := side * 4.00
		_begin_mesh()
		for z: float in [-3.85,3.85]:
			var foot := Vector3(0,0,z)
			_plinth(foot,1.75,1.87)
			_courses(foot+Vector3.UP*0.83,1.32,1.42,2.91,4)
			_beam(foot+Vector3.UP*3.78,Vector3(1.71,0.35,1.71),Color("#8a9185"))
		_finish_mesh("NavePiersWest" if side<0 else "NavePiersEast",at+Vector3.RIGHT*wall_x,0,true)
		_begin_mesh()
		_vault(Vector3.UP*3.80,3.38,1.83,0.78,1.24,0,true)
		_beam(Vector3.UP*(SPRING_Y+0.15),Vector3(8.72,0.44,1.53),Color("#79857e"))
		_finish_mesh("NaveSpringerWest" if side<0 else "NaveSpringerEast",at+Vector3.RIGHT*wall_x,PI/2,true)

	var slate := [Color("#62767a"),Color("#708487"),Color("#657b7d"),Color("#798b8a")]
	const SECTORS := 10
	const COURSE := 1.26
	_begin_mesh()
	for row in 7:
		var z := (row-3)*COURSE
		for i in SECTORS:
			# A diagonal collapse tears through the front bays and exposes the
			# full thickness of the shell from the courtyard below.
			var broken := (row==6 and i>=1 and i<=7) or (row==5 and i>=2 and i<=6) or (row==4 and i>=3 and i<=4)
			if broken:
				continue
			var a := PI*i/SECTORS
			var b := PI*(i+1)/SECTORS
			_barrel_stone(a,b,RADIUS,RISE,SPRING_Y,0.53,z,COURSE,Color("#8e968c"))
			_barrel_stone(a+0.005,b-0.005,RADIUS+0.52,RISE+0.52,SPRING_Y,0.19,z,COURSE-0.026,slate[(row*3+i)%4])
		if row < 4:
			var crest := SPRING_Y+RISE
			var coping := PackedVector2Array([Vector2(-0.38,crest+0.58),Vector2(0,crest+0.43),Vector2(0.38,crest+0.58),Vector2(0.35,crest+0.78),Vector2(0,crest+0.88),Vector2(-0.35,crest+0.78)])
			_stone(coping,z,COURSE+0.015,Color("#84928f"),0.035)
			_hull(Vector3(0,crest+0.34,z),Vector3(0.70,0.90,COURSE+0.015))
	for row in [0,3,6]:
		for i in SECTORS:
			if row==6 and i>=1 and i<=7:
				continue
			_barrel_stone(PI*i/SECTORS,PI*(i+1)/SECTORS,RADIUS-0.16,RISE-0.19,SPRING_Y,0.99,(row-3)*COURSE-0.40,0.34,Color("#a3a698"))
	_finish_mesh("SanctumBarrelRoof",at,0,true)

func _barrel_stone(a: float, b: float, width: float, rise: float, sill: float, shell: float, z: float, depth: float, color: Color) -> void:
	var section := PackedVector2Array([
		Vector2(cos(a)*width,sill+sin(a)*rise),
		Vector2(cos(b)*width,sill+sin(b)*rise),
		Vector2(cos(b)*(width+shell),sill+sin(b)*(rise+shell)),
		Vector2(cos(a)*(width+shell),sill+sin(a)*(rise+shell))])
	_stone(section,z,depth,color,0.04)
	if shell > 0.5:
		# Keep the cap stones and bevels out of the navigation bake. Each
		# structural voussoir has a narrow shell above the playable passage.
		var bounds := Rect2(section[0],Vector2.ZERO)
		for point in section:
			bounds = bounds.expand(point)
		var middle := bounds.get_center()
		_hull(Vector3(middle.x,middle.y+0.08,z),Vector3(bounds.size.x+0.004,bounds.size.y+0.16,depth))

func _covered_cloister() -> void:
	# The western entry crosses a sheltered walk. Its low inner colonnade and
	# leaning stone roof leave the west-to-east path open through both facades.
	var center := Vector2(-20.85,-2.75)
	var at := _foundation(center)
	const LENGTH := 15.50
	const INNER_X := 2.17
	const LEDGER := 4.10
	_begin_mesh()
	for z: float in [-6.45,1.68,7.30]:
		var foot_y := _foundation(center+Vector2(INNER_X,z)).y-at.y
		var foot := Vector3(INNER_X,foot_y,z)
		_plinth(foot,1.50,1.56)
		_courses(foot+Vector3.UP*0.84,0.94,1.00,LEDGER-1.15-foot_y,4)
		_beam(Vector3(INNER_X,LEDGER-0.32,z),Vector3(1.34,0.32,1.42),Color("#858e82"))
		_block(Vector3(INNER_X,LEDGER-0.08,z),Vector3(1.47,0.21,1.55),Color("#aaab99"))
	_beam(Vector3(INNER_X,LEDGER+0.10,0),Vector3(0.72,0.37,LENGTH),Color("#78847c"))
	_finish_mesh("WestWalkColonnade",at,0,true)

	_begin_mesh()
	# Pick up the outside of the roof on the piers of the old wall arcade.
	for z: float in [-5.18,1.77,8.62]:
		_courses(Vector3(-2.15,2.80,z),0.90,1.06,3.24,4)
		_block(Vector3(-2.15,6.07,z),Vector3(1.28,0.32,1.44),Color("#a5a796"))
	_beam(Vector3(-2.15,6.04,0.44),Vector3(0.88,0.43,16.70),Color("#798279"))
	_finish_mesh("WestWalkWallPlate",at,0,true)

	_begin_mesh()
	const PITCH := -0.42
	const WIDTH := 5.14
	var colors := [Color("#65777b"),Color("#778b8a"),Color("#6d8283"),Color("#798c8a")]
	var slope_y := LEDGER+1.18
	var near_break := PackedFloat32Array([0.0,1.03,3.32,4.05])
	var far_break := PackedFloat32Array([0.0,0.0,0.44,1.36])
	for rib in 5:
		var z := -6.70 + rib*3.42
		_slate_course(-2.37,2.36,slope_y-0.13,PITCH,0.32,z,0.33,Color("#848e82"))
	for lane in 4:
		var x0 := -WIDTH*0.5+lane*WIDTH/4.0
		var x1 := x0+WIDTH/4.0
		var end := LENGTH*0.5-near_break[lane]
		var start := -LENGTH*0.5+far_break[lane]
		var row := 0
		while start < end-0.06:
			var span := minf(end-start,1.38 if row>0 or lane%2==0 else 0.69)
			_slate_course(x0,x1,slope_y,PITCH,0.34,start+span*0.5,span-0.02,colors[(row+lane*3)%4])
			start += span
			row += 1
	_finish_mesh("WestWalkBrokenRoof",at,0,true)

func _slate_course(x0: float, x1: float, height: float, pitch: float, depth_y: float, z: float, length_z: float, color: Color) -> void:
	var left := Vector2(x0,height+x0*pitch)
	var right := Vector2(x1,height+x1*pitch)
	_stone(PackedVector2Array([left,right,right+Vector2(0,depth_y),left+Vector2(0,depth_y)]),z,length_z,color,0.048)

func _processional_marker(label: String, center: Vector2, intact: bool) -> void:
	_begin_mesh()
	_plinth(Vector3.ZERO,2.05,1.92)
	_courses(Vector3.UP*0.83,1.46,1.35,1.20,2)
	_beam(Vector3.UP*2.08,Vector3(1.64,0.28,1.51),Color("#8c978a"))
	var top := 5.48 if intact else 3.30
	var face := PackedVector2Array([Vector2(-0.54,2.17),Vector2(0.54,2.17),Vector2(0.38,top-0.22),Vector2(0.11,top+0.05),Vector2(-0.26,top),Vector2(-0.41,top+0.13)])
	_stone(face,0.0,0.91,Color("#a8ad9b"),0.075)
	_hull(Vector3(0,(2.17+top)*0.5,0),Vector3(0.87,top-2.17,0.89))
	_panel(0,1.50,0.72,0.57,0.75)
	if intact:
		_stone(PackedVector2Array([Vector2(-0.41,top),Vector2(0.38,top-0.19),Vector2(0.04,top+1.07)]),0.0,0.72,Color("#a89b7c"),0.065)
	_finish_mesh(label,_foundation(center),0,true)

func _debris_fields(flank: float) -> void:
	# Concentrate the remnants of several buildings around a few distinct
	# courts; the opposite ground stays open for sightlines and navigation.
	var candidates := _shuffled([Vector2(flank*15.8,15.3),Vector2(flank*19.0,1.1),Vector2(flank*9.8,-7.1),Vector2(flank*14.5,-18.7),Vector2(-flank*22,9.6)])
	var clusters := _layout.randi_range(2,4)
	for anchor: Vector2 in candidates:
		if clusters==0:
			break
		var placed := 0
		for attempt in 15:
			var p := anchor+Vector2.from_angle(_layout.randf()*TAU)*_layout.randf_range(0.5,4.75)
			var turn := _layout.randf_range(-PI,PI)
			var name := "Rubble%d_%d" % [clusters,placed]
			if placed==0 and _layout.randf()<0.55 and _site_clear(p,Vector2(1.8,0.63),turn):
				_wall(name+"Wall",p,turn,[2,3,2])
			elif placed<=1 and _layout.randf()<0.42 and _site_clear(p,Vector2.ONE,turn):
				_processional_marker(name+"Stump",p,false)
			elif _site_clear(p,Vector2(0.78,0.57),turn,false):
				_begin_mesh()
				_block(Vector3(0,0.19,0),Vector3(_layout.randf_range(0.76,1.45),_layout.randf_range(0.38,0.65),0.85),_tone())
				_finish_mesh(name,_foundation(p),turn,true)
			else:
				continue
			placed += 1
			if placed>=5:
				break
		if placed>0:
			clusters-=1
