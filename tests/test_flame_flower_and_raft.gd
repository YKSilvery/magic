extends SceneTree

const ItemMeshBuilderScript := preload("res://scripts/visual/item_mesh_builder.gd")
const MagicResourceArtScript := preload("res://scripts/world/magic_resource_art.gd")
const PixelIconsScript := preload("res://scripts/ui/pixel_icons.gd")
const PlayerControllerScript := preload("res://scripts/player/player_controller.gd")

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	if ok:
		print("[PASS] %s" % label)
	else:
		failures += 1
		push_error("[FAIL] %s" % label)

func _test_flame_flower_items_and_recipes() -> void:
	ItemDatabase.ensure_init()

	var petal := ItemDatabase.get_item("mat_flame_petal")
	check(petal != null and petal.display_name == "火焰花瓣" and petal.category == "material"
		and is_equal_approx(petal.mass_kg, 0.25) and is_equal_approx(petal.volume_units, 0.4)
		and petal.max_stack == 20,
		"mat_flame_petal registered with expected metadata")

	var juice := ItemDatabase.get_item("burning_juice")
	check(juice != null and juice.display_name == "燃烧汁液" and juice.category == "consumable"
		and juice.is_liquid and juice.is_consumable
		and is_equal_approx(float(juice.effects.get("burning", 0.0)), 0.50),
		"burning_juice registered as liquid consumable with 50% burning")

	var mortar_recipe := ItemDatabase.get_recipe("mortar_burning_juice")
	check(not mortar_recipe.is_empty()
		and String(mortar_recipe.get("output_id", "")) == "burning_juice"
		and is_equal_approx(float(mortar_recipe.get("output_units", 0.0)), 1.0)
		and int(mortar_recipe.get("layer", 0)) == 1
		and String(mortar_recipe.get("grade", "")) == "normal"
		and mortar_recipe.get("inputs", []).size() == 1
		and String(mortar_recipe["inputs"][0].get("item_id", "")) == "mat_flame_petal"
		and int(mortar_recipe["inputs"][0].get("count", 0)) == 1,
		"mortar_burning_juice recipe exists for Layer 1 normal mortar/bowl/alchemy")
	RecipeUnlockManager.reset_defaults()
	var unlocked_mortar := RecipeUnlockManager.get_unlocked_mortar_recipes().filter(func(r): return String(r.get("id", "")) == "mortar_burning_juice")
	check(unlocked_mortar.size() == 1, "mortar_burning_juice is unlocked on Layer 1")

	# Verify seed description update (5-10 minutes)
	var pseed := ItemDatabase.get_item("perfect_seed")
	var tseed := ItemDatabase.get_item("thorn_seed")
	check(pseed != null and pseed.description.contains("5–10 分钟") and not pseed.description.contains("10–15 分钟"),
		"perfect_seed description updated to 5-10 minutes")
	check(tseed != null and tseed.description.contains("5–10 分钟") and not tseed.description.contains("10–15 分钟"),
		"thorn_seed description updated to 5-10 minutes")

	# Verify 3D visuals and icons exist
	var wild_root := Node3D.new()
	var wild_mesh := MagicResourceArtScript.build(wild_root, "mat_flame_petal", false)
	var picked_vis := ItemMeshBuilderScript.build_item_visual("mat_flame_petal")
	var juice_vis := ItemMeshBuilderScript.build_item_visual("burning_juice")
	var raft_vis := ItemMeshBuilderScript.build_item_visual("float_raft")
	check(wild_mesh != null and wild_mesh.mesh != null and wild_mesh.mesh.get_surface_count() > 0,
		"Wild 火焰花 3D mesh builds cleanly")
	check(picked_vis.get_child_count() > 0 and juice_vis.get_child_count() > 0 and raft_vis.get_child_count() > 0,
		"3D item meshes build for mat_flame_petal, burning_juice, and float_raft")
	check(PixelIconsScript.get_icon("mat_flame_petal") != null
		and PixelIconsScript.get_icon("burning_juice") != null
		and PixelIconsScript.get_icon("float_raft") != null,
		"Pixel icons exist for mat_flame_petal, burning_juice, and float_raft")
	wild_root.free()
	picked_vis.free()
	juice_vis.free()
	raft_vis.free()

