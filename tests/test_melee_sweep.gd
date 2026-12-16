extends SceneTree

const MeleeSweep := preload("res://scripts/interaction/melee_sweep.gd")
const TrainingDummy := preload("res://scripts/world/training_dummy.gd")

class Actor extends Node3D:
	var received := {}
	var hits := 0
	var impulse := Vector3.ZERO

	func get_interaction_responses(_context: Dictionary) -> Dictionary:
		return {"damage_strength": 1.0, "adhesion": 1.0, "burning": 1.0}

	func apply_interaction(effects: Dictionary, _context: Dictionary) -> Dictionary:
		received = effects
		hits += 1
		return received

	func launch_from_explosion(value: Vector3) -> void:
		impulse = value

class TargetCamera extends CameraRig:
	var collider: Node3D

	func raycast_interactable(_vp_pos: Vector2) -> Dictionary:
		return {"collider": collider}

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, title: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", title)
	if not ok:
		failures += 1

func add_actor(stage: Node3D, position: Vector3, group: String) -> Actor:
	var actor := Actor.new()
	stage.add_child(actor)
	actor.position = position
	actor.add_to_group(group)
	return actor

func run() -> void:
	check(ItemDatabase.get_item("crude_hammer") == null and ItemDatabase.get_item("refined_hammer") == null,
		"Hammer items are removed and merged into pickaxes")
	for tool in ["axe", "pick"]:
		var crude := ItemInstance.new("crude_" + tool)
		var refined := ItemInstance.new("refined_" + tool)
		check(crude.get_def().category == "tool" and crude.get_def().is_melee() and crude.get_channel_capacity() == 0.0
			and not crude.get_def().is_chargeable_weapon() and float(crude.get_def().actions.damage_strength) > 0.0,
			"Crude %s is a dry tool with native melee sweep" % tool)
		check(refined.get_def().category == "tool" and refined.get_def().is_melee() and refined.get_channel_capacity() == 0.0
			and not refined.get_def().is_chargeable_weapon()
			and refined.get_def().tool_wear_scale < crude.get_def().tool_wear_scale
			and float(refined.get_def().actions.damage_strength) > float(crude.get_def().actions.damage_strength),
			"Refined %s is non-chargeable with higher durability and damage" % tool)
	for recipe in ItemDatabase.get_craft_recipes():
		if String(recipe.output_id).begins_with("refined_"):
			check(recipe.grade == "advanced" and recipe.layer == 1 and recipe.station_tier == 2,
				"Refined tool is a layer-one advanced-platform recipe")

	var weapon := ItemInstance.new("refined_axe")
	var profile := MeleeSweep.make_profile(weapon)
	check(is_equal_approx(profile.reach, MeleeSweep.REACH) and profile.effects.is_empty() and is_zero_approx(profile.units),
		"Refined tool melee profile is dry with base sector reach")

	var stage := Node3D.new()
	root.add_child(stage)
	var player := PlayerController.new()
	stage.add_child(player)
	player.set_physics_process(false)
	var stats := SlimeStats.new()
	var inventory := Inventory.new()
	stage.add_child(stats)
	stage.add_child(inventory)
	inventory.setup(stats)
	player.slime_stats = stats
	var primary := add_actor(stage, Vector3(0.0, 0.0, 1.2), "enemies")
	primary.add_to_group("damageable_entities")
	var other_player := add_actor(stage, Vector3(0.6, 0.0, 1.2), "network_players")
	var behind := add_actor(stage, Vector3(0.0, 0.0, -1.0), "enemies")
	var hit_count := MeleeSweep.perform(player, primary, profile)
	check(hit_count == 2 and primary.hits == 1 and other_player.hits == 1 and behind.hits == 0,
		"Sweeping hits every actor in its forward sector once, including other players")
	check(is_equal_approx(primary.received.damage_strength, profile.strength),
		"Native melee damage arrives cleanly")

	# Swinging at an out-of-sector/miss target reports 0 hits
	var far_target := add_actor(stage, Vector3(0.0, 0.0, 5.0), "enemies")
	var miss_count := MeleeSweep.perform(player, far_target, profile)
	check(miss_count == 2, "Sector hit count reflects actors actually struck")
	far_target.queue_free()
	await process_frame

	player.reset_position(Vector3.ZERO)
	var controller := InteractionController.new()
	stage.add_child(controller)
	controller.set_process(false)
	controller.player = player
	controller.slime_stats = stats
	controller.inventory = inventory
	controller.warp_controller = WarpController.new()
	stage.add_child(controller.warp_controller)
	var sweep_tool := ItemInstance.new("refined_axe")
	inventory.main_hand_item = sweep_tool
	primary.add_to_group("interactables")
	primary.position.z = 6.0
	await physics_frame
	await physics_frame
	controller.command_melee(primary)
	check(player._pending_interact_target == primary and is_equal_approx(sweep_tool.durability, 100.0),
		"Selecting a distant enemy starts pursuit without wearing durability")
	primary.position.z = 1.2
	controller._process(0.1)
	controller._process(0.32)
	var expected_after_one := 100.0 - MeleeSweep.SWING_WEAR * sweep_tool.get_def().tool_wear_scale
	check(primary.hits == 3 and is_equal_approx(sweep_tool.durability, expected_after_one),
		"Former swing interval cannot trigger a second hit and applies light wear once on hit")
	controller._process(InteractionController.HARVEST_ATTACK_INTERVAL - 0.32)
	var expected_after_two := expected_after_one - MeleeSweep.SWING_WEAR * sweep_tool.get_def().tool_wear_scale
	check(primary.hits == 4 and is_equal_approx(sweep_tool.durability, expected_after_two),
		"Pursuit transitions to automatically repeated strikes with light per-hit wear")
	controller.clear_active()
	controller._process(MeleeSweep.INTERVAL)
	check(primary.hits == 4 and is_equal_approx(sweep_tool.durability, expected_after_two),
		"Clearing selection ends automatic swings")

	# Hovering enemy (e.g. CrystalFloatstone at HOVER_HEIGHT=1.25m, plus slope margin) is reachable by melee,
	# while enemies far above or below remain out of vertical melee reach.
	var hovering := add_actor(stage, Vector3(0.0, 1.45, 1.2), "enemies")
	hovering.add_to_group("interactables")
	var too_high := add_actor(stage, Vector3(0.0, 3.0, 1.2), "enemies")
	too_high.add_to_group("interactables")
	var too_low := add_actor(stage, Vector3(0.0, -1.8, 1.2), "enemies")
	too_low.add_to_group("interactables")
	controller.command_melee(hovering)
	check(hovering.hits == 1 and too_high.hits == 0 and too_low.hits == 0,
		"Melee sweep hits hovering targets within upward reach while rejecting targets far above or below")
	controller.command_melee(too_high)
	check(controller.active_target == null and too_high.hits == 0,
		"Melee command cancels when target is above vertical reach")
	controller.clear_active()

	var game := GameRoot.new()
	game.world_controller = WorldController.new()
	game.world_controller.world_container = stage
	var spawner := preload("res://scripts/world/debug_spawn.gd")
	var anchor := Vector3(7, 0, 3)
	check(spawner.SPAWN_TYPES.has("dummy") and spawner.create(game, "dummy", anchor), "Console spawns the training dummy")
	var dummy := stage.get_node("TrainingDummy") as TrainingDummy
	await physics_frame
	await physics_frame
	var ray := PhysicsRayQueryParameters3D.create(anchor + Vector3.UP * 3, anchor, 1 << 4)
	check(stage.get_world_3d().direct_space_state.intersect_ray(ray).get("collider") == dummy, "The normal interaction ray selects the dummy")
	controller.command_melee(dummy)
	check(player._pending_interact_target == dummy, "A distant dummy starts melee pursuit")
	player.reset_position(anchor - Vector3.BACK * 1.2)
	for i in 3:
		controller._process(MeleeSweep.INTERVAL)
	check(dummy.hits == 3 and is_equal_approx(dummy.last_damage, 11.0), "Repeated tool hits register native damage")
	InteractionResolver.apply_damage_points(dummy, 1000000.0)
	MeleeSweep.Combustion.launch(dummy, anchor - Vector3.RIGHT, 3.0)
	check(dummy.hits == 4 and dummy.is_in_group("enemies") and not dummy.is_queued_for_deletion() and dummy.global_position == anchor, "Overwhelming damage and knockback leave the dummy standing")
	controller._process(MeleeSweep.INTERVAL)
	check(dummy.hits == 5 and dummy.get_hover_info(true).body.contains("上次伤害 11 ·"), "The same dummy remains attackable and reports the last strike")
	var camera := TargetCamera.new()
	camera.collider = dummy
	game.camera_rig = camera
	game.player = player
	game.interaction_controller = controller
	controller.clear_active()
	controller._process(MeleeSweep.INTERVAL)

	inventory.main_hand_item = null
	game._handle_world_left_click(Vector2.ZERO)
	var bare_damage := dummy.last_damage
	check(dummy.hits == 6 and is_equal_approx(bare_damage, 5.0),
		"Left-click with empty hands deals 5 points of combat damage")
	for tool_id in ["crude_pick", "crude_axe", "refined_pick", "refined_axe"]:
		var tool := ItemInstance.new(tool_id)
		check(InteractionResolver.damage_points(MeleeSweep.make_profile(tool).strength) > bare_damage,
			"%s deals more base damage than empty hands" % tool_id)
	for wand_id in ["simple_wand", "ancient_wand"]:
		controller.clear_active()
		controller._process(MeleeSweep.INTERVAL)
		var wand := ItemInstance.new(wand_id)
		var bottle := ItemInstance.new("glass_vial")
		bottle.add_mixture({"bubble_water": 1.0})
		WandAssembly.set_inlet_bottle(wand, bottle)
		inventory.main_hand_item = wand
		player.reset_position(anchor - Vector3.BACK * 4.0)
		var previous_hits: int = dummy.hits
		var liquid_before := wand.get_contents_total_units()
		game._handle_world_left_click(Vector2.ZERO)
		check(player._pending_interact_target == dummy and dummy.hits == previous_hits,
			"Left-click with %s starts pursuit" % wand_id)
		player.reset_position(anchor - Vector3.BACK * 1.2)
		controller._process(MeleeSweep.INTERVAL)
		check(dummy.hits == previous_hits + 1 and is_equal_approx(dummy.last_damage, bare_damage)
			and is_equal_approx(wand.get_contents_total_units(), liquid_before) and is_equal_approx(wand.durability, 100.0),
			"%s deals the same melee damage as bare hands without using liquid or durability" % wand_id)

	camera.free()
	game.world_controller.free()
	game.free()
	quit(failures)
