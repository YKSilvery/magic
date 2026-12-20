# godot --headless --path . --script res://tests/test_chest_tiers_and_dissolve.gd
extends SceneTree

const TreasureChestScript := preload("res://scripts/world/treasure_chest.gd")
const ChestScene := preload("res://scenes/world/treasure_chest.tscn")
const WandModuleCatalog := preload("res://scripts/systems/wand_module_catalog.gd")
const SharedHarvestScript := preload("res://scripts/net/shared_harvest.gd")
const DryThornCageScript := preload("res://scripts/world/dry_thorn_cage.gd")

const LASER_MASK := 1 | 2 | 4
const PICK_MASK := 1 << 4

var failed := 0

class LootSpy extends Node:
	var world_controller: Node = self
	var spawned: Array[String] = []

	func spawn_physical_item(inst: ItemInstance, _origin: Vector3, _direction: Vector3 = Vector3.ZERO) -> PhysicalItem:
		spawned.append(inst.item_id)
		return null

class NavSpy extends Node:
	var changed: Array[Node] = []

	func obstacle_changed(fixture: StaticBody3D) -> void:
		changed.append(fixture)

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	print("PASS " if ok else "FAIL ", message)
	if not ok:
		failed += 1

func frames(n: int) -> void:
	for i in n:
		await physics_frame

func run() -> void:
	_test_normal_rewards()
	_test_bottle_profiles()
	_test_cracked_vials()
	_test_golden_rewards()
	_test_starter_rewards()
	await _test_gold_trim()
	await _test_live_open_dissolves()
	await _test_restore_paths()
	await _test_thorn_cage_unlock_after_open()
	quit(1 if failed > 0 else 0)

static func _module_rarity(item_id: String, layer: int) -> String:
	for rarity in [WandModuleCatalog.RARITY_COMMON, WandModuleCatalog.RARITY_UNCOMMON, WandModuleCatalog.RARITY_RARE]:
		if TreasureChestScript.get_loot_module_ids_for_rarity(rarity, layer).has(item_id):
			return rarity
	return ""

static func _is_module(item: ItemInstance) -> bool:
	var def = ItemDatabase.get_item(item.item_id)
	return def != null and def.category == "wand_module"

static func _is_bottle(item: ItemInstance) -> bool:
	return item.item_id in [TreasureChestScript.LOOT_BOTTLE, TreasureChestScript.UPGRADED_LOOT_BOTTLE, TreasureChestScript.CRACKED_LOOT_BOTTLE]

func _test_normal_rewards() -> void:
	for layer in [1, 2, 4]:
		var rng := RandomNumberGenerator.new()
		rng.seed = 7100 + layer
		var trials := 3000
		var module_chests := 0
		var multi_module := 0
		var usable := true
		var min_items := true
		for i in trials:
			var rewards: Array[ItemInstance] = TreasureChestScript.roll_rewards(layer, rng)
			var modules := 0
			var has_supply := false
			var has_material := false
			for item in rewards:
				if _is_module(item):
					modules += 1
				elif _is_bottle(item):
					var cap := item.get_container_capacity()
					var units := item.get_contents_total_units()
					has_supply = has_supply or (units >= 1.0 and units >= cap * TreasureChestScript.NORMAL_BOTTLE_MIN_FILL - 0.001 and units <= cap + 0.001)
				else:
					var def = ItemDatabase.get_item(item.item_id)
					has_material = has_material or (def != null and def.category == "material")
			if modules > 0:
				module_chests += 1
			if modules > 1:
				multi_module += 1
			usable = usable and has_supply and has_material
			min_items = min_items and rewards.size() >= TreasureChestScript.MIN_NORMAL_REWARDS
		var rate := float(module_chests) / float(trials)
		check(rate >= 0.26 and rate <= 0.34, "layer %d normal chest module rate ~30%% (got %.3f)" % [layer, rate])
		check(multi_module == 0, "layer %d normal chest never drops a second module (got %d)" % [layer, multi_module])
		check(usable, "layer %d every normal chest has a usable filled bottle and materials" % layer)
		check(min_items, "layer %d every normal chest has at least %d items" % [layer, TreasureChestScript.MIN_NORMAL_REWARDS])

