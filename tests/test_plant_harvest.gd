extends SceneTree

const Icons := preload("res://scripts/ui/pixel_icons.gd")
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failures += int(not ok)

func run() -> void:
	var stage := Node3D.new()
	root.add_child(stage)
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	var player := PlayerController.new()
	var warp := WarpController.new()
	var interaction := InteractionController.new()
	for node in [stats, inv, player, warp, interaction]:
		stage.add_child(node)
	inv.setup(stats)
	player.setup(stats, inv, null)
	player.set_physics_process(false)
	interaction.setup(player, stats, inv, null, warp, null, null)
	var grass := make_plant(stage, ResourceNode.ADHESIVE_FRUIT)
	var shrub := make_plant(stage, ResourceNode.EXTENSION_LEAF)
	var drops := {}
	interaction.harvest_attack_performed.connect(func(plant, hit): drops[plant.item_id] = hit.dropped)
	attempt(interaction, grass)
	var adhesion := stats.effects.get_strength("adhesion")
	attempt(interaction, grass)
	check(grass.current_hp == grass.max_hp and drops.is_empty() and adhesion > 0.0
		and stats.effects.get_strength("adhesion") > adhesion, "Failed bare-hand grass attempts stack adhesion")
	check(InteractionResolver.resolve(grass, {"impact": 100.0}, {"ram": true}) == null, "Impact cannot bypass the cut requirement")
	inv.main_hand_item = ItemInstance.new("crude_axe")
	attempt(interaction, grass)
	check(int(drops.get(grass.item_id, 0)) in [1, 2, 3], "Axe harvests one to three adhesive fruits")
	inv.main_hand_item = null
	attempt(interaction, shrub)
	check(shrub.is_harvestable() and drops.get(shrub.item_id, -1) == 0 and player.velocity.y > 0.0, "First bare-hand hit launches the player and leaves the shrub standing without drops")
	player.reset_position(Vector3.ZERO)
	attempt(interaction, shrub)
	check(int(drops.get(shrub.item_id, 0)) in [1, 2, 3] and player.state == PlayerController.MoveState.AIRBORNE
		and player.velocity.y > 0.0, "Bare-hand shrub harvest drops leaves and launches the player")

	var tough_shrub := make_plant(stage, ResourceNode.EXTENSION_LEAF)
	var first: Dictionary = InteractionResolver.resolve(tough_shrub, {"cut": 10000.0, "impact": 10000.0})
	check(first.hit and not first.depleted and first.dropped == 0 and first.hp > 0, "An overwhelming multi-property strike still counts as one shrub hit")
	var second: Dictionary = InteractionResolver.resolve(tough_shrub, {"cut": 10000.0})
	check(second.depleted and second.dropped in [1, 2, 3], "The finishing strike releases the leaf batch once")

	for entry in [[grass.item_id, "adhesion_juice", "adhesion"], [shrub.item_id, "extension_juice", "extension"]]:
		var matching := RecipeUnlockManager.get_unlocked_mortar_recipes().filter(func(r): return r.output_id == entry[1])
		check(matching.size() == 1 and matching[0].inputs == [{"item_id": entry[0], "count": 2}]
			and matching[0].output_units == 1.0 and matching[0].requires_container,
			"Mortar converts two ingredients into one liquid unit")
		if matching.is_empty():
			continue
		var bowl := ItemInstance.new("wood_bowl")
		inv.add_instance(bowl)
		inv.add_item(entry[0], 2)
		var brew := BrewingMinigame.new()
		stage.add_child(brew)
		brew.setup(inv, null)
		brew.open_portable_panel(bowl)
		brew._selected_recipe = matching[0]
		brew._on_start_grinding()
		brew._advance_grinding((matching[0].work_required + 1.0) / brew._get_active_efficiency(), true)
		check(inv.get_item_count(entry[0]) == 0 and bowl.contents == {entry[1]: 1.0},
			"Grinding creates a contained dose from two ingredients")
		var effects := InteractionResolver.dose_effects(bowl.contents, {})
		check(is_equal_approx(float(effects.get(entry[2], 0.0)), 1.0), "Pure juice has full strength")
		for id: String in [entry[0], entry[1]]:
			var icon := Icons.get_icon(id)
			check(icon != null and icon.get_image().get_used_rect().has_area(), id + " has a visible inventory icon")
	var generator := BiomeWorldGenerator.new()
	var definition := WorldDefinition.create_world_a(779340)
	definition.size_m = 240.0
	generator.configure(definition, definition.world_seed)
	var world := generator._create_world_scaffold()
	stage.add_child(world)
	generator._populate_biomes(world)
	for plant_id in [ResourceNode.ADHESIVE_FRUIT, ResourceNode.EXTENSION_LEAF]:
		var plants := world.get_node("Resources").get_children().filter(
			func(node): return node is ResourceNode and node.item_id == plant_id)
		check(not plants.is_empty(), plant_id + " spawns in the generated forest")
	stage.free()
	quit(int(failures > 0))

func make_plant(parent: Node3D, id: String) -> ResourceNode:
	var plant := ResourceNode.new()
	plant.item_id = id
	plant.position = Vector3(0.5, 0.0, 0.0)
	parent.add_child(plant)
	return plant

func attempt(interaction: InteractionController, plant: ResourceNode) -> void:
	interaction._harvest_cooldown = 0.0
	interaction._on_interact_target_reached(plant)
