# godot --headless --path . --script res://tests/test_pillar_guarded_chest.gd
extends SceneTree

const Pillar := preload("res://scripts/world/ancient_laser_pillar.gd")
const Cage := preload("res://scripts/world/dry_thorn_cage.gd")
const Trench := preload("res://scripts/world/energy_trench.gd")
const ChestScene := preload("res://scenes/world/treasure_chest.tscn")
const TreasureChest := preload("res://scripts/world/treasure_chest.gd")
const WorldStimulus := preload("res://scripts/core/world_stimulus.gd")

const SEEDS := [779340, 905217, 123456, 424242]


class DummyPlayer extends CharacterBody3D:
	var hits := 0

	func _ready() -> void:
		add_to_group("player")
		collision_layer = 4
		collision_mask = 1 | 2
		var col := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.38
		cap.height = 1.40
		col.shape = cap
		col.position.y = 0.70
		add_child(col)

	func get_interaction_responses(_context: Dictionary) -> Dictionary:
		return {InteractionResolver.DAMAGE_STRENGTH: 1.0, "burning": 1.0}

	func apply_interaction(accepted: Dictionary, _context: Dictionary) -> Dictionary:
		if float(accepted.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)) > 0.0:
			hits += 1
		return {"damaged": true}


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


func set_hour(hour: float) -> void:
	var dnc := DayNightController.new()
	var state := dnc.sample_state(hour)
	DayNightController.current_daylight = clampf(float(state["daylight"]), 0.0, 1.0)
	dnc.free()


func run() -> void:
	await test_generation()
	await test_daytime_trigger_chain()
	await test_lid_open_trigger_and_no_retrigger()
	await test_night_unchanged()
	await test_beam_ignites_cage()
	test_guarded_cage_tuning()
	DayNightController.current_daylight = 1.0
	WorldStimulus.clear()
	print("Pillar guarded chest failures: ", failures)
	quit(1 if failures > 0 else 0)


# --- Generation -------------------------------------------------------------

func _chest_signature(gen: BiomeWorldGenerator) -> Array:
	var out := []
	for site in gen.guarded_chest_sites:
		out.append([(site["chest"] as Node3D).position.snapped(Vector3.ONE * 0.001), site["golden"], site["caged"]])
	return out