func _test_bottle_profiles() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 61194
	var trials := 2000
	for layer in [1, 2]:
		for starter in [true, false]:
			var counts := [0, 0, 0, 0]
			var specials := 0
			var valid := true
			for i in trials:
				var bottle: ItemInstance = TreasureChestScript.roll_starter_rewards(layer, rng)[2] if starter else TreasureChestScript.roll_normal_bottle(layer, rng)
				var e := bottle.get_contents_unit_effects()
				if e.is_empty() or e.size() > 3:
					valid = false
					break
				counts[e.size()] += 1
				var special := e.has("shock") or e.has("homing") or e.has("gust") or e.has("brittle")
				if special:
					specials += 1
					valid = valid and e.has("damage_strength") and e.values().max() >= 0.50
				if starter:
					var fill := bottle.get_contents_total_units() / bottle.get_container_capacity()
					valid = valid and fill >= 0.54999 and fill <= 0.95001 and e.values().max() >= 0.39999
					valid = valid and (e.has("damage_strength") or e.has("burning") or e.has("frost"))
				if e.has("burning"):
					valid = valid and e.burning > 0.50 and not e.has("wet") and not e.has("frost")
				var buffs := int(e.has("agility")) + int(e.has("armor")) + int(e.has("heal_fraction"))
				valid = valid and (buffs == 0 or buffs == e.size())
			var label := "layer %d %s" % [layer, "starter" if starter else "wild"]
			check(valid, label + " bottles keep usable concentrations and compatible effects")
			if starter:
				check(counts[1] == 0 and counts[2] in range(1500, 1701) and specials == 0, label + " has 80% dual effects and no exotic dependencies")
			else:
				check(counts[1] in range(500, 701) and counts[3] in range(140, 261), label + " keeps pure and triple rolls near 30% and 10%")
				var rate := float(specials) / trials
				check(absf(rate - (0.084 if layer == 1 else 0.126)) < 0.03, label + " special rolls scale with depth")

func _test_cracked_vials() -> void:
	var registered := ItemDatabase.get_item(TreasureChestScript.CRACKED_LOOT_BOTTLE) != null
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var trials := 4000
	var cracked := 0
	var glass := 0
	var states_ok := true
	var filled_ok := true
	for i in trials:
		var bottle: ItemInstance = TreasureChestScript.roll_normal_bottle(1, rng)
		if bottle.item_id == TreasureChestScript.CRACKED_LOOT_BOTTLE:
			cracked += 1
			var state: Variant = bottle.states.get("cracking")
			states_ok = states_ok and state is Dictionary and is_equal_approx(float(state.get("remaining", 0.0)), 300.0) and is_equal_approx(float(state.get("lifetime", 0.0)), 300.0)
		elif bottle.item_id == TreasureChestScript.LOOT_BOTTLE:
			glass += 1
			states_ok = states_ok and not bottle.states.has("cracking")
		filled_ok = filled_ok and bottle.get_contents_total_units() >= 1.0
	if registered:
		var rate := float(cracked) / float(cracked + glass)
		check(rate >= 0.46 and rate <= 0.54, "layer 1 cracked vial rate ~50%% (got %.3f)" % rate)
		check(states_ok and cracked > 0, "cracked vials start a 300 s cracking timer; glass vials do not")
	else:
		print("NOTE cracked_glass_vial not registered yet; bottles fall back to glass_vial")
		check(cracked == 0 and glass == trials, "unregistered cracked vial falls back to glass_vial")
	check(filled_ok, "every normal bottle holds at least 1 unit")
	# Layer 2 resin flasks never crack.
	var resin_cracked := false
	for i in 1500:
		var bottle: ItemInstance = TreasureChestScript.roll_normal_bottle(2, rng)
		if bottle.item_id == TreasureChestScript.UPGRADED_LOOT_BOTTLE and bottle.states.has("cracking"):
			resin_cracked = true
	check(not resin_cracked, "layer 2 resin flasks never get a cracking timer")

