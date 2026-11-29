extends SceneTree

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	if not ok:
		failures += 1

func run() -> void:
	var game := preload("res://scenes/main.tscn").instantiate() as GameRoot
	root.add_child(game)
	game.audio_synth.set_muted(true)
	game._start_new_run(false, 779340)
	while game.is_generating_world:
		await process_frame
	await physics_frame
	await process_frame
	var inv := game.inventory
	inv.reset()
	var held := ItemInstance.new("glass_vial", 1, 100, {"fuel": 1.0, "bubble_water": 0.000001})
	inv.main_hand_item = held
	var fluid := held.contents.duplicate()
	var core := game.persistent_base
	var initial := core.core_fuel_units
	game.core_ui._transfer_fuel(1)
	check(core.core_fuel_units == initial and held.contents == fluid, "Core refuses even a trace of another liquid")
	inv.stacks.append(ItemInstance.new("wood_bowl", 1, 100, {"fuel": 0.75}))
	game.core_ui._transfer_fuel(1)
	check(core.core_fuel_units == initial + 0.75 and held.contents == fluid, "Core takes pure fuel and leaves mixed vessels intact")
	check(held.get_inspection_contents().contains("易燃") and held.get_inspection_contents().contains("潮湿"), "Bottle shows each component's own properties")
	var stats := game.slime_stats
	stats.effects.reset()
	var hud := game.hud.mass_bar_hud
	InteractionResolver.apply_sample(stats, {"potion_jump": 1.0})
	var badge := hud._badges["agility"] as TextureRect
	var hover := InputEventMouseMotion.new()
	hover.position = badge.get_global_rect().get_center()
	root.push_input(hover, true)
	check(badge.visible and badge.texture != null and hud._status_tip.visible and hud._status_tip.text.contains("50%"), "Active agility icon exposes the current strength on hover")
	var initial_opacity := badge.modulate.a
	stats.tick(75)
	check(badge.get_child(0) is Panel and badge.modulate.a < initial_opacity, "Framed status badges fade as strength falls")
	check(hud._status_tip.text.contains("25%"), "Hover strength updates as the buff decays")
	stats.tick(76)
	check(not badge.visible and not hud._status_tip.visible, "Expired status clears the icon and open tooltip")
	InteractionResolver.apply_sample(stats, {"fuel": 1.0})
	check(is_equal_approx(stats.effects.get_burn_duration(8.0), 16.0), "Fuel doubles external burn duration at full strength")
	InteractionResolver.apply_sample(stats, {"bubble_water": 1.0})
	check(stats.effects.get_burn_duration(8.0) < 0.10 and hud._badges["wet"].visible and hud._badges["flammable"].visible, "Full wetness suppresses combustion even while the flammable coating remains")
	stats.effects.reset()
	InteractionResolver.apply_sample(stats, {"bubble_water": 0.5, "fuel": 0.5})
	check(is_equal_approx(stats.effects.get_burn_duration(8.0), 9.0), "Half-strength surface factors give 8 × 0.75 × 1.5")
	check(is_zero_approx(stats.effects.get_strength("burning")), "Mixing and splashing fuel never ignites the target by itself")
	InteractionResolver.resolve(stats, {"burning": 1.0})
	check(is_equal_approx(stats.effects.get_seconds_remaining("burning"), 11.25), "An external ignition uses the target's combined surface coefficients")
	stats.tick(1.125)
	check(is_equal_approx(stats.effects.get_strength("burning"), 0.9), "The actual burning timer follows that weighted duration")
	inv.reset()
	inv.add_item("perfect_seed", 2)
	var item := inv.stacks[0]
	game._on_inventory_use_requested(0)
	check(item.count == 2 and game._pending_placement == item, "Selecting a seed reserves no inventory")
	game._try_place_item({})
	check(item.count == 2 and game._pending_placement == item, "Invalid planting retains both seeds")
	var actor := game.player
	var space := actor.get_world_3d().direct_space_state
	var sapling: StaticBody3D
	for x in range(8, 32, 2):
		for z in range(6, 26, 2):
			var high := Vector3(x, 18, z)
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(high, high + Vector3.DOWN * 30, 1))
			if hit.is_empty():
				continue
			actor.global_position = (hit.position as Vector3) + Vector3(1.4, 0.04, 0)
			game._try_place_item(hit)
			sapling = get_first_node_in_group("growing_resources") as StaticBody3D
			if sapling != null:
				break
		if sapling != null:
			break
	check(sapling != null and item.count == 1 and game._pending_placement == null, "Nearby clear soil grows one fixture at a cost of one seed")
	if sapling != null:
		var location := sapling.global_position
		var duration := float(sapling.get("seconds_to_maturity"))
		check(duration >= 900 and duration <= 1200, "Growth time is drawn within the 15–20 minute interval")
		sapling.call("set_collapsed_state", true)
		sapling.call("advance_growth", duration)
		check(float(sapling.get("seconds_to_maturity")) == duration, "Faded saplings do not grow")
		sapling.call("set_collapsed_state", false)
		sapling.call("advance_growth", duration - 1)
		check(not sapling.is_queued_for_deletion(), "Seedling stays present until its deadline")
		sapling.call("advance_growth", 1.0)
		var mature: HarvestableProp
		for prop in get_nodes_in_group("harvestable_props"):
			if prop.guaranteed_branch and prop.global_position.is_equal_approx(location):
				mature = prop
				break
		check(mature != null and sapling.is_queued_for_deletion(), "Maturation replaces the seedling in place with a normal harvestable tree")
		if mature != null:
			inv.main_hand_item = ItemInstance.new("crude_axe")
			mature.current_hp = 1.0
			game.interaction_controller._perform_prop_attack(mature)
			check(mature.prop_kind == "stump" and get_nodes_in_group("physical_items").any(func(n): return n.item_id == "perfect_branch"), "Felling the planted tree leaves a stump and physically drops the guaranteed branch")
	var recipe := ItemDatabase.get_recipe("craft_thorn_seed")
	check(ItemDatabase.recipe_inputs(recipe) == [{"item_id": "perfect_seed", "count": 1}, {"item_id": "mat_fiber", "count": 1}]
		and preload("res://scripts/ui/pixel_icons.gd").get_icon("thorn_seed") != null,
		"Thorn seeds combine one perfect seed and one thorn vine and have an inventory icon")
	var definition := ItemDatabase.get_item("thorn_seed")
	var thorn := game.world_controller.spawn_placed_fixture(definition.placed_scene, Vector3(12, 0, 12))
	var thorn_duration := float(thorn.get("seconds_to_maturity"))
	check(thorn_duration >= 900.0 and thorn_duration <= 1200.0, "Thorn seedlings mature in 15–20 minutes")
	thorn.call("advance_growth", thorn_duration)
	var deposit: ResourceNode
	for node in get_nodes_in_group("resource_nodes"):
		if node.item_id == "mat_fiber" and node.global_position.is_equal_approx(thorn.global_position):
			deposit = node
			break
	check(thorn.is_queued_for_deletion() and deposit != null and deposit.is_harvestable(),
		"The thorn seedling matures in place into the standard harvestable magical thorn deposit")

	game.queue_free()
	await process_frame
	print("Seed and surface failures: ", failures)
	quit(1 if failures else 0)