func test_generation() -> void:
	var pillars_total := 0
	var guarded_total := 0
	var golden_total := 0
	var normal_total := 0
	var normal_caged := 0
	for s in SEEDS:
		var def := WorldDefinition.create_world_a(s)
		var gen := BiomeWorldGenerator.new()
		gen.configure(def, s)
		var world := gen._create_world_scaffold()
		root.add_child(world)
		gen._populate_biomes(world)
		gen._build_grass_field(world)
		await frames(2)

		var pillars: int = int(gen.stats.get("ancient_laser_pillars", 0))
		var sites := gen.guarded_chest_sites
		pillars_total += pillars
		guarded_total += sites.size()
		check(sites.size() >= 1 and sites.size() < pillars or (pillars <= 2 and sites.size() == pillars),
			"seed %d: %d of %d pillars guard a chest" % [s, sites.size(), pillars])

		var guarded_meta := 0
		var wrapped_guarded_elsewhere := 0
		var stack: Array[Node] = [world]
		while not stack.is_empty():
			var cur: Node = stack.pop_back()
			for child in cur.get_children():
				stack.append(child)
				if child is TreasureChest and child.has_meta("pillar_guarded"):
					guarded_meta += 1
		check(guarded_meta == sites.size(), "seed %d: only the guarded chests carry the guard meta (%d)" % [s, guarded_meta])

		var space := world.get_world_3d().direct_space_state
		var grass_positions: Array[Vector3] = []
		var grass := world.get_node("GrassField")
		for mmi in grass.get_children():
			if mmi is MultiMeshInstance3D:
				var mm: MultiMesh = mmi.multimesh
				for i in mm.instance_count:
					grass_positions.append(mm.get_instance_transform(i).origin)

		for site in sites:
			var pillar: Pillar = site["pillar"]
			var chest: TreasureChest = site["chest"]
			var trench: Node3D = site["trench"]
			var golden: bool = site["golden"]
			var caged: bool = site["caged"]
			var cage := chest.get_node_or_null("DryThornCage")
			if golden:
				golden_total += 1
				check(caged and cage != null and bool(cage.get("is_guarded")) and is_equal_approx(float(cage.get("max_hp")), Cage.GUARDED_MAX_HP),
					"seed %d: golden guarded chest is thorn-caged with guarded thorns" % s)
				check(String(chest.get_meta("guard_tier")) == "golden" and (not chest.has_method("is_golden") or chest.call("is_golden")),
					"seed %d: golden tier applied to chest" % s)
			else:
				normal_total += 1
				normal_caged += int(caged)
				check((cage != null) == caged, "seed %d: normal guarded chest thorns match plan" % s)
			check(pillar.has_guarded_chest() and pillar.get_guarded_chest() == chest and pillar.get_guard_trench() == trench,
				"seed %d: pillar linked to its chest and trench" % s)
			var pp := Vector2(pillar.position.x, pillar.position.z)
			var cp := Vector2(chest.position.x, chest.position.z)
			var dist := pp.distance_to(cp)
			check(dist >= 2.99 and dist <= 6.01, "seed %d: chest %.2f m from pillar (3..6)" % [s, dist])
			check(gen.grid_cell_center(gen.grid_cell_at(pp)).distance_to(pp) < 0.001 and gen.grid_cell_center(gen.grid_cell_at(cp)).distance_to(cp) < 0.001,
				"seed %d: pillar and chest sit on turf grid cell centres" % s)

			# Trench connectivity on the grid, chest -> pillar.
			var cells: Array = site["cells"]
			var connected: bool = cells.size() >= 2 and cells[0] == site["chest_cell"] and cells[cells.size() - 1] == site["pillar_cell"]
			for i in range(1, cells.size()):
				var step: Vector2i = cells[i] - cells[i - 1]
				if absi(step.x) + absi(step.y) != 1:
					connected = false
			check(connected, "seed %d: trench cells form a 4-connected grid path chest -> pillar (%d cells)" % [s, cells.size()])
			var pts: PackedVector3Array = trench.call("get_world_points")
			var orth := pts.size() >= 2
			for i in range(1, pts.size()):
				var d := pts[i] - pts[i - 1]
				if absf(d.x) > 0.001 and absf(d.z) > 0.001:
					orth = false
			check(orth and Vector2(pts[0].x, pts[0].z).distance_to(cp) < 0.7 and Vector2(pts[pts.size() - 1].x, pts[pts.size() - 1].z).distance_to(pp) < 0.8,
				"seed %d: trench mesh runs grid-orthogonally from chest base to pillar foot" % s)
			var on_mask := true
			for cell: Vector2i in cells:
				if not gen.is_on_energy_trench(gen.grid_cell_center(cell)):
					on_mask = false
			check(on_mask, "seed %d: every trench cell is in the foliage mask" % s)
			var grass_on := 0
			for g in grass_positions:
				if cells.has(gen.grid_cell_at(Vector2(g.x, g.z))):
					grass_on += 1
			check(grass_on == 0, "seed %d: no grass tufts on trench cells (%d found)" % [s, grass_on])

			# Solution c geometry: from the recorded stand spot the beam is blocked by the cage.
			if golden:
				var stand: Vector2 = site["stand"]
				var muzzle := pillar.position + Vector3.UP * Pillar.EMITTER_HEIGHT
				# Props were checked at generation; re-check terrain/masonry/box geometry now (own records excluded).
				var analytic := gen.guard_beam_hits_cage(muzzle, stand, cp, chest.position.y, float(site["chest_yaw"]), false)
				var aim := Vector3(stand.x, gen._site_ground(stand) + 0.095, stand.y)
				var query := PhysicsRayQueryParameters3D.create(muzzle, aim, 1 | 2 | 4, [pillar.get_rid()])
				var hit := space.intersect_ray(query)
				var blocked_by_cage: bool = not hit.is_empty() and hit["collider"] == cage
				var behind := (stand - cp).dot(cp - pp) > 0.0
				check(analytic and blocked_by_cage and behind and pp.distance_to(stand) < Pillar.DETECT_RANGE,
					"seed %d: golden chest has a retreat spot %.1f m behind it where the beam hits the cage (analytic=%s, ray=%s)" % [s, stand.distance_to(cp), analytic, blocked_by_cage])

		# Determinism of the dedicated guard stream.
		var sig := _chest_signature(gen)
		world.free()
		await frames(1)
		var gen2 := BiomeWorldGenerator.new()
		gen2.configure(WorldDefinition.create_world_a(s), s)
		var world2 := gen2._create_world_scaffold()
		root.add_child(world2)
		gen2._populate_biomes(world2)
		check(_chest_signature(gen2) == sig, "seed %d: guarded chest layout is deterministic" % s)
		world2.free()
		await frames(1)

	var ratio := float(guarded_total) / maxf(1.0, float(pillars_total))
	check(ratio >= 0.65 and ratio <= 0.9, "Guarded pillar ratio %.2f (%d / %d) within 0.65..0.9" % [ratio, guarded_total, pillars_total])
	var golden_ratio := float(golden_total) / maxf(1.0, float(guarded_total))
	check(golden_ratio >= 0.2 and golden_ratio <= 0.5, "Golden share of guarded chests %.2f" % golden_ratio)
	print("Normal guarded chests caged: %d / %d" % [normal_caged, normal_total])

	# Layer 2 has no guarded chests.
	var def_b := WorldDefinition.create_world_b(SEEDS[0])
	var gen_b := BiomeWorldGenerator.new()
	gen_b.configure(def_b, SEEDS[0])
	var world_b := gen_b._create_world_scaffold()
	root.add_child(world_b)
	gen_b._populate_biomes(world_b)
	check(gen_b.guarded_chest_sites.is_empty(), "Layer-2 world spawns no guarded chests")
	world_b.free()
	await frames(1)


