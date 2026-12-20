extends SceneTree

const Chest := preload("res://scripts/world/treasure_chest.gd")
const RECORD := "old_electronic_record"
const PACK := "old_backpack"
var failures := 0
var game: GameRoot

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failures += int(not ok)

func loose(id: String) -> Array[Node]:
	return get_nodes_in_group("physical_items").filter(func(item):
		return item.item_id == id and not item.is_claimed and not item.is_queued_for_deletion())

func scatter_with_bonus(chance: float) -> void:
	var rng := RandomNumberGenerator.new()
	# Pick a repeatable winning roll so exhaustion cannot pass just by missing a roll.
	for seed_value in 1000:
		rng.seed = seed_value
		if rng.randf() < chance:
			rng.seed = seed_value
			break
	var rewards: Array[ItemInstance] = [ItemInstance.new("mat_metal")]
	Chest._scatter_loot(game.interaction_controller, game.player.global_position, rewards, 0, rng, chance)

func run() -> void:
	game = preload("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	game.audio_synth.set_muted(true)
	await game._start_new_run_async(905217)
	var wc := game.world_controller
	var trees := get_nodes_in_group("backpack_trees")
	check(not trees.is_empty() and trees.size() == wc.get_generator_stats().get("old_backpacks", 0)
		and loose(PACK).is_empty(), "%d tree packs and no loose packs at generation" % trees.size())
	if trees.is_empty():
		quit(1)
		return
	var tree := trees[0] as HarvestableProp
	var origin := tree.hanging_backpack.global_transform
	var location := tree.global_position
	# At this exact position the natural tree won the seeded roll. Neither replacement should.
	var grown := wc._generator.grow_planted_tree(wc.get_world_items_parent(), tree.position)
	var debug_tree := wc._generator.grow_planted_tree(wc.get_world_items_parent(), tree.position, false)
	check(grown.hanging_backpack == null and debug_tree.hanging_backpack == null, "Planting and debug spawns never generate packs")
	grown.free()
	debug_tree.free()
	var axe := ItemInstance.new("crude_axe")
	for i in 12:
		tree.apply_tool_attack(100.0, axe, location + origin.basis.z)
		if tree.is_depleted:
			break
	check(tree.prop_kind == "stump" and tree.hanging_backpack == null and loose(PACK).size() == 1,
		"Chopping a loaded tree releases exactly one pack")
	if loose(PACK).is_empty():
		quit(1)
		return
	var body := loose(PACK)[0] as PhysicalItem
	check(body.get_node("RichItemVisual").global_transform.is_equal_approx(origin) and not body.freeze,
		"The rigid body starts at the physical strap position without scatter")
	for i in 45:
		await physics_frame
	check(body.global_position.y < origin.origin.y and body.mass > 0.0, "Gravity carries the bag down")
	var rng := RandomNumberGenerator.new()
	rng.seed = 412
	var equipment := false
	var count_ok := true
	for i in 100:
		var rewards := Chest.roll_backpack_rewards(1, rng)
		count_ok = count_ok and rewards.size() + 1 < Chest.roll_rewards(1, rng).size()
		equipment = equipment or rewards[0].get_def().is_wand_module() or rewards[0].get_def().is_wand()
	check(count_ok and equipment, "Even with the bonus, packs drop fewer items than chests and can contain equipment")
	check(Chest.BACKPACK_RECORD_CHANCE > Chest.CHEST_RECORD_CHANCE and Chest.CHEST_RECORD_CHANCE > 0.0
		and ItemDatabase.get_item(RECORD).rarity == "rare", "The rare record is more likely in packs")
	var tents := get_nodes_in_group("old_tents")
	var positions := {}
	for tent: OldTent in tents:
		positions[Vector2(tent.global_position.x, tent.global_position.z)] = true
	scatter_with_bonus(Chest.CHEST_RECORD_CHANCE)
	check(loose(RECORD).size() == 1, "A winning chest roll scatters a physical record")
	if loose(RECORD).is_empty():
		quit(1)
		return
	var dropped := loose(RECORD)[0] as PhysicalItem
	var log_data: Dictionary = dropped.states.field_log
	check(positions.erase(Vector2(log_data.x, log_data.z)), "A record reserves a real tent before pickup")
	var shared := game.get_node("CoopSession/Items")
	check(shared._decode(shared._encode(dropped)).states == dropped.states, "Shared item replication retains log and coordinates")
	game.interaction_controller._on_interact_target_reached(dropped)
	var map := game.exploration_map
	check(map.serialize_notes().is_empty(), "Pickup alone does not reveal the tent")
	map.restore_notes([[1, 0, 0, 100, 100]])
	game.inventory_ui.open_panel()
	game._on_inventory_use_requested(game.inventory.stacks.size() - 1)
	await process_frame
	var ui := game.inventory_ui
	check(ui.get_right_mode() == "record" and ui._left_panel.is_visible_in_tree() and ui._record_panel.is_visible_in_tree()
		and game.recipe_unlock_banner.visible, "The reader opens next to the backpack with a map notice")
	var notes := map.serialize_notes()
	check(notes.size() == 2 and notes[1][0] == 2 and notes[1][3] == roundi(log_data.x * 100), "A cyan tent stroke preserves existing ink")
	map._undo_ink()
	check(map.serialize_notes() == [[1, 0, 0, 100, 100]], "The tent is one undoable stroke")
	var item := game.inventory.stacks.back() as ItemInstance
	ui._on_grid_item_right_clicked({"inst": item})
	ui._on_grid_item_right_clicked({"inst": item})
	check(map.serialize_notes() == notes and item.item_id == RECORD, "Rereading restores an erased mark only once and retains the record")
	game.recipe_unlock_banner._btn.pressed.emit()
	check(map.visible and not ui.is_open(), "The notice opens the map")
	map.hide()
	game._read_electronic_record(item)
	var key := InputEventKey.new()
	key.keycode = KEY_M
	key.pressed = true
	root.push_input(key)
	check(map.visible and not ui.is_open(), "M opens the map while reading")
	map.hide()
	var state: Dictionary = JSON.parse_string(JSON.stringify(game.save_manager.capture_state(game, "packs").state))
	await game._start_new_run_async(905217)
	game.save_manager.apply_state(game, state)
	await process_frame
	var restored := get_nodes_in_group("backpack_trees").filter(func(t): return t.global_position.is_equal_approx(location))
	check(restored.size() == 1 and restored[0].hanging_backpack == null and loose(PACK).size() == 1,
		"Reload keeps the fallen pack without regrowing it")
	item = game.inventory.stacks.back()
	game._read_electronic_record(item)
	check(item.item_id == RECORD and map.serialize_notes() == notes and game.recipe_unlock_banner.visible,
		"Saved record and map ink survive JSON round-trip without duplicate stamps")
	ui.close_panel(false)
	game.inventory.add_instance(ItemInstance.new("tool_belt"))
	var belt := game.inventory.get_active_tool_belt()
	var durability := belt.durability
	game.inventory.equip_to_hotbar_from_stack(game.inventory.stacks.find(item), 1)
	game.main_hand_hud.slot_right_clicked.emit(1, item)
	check(ui.get_right_mode() == "record" and game.inventory.active_hotbar_index == 0, "Reading a shortcut does not switch hands")
	ui.close_panel(false)
	game._on_main_hand_use_requested(1)
	check(ui.get_right_mode() == "record" and game.inventory.main_hand_item == item and belt.durability == durability,
		"Reading from the active hand costs neither the log nor tool belt durability")
	ui.close_panel(false)
	game.inventory.unequip_main_hand()
	game._developer_console.execute(PackedStringArray(["spawn", "tent", "0", "10"]))
	var unique := true
	for i in tents.size() - 1:
		var copy := wc.draw_tent_record(rng)
		if copy == null:
			unique = false
			break
		var data: Dictionary = copy.states.field_log
		unique = positions.erase(Vector2(data.x, data.z)) and unique
	check(unique and positions.is_empty() and wc.draw_tent_record(rng) == null, "Issued tents stay reserved and console tents do not refill the pool")
	scatter_with_bonus(Chest.CHEST_RECORD_CHANCE)
	scatter_with_bonus(Chest.BACKPACK_RECORD_CHANCE)
	check(loose(RECORD).is_empty(), "Even winning rolls from both sources stop issuing records")
	body = loose(PACK)[0]
	var parent := wc.get_world_items_parent()
	var before := parent.get_child_count()
	var cloth := body.find_child("Satchel", true, false) as MeshInstance3D
	var pose := cloth.global_transform
	game.interaction_controller._on_interact_target_reached(body)
	game.interaction_controller._on_interact_target_reached(body)
	check(body.is_queued_for_deletion() and parent.get_child_count() == before + 1 and loose(RECORD).is_empty(),
		"Double click consumes one pack and emits one reward after exhaustion")
	var remnant := parent.get_child(-1, true) as MeshInstance3D
	check(remnant != null and remnant.global_transform.is_equal_approx(pose) and remnant.mesh == cloth.mesh,
		"The canvas dissolves at the bag's actual landing pose")
	await create_timer(0.9).timeout
	check(is_instance_valid(remnant) and remnant.get_instance_shader_parameter("dissolve_progress") > 0.55,
		"The satchel reaches the chest's dust phase after the body is gone")
	await create_timer(0.7).timeout
	check(not is_instance_valid(remnant), "No satchel mesh left after the dust settles")
	var host_bag := game.interaction_controller.spawn_physical_item(ItemInstance.new(PACK), game.player.global_position)
	shared._register_host_item(host_bag)
	check(shared._grant_pickup(host_bag.network_item_id, 1) and not shared._grant_pickup(host_bag.network_item_id, 1)
		and parent.get_child(-1).loot_owner_peer == 1, "Host resolves simultaneous claims once with chest loot ownership")
	await game.warp_to_layer_async(2, 1, true)
	game._read_electronic_record(item)
	check(ui.get_right_mode() == "record" and not game.recipe_unlock_banner.visible and map.serialize_notes().is_empty(),
		"Old logs are readable without marking the next layer")
	scatter_with_bonus(Chest.BACKPACK_RECORD_CHANCE)
	check(loose(RECORD).size() == 1 and loose(RECORD)[0].states.field_log.layer == 2, "A winning pack roll draws from the new layer")
	game.queue_free()
	await process_frame
	quit(int(failures > 0))
