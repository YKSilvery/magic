extends RefCounted

const Chest := preload("res://scripts/world/treasure_chest.gd")
const ChestScene := preload("res://scenes/world/treasure_chest.tscn")
const Distiller := preload("res://scripts/world/derelict_distiller.gd")
const Altar := preload("res://scripts/world/experimental_altar.gd")
const MATERIALS := ["mat_parts", "mat_fiber", "mat_metal", "mat_crystal", "mat_resin", "mat_gel", "mat_moss"]
# Local to the canvas, clear of the door, workbench and the centre aisle.
const STATION := Vector3(-1.04, 0.0, -1.22)
const CHEST := Vector3(-1.47, 0.0, 3.0)
const POCKETS := [Vector2(1.15, -0.50), Vector2(-1.16, 0.06), Vector2(1.22, 0.61), Vector2(-1.12, 1.09)]

enum Site { GOLD, DISTILLER, ALTAR, SUPPLIES, EMPTY }


# Deal without replacement after placement so even a seven-tent map gets both
# kinds of equipment. A guest skips loose bodies, never a draw from this deck.
static func deal(count: int, seed_value: int) -> Array[Site]:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value ^ 0x43414d50
	var sites: Array[Site] = [Site.DISTILLER, Site.ALTAR, Site.GOLD, Site.SUPPLIES,
		Site.DISTILLER, Site.ALTAR, Site.EMPTY]
	if count < sites.size():
		sites.resize(count)
	if count >= 9 and rng.randf() < 0.35:
		sites.append(Site.GOLD)
	var extras := [Site.DISTILLER, Site.ALTAR, Site.SUPPLIES, Site.EMPTY]
	while sites.size() < count:
		sites.append(extras.pop_at(rng.randi_range(0, extras.size() - 1)))
	for i in range(sites.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var swap := sites[j]
		sites[j] = sites[i]
		sites[i] = swap
	return sites


static func furnish(tent: OldTent, site: Site, world: WorldDefinition, ground: Color,
		items: Node3D, loot_seed: int) -> void:
	match site:
		Site.GOLD:
			tent.add_to_group("gold_tents")
			_place_chest(tent, world.theme, ground)
			return
		Site.DISTILLER:
			tent.add_to_group("distiller_tents")
			Distiller.spawn(tent, STATION, 0.0)
		Site.ALTAR:
			tent.add_to_group("altar_tents")
			Altar.spawn(tent, STATION, 0.0)
		Site.EMPTY:
			return
	if items != null:
		_scatter(tent, items, world.layer, loot_seed, site == Site.SUPPLIES)


static func _place_chest(tent: OldTent, theme: String, ground: Color) -> void:
	var chest := ChestScene.instantiate() as Chest
	chest.name = "TentGoldChest"
	chest.position = CHEST
	chest.ground_tint = ground
	chest.set_world_theme(theme)
	chest.set_chest_tier(Chest.TIER_GOLDEN)
	tent.add_child(chest)


static func _scatter(tent: OldTent, items: Node3D, layer: int, seed_value: int, stocked: bool) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value ^ 0x4c4f4f54
	if not stocked and rng.randf() >= 0.55:
		return
	var pockets := POCKETS.duplicate()
	var count := rng.randi_range(2, 3) if stocked else rng.randi_range(1, 2)
	var bottle_index := rng.randi_range(0, count - 1) if stocked or rng.randf() < 0.35 else -1
	for i in count:
		var p: Vector2 = pockets.pop_at(rng.randi_range(0, pockets.size() - 1))
		p += Vector2(rng.randf_range(-0.10, 0.10), rng.randf_range(-0.12, 0.12))
		var item: ItemInstance
		if i == bottle_index:
			# Intact bottles can wait for the expedition; cracked loot has a short fuse.
			item = Chest.roll_normal_bottle(layer, rng, false)
		else:
			item = ItemInstance.new(MATERIALS[rng.randi_range(0, MATERIALS.size() - 1)])
		var body := PhysicalItem.new()
		items.add_child(body)
		body.setup_from_instance(item)
		body.add_to_group("tent_supplies")
		body.global_position = tent.to_global(Vector3(p.x, body._base_half_extents.y + 0.04, p.y))
		body.rotation.y = rng.randf_range(-PI, PI)