# --- Trigger chain ------------------------------------------------------------

func make_setup(hour: float, caged := true, player_pos := Vector3(-3.0, 0.0, 0.0)) -> Dictionary:
	set_hour(hour)
	WorldStimulus.clear()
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

	var pillar := Pillar.new()
	pillar.position = Vector3(5.0, 0.0, 0.0)
	arena.add_child(pillar)
	pillar.setup()

	var chest := ChestScene.instantiate() as TreasureChest
	chest.set_meta("pillar_guarded", true)
	if chest.has_method("set_chest_tier"):
		chest.call("set_chest_tier", "golden")
	chest.rotation.y = -PI * 0.5 # front faces -X, away from the pillar
	arena.add_child(chest)
	var cage: Node = null
	if caged:
		cage = Cage.wrap_chest(chest)
		cage.configure_guarded()
	var trench := Trench.new()
	arena.add_child(trench)
	trench.setup(Trench.build_runs(PackedVector2Array([Vector2(0.55, 0.0), Vector2(4.38, 0.0)]), func(_p: Vector2) -> float: return 0.0))
	pillar.link_guarded_chest(chest, trench)

	var lone := Pillar.new()
	lone.position = Vector3(-6.0, 0.0, 8.0)
	arena.add_child(lone)
	lone.setup()
	return {"arena": arena, "player": player, "pillar": pillar, "chest": chest, "cage": cage, "trench": trench, "lone": lone}


