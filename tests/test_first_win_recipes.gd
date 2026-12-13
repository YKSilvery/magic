extends SceneTree

const Floatstone = preload("res://scripts/world/crystal_floatstone.gd")
const Patroller = preload("res://scripts/world/ancient_patroller.gd")
var failures := 0
var wins: Array[String] = []

class Loot extends Node:
	var drops: Array[String] = []
	func spawn_burst_loot(id: String, count: int, _pos: Vector3) -> void:
		for i in count:
			drops.append(id)

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1

func run() -> void:
	RecipeUnlockManager.reset_defaults()
	var manager := RecipeUnlockManager.new()
	root.add_child(manager)
	var banner := RecipeUnlockBanner.new()
	root.add_child(banner)
	manager.first_win.connect(func(enemy: String, ids: Array[String]):
		wins.append(enemy)
		banner.show_first_win(enemy, ids)
	)
	var loot := Loot.new()
	root.add_child(loot)
	loot.add_to_group("world_loot_spawners")
	check(RecipeUnlockManager.research_choices("mat_wood").is_empty(), "First layer cannot research around mechanical processing")
	check(RecipeUnlockManager.is_unlocked("craft_advanced_platform"), "Production is independent of combat")
	for type in [GiantSporeFlower, Floatstone, Patroller]:
		for i in 2:
			var actor: Node3D = type.new()
			root.add_child(actor)
			if actor is GiantSporeFlower:
				actor.setup(Vector3.ZERO)
			else:
				actor.setup()
			InteractionResolver.resolve(actor, {"damage_strength": 10.0}, {"source": "test", "direct": true})
			if type == Floatstone and i == 0:
				check(loot.drops.count("mat_ancient_core") == 1, "First floatstone supplies one core")
	check(wins == ["giant_spore_flower", "crystal_floatstone", "ancient_patroller"], "Two kills per species trigger only three notices")
	check(banner.visible and "精制镐子" in banner._title_lbl.text and "精制斧头" in banner._title_lbl.text, "One notice names both tools")
	check(not loot.drops.has("recipe_scroll"), "No physical scroll")
	for id in ["craft_refined_pick", "craft_refined_axe", "mortar_spore_toxin", "craft_mod_spore_scatter", "craft_distiller"]:
		check(RecipeUnlockManager.is_unlocked(id), "Automatically learned " + id)
	RecipeUnlockManager.enter_layer(2)
	check(not RecipeUnlockManager.claim_first_win("ancient_patroller"), "Layer transfer retains victories")
	RecipeUnlockManager.reset_defaults()
	check(not RecipeUnlockManager.is_unlocked("mortar_spore_toxin") and RecipeUnlockManager.first_win_ids().is_empty(), "New run resets victories and recipes")
	RecipeUnlockManager.enter_layer(2)
	check("craft_refined_pick" in RecipeUnlockManager.research_choices("mat_wood"), "Next layer permits catch-up research")
	await process_frame
	quit(int(failures > 0))
