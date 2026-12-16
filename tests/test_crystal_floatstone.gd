extends SceneTree

const Floatstone := preload("res://scripts/world/crystal_floatstone.gd")
const FloatstoneBolt := preload("res://scripts/world/floatstone_bolt.gd")
const BubbleBomb := preload("res://scripts/world/bubble_flower.gd").BubbleBomb
const SporePellet := preload("res://scripts/world/giant_spore_flower.gd").SporePellet
const DebugSpawn := preload("res://scripts/world/debug_spawn.gd")

class DummyPlayer extends CharacterBody3D:
	var damage_taken := 0.0
	var burning_applied := 0.0
	var hits := 0
	var last_source := ""

	func _ready() -> void:
		add_to_group("player")
		collision_layer = 4
		collision_mask = 1 | 2
		var col := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.36
		cap.height = 0.90
		col.shape = cap
		col.position.y = 0.45
		add_child(col)

	func get_interaction_responses(_context: Dictionary) -> Dictionary:
		return {
			InteractionResolver.DAMAGE_STRENGTH: 1.0,
			"burning": 1.0,
		}

	func apply_interaction(accepted: Dictionary, context: Dictionary) -> Dictionary:
		var pts := InteractionResolver.damage_points(float(accepted.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)))
		var burn := float(accepted.get("burning", 0.0))
		if pts > 0.0 or burn > 0.0:
			damage_taken += pts
			burning_applied += burn
			hits += 1
			last_source = String(context.get("source", ""))
			return {"damaged": pts > 0.0, "burning": burn}
		return {}

class LootSpy extends Node:
	var drops: Array = []

	func spawn_burst_loot(item_id: String, count: int, pos: Vector3) -> void:
		drops.append({"item_id": item_id, "count": count, "pos": pos})

class WorldStub extends WorldController:
	var items_parent: Node3D
	func get_world_items_parent() -> Node3D:
		return items_parent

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

	var floatstone := Floatstone.new()
	arena.add_child(floatstone)
	floatstone.setup(Vector3.ZERO)
	return {"arena": arena, "player": player, "floatstone": floatstone}

func run() -> void:
	await test_visual_octahedron_structure()
	await test_wake_windup_fire_recoil_and_lead()
	await test_projectiles_outlive_shooter()
	await test_burst_followup_and_leash_return()
	await test_chase_acceleration_and_return_home()
	await test_hit_feedback_hp_bar_hover_and_collapse()
	await test_loot_distribution_and_debug_spawn()

	quit(1 if failures > 0 else 0)

func test_projectiles_outlive_shooter() -> void:
	var env := make_arena()
	var arena: Node3D = env.arena
	var shooter: CollisionObject3D = env.floatstone
	shooter.set_physics_process(false)
	env.player.position = Vector3(20.0, 0.0, 20.0)
	var bolt := FloatstoneBolt.new()
	var bomb := BubbleBomb.new()
	var pellet := SporePellet.new()
	for shot in [bolt, bomb, pellet]:
		arena.add_child(shot)
	bolt.launch(shooter, Vector3(2.0, 2.0, 0.0), Vector3.DOWN)
	bomb.launch(shooter, Vector3(4.0, 2.0, 0.0), Vector3.ZERO, Vector3(4.0, 0.0, 0.0), 0.6)
	pellet.launch(shooter, Vector3(6.0, 2.0, 0.0), Vector3.ZERO, Vector3(6.0, 0.0, 0.0), 0.6)
	check(bolt.get_shooter() == shooter and bomb.get_shooter() == shooter and pellet.get_shooter() == shooter,
		"Enemy shots can exclude their shooter while it exists")
	shooter.free()
	check(bolt.get_shooter() == null and bomb.get_shooter() == null and pellet.get_shooter() == null,
		"All three shots resolve a freed shooter to null")
	await frames(65)
	check(not is_instance_valid(bolt) and not is_instance_valid(bomb) and not is_instance_valid(pellet),
		"All three shots still land and finish after their shooter is freed")
	arena.free()

