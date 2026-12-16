# godot --headless --script res://tests/test_small_ruins_and_trap_pits.gd
extends SceneTree

const ExplorationMapScript := preload("res://scripts/ui/exploration_map.gd")
const DeveloperConsoleScript := preload("res://scripts/ui/developer_console.gd")

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	if not ok:
		failures += 1

func run() -> void:
	# 1. Verify spawn counts, stone tile terrain, and node groups across seeds (World A & World B)
	for second_world in [false, true]:
		for i in 3:
			var seed_val := 314159 + i * 7919
			var def := WorldDefinition.create_world_b(seed_val) if second_world else WorldDefinition.create_world_a(seed_val)
			var gen := BiomeWorldGenerator.new()
			gen.configure(def, seed_val)
			var container := Node3D.new()
			root.add_child(container)
			gen._place_ruin_site(container)
			gen._place_small_ruins(container)
			gen._place_trap_pits(container)
			var world_node := container

			var courtyards_n := gen.courtyards.size()
			var small_ruins_n := int(gen.stats.get("small_ruins", 0))
			var portal_sites_n := int(gen.stats.get("portal_sites", 0))
			var trap_pits_n := int(gen.stats.get("trap_pits", 0))
			var tag := "World %s seed %d" % ["B" if second_world else "A", seed_val]
			check(
				small_ruins_n > courtyards_n and small_ruins_n < portal_sites_n,
				"%s · small_ruins (%d) strictly between courtyards (%d) and portals (%d)" % [tag, small_ruins_n, courtyards_n, portal_sites_n]
			)
			check(
				gen.small_ruin_sites.size() == small_ruins_n,
				"%s · planned small_ruin_sites matches spawned count (%d)" % [tag, small_ruins_n]
			)

			# Every Small Ruin must have STONE turf at its center and interior
			var sr_stone_ok := true
			for plan in gen.small_ruin_sites:
				var p: Vector2 = plan.origin
				if gen.get_turf_at(Vector3(p.x, 0.0, p.y)) != TurfMap.TurfType.STONE:
					sr_stone_ok = false
					break
				var inner_p: Vector2 = plan.frame * Vector2(0.0, -1.5)
				if gen.get_turf_at(Vector3(inner_p.x, 0.0, inner_p.y)) != TurfMap.TurfType.STONE:
					sr_stone_ok = false
					break
			check(sr_stone_ok and small_ruins_n > 0, "%s · every Small Ruin has courtyard-style STONE turf" % tag)

			if not second_world:
				check(trap_pits_n >= 1, "%s · World A spawns standalone Runaway Trap Pits (%d)" % [tag, trap_pits_n])
				var tp_stone_ok := true
				for plan in gen.trap_pit_sites:
					var p: Vector2 = plan.origin
					if gen.get_turf_at(Vector3(p.x, 0.0, p.y)) != TurfMap.TurfType.STONE:
						tp_stone_ok = false
						break
					var apron_p: Vector2 = plan.frame * Vector2(0.0, 4.5)
					if gen.get_turf_at(Vector3(apron_p.x, 0.0, apron_p.y)) != TurfMap.TurfType.STONE:
						tp_stone_ok = false
						break
				check(tp_stone_ok and trap_pits_n > 0, "%s · every Runaway Trap Pit has courtyard-style STONE turf" % tag)

			# Verify groups on built nodes
			var sr_nodes := 0
			for n: Node3D in get_nodes_in_group("small_ruin_poi"):
				if world_node.is_ancestor_of(n):
					sr_nodes += 1
			var tp_nodes := 0
			for n: Node3D in get_nodes_in_group("trap_pit_poi"):
				if world_node.is_ancestor_of(n):
					tp_nodes += 1
			check(sr_nodes == small_ruins_n, "%s · small_ruin_poi group count matches (%d)" % [tag, sr_nodes])
			check(tp_nodes == trap_pits_n, "%s · trap_pit_poi group count matches (%d)" % [tag, tp_nodes])

			container.free()

	# 2. Verify ExplorationMap small ruin discovery, stone map color & tooltip
	var wc := WorldController.new()
	var wc_container := Node3D.new()
	wc.world_container = wc_container
	root.add_child(wc_container)
	root.add_child(wc)
	var def_a := WorldDefinition.create_world_a(779340)
	var gen_a := BiomeWorldGenerator.new()
	gen_a.configure(def_a, 779340)
	var built_world := gen_a.build_world_sync(wc_container, null, false)
	wc._generator = gen_a
	wc._current_def = def_a
	wc._current_world_node = built_world

	var dummy_player := Node3D.new()
	root.add_child(dummy_player)

	var emap := ExplorationMapScript.new()
	emap.size = Vector2(1280, 720)
	root.add_child(emap)
	emap.setup(wc, dummy_player)

	var first_sr: Node3D = null
	for n: Node3D in get_nodes_in_group("small_ruin_poi"):
		if wc_container.is_ancestor_of(n):
			first_sr = n
			break
	check(first_sr != null, "World A has a small_ruin_poi node")
	if first_sr != null:
		emap.reveal_all_for_debug()
		var screen_pt: Vector2 = emap._dial_point(first_sr.global_position) * emap._ui_scale()
		check(emap._get_tooltip(screen_pt) == "", "ExplorationMap does not show a small ruin icon/tooltip")
		var map_col: Color = wc.get_map_color_at(first_sr.global_position)
		check(absf(map_col.r - map_col.g) < 0.08, "ExplorationMap terrain color at Small Ruin is stone grey (%s)" % str(map_col))

	# 3. Verify DeveloperConsole landmarks, completion candidates, and locate
	check(DeveloperConsoleScript.LANDMARKS.has("small_ruin"), "DeveloperConsole.LANDMARKS includes small_ruin")
	check(DeveloperConsoleScript.LANDMARKS.has("trap_pit"), "DeveloperConsole.LANDMARKS includes trap_pit")
	check(DeveloperConsoleScript.LANDMARK_GROUPS.get("small_ruin", "") == "small_ruin_poi", "DeveloperConsole maps small_ruin -> small_ruin_poi")
	check(DeveloperConsoleScript.LANDMARK_GROUPS.get("trap_pit", "") == "trap_pit_poi", "DeveloperConsole maps trap_pit -> trap_pit_poi")

	var console := DeveloperConsoleScript.new()
	root.add_child(console)
	var tp_candidates: PackedStringArray = console._completion_candidates(PackedStringArray(["tp"]))
	check(tp_candidates.has("small_ruin") and tp_candidates.has("trap_pit"), "DeveloperConsole tp autocomplete includes small_ruin and trap_pit")

	console.free()
	emap.free()
	dummy_player.free()
	wc.free()
	wc_container.free()

	print("Total failures: ", failures)
	quit(1 if failures > 0 else 0)
