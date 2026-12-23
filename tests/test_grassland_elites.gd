extends SceneTree

const Fire := preload("res://scripts/world/giant_flame_flower.gd")
const Rhino := preload("res://scripts/world/rhino_beetle.gd")
const Fixtures := preload("res://tests/test_giant_beetle.gd")
const Icons := preload("res://scripts/ui/pixel_icons.gd")
const Spawn := preload("res://scripts/world/debug_spawn.gd")
const Sweep := preload("res://scripts/interaction/melee_sweep.gd")

class Target extends Fixtures.DummyPlayer:
	var burn := 0.0
	func get_interaction_responses(context: Dictionary) -> Dictionary:
		return super.get_interaction_responses(context).merged({"burning": 1.0})
	func apply_interaction(accepted: Dictionary, context: Dictionary) -> Dictionary:
		burn += float(accepted.get("burning", 0))
		return super.apply_interaction(accepted, context)

var failed := false
var arena := Node3D.new()
var target := Target.new()

func check(ok: bool, label: String) -> void:
	failed = failed or not ok
	print("PASS " if ok else "FAIL ", label)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	root.add_child(arena)
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(50, 1, 50)
	shape.shape = box
	shape.position.y = -0.5
	floor_body.add_child(shape)
	arena.add_child(floor_body)
	arena.add_child(target)
	var spy := Fixtures.LootSpy.new()
	spy.add_to_group("world_loot_spawners")
	arena.add_child(spy)
	RecipeUnlockManager.reset_defaults()
	await test_fire()
	test_fire_contact()
	await test_rhino()
	check(spy.drops.is_empty(), "No incidental spore or beetle drops")
	await rewards(Fire, "giant_flame_flower", "mat_blaze_core", 2, "mod_flame_burst", spy)
	await rewards(Rhino, "rhino_beetle", "mat_rhino_horn", 1, "mod_rhino_pressure", spy)
	check(RecipeUnlockManager.first_win_ids().size() == 2, "Two species, two first wins")
	check(Spawn.SPAWN_TYPES.has("fire_flower") and Spawn.SPAWN_TYPES.has("rhino_beetle"), "Console names registered")
	arena.free()
	quit(int(failed))

func test_fire() -> void:
	var flower := Fire.new()
	DayNightController.current_daylight = 0.0
	arena.add_child(flower)
	flower.setup()
	target.position = Vector3(7, 0, 0)
	for frame in 80:
		await physics_frame
	check(flower.mode == Fire.Mode.DORMANT and not flower._throat_pivot.visible and target.hits == 0, "Night closes petals and prevents attacks")
	DayNightController.current_daylight = 1.0
	for frame in 170:
		await physics_frame
	check(target.hits == 3 and target.burn > 0.9 and is_equal_approx(target.damage_taken, 24.0), "Three distinct fireballs hit and ignite")
	target.hits = 0
	for frame in 240:
		await physics_frame
		if flower._remaining == 2:
			break
	check(flower._remaining == 2, "Second volley started")
	target.position.z += 4
	DayNightController.current_daylight = 0.0
	for frame in 75:
		await physics_frame
	check(target.hits == 0 and flower._remaining == 0, "Dodging works and dusk cancels remaining shots")
	flower.take_damage(25)
	flower.apply_interaction({InteractionResolver.DAMAGE_STRENGTH: 1.0}, {})
	flower.apply_status_effect("frost", 1.0)
	check(flower.hp == flower.MAX_HP and flower.effects.get_strength("frost") == 0, "Closed flower blocks hits and status")
	DayNightController.current_daylight = 1.0
	flower.apply_status_effect("burning", 1.0)
	flower.apply_interaction({"burning": 1.0}, {})
	check(flower.effects.get_strength("burning") == 0.0, "Immune to local and forwarded burning")
	flower.apply_status_effect("frost", 1.0)
	check(flower._attack_speed_multiplier() < 0.5, "Frost slows attacks")
	var ordinary := GiantSporeFlower.new()
	arena.add_child(ordinary)
	ordinary.setup()
	ordinary.apply_status_effect("frost", 1.0)
	flower.tick_status_effects(1.0)
	ordinary.tick_status_effects(1.0)
	check(ordinary.hp < ordinary.MAX_HP and is_equal_approx(flower.MAX_HP - flower.hp, 3 * (ordinary.MAX_HP - ordinary.hp)), "Triple frost damage")
	var before := flower.hp
	DayNightController.current_daylight = 0.0
	flower.tick_status_effects(0.5)
	check(flower.hp == before, "Existing frost cannot hurt a closed flower")
	ordinary.free()
	flower.free()
	DayNightController.current_daylight = 1.0