func test_visual_octahedron_structure() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var fs: Floatstone = env["floatstone"]

	check(fs._face_meshes.size() == 8 and fs._face_normals.size() == 8,
		"CrystalFloatstone builds 8 distinct octahedron face meshes")
	var all_offset_along_normal := true
	for i in fs._face_meshes.size():
		var m: MeshInstance3D = fs._face_meshes[i]
		var n: Vector3 = fs._face_normals[i]
		var dot := m.position.normalized().dot(n)
		if m.mesh == null or m.position.length() < 0.01 or dot < 0.99:
			all_offset_along_normal = false
	check(all_offset_along_normal,
		"All 8 octahedron faces are offset outward along their unit face normals")
	check(fs._core_mesh != null and fs._core_mat != null and float(fs._core_mat.get_shader_parameter("emission_strength")) > 0.0,
		"CrystalFloatstone has a glowing inner crystal core")
	var matte_ok := true
	for i in 3:
		var mat: ShaderMaterial = fs._shell_materials[i]
		if float(mat.get_shader_parameter("spec_strength")) > 0.001 or float(mat.get_shader_parameter("rim_strength")) > 0.001:
			matte_ok = false
	check(matte_ok and fs._shell_materials[0].get_shader_parameter("albedo_color").is_equal_approx(Color("#c0bda2")),
		"CrystalFloatstone uses matte AncientPatroller stone palette (zero specular/rim)")
	check(is_equal_approx(Floatstone.MAX_HP, 150.0) and is_equal_approx(Floatstone.BOLT_DAMAGE, 12.0) and Floatstone.PREFERRED_MAX_DIST <= 5.5 and Floatstone.BOLT_RANGE <= 10.0,
		"CrystalFloatstone stats (150 HP, 12 bolt dmg, %.1fm max pref dist, %.1fm bolt range) allow head-on trading" % [Floatstone.PREFERRED_MAX_DIST, Floatstone.BOLT_RANGE])

	arena.free()
	await frames(2)

func test_wake_windup_fire_recoil_and_lead() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var fs: Floatstone = env["floatstone"]

	fs.global_position = Vector3(0.0, 0.0, 0.0)
	player.global_position = Vector3(Floatstone.PERCEPTION_RANGE + 5.0, 0.0, 0.0)
	await frames(30)
	check(fs.mode == Floatstone.Mode.DORMANT and fs.global_position.y < 0.25,
		"CrystalFloatstone stays DORMANT and low on ground when player > PERCEPTION_RANGE")

	# Move player inside perception & preferred firing range, moving laterally along +Z
	player.global_position = Vector3(4.8, 0.0, -1.2)
	var lateral_vel := Vector3(0.0, 0.0, 2.0)
	player.velocity = lateral_vel

	var saw_waking := false
	var saw_windup := false
	var saw_body_shake := false
	var min_face_off := 999.0
	var max_face_off := 0.0
	var bolt_fired := false
	var recoil_observed := false
	var bolt_aimed_ahead := false
	var hover_peak_y := 0.0

	for _i in 260:
		await physics_frame
		# Move dummy player smoothly along +Z while keeping velocity set
		player.global_position += lateral_vel * (1.0 / 60.0)
		player.velocity = lateral_vel
		hover_peak_y = maxf(hover_peak_y, fs.global_position.y)

		if fs.mode == Floatstone.Mode.WAKING:
			saw_waking = true
		if fs.mode == Floatstone.Mode.WINDUP:
			saw_windup = true
			var off := fs._face_meshes[0].position.length()
			min_face_off = minf(min_face_off, off)
			max_face_off = maxf(max_face_off, off)
			if Vector2(fs._body_root.position.x, fs._body_root.position.z).length() > 0.01:
				saw_body_shake = true

		if not bolt_fired:
			for child in arena.get_children():
				if child is FloatstoneBolt:
					bolt_fired = true
					var to_player_now := (player.global_position + Vector3.UP * 0.45 - fs._body_root.global_position).normalized()
					var bolt_dir: Vector3 = child.get_direction()
					# Player is moving +Z, so predicted bolt direction must have larger Z than direct line
					bolt_aimed_ahead = bolt_dir.z > to_player_now.z + 0.04
					recoil_observed = fs._recoil_vel.length() > 1.5 and fs._recoil_vel.dot(Vector3(bolt_dir.x, 0.0, bolt_dir.z)) < -1.0
					break
		if bolt_fired and player.hits > 0:
			break

	check(saw_waking and hover_peak_y >= Floatstone.HOVER_HEIGHT * 0.75,
		"CrystalFloatstone wakes and rises to hover height (peak y=%.2f)" % hover_peak_y)
	check(saw_windup and (max_face_off - min_face_off) > 0.04 and saw_body_shake,
		"CrystalFloatstone uses square-wave face motion (span=%.3f) and whole-body shake during WINDUP" % (max_face_off - min_face_off))
	check(bolt_fired and recoil_observed,
		"CrystalFloatstone fires FloatstoneBolt with backward recoil")
	check(bolt_aimed_ahead,
		"FloatstoneBolt leads a moving player using velocity prediction")
	check(player.hits >= 1 and is_equal_approx(player.damage_taken, Floatstone.BOLT_DAMAGE) and player.burning_applied >= Floatstone.BOLT_BURNING - 0.01,
		"FloatstoneBolt hits moving player for %.1f dmg + %.2f burning" % [player.damage_taken, player.burning_applied])

	arena.free()
	await frames(2)

