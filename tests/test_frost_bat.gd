extends SceneTree

const FrostBatScript := preload("res://scripts/world/frost_bat.gd")
const NightSpawnerScript := preload("res://scripts/world/night_creature_spawner.gd")
const EcoFaction := preload("res://scripts/core/eco_faction.gd")
const MeleeSweep := preload("res://scripts/interaction/melee_sweep.gd")
const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")


class DummyPlayer extends CharacterBody3D:
	var damage_taken: float = 0.0
	var frost_received: float = 0.0
	var launch_impulse: Vector3 = Vector3.ZERO
	var hit_sources: Array[String] = []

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

	func get_interaction_responses(_context: Dictionary) -> Dictionary:
		return {
			"impact": 1.0,
			InteractionResolver.DAMAGE_STRENGTH: 1.0,
			"frost": 1.0,
		}

	func apply_interaction(accepted: Dictionary, context: Dictionary) -> Dictionary:
		var applied := {}
		if accepted.has(InteractionResolver.DAMAGE_STRENGTH):
			var dmg := InteractionResolver.damage_points(float(accepted[InteractionResolver.DAMAGE_STRENGTH]))
			damage_taken += dmg
			applied[InteractionResolver.DAMAGE_STRENGTH] = dmg
		if accepted.has("impact"):
			var imp := float(accepted["impact"])
			damage_taken += imp
			applied["impact"] = imp
		if accepted.has("frost"):
			var f := float(accepted["frost"])
			frost_received += f
			applied["frost"] = f
		var src := String(context.get("source", ""))
		if not src.is_empty():
			hit_sources.append(src)
		return applied

	func launch_from_trap(impulse: Vector3) -> void:
		launch_impulse = impulse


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


func make_arena(player_pos: Vector3 = Vector3.ZERO) -> Dictionary:
	var arena := Node3D.new()
	root.add_child(arena)
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200.0, 1.0, 200.0)
	col.shape = box
	floor_body.position.y = -0.5
	floor_body.add_child(col)
	arena.add_child(floor_body)

	var player := DummyPlayer.new()
	player.position = player_pos
	arena.add_child(player)
	return {"arena": arena, "player": player}


func run() -> void:
	var prev_daylight := DayNightController.current_daylight

	await test_hover_faction_hover_info_and_frost_immunity()
	await test_distance_tiers_aggro_wander_and_dormant()
	await test_close_range_melee_attack_applies_frost()
	await test_mid_range_dash_attack_applies_frost()
	await test_water_fear_hover_linger_and_disengage()
	await test_dawn_retreat_and_despawn()
	await test_night_spawner_night_only_and_offscreen()

	DayNightController.current_daylight = prev_daylight
	quit(1 if failures > 0 else 0)


func test_hover_faction_hover_info_and_frost_immunity() -> void:
	var dnc := DayNightController.new()
	dnc.set_time_hours(22.0)

	var env := make_arena(Vector3(50.0, 0.0, 50.0))
	var arena: Node3D = env["arena"]

	var bat: FrostBatScript = FrostBatScript.new()
	bat.position = Vector3(0.0, 0.85, 0.0)
	arena.add_child(bat)
	bat.setup()

	await frames(25)

	check(bat.global_position.y >= 0.55 and bat.global_position.y <= 1.25,
		"FrostBat hovers at low altitude (y=%.2f)" % bat.global_position.y)
	check(MeleeSweep.within_vertical_reach(bat.global_position.y),
		"FrostBat hover height is within MeleeSweep vertical reach")
	check(EcoFaction.get_faction(bat) == EcoFaction.FAUNA, "FrostBat has EcoFaction.FAUNA")
	check(bat.is_in_group("frost_bats") and bat.is_in_group("creatures") and bat.is_in_group("enemies")
		and bat.is_in_group("collapse_enemies") and bat.is_in_group("interactables"),
		"FrostBat belongs to all required groups")

	var info := bat.get_hover_info(true)
	check(String(info.get("title", "")) == "寒霜蝙蝠", "Hover info title is 寒霜蝙蝠")
	check(String(info.get("body", "")).contains("70 / 70"), "Detailed hover info includes HP")

	var responses := bat.get_interaction_responses({})
	check(not responses.has("frost"), "FrostBat excludes frost from interaction responses")
	check(responses.has(StatusEffects.BURNING), "FrostBat accepts burning")

	# Direct frost interaction is ignored.
	bat.apply_interaction({"frost": 0.8}, {"source": "test_frost"})
	check(bat.effects.get_strength("frost") == 0.0, "FrostBat ignores direct frost interaction (0 frost)")

	# Burning and damage still apply normally.
	bat.apply_interaction({StatusEffects.BURNING: 0.6, "impact": 10.0}, {"source": "test_fire"})
	check(bat.effects.get_strength(StatusEffects.BURNING) > 0.0, "FrostBat can be burned")
	check(is_equal_approx(bat.hp, FrostBatScript.MAX_HP - 10.0), "FrostBat takes normal impact damage")

	dnc.free()
	arena.free()
	await frames(2)


