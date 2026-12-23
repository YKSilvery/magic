extends SceneTree

const Patroller := preload("res://scripts/world/ancient_patroller.gd")
const Beetle := preload("res://scripts/world/giant_beetle.gd")
const DebugSpawn := preload("res://scripts/world/debug_spawn.gd")
const WorldParticlesScript := preload("res://scripts/visual/world_particles.gd")

class DummyPlayer extends CharacterBody3D:
	var damage_taken := 0.0
	var hits := 0
	var last_impulse := Vector3.ZERO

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
		return {InteractionResolver.DAMAGE_STRENGTH: 1.0}

	func apply_interaction(accepted: Dictionary, _context: Dictionary) -> Dictionary:
		var pts := InteractionResolver.damage_points(float(accepted.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)))
		if pts > 0.0:
			damage_taken += pts
			hits += 1
			return {"damaged": true}
		return {}

	func launch_from_trap(impulse: Vector3) -> void:
		last_impulse = impulse

class LootSpy extends Node:
	var drops: Array = []

	func spawn_burst_loot(item_id: String, count: int, pos: Vector3) -> void:
		drops.append({"item_id": item_id, "count": count, "pos": pos})

	func totals() -> Dictionary:
		var counts := {}
		for drop in drops:
			counts[drop.item_id] = counts.get(drop.item_id, 0) + drop.count
		return counts

class WorldStub extends WorldController:
	var items_parent: Node3D
	func get_world_items_parent() -> Node3D:
		return items_parent

class WaterWorldStub extends Node:
	var water_min_x := 2.0

	func get_water_depth_at(world_pos: Vector3) -> float:
		return 1.5 if world_pos.x >= water_min_x else 0.0

	func is_touching_water(feet: Vector3, footprint: float) -> bool:
		return feet.y <= WorldController.WATER_LEVEL and (feet.x + footprint) >= water_min_x

class CameraShakeSpy extends Node:
	var shakes: Array = []

	func shake_impact_at(source: Vector3, strength: float) -> void:
		shakes.append({"source": source, "strength": strength})

var failures := 0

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
	arena.add_child(player)

	var beetle := Beetle.new()
	arena.add_child(beetle)
	beetle.setup()
	return {"arena": arena, "player": player, "beetle": beetle}

func run() -> void:
	# 1. AncientPatroller HP buff
	check(is_equal_approx(Patroller.MAX_HP, 560.0), "AncientPatroller.MAX_HP == 560.0")

	await test_dormant_and_wander()
	await test_chase_constant_speed_and_drop()
	await test_attack_dodge_and_hit()
	await test_flee_and_counterattack()
	await test_flee_navmesh_obstacle_avoidance()
	await test_size_gait_and_water_handling()
	await test_hit_feedback_and_hp_bars()
	await test_loot_and_collapse()
	await test_debug_spawn_and_world_gen()

	quit(1 if failures > 0 else 0)

func test_dormant_and_wander() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var beetle: Beetle = env["beetle"]

	beetle.global_position = Vector3(0.0, 0.02, 0.0)
	player.global_position = Vector3(Beetle.ACTIVE_RANGE + 10.0, 0.02, 0.0)
	await frames(45)
	check(beetle.mode == Beetle.Mode.DORMANT, "GiantBeetle stays DORMANT when player > ACTIVE_RANGE")

	# Move player between SIGHT and ACTIVE_RANGE
	player.global_position = Vector3((Beetle.SIGHT + Beetle.ACTIVE_RANGE) * 0.5, 0.02, 0.0)
	var entered_wander := false
	var moved_while_wandering := false
	var start_pos := beetle.global_position
	for _i in 360:
		await physics_frame
		if beetle.mode == Beetle.Mode.WANDER:
			entered_wander = true
			if beetle.global_position.distance_to(start_pos) > 0.35:
				moved_while_wandering = true
				break
	check(entered_wander and moved_while_wandering, "GiantBeetle enters WANDER and walks to a nearby point when player is in (SIGHT, ACTIVE_RANGE]")

	arena.free()
	await frames(2)