func test_burst_followup_and_leash_return() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var fs: Floatstone = env["floatstone"]

	# 1. Verify burst follow-up probability distribution & 3-shot cap
	var single_shots := 0
	var multi_shots := 0
	var exceeded_cap := false
	for trial in 120:
		fs._burst_shots_fired = 0
		fs._burst_pending = false
		var shots := 0
		while true:
			shots += 1
			fs._finish_shot_and_schedule_next()
			if not fs._burst_pending:
				break
			if shots > Floatstone.MAX_BURST_SHOTS:
				exceeded_cap = true
				break
		if shots == 1:
			single_shots += 1
		else:
			multi_shots += 1
	check(not exceeded_cap and single_shots >= 75 and multi_shots >= 10,
		"Burst follow-up fires ~20%% extra shots capped at 3 (single=%d, multi=%d)" % [single_shots, multi_shots])

	# 2. Verify 0.5s direct burst follow-up actually fires a second bolt in real time
	fs.global_position = Vector3.ZERO
	player.global_position = Vector3(4.8, 0.0, 0.0)
	fs._player = player
	fs._burst_shots_fired = 1
	fs._burst_pending = true
	fs._enter(Floatstone.Mode.COOLDOWN)
	check(is_equal_approx(fs._mode_timer, Floatstone.BURST_INTERVAL),
		"Burst follow-up schedules %.2fs delay in COOLDOWN" % Floatstone.BURST_INTERVAL)
	var bolts_before := 0
	for child in arena.get_children():
		if child is FloatstoneBolt:
			bolts_before += 1
	await frames(int(ceil(Floatstone.BURST_INTERVAL * 60.0)) + 8)
	var bolts_after := 0
	for child in arena.get_children():
		if child is FloatstoneBolt:
			bolts_after += 1
	check(bolts_after > bolts_before,
		"Burst follow-up directly fires another FloatstoneBolt after %.2fs" % Floatstone.BURST_INTERVAL)

	# 3. Verify leash: leaving ruin past MAX_LEASH_RANGE forces RETURN even when player is right beside it
	fs.global_position = Vector3(Floatstone.MAX_LEASH_RANGE + 2.5, Floatstone.HOVER_HEIGHT, 0.0)
	player.global_position = Vector3(Floatstone.MAX_LEASH_RANGE + 5.5, 0.0, 0.0)
	fs._enter(Floatstone.Mode.ENGAGE)
	await frames(5)
	var started_leash_return := fs.mode == Floatstone.Mode.RETURN and fs._returning_from_leash
	# Keep player right beside the returning floatstone inside PERCEPTION_RANGE
	var stayed_in_return := true
	for _i in 60:
		player.global_position = fs.global_position + Vector3(3.0, 0.0, 0.0)
		await physics_frame
		if fs.mode != Floatstone.Mode.RETURN:
			stayed_in_return = false
			break
	check(started_leash_return and stayed_in_return and fs.global_position.x < Floatstone.MAX_LEASH_RANGE + 1.0,
		"CrystalFloatstone abandons player and returns to ruin when past MAX_LEASH_RANGE even if player stays nearby")

	arena.free()
	await frames(2)