func test_fire_contact() -> void:
	var player := PlayerController.new()
	player.slime_stats = SlimeStats.new()
	arena.add_child(player)
	var flower := Fire.new()
	arena.add_child(flower)
	flower.setup(Vector3.FORWARD)
	flower.position = Vector3.FORWARD
	var stats := player.slime_stats
	flower.take_damage(1.0, {"source": "法杖飞弹", "direct": true})
	check(stats.effects.get_strength("burning") == 0.0, "Ranged damage does not ignite the player")
	Sweep.perform(player, flower, Sweep.make_profile(null))
	check(is_equal_approx(stats.effects.get_strength("burning"), Fire.CONTACT_BURN), "Bare-hand sweep ignites the attacker")
	var pick := Sweep.make_profile(ItemInstance.new("crude_pick"))
	Sweep.perform(player, flower, pick)
	check(is_equal_approx(stats.effects.get_strength("burning"), 2 * Fire.CONTACT_BURN), "Tool contact adds one burn")
	DayNightController.current_daylight = 0.0
	Sweep.perform(player, flower, pick)
	check(is_equal_approx(stats.effects.get_strength("burning"), 2 * Fire.CONTACT_BURN), "Closed flower does not retaliate")
	DayNightController.current_daylight = 1.0
	flower.free()
	player.free()
	stats.free()

func test_rhino() -> void:
	for behind in [false, true]:
		var bug := Rhino.new()
		arena.add_child(bug)
		bug.setup()
		target.hits = 0
		target.position = Vector3(0, 0, 1.55 if behind else -1.75)
		InteractionResolver.apply_damage_points(bug, 20, {"hit_from": Vector3.FORWARD})
		check(bug.hp == Rhino.RHINO_HP - 2, "Front absorbs 90%")
		InteractionResolver.apply_damage_points(bug, 20, {"hit_from": Vector3.BACK})
		check(bug.hp == Rhino.RHINO_HP - 22, "Rear takes full damage")
		bug._enter(Rhino.Mode.CHASE)
		await physics_frame
		await physics_frame
		check(bug.mode == Rhino.Mode.CHASE and target.hits == 0, "No strike behind or beyond short reach")
		if behind:
			for frame in 180:
				await physics_frame
				if bug.mode != Rhino.Mode.CHASE:
					break
			check(absf(bug.rotation.y) > 2.8, "Turns to face a target behind it")
		else:
			target.position = bug.position + Vector3.FORWARD * 1.55
			await physics_frame
		check(bug.mode == Rhino.Mode.RECOVERY and target.hits == 1 and target.last_impulse.y > 6.0, "Immediate launch without windup")
		for frame in 65:
			await physics_frame
		check(bug.mode == Rhino.Mode.RECOVERY, "Punishable recovery")
		check(target.hits == 1, "Single heavy launch")
		bug.free()

func rewards(actor: Script, key: String, item: String, count: int, module: String, spy: Node) -> void:
	var recipe := ItemDatabase.get_recipe("craft_" + module)
	check(not RecipeUnlockManager.is_unlocked(recipe.id), "Locked " + module)
	var expected := {item: count}
	if key == "rhino_beetle":
		expected["mat_beetle_shell"] = 1
	for i in 2:
		spy.drops.clear()
		var enemy: Node3D = actor.new()
		arena.add_child(enemy)
		enemy.setup()
		for hit in 2:
			InteractionResolver.apply_damage_points(enemy, 500)
		await process_frame
		check(spy.totals() == expected, "%s drops %s on kill %d" % [key, expected, i + 1])
	check(RecipeUnlockManager.first_win_ids().has(key) and RecipeUnlockManager.is_unlocked(recipe.id), "Learns " + module)
	var inventory := Inventory.new()
	inventory.add_item(item, count)
	inventory.add_item("mat_resin", 2)
	inventory.add_item("mat_crystal", 1)
	var plan := CraftChainResolver.resolve(recipe, inventory, 1, true)
	check(plan.can_craft and CraftChainResolver.consume_resolved(inventory, plan) and inventory.get_item_count(item) == 0 and recipe.output_id == module, "Tier one crafting " + module)
	inventory.free()
	for id in [item, module]:
		var visual := ItemMeshBuilder.build_item_visual(id)
		check(visual.get_child_count() > 0 and Icons.get_icon(id) != null, "Mesh and icon " + id)
		visual.free()