func _test_golden_rewards() -> void:
	for layer in [1, 2, 3, 4]:
		var rng := RandomNumberGenerator.new()
		rng.seed = 9300 + layer
		var trials := 1500
		var ok := true
		var rare := 0
		var total_modules := 0
		var two := 0
		var no_cracked := true
		for i in trials:
			var rewards: Array[ItemInstance] = TreasureChestScript.roll_golden_rewards(layer, rng)
			var mod_ids: Array[String] = []
			for item in rewards:
				if item.item_id == TreasureChestScript.CRACKED_LOOT_BOTTLE:
					no_cracked = false
				if _is_module(item):
					var rarity := _module_rarity(item.item_id, layer)
					ok = ok and rarity in [WandModuleCatalog.RARITY_UNCOMMON, WandModuleCatalog.RARITY_RARE]
					if rarity == WandModuleCatalog.RARITY_RARE:
						rare += 1
					mod_ids.append(item.item_id)
			ok = ok and mod_ids.size() >= 1 and mod_ids.size() <= 2
			if mod_ids.size() == 2:
				two += 1
				ok = ok and mod_ids[0] != mod_ids[1]
			total_modules += mod_ids.size()
		var rare_share := float(rare) / float(maxi(total_modules, 1))
		var expected := TreasureChestScript.GOLDEN_RARE_WEIGHT_L1 if layer == 1 else TreasureChestScript.GOLDEN_RARE_WEIGHT
		check(ok, "layer %d golden chest always has 1-2 distinct uncommon/rare modules" % layer)
		check(absf(rare_share - expected) < 0.05, "layer %d golden rare share ~%.2f (got %.3f)" % [layer, expected, rare_share])
		check(absf(float(two) / float(trials) - TreasureChestScript.GOLDEN_SECOND_MODULE_CHANCE) < 0.04, "layer %d golden second module ~20%% (got %.3f)" % [layer, float(two) / float(trials)])
		check(no_cracked, "layer %d golden chest never gives a cracked vial" % layer)

func _test_starter_rewards() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5150
	var ok := true
	for layer in [1, 2]:
		for i in 300:
			var rewards: Array[ItemInstance] = TreasureChestScript.roll_starter_rewards(layer, rng)
			var ids: Array[String] = []
			var modules := 0
			for item in rewards:
				ids.append(item.item_id)
				if _is_module(item):
					modules += 1
			ok = ok and modules == 1 and ids.has("mat_metal") and ids.has("mat_parts") and not ids.has(TreasureChestScript.SCROLL)
			ok = ok and ids.has(TreasureChestScript.LOOT_BOTTLE) and not ids.has(TreasureChestScript.CRACKED_LOOT_BOTTLE)
	check(ok, "starter chest keeps metal, parts, glass vial and exactly one module without scrolls")

func _make_chest(tier: String, at: Vector3, tier_before_tree := true) -> Node3D:
	var chest = ChestScene.instantiate()
	if tier_before_tree:
		chest.set_chest_tier(tier)
	chest.position = at
	root.add_child(chest)
	if not tier_before_tree:
		chest.set_chest_tier(tier)
	return chest

func _ray_hits(chest: Node3D, mask: int) -> bool:
	var space := (chest as Node3D).get_world_3d().direct_space_state
	var origin := chest.global_position + Vector3(0.0, 0.3, -3.0)
	var query := PhysicsRayQueryParameters3D.create(origin, origin + Vector3(0.0, 0.0, 6.0), mask)
	var hit := space.intersect_ray(query)
	return not hit.is_empty() and hit.get("collider") == chest

static func _gold_count(chest: Node) -> int:
	var count := 0
	for node in chest.get_node("Model").find_children("GoldTrim*", "MeshInstance3D", true, false):
		count += 1
	return count

