extends RefCounted
## One geometric field shared across branches. Only actual placements
## change it. No actor state, clock, inventory, attention rolls or route history.
const Catalog = preload("res://scripts/world/exploration_catalog.gd")
const Chest = preload("res://scripts/world/treasure_chest.gd")
const CELL := 36.0
const SAMPLE_STEP := 4.0
const REACH := 12.0
const MAX_DISTANCE := 36.0
const BASELINE := 0.04

var _rng := RandomNumberGenerator.new()
var _radius: float
var _buckets: Dictionary[Vector2i, Array] = {}
var _points := PackedVector2Array()
var _nearest := PackedFloat32Array()
var _priority := PackedFloat32Array()
var _edge_id := PackedInt32Array()
var _path := PackedFloat32Array()
var _available := PackedInt32Array()
var _previous := PackedInt32Array()
var _width := PackedFloat32Array()
var _before := PackedFloat32Array()
var _after := PackedFloat32Array()
var _dirty := true
var _segments: Dictionary[int, Vector2i] = {}


func _init(seed_value: int, radius: float, nodes: Array[Dictionary], edges: Array[Dictionary],
		eligible: Array[int], resources: Node3D, props: Node3D) -> void:
	_rng.seed = seed_value ^ 0x53555256
	_radius = radius
	# Graph construction appends each child after its parent.
	var path_to := PackedFloat32Array()
	for node in nodes:
		var parent: int = node.parent_id
		var start: Vector2 = nodes[parent].pos2d if parent >= 0 else TurfMap.DOOR_STEP
		var distance := path_to[parent] if parent >= 0 else 0.0
		path_to.append(distance + start.distance_to(node.pos2d))
	# Eligible edges retain parent-first graph order.
	var tails := {}
	for id in eligible:
		var segment := edges[id]
		var a: Vector2 = segment.from
		var b: Vector2 = segment.to
		var n := ceili(a.distance_to(b) / SAMPLE_STEP)
		var previous := int(tails.get(segment.from_id, -1))
		for j in n:
			_previous.append(previous)
			previous = _points.size()
			_width.append(a.distance_to(b) / n)
			var p := a.lerp(b, (j + 0.5) / n)
			var key := Vector2i((p / CELL).floor())
			if not _buckets.has(key):
				_buckets[key] = []
			_buckets[key].append(_points.size())
			_available.append(_points.size())
			_points.append(p)
			_edge_id.append(id)
			_path.append(path_to[segment.from_id] + p.distance_to(a))
			_nearest.append(MAX_DISTANCE)
			var front := maxf(0.0, p.normalized().y)
			_priority.append(1.0 + (6.0 + 7.0 * front) * exp(-p.length() / 58.0))
		if segment.to_id >= 0:
			tails[segment.to_id] = previous
			_segments[segment.to_id] = Vector2i(previous - n + 1, previous)
	_before.resize(_points.size())
	_after.resize(_points.size())
	if resources != null:
		for obj in resources.get_children():
			if obj is ResourceNode and Catalog.is_site(obj.item_id):
				cover(Vector2(obj.position.x, obj.position.z))
	if props != null:
		for obj in props.find_children("*", "Node3D", true, false):
			if obj is Chest and not obj.is_starter_chest:
				cover(position_in(props, obj))


static func position_in(root: Node3D, obj: Node3D) -> Vector2:
	var at := obj.position
	var ancestor := obj.get_parent()
	while ancestor != root:
		if ancestor is Node3D:
			at = ancestor.transform * at
		ancestor = ancestor.get_parent()
	return Vector2(at.x, at.z)


# Prefer the middle of an uncovered run. A soft falloff lets a monster
# stand to the side of the route, outside its initial detection range.
func encounter_gain(p: Vector2) -> float:
	if _dirty:
		_measure_gaps()
	var cell := Vector2i((p / CELL).floor())
	var gain := 0.0
	for x in range(cell.x - 1, cell.x + 2):
		for y in range(cell.y - 1, cell.y + 2):
			var key := Vector2i(x, y)
			if not _buckets.has(key):
				continue
			for i: int in _buckets[key]:
				var d2 := _points[i].distance_squared_to(p)
				if d2 >= 400.0 or _nearest[i] <= REACH:
					continue
				var split := minf(2.0, _before[i] * _after[i] / 1800.0)
				gain = maxf(gain, (0.25 + split) * (1.0 - smoothstep(100.0, 225.0, d2)))
	return gain


