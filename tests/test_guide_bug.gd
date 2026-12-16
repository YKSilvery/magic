extends SceneTree

const GuideBugScript := preload("res://scripts/world/guide_bug.gd")
const EcoFaction := preload("res://scripts/core/eco_faction.gd")
const WorldStimulus := preload("res://scripts/core/world_stimulus.gd")
const TreasureChestScene := preload("res://scenes/world/treasure_chest.tscn")


class DummyPlayer extends CharacterBody3D:
	func _ready() -> void:
		add_to_group("player")
		collision_layer = 4
		collision_mask = 1 | 2
		var col := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.32
		cap.height = 0.80
		col.shape = cap
		col.position.y = 0.40
		add_child(col)


class LootSpy extends Node:
	var drops: Array = []

	func spawn_burst_loot(item_id: String, count: int, pos: Vector3) -> void:
		drops.append({"item_id": item_id, "count": count, "pos": pos})


var failures: int = 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	if not ok:
		failures += 1


func frames(count: int) -> void:
	for _i in count:
		await physics_frame


func make_arena() -> Dictionary:
	var arena := Node3D.new()
	root.add_child(arena)
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(160.0, 1.0, 160.0)
	col.shape = box
	floor_body.position.y = -0.5
	floor_body.add_child(col)
	arena.add_child(floor_body)

	var player := DummyPlayer.new()
	player.position = Vector3(40.0, 0.02, 40.0)
	arena.add_child(player)
	return {"arena": arena, "player": player}


func run() -> void:
	WorldStimulus.clear()
	WorldStimulus.set_test_clock(100.0)

	await test_spawn_flock_and_faction()
	await test_startle_by_player_stimulus_and_flock_contagion()
	await test_smooth_away_to_rare_resource_transition()
	await test_player_in_between_tangent_detour_and_weave()
	await test_perched_bug_flees_when_player_approaches_and_poi_null_safe()
	await test_ignores_waystone_lanterns()
	await test_hover_info_combat_loot_and_collapse()

	WorldStimulus.clear()
	WorldStimulus.set_test_clock(-1.0)
	quit(1 if failures > 0 else 0)


func test_spawn_flock_and_faction() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261204

	var center := Vector3(4.0, 0.02, -3.0)
	var flock: Array = GuideBugScript.spawn_flock(arena, center, -1, rng)
	check(flock.size() >= 3 and flock.size() <= 5, "spawn_flock default spawns 3-5 bugs (got %d)" % flock.size())

	var shared_id: int = int(flock[0].flock_id)
	var all_valid := shared_id > 0
	var all_fauna := true
	var all_spread_ok := true
	for bug in flock:
		if int(bug.flock_id) != shared_id:
			all_valid = false
		if EcoFaction.get_faction(bug) != EcoFaction.FAUNA:
			all_fauna = false
		var d := Vector2(bug.position.x - center.x, bug.position.z - center.z).length()
		if d < 0.45 or d > 1.65:
			all_spread_ok = false
	check(all_valid, "All bugs in flock share a positive flock_id (%d)" % shared_id)
	check(all_fauna, "All GuideBugs have EcoFaction.FAUNA")
	check(all_spread_ok, "Flock bugs spawn 0.5-1.6m around center")

	var all_parts_unculled := true
	for child in flock[0].find_children("*", "MeshInstance3D", true, false):
		var mi := child as MeshInstance3D
		if mi.visibility_range_end > 0.0:
			all_parts_unculled = false
	check(all_parts_unculled, "All GuideBug visual parts have visibility_range_end == 0 so head/legs never disappear at camera distance")

	arena.free()
	await frames(2)