func _test_gold_trim() -> void:
	var normal := _make_chest(TreasureChestScript.TIER_NORMAL, Vector3(40, 0, 0))
	var golden_before := _make_chest(TreasureChestScript.TIER_GOLDEN, Vector3(44, 0, 0), true)
	var golden_after := _make_chest(TreasureChestScript.TIER_GOLDEN, Vector3(48, 0, 0), false)
	await frames(1)
	check(not normal.is_golden() and _gold_count(normal) == 0, "normal chest has no gold trim")
	var lid_trim: int = golden_before.get_node("Model/Lid").find_children("GoldTrim*", "MeshInstance3D", true, false).size()
	var case_trim: int = golden_before.get_node("Model/Case").find_children("GoldTrim*", "MeshInstance3D", false, false).size()
	check(golden_before.is_golden() and lid_trim > 10 and case_trim >= 12, "golden tier set before add_child builds trim on lid (%d) and case (%d)" % [lid_trim, case_trim])
	check(golden_after.is_golden() and _gold_count(golden_after) == _gold_count(golden_before), "golden tier set after add_child builds the same trim")
	var info: Dictionary = golden_before.get_hover_info(true)
	check(info.title == "黄金宝箱" and String(info.body).contains("罕见") and (info.accent as Color).g > 0.7, "golden hover title, hint and gold accent")
	golden_after.set_chest_tier(TreasureChestScript.TIER_NORMAL)
	await frames(1)
	check(_gold_count(golden_after) == 0 and golden_after.get_hover_info().title == "普通宝箱", "switching back to normal removes the trim")
	for c in [normal, golden_before, golden_after]:
		c.queue_free()
	await frames(1)

func _test_live_open_dissolves() -> void:
	var spy := LootSpy.new()
	spy.add_to_group("world_loot_spawners")
	root.add_child(spy)
	var nav := NavSpy.new()
	nav.add_to_group("harvest_navigation")
	root.add_child(nav)
	var chest := _make_chest(TreasureChestScript.TIER_GOLDEN, Vector3(10, 0, 0))
	var opened := [0]
	chest.opened.connect(func(): opened[0] += 1)
	await frames(3)
	check(_ray_hits(chest, LASER_MASK) and _ray_hits(chest, PICK_MASK), "closed chest blocks the laser mask and is pickable")
	check(chest.open_chest(true, 0), "golden chest opens")
	var golden_modules := 0
	for id in spy.spawned:
		var rarity := _module_rarity(id, maxi(1, RecipeUnlockManager.current_layer))
		if rarity in [WandModuleCatalog.RARITY_UNCOMMON, WandModuleCatalog.RARITY_RARE]:
			golden_modules += 1
	check(golden_modules >= 1, "live golden open spawns an uncommon/rare module (%s)" % str(spy.spawned))
	check(chest.collision_layer == 0 and opened[0] == 1 and nav.changed.has(chest), "open clears collision layer, emits opened once and notifies navigation")
	await frames(2)
	var case_shape := chest.get_node("CaseCollision") as CollisionShape3D
	var lid_shape := chest.get_node("LidCollision") as CollisionShape3D
	check(case_shape.disabled and lid_shape.disabled, "case and lid shapes are disabled")
	check(not _ray_hits(chest, LASER_MASK) and not _ray_hits(chest, PICK_MASK), "laser-mask and pick rays pass through the opened chest")
	var loot_count := spy.spawned.size()
	check(not chest.open_chest(true, 0) and spy.spawned.size() == loot_count and opened[0] == 1, "second open is rejected without more loot")
	var model := chest.get_node("Model") as Node3D
	check(model.visible and chest.is_processing(), "model is still visible while dissolving")
	await create_timer(TreasureChestScript.DISSOLVE_DELAY + TreasureChestScript.DISSOLVE_TIME * 0.25).timeout
	var mid: float = chest.get_dissolve_progress()
	check(mid > 0.0 and mid < 1.0 and model.visible, "dissolve is mid-way after ~0.7-1.3 s (progress %.2f)" % mid)
	var waited := 0
	while model.visible and waited < 400:
		await process_frame
		waited += 1
	check(not model.visible and not chest.is_processing() and chest.get_dissolve_progress() == 1.0, "model hides once the dissolve completes")
	check(is_instance_valid(chest) and chest.is_inside_tree() and chest.is_open and not chest.is_queued_for_deletion(), "chest node stays alive and open for saves")
	var lid := chest.get_node("Model/Lid") as Node3D
	check(is_equal_approx(lid.rotation_degrees.x, TreasureChestScript.OPEN_ANGLE), "lid ends at the open angle")
	chest.queue_free()
	spy.queue_free()
	nav.queue_free()
	await frames(1)