func test_daytime_trigger_chain() -> void:
	# Player stands beside the chest in the open (not behind the cage).
	var env := make_setup(12.0, true, Vector3(1.5, 0.0, 4.5))
	var pillar: Pillar = env["pillar"]
	var lone: Pillar = env["lone"]
	var cage: Node = env["cage"]
	var trench: Node3D = env["trench"]
	var player: DummyPlayer = env["player"]
	await frames(10)
	check(pillar.mode == Pillar.Mode.SEALED, "Day: linked pillar starts sealed")
	check("宝箱" in String(pillar.get_hover_info(false).get("body", "")) and "白昼休眠中" in String(pillar.get_hover_info(false).get("body", "")),
		"Day: sealed hover text hints at the chest link")
	var disturbed_count := [0]
	cage.connect("disturbed", func(_c: Node) -> void: disturbed_count[0] += 1)

	InteractionResolver.resolve(cage, {"cut": 20.0}, {"direct": true, "hit_from": Vector3(-1.5, 0.0, 0.0)})
	InteractionResolver.resolve(cage, {"cut": 20.0}, {"direct": true, "hit_from": Vector3(-1.5, 0.0, 0.0)})
	check(disturbed_count[0] == 1, "disturbed fires once on the first hit (got %d)" % disturbed_count[0])
	check(trench.call("is_pulsing") and pillar.is_guard_pulse_pending(), "First hit starts the trench pulse")
	var expected: float = trench.call("get_pulse_duration")
	check(expected >= 1.5 and expected <= 2.5, "Pulse duration %.2f s within 1.5..2.5" % expected)

	var t := 0.0
	var waking_at := -1.0
	var aiming_at := -1.0
	var fired := false
	var sealed_during_fire := false
	while t < 8.0:
		await physics_frame
		t += 1.0 / 60.0
		if waking_at < 0.0 and pillar.mode == Pillar.Mode.WAKING:
			waking_at = t
		if aiming_at < 0.0 and pillar.mode == Pillar.Mode.AIMING:
			aiming_at = t
		if pillar.mode == Pillar.Mode.FIRING:
			fired = true
		if fired and pillar.mode == Pillar.Mode.SEALED:
			sealed_during_fire = true
	check(waking_at >= expected - 0.1 and waking_at <= expected + 0.25,
		"Pillar unfolds only when the pulse arrives (WAKING at %.2f s, pulse %.2f s)" % [waking_at, expected])
	check(aiming_at > waking_at and aiming_at < waking_at + 2.0, "Day-awake pillar enters AIMING (%.2f s)" % aiming_at)
	check(fired and not sealed_during_fire and pillar.is_mechanism_awake(), "Day-awake pillar keeps cycling in daylight")
	check(lone.mode == Pillar.Mode.SEALED, "Unlinked pillar stays sealed")
	check(player.hits > 0, "Day-awake pillar fires at the player standing in the open")

	# Leave ACTIVE_RANGE: reseals after MECHANISM_RESEAL_DELAY.
	player.position = Vector3(-60.0, 0.0, 0.0)
	await frames(int(Pillar.MECHANISM_RESEAL_DELAY * 60.0 * 0.5))
	check(pillar.mode != Pillar.Mode.SEALED, "Still awake halfway through the absence delay")
	await frames(int(Pillar.MECHANISM_RESEAL_DELAY * 60.0 * 0.5) + 30)
	check(pillar.mode == Pillar.Mode.SEALED and not pillar.is_mechanism_awake(), "Reseals after players stay out of range for %.0f s" % Pillar.MECHANISM_RESEAL_DELAY)
	env["arena"].free()
	await frames(2)


func test_lid_open_trigger_and_no_retrigger() -> void:
	var env := make_setup(12.0, false)
	var pillar: Pillar = env["pillar"]
	var chest: TreasureChest = env["chest"]
	var trench: Node3D = env["trench"]
	var player: DummyPlayer = env["player"]
	await frames(5)
	chest.open_chest(false)
	check(trench.call("is_pulsing"), "Opening an un-caged guarded chest starts the pulse")
	await frames(int(float(trench.call("get_pulse_duration")) * 60.0) + 12)
	check(pillar.mode == Pillar.Mode.WAKING or pillar.mode == Pillar.Mode.IDLE_NIGHT or pillar.mode == Pillar.Mode.AIMING,
		"Lid open wakes the linked pillar (mode=%d)" % pillar.mode)
	player.position = Vector3(-60.0, 0.0, 0.0)
	await frames(int(Pillar.MECHANISM_RESEAL_DELAY * 60.0) + 60)
	check(pillar.mode == Pillar.Mode.SEALED, "Pillar reseals after the players leave")
	player.position = Vector3(-3.0, 0.0, 0.0)
	check(not pillar.trigger_guard_mechanism(), "No daytime re-trigger after the chest has been opened")
	await frames(60)
	check(pillar.mode == Pillar.Mode.SEALED, "Opened chest's pillar stays sealed by day")
	env["arena"].free()
	await frames(2)