func _test_flame_flower_spawning() -> void:
	var seeds := [779340, 905217]
	for is_a in [true, false]:
		var world_tag := "world_a" if is_a else "world_b"
		var all_ok := true
		for s in seeds:
			var def := WorldDefinition.create_world_a(s) if is_a else WorldDefinition.create_world_b(s)
			var gen := BiomeWorldGenerator.new()
			gen.configure(def, s)
			var world := gen._create_world_scaffold()
			root.add_child(world)
			gen._populate_biomes(world)

			var flame_count := 0
			var gel_count := 0
			var ext_count := 0
			var wet_flame := 0
			for child in world.get_node("Resources").get_children():
				if not (child is ResourceNode):
					continue
				if child.item_id == "mat_flame_petal":
					flame_count += 1
					if gen.water_depth(child.position.x, child.position.z) > 0.0:
						wet_flame += 1
					var responses: Dictionary = child.get_interaction_responses({})
					if not responses.has("impact"):
						all_ok = false
						push_error("%s flame flower not harvestable by hand" % world_tag)
				elif child.item_id == "mat_gel":
					gel_count += 1
				elif child.item_id == "mat_extension_leaf":
					ext_count += 1

			print("  %s seed=%d: flame_flowers=%d (gel=%d, ext=%d)" % [world_tag, s, flame_count, gel_count, ext_count])
			if flame_count < 8 or flame_count > 26 or wet_flame > 0:
				all_ok = false
				push_error("%s seed=%d unexpected flame flower count=%d wet=%d" % [world_tag, s, flame_count, wet_flame])
			if flame_count >= gel_count:
				all_ok = false
				push_error("%s seed=%d flame_flowers=%d should be rarer than mat_gel=%d" % [world_tag, s, flame_count, gel_count])
			world.free()
		check(all_ok, "%s spawns moderately rare dry-land 火焰花 harvestable by hand/tool" % world_tag)

