# godot --headless --script res://tests/test_layer2_resources_and_progression.gd
extends SceneTree

const BiomeWorldGeneratorScript := preload("res://scripts/world/biome_world_generator.gd")
const WorldDefinitionScript := preload("res://scripts/data/world_definition.gd")
const MagicResourceArtScript := preload("res://scripts/world/magic_resource_art.gd")
const NightBatScript := preload("res://scripts/world/night_bat.gd")
const PixelIconsScript := preload("res://scripts/ui/pixel_icons.gd")

var failed := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, msg: String) -> void:
	print(("[PASS] " if ok else "[FAIL] ") + msg)
	if not ok:
		failed += 1

func run() -> void:
	_test_items_icons_meshes_and_recipes()
	_test_layer_liquid_gating()
	_test_night_bat_ink_sac_drop()
	_test_archipelago_and_forest_spawns()
	print("Summary: %d failures" % failed)
	quit(1 if failed > 0 else 0)

func _test_items_icons_meshes_and_recipes() -> void:
	for id in ["mat_ink_sac", "mat_reef_shell", "blind_juice", "armor_juice", "armor_elixir"]:
		var def = ItemDatabase.get_item(id)
		check(def != null, "ItemDatabase registers %s" % id)
		var icon := PixelIconsScript.get_icon(id)
		check(icon != null and icon.get_width() == 16, "PixelIcons builds 16x16 icon for %s" % id)
		var visual := ItemMeshBuilder.build_item_visual(id)
		check(visual != null and visual.get_child_count() > 0, "ItemMeshBuilder builds 3D visual for %s" % id)
		if visual != null:
			visual.free()

	var holder := Node3D.new()
	var wild_ink := MagicResourceArtScript.build(holder, "mat_ink_sac", false)
	var wild_reef := MagicResourceArtScript.build(holder, "mat_reef_shell", false)
	check(wild_ink != null and wild_ink.mesh != null and wild_ink.mesh.get_surface_count() > 0, "MagicResourceArt builds wild mat_ink_sac mesh")
	check(wild_reef != null and wild_reef.mesh != null and wild_reef.mesh.get_surface_count() > 0, "MagicResourceArt builds wild mat_reef_shell mesh")
	holder.free()

	var mortar_ids := {}
	for r in ItemDatabase.get_mortar_recipes():
		mortar_ids[r.id] = r
	check(mortar_ids.has("mortar_blind_juice") and mortar_ids["mortar_blind_juice"].output_id == "blind_juice", "mortar_blind_juice recipe exists")
	check(mortar_ids.has("mortar_armor_juice") and mortar_ids["mortar_armor_juice"].output_id == "armor_juice", "mortar_armor_juice recipe exists")

	var alchemy_ids := {}
	for r in ItemDatabase.get_alchemy_recipes():
		alchemy_ids[r.id] = r
	check(alchemy_ids.has("alchemy_armor_elixir") and alchemy_ids["alchemy_armor_elixir"].output_id == "armor_elixir", "alchemy_armor_elixir recipe exists")

	var blind_def = ItemDatabase.get_item("blind_juice")
	var armor_def = ItemDatabase.get_item("armor_juice")
	var elixir_def = ItemDatabase.get_item("armor_elixir")
	check(is_equal_approx(float(blind_def.effects.get("blind", 0.0)), 0.65), "blind_juice provides 65% blind")
	check(is_equal_approx(float(armor_def.effects.get("armor", 0.0)), 0.65), "armor_juice provides 65% armor")
	check(is_equal_approx(float(elixir_def.effects.get("armor", 0.0)), 1.0) and is_equal_approx(float(elixir_def.effects.get("heal_fraction", 0.0)), 0.15), "armor_elixir provides 100% armor + 15% recovery")

func _test_layer_liquid_gating() -> void:
	var l1 := ItemDatabase.get_liquid_ids_for_layer(1)
	var l2 := ItemDatabase.get_liquid_ids_for_layer(2)
	check(not l1.has("blind_juice") and not l1.has("armor_juice") and not l1.has("armor_elixir"), "layer 1 chest liquid pool excludes layer 2 blind/armor liquids")
	check(l2.has("blind_juice") and l2.has("armor_juice") and l2.has("armor_elixir"), "layer 2 chest liquid pool includes blind_juice, armor_juice, armor_elixir")

func _test_night_bat_ink_sac_drop() -> void:
	var bat := NightBatScript.new()
	bat._rng.seed = 4242
	var saw_ink := false
	var saw_gel := false
	for i in 40:
		var drop: String = bat._get_drop_item_id()
		if drop == "mat_ink_sac":
			saw_ink = true
		elif drop == "mat_gel":
			saw_gel = true
	check(saw_ink and saw_gel, "NightBat drops both mat_ink_sac and mat_gel")
	bat.free()

func _test_archipelago_and_forest_spawns() -> void:
	var arch_def = WorldDefinitionScript.create_world_b(202622)
	arch_def.size_m = 320.0
	var arch_gen := BiomeWorldGeneratorScript.new()
	arch_gen.configure(arch_def, 202622)
	var arch_root: Node3D = arch_gen._create_world_scaffold()
	root.add_child(arch_root)
	arch_gen._populate_biomes(arch_root)
	var ink_count := int(arch_gen.stats.get("ink_sacs", 0))
	var reef_count := int(arch_gen.stats.get("reef_shells", 0))
	check(ink_count > 0, "archipelago spawns mat_ink_sac clusters (got %d)" % ink_count)
	check(reef_count > 0, "archipelago spawns mat_reef_shell deposits (got %d)" % reef_count)

	var res_grp := arch_root.get_node_or_null("Resources")
	var ink_underwater := true
	var reef_on_land := true
	if res_grp != null:
		for c in res_grp.get_children():
			if c is ResourceNode:
				if c.item_id == ResourceNode.INK_SAC:
					if arch_gen.water_depth(c.position.x, c.position.z) < 1.0:
						ink_underwater = false
				elif c.item_id == ResourceNode.REEF_SHELL:
					if arch_gen.water_depth(c.position.x, c.position.z) > 0.0:
						reef_on_land = false
	check(ink_underwater, "all archipelago mat_ink_sac nodes spawn underwater (depth >= 1.0m)")
	check(reef_on_land, "all archipelago mat_reef_shell nodes spawn on dry island shore")
	arch_root.queue_free()

	var forest_def = WorldDefinitionScript.create_world_a(202611)
	forest_def.size_m = 320.0
	var forest_gen := BiomeWorldGeneratorScript.new()
	forest_gen.configure(forest_def, 202611)
	var forest_root: Node3D = forest_gen._create_world_scaffold()
	root.add_child(forest_root)
	forest_gen._populate_biomes(forest_root)
	check(int(forest_gen.stats.get("ink_sacs", 0)) == 0, "fungal forest spawns 0 mat_ink_sac nodes")
	check(int(forest_gen.stats.get("reef_shells", 0)) == 0, "fungal forest spawns 0 mat_reef_shell nodes")
	forest_root.queue_free()
