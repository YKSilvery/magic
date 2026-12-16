extends SceneTree
# Run with --headless --script res://tools/audit_layer_one_hunts.gd
# Optimistic resource availability, not a timed or navigable playthrough.
const Loot := preload("res://scripts/data/hunt_loot.gd")
const SEEDS := [905217, 120005, 120008, 123456]
const SAMPLES := 1000
const RADIUS := 80.0

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	for world_seed in SEEDS:
		var gen := BiomeWorldGenerator.new()
		gen.configure(WorldDefinition.create_world_a(world_seed), world_seed)
		var world := gen._create_world_scaffold()
		root.add_child(world)
		gen._populate_biomes(world)
		var nodes := {}
		for actor in world.find_children("*", "Node3D", true, false):
			var kind := ""
			if actor is ResourceNode:
				kind = actor.item_id
			elif actor is AncientLaserPillar:
				kind = "pillar"
			elif actor is GiantFrog:
				kind = "frog"
			if kind.is_empty():
				continue
			if not nodes.has(kind):
				nodes[kind] = []
			nodes[kind].append(Vector2(actor.global_position.x, actor.global_position.z))
		var counts := {}
		for kind in ["mat_metal", "mat_crystal", "mat_night_frost_fruit", "mat_parts", "pillar", "frog"]:
			var spots: Array = nodes.get(kind, [])
			spots.sort_custom(func(a, b): return a.length_squared() < b.length_squared())
			counts[kind] = spots.filter(func(p): return p.length() <= RADIUS).size()
			if kind in ["mat_parts", "pillar", "frog"] and not spots.is_empty():
				print(world_seed, " ", kind, " ", spots.front().round(), " ", roundi(spots.front().length()), " m")
		print(world_seed, " within 80m ", counts)
		compare(world_seed, counts.mat_parts, counts.pillar)
		world.free()
		await process_frame
	night_supply()
	quit()

func compare(world_seed: int, wrecks: int, pillars: int) -> void:
	# Same set of nodes and random seeds in both arms. Count maps on which
	# clearing the available sources could cover the platform / both recipes.
	for trial in [false, true]:
		seed(world_seed)
		var rng := RandomNumberGenerator.new()
		rng.seed = world_seed
		var covered := [Vector2i.ZERO, Vector2i.ZERO, Vector2i.ZERO]
		for sample in SAMPLES:
			var gathered := 0
			var hunted := 0
			for n in wrecks:
				gathered += GameConfig.roll_harvest_drops()
			for n in pillars:
				# Give each kill an independent stream even when draw counts differ.
				var kill_rng := RandomNumberGenerator.new()
				kill_rng.seed = rng.randi()
				var drops := Loot.roll("pillar", kill_rng, trial)
				hunted += drops.mat_parts
			var totals := [gathered, hunted, gathered + hunted]
			for i in totals.size():
				covered[i] += Vector2i(int(totals[i] >= 2), int(totals[i] >= 5))
		print(world_seed, " trial=", trial, " gather/hunt/both (>=2,>=5) of ", SAMPLES, " ", covered)

func night_supply() -> void:
	var cycle := DayNightController.new()
	var seconds := 0
	for second in int(24 * DayNightController.SECONDS_PER_GAME_HOUR):
		if cycle.sample_state(second / DayNightController.SECONDS_PER_GAME_HOUR).daylight < NightCreatureSpawner.NIGHT_DAYLIGHT_THRESHOLD:
			seconds += 1
	cycle.free()
	var rng := RandomNumberGenerator.new()
	rng.seed = 905217
	var frost_kills := 0
	var fruit := 0
	var drop_rng := RandomNumberGenerator.new()
	drop_rng.seed = 120008
	for sample in SAMPLES:
		var elapsed := rng.randf_range(NightCreatureSpawner.SPAWN_INTERVAL_MIN * 0.5, NightCreatureSpawner.SPAWN_INTERVAL_MAX * 0.75)
		while elapsed < seconds:
			if rng.randf() >= NightCreatureSpawner.NIGHT_BAT_CHANCE:
				frost_kills += 1
				fruit += Loot.roll("frost_bat", drop_rng, true).mat_night_frost_fruit
			elapsed += rng.randf_range(NightCreatureSpawner.SPAWN_INTERVAL_MIN, NightCreatureSpawner.SPAWN_INTERVAL_MAX)
	print("Night seconds=", seconds, " ideal immediate clearance, fruit control/trial=%.2f/%.2f" % [float(frost_kills) / SAMPLES, float(fruit) / SAMPLES])
