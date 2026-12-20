extends RefCounted
## Shared by the generator and the headless survey. Categories describe physical
## content, never a chance of player interest. Unknown content cannot fill a gap.
const FAMILY := {
	"mat_gravity_stone": "mineral", "mat_purification_leaf": "plant",
	"mat_wood": "basic", "mat_moss": "basic", "mat_gel": "basic",
	"mat_fiber": "basic", "mat_resin": "basic",
	"mat_crystal": "mineral", "mat_metal": "mineral",
	"mat_adhesive_fruit": "plant", "mat_extension_leaf": "plant", "mat_bubble_fruit": "plant",
	"mat_flame_petal": "special", "mat_parts": "special", "mat_night_frost_fruit": "night",
	"spring": "spring", "chest": "cache", "cache_lamp": "cache", "AncientPatroller": "ruin", "CrystalFloatstone": "ruin",
	"GiantBeetle": "wildlife", "GiantFrog": "wildlife", "BubbleFlower": "wildlife",
	"GiantSporeFlower": "elite", "GiantFlameFlower": "elite",
	"TigerBeetle": "elite", "RhinoBeetle": "elite", "AncientLaserPillar": "ruin",
}


static func is_site(kind: String) -> bool:
	return FAMILY.get(kind, "") not in ["", "basic", "night"]


# Relative weights at depth 0 and 1. Separate site roles keep the main road
# useful and leave higher concentrations of special materials off the road.
const ROAD := {
	"mat_crystal": Vector2(44, 21), "mat_metal": Vector2(31, 34),
	"mat_fiber": Vector2(17, 14), "mat_parts": Vector2(8, 31),
}
const DETOUR := {
	"mat_crystal": Vector2(42, 14), "mat_metal": Vector2(31, 22),
	"mat_parts": Vector2(13, 30), "mat_flame_petal": Vector2(9, 19),
	"mat_night_frost_fruit": Vector2(5, 15),
}


static func choose(depth: float, detour: bool, local_crop: String, rng: RandomNumberGenerator) -> String:
	var table := DETOUR if detour else ROAD
	# The tables each sum to 100 at both endpoints. Local crops add weight
	# only where the biome supports them.
	var local_weight := 42.0 if not local_crop.is_empty() else 0.0
	var roll := rng.randf() * (100.0 + local_weight)
	if roll < local_weight:
		return local_crop
	roll -= local_weight
	for kind: String in table:
		var w: Vector2 = table[kind]
		roll -= lerpf(w.x, w.y, depth)
		if roll <= 0.0:
			return kind
	return "mat_parts"