func test_startle_by_player_stimulus_and_flock_contagion() -> void:
	# Part A: Player proximity startles nearest bug and spreads to flockmates
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var rng := RandomNumberGenerator.new()
	rng.seed = 99

	var flock: Array = GuideBugScript.spawn_flock(arena, Vector3(0.0, 0.02, 0.0), 4, rng)
	# Place one flockmate slightly outside direct player startle radius, but within flock contagion radius.
	flock[0].global_position = Vector3(0.0, 0.02, 0.0)
	flock[1].global_position = Vector3(2.8, 0.02, 0.0)
	player.global_position = Vector3(-3.6, 0.02, 0.0)
	await frames(8)
	var startled_count := 0
	for bug in flock:
		if bug.mode == GuideBugScript.Mode.STARTLED_GUIDE:
			startled_count += 1
	check(startled_count == flock.size(), "Player proximity startles flock and spreads via contagion (%d/%d)" % [startled_count, flock.size()])
	arena.free()
	await frames(2)

	# Part B: WorldStimulus.SOUND startles flock when player is far away
	var env2 := make_arena()
	var arena2: Node3D = env2["arena"]
	var player2: DummyPlayer = env2["player"]
	player2.global_position = Vector3(60.0, 0.02, 60.0)

	var flock2: Array = GuideBugScript.spawn_flock(arena2, Vector3(0.0, 0.02, 0.0), 3, rng)
	await frames(5)
	var all_calm_before := true
	for bug in flock2:
		if bug.mode == GuideBugScript.Mode.STARTLED_GUIDE:
			all_calm_before = false
	check(all_calm_before, "Flock stays calm when player is far and no stimulus is active")

	WorldStimulus.clear()
	WorldStimulus.set_test_clock(200.0)
	WorldStimulus.emit(WorldStimulus.SOUND, Vector3(-4.0, 0.0, 0.0), 12.0, 1.0, 3.0, null)
	await frames(6)
	var sound_startled := 0
	for bug in flock2:
		if bug.mode == GuideBugScript.Mode.STARTLED_GUIDE:
			sound_startled += 1
	check(sound_startled == flock2.size(), "WorldStimulus.SOUND triggers STARTLED_GUIDE across flock (%d/%d)" % [sound_startled, flock2.size()])

	WorldStimulus.clear()
	arena2.free()
	await frames(2)


func test_smooth_away_to_rare_resource_transition() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]

	# Place a crystal ResourceNode closer (10m) and an unopened TreasureChest slightly farther (13m)
	# to verify TreasureChest priority as well!
	var crystal := ResourceNode.new()
	crystal.item_id = "mat_crystal"
	crystal.position = Vector3(8.0, 0.0, -6.0)
	arena.add_child(crystal)

	var chest: Node3D = TreasureChestScene.instantiate()
	chest.position = Vector3(-1.5, 0.0, 12.0)
	arena.add_child(chest)

	var bug: CharacterBody3D = GuideBugScript.new()
	bug.position = Vector3(0.0, 0.02, 0.0)
	arena.add_child(bug)
	bug.setup(Vector3(0.0, 0.02, 0.0), 0)

	# Keep player far first to sample calm lantern glow
	player.global_position = Vector3(50.0, 0.02, 50.0)
	await frames(5)
	var calm_emission: float = float(bug._lantern_mat.get_shader_parameter("emission_strength"))

	# Startle bug from (-3, 0, 0) so initial away_dir is +X, while TreasureChest is at (-1.5, 0, 12) (+Z)
	player.global_position = Vector3(-3.0, 0.02, 0.0)
	var away_dir := Vector3(1.0, 0.0, 0.0)

	var early_dot_ok := false
	var guide_emission: float = 0.0
	var max_frame_turn_deg: float = 0.0
	var prev_dir := Vector3.ZERO
	var arrived := false

	for step in 320:
		await physics_frame
		if bug.mode == GuideBugScript.Mode.STARTLED_GUIDE:
			var vel_flat := Vector3(bug.velocity.x, 0.0, bug.velocity.z)
			if vel_flat.length() > 0.4:
				var dir := vel_flat.normalized()
				if prev_dir.length_squared() > 0.5:
					var ang_deg := rad_to_deg(prev_dir.angle_to(dir))
					max_frame_turn_deg = maxf(max_frame_turn_deg, ang_deg)
				prev_dir = dir
				# During early flee phase (0.12s..0.38s), velocity must point AWAY from threat.
				if bug._flee_elapsed >= 0.12 and bug._flee_elapsed <= 0.38:
					if dir.dot(away_dir) > 0.5:
						early_dot_ok = true
			guide_emission = maxf(guide_emission, float(bug._lantern_mat.get_shader_parameter("emission_strength")))
		elif bug.mode == GuideBugScript.Mode.PERCH_AT_RESOURCE:
			arrived = true
			break

	var dist_to_chest := Vector2(bug.global_position.x - chest.global_position.x, bug.global_position.z - chest.global_position.z).length()
	check(bug._guide_target == chest, "GuideBug prioritizes unopened TreasureChest over crystal ResourceNode")
	check(early_dot_ok, "Early flee velocity points AWAY from threat (dot > 0.5)")
	check(max_frame_turn_deg < 25.0, "Flee->guide transition is silky smooth (max single-frame turn = %.2f deg < 25 deg)" % max_frame_turn_deg)
	check(guide_emission > calm_emission + 1.0, "Tail lantern brightens noticeably when guiding (calm=%.2f -> guide=%.2f)" % [calm_emission, guide_emission])
	check(arrived and dist_to_chest <= 2.35, "GuideBug arrives near TreasureChest and enters PERCH_AT_RESOURCE (dist=%.2fm)" % dist_to_chest)

	arena.free()
	await frames(2)