func test_night_unchanged() -> void:
	var env := make_setup(0.0)
	var pillar: Pillar = env["pillar"]
	var lone: Pillar = env["lone"]
	var cage: Node = env["cage"]
	await frames(60)
	check(pillar.mode != Pillar.Mode.SEALED and lone.mode != Pillar.Mode.SEALED, "Night: linked and unlinked pillars wake normally")
	InteractionResolver.resolve(cage, {"cut": 20.0}, {"direct": true})
	check(not pillar.is_mechanism_awake(), "Night: disturbance does not switch to the day-wake rule")
	set_hour(12.0)
	await frames(30)
	check(pillar.mode == Pillar.Mode.SEALED, "Night-awake guarded pillar reseals at dawn like any pillar")
	env["arena"].free()
	await frames(2)


func test_beam_ignites_cage() -> void:
	# Player hides behind the cage on the far side; the beam aimed at their feet hits the thorns.
	var env := make_setup(0.0, true, Vector3(-2.6, 0.0, 0.0))
	(env["lone"] as Node).free() # only the linked pillar may shoot here
	var pillar: Pillar = env["pillar"]
	var cage: Node = env["cage"]
	var player: DummyPlayer = env["player"]
	var ignited_at := -1.0
	var fired := false
	var t := 0.0
	while t < 8.0:
		await physics_frame
		t += 1.0 / 60.0
		if pillar.mode == Pillar.Mode.FIRING:
			fired = true
		if ignited_at < 0.0 and is_instance_valid(cage) and bool(cage.get("is_burning")):
			ignited_at = t
			break
	check(fired and ignited_at > 0.0, "Pillar beam blocked by the cage sets the thorns on fire (t=%.2f)" % ignited_at)
	check(player.hits == 0, "Cage shields the player hiding behind it while it catches fire")
	await frames(int((Cage.GUARDED_BURN_DURATION - 1.0) * 60.0))
	check(is_instance_valid(cage) and not bool(cage.get("is_cleared")), "Guarded cage is still burning after %.1f s" % (Cage.GUARDED_BURN_DURATION - 1.0))
	await frames(90)
	check(not is_instance_valid(cage) or bool(cage.get("is_cleared")), "Guarded cage burns away after ~%.1f s" % Cage.GUARDED_BURN_DURATION)
	env["arena"].free()
	await frames(2)


func test_guarded_cage_tuning() -> void:
	var cage := Cage.new()
	root.add_child(cage)
	cage.configure_guarded()
	var axe := ItemInstance.new("crude_axe", 1, 100.0)
	var hits := 0
	while not cage.is_cleared and hits < 20:
		InteractionResolver.strike(cage, axe, Vector3.ZERO, InteractionResolver.BASE_CONTACT_POWER)
		hits += 1
	check(hits == 5, "Guarded thorns take 5 crude-axe hits (~2 laser cooldown windows at 0.55 s/swing), got %d" % hits)
	var refined := Cage.new()
	root.add_child(refined)
	refined.configure_guarded()
	var raxe := ItemInstance.new("refined_axe", 1, 100.0)
	var rhits := 0
	while not refined.is_cleared and rhits < 20:
		InteractionResolver.strike(refined, raxe, Vector3.ZERO, InteractionResolver.BASE_CONTACT_POWER)
		rhits += 1
	check(rhits == 4, "Refined axe needs 4 hits, got %d" % rhits)
	check(Cage.GUARDED_BURN_DURATION >= 4.0 and Cage.GUARDED_BURN_DURATION <= 6.0, "Guarded burn lasts %.1f s" % Cage.GUARDED_BURN_DURATION)
	var plain := Cage.new()
	root.add_child(plain)
	plain.ignite_burn()
	check(plain.was_disturbed and is_equal_approx(plain.burn_duration, Cage.BURN_DURATION), "Ignition counts as the disturbance; unguarded cages keep the short burn")
	for n: Node in [cage, refined, plain]:
		if is_instance_valid(n) and not n.is_queued_for_deletion():
			n.free()