func test_chase_constant_speed_and_drop() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var beetle: Beetle = env["beetle"]

	beetle.global_position = Vector3(0.0, 0.02, 0.0)
	player.global_position = Vector3(8.5, 0.02, 0.0)
	# Wait for dormant check to wake beetle into CHASE
	await frames(30)
	check(beetle.mode == Beetle.Mode.CHASE, "GiantBeetle enters CHASE when player enters SIGHT")

	var speeds: Array[float] = []
	for _i in 40:
		await physics_frame
		if beetle.mode == Beetle.Mode.CHASE:
			speeds.append(Vector2(beetle.velocity.x, beetle.velocity.z).length())
	var speed_ok := speeds.size() >= 20
	for s in speeds:
		if absf(s - Beetle.CHASE_SPEED) > 0.15:
			speed_ok = false
			break
	check(speed_ok, "GiantBeetle chases at constant CHASE_SPEED (%.2f)" % (speeds[0] if not speeds.is_empty() else 0.0))

	# Move player outside SIGHT (still inside ACTIVE_RANGE)
	player.global_position = Vector3(beetle.global_position.x + Beetle.SIGHT + 5.0, 0.02, 0.0)
	await frames(5)
	check(beetle.mode == Beetle.Mode.WANDER, "GiantBeetle stops chasing and returns to WANDER when player leaves SIGHT")

	arena.free()
	await frames(2)

func test_attack_dodge_and_hit() -> void:
	# Case A: Player dodges away during WINDUP -> takes zero damage
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var beetle: Beetle = env["beetle"]

	beetle.global_position = Vector3(0.0, 0.02, 0.0)
	player.global_position = Vector3(1.5, 0.02, 0.0)
	var saw_windup := false
	var saw_strike := false
	var saw_recovery := false
	var dodged := false
	for _i in 180:
		await physics_frame
		if beetle.mode == Beetle.Mode.WINDUP:
			saw_windup = true
			if not dodged:
				# Sidestep behind/to the side out of locked attack cone
				player.global_position = Vector3(-1.8, 0.02, 2.5)
				dodged = true
		elif beetle.mode == Beetle.Mode.STRIKE:
			saw_strike = true
		elif beetle.mode == Beetle.Mode.RECOVERY:
			saw_recovery = true
			break
	check(saw_windup and saw_strike and saw_recovery and player.hits == 0 and player.damage_taken == 0.0,
		"WINDUP -> STRIKE -> RECOVERY completes and dodging during WINDUP avoids damage")
	arena.free()
	await frames(2)

	# Case B: Player stays in front during WINDUP -> takes ATTACK_DAMAGE
	var env2 := make_arena()
	var arena2: Node3D = env2["arena"]
	var player2: DummyPlayer = env2["player"]
	var beetle2: Beetle = env2["beetle"]

	beetle2.global_position = Vector3(0.0, 0.02, 0.0)
	player2.global_position = Vector3(1.4, 0.02, 0.0)
	for _i in 180:
		await physics_frame
		if beetle2.mode == Beetle.Mode.RECOVERY:
			break
	check(player2.hits == 1 and is_equal_approx(player2.damage_taken, Beetle.ATTACK_DAMAGE),
		"Staying in front of GiantBeetle during WINDUP deals ATTACK_DAMAGE (%.1f)" % player2.damage_taken)
	arena2.free()
	await frames(2)

