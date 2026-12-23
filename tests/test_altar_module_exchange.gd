extends SceneTree

const CRYSTAL := "cognition_crystal"
const SOURCE := "mod_extend"

var failures := 0

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failures += int(not ok)

func _initialize() -> void:
	var inv := Inventory.new()
	_test_catalog(inv)
	_test_transaction(inv)
	_test_save(inv)
	_test_scroll(inv)
	inv.free()
	quit(int(failures > 0))

func _test_catalog(inv: Inventory) -> void:
	for id in ["pipe_straight", "pipe_elbow", "pipe_tee", "pipe_cross", "coupler_dual", "mod_delay_025"]:
		inv.reset()
		inv.add_item(id, 1)
		inv.add_item(CRYSTAL, 1)
		var before := inv.serialize_module_exchange()
		check(not inv.begin_module_exchange(id, "tent").ok and inv.serialize_module_exchange() == before
				and inv.get_item_count(id) == 1 and inv.get_item_count(CRYSTAL) == 1,
				"Reject %s without payment, reservation or reroll" % id)
	for rarity in ["common", "uncommon", "rare"]:
		var ids := WandModuleCatalog.get_all_module_ids_by_rarity(rarity)
		var valid := ids.size() >= 4
		for source in ids:
			inv.reset()
			inv.add_item(source, 1)
			inv.add_item(CRYSTAL, 1)
			var result := inv.begin_module_exchange(source)
			var choices := inv.get_module_exchange_choices()
			valid = valid and result.ok and choices.size() == 3 and not choices.has(source)
			for id in choices:
				valid = valid and ids.has(id) and choices.count(id) == 1 and ItemDatabase.get_item(id).category == "wand_module"
		check(valid, "Three distinct same-tier alternatives for every %s module" % rarity)

func _test_transaction(inv: Inventory) -> void:
	inv.reset()
	inv.add_item(SOURCE, 1)
	check(not inv.begin_module_exchange(SOURCE).ok and inv.get_item_count(SOURCE) == 1, "Missing crystal keeps source")
	inv.add_item(CRYSTAL, 1)
	inv.equip_to_main_hand_from_stack(0)
	check(not inv.begin_module_exchange(SOURCE).ok and not inv.begin_module_exchange(CRYSTAL).ok
			and inv.get_item_count(CRYSTAL) == 1, "Held items and non-modules cannot be offered")
	inv.unequip_main_hand()
	var result := inv.begin_module_exchange(SOURCE)
	var choices := inv.get_module_exchange_choices()
	check(result.ok and result.choices == choices and inv.stacks.is_empty(), "Draw debits both inputs without granting any reward yet")
	if choices.size() != 3:
		return
	result.choices.clear()
	inv.get_module_exchange_choices().clear()
	check(not inv.claim_module_exchange(SOURCE).ok and choices == inv.get_module_exchange_choices(), "Invalid claim and client edits leave the offer intact")
	inv.add_item("mat_pebble", 75)
	check(not inv.claim_module_exchange(choices[1]).ok and inv.get_module_exchange_choices() == choices, "Full backpack retains the exact offer")
	inv.remove_item("mat_pebble", 75)
	inv.inventory_changed.connect(func():
		check(inv.get_module_exchange_choices().is_empty() and not inv.claim_module_exchange(choices[2]).ok, "Observer cannot double-claim")
	, CONNECT_ONE_SHOT)
	check(inv.claim_module_exchange(choices[1]).ok and inv.get_item_count(choices[1]) == 1 and inv.stacks.size() == 1
			and not inv.claim_module_exchange(choices[0]).ok, "One reward only, remaining offers destroyed")

