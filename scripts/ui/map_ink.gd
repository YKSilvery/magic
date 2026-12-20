extends RefCounted

# Local field notes use world XZ, independent of fog, viewport and navigation.
const COLORS := [Color("#ffdc62"), Color("#ff8077"), Color("#69e5ef"), Color("#fff8de")]
const LIMIT := 8192
const UNDO_LIMIT := 24

class Stroke:
	var color: int
	var points := PackedVector2Array()
	func _init(index: int) -> void:
		color = index

var strokes: Array[Stroke] = []
var _history: Array[Array] = []
var _count := 0
var _current: Stroke
var _erasing := false
var _erased := false

func reset() -> void:
	end()
	strokes.clear()
	_history.clear()
	_count = 0

func full() -> bool:
	return _count >= LIMIT

func stamp(color: int, points: PackedVector2Array) -> bool:
	# One editable pen stroke. Reopening a record restores an erased mark, but
	# never stacks copies (saved notes round each coordinate to centimetres).
	for stroke in strokes:
		if stroke.color != color or stroke.points.size() != points.size():
			continue
		var matches := true
		for i in points.size():
			if stroke.points[i].distance_to(points[i]) > 0.01:
				matches = false
				break
		if matches:
			return true
	if _count + points.size() > LIMIT:
		return false
	begin(color, false)
	for point in points:
		sample(point, 0.0)
	end()
	return true

func can_undo() -> bool:
	return not _history.is_empty()

func _remember() -> void:
	# Finished strokes are immutable, so edits share point buffers across undo steps.
	_history.append(strokes.duplicate())
	if _history.size() > UNDO_LIMIT:
		_history.pop_front()

func undo() -> void:
	end()
	if can_undo():
		strokes.assign(_history.pop_back())
		_count = 0
		for stroke in strokes:
			_count += stroke.points.size()

func begin(color: int, erase: bool) -> void:
	end()
	_erasing = erase
	if not erase and not full():
		_remember()
		_current = Stroke.new(color)
		strokes.append(_current)

func end() -> void:
	_current = null
	_erasing = false
	_erased = false

func active() -> bool:
	return _current != null or _erasing

func sample(point: Vector2, units_per_pixel: float) -> void:
	if _erasing:
		for i in range(strokes.size() - 1, -1, -1):
			if _hits(strokes[i].points, point, 8.0 * units_per_pixel):
				if not _erased:
					_remember()
					_erased = true
				_count -= strokes[i].points.size()
				strokes.remove_at(i)
				break
	elif _current != null and not full():
		var points := _current.points
		if points.is_empty() or point.distance_to(points[-1]) >= 1.6 * units_per_pixel:
			points.append(point)
			_count += 1

static func _hits(points: PackedVector2Array, at: Vector2, radius: float) -> bool:
	if points.size() == 1:
		return points[0].distance_to(at) <= radius
	for i in range(1, points.size()):
		var closest := Geometry2D.get_closest_point_to_segment(at, points[i-1], points[i])
		if at.distance_to(closest) <= radius:
			return true
	return false

# Compact JSON-safe rows: palette index followed by X,Z pairs in centimetres.
func serialize() -> Array:
	var rows := []
	for stroke in strokes:
		var row := [stroke.color]
		for point in stroke.points:
			row.append(roundi(point.x * 100.0))
			row.append(roundi(point.y * 100.0))
		rows.append(row)
	return rows

func restore(rows: Variant, radius: float) -> void:
	reset()
	if not rows is Array:
		return
	for row in rows:
		if not row is Array or row.size() < 3 or row.size() % 2 == 0:
			continue
		if row.size() > 1 + (LIMIT - _count) * 2:
			break
		if not row.all(func(v): return (v is float or v is int) and is_finite(v)):
			continue
		if row[0] < 0 or row[0] >= COLORS.size():
			continue
		var stroke := Stroke.new(int(row[0]))
		for i in range(1, row.size(), 2):
			var point := Vector2(row[i], row[i + 1]) / 100.0
			if not point.is_finite() or point.length() > radius + 0.01:
				stroke.points.clear()
				break
			stroke.points.append(point)
		if not stroke.points.is_empty():
			strokes.append(stroke)
			_count += stroke.points.size()