func test_flee_and_counterattack() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var beetle: Beetle = env["beetle"]

	beetle.global_position = Vector3(0.0, 0.02, 0.0)
	player.global_position = Vector3(5.0, 0.02, 0.0)
	await frames(30)
	# Damage beetle below 30% HP (80 * 0.30 = 24 -> deal 60 damage -> 20 HP)
	InteractionResolver.apply_damage_points(beetle, 60.0, {"source": "test"})
	check(beetle.hp < Beetle.MAX_HP * Beetle.FLEE_HP_RATIO and beetle.mode == Beetle.Mode.FLEE,
		"GiantBeetle enters FLEE when HP drops below 30%% (hp=%.1f)" % beetle.hp)

	var start_dist := beetle.global_position.distance_to(player.global_position)
	var exited_sight := false
	for _i in 480:
		await physics_frame
		if beetle.mode == Beetle.Mode.WANDER:
			exited_sight = true
			break
	var end_dist := beetle.global_position.distance_to(player.global_position)
	check(end_dist >= Beetle.FLEE_SAFE_DIST - 0.5 and exited_sight,
		"GiantBeetle flees well past SIGHT with hysteresis (%.2fm -> %.2fm)" % [start_dist, end_dist])
	check(beetle._wander_target.is_finite(),
		"After fleeing, GiantBeetle transitions into active WANDER instead of freezing")

	# Player steps 1m closer (still outside SIGHT) -> beetle should NOT immediately twitch back into FLEE
	player.global_position += (beetle.global_position - player.global_position).normalized() * 1.5
	await frames(10)
	check(beetle.mode == Beetle.Mode.WANDER,
		"Player stepping slightly closer outside SIGHT does not trigger ping-pong FLEE")

	# Now move player back into SIGHT (not attack range) so beetle flees again, then step into ATTACK_RANGE
	player.global_position = beetle.global_position + Vector3(4.0, 0.0, 0.0)
	await frames(5)
	check(beetle.mode == Beetle.Mode.FLEE, "Low-HP GiantBeetle resumes FLEE when player re-enters SIGHT")

	player.global_position = beetle.global_position + Vector3(1.2, 0.0, 0.0)
	await frames(5)
	check(beetle.mode == Beetle.Mode.WINDUP, "Fleeing GiantBeetle still triggers WINDUP attack when player enters ATTACK_RANGE")

	arena.free()
	await frames(2)

	# Meleeing a beetle below 30% HP during WINDUP should NOT set retaliate chase;
	# after finishing WINDUP -> STRIKE -> RECOVERY it should go straight to FLEE.
	var env_w := make_arena()
	var arena_w: Node3D = env_w["arena"]
	var player_w: DummyPlayer = env_w["player"]
	var beetle_w: Beetle = env_w["beetle"]
	beetle_w.global_position = Vector3(0.0, 0.02, 0.0)
	player_w.global_position = Vector3(1.4, 0.02, 0.0)
	await frames(30)
	check(beetle_w.mode == Beetle.Mode.WINDUP, "Beetle enters WINDUP before melee drop-to-low-HP test")
	InteractionResolver.apply_damage_points(beetle_w, 60.0, {"source": "近战横扫", "direct": true, "melee_attack": true})
	player_w.global_position = Vector3(5.0, 0.02, 0.0)
	var saw_chase_after_recovery := false
	var saw_flee_after_recovery := false
	for _i in 180:
		await physics_frame
		if beetle_w.mode == Beetle.Mode.CHASE:
			saw_chase_after_recovery = true
		if beetle_w.mode == Beetle.Mode.FLEE:
			saw_flee_after_recovery = true
			break
	check(saw_flee_after_recovery and not saw_chase_after_recovery,
		"Meleeing beetle to low HP during WINDUP transitions straight to FLEE after RECOVERY without chasing")
	arena_w.free()
	await frames(2)

