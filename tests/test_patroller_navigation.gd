extends SceneTree

const Patroller := preload("res://scripts/world/ancient_patroller.gd")
const Court := preload("res://scripts/world/ancient_courtyard.gd")
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	if not ok:
		failures += 1

func frames(n: int) -> void:
	for i in n:
		await physics_frame

func run() -> void:
	var level := Node3D.new()
	root.add_child(level)
	var gen := BiomeWorldGenerator.new()
	gen.configure(WorldDefinition.create_world_a(779340), 779340)
	gen.build_world_sync(level, null, true)
	var court := gen.courtyard
	var sentry = court.root.get_node("AncientPatroller")
	var altar := get_first_node_in_group("cognition_altars") as Node3D
	var player: PlayerController = preload("res://scenes/player/player.tscn").instantiate()
	var stats := SlimeStats.new()
	level.add_child(stats)
	level.add_child(player)
	player.setup(stats, null, null)
	var origin := court.root.to_global(court.local_ground(Court.ALTAR + Vector2(-3.8, 1.02), gen.sample_height))
	var target := court.root.to_global(court.local_ground(Court.ALTAR + Vector2(3.8, 1.02), gen.sample_height))
	sentry.global_position = origin + Vector3.UP * 0.02
	player.reset_position(target + Vector3.UP * 0.02)
	var stuck_time := 0.0
	var phases: Array[int] = []
	var hits := 0
	var closest := INF
	var max_step := 0.0
	var prior: Vector3 = sentry.global_position
	for i in 750:
		await physics_frame
		if phases.is_empty() or phases[-1] != sentry.mode:
			phases.append(sentry.mode)
			if sentry.mode == Patroller.Mode.STUN and stats.mass >= 100.0:
				hits += 1
		var p: Vector3 = altar.to_local(sentry.global_position)
		# Exact altar-cylinder to square-shell distance in their shared local basis.
		var gap := Vector2(maxf(0, absf(p.x) - 0.525), maxf(0, absf(p.z) - 0.525)).length() - 0.73
		closest = minf(closest, gap)
		if gap < 0.05:
			stuck_time += 1.0 / Engine.physics_ticks_per_second
		var step := Vector2(sentry.global_position.x - prior.x, sentry.global_position.z - prior.z).length()
		max_step = maxf(max_step, step)
		prior = sentry.global_position
		if stats.mass < 100.0:
			break
	check(stats.mass < 100.0 and hits == 0 and stuck_time < 1.0, "A visible player beyond the altar edge is reached without ramming or wedging against the altar (stuns %d, touching %.2fs)" % [hits, stuck_time])
	check(closest > -0.04 and max_step < 0.4, "The full shell stays outside the real altar with continuous physical movement (clearance %.3f m, max step %.3f m)" % [closest, max_step])
	check(phases.has(Patroller.Mode.ALIGN) and phases.has(Patroller.Mode.WINDUP) and phases.has(Patroller.Mode.RUSH), "Altar detour preserves alignment, locked windup and charge")
	var second_hits := []
	stats.direct_damage_taken.connect(func(_amount: float, source: String):
		if source == "古代巡逻者冲撞":
			second_hits.append(source))
	var advanced := false
	var release_seen := false
	var first_direction: Vector3 = sentry.rush_dir
	var contact_position: Vector3 = sentry.global_position
	for i in 750:
		await physics_frame
		if sentry.mode == Patroller.Mode.RUSH and sentry.rush_dir.is_equal_approx(first_direction):
			advanced = advanced or (sentry.global_position - contact_position).dot(first_direction) > 0.8
		if sentry.mode != Patroller.Mode.RUSH and not sentry.get_collision_exceptions().has(player):
			release_seen = true
		if not second_hits.is_empty():
			break
	check(advanced and release_seen and second_hits.size() == 1, "In the real court a charge travels beyond first contact, restores collision, then hits again on a fresh charge")
	# Pursuit can lose sight across the solid core, leaving a remembered position
	# reachable only by following the same baked map the Slime uses.
	sentry.queue_free()
	await frames(2)
	var seeker := Patroller.new()
	var from := court.local_ground(Court.ALTAR + Vector2(-3.8, 0.05), gen.sample_height)
	var memory := court.root.to_global(court.local_ground(Court.ALTAR + Vector2(3.8, 0.05), gen.sample_height))
	seeker.position = from + Vector3.UP * 0.02
	court.root.add_child(seeker)
	seeker.setup()
	player.reset_position(court.root.to_global(Vector3(0.0, 0.2, 35.0)))
	await frames(8)
	seeker.last_seen = memory
	seeker._start_search()
	var detour := 0.0
	var closest_to_memory := INF
	for i in 370:
		await physics_frame
		detour = maxf(detour, absf(altar.to_local(seeker.global_position).z))
		var offset := seeker.global_position - memory
		closest_to_memory = minf(closest_to_memory, Vector2(offset.x, offset.z).length())
		if closest_to_memory < 0.42:
			break
	check(closest_to_memory < 0.42 and detour > 1.20, "Following a last-seen point uses the shared navmesh to clear the altar's solid centre (detour %.2f m, approached within %.2f m)" % [detour, closest_to_memory])
	seeker.queue_free()
	await frames(2)
	await check_chest_reacquisition(gen, player, stats)
	level.free()
	await frames(3)
	await check_rush_profile()
	quit(1 if failures else 0)