func test_chase_acceleration_and_return_home() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var fs: Floatstone = env["floatstone"]

	fs.global_position = Vector3(0.0, 0.0, 0.0)
	player.global_position = Vector3(11.0, 0.0, 0.0)
	# Wake up
	for _i in 75:
		await physics_frame
		if fs.mode == Floatstone.Mode.ENGAGE:
			break
	# Move player beyond PREFERRED_MAX_DIST (10.5) but within SIGHT_RANGE (18.0)
	player.global_position = Vector3(15.5, 0.0, 0.0)
	var speeds: Array[float] = []
	for _i in 45:
		await physics_frame
		speeds.append(Vector2(fs.velocity.x, fs.velocity.z).length())
	var early_speed := speeds[2]
	var late_speed := speeds[-1]
	check(late_speed > early_speed + 0.5 and late_speed <= Floatstone.MAX_MOVE_SPEED + 0.15 and fs.global_position.x > 1.0,
		"CrystalFloatstone smoothly accelerates to chase distant player (early=%.2f -> late=%.2f, x=%.2f)" % [early_speed, late_speed, fs.global_position.x])

	# Move player outside SIGHT_RANGE -> should RETURN home and sink back to DORMANT
	player.global_position = Vector3(45.0, 0.0, 0.0)
	var saw_return := false
	var returned_dormant := false
	for _i in 360:
		await physics_frame
		if fs.mode == Floatstone.Mode.RETURN:
			saw_return = true
		if saw_return and fs.mode == Floatstone.Mode.DORMANT:
			returned_dormant = true
			break
	check(saw_return and returned_dormant and fs.global_position.distance_to(Vector3.ZERO) < 1.8,
		"CrystalFloatstone returns home and re-enters DORMANT when player leaves SIGHT_RANGE")

	arena.free()
	await frames(2)