func test_distance_tiers_aggro_wander_and_dormant() -> void:
	var dnc := DayNightController.new()
	dnc.set_time_hours(23.0)

	# 1) Far player (> SLEEP_RANGE) -> bat enters DORMANT and stops moving.
	var env := make_arena(Vector3(42.0, 0.0, 0.0))
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]

	var bat: FrostBatScript = FrostBatScript.new()
	bat.position = Vector3(0.0, FrostBatScript.HOVER_HEIGHT, 0.0)
	arena.add_child(bat)
	bat.setup()

	await frames(6)
	check(bat.mode == FrostBatScript.Mode.DORMANT,
		"Far player (> SLEEP_RANGE): FrostBat enters Mode.DORMANT (got %d)" % bat.mode)
	check(bat.velocity.length() < 0.01,
		"Dormant FrostBat has zero velocity")

	# 2) Player moves to mid-range (AGGRO_RANGE < dist <= ACTIVE_RANGE) -> wakes into WANDER, not SWOOP.
	player.position = Vector3(20.0, 0.0, 0.0)
	await frames(45)
	check(bat.mode == FrostBatScript.Mode.WANDER,
		"Mid-range player (20m): FrostBat wakes into Mode.WANDER instead of chasing (got %d)" % bat.mode)

	# 3) Player moves within AGGRO_RANGE (outside DASH_MAX_RANGE) -> enters SWOOP.
	player.position = bat.global_position + Vector3(11.5, 0.0, 0.0)
	player.position.y = 0.0
	await frames(10)
	check(bat.mode == FrostBatScript.Mode.SWOOP,
		"Close player (11.5m <= AGGRO_RANGE): FrostBat aggros into Mode.SWOOP (got %d)" % bat.mode)

	# 4) Player pulls away beyond AGGRO_LEASH_RANGE -> disengages back to WANDER.
	player.position = bat.global_position + Vector3(22.0, 0.0, 0.0)
	player.position.y = 0.0
	await frames(10)
	check(bat.mode == FrostBatScript.Mode.WANDER,
		"Player leaves AGGRO_LEASH_RANGE (22m): FrostBat disengages back to Mode.WANDER (got %d)" % bat.mode)

	# 5) Player moves far beyond SLEEP_RANGE -> enters DORMANT again.
	player.position = bat.global_position + Vector3(42.0, 0.0, 0.0)
	player.position.y = 0.0
	await frames(10)
	check(bat.mode == FrostBatScript.Mode.DORMANT,
		"Player leaves SLEEP_RANGE (42m): FrostBat returns to Mode.DORMANT (got %d)" % bat.mode)

	dnc.free()
	arena.free()
	await frames(2)


