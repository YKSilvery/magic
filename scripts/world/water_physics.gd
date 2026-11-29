extends RefCounted

# A completely submerged body displaces one volume of water. Density is
# relative to water (mass in kg divided by displaced volume in litres).
static func submerged_fraction(surface_y: float, bottom_y: float, height: float) -> float:
	return clampf((surface_y - bottom_y) / maxf(height, 0.001), 0.0, 1.0)

static func buoyancy(gravity: float, immersion: float, relative_density: float) -> float:
	return gravity * immersion / maxf(relative_density, 0.01)

static func vertical_damping(speed_y: float, immersion: float, delta: float, ascending_jump := false) -> float:
	var drag := 1.25 if ascending_jump else 2.35 + 3.5 * maxf(-speed_y - 0.6, 0.0)
	return exp(-drag * immersion * delta)

static func horizontal_damping(immersion: float, delta: float) -> float:
	return exp(-1.65 * immersion * delta)
