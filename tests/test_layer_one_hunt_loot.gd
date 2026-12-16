extends SceneTree

const Loot := preload("res://scripts/data/hunt_loot.gd")
var subjects := {"pillar": AncientLaserPillar, "frog": GiantFrog, "frost_bat": FrostBat, "night_bat": NightBat}
var failed := false

class LootSpy extends Node:
	var drops := {}
	func spawn_burst_loot(id: String, count: int, _position: Vector3) -> void:
		drops[id] = int(drops.get(id, 0)) + count

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	failed = failed or not ok
	print("PASS " if ok else "FAIL ", label)

func check_distribution(kind: String, trial: bool, expected: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 120005
	var observed := {}
	for sample in 1024:
		var drops := Loot.roll(kind, rng, trial)
		for id in drops:
			var count: int = drops[id]
			var bounds: Vector2i = observed.get(id, Vector2i(count, count))
			observed[id] = Vector2i(mini(bounds.x, count), maxi(bounds.y, count))
	check(observed == expected, "%s trial=%s reaches exactly %s" % [kind, trial, expected])

func run() -> void:
	RecipeUnlockManager.reset_defaults()
	var spy := LootSpy.new()
	root.add_child(spy)
	spy.add_to_group("world_loot_spawners")
	var control := OS.get_cmdline_user_args().has("--hunt-baseline")
	check_distribution("frog", not control, {
		"mat_moss": Vector2i(1, 2) if control else Vector2i(3, 5),
		"mat_bubble_fruit": Vector2i.ONE if control else Vector2i(2, 3)})
	check_distribution("frost_bat", not control, {
		"mat_night_frost_fruit": Vector2i.ONE if control else Vector2i(2, 3)})
	check_distribution("pillar", not control, {
		"mat_parts": Vector2i(1, 2) if control else Vector2i(3, 5),
		"mat_crystal": Vector2i.ONE if control else Vector2i(1, 2)})
	var craft := CraftingMinigame.new()
	check(craft._build_item_tooltip_info("mat_parts", 0, 2).title.contains("还缺 2 个 · 拆残骸或夜战石柱"),
		"Missing parts show both routes before Shift")
	check(not craft._build_item_tooltip_info("mat_parts", 2, 2).title.contains("还缺"),
		"Enough parts hide the diversion hint")
	craft.free()
	var original_bonus := {}
	for layer in [2, 1]:
		RecipeUnlockManager.enter_layer(layer)
		var trial: bool = layer == 1 and not control
		check(Loot.trial_enabled() == trial, "Layer %d selects expected table" % layer)
		for kind in subjects:
			spy.drops.clear()
			var actor: Node3D = subjects[kind].new()
			root.add_child(actor)
			if actor is GiantFrog:
				actor.setup()
			if actor is AncientLaserPillar:
				actor.awaken_by_mechanism()
			actor._rng.seed = 123456
			if kind != "night_bat":
				check(actor.get_hover_info(true).body.contains(Loot.describe(kind)), kind + " advertises active payout")
			InteractionResolver.apply_damage_points(actor, 500, {"direct": false})
			var once := spy.drops.duplicate()
			InteractionResolver.apply_damage_points(actor, 500, {"direct": false})
			check(not once.is_empty() and once == spy.drops, kind + " pays exactly once")
			if kind == "night_bat":
				check(once == {"mat_ink_sac": 1} or once == {"mat_gel": 1}, "Night bat still pays one item")
			else:
				var ranges: Dictionary = Loot.TRIAL[kind] if trial else Loot.CONTROL[kind]
				for id in ranges:
					var count := int(once.get(id, 0))
					check(count >= ranges[id].x and count <= ranges[id].y, "%s %s x%d" % [kind, id, count])
					once.erase(id)
			if layer == 2:
				original_bonus[kind] = [once, actor._rng.state]
			else:
				check(original_bonus[kind] == [once, actor._rng.state], kind + " preserves bonus and RNG state")
			await process_frame
	check(RecipeUnlockManager.first_win_ids().is_empty(), "Hunts grant no first wins")
	quit(int(failed))