func test_player_in_between_tangent_detour_and_weave() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]

	# Bug at origin, player directly between bug and rare crystal at (0, 0, 3.0), crystal at (0, 0, 14.0).
	var crystal := ResourceNode.new()
	crystal.item_id = "mat_crystal"
	crystal.position = Vector3(0.0, 0.0, 14.0)
	arena.add_child(crystal)

	var bug: CharacterBody3D = GuideBugScript.new()
	bug.position = Vector3(0.0, 0.02, 0.0)
	arena.add_child(bug)
	bug.setup(Vector3(0.0, 0.02, 0.0), 0)

	player.global_position = Vector3(0.0, 0.02, 3.0)

	var max_abs_x: float = 0.0
	var min_player_dist: float = INF
	var max_frame_turn_deg: float = 0.0
	var prev_dir := Vector3.ZERO
	var arrived := false

	for _step in 420:
		await physics_frame
		var p_dist := Vector2(bug.global_position.x - player.global_position.x, bug.global_position.z - player.global_position.z).length()
		min_player_dist = minf(min_player_dist, p_dist)
		max_abs_x = maxf(max_abs_x, absf(bug.global_position.x))
		if bug.mode == GuideBugScript.Mode.STARTLED_GUIDE:
			var vel_flat := Vector3(bug.velocity.x, 0.0, bug.velocity.z)
			if vel_flat.length() > 0.4:
				var dir := vel_flat.normalized()
				if prev_dir.length_squared() > 0.5:
					max_frame_turn_deg = maxf(max_frame_turn_deg, rad_to_deg(prev_dir.angle_to(dir)))
				prev_dir = dir
		elif bug.mode == GuideBugScript.Mode.PERCH_AT_RESOURCE:
			arrived = true
			break

	var dist_to_crystal := Vector2(bug.global_position.x - crystal.global_position.x, bug.global_position.z - crystal.global_position.z).length()
	check(max_abs_x > 1.2, "Player-in-between causes smooth tangent detour / natural curve (max_abs_x=%.2fm)" % max_abs_x)
	check(min_player_dist > 1.2, "GuideBug curves around player without running through player (min_dist=%.2fm)" % min_player_dist)
	check(max_frame_turn_deg < 25.0, "Detour path has zero abrupt snaps (max turn=%.2f deg)" % max_frame_turn_deg)
	check(arrived and dist_to_crystal <= 2.35, "GuideBug curves around player and reaches crystal ResourceNode (dist=%.2fm)" % dist_to_crystal)

	arena.free()
	await frames(2)


func test_perched_bug_flees_when_player_approaches_and_poi_null_safe() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]

	# Plain Node3D in small_ruin_poi without is_collapsed_disabled property (mimics SmallRuinPOI after chest is opened).
	var poi := Node3D.new()
	poi.position = Vector3(16.0, 0.0, 0.0)
	poi.add_to_group("small_ruin_poi")
	arena.add_child(poi)

	var chest: Node3D = TreasureChestScene.instantiate()
	chest.position = Vector3(0.0, 0.0, 0.0)
	arena.add_child(chest)

	var bug: CharacterBody3D = GuideBugScript.new()
	bug.position = Vector3(1.2, 0.02, 0.0)
	arena.add_child(bug)
	bug.setup(Vector3(1.2, 0.02, 0.0), 0)

	# Simulate bug perched at the chest, then player walks up to the chest.
	bug._guide_target = chest
	bug._enter(GuideBugScript.Mode.PERCH_AT_RESOURCE)
	bug._perch_grace = 0.0
	player.global_position = Vector3(-1.5, 0.02, 0.0)
	await frames(25)

	var dist_from_chest := Vector2(bug.global_position.x - chest.global_position.x, bug.global_position.z - chest.global_position.z).length()
	check(bug.mode == GuideBugScript.Mode.STARTLED_GUIDE, "Perched GuideBug flees into STARTLED_GUIDE when player approaches resource")
	check(bug._guide_target != chest, "Perched GuideBug does not re-target the same resource the player walked up to")
	check(bug._guide_target == poi, "After leaving chest, GuideBug safely chains to small_ruin_poi without null-bool crash")
	check(dist_from_chest > 2.2, "GuideBug actually moves away from the occupied resource (dist=%.2fm)" % dist_from_chest)

	# Also verify opening the chest and having NO other rare resource causes clean flee away from player.
	poi.queue_free()
	await frames(2)
	chest.call("open_chest", false)
	bug.global_position = Vector3(1.0, 0.02, 0.0)
	player.global_position = Vector3(-1.0, 0.02, 0.0)
	bug.startle_from(player.global_position, player, false)
	await frames(35)
	var dist_from_player := Vector2(bug.global_position.x - player.global_position.x, bug.global_position.z - player.global_position.z).length()
	check(bug._guide_target == null and dist_from_player > 3.5,
		"With no other rare resource after chest opens, GuideBug flees cleanly away from player (dist=%.2fm)" % dist_from_player)

	arena.free()
	await frames(2)


