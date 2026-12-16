extends SceneTree

const WaystoneLanternScript := preload("res://scripts/world/waystone_lantern.gd")
const LanternGuideStreamScript := preload("res://scripts/visual/lantern_guide_stream.gd")

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failures += int(not ok)

func settle(frames: int = 3) -> void:
	for _i in frames:
		await physics_frame
	await process_frame

func wait_world(game: GameRoot) -> void:
	await settle(2)
	var deadline := Time.get_ticks_msec() + 90000
	while game.is_generating_world and Time.get_ticks_msec() < deadline:
		await process_frame
	await settle(4)

func run() -> void:
	var game := preload("res://scenes/main.tscn").instantiate() as GameRoot
	root.add_child(game)
	game._start_new_run(false, 101)
	await wait_world(game)

	var lanterns := get_nodes_in_group("waystone_lanterns")
	check(lanterns.size() >= 12, "World A spawns a waystone lantern graph (%d lanterns)" % lanterns.size())

	var depth0_near := 0
	var variants_seen := {}
	var lantern_with_child: Node3D = null
	var leaf_lantern: Node3D = null
	var swift_lantern: Node3D = null
	var vital_lantern: Node3D = null
	var cache_lantern: Node3D = null
	for raw in lanterns:
		if not (raw is WaystoneLanternScript):
			continue
		var l: Node3D = raw
		var v := String(l.lantern_variant)
		variants_seen[v] = int(variants_seen.get(v, 0)) + 1
		if int(l.graph_depth) == 0:
			depth0_near += 1
		if lantern_with_child == null and not l.child_targets.is_empty():
			lantern_with_child = l
		if leaf_lantern == null and l.child_targets.is_empty():
			leaf_lantern = l
		if swift_lantern == null and v == "swift":
			swift_lantern = l
		if vital_lantern == null and v == "vital":
			vital_lantern = l
		if cache_lantern == null and v == "cache":
			cache_lantern = l

	check(depth0_near >= 5, "At least 5 root lanterns surround camp (%d)" % depth0_near)
	check(lanterns.size() >= 100, "World A lantern tree covers map uniformly (%d lanterns)" % lanterns.size())
	check(variants_seen.size() >= 2, "Lantern graph includes normal and bonus variants (%s)" % str(variants_seen))
	check(lantern_with_child != null, "Found a lantern with child guide targets")

	var gen_stats: Dictionary = game.world_controller._generator.stats
	var leaf_remaining := int(gen_stats.get("lantern_leaf_remaining", 0))
	var leaf_terminals := int(gen_stats.get("lantern_leaf_terminals", 0))
	var leaf_chests := int(gen_stats.get("lantern_leaf_chests", 0))
	var leaf_snapped := int(gen_stats.get("lantern_leaf_snapped_landmarks", 0))
	check(leaf_snapped > 0, "Leaf lanterns snap to nearby real landmarks (%d snapped)" % leaf_snapped)
	check(leaf_terminals > 0 and leaf_terminals == leaf_remaining, "Remaining leaf lanterns spawn terminal micro-sites (%d/%d)" % [leaf_terminals, leaf_remaining])
	check(leaf_chests <= 5, "Leaf terminal guardian chests stay within cap (%d <= 5)" % leaf_chests)

	if lantern_with_child != null:
		check(lantern_with_child.get_node_or_null("PavingRoot") == null, "Lantern has no ground paving bricks")

	if lantern_with_child != null:
		var title_unlit := String(lantern_with_child.get_hover_title())
		var desc_unlit := String(lantern_with_child.get_hover_description())
		check(not title_unlit.is_empty() and not desc_unlit.is_empty(), "Unlit lantern provides hover title and description")

		var explored_before: int = int(game.exploration_map._explored_count)

		game.player.reset_position(lantern_with_child.global_position + Vector3(1.4, 0.08, 0.0))
		await settle(2)
		game._on_waystone_lantern_interacted(lantern_with_child)
		await settle(3)

		check(bool(lantern_with_child.is_lit()), "Interacting lights the lantern")
		var streams := []
		for child in lantern_with_child.get_parent().get_children():
			if child is LanternGuideStreamScript:
				streams.append(child)
		check(streams.size() >= lantern_with_child.child_targets.size(), "Lighting spawns LanternGuideStream toward child targets (%d)" % streams.size())
		if not streams.is_empty():
			var quad_mat: Material = streams[0]._multimesh.mesh.material
			check(quad_mat != null and quad_mat.render_priority > 2, "LanternGuideStream renders above water surface (priority=%d)" % (quad_mat.render_priority if quad_mat != null else -1))

		var explored_after: int = int(game.exploration_map._explored_count)
		check(explored_after > explored_before, "Lighting expands exploration map fog (%d -> %d)" % [explored_before, explored_after])

		game.day_night_controller.set_time_hours(12.0)
		await settle(65)
		if not streams.is_empty() and is_instance_valid(streams[0]):
			check(bool(streams[0].visible), "LanternGuideStream stays visible in midday daylight")

		var agi_before: float = float(game.slime_stats.effects.get_strength("agility"))
		var res2: Dictionary = lantern_with_child.light_lantern(game.player, false)
		check(bool(res2.get("lit", false)) and not bool(res2.get("first_time", true)), "Re-lighting is idempotent (first_time = false)")
		check(is_equal_approx(agi_before, float(game.slime_stats.effects.get_strength("agility"))), "Re-lighting does not stack duplicate reward")

	if leaf_lantern != null and not bool(leaf_lantern.is_lit()):
		var before_streams := 0
		for child in leaf_lantern.get_parent().get_children():
			if child is LanternGuideStreamScript:
				before_streams += 1
		game._on_waystone_lantern_interacted(leaf_lantern)
		await settle(2)
		var leaf_stream: Node = null
		for child in leaf_lantern.get_parent().get_children():
			if child is LanternGuideStreamScript and not bool(child._has_direction):
				leaf_stream = child
		check(leaf_stream != null, "Leaf lantern emits undirected ambient particle burst")

	if swift_lantern != null and not bool(swift_lantern.is_lit()):
		var agi_pre: float = float(game.slime_stats.effects.get_strength("agility"))
		game._on_waystone_lantern_interacted(swift_lantern)
		await settle(2)
		check(float(game.slime_stats.effects.get_strength("agility")) > agi_pre, "Swift variant grants agility boost")

	if vital_lantern != null and not bool(vital_lantern.is_lit()):
		game.slime_stats.apply_damage(25.0, true, "test")
		var mass_pre: float = float(game.slime_stats.mass)
		game._on_waystone_lantern_interacted(vital_lantern)
		await settle(2)
		check(float(game.slime_stats.mass) > mass_pre, "Vital variant heals slime mass")

	if cache_lantern != null and not bool(cache_lantern.is_lit()):
		var items_pre := get_nodes_in_group("physical_items").size()
		game._on_waystone_lantern_interacted(cache_lantern)
		await settle(2)
		var items_post := get_nodes_in_group("physical_items").size()
		check(items_post > items_pre, "Cache variant bursts physical bonus resources (%d -> %d)" % [items_pre, items_post])

	if lantern_with_child != null:
		lantern_with_child.set_collapsed(true)
		await settle(2)
		check(bool(lantern_with_child.is_collapsed()) and not bool(lantern_with_child.is_lit()), "Collapse extinguishes lit lantern")
		var res_col: Dictionary = lantern_with_child.light_lantern(game.player, true)
		check(not bool(res_col.get("lit", true)) and bool(res_col.get("collapsed", false)), "Collapsed lantern cannot be relit")

	var lit_target: Node3D = null
	for raw in lanterns:
		if raw is WaystoneLanternScript and not bool(raw.is_lit()) and not bool(raw.is_collapsed()):
			lit_target = raw
			break
	if lit_target != null:
		game._on_waystone_lantern_interacted(lit_target)
		await settle(2)
		var delta: Dictionary = game.save_manager._serialize_world_delta(game, {})
		var saved_lit: Array = delta.get("lit_lanterns", [])
		check(not saved_lit.is_empty(), "SaveManager serializes lit_lanterns (%d)" % saved_lit.size())
		lit_target.set_lit_state_silent(false)
		check(not bool(lit_target.is_lit()), "Silent reset turns off lantern before restore")
		game.save_manager._restore_world_delta(game, delta)
		check(bool(lit_target.is_lit()), "SaveManager restores lit_lanterns silently")

	var r1: String = game._developer_console.execute(["spawn", "lantern", "10", "10"])
	var r2: String = game._developer_console.execute(["spawn", "waystone", "14", "10"])
	check("已生成" in r1 and "已生成" in r2, "Console spawn supports lantern and waystone aliases")

	var r_rev: String = game._developer_console.execute(["reveal"])
	check("已全部揭开" in r_rev and bool(game.exploration_map._debug_reveal_all), "Console reveal enables debug lantern display on exploration map")

	print("Total failures: ", failures)
	quit(1 if failures > 0 else 0)