func check_chest_reacquisition(gen: BiomeWorldGenerator, player: PlayerController, stats: SlimeStats) -> void:
	var court := gen.courtyard
	var chest_origin := Court.ALTAR + Vector2(0.0, 6.0)
	var chest := preload("res://scenes/world/treasure_chest.tscn").instantiate()
	chest.position = court.local_ground(chest_origin, gen.sample_height)
	court.root.add_child(chest)
	var sentry := Patroller.new()
	sentry.position = court.local_ground(chest_origin + Vector2(-9.0, 0), gen.sample_height) + Vector3.UP * 0.02
	court.root.add_child(sentry)
	sentry.setup()
	var hidden := court.root.to_global(court.local_ground(chest_origin + Vector2(3.2, 0), gen.sample_height))
	sentry.position = court.local_ground(chest_origin + Vector2(-3.2, 0), gen.sample_height) + Vector3.UP * 0.02
	var visible := court.root.to_global(court.local_ground(chest_origin + Vector2(-1.8, 0.35), gen.sample_height))
	player.reset_position(hidden + Vector3.UP * 0.02)
	await frames(30)
	check(sentry.mode == Patroller.Mode.DORMANT and not sentry._seen, "A chest blocks initial sight of the player")
	player.reset_position(visible + Vector3.UP * 0.02)
	for i in 30:
		await physics_frame
		if sentry.mode == Patroller.Mode.WAKING:
			break
	check(sentry.mode == Patroller.Mode.WAKING, "The patroller wakes when the player steps out from behind the chest")
	player.reset_position(hidden + Vector3.UP * 0.02)
	var searched := false
	var wound_up := false
	var mass := stats.mass
	for i in 600:
		await physics_frame
		searched = searched or sentry.mode == Patroller.Mode.SEARCH
		wound_up = wound_up or sentry.mode in [Patroller.Mode.WINDUP, Patroller.Mode.SLAM_WINDUP]
		if stats.mass < mass:
			break
	check(searched and wound_up and stats.mass < mass, "The patroller searches around a live chest, regains sight and lands a telegraphed attack")

func check_rush_profile() -> void:
	var floor_body := StaticBody3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(60, 1, 60)
	var collider := CollisionShape3D.new()
	collider.shape = box
	floor_body.position.y = -0.5
	floor_body.add_child(collider)
	root.add_child(floor_body)
	await check_resource_lane()
	var initial_ticks := Engine.physics_ticks_per_second
	for ticks in [30, 60, 120]:
		Engine.physics_ticks_per_second = ticks
		var miss := await sample_rush(false)
		var hit := await sample_rush(true)
		var coast_hit := await sample_rush(true, 5.2)
		check(coast_hit.hits == 1 and coast_hit.released and coast_hit.track == hit.track,
				"%s Hz · a late hit damages once without changing the charge" % ticks)
		check(hit.impact >= 25.0 and coast_hit.impact < 8.0 and coast_hit.air < 0.6 and coast_hit.fall == 0.0
				and hit.travel > coast_hit.travel * 2.0 and coast_hit.travel > 0.1,
				"%s Hz · peak contact does %.1f damage and launches %.2f m horizontally, coast contact does %.1f damage and launches %.2f m horizontally" %
				[ticks, hit.impact, hit.travel, coast_hit.impact, coast_hit.travel])
		var track: PackedFloat32Array = hit.track
		var reference: PackedFloat32Array = miss.track
		var error := 0.0
		if track.size() == reference.size():
			for i in track.size():
				error = maxf(error, absf(track[i] - reference[i]))
		else:
			error = INF
		check(error < 0.02 and hit.beyond and hit.hits == 1 and miss.hits == 0,
				"%s Hz · empty and hit runs have the same displacement every tick, with one pass-through hit (max %.4f m)" % [ticks, error])
		check(hit.air > 3.5 and hit.fall > 0.0 and hit.released, "%s Hz · the Slime is launched, lands with fall damage and normal collision resumes" % ticks)
		var peak := float(ticks) * (track[roundi(0.22 * ticks)] - track[roundi(0.22 * ticks) - 1])
		var late := float(ticks) * (track[roundi(0.95 * ticks)] - track[roundi(0.95 * ticks) - 1])
		check(peak > 14.0 and late < peak * 0.25 and absf(track[-1] - Patroller.rush_distance(Patroller.RUSH_TIME)) < 0.045,
				"%s Hz · rapid powered stroke and damped coast cover %.3f m (peak %.2f, coast %.2f m/s)" % [ticks, track[-1], peak, late])
	Engine.physics_ticks_per_second = initial_ticks
	floor_body.free()