func test_close_range_melee_attack_applies_frost() -> void:
	var dnc := DayNightController.new()
	dnc.set_time_hours(23.0)

	var env := make_arena(Vector3(0.0, 0.0, 0.0))
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]

	var bat: FrostBatScript = FrostBatScript.new()
	bat.position = Vector3(0.0, FrostBatScript.HOVER_HEIGHT, -2.2)
	arena.add_child(bat)
	bat.setup()

	var saw_melee_windup := false
	var saw_melee_strike := false
	for _i in 90:
		await physics_frame
		if bat.mode == FrostBatScript.Mode.MELEE_WINDUP:
			saw_melee_windup = true
		elif bat.mode == FrostBatScript.Mode.MELEE_STRIKE:
			saw_melee_strike = true
		if player.damage_taken > 0.0 and player.frost_received > 0.0:
			break

	check(saw_melee_windup, "Close-range target triggers MELEE_WINDUP")
	check(saw_melee_strike, "MELEE_WINDUP transitions to MELEE_STRIKE")
	check(player.damage_taken >= FrostBatScript.MELEE_DAMAGE - 0.1,
		"MELEE_STRIKE deals damage (got %.2f)" % player.damage_taken)
	check(player.frost_received >= FrostBatScript.MELEE_FROST - 0.01,
		"MELEE_STRIKE applies frost to target (got %.2f)" % player.frost_received)
	check(player.launch_impulse.length() > 0.1, "MELEE_STRIKE applies knockback impulse")

	dnc.free()
	arena.free()
	await frames(2)


func test_mid_range_dash_attack_applies_frost() -> void:
	var dnc := DayNightController.new()
	dnc.set_time_hours(23.0)

	var env := make_arena(Vector3(0.0, 0.0, 0.0))
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]

	var bat: FrostBatScript = FrostBatScript.new()
	bat.position = Vector3(0.0, FrostBatScript.HOVER_HEIGHT, -6.5)
	arena.add_child(bat)
	bat.setup()

	var saw_dash_windup := false
	var saw_dash_rush := false
	for _i in 150:
		await physics_frame
		if bat.mode == FrostBatScript.Mode.DASH_WINDUP:
			saw_dash_windup = true
		elif bat.mode == FrostBatScript.Mode.DASH_RUSH:
			saw_dash_rush = true
		if player.damage_taken > 0.0 and player.frost_received > 0.0:
			break

	check(saw_dash_windup, "Mid-range target triggers DASH_WINDUP")
	check(saw_dash_rush, "DASH_WINDUP transitions to DASH_RUSH")
	check(player.damage_taken >= FrostBatScript.DASH_DAMAGE - 0.1,
		"DASH_RUSH deals damage (got %.2f)" % player.damage_taken)
	check(player.frost_received >= FrostBatScript.DASH_FROST - 0.01,
		"DASH_RUSH applies frost to target (got %.2f)" % player.frost_received)

	dnc.free()
	arena.free()
	await frames(2)


class StubPondWorld extends Node:
	func _ready() -> void:
		add_to_group("world_controller")

	func get_ground_height_at(pos: Vector3) -> float:
		# Pond occupies radius <= 8m around origin with deep lakebed at -2.2m
		if Vector2(pos.x, pos.z).length() <= 8.0:
			return -2.2
		return 0.0

	func get_water_depth_at(pos: Vector3) -> float:
		if Vector2(pos.x, pos.z).length() <= 8.0:
			return maxf(0.0, WorldController.WATER_LEVEL - (-2.2))
		return 0.0


func test_water_fear_hover_linger_and_disengage() -> void:
	var dnc := DayNightController.new()
	dnc.set_time_hours(23.0)

	var env := make_arena(Vector3(0.0, WorldController.WATER_LEVEL - 0.15, 0.0))
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var world_stub := StubPondWorld.new()
	arena.add_child(world_stub)

	var bat: FrostBatScript = FrostBatScript.new()
	bat.position = Vector3(0.0, WorldController.WATER_LEVEL + 0.9, -2.5)
	arena.add_child(bat)
	bat.setup()

	var min_y := INF
	var attacked_in_water := false
	# Simulate ~4.2 seconds (255 frames @ 60Hz): > WATER_LINGER_DURATION (3.2s)
	for _i in 255:
		await physics_frame
		min_y = minf(min_y, bat.global_position.y)
		if bat.mode in [FrostBatScript.Mode.MELEE_WINDUP, FrostBatScript.Mode.MELEE_STRIKE, FrostBatScript.Mode.DASH_WINDUP, FrostBatScript.Mode.DASH_RUSH]:
			attacked_in_water = true

	check(min_y >= WorldController.WATER_LEVEL + 0.35,
		"FrostBat never dives into pond (min_y=%.2f vs water=%.2f)" % [min_y, WorldController.WATER_LEVEL])
	check(not attacked_in_water and player.damage_taken == 0.0,
		"FrostBat does not attack player in water")
	check(bat._water_disengaged,
		"FrostBat loses interest after lingering over water")

	dnc.free()
	arena.free()
	await frames(2)