func test_hit_feedback_hp_bar_hover_and_collapse() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var fs: Floatstone = env["floatstone"]

	var shake_spy := CameraShakeSpy.new()
	shake_spy.add_to_group("impact_camera")
	arena.add_child(shake_spy)

	# Hover info
	var info := fs.get_hover_info(true)
	check(info.get("title", "") == "晶能浮石" and String(info.get("body", "")).contains("150"),
		"get_hover_info returns 晶能浮石 and detailed HP")

	# HPBar hidden at full HP
	check(fs._hp_bar_mesh != null and not fs._hp_bar_mesh.visible,
		"HPBar3D is hidden at full HP")

	# Direct hit -> visible HPBar, white hit_flash, camera shake, wakes from DORMANT
	InteractionResolver.resolve(fs, {"pick": 40.0}, {"source": "近战"})
	var ratio: float = float(fs._hp_bar_mat.get_shader_parameter("ratio"))
	var flash: float = float(fs._shell_materials[0].get_shader_parameter("hit_flash"))
	check(fs._hp_bar_mesh.visible and is_equal_approx(ratio, (150.0 - 48.0) / 150.0) and is_equal_approx(flash, 1.0) and shake_spy.shakes.size() >= 1,
		"Direct pick hit applies 1.2x dmg, shows HPBar3D (ratio=%.2f), flashes white, and shakes camera" % ratio)
	check(fs.mode == Floatstone.Mode.WAKING,
		"Taking damage while DORMANT wakes CrystalFloatstone")

	# Positive heal immunity
	var hp_before_heal := fs.hp
	InteractionResolver.resolve(fs, {"heal": 0.5}, {"source": "药水"})
	check(is_equal_approx(fs.hp, hp_before_heal),
		"CrystalFloatstone is immune to positive healing")

	# Wait for hit_flash decay
	await frames(15)
	check(is_zero_approx(float(fs._shell_materials[0].get_shader_parameter("hit_flash"))),
		"hit_flash decays cleanly back to 0.0")

	# Passive DoT (direct=false) does not spam flash or shake
	var shakes_before := shake_spy.shakes.size()
	InteractionResolver.apply_damage_points(fs, 10.0, {"source": "燃烧", "direct": false})
	check(shake_spy.shakes.size() == shakes_before and is_zero_approx(float(fs._shell_materials[0].get_shader_parameter("hit_flash"))),
		"Passive DoT (direct=false) does not spam camera shake or white flash")

	# Collapse petrification -> STONE
	fs.advance_collapse(7.5, true)
	check(fs.mode == Floatstone.Mode.STONE and fs.collision_layer == 2 and not fs.is_in_group("enemies") and not fs._hp_bar_mesh.visible,
		"CrystalFloatstone petrifies cleanly into STONE and hides HPBar3D")

	arena.free()
	await frames(2)

func test_loot_distribution_and_debug_spawn() -> void:
	var spy := LootSpy.new()
	spy.add_to_group("world_loot_spawners")
	root.add_child(spy)

	var arena := Node3D.new()
	root.add_child(arena)
	var trials := 80
	for i in trials:
		var fs := Floatstone.new()
		fs.position = Vector3(i * 2.5, 0.0, 0.0)
		arena.add_child(fs)
		fs.setup(fs.position)
		InteractionResolver.apply_damage_points(fs, 200.0, {"source": "test"})
	await frames(2)

	var core_count := 0
	var secondary_count := 0
	var unexpected := 0
	for d in spy.drops:
		var id: String = d["item_id"]
		if id == "mat_ancient_core":
			core_count += 1
		elif id == "mat_parts" or id == "mat_crystal":
			secondary_count += 1
		else:
			unexpected += 1
	check(unexpected == 0 and core_count >= 8 and core_count <= 35 and secondary_count >= 25 and secondary_count <= 65,
		"Death loot drops ~25%% mat_ancient_core (%d/%d) and ~55%% mat_parts/mat_crystal (%d/%d)" % [core_count, trials, secondary_count, trials])

	# DebugSpawn check
	check(DebugSpawn.SPAWN_TYPES.get("floatstone", "") == "晶能浮石",
		"DebugSpawn.SPAWN_TYPES includes 'floatstone': '晶能浮石'")
	var host := Node3D.new()
	root.add_child(host)
	var game_stub := GameRoot.new()
	var world_stub := WorldStub.new()
	world_stub.items_parent = host
	game_stub.world_controller = world_stub
	var ok := DebugSpawn.create(game_stub, "floatstone", Vector3(4.0, 0.0, 4.0))
	var spawned := host.find_children("DebugCrystalFloatstone*", "CharacterBody3D", true, false)
	check(ok and spawned.size() >= 1 and spawned[0].is_in_group("enemies"),
		"DebugSpawn.create(..., 'floatstone', ...) spawns an active CrystalFloatstone")

	world_stub.free()
	game_stub.free()
	host.free()
	arena.free()
	spy.free()
	await frames(2)