func test_flee_navmesh_obstacle_avoidance() -> void:
	# Case A: Baked NavigationRegion3D with a wide wall directly behind the fleeing beetle
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var beetle: Beetle = env["beetle"]

	var wall := StaticBody3D.new()
	wall.collision_layer = 2
	wall.position = Vector3(-2.4, 1.0, 0.0)
	var wall_col := CollisionShape3D.new()
	var wall_box := BoxShape3D.new()
	wall_box.size = Vector3(1.0, 2.0, 7.0)
	wall_col.shape = wall_box
	wall.add_child(wall_col)
	arena.add_child(wall)

	var nav_region := NavigationRegion3D.new()
	var nav_mesh := NavigationMesh.new()
	nav_mesh.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nav_mesh.geometry_collision_mask = 1 | 2
	nav_mesh.agent_radius = 0.55
	nav_mesh.agent_height = 1.0
	nav_mesh.cell_size = 0.25
	nav_mesh.cell_height = 0.25
	nav_mesh.filter_baking_aabb = AABB(Vector3(-30.0, -2.0, -30.0), Vector3(60.0, 8.0, 60.0))
	nav_region.navigation_mesh = nav_mesh
	arena.add_child(nav_region)
	var source_geo := NavigationMeshSourceGeometryData3D.new()
	NavigationServer3D.parse_source_geometry_data(nav_mesh, source_geo, arena)
	NavigationServer3D.bake_from_source_geometry_data(nav_mesh, source_geo)
	nav_region.navigation_mesh = nav_mesh
	await frames(6)

	beetle.global_position = Vector3(0.0, 0.02, 0.0)
	player.global_position = Vector3(5.0, 0.02, 0.0)
	await frames(25)
	InteractionResolver.apply_damage_points(beetle, 60.0, {"source": "test"})
	check(beetle.mode == Beetle.Mode.FLEE, "GiantBeetle enters FLEE before blocking wall (baked navmesh)")

	var max_abs_z := 0.0
	var saw_detour_path := false
	var escaped := false
	for _i in 720:
		await physics_frame
		max_abs_z = maxf(max_abs_z, absf(beetle.global_position.z))
		if beetle._path.size() >= 3:
			saw_detour_path = true
		if beetle.mode == Beetle.Mode.WANDER:
			escaped = true
			break
	var final_dist := beetle.global_position.distance_to(player.global_position)
	check(escaped and final_dist >= Beetle.FLEE_SAFE_DIST - 0.5 and max_abs_z > 3.4 and saw_detour_path,
		"Fleeing GiantBeetle routes around blocking wall via navmesh (dist=%.2fm, max|z|=%.2fm, multi-wp=%s)" % [final_dist, max_abs_z, str(saw_detour_path)])

	arena.free()
	await frames(4)

	# Case B: Unbaked arena (no navmesh) with a blocking wall directly behind the fleeing beetle
	var env2 := make_arena()
	var arena2: Node3D = env2["arena"]
	var player2: DummyPlayer = env2["player"]
	var beetle2: Beetle = env2["beetle"]

	var wall2 := StaticBody3D.new()
	wall2.collision_layer = 2
	wall2.position = Vector3(-2.4, 1.0, 0.0)
	var wall2_col := CollisionShape3D.new()
	var wall2_box := BoxShape3D.new()
	wall2_box.size = Vector3(1.0, 2.0, 6.0)
	wall2_col.shape = wall2_box
	wall2.add_child(wall2_col)
	arena2.add_child(wall2)
	await frames(2)

	beetle2.global_position = Vector3(0.0, 0.02, 0.0)
	player2.global_position = Vector3(5.0, 0.02, 0.0)
	await frames(25)
	InteractionResolver.apply_damage_points(beetle2, 60.0, {"source": "test"})

	var max_abs_z2 := 0.0
	var escaped2 := false
	for _i in 720:
		await physics_frame
		max_abs_z2 = maxf(max_abs_z2, absf(beetle2.global_position.z))
		if beetle2.mode == Beetle.Mode.WANDER:
			escaped2 = true
			break
	var final_dist2 := beetle2.global_position.distance_to(player2.global_position)
	check(escaped2 and final_dist2 >= Beetle.FLEE_SAFE_DIST - 0.5 and max_abs_z2 > 2.8,
		"Fleeing GiantBeetle routes around blocking wall cleanly even without a baked navmesh (dist=%.2fm, max|z|=%.2fm)" % [final_dist2, max_abs_z2])

	arena2.free()
	await frames(2)