func test_dawn_retreat_and_despawn() -> void:
	var dnc := DayNightController.new()
	dnc.set_time_hours(23.0)

	var env := make_arena(Vector3(30.0, 0.0, 30.0))
	var arena: Node3D = env["arena"]

	var bat: FrostBatScript = FrostBatScript.new()
	bat.position = Vector3(0.0, FrostBatScript.HOVER_HEIGHT, 0.0)
	arena.add_child(bat)
	bat.setup()
	await frames(4)
	var start_y := bat.global_position.y

	# Advance to morning (daylight = 1.0 >= 0.44).
	dnc.set_time_hours(9.0)
	await frames(8)

	check(is_instance_valid(bat) and bat.mode == FrostBatScript.Mode.RETREAT,
		"Daylight >= 0.44 triggers Mode.RETREAT")
	check(is_instance_valid(bat) and bat.global_position.y > start_y + 0.3,
		"Retreating FrostBat climbs into the sky")

	# Run past RETREAT_DURATION (~2.2s -> ~145 frames at 60Hz).
	for _i in 160:
		await physics_frame
		if not is_instance_valid(bat) or bat.is_queued_for_deletion():
			break

	check(not is_instance_valid(bat) or bat.is_queued_for_deletion(),
		"Retreating FrostBat despawns via queue_free()")

	dnc.free()
	arena.free()
	await frames(2)


func test_night_spawner_night_only_and_offscreen() -> void:
	var dnc := DayNightController.new()
	var env := make_arena(Vector3(0.0, 0.0, 0.0))
	var arena: Node3D = env["arena"]

	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 6.0, 8.0)
	arena.add_child(cam)
	cam.look_at(Vector3(0.0, 0.85, -10.0), Vector3.UP)
	cam.make_current()
	await frames(2)

	# Verify camera helper distinguishes front vs behind.
	var in_front := Vector3(0.0, 0.85, -20.0)
	var behind := Vector3(0.0, 0.85, 25.0)
	check(NightSpawnerScript.is_point_visible_to_camera(cam, in_front),
		"is_point_visible_to_camera returns true for point in frustum")
	check(not NightSpawnerScript.is_point_visible_to_camera(cam, behind),
		"is_point_visible_to_camera returns false for point behind camera")

	var spawner: NightSpawnerScript = NightSpawnerScript.new()
	arena.add_child(spawner)
	spawner.setup(
		arena,
		func(_p: Vector3) -> float: return 0.0,
		func(_p: Vector3) -> float: return 0.0,
		func() -> Camera3D: return cam
	)

	# Daytime: must NOT spawn.
	dnc.set_time_hours(12.0)
	var day_bat := spawner.try_spawn_bat(Vector3.ZERO)
	check(day_bat == null, "NightCreatureSpawner does not spawn during daytime")

	# Nighttime: spawns strictly off-screen and within 18..28m, capped at MAX_ACTIVE_BATS.
	dnc.set_time_hours(22.5)
	var all_offscreen := true
	var all_in_range := true
	var spawned_count := 0
	for _i in range(NightSpawnerScript.MAX_ACTIVE_BATS + 2):
		var bat := spawner.try_spawn_bat(Vector3.ZERO)
		if bat != null:
			spawned_count += 1
			var pos := bat.global_position
			var dist := Vector2(pos.x, pos.z).length()
			if dist < NightSpawnerScript.SPAWN_MIN_DIST - 0.1 or dist > NightSpawnerScript.SPAWN_MAX_DIST + 0.1:
				all_in_range = false
			if NightSpawnerScript.is_point_visible_to_camera(cam, pos):
				all_offscreen = false

	check(spawned_count == NightSpawnerScript.MAX_ACTIVE_BATS,
		"NightCreatureSpawner caps active bats at MAX_ACTIVE_BATS (%d)" % spawned_count)
	check(all_offscreen, "All spawned FrostBats are strictly outside camera frustum")
	check(all_in_range, "All spawned FrostBats are within 18m..28m of player")

	dnc.free()
	arena.free()
	await frames(2)