func _test_restore_paths() -> void:
	var spy := LootSpy.new()
	spy.add_to_group("world_loot_spawners")
	root.add_child(spy)
	var opened := [0]

	var chest := _make_chest(TreasureChestScript.TIER_NORMAL, Vector3(14, 0, 0))
	chest.opened.connect(func(): opened[0] += 1)
	await frames(2)
	check(chest.restore_opened_state(), "restore_opened_state reports a newly restored chest")
	var model := chest.get_node("Model") as Node3D
	check(chest.is_open and not model.visible and chest.collision_layer == 0 and not chest.is_processing() and not chest.is_physics_processing(), "restore jumps straight to the dissolved state")
	check(spy.spawned.is_empty() and opened[0] == 0, "restore spawns no loot and does not emit opened")
	await frames(2)
	check(not _ray_hits(chest, LASER_MASK) and not _ray_hits(chest, PICK_MASK), "restored chest leaves no invisible wall")
	check(not chest.restore_opened_state(), "second restore is a no-op")

	# Restore requested before the chest enters the tree (save load order).
	var early = ChestScene.instantiate()
	early.position = Vector3(18, 0, 0)
	early.restore_opened_state()
	root.add_child(early)
	await frames(2)
	check(early.is_open and not (early.get_node("Model") as Node3D).visible and early.collision_layer == 0 and not _ray_hits(early, LASER_MASK), "restore before ready applies on enter")

	# Co-op late-join history replay goes through shared_harvest._apply with live=false.
	var harvest = SharedHarvestScript.new()
	root.add_child(harvest)
	var replay := _make_chest(TreasureChestScript.TIER_GOLDEN, Vector3(22, 0, 0))
	replay.opened.connect(func(): opened[0] += 1)
	await frames(2)
	harvest._apply(replay, {"claimant": 1}, false, false)
	check(replay.is_open and not (replay.get_node("Model") as Node3D).visible and spy.spawned.is_empty() and opened[0] == 0, "history replay restores instantly without loot or signal")
	# Offline live open through the same entry point still animates and awards.
	var live := _make_chest(TreasureChestScript.TIER_NORMAL, Vector3(26, 0, 0))
	await frames(2)
	harvest._apply(live, {"claimant": 1}, true, true)
	check(live.is_open and (live.get_node("Model") as Node3D).visible and live.is_processing() and spy.spawned.size() >= TreasureChestScript.MIN_NORMAL_REWARDS, "live shared apply plays the dissolve and awards loot")
	for n in [chest, early, replay, live, harvest, spy]:
		n.queue_free()
	await frames(1)

func _test_thorn_cage_unlock_after_open() -> void:
	var chest := _make_chest(TreasureChestScript.TIER_GOLDEN, Vector3(30, 0, 0))
	var cage = DryThornCageScript.wrap_chest(chest)
	await frames(2)
	check(chest.has_meta("thorn_cage_locked") and chest.collision_layer & (1 << 4) == 0, "thorn cage strips the chest pick layer")
	# A co-op live open can land while the local cage still stands.
	chest.open_chest(false, 0)
	# The cage puts back the layer it saved, then frees itself.
	cage._unlock_chest()
	chest.remove_child(cage)
	cage.free()
	await frames(2)
	check(chest.collision_layer == 0 and not _ray_hits(chest, LASER_MASK), "clearing a cage after open does not restore collision")
	# Save restore re-creates generated cages; an opened chest drops its cage.
	var restored := _make_chest(TreasureChestScript.TIER_GOLDEN, Vector3(34, 0, 0))
	DryThornCageScript.wrap_chest(restored)
	await frames(2)
	restored.restore_opened_state()
	await frames(2)
	check(restored.get_node_or_null("DryThornCage") == null and not restored.has_meta("thorn_cage_locked") and restored.collision_layer == 0 and not _ray_hits(restored, LASER_MASK), "restoring an opened chest removes its regenerated thorn cage")
	restored.queue_free()
	chest.queue_free()
	await frames(1)