func test_size_gait_and_water_handling() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var beetle: Beetle = env["beetle"]

	# 1. Size comparable to player
	check(Beetle.VISUAL_SCALE <= 0.70 and Beetle.BODY_HALF_X <= 0.40 and Beetle.BODY_HEIGHT <= 0.55,
		"GiantBeetle visual scale (%.2f) and hitbox are compact, comparable to player" % Beetle.VISUAL_SCALE)

	# 2. Alternating tripod gait (legs are out-of-phase while moving)
	beetle.global_position = Vector3(0.0, 0.02, 0.0)
	player.global_position = Vector3(8.0, 0.02, 0.0)
	await frames(40)
	var distinct_leg_angles := false
	if beetle._legs.size() == 6:
		var y0: float = beetle._legs[0].rotation.y
		var y1: float = beetle._legs[1].rotation.y
		var y2: float = beetle._legs[2].rotation.y
		var z0: float = beetle._legs[0].rotation.z
		var z1: float = beetle._legs[1].rotation.z
		distinct_leg_angles = (absf(y0 - y1) > 0.05 or absf(z0 - z1) > 0.05) and absf(y0 - y2) > 0.05
	check(distinct_leg_angles, "GiantBeetle 6 legs animate with alternating tripod phases instead of moving in lockstep")

	# 3. Water avoidance when chasing toward a pond
	var water_world := WaterWorldStub.new()
	water_world.add_to_group("world_controller")
	water_world.water_min_x = 1.6
	arena.add_child(water_world)
	beetle._wet_world = water_world
	beetle.global_position = Vector3(0.0, 0.02, 0.0)
	player.global_position = Vector3(5.0, 0.02, 0.0)
	await frames(45)
	check(beetle.global_position.x < water_world.water_min_x + 0.1,
		"GiantBeetle avoids walking into water while chasing (x=%.2f < %.2f)" % [beetle.global_position.x, water_world.water_min_x])

	# 4. Safe water immersion & WorldParticles wet_drip_from for both GiantBeetle and generic CharacterBody3D
	var particles := WorldParticlesScript.new()
	particles.add_to_group("world_particles")
	arena.add_child(particles)
	particles.setup(null, func(x: float, _z: float) -> float: return 1.5 if x >= water_world.water_min_x else 0.0, WorldController.WATER_LEVEL)
	beetle.global_position = Vector3(4.0, WorldController.WATER_LEVEL - 0.35, 0.0)
	await frames(30)
	particles.wet_drip_from(beetle)
	var generic_mob := CharacterBody3D.new()
	arena.add_child(generic_mob)
	generic_mob.global_position = Vector3(4.0, WorldController.WATER_LEVEL + 0.2, 1.0)
	particles.wet_drip_from(generic_mob)
	await frames(10)
	check(beetle.effects.get_strength("wet") > 0.0 and beetle.global_position.y >= WorldController.WATER_LEVEL - 0.55,
		"GiantBeetle & generic creatures handle water contact and wet_drip_from without crashing (wet=%.2f, y=%.2f)" % [beetle.effects.get_strength("wet"), beetle.global_position.y])

	arena.free()
	await frames(2)

func test_hit_feedback_and_hp_bars() -> void:
	check(Beetle.FLEE_SPEED < GameConfig.BASE_GROUND_SPEED * 0.70,
		"GiantBeetle.FLEE_SPEED (%.2f) is well below player BASE_GROUND_SPEED (%.2f)" % [Beetle.FLEE_SPEED, GameConfig.BASE_GROUND_SPEED])

	var env := make_arena()
	var arena: Node3D = env["arena"]
	var beetle: Beetle = env["beetle"]
	var shake_spy := CameraShakeSpy.new()
	shake_spy.add_to_group("impact_camera")
	arena.add_child(shake_spy)

	# Full HP -> overhead HP bar hidden
	check(beetle._hp_bar_mesh != null and not beetle._hp_bar_mesh.visible,
		"GiantBeetle HP bar is hidden at full HP")

	# Direct hit -> shows HP bar, triggers white flash, emits camera shake
	InteractionResolver.resolve(beetle, {"impact": 20.0}, {"source": "空手"})
	var ratio: float = float(beetle._hp_bar_mat.get_shader_parameter("ratio"))
	var flash_now: float = float(beetle._shell_materials[0].get_shader_parameter("hit_flash"))
	check(beetle._hp_bar_mesh.visible and is_equal_approx(ratio, 0.75),
		"GiantBeetle HP bar appears after taking damage with accurate ratio (%.2f)" % ratio)
	check(is_equal_approx(flash_now, 1.0) and shake_spy.shakes.size() == 1,
		"Direct hit on GiantBeetle triggers white hit_flash and camera impact shake")

	# Wait for hit flash to decay
	await frames(15)
	var flash_after: float = float(beetle._shell_materials[0].get_shader_parameter("hit_flash"))
	check(is_zero_approx(flash_after), "GiantBeetle white hit_flash decays back to 0.0")

	# Passive DoT (direct: false) updates HP bar without spamming shake or flash
	var shakes_before := shake_spy.shakes.size()
	InteractionResolver.apply_damage_points(beetle, 10.0, {"source": "燃烧", "direct": false})
	check(shake_spy.shakes.size() == shakes_before and is_zero_approx(float(beetle._shell_materials[0].get_shader_parameter("hit_flash"))),
		"Passive DoT (direct=false) does not spam camera shake or white flash")

	# AncientPatroller overhead HP bar + hit flash + camera shake
	var patroller := Patroller.new()
	arena.add_child(patroller)
	patroller.setup()
	check(patroller._hp_bar_mesh != null and not patroller._hp_bar_mesh.visible,
		"AncientPatroller HP bar is hidden at full HP")
	var shakes_before_patrol := shake_spy.shakes.size()
	InteractionResolver.resolve(patroller, {"pick": 60.0}, {"source": "近战"})
	var p_ratio: float = float(patroller._hp_bar_mat.get_shader_parameter("ratio"))
	var p_flash: float = float(patroller._shell_materials[0].get_shader_parameter("hit_flash"))
	check(patroller._hp_bar_mesh.visible and p_ratio < 0.99 and is_equal_approx(p_flash, 1.0) and shake_spy.shakes.size() > shakes_before_patrol,
		"Direct hit on AncientPatroller shows HP bar (ratio=%.2f), flashes white, and triggers camera shake" % p_ratio)

	arena.free()
	await frames(2)

