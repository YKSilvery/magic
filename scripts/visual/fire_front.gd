extends RefCounted

# Keep the contour and clock in terrain_turf.gdshader in step with these functions.
const DURATION := 2.0
const CONTOUR_SEGMENTS := 96

static func spread(t: float) -> float:
	return 1.0 - 0.90 * pow(1.0 - clampf(t, 0.0, 1.0), 2.0)

static func edge(angle: float, center: Vector3) -> float:
	var phase := center.x * 0.47 + center.z * 0.31
	return 0.84 + 0.085 * sin(3.0 * angle + phase) + 0.05 * sin(7.0 * angle - phase) + 0.025 * cos(11.0 * angle + phase)

static func arrival(distance_ratio: float) -> float:
	return 1.0 - sqrt(clampf((1.0 - distance_ratio) / 0.90, 0.0, 1.0))


# The contour scales uniformly with spread, so measure a unit contour once per fire.
static func contour_lengths(center: Vector3) -> PackedFloat32Array:
	var lengths := PackedFloat32Array()
	lengths.resize(CONTOUR_SEGMENTS + 1)
	var previous := Vector2(edge(0.0, center), 0.0)
	for i in range(1, lengths.size()):
		var angle := float(i) * TAU / CONTOUR_SEGMENTS
		var point := Vector2.from_angle(angle) * edge(angle, center)
		lengths[i] = lengths[i - 1] + previous.distance_to(point)
		previous = point
	return lengths

static func contour_angle(lengths: PackedFloat32Array, fraction: float) -> float:
	var distance := fraction * lengths[CONTOUR_SEGMENTS]
	var end := clampi(lengths.bsearch(distance), 1, CONTOUR_SEGMENTS)
	var offset := inverse_lerp(lengths[end - 1], lengths[end], distance)
	return (float(end - 1) + offset) * TAU / CONTOUR_SEGMENTS
