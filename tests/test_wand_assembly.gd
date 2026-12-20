extends SceneTree

var _failures: int = 0
var _checks: int = 0

func _check(cond: bool, label: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		printerr("FAIL: ", label)

func _initialize() -> void:
	ItemDatabase.ensure_init()
	_test_item_and_recipe_defs()
	_test_starter_wand_and_mass()
	_test_split_and_merge_circuits()
	_test_ancient_wand_locked_module()
	_test_broken_weapon_preserves_contents_and_blocks_cast()
	_test_sling_pouch_no_infusion()
	_test_save_load_roundtrip()

	print("test_wand_assembly: checks=%d failures=%d" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)

func _test_item_and_recipe_defs() -> void:
	var simple := ItemDatabase.get_item("simple_wand")
	_check(simple != null and simple.display_name == "基础引液杖", "simple_wand renamed to 基础引液杖")
	_check(simple.is_wand(), "simple_wand is_wand()")
	_check(not simple.is_chargeable_weapon(), "simple_wand is no longer old chargeable weapon")
	_check(simple.channel_capacities.is_empty(), "simple_wand has no fixed channel_capacities")

	var ancient := ItemDatabase.get_item("ancient_wand")
	_check(ancient != null and ancient.display_name == "古代引液杖", "ancient_wand renamed to 古代引液杖")
	_check(ancient.channel_capacities.is_empty(), "ancient_wand has no fixed channel_capacities")

	for pid in ["pipe_straight", "pipe_elbow", "pipe_tee"]:
		var pdef := ItemDatabase.get_item(pid)
		_check(pdef != null and pdef.is_wand_module(), "%s registered as wand_module" % pid)
		_check(pdef.mass_kg > 0.0, "%s has positive mass" % pid)

	for rid in ["craft_pipe_straight", "craft_pipe_elbow", "craft_pipe_tee"]:
		var rdef := ItemDatabase.get_recipe(rid)
		_check(rdef != null, "recipe %s exists" % rid)
		_check(rdef != null and rdef.output_count == 2, "recipe %s outputs 2 pipes" % rid)

func _test_starter_wand_and_mass() -> void:
	var wand := WandAssembly.create_starter_simple_wand()
	_check(wand != null and wand.item_id == "simple_wand", "starter wand created")
	var eval := WandAssembly.evaluate_circuit(wand)
	_check(bool(eval.get("is_ready", false)), "starter wand circuit is ready")
	_check(eval.get("streams", []).size() == 1, "starter wand has 1 straight stream")
	_check(absf(wand.get_contents_total_units() - 3.0) < 0.001, "starter wand holds three units")
	_check(eval.shots_remaining == 30, "starter straight circuit has 30 shots")
	_check(absf(wand.get_channel_capacity("contents") - 3.0) < 0.001, "starter wand capacity comes from glass_vial (3.0)")

	var base_mass := wand.get_def().mass_kg
	var bottle := WandAssembly.get_inlet_bottle(wand, 0)
	_check(bottle != null and ItemInstance.Mixture.same_properties(bottle.get_contents_unit_effects(), ItemDatabase.get_item("bubble_water").effects), "starter inlet contains only bubble water")
	_check(wand.get_inspection_mixture_properties().contains("「捣药」") and bottle.get_inspection_mixture_properties().contains("「捣药」"), "loaded wand and vial details point to brewing")
	_check(ItemInstance.new("glass_vial").get_inspection_mixture_properties().is_empty(), "empty vial has no brewing hint")
	var expected_mass := base_mass + bottle.get_total_mass() + 3.0 * ItemDatabase.get_item("pipe_straight").mass_kg
	_check(absf(wand.get_total_mass() - expected_mass) < 0.001, "starter wand total mass includes chassis + bottle + 3 pipes")

	# Removing a pipe breaks circuit and lowers mass
	var removed := WandAssembly.remove_module_at(wand, 1, 1)
	_check(not removed.is_empty(), "middle pipe removed")
	var eval_broken_circuit := WandAssembly.evaluate_circuit(wand)
	_check(not bool(eval_broken_circuit.get("is_ready", true)), "removing middle pipe disconnects circuit")
	_check(str(eval_broken_circuit.get("status_reason", "")) == "液路未连通至杖尖", "disconnected reason matches")
	_check(wand.get_total_mass() < expected_mass - 0.05, "removing pipe reduces wand mass")

func _test_split_and_merge_circuits() -> void:
	# Build 2-way split on 3x3:
	# (0,1) tee rot 2 -> ports [RIGHT, LEFT, DOWN] ... wait let's check exact rotated ports:
	# pipe_tee base ports: [LEFT(3), RIGHT(1), UP(0)]
	# rot=0: LEFT, RIGHT, UP -> enters LEFT at (0,1), exits RIGHT to (1,1) and UP to (0,0)
	var wand := ItemInstance.new("simple_wand", 1, 100.0)
	WandAssembly.ensure_assembly(wand)
	var vial := ItemInstance.new("glass_vial", 1, 100.0)
	vial.add_mixture({"bubble_water": 1.0})
	WandAssembly.set_inlet_bottle(wand, vial, 0)

	# Row 1: (0,1) tee rot 0 (LEFT, RIGHT, UP) -> goes to (1,1) straight -> (2,1) straight -> outlet row 1
	# Row 0: (0,0) elbow rot 2 (RIGHT, DOWN) -> goes to (1,0) straight -> (2,0) straight -> outlet row 0
	WandAssembly.place_module(wand, "pipe_tee", 0, 1, 0)
	WandAssembly.place_module(wand, "pipe_straight", 1, 1, 0)
	WandAssembly.place_module(wand, "pipe_straight", 2, 1, 0)
	WandAssembly.place_module(wand, "pipe_elbow", 0, 0, 2)
	WandAssembly.place_module(wand, "pipe_straight", 1, 0, 0)
	WandAssembly.place_module(wand, "pipe_straight", 2, 0, 0)

	var eval_split := WandAssembly.evaluate_circuit(wand)
	_check(bool(eval_split.get("is_ready", false)), "split circuit is ready")
	_check(eval_split.get("streams", []).size() == 2, "split circuit yields 2 streams")

	# Now re-merge at (2,1): replace (2,0) with elbow rot 3 (DOWN, LEFT) and (2,1) with tee rot 0 (LEFT, RIGHT, UP)
	WandAssembly.remove_module_at(wand, 2, 0)
	WandAssembly.remove_module_at(wand, 2, 1)
	WandAssembly.place_module(wand, "pipe_elbow", 2, 0, 3)
	WandAssembly.place_module(wand, "pipe_tee", 2, 1, 0)

	var eval_merge := WandAssembly.evaluate_circuit(wand)
	_check(bool(eval_merge.get("is_ready", false)), "merged circuit is ready")
	var streams: Array = eval_merge.get("streams", [])
	_check(streams.size() == 1, "merged circuit converges into 1 stream")
	if streams.size() == 1:
		_check(int(streams[0].get("merged_count", 1)) >= 2, "merged stream has merged_count >= 2")
		_check(float(streams[0].get("power_scale", 1.0)) > 1.3, "merged stream has boosted power_scale")
		_check(int(streams[0].get("pierce_count", 0)) >= 1, "merged stream has pierce_count >= 1")

func _test_ancient_wand_locked_module() -> void:
	var ancient := ItemInstance.new("ancient_wand", 1, 100.0)
	var asm := WandAssembly.ensure_assembly(ancient)
	_check(int(asm.get("grid_w", 0)) == 4 and int(asm.get("grid_h", 0)) == 3, "ancient_wand is 4x3")
	var builtin := WandAssembly.get_module_at(ancient, 1, 1)
	_check(not builtin.is_empty() and bool(builtin.get("locked", false)), "ancient_wand has locked built-in module at (1,1)")
	_check(not WandAssembly.rotate_module(ancient, 1, 1, 1), "locked module cannot be rotated")
	_check(WandAssembly.remove_module_at(ancient, 1, 1).is_empty(), "locked module cannot be removed")
	_check(not WandAssembly.move_module(ancient, str(builtin.get("uid", "")), 2, 1, 0), "locked module cannot be moved")

func _test_broken_weapon_preserves_contents_and_blocks_cast() -> void:
	var inv := Inventory.new()
	var broken_events: Array = []
	inv.item_broken_by_durability.connect(func(id: String, cnt: int): broken_events.append({"id": id, "cnt": cnt}))

	var wand := WandAssembly.create_starter_simple_wand()
	wand.durability = 0.5
	inv.add_instance(wand)
	inv.hotbar_slots[0] = inv.stacks[0]
	inv.stacks.remove_at(0)
	inv.active_hotbar_index = 0

	# Cast once -> wear (0.1 * 12 = 1.2) breaks durability to 0.0
	var cast1 := inv.take_wand_cast()
	_check(bool(cast1.get("ok", false)), "first cast succeeds before breaking")
	_check(inv.main_hand_item == wand, "broken wand is NOT destroyed/removed from hotbar")
	_check(wand.is_broken() and absf(wand.durability) < 0.001, "wand durability clamped to 0.0 and is_broken()")
	_check(broken_events.size() == 1 and broken_events[0]["id"] == "simple_wand", "item_broken_by_durability emitted")

	# Second cast must be blocked (reset cooldown to test broken check directly)
	inv._wand_ready_at_ms = 0
	var cast2 := inv.take_wand_cast()
	_check(not bool(cast2.get("ok", true)), "broken wand cannot cast")
	_check(str(cast2.get("reason", "")).find("已损坏") >= 0, "broken cast returns clear broken reason")

	# Bottle & modules are STILL inside and can be extracted to inventory!
	var bottle := WandAssembly.get_inlet_bottle(wand, 0)
	_check(bottle != null and bottle.get_contents_total_units() > 0.8, "bottle preserved inside broken wand")
	WandAssembly.set_inlet_bottle(wand, null, 0)
	_check(inv.return_disassembled_item(bottle), "bottle safely returned to inventory")
	var mods := WandAssembly.remove_all_unlocked_modules(wand)
	_check(mods.size() == 3, "all 3 straight pipes extracted from broken wand")
	inv.free()

func _test_sling_pouch_no_infusion() -> void:
	var sdef := ItemDatabase.get_item("sling_pouch")
	_check(sdef != null and sdef.is_sling(), "sling_pouch exists")
	_check(sdef.channel_capacities.is_empty(), "sling_pouch has no channel_capacities")
	_check(not sdef.is_chargeable_weapon(), "sling_pouch is not chargeable")

	var inv := Inventory.new()
	var sling := ItemInstance.new("sling_pouch", 1, 100.0)
	inv.hotbar_slots[0] = sling
	inv.active_hotbar_index = 0
	inv.add_item("mat_pebble", 3)

	var shot := inv.take_sling_shot()
	_check(bool(shot.get("ok", false)), "sling shot succeeds with pebble")
	_check(not shot.has("sample"), "sling shot has no liquid sample")
	_check(shot.has("base_effects"), "sling shot returns base_effects")

	# Broken sling blocked
	sling.durability = 0.0
	var shot_broken := inv.take_sling_shot()
	_check(shot_broken.is_empty(), "broken sling cannot fire")
	inv.free()

func _test_save_load_roundtrip() -> void:
	var wand := WandAssembly.create_starter_simple_wand()
	wand.durability = 0.0
	var data := SaveManager.serialize_item_instance(wand)
	var restored := SaveManager.deserialize_item_instance(data)
	_check(restored != null and restored.is_broken(), "restored wand keeps broken durability=0")
	var bottle := WandAssembly.get_inlet_bottle(restored, 0)
	_check(bottle != null and absf(bottle.get_contents_total_units() - 3.0) < 0.001, "restored wand keeps magazine bottle")
	var eval := WandAssembly.evaluate_circuit(restored)
	_check(bool(eval.get("structural_connected", false)), "restored wand keeps pipe layout")
	_check(not bool(eval.get("is_ready", true)), "restored broken wand is not ready to fire")