func test_loot_and_collapse() -> void:
	var spy := LootSpy.new()
	spy.add_to_group("world_loot_spawners")
	root.add_child(spy)

	var arena := Node3D.new()
	root.add_child(arena)
	# Kill 20 beetles to verify 100% drop rate yields mat_beetle_shell on every kill
	for i in 20:
		var b := Beetle.new()
		b.position = Vector3(i * 2.0, 0.0, 0.0)
		arena.add_child(b)
		b.setup()
		InteractionResolver.apply_damage_points(b, 120.0, {"source": "test"})
	await frames(2)
	var all_shell := spy.drops.size() == 20
	for d in spy.drops:
		if d["item_id"] != "mat_beetle_shell" or d["count"] != 1:
			all_shell = false
	check(all_shell, "GiantBeetle drops mat_beetle_shell x1 at 100%% rate (%d/20)" % spy.drops.size())

	# Collapse petrification check
	var b2 := Beetle.new()
	arena.add_child(b2)
	b2.setup()
	b2.advance_collapse(7.5, true)
	check(b2.mode == Beetle.Mode.STONE and b2.collision_layer == 2 and not b2.is_in_group("enemies"),
		"GiantBeetle petrifies cleanly into STONE under collapse exposure")

	arena.free()
	spy.free()
	await frames(2)

func test_debug_spawn_and_world_gen() -> void:
	check(DebugSpawn.SPAWN_TYPES.has("beetle"), "DebugSpawn.SPAWN_TYPES includes 'beetle'")

	# Verify world generation spawns GiantBeetles on Layer 1 grassland
	var level := Node3D.new()
	root.add_child(level)
	var gen := BiomeWorldGenerator.new()
	gen.configure(WorldDefinition.create_world_a(123456), 123456)
	gen.build_world_sync(level, null, true)
	var spawned_count := int(gen.stats.get("giant_beetles", 0))
	var beetles := level.find_children("GiantBeetle_*", "CharacterBody3D", true, false)
	var valid_positions := beetles.size() == spawned_count and spawned_count >= 4
	for b: Node3D in beetles:
		var r := Vector2(b.position.x, b.position.z).length()
		var biome := gen.sample_biome(b.position.x, b.position.z)
		if r < 20.0 or gen.water_depth(b.position.x, b.position.z) > 0.0:
			valid_positions = false
		if biome != BiomeWorldGenerator.BiomeId.CLEARING and biome != BiomeWorldGenerator.BiomeId.GROVE:
			valid_positions = false
	check(valid_positions, "BiomeWorldGenerator spawns %d GiantBeetles on Layer 1 dry grassland (>= 20m from origin)" % spawned_count)
	level.free()
	await frames(2)

	# Verify debug_spawn.create(..., "beetle", ...) works with a minimal GameRoot + WorldController
	var host := Node3D.new()
	root.add_child(host)
	var game_stub := GameRoot.new()
	var world_stub := WorldStub.new()
	world_stub.items_parent = host
	game_stub.world_controller = world_stub
	var ok := DebugSpawn.create(game_stub, "beetle", Vector3(3.0, 0.1, 3.0))
	var debug_beetles := host.find_children("DebugGiantBeetle*", "CharacterBody3D", true, false)
	check(ok and debug_beetles.size() >= 1 and debug_beetles[0].is_in_group("enemies"),
		"DebugSpawn.create(..., 'beetle', ...) spawns an active GiantBeetle")
	world_stub.free()
	game_stub.free()
	host.free()
	await frames(2)