func check_resource_lane() -> void:
	var lane := Node3D.new()
	root.add_child(lane)
	var stats := SlimeStats.new()
	lane.add_child(stats)
	var player: PlayerController = preload("res://scenes/player/player.tscn").instantiate()
	lane.add_child(player)
	player.setup(stats, null, null)
	player.reset_position(Vector3(3, 0.04, 0))
	var sentry := Patroller.new()
	sentry.position = Vector3(-4, 0.02, 0)
	lane.add_child(sentry)
	sentry.setup()
	var rock := ResourceNode.new()
	rock.item_id = "mat_pebble"
	rock.position.x = -1.5
	lane.add_child(rock)
	var wreck := ResourceNode.new()
	wreck.item_id = "mat_parts"
	lane.add_child(wreck)
	var ore := ResourceNode.new()
	ore.item_id = "mat_crystal"
	ore.position.x = 1.5
	lane.add_child(ore)
	await frames(30)
	check(sentry.mode == Patroller.Mode.DORMANT and not sentry._sweep_clear(sentry.position, player.position, true, true),
			"Hard ore behind two breakables still blocks sight and the shell")
	ore.free()
	# A resource that accepts impact still blocks the lane if it will survive.
	var bush := ResourceNode.new()
	bush.item_id = ResourceNode.EXTENSION_LEAF
	bush.position.x = 1.5
	lane.add_child(bush)
	await frames(16)
	check(not sentry._seen and not bush.can_break_with_ram(), "A full-health two-hit shrub blocks the lane")
	InteractionResolver.resolve(bush, {"cut": bush.max_hp})
	check(bush.can_break_with_ram() and sentry._route(player.position).size() == 2,
			"Route goes straight through the damaged shrub once one ram can clear it")
	var wound_up := false
	for i in 190:
		await physics_frame
		if sentry.mode == Patroller.Mode.WINDUP:
			wound_up = wound_up or sentry.position.distance_to(Vector3(-4, 0, 0)) < 0.15
		if stats.mass < 100:
			break
	check(wound_up and not is_instance_valid(rock) and not is_instance_valid(wreck) and not is_instance_valid(bush) and stats.mass < 100,
			"Patroller winds up in place, smashes a rock and wreck, and reaches the player in one charge")
	lane.free()
	await frames(2)

func sample_rush(collide: bool, player_x := -1.25) -> Dictionary:
	var lane := Node3D.new()
	root.add_child(lane)
	var stats := SlimeStats.new()
	lane.add_child(stats)
	var slime: PlayerController = preload("res://scenes/player/player.tscn").instantiate()
	lane.add_child(slime)
	slime.setup(stats, null, null)
	slime.reset_position(Vector3(player_x, 0.04, 0 if collide else 4))
	var block := Patroller.new()
	block.position = Vector3(-4, 0.02, 0)
	lane.add_child(block)
	block.setup()
	await frames(5)
	var damages := []
	stats.direct_damage_taken.connect(func(amount: float, source: String): damages.append([amount, source]))
	block._player = slime
	block.rush_dir = Vector3.RIGHT
	block._enter(Patroller.Mode.RUSH)
	var start := block.position
	var track := PackedFloat32Array([0.0])
	var air := 0.0
	var beyond := false
	var travel := 0.0
	for i in Engine.physics_ticks_per_second * 2:
		await physics_frame
		track.append(block.position.x - start.x)
		air = maxf(air, slime.position.y)
		travel = maxf(travel, slime.position.x - player_x)
		if collide and block.position.x > slime.position.x and block.mode == Patroller.Mode.RUSH:
			beyond = true
		if block.mode != Patroller.Mode.RUSH:
			break
	await frames(3)
	var released := not block.get_collision_exceptions().has(slime) and not slime.get_collision_exceptions().has(block)
	block.set_physics_process(false)
	await frames(Engine.physics_ticks_per_second)
	var hits := 0
	var fall := 0.0
	var impact := 0.0
	for damage in damages:
		if damage[1] == "古代巡逻者冲撞":
			hits += 1
			impact += damage[0]
		elif damage[1] == "高处坠落":
			fall += damage[0]
	lane.free()
	await frames(2)
	return {"track": track, "air": air, "hits": hits, "fall": fall, "beyond": beyond, "released": released, "impact": impact, "travel": travel}