func test_ignores_waystone_lanterns() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	player.global_position = Vector3(50.0, 0.02, 50.0)

	var lantern := Node3D.new()
	lantern.position = Vector3(8.0, 0.0, 0.0)
	lantern.add_to_group("waystone_lanterns")
	arena.add_child(lantern)

	var bug: CharacterBody3D = GuideBugScript.new()
	bug.position = Vector3(0.0, 0.02, 0.0)
	arena.add_child(bug)
	bug.setup(Vector3(0.0, 0.02, 0.0), 0)
	await frames(2)

	check(bug.find_nearest_rare_resource() == null, "GuideBug does not select waystone_lanterns when it is the only nearby POI")

	var crystal := ResourceNode.new()
	crystal.item_id = "mat_crystal"
	crystal.position = Vector3(16.0, 0.0, 0.0)
	arena.add_child(crystal)
	await frames(2)

	check(bug.find_nearest_rare_resource() == crystal, "GuideBug ignores closer waystone_lanterns and targets rare crystal ResourceNode")

	var altar := Node3D.new()
	altar.position = Vector3(20.0, 0.0, 0.0)
	altar.add_to_group("cognition_altars")
	arena.add_child(altar)
	await frames(2)

	check(bug.find_nearest_rare_resource() == altar, "GuideBug still prioritizes Tier 2 cognition_altars over Tier 3 rare resource while ignoring waystone_lanterns")

	arena.free()
	await frames(2)


func test_hover_info_combat_loot_and_collapse() -> void:
	var spy := LootSpy.new()
	spy.add_to_group("world_loot_spawners")
	root.add_child(spy)

	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	player.global_position = Vector3(50.0, 0.02, 50.0)

	var bug: CharacterBody3D = GuideBugScript.new()
	bug.position = Vector3(0.0, 0.02, 0.0)
	arena.add_child(bug)
	bug.setup(Vector3(0.0, 0.02, 0.0), 0)

	check(bug.get_collision_layer_value(5) and bug.is_in_group("interactables"), "GuideBug is hover-selectable on layer 5 and in interactables group")

	var brief: Dictionary = bug.get_hover_info(false)
	var detailed: Dictionary = bug.get_hover_info(true)
	check(String(brief.get("title", "")) == "寻宝小虫" and not String(brief.get("body", "")).is_empty(), "get_hover_info(false) returns title and state body")
	check(String(detailed.get("title", "")) == "寻宝小虫" and String(detailed.get("body", "")).contains("稀有资源"), "get_hover_info(true) returns detailed ecological description")

	# Non-lethal damage shows HP bar and startles bug
	check(bug._hp_bar_mesh != null and not bug._hp_bar_mesh.visible, "HP bar hidden at full HP")
	bug.take_damage(10.0, Vector3(-2.0, 0.0, 0.0))
	check(bug._hp_bar_mesh.visible and is_equal_approx(bug.hp, 15.0) and bug.mode == GuideBugScript.Mode.STARTLED_GUIDE,
		"Taking damage updates HP bar and startles GuideBug")

	# Lethal damage drops mat_gel or mat_crystal
	bug.take_damage(30.0, Vector3(-2.0, 0.0, 0.0))
	await frames(2)
	var drop_ok: bool = spy.drops.size() == 1 and (String(spy.drops[0]["item_id"]) in ["mat_gel", "mat_crystal"])
	check(drop_ok, "Killing GuideBug drops mat_gel or mat_crystal (%s)" % (str(spy.drops[0]["item_id"]) if spy.drops.size() > 0 else "none"))

	# Collapse petrification
	var bug2: CharacterBody3D = GuideBugScript.new()
	bug2.position = Vector3(3.0, 0.02, 0.0)
	arena.add_child(bug2)
	bug2.setup(Vector3(3.0, 0.02, 0.0), 0)
	bug2.advance_collapse(6.5, true)
	check(bug2.mode == GuideBugScript.Mode.STONE and bug2.collision_layer == 2 and not bug2.is_in_group("enemies"),
		"GuideBug petrifies cleanly into STONE under collapse exposure")

	arena.free()
	spy.free()
	await frames(2)
