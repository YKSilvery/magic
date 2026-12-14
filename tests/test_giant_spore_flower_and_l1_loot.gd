extends SceneTree

const GiantSporeFlower := preload("res://scripts/world/giant_spore_flower.gd")
const GiantFrog := preload("res://scripts/world/giant_frog.gd")
const FrostBat := preload("res://scripts/world/frost_bat.gd")
const CrystalFloatstone := preload("res://scripts/world/crystal_floatstone.gd")
const AncientLaserPillar := preload("res://scripts/world/ancient_laser_pillar.gd")
const AncientPatroller := preload("res://scripts/world/ancient_patroller.gd")
const WandAssembly := preload("res://scripts/systems/wand_assembly.gd")
const WandModuleCatalog := preload("res://scripts/systems/wand_module_catalog.gd")
const Icons := preload("res://scripts/ui/pixel_icons.gd")

var _passed := 0
var _failed := 0

class MockLootSpawner extends Node:
	var burst_drops: Array[Dictionary] = []
	var physical_drops: Array[ItemInstance] = []
	var world_controller = null

	func _ready() -> void:
		add_to_group("world_loot_spawners")

	func spawn_burst_loot(item_id: String, count: int, pos: Vector3) -> void:
		burst_drops.append({"item_id": item_id, "count": count, "pos": pos})

	func spawn_physical_item(inst: ItemInstance, _pos: Vector3, _dir: Vector3 = Vector3.ZERO) -> Node:
		if inst != null:
			physical_drops.append(inst)
		return null

class MockSlopePondWorld extends Node:
	func _ready() -> void:
		add_to_group("world_controller")

	func get_ground_height_at(pos: Vector3) -> float:
		# Steep slope along X (0.45m per meter) dropping into a pond for x < -0.5
		return pos.x * 0.45

	func get_water_depth_at(pos: Vector3) -> float:
		var gh := get_ground_height_at(pos)
		return maxf(0.0, WorldController.WATER_LEVEL - gh)


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		printerr("[FAIL] ", label)

func _approx(a: float, b: float, eps: float = 0.01) -> bool:
	return absf(a - b) <= eps

func _initialize() -> void:
	ItemDatabase.ensure_init()
	RecipeUnlockManager.reset_defaults()
	call_deferred("_run")

