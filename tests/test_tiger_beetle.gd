extends SceneTree

const Tiger := preload("res://scripts/world/tiger_beetle.gd")
const Fixtures := preload("res://tests/test_giant_beetle.gd")
const Icons := preload("res://scripts/ui/pixel_icons.gd")
const DebugSpawn := preload("res://scripts/world/debug_spawn.gd")
var failed := false

func check(ok: bool, label: String) -> void:
	failed = failed or not ok
	print("PASS " if ok else "FAIL ", label)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	RecipeUnlockManager.reset_defaults()
	var arena := Node3D.new()
	root.add_child(arena)
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(50, 1, 50)
	shape.shape = box
	shape.position.y = -0.5
	floor_body.add_child(shape)
	arena.add_child(floor_body)
	var player := Fixtures.DummyPlayer.new()
	arena.add_child(player)
	var water := Fixtures.WaterWorldStub.new()
	water.water_min_x = 14.0
	arena.add_child(water)
	water.add_to_group("world_controller")
	for scenario in ["hit", "retreat", "dodge", "shore"]:
		var bug := Tiger.new()
		arena.add_child(bug)
		bug.setup()
		player.hits = 0
		player.position = Vector3(8, 0, 0)
		for i in 120:
			await physics_frame
			if bug.mode == Tiger.Mode.CHASE:
				break
		await physics_frame
		var initial := bug.velocity.x
		check(bug.mode == Tiger.Mode.STRIKE and initial > 0, scenario + " rushes immediately")
		for i in 18:
			await physics_frame
		check(bug.velocity.x > initial + 2.0, scenario + " builds speed")
		if scenario == "dodge":
			player.position.z += 2.5
		if scenario == "shore":
			water.water_min_x = 5.0
		for i in 105:
			if scenario == "retreat" and player.position.x < 12.0:
				player.position.x += 0.08
			await physics_frame
			if bug.mode == Tiger.Mode.RECOVERY:
				break
		check(bug.mode == Tiger.Mode.RECOVERY, scenario + " recovery")
		if scenario in ["hit", "retreat"]:
			check(player.hits == 1 and player.last_impulse.x > 6 and player.last_impulse.y > 3, "One hit and directional launch")
		else:
			check(player.hits == 0, scenario + " avoids damage")
		if scenario == "shore":
			check(bug.position.x < 5, "Stops before water")
		if scenario == "dodge":
			check(bug.position.x > 8.0 and absf(bug.position.z) < 0.2, "Miss follows locked line")
			var brake_x := bug.position.x
			var peak := bug.velocity.x
			for i in 8:
				await physics_frame
			check(bug.position.x > brake_x + 0.5 and bug.velocity.x > 0 and bug.velocity.x < peak, "Slides forward while braking")
		if scenario in ["hit", "dodge"]:
			for i in 35:
				if absf(bug.velocity.x) < 0.01:
					break
				await physics_frame
			var stopped := bug.position
			var rest := 0
			while bug.mode == Tiger.Mode.RECOVERY and rest < 70:
				await physics_frame
				rest += 1
			var expected := 57 if scenario == "hit" else 39
			check(abs(rest - expected) <= 2 and stopped.distance_to(bug.position) < 0.05, scenario + " stationary rest after braking")
		if scenario == "dodge":
			var before := bug.position.distance_to(player.position)
			for i in 60:
				await physics_frame
			var travelled := before - bug.position.distance_to(player.position)
			check(bug.mode == Tiger.Mode.CHASE and travelled > 1.7 and travelled < 2.2 and player.hits == 0, "Crawls toward player during cooldown")
			for i in 70:
				await physics_frame
				if player.hits > 0:
					break
			check(player.hits == 1 and player.last_impulse.x < 0 and player.last_impulse.z > 0, "Turns and charges again after missing")
		bug.free()
	var spy := Fixtures.LootSpy.new()
	arena.add_child(spy)
	spy.add_to_group("world_loot_spawners")
	var recipe := ItemDatabase.get_recipe("craft_mod_tiger_accel")
	check(not RecipeUnlockManager.is_unlocked(recipe.id), "Locked before victory")
	for i in 2:
		var bug := Tiger.new()
		arena.add_child(bug)
		bug.setup()
		check(bug.hp == 160 and not bug.bottle_attached, "Unique elite stats")
		for hit in 2:
			InteractionResolver.apply_damage_points(bug, 500, {"direct": false})
		await process_frame
	check(spy.drops.size() == 2 and spy.drops[0].item_id == "mat_tiger_elytron" and spy.drops[0].count == 2, "One pair per kill, no duplicate reward")
	check(RecipeUnlockManager.is_unlocked(recipe.id) and RecipeUnlockManager.first_win_ids() == ["tiger_beetle"], "One first win grants chamber")
	var inventory := Inventory.new()
	for item in recipe.inputs:
		inventory.add_item(item.item_id, item.count)
	var plan := CraftChainResolver.resolve(recipe, inventory, 1, true)
	check(plan.can_craft and CraftChainResolver.consume_resolved(inventory, plan), "Tier one bench accepts materials")
	check(inventory.get_item_count("mat_tiger_elytron") == 0 and recipe.output_id == "mod_tiger_accel", "Consumes both wing cases")
	for id in ["mat_tiger_elytron", "mod_tiger_accel"]:
		var visual := ItemMeshBuilder.build_item_visual(id)
		check(visual.get_child_count() > 0 and Icons.get_icon(id) != null, "Model and icon for " + id)
		visual.free()
	check(DebugSpawn.SPAWN_TYPES.has("tiger_beetle"), "Debug spawn registered")
	inventory.free()
	arena.free()
	quit(int(failed))