func _test_float_raft_recipe_and_passives() -> void:
	var raft_def := ItemDatabase.get_item("float_raft")
	check(raft_def != null and raft_def.display_name == "浮筏" and raft_def.category == "tool"
		and raft_def.layer == 1 and is_equal_approx(raft_def.mass_kg, 1.4)
		and is_equal_approx(raft_def.displacement_liters, 4.0) and raft_def.max_stack == 1,
		"float_raft item definition registered correctly")

	var craft_recipe := ItemDatabase.get_recipe("craft_float_raft")
	var inputs: Array = craft_recipe.get("inputs", [])
	var req_map := {}
	for entry in inputs:
		req_map[String(entry.get("item_id", ""))] = int(entry.get("count", 0))
	check(not craft_recipe.is_empty()
		and String(craft_recipe.get("output_id", "")) == "float_raft"
		and bool(craft_recipe.get("requires_workbench", false))
		and int(craft_recipe.get("station_tier", 0)) == 1
		and int(craft_recipe.get("layer", 0)) == 1
		and String(craft_recipe.get("grade", "")) == "normal"
		and int(req_map.get("mat_float_sac", 0)) == 2
		and int(req_map.get("mat_wood", 0)) == 3
		and int(req_map.get("mat_fiber", 0)) == 1,
		"craft_float_raft recipe registered at simple_workbench (tier 1, layer 1) with 2x mat_float_sac + 3x mat_wood + 1x mat_fiber")

	RecipeUnlockManager.reset_defaults()
	var unlocked_craft := RecipeUnlockManager.get_unlocked_craft_recipes().filter(func(r): return String(r.get("id", "")) == "craft_float_raft")
	check(unlocked_craft.size() == 1, "craft_float_raft is unlocked on Layer 1")

	# Test consuming recipe inputs and adding float_raft into inventory
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	inv.add_item("mat_float_sac", 2)
	inv.add_item("mat_wood", 3)
	inv.add_item("mat_fiber", 1)
	var has_all := true
	for entry in inputs:
		if inv.get_item_count(String(entry["item_id"])) < int(entry["count"]):
			has_all = false
	check(has_all, "Inventory satisfies all craft_float_raft inputs")
	for entry in inputs:
		inv.consume_item(String(entry["item_id"]), int(entry["count"]))
	inv.add_item("float_raft", 1)
	check(inv.has_float_raft() and inv.get_float_raft_count() == 1,
		"float_raft added to inventory after consuming inputs")

	# Test water effective mass reduction with heavy load
	inv.reset()
	inv.add_item("mat_metal", 20) # 20 * 1.3 = 26.0 kg
	var mass_before := inv.get_water_effective_mass()
	var density_before := stats.get_relative_water_density(mass_before)
	check(density_before >= 1.0, "Heavy 26 kg load sinks without float_raft (density=%.2f)" % density_before)

	inv.add_item("float_raft", 1) # +1.4 kg total, -28.0 kg water offset -> 0.0 kg effective water mass
	var mass_after := inv.get_water_effective_mass()
	var density_after := stats.get_relative_water_density(mass_after)
	check(mass_after < mass_before - 20.0 and density_after < 1.0,
		"Carrying float_raft cuts water effective mass (%.1f -> %.1f kg) and restores buoyancy (density=%.2f)" % [mass_before, mass_after, density_after])

	# Verify non-stacking water speed multiplier
	check(is_equal_approx(inv.get_water_surface_speed_mult(), Inventory.FLOAT_RAFT_WATER_SPEED_MULT),
		"Single float_raft gives %.2fx water surface speed multiplier" % Inventory.FLOAT_RAFT_WATER_SPEED_MULT)
	inv.add_item("float_raft", 1)
	check(is_equal_approx(inv.get_water_surface_speed_mult(), Inventory.FLOAT_RAFT_WATER_SPEED_MULT),
		"Multiple float_rafts do not stack water surface speed multiplier")

	# Verify PlayerController dry land speed is NOT boosted, while water surface speed IS boosted
	var player := CharacterBody3D.new()
	player.set_script(PlayerControllerScript)
	player.slime_stats = stats
	player.inventory = inv

	inv.reset()
	player._immersion = 0.0
	player._surface_float = false
	player._update_water_density()
	var dry_no_raft: float = player.get_navigation_move_speed()

	player._immersion = 0.65
	player._surface_float = true
	var water_no_raft: float = player.get_navigation_move_speed()

	inv.add_item("float_raft", 1)
	player._update_water_density()
	player._immersion = 0.0
	player._surface_float = false
	var dry_with_raft: float = player.get_navigation_move_speed()

	player._immersion = 0.65
	player._surface_float = true
	var water_with_raft: float = player.get_navigation_move_speed()

	check(dry_with_raft <= dry_no_raft + 0.0001,
		"float_raft does NOT boost dry land speed (%.3f vs %.3f)" % [dry_with_raft, dry_no_raft])
	check(water_with_raft > water_no_raft * 1.45,
		"float_raft boosts water surface speed substantially (%.3f vs %.3f, ratio=%.2fx)" % [
			water_with_raft, water_no_raft, water_with_raft / maxf(0.001, water_no_raft)])

	player.free()
	inv.free()
	stats.free()

func _test_world_b_palette_matches_world_a() -> void:
	var wa := WorldDefinition.create_world_a(779340)
	var wb := WorldDefinition.create_world_b(779340)
	check(wb.ground_color == wa.ground_color
		and wb.accent_color == wa.accent_color
		and wb.rock_color == wa.rock_color
		and wb.sky_color == wa.sky_color
		and wb.sun_color == wa.sun_color
		and is_equal_approx(wb.sun_energy, wa.sun_energy)
		and wb.shadow_dark_color == wa.shadow_dark_color
		and wb.shadow_light_color == wa.shadow_light_color,
		"WorldDefinition.create_world_b() reuses World A daytime colors and sun energy")

func run() -> void:
	_test_flame_flower_items_and_recipes()
	_test_flame_flower_spawning()
	_test_float_raft_recipe_and_passives()
	_test_world_b_palette_matches_world_a()
	print("Done: failures=%d" % failures)
	quit(int(failures > 0))
