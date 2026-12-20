extends RefCounted
## Chest samples are rolled as concentrations, independent of the recipe and debug catalogs.
const Mix := preload("res://scripts/data/mixture.gd")
# Preserve the approximate mass per unit of the old randomly blended loot.
const MASS_PER_UNIT := 0.32

# Relative weights. Every starter works with the basic bolt and has a craftable
# source for its defining effect. Wild loot can also be useful for drinking.
const STARTER := {"damage_strength": 35, "burning": 25, "frost": 25, "adhesion": 15}
const WILD := {
	"damage_strength": 22, "burning": 14, "frost": 14, "adhesion": 10,
	"gravity": 6, "blind": 6, "agility": 10, "heal_fraction": 12, "armor": 6,
}
const SPECIAL := ["gust", "brittle", "homing", "shock"]
const ISLANDS := {
	"damage_strength": 20, "burning": 12, "frost": 12, "adhesion": 8,
	"gravity": 6, "blind": 12, "agility": 8, "heal_fraction": 10, "armor": 12,
}

# Per-unit percentage bands. Recovery is measured against full body mass.
# Burning is kept above the 50% splash threshold even after rounding.
const PRIMARY := {
	"damage_strength": Vector2i(40, 60), "burning": Vector2i(51, 75),
	"frost": Vector2i(45, 70), "adhesion": Vector2i(55, 85),
	"gravity": Vector2i(55, 85), "blind": Vector2i(50, 75),
	"agility": Vector2i(40, 65), "heal_fraction": Vector2i(14, 26),
	"armor": Vector2i(45, 70),
	"gust": Vector2i(55, 85), "brittle": Vector2i(50, 75),
	"homing": Vector2i(50, 80), "shock": Vector2i(50, 75),
}
# Each list is mutually compatible, including when two accents are drawn.
# Keep beneficial effects off hostile targets, and wet/frost away from fire.
const PARTNERS := {
	"damage_strength": ["adhesion", "extension", "wet"],
	"burning": ["damage_strength", "flammable", "extension"],
	"frost": ["damage_strength", "wet", "adhesion", "extension"],
	"adhesion": ["damage_strength", "wet", "extension"],
	"gravity": ["damage_strength", "adhesion", "extension"],
	"blind": ["damage_strength", "adhesion", "extension"],
	"agility": ["heal_fraction", "armor"],
	"heal_fraction": ["agility", "armor"],
	"armor": ["agility", "heal_fraction"],
	"shock": ["damage_strength", "wet", "extension"],
	"gust": ["damage_strength", "extension", "adhesion"],
	"brittle": ["damage_strength", "extension", "adhesion"],
	"homing": ["damage_strength", "adhesion", "extension"],
}


static func _primary(layer: int, starter: bool, mixed: bool, rng: RandomNumberGenerator) -> String:
	# Keep special functions strong enough to notice, paired with a usable payload.
	if mixed and not starter and rng.randf() < (0.18 if layer >= 2 else 0.12):
		return SPECIAL[rng.randi_range(0, SPECIAL.size() - 1)]
	var weights := STARTER if starter else (ISLANDS if layer >= 2 else WILD)
	return weights.keys()[rng.rand_weighted(PackedFloat32Array(weights.values()))]


static func roll(layer: int, starter: bool, rng: RandomNumberGenerator) -> Dictionary:
	var variety := rng.randf()
	var pure := not starter and variety < 0.30
	var main := _primary(layer, starter, not pure, rng)
	var band: Vector2i = PRIMARY[main]
	var strength := rng.randi_range(band.x, band.y)
	var effects := {main: strength / 100.0}
	if pure:
		return effects

	var partners: Array = PARTNERS[main].duplicate()
	if not starter and main in ["damage_strength", "burning", "frost", "adhesion"]:
		partners.append_array(["gravity", "blind"])
	var needs_hit := main in SPECIAL or (starter and main == "adhesion")
	var accents := 2 if variety >= (0.80 if starter else 0.90) else 1
	for i in accents:
		var index := partners.find("damage_strength") if needs_hit and i == 0 else rng.randi_range(0, partners.size() - 1)
		var id: String = partners.pop_at(index)
		var amount := rng.randi_range(25, 38) if i == 0 else rng.randi_range(15, 24)
		if id == "heal_fraction":
			amount = rng.randi_range(8, 12)
		elif main == "heal_fraction":
			amount = rng.randi_range(10, strength - 1)
		elif main == "burning" and id == "damage_strength" and not starter and i == 0 and rng.randf() < 0.40:
			# Occasional explosive throwable, without turning every fire bottle into one.
			amount = 50
		effects[id] = amount / 100.0
	return effects


static func fill(bottle: ItemInstance, units: float, layer: int, starter: bool, rng: RandomNumberGenerator) -> void:
	bottle.add_mixture(Mix.solution(roll(layer, starter, rng), units, MASS_PER_UNIT))