func cover(p: Vector2) -> void:
	_dirty = true
	var cell := Vector2i((p / CELL).floor())
	for x in range(cell.x - 1, cell.x + 2):
		for y in range(cell.y - 1, cell.y + 2):
			var key := Vector2i(x, y)
			if _buckets.has(key):
				for i: int in _buckets[key]:
					_nearest[i] = minf(_nearest[i], _points[i].distance_to(p))


# Splitting an empty interval L+R reduces its squared length by 2LR.
# At forks, protect the longest continuation. Work is linear in sample count.
func _measure_gaps() -> void:
	_after.fill(0.0)
	for i in _points.size():
		var prev := _previous[i]
		var left := _before[prev] if prev >= 0 else 0.0
		_before[i] = left + _width[i] if _nearest[i] > REACH else 0.0
	for i in range(_points.size() - 1, -1, -1):
		if _nearest[i] <= REACH:
			_after[i] = 0.0
			continue
		_after[i] += _width[i]
		var prev := _previous[i]
		if prev >= 0:
			_after[prev] = maxf(_after[prev], _after[i])
	_dirty = false


# Randomized tournament favors large uncovered spans without setting a spacing
# rule. A failed geometric check discards only that sample, never the whole edge.
func next_anchor() -> Dictionary:
	if _available.is_empty():
		return {}
	if _dirty:
		_measure_gaps()
	var best := -1
	var high := -1.0
	for draw in 20:
		var k := _rng.randi_range(0, _available.size() - 1)
		var i := _available[k]
		var missing := maxf(0.0, _nearest[i] - REACH) / (MAX_DISTANCE - REACH)
		var split := minf(3.0, _before[i] * _after[i] / 900.0)
		var score := _priority[i] * (BASELINE + missing * missing + split) * _rng.randf_range(0.45, 1.55)
		if score > high:
			best = k
			high = score
	var index := _available[best]
	_available[best] = _available[-1]
	_available.resize(_available.size() - 1)
	return {"edge_idx": _edge_id[index], "point": _points[index], "path": _path[index]}


# Both a long approach along the lamp graph and a detour away from it count.
# Limit the effect of a winding route near the base. No hard progression gates.
func depth(p: Vector2, path_m: float) -> float:
	var r := p.length()
	var extra := clampf(path_m - r, 0.0, r * 0.6)
	return smoothstep(15.0, _radius, r + 0.3 * extra)


# Distance along the lamp graph to the next covered sample. The incoming
# edge is indexed by its child. Never jump sideways to a parallel branch.
func _along(nodes: Array[Dictionary], child: int, upstream: bool, distance: float) -> float:
	if not _segments.has(child) or distance > 48.0:
		return INF
	var span := _segments[child]
	for j in range(span.y - span.x + 1):
		var i := span.y - j if upstream else span.x + j
		if _nearest[i] <= REACH:
			return distance + _width[i] * 0.5
		distance += _width[i]
		if distance > 48.0:
			return INF
	if upstream:
		return _along(nodes, nodes[child].parent_id, true, distance)
	var nearest := INF
	for next: int in nodes[child].children:
		nearest = minf(nearest, _along(nodes, next, false, distance))
	return nearest


func lamp_links(nodes: Array[Dictionary], id: int) -> float:
	var links := _link(_along(nodes, id, true, 0.0))
	for child: int in nodes[id].children:
		links += _link(_along(nodes, child, false, 0.0))
	return links


# The near edge of a covered interval is typically ~10 m before its centre.
func _link(distance: float) -> float:
	return smoothstep(3.0, 11.0, distance) * (1.0 - smoothstep(32.0, 46.0, distance))
