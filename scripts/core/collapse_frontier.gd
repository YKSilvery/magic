extends RefCounted

# Gameplay counterpart of collapse_ring.gdshaderinc. Only objects in the narrow
# border band need the Voronoi / shard tests. Positions are world XZ in metres.
static func is_collapsed(at: Vector2, center: Vector2, radius: float, time: float) -> bool:
	var gap := radius - at.distance_to(center)
	if radius <= 0.05 or gap < -2.0:
		return gap <= 0.0
	if gap > 4.5:
		return false
	var drift := Vector2(0.035, -0.025) * time
	gap += (_voronoi(at * 0.42 + Vector2(3.1, 7.4) + drift * 0.5) - 0.44) * 1.35
	gap += (_voronoi(at * 1.15 - Vector2(11.2, 5.8) - drift) - 0.44) * 0.50
	gap += (_voronoi(at * 2.45 + Vector2(27.3, 19.6)) - 0.44) * 0.22
	if gap <= 0.0 or radius <= 0.9:
		return gap <= 0.0
	return _in_shard(at, gap, 0.36, 0.22, 3.35, 0.56, 0.28, 0.62, Vector2(5.7, 13.2)) \
		or _in_shard(at, gap, 0.68, 0.14, 2.05, 0.48, 0.16, 0.34, Vector2(31.4, 9.8))

static func _cell_bits(p: Vector2) -> int:
	var cell := Vector2i((p * 32.0 + Vector2.ONE * 0.5).floor())
	var h := ((cell.x * 1597334673) ^ (cell.y * 3812015801)) & 0xffffffff
	h = ((h ^ (h >> 16)) * 2246822519) & 0xffffffff
	return h ^ (h >> 13)

static func _hash21(p: Vector2) -> float:
	return float(_cell_bits(p) & 65535) / 65536.0

static func _hash22(p: Vector2) -> Vector2:
	var h := _cell_bits(p)
	return Vector2(h & 65535, h >> 16) / 65536.0

static func _voronoi(p: Vector2) -> float:
	var cell := p.floor()
	var offset := p - cell
	var nearest := INF
	for j in range(-1, 2):
		for i in range(-1, 2):
			var neighbor := Vector2(i, j)
			var site := _hash22(cell + neighbor) * 0.78 + Vector2.ONE * 0.11
			var rel := (neighbor + site - offset).abs()
			nearest = minf(nearest, lerpf(rel.length(), maxf(rel.x, rel.y), 0.42))
	return nearest

static func _in_shard(at: Vector2, gap: float, scale: float, band_start: float, band_end: float,
		chance: float, min_radius: float, max_radius: float, salt: Vector2) -> bool:
	if gap < band_start - 0.5 or gap > band_end:
		return false
	var growth := 1.0 - clampf((gap - band_start) / (band_end - band_start), 0.0, 1.0)
	var p := at * scale + salt
	var origin := p.floor()
	var offset := p - origin
	for j in range(-1, 2):
		for i in range(-1, 2):
			var neighbor := Vector2(i, j)
			var cell := origin + neighbor
			if _hash21(cell + salt * 1.7) > chance:
				continue
			var radius := lerpf(min_radius, max_radius, _hash21(cell + Vector2(71.9, 13.7))) * growth
			if radius < 0.11:
				continue
			var site := _hash22(cell + salt * 3.1) * 0.64 + Vector2.ONE * 0.18
			var rel := neighbor + site - offset
			var rotation := _hash21(cell + Vector2(19.3, 47.1)) * TAU
			var phase := fposmod((rel.angle() + rotation) * 0.7957747, 1.0)
			var facet := 0.84 + 0.48 * absf(phase - 0.5)
			var d := lerpf(rel.length(), maxf(absf(rel.x), absf(rel.y)), 0.35)
			if d * facet / scale <= radius:
				return true
	return false