func _test_save(inv: Inventory) -> void:
	inv.reset()
	inv.add_item(SOURCE, 2)
	inv.add_item(CRYSTAL, 2)
	var saves := SaveManager.new()
	var before: Dictionary = JSON.parse_string(JSON.stringify(saves.capture_player_bundle(null, null, inv)))
	inv.begin_module_exchange(SOURCE)
	var choices := inv.get_module_exchange_choices()
	if choices.size() != 3:
		check(false, "Expected an offer before saving")
		return
	var paid: Dictionary = JSON.parse_string(JSON.stringify(saves.capture_player_bundle(null, null, inv)))
	var peer := Inventory.new()
	check(not peer.claim_module_exchange(choices[0]).ok, "A different player has no access to the offer")
	saves.apply_player_bundle(null, null, peer, before)
	check(peer.begin_module_exchange(SOURCE).choices == choices, "Replaying a pre-payment save gives the same draw")
	peer.claim_module_exchange(choices[0])
	check(inv.get_module_exchange_choices() == choices and inv.get_item_count(choices[0]) == 0, "Player inventories settle independently")
	peer.free()
	inv.reset()
	check(inv.get_module_exchange_choices().is_empty(), "Reset clears pending offer")
	saves.apply_player_bundle(null, null, inv, paid)
	check(not inv.begin_module_exchange(SOURCE).ok and choices == inv.get_module_exchange_choices()
			and inv.get_item_count(SOURCE) == 1 and inv.get_item_count(CRYSTAL) == 1, "Reload restores paid choices, rejects rerolls and duplicate payment")
	inv.claim_module_exchange(choices[2])
	saves.apply_player_bundle(null, null, inv, saves.capture_player_bundle(null, null, inv))
	check(not inv.claim_module_exchange(choices[2]).ok and inv.get_item_count(choices[2]) == 1, "Settled save cannot duplicate reward")
	paid.inventory.module_exchange.choices[1] = "nozzle_jet"
	saves.apply_player_bundle(null, null, inv, paid)
	check(inv.get_module_exchange_choices().is_empty(), "A rare candidate cannot enter a common offer on load")
	paid.inventory.module_exchange.choices[1] = choices[0]
	saves.apply_player_bundle(null, null, inv, paid)
	check(inv.get_module_exchange_choices().is_empty(), "Malformed offer discarded")
	inv.begin_module_exchange(SOURCE)
	before.inventory.erase("module_exchange")
	saves.apply_player_bundle(null, null, inv, before)
	check(inv.get_module_exchange_choices().is_empty() and inv.get_item_count(SOURCE) == 2, "Legacy saves do not inherit a pending offer")
	inv.restore_module_exchange({"input": "pipe_straight", "choices": ["pipe_elbow", "pipe_tee", "pipe_cross"], "site": "tent"})
	var legacy := inv.claim_module_exchange("pipe_elbow")
	check(legacy.ok and legacy.site == "tent" and not inv.claim_module_exchange("pipe_cross").ok,
			"An already paid legacy offer settles once and identifies its reserved altar")

func _test_scroll(inv: Inventory) -> void:
	inv.reset()
	var stats := SlimeStats.new()
	inv.setup(stats)
	RecipeUnlockManager.reset_defaults()
	RecipeUnlockManager.enter_layer(2) # Legacy scrolls can teach missed first-layer recipes.
	inv.add_item("recipe_scroll", 1)
	inv.add_item(SOURCE, 1)
	inv.add_item(CRYSTAL, 1)
	var recipes := RecipeUnlockManager.scroll_choices()
	inv.begin_module_exchange(SOURCE)
	var choices := inv.get_module_exchange_choices()
	check(choices.size() == 3 and RecipeUnlockManager.scroll_choices() == recipes, "Conversion grants no recipe knowledge")
	var result := inv.use_item_at(0)
	check(result.ok and result.recipe_id in recipes and RecipeUnlockManager.is_unlocked(result.recipe_id)
			and inv.stacks.is_empty() and inv.get_module_exchange_choices() == choices,
			"Reading a legacy scroll is independent of pending module choices")
	stats.free()
