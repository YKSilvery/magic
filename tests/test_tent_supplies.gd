extends SceneTree

const Supplies = preload("res://scripts/world/tent_supplies.gd")
const Site = Supplies.Site
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failures += int(not ok)

func run() -> void:
	for count in range(7, 12):
		var valid := true
		var seen := {}
		for seed_value in range(1, 301):
			var sites := Supplies.deal(count, seed_value)
			seen[sites.find(Site.GOLD)] = true
			valid = valid and sites == Supplies.deal(count, seed_value) and sites.size() == count \
				and sites.count(Site.DISTILLER) in [2, 3] and sites.count(Site.ALTAR) in [2, 3] \
				and sites.count(Site.GOLD) in [1, 2] and sites.has(Site.SUPPLIES) and sites.has(Site.EMPTY)
		check(valid and seen.size() == count, "Guaranteed finds and randomized locations across 300 seeds, %d tents" % count)
	var game := preload("res://scenes/main.tscn").instantiate() as GameRoot
	root.add_child(game)
	game.audio_synth.set_muted(true)
	await game._start_new_run_async(905217)
	await inspect_world(game)
	await check_station_clicks(game)
	var altar_count := get_nodes_in_group("altar_tents").size()
	var paid: Dictionary = JSON.parse_string(JSON.stringify(game.save_manager.capture_state(game, "paid").state))
	await game._start_new_run_async(905217)
	game.save_manager.apply_state(game, paid)
	await process_frame
	var altar := Supplies.Altar.find_site(self, game.inventory.module_exchange_site) as Supplies.Altar
	check(altar != null and not altar.reserved_by.is_empty(), "Reload binds the pending choice to its original prototype")
	if altar != null:
		game.player.reset_position(altar.to_global(Vector3.BACK * 1.2))
		game.inventory_ui.open_station("research", altar, game.player)
		game.research_ui._outputs[0].pressed.emit()
		game.research_ui._outputs[0].pressed.emit()
		check(not game.inventory_ui.is_open() and altar.spent and game.inventory.get_module_exchange_choices().is_empty()
			and not altar.get_parent()._station_bounds().has_area(), "Taking a module closes the UI and clears the station immediately")
	var chest := get_first_node_in_group("gold_tents").get_node("TentGoldChest")
	check(chest.open_chest(false) and not chest.open_chest(false), "Gold chest opens just once")
	var initial := get_nodes_in_group("tent_supplies").size()
	var picked := get_first_node_in_group("tent_supplies") as PhysicalItem
	game.player.reset_position(picked.global_position + Vector3.UP * 0.1)
	game.interaction_controller._on_interact_target_reached(picked)
	await process_frame
	game.player.reset_position(Vector3.ZERO)
	check(get_nodes_in_group("tent_supplies").size() == initial - 1, "A real pickup removes one supply")
	var state: Dictionary = JSON.parse_string(JSON.stringify(game.save_manager.capture_state(game, "tents").state))
	await game._start_new_run_async(905217)
	game.save_manager.apply_state(game, state)
	await process_frame
	chest = get_first_node_in_group("gold_tents").get_node("TentGoldChest")
	check(chest.is_open and not chest.open_chest(false), "Reload retains opened gold chest")
	check(get_nodes_in_group("altar_tents").size() == altar_count - 1 and get_nodes_in_group("spent_altar_tents").size() == 1
		and not get_first_node_in_group("spent_altar_tents").has_node("ExperimentalAltar"), "Reload keeps the spent altar gone")
	check(get_nodes_in_group("tent_supplies").size() == initial - 1, "Reload retains distant supplies without respawning the pickup")
	var again := game.save_manager.capture_state(game, "tents").state.world_delta.physical_items as Array
	check(again.filter(func(entry): return entry.get("tent_supply", false)).size() == initial - 1, "Distant supplies survive subsequent saves")
	await game.warp_to_layer_async(2, 1, true)
	await inspect_world(game)
	game.queue_free()
	await process_frame
	quit(int(failures > 0))

func check_station_clicks(game: GameRoot) -> void:
	var rig := game.camera_rig
	for group in ["distiller_tents", "altar_tents"]:
		var tent := get_first_node_in_group(group) as OldTent
		var distiller: bool = group == "distiller_tents"
		var station := tent.get_node("DerelictDistiller" if distiller else "ExperimentalAltar") as Node3D
		var hit := {"collider": tent.get_node("Rear"), "position": tent.to_global(Vector3(-1.24, 1, -2)), "normal": tent.global_basis.z}
		var foot := tent._floor_below_panel(hit, GameConfig.SLIME_BASE_RADIUS)
		var pose := Transform3D(Basis.IDENTITY, foot + Vector3.UP * 0.05)
		check(not game.player.test_move(pose, Vector3.ZERO), "Projected wall click clears the station in " + group)
		game.player.reset_position(tent.to_global(Vector3(0, 0.05, 0.89)))
		rig.global_position = game.player.global_position
		rig.yaw_angle = tent.global_rotation.y
		for i in 8:
			await physics_frame
		var target := station.global_position if distiller else station.global_position + Vector3.UP * 0.5
		game._handle_world_left_click(rig.camera.unproject_position(target))
		for i in 90:
			await physics_frame
			if game.inventory_ui.is_open():
				break
		var correct: bool = game.distiller_ui.get_station() == station if distiller else game.research_ui._altar == station
		check(game.inventory_ui.is_open() and correct, "Clicking inside walks up to the shared panel in " + group)
		if not distiller and correct:
			for id in ["cognition_crystal", "nozzle_jet"]:
				game.inventory.add_item(id, 1)
				for stack in game.inventory.stacks:
					if stack.item_id == id:
						game.research_ui.try_quick_insert_external_item(stack)
						break
			game.research_ui._submit.pressed.emit()
		game._close_all_modals()

func inspect_world(game: GameRoot) -> void:
	for i in 35:
		await physics_frame
	var items := get_nodes_in_group("tent_supplies")
	var tents := get_nodes_in_group("old_tents")
	var bottles := 0
	var found := 0
	var empty := 0
	var fits := true
	for tent: OldTent in tents:
		var loose := 0
		for body: PhysicalItem in items:
			var p := tent.to_local(body.global_position)
			if not OldTent.FLOOR.has_point(Vector2(p.x, p.z)):
				continue
			fits = fits and absf(p.x) < 1.7 and p.z < 1.5 and absf(p.y) < 0.5 and not body.is_claimed
			loose += 1
			if not body.contents.is_empty() and body.item_id in ["glass_vial", "resin_flask"]:
				bottles += 1
		found += loose
		if tent.is_in_group("gold_tents"):
			var chest := tent.get_node("TentGoldChest") as Supplies.Chest
			fits = fits and loose == 0 and chest.is_golden() and chest.position.z > 2.5 \
				and chest.global_basis.is_equal_approx(tent.global_basis) and not chest.is_open
		elif tent.is_in_group("distiller_tents"):
			fits = fits and tent.get_node("DerelictDistiller").needs_distiller_repair()
		elif tent.is_in_group("altar_tents"):
			fits = fits and tent.get_node("ExperimentalAltar").is_in_group("cognition_altars")
		elif loose == 0:
			empty += 1
	check(fits and found == items.size() and bottles > 0 and found > bottles and empty > 0,
		"%s: equipment, clear aisles, filled bottles, materials, empty tents and exterior-only gold" % game.world_controller.get_current_world_id())
	for target in ["tent_gold", "tent_distiller", "tent_altar"]:
		var result: String = game._developer_console.execute(PackedStringArray(["locate", target]))
		check(result.contains("在 X"), "Can locate " + target)