func _run() -> void:
	_test_spore_items_recipes_and_module()
	_test_giant_spore_flower_stats_and_timing()
	await _test_spore_volley_leads_moving_targets()
	_test_telegraph_slope_and_water_conformance()
	_test_giant_spore_flower_positive_effects_and_drops()
	_test_giant_spore_flower_hit_drops()
	_test_rebalanced_l1_enemy_drops()
	await process_frame
	await process_frame
	print("GiantSporeFlower & L1 Loot Rebalance Tests: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)

func _test_spore_items_recipes_and_module() -> void:
	var sac := ItemDatabase.get_item("mat_spore_sac")
	var toxin := ItemDatabase.get_item("spore_toxin")
	var elixir := ItemDatabase.get_item("concentrated_spore_elixir")
	var mod_item := ItemDatabase.get_item("mod_spore_scatter")
	_check(sac != null and sac.display_name == "高能孢囊", "mat_spore_sac registered")
	_check(toxin != null and toxin.is_liquid and _approx(float(toxin.effects.get("damage_strength", 0.0)), 0.55) and _approx(float(toxin.effects.get("adhesion", 0.0)), 0.70) and _approx(float(toxin.effects.get("blind", 0.0)), 0.70), "spore_toxin effects match")
	_check(elixir != null and elixir.is_liquid and _approx(float(elixir.effects.get("damage_strength", 0.0)), 0.80) and _approx(float(elixir.effects.get("adhesion", 0.0)), 0.90) and _approx(float(elixir.effects.get("blind", 0.0)), 0.90), "concentrated_spore_elixir effects match")
	_check(mod_item != null and mod_item.category == "wand_module", "mod_spore_scatter registered as wand_module")

	# Verify mod_spore_scatter 3-way split_fan in WandModuleCatalog and craft-only (not in chest pool)
	var specs := WandModuleCatalog.get_module_specs()
	_check(specs.has("mod_spore_scatter"), "mod_spore_scatter present in WandModuleCatalog")
	var sf: Dictionary = specs["mod_spore_scatter"].get("split_fan", {})
	_check(int(sf.get("count", 0)) == 3 and _approx(float(sf.get("spread_deg", 0.0)), 32.0) and _approx(float(sf.get("dose_mult", 0.0)), 0.50), "mod_spore_scatter is 3-way 32deg 50% dose fan")
	var pool := WandModuleCatalog.get_loot_pool_ids(WandModuleCatalog.RARITY_UNCOMMON, 1)
	_check(not pool.has("mod_spore_scatter"), "mod_spore_scatter is craft-only (excluded from chest loot pool)")

	# Verify recipes exist
	var has_mortar := false
	for r in ItemDatabase.get_mortar_recipes():
		if String(r.get("id", "")) == "mortar_spore_toxin":
			has_mortar = true
	var has_alchemy := false
	for r in ItemDatabase.get_alchemy_recipes():
		if String(r.get("id", "")) == "alchemy_concentrated_spore_elixir":
			has_alchemy = true
	var has_craft := false
	for r in ItemDatabase.get_craft_recipes():
		if String(r.get("id", "")) == "craft_mod_spore_scatter":
			has_craft = true
	_check(has_mortar and has_alchemy and has_craft, "all 3 spore recipes (mortar/alchemy/craft) registered")

	# Icons & 3D visuals
	for id in ["mat_spore_sac", "spore_toxin", "concentrated_spore_elixir", "mod_spore_scatter"]:
		var icon := Icons.get_icon(id)
		_check(icon != null, "%s icon exists" % id)
		var vis := ItemMeshBuilder.build_item_visual(id)
		_check(vis != null and vis.get_child_count() > 0, "%s 3D visual builds" % id)
		vis.free()

func _test_giant_spore_flower_stats_and_timing() -> void:
	# T2 positioning: stronger than CrystalFloatstone (150), weaker than AncientLaserPillar (240)
	_check(GiantSporeFlower.MAX_HP > CrystalFloatstone.MAX_HP and GiantSporeFlower.MAX_HP < AncientLaserPillar.MAX_HP,
		"GiantSporeFlower MAX_HP (%.1f) is T2 between Floatstone (%.1f) and LaserPillar (%.1f)" % [GiantSporeFlower.MAX_HP, CrystalFloatstone.MAX_HP, AncientLaserPillar.MAX_HP])

	_check(_approx(GiantSporeFlower.SLAM_WINDUP_TIME, 0.70), "Slam windup lasts 0.70 seconds at normal speed")

	# At normal walk speed, the longer windup lets a player escape after a brief reaction delay.
	var escape_dist := GameConfig.BASE_GROUND_SPEED * GiantSporeFlower.SLAM_WINDUP_TIME
	var final_dist := 1.4 + escape_dist - GameConfig.BASE_GROUND_SPEED * 0.30
	_check(final_dist > GiantSporeFlower.SLAM_RADIUS,
		"normal-speed melee retreat escapes after a 0.30 second delay (final=%.2fm)" % final_dist)

	var greedy_dist := 1.4 + GameConfig.BASE_GROUND_SPEED * maxf(0.0, GiantSporeFlower.SLAM_WINDUP_TIME - 0.45)
	_check(greedy_dist < GiantSporeFlower.SLAM_RADIUS,
		"waiting 0.45 seconds still risks getting caught (final=%.2fm < radius=%.2fm)" % [greedy_dist, GiantSporeFlower.SLAM_RADIUS])

	_check(GiantSporeFlower.VOLLEY_PELLET_COUNT >= 6, "shotgun volley fires >= 6 pellets (%d)" % GiantSporeFlower.VOLLEY_PELLET_COUNT)
	_check(GiantSporeFlower.PELLET_FLIGHT_TIME_MIN >= 1.3 and GiantSporeFlower.PELLET_FLIGHT_TIME_MAX >= 1.7,
		"mortar flight time is dodgeable (%.2f-%.2fs)" % [GiantSporeFlower.PELLET_FLIGHT_TIME_MIN, GiantSporeFlower.PELLET_FLIGHT_TIME_MAX])
	_check(_approx(GiantSporeFlower.PELLET_SPLASH_RADIUS, 1.10), "mortar pellet splash radius == 1.10m")
	_check(GiantSporeFlower.PELLET_ADHESION > 0.0 and GiantSporeFlower.PELLET_BLIND > 0.0 and GiantSporeFlower.PELLET_DAMAGE > 0.0,
		"spore pellets apply damage + adhesion + blind")

	# Verify high-arc mortar apex & visual telegraph ring creation
	var pellet := GiantSporeFlower.SporePellet.new()
	root.add_child(pellet)
	var start := Vector3(0.0, 0.9, 0.0)
	var landing := Vector3(6.0, 0.0, 0.0)
	var ft := 1.5
	var g := GiantSporeFlower.PELLET_MORTAR_GRAVITY
	var vel := Vector3((landing.x - start.x) / ft, (landing.y - start.y + 0.5 * g * ft * ft) / ft, (landing.z - start.z) / ft)
	pellet.launch_visual(start, vel, landing, ft, GiantSporeFlower.PELLET_SPLASH_RADIUS)
	var peak_t := clampf(vel.y / g, 0.0, ft)
	var peak_y := start.y + vel.y * peak_t - 0.5 * g * peak_t * peak_t
	_check(peak_y > 3.5, "mortar trajectory reaches high arc peak (%.2fm > 3.5m)" % peak_y)
	_check(pellet.get_node_or_null("LandingTelegraph") != null, "SporePellet spawns ground landing warning ring")
	pellet.queue_free()

	# Verify AncientPatroller 360-degree diagonal charge + decaying-speed predictive intercept
	var courtyard := Node3D.new()
	root.add_child(courtyard)
	var pat := AncientPatroller.new()
	courtyard.add_child(pat)
	pat.setup()
	pat.last_seen = Vector3(5.0, 0.0, 4.0)
	pat._plan_lane()
	var expected_dir := Vector3(5.0, 0.0, 4.0).normalized()
	_check(pat.mode == AncientPatroller.Mode.WINDUP, "AncientPatroller enters WINDUP on diagonal target")
	_check(pat.rush_dir.distance_to(expected_dir) < 0.01,
		"AncientPatroller charges along exact 360-deg diagonal vector (%s vs %s)" % [str(pat.rush_dir), str(expected_dir)])
	courtyard.queue_free()

	# Predictive intercept solver tests (exact decaying-speed curve fitting)
	var origin := Vector3.ZERO
	var strafe_pos := Vector3(5.0, 0.0, 0.0)
	var strafe_vel := Vector3(0.0, 0.0, 4.0)
	var sol_strafe := AncientPatroller.solve_rush_intercept(origin, strafe_pos, strafe_vel, AncientPatroller.WINDUP_SECONDS, 1.0)
	_check(bool(sol_strafe["valid"]) and float(sol_strafe["error"]) <= AncientPatroller.INTERCEPT_FIT_EPS,
		"Patroller intercept fits perpendicular strafing target (err=%.4fm)" % float(sol_strafe["error"]))
	var t_s := float(sol_strafe["rush_time"])
	var pat_pos_s := origin + (sol_strafe["dir"] as Vector3) * AncientPatroller.rush_distance(t_s)
	var plr_pos_s := strafe_pos + strafe_vel * (AncientPatroller.WINDUP_SECONDS + t_s)
	_check(pat_pos_s.distance_to(plr_pos_s) <= 0.04,
		"Patroller decaying rush hits moving strafe target at t=%.3fs (miss=%.4fm)" % [t_s, pat_pos_s.distance_to(plr_pos_s)])
	_check((sol_strafe["dir"] as Vector3).z > 0.35, "Patroller leads ahead in +Z for +Z strafing target")

	# Diagonal moving target with slower rush_rate (e.g. frost/decay = 0.75)
	var diag_pos := Vector3(4.0, 0.0, -2.0)
	var diag_vel := Vector3(-1.5, 0.0, 3.2)
	var sol_diag := AncientPatroller.solve_rush_intercept(origin, diag_pos, diag_vel, 0.45, 0.75)
	_check(bool(sol_diag["valid"]) and float(sol_diag["error"]) <= AncientPatroller.INTERCEPT_FIT_EPS,
		"Patroller intercept fits diagonal target at 0.75 rush_rate (err=%.4fm)" % float(sol_diag["error"]))
	var t_d := float(sol_diag["rush_time"])
	var pat_pos_d := origin + (sol_diag["dir"] as Vector3) * AncientPatroller.rush_distance(t_d * 0.75)
	var plr_pos_d := diag_pos + diag_vel * (0.45 + t_d)
	_check(pat_pos_d.distance_to(plr_pos_d) <= 0.04,
		"Patroller decaying rush hits diagonal target at 0.75 rate (miss=%.4fm)" % pat_pos_d.distance_to(plr_pos_d))

	# Unreachable fast-fleeing target beyond max decaying rush distance (~9.01m)
	var sol_flee := AncientPatroller.solve_rush_intercept(origin, Vector3(8.5, 0.0, 0.0), Vector3(4.0, 0.0, 0.0), AncientPatroller.WINDUP_SECONDS, 1.0)
	_check(not bool(sol_flee["valid"]), "Patroller intercept reports invalid when target outruns decaying rush range")


func _test_spore_volley_leads_moving_targets() -> void:
	var arena := Node3D.new()
	root.add_child(arena)
	var flower := GiantSporeFlower.new()
	arena.add_child(flower)
	flower.setup()
	var local := CharacterBody3D.new()
	local.position = Vector3(6, 0, 0)
	arena.add_child(local)
	await physics_frame
	local.velocity = Vector3(0, 0, 4)
	local.move_and_slide()
	var remote := GiantSporeFlower.RemoteSlime.new()
	remote.position = Vector3(6, 0, 0)
	arena.add_child(remote)
	remote.velocity = Vector3(0, 0, -4)
	for target: Node3D in [local, remote]:
		var direction := 1.0 if target == local else -1.0
		var first_pellet := arena.get_child_count()
		flower._player = target
		flower._fire_spore_volley()
		_check(arena.get_child_count() - first_pellet == GiantSporeFlower.VOLLEY_PELLET_COUNT, "Leading a target preserves the full spread")
		var center := arena.get_child(first_pellet) as GiantSporeFlower.SporePellet
		var predicted_z := target.global_position.z + direction * 4.0 * center._flight_time
		_check(absf(center._landing.z - predicted_z) <= GiantSporeFlower.PELLET_CENTER_JITTER_MAX + 0.01,
			"The center pellet leads %s movement by its flight time" % ("local" if target == local else "remote"))
	arena.free()

func _verify_mesh_above_slope_and_water(mi: MeshInstance3D, world: MockSlopePondWorld, label: String) -> void:
	_check(mi != null and mi.mesh != null, "%s mesh exists" % label)
	var mat := mi.material_override
	_check(mat != null and mat.render_priority >= 3, "%s render_priority (%d) > pond_surface (2)" % [label, mat.render_priority if mat != null else -1])
	var arr := mi.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	_check(verts.size() > 16, "%s has conforming vertices (%d)" % [label, verts.size()])
	var min_clearance := INF
	var min_y := INF
	var max_y := -INF
	var origin := mi.global_position
	for v in verts:
		var wp := origin + v
		var surf_y := world.get_ground_height_at(wp)
		if world.get_water_depth_at(wp) > 0.0 and surf_y < WorldController.WATER_LEVEL:
			surf_y = WorldController.WATER_LEVEL
		min_clearance = minf(min_clearance, wp.y - surf_y)
		min_y = minf(min_y, wp.y)
		max_y = maxf(max_y, wp.y)
	_check(min_clearance >= 0.05, "%s never clips into slope or water (min_clearance=%.3fm)" % [label, min_clearance])
	_check(max_y - min_y > 0.4, "%s conforms across slope & water surface (y_span=%.2fm)" % [label, max_y - min_y])


func _test_telegraph_slope_and_water_conformance() -> void:
	var mock_world := MockSlopePondWorld.new()
	root.add_child(mock_world)

	# 1. Melee Slam Telegraph straddling a steep slope + pond shoreline at (0, 0, 0)
	var flower := GiantSporeFlower.new()
	root.add_child(flower)
	flower.setup(Vector3.ZERO)
	flower.global_position = Vector3(0.0, 0.0, 0.0)
	flower.rotation.y = 1.1 # non-zero yaw to verify world-space alignment
	flower._set_telegraph_visible(true)
	_verify_mesh_above_slope_and_water(flower.get_node_or_null("SlamTelegraphRing"), mock_world, "SlamTelegraphRing")
	_verify_mesh_above_slope_and_water(flower.get_node_or_null("SlamTelegraphFill"), mock_world, "SlamTelegraphFill")
	flower.free()

	# 2. Ranged Mortar Telegraph straddling a steep slope + pond shoreline
	var pellet := GiantSporeFlower.SporePellet.new()
	root.add_child(pellet)
	var landing := Vector3(0.0, 0.0, 0.0)
	pellet.launch_visual(Vector3(4.0, 1.0, 0.0), Vector3(-2.6, 8.0, 0.0), landing, 1.5, GiantSporeFlower.PELLET_SPLASH_RADIUS)
	_verify_mesh_above_slope_and_water(pellet.get_node_or_null("LandingTelegraph"), mock_world, "LandingTelegraph")
	_verify_mesh_above_slope_and_water(pellet.get_node_or_null("LandingTelegraphFill"), mock_world, "LandingTelegraphFill")
	pellet.free()

	var bubble := BubbleFlower.BubbleBomb.new()
	root.add_child(bubble)
	bubble.launch_visual(Vector3.UP, Vector3.ZERO, landing, 1.5, 1.8)
	bubble._time = 0.75
	bubble._update_telegraph_visual()
	_verify_mesh_above_slope_and_water(bubble._marker.ring, mock_world, "Bubble ring")
	_verify_mesh_above_slope_and_water(bubble._marker.fill, mock_world, "Bubble fill")
	bubble._in_water = true
	bubble.global_position = Vector3(-0.62, -0.4, 0.2)
	bubble._update_telegraph_visual()
	_verify_mesh_above_slope_and_water(bubble._marker.ring, mock_world, "Drifting bubble ring")
	_verify_mesh_above_slope_and_water(bubble._marker.fill, mock_world, "Drifting bubble fill")
	bubble.free()

	mock_world.free()

func _test_giant_spore_flower_positive_effects_and_drops() -> void:
	var spawner := MockLootSpawner.new()
	root.add_child(spawner)

	var flower := GiantSporeFlower.new()
	root.add_child(flower)
	flower.setup(Vector3.ZERO)
	_check(flower.is_in_group("enemies") and flower.is_in_group("interactables"), "GiantSporeFlower in enemies & interactables groups")
	_check(_approx(flower.hp, GiantSporeFlower.MAX_HP), "starts at full MAX_HP")

	# Test positive effects (armor + heal + recovery + agility)
	InteractionResolver.resolve(flower, {"armor": 1.0}, {"source": "test"})
	_check(flower.effects.get_damage_taken_multiplier() < 0.7, "armor reduces damage taken on GiantSporeFlower")
	InteractionResolver.resolve(flower, {"damage_strength": 0.5}, {"source": "test", "direct": true})
	var hp_after_hit := flower.hp
	_check(hp_after_hit < GiantSporeFlower.MAX_HP, "GiantSporeFlower takes damage")
	InteractionResolver.resolve(flower, {"heal_fraction": 0.2}, {"source": "test"})
	flower.tick_status_effects(0.5)
	_check(flower.hp > hp_after_hit, "GiantSporeFlower heals over time from heal_fraction")
	InteractionResolver.resolve(flower, {"agility": 0.8}, {"source": "test"})
	_check(flower.effects.get_movement_multiplier() > 1.0, "agility boosts GiantSporeFlower speed multiplier")

	# Kill multiple flowers to verify guaranteed mat_spore_sac and ~35% wand module drop
	flower.queue_free()
	var sac_drops := 0
	var mod_drops := 0
	for i in range(40):
		spawner.burst_drops.clear()
		spawner.physical_drops.clear()
		var f := GiantSporeFlower.new()
		root.add_child(f)
		f.setup(Vector3(float(i) * 5.0, 0.0, 0.0))
		f._rng.seed = 9000 + i
		InteractionResolver.resolve(f, {"damage_strength": 10.0}, {"source": "test", "direct": true})
		var got_sac := false
		for d in spawner.burst_drops:
			if d["item_id"] == "mat_spore_sac" and int(d["count"]) >= 1:
				got_sac = true
		if got_sac:
			sac_drops += 1
		if not spawner.physical_drops.is_empty():
			var inst: ItemInstance = spawner.physical_drops[0]
			if inst.get_def() != null and inst.get_def().category == "wand_module":
				mod_drops += 1
		if is_instance_valid(f):
			f.queue_free()
	_check(sac_drops == 40, "GiantSporeFlower always drops mat_spore_sac (40/40, got %d)" % sac_drops)
	_check(mod_drops > 4 and mod_drops < 28, "GiantSporeFlower drops wand module ~35%% of the time (%d/40)" % mod_drops)

	spawner.free()

func _test_giant_spore_flower_hit_drops() -> void:
	var spawner := MockLootSpawner.new()
	root.add_child(spawner)
	# Kill flowers with ~12-point hits (an axe swing scale) and count every sac.
	var kills := 200
	var total_sacs := 0
	for i in range(kills):
		spawner.burst_drops.clear()
		spawner.physical_drops.clear()
		var f := GiantSporeFlower.new()
		root.add_child(f)
		f.setup(Vector3(float(i) * 5.0, 0.0, 300.0))
		f._rng.seed = 51000 + i
		var hits := 0
		while is_instance_valid(f) and not f.is_queued_for_deletion() and f.hp > 0.0 and hits < 200:
			InteractionResolver.resolve(f, {"damage_strength": 12.0 / GameConfig.DAMAGE_POINTS_PER_FULL_STRENGTH}, {"source": "test", "direct": true})
			hits += 1
		var sacs := 0
		for d in spawner.burst_drops:
			if d["item_id"] == "mat_spore_sac":
				sacs += int(d["count"])
		total_sacs += sacs
		if is_instance_valid(f):
			f.queue_free()
	var mean := float(total_sacs) / float(kills)
	var expected := GiantSporeFlower.HIT_SAC_BUDGET + 0.5 * float(GiantSporeFlower.DEATH_SAC_MIN + GiantSporeFlower.DEATH_SAC_MAX)
	_check(absf(mean - expected) < 0.35, "spore flower averages %.2f sacs per kill (expected %.2f)" % [mean, expected])

	# Damage counted toward hit loot is capped at one health bar: healing can't farm sacs.
	var g := GiantSporeFlower.new()
	root.add_child(g)
	g.setup(Vector3(0.0, 0.0, 600.0))
	var farmed := 0
	for _i in range(40):
		farmed += g.roll_hit_sac_count(GiantSporeFlower.MAX_HP * 0.5)
	_check(farmed <= ceili(GiantSporeFlower.HIT_SAC_BUDGET), "hit loot is capped at one health bar of damage (got %d)" % farmed)
	_check(g.roll_hit_sac_count(GiantSporeFlower.MAX_HP) == 0, "no hit loot once the cap is spent")
	g.free()
	spawner.free()

func _test_rebalanced_l1_enemy_drops() -> void:
	var spawner := MockLootSpawner.new()
	root.add_child(spawner)

	# 1. GiantFrog: guaranteed mat_moss + mat_bubble_fruit, ~30% mat_extension_leaf, NO mat_gel
	var frog_moss := 0
	var frog_ext := 0
	var frog_gel := 0
	for i in range(40):
		spawner.burst_drops.clear()
		var frog := GiantFrog.new()
		root.add_child(frog)
		frog._rng.seed = 1000 + i
		InteractionResolver.resolve(frog, {"damage_strength": 10.0}, {"source": "test", "direct": true})
		for d in spawner.burst_drops:
			if d["item_id"] == "mat_moss":
				frog_moss += 1
			elif d["item_id"] == "mat_extension_leaf":
				frog_ext += 1
			elif d["item_id"] == "mat_gel":
				frog_gel += 1
		if is_instance_valid(frog):
			frog.queue_free()
	_check(frog_moss == 40 and frog_gel == 0, "GiantFrog always drops mat_moss and never mat_gel")
	_check(frog_ext > 3 and frog_ext < 24, "GiantFrog drops mat_extension_leaf at low-moderate ~30%% rate (%d/40)" % frog_ext)

	# 2. FrostBat: 100% mat_night_frost_fruit
	var bat_frost := 0
	for i in range(20):
		spawner.burst_drops.clear()
		var bat := FrostBat.new()
		root.add_child(bat)
		bat._rng.seed = 2000 + i
		InteractionResolver.resolve(bat, {"damage_strength": 10.0}, {"source": "test", "direct": true})
		for d in spawner.burst_drops:
			if d["item_id"] == "mat_night_frost_fruit":
				bat_frost += 1
		if is_instance_valid(bat):
			bat.queue_free()
	_check(bat_frost == 20, "FrostBat always drops mat_night_frost_fruit (20/20, got %d)" % bat_frost)

	# 3. CrystalFloatstone: 0% empty drops (guaranteed mat_parts or mat_crystal)
	var float_nonempty := 0
	for i in range(30):
		spawner.burst_drops.clear()
		var fs := CrystalFloatstone.new()
		root.add_child(fs)
		fs._rng.seed = 3000 + i
		InteractionResolver.resolve(fs, {"damage_strength": 10.0}, {"source": "test", "direct": true})
		var has_sec := false
		for d in spawner.burst_drops:
			if d["item_id"] in ["mat_parts", "mat_crystal"]:
				has_sec = true
		if has_sec:
			float_nonempty += 1
		if is_instance_valid(fs):
			fs.queue_free()
	_check(float_nonempty == 30, "CrystalFloatstone never drops empty (30/30, got %d)" % float_nonempty)

	# 4. AncientLaserPillar: bonus 30% core/wand_module drop
	var pillar_bonus := 0
	for i in range(40):
		spawner.burst_drops.clear()
		var pillar := AncientLaserPillar.new()
		root.add_child(pillar)
		pillar.mode = AncientLaserPillar.Mode.IDLE_NIGHT
		pillar._rng.seed = 4000 + i
		InteractionResolver.resolve(pillar, {"damage_strength": 20.0}, {"source": "test", "direct": true})
		for d in spawner.burst_drops:
			var def := ItemDatabase.get_item(String(d["item_id"]))
			if d["item_id"] == "mat_ancient_core" or (def != null and def.category == "wand_module"):
				pillar_bonus += 1
		if is_instance_valid(pillar):
			pillar.queue_free()
	_check(pillar_bonus > 3 and pillar_bonus < 26, "AncientLaserPillar rolls ~30%% bonus core/module (%d/40)" % pillar_bonus)

	# 5. AncientPatroller: guaranteed ancient_core + guaranteed secondary + guaranteed wand_module
	var patroller_complete := 0
	for i in range(15):
		spawner.burst_drops.clear()
		var pat := AncientPatroller.new()
		root.add_child(pat)
		pat.setup()
		pat._rng.seed = 5000 + i
		InteractionResolver.resolve(pat, {"damage_strength": 50.0}, {"source": "test", "direct": true})
		var has_core := false
		var has_sec := false
		var has_mod := false
		for d in spawner.burst_drops:
			var iid := String(d["item_id"])
			var def := ItemDatabase.get_item(iid)
			if iid == "mat_ancient_core":
				has_core = true
			elif iid in ["mat_metal", "mat_parts", "mat_crystal"]:
				has_sec = true
			elif def != null and def.category == "wand_module":
				has_mod = true
		if has_core and has_sec and has_mod:
			patroller_complete += 1
		if is_instance_valid(pat):
			pat.queue_free()
	_check(patroller_complete == 15, "AncientPatroller always drops core + secondary + wand_module (15/15, got %d)" % patroller_complete)

	spawner.free()
