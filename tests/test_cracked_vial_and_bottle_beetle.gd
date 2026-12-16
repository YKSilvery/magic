extends SceneTree

const CrackedVial := preload("res://scripts/data/cracked_vial.gd")
const Beetle := preload("res://scripts/world/giant_beetle.gd")
const Icons := preload("res://scripts/ui/pixel_icons.gd")
const SharedItemsScript := preload("res://scripts/net/shared_items.gd")
const SaveManagerScript := preload("res://scripts/persistence/save_manager.gd")

const ID := "cracked_glass_vial"

class SpawnSpy extends Node:
	var bodies: Array[PhysicalItem] = []
	var shells := 0
	var parent: Node3D

	func spawn_physical_item(inst: ItemInstance, origin: Vector3, _dir: Vector3 = Vector3.ZERO) -> PhysicalItem:
		var pi := PhysicalItem.new()
		parent.add_child(pi)
		pi.setup_from_instance(inst)
		pi.global_position = origin + Vector3.UP * 0.5
		bodies.append(pi)
		return pi

	func spawn_burst_loot(item_id: String, count: int, _pos: Vector3) -> void:
		if item_id == "mat_beetle_shell":
			shells += count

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

func make_cracked(units: float = 2.0, with_state := true) -> ItemInstance:
	var inst := ItemInstance.new(ID)
	inst.add_mixture({"bubble_water": units})
	if with_state:
		inst.states["cracking"] = {"remaining": 300.0, "lifetime": 300.0}
	return inst

func run() -> void:
	test_registration()
	test_crack_stages_and_text()
	test_open_inventory_crack_details()
	test_inventory_and_hotbar_expiry()
	test_decanted_liquid_survives()
	test_wand_inlet_expiry()
	await test_world_item_timer()
	test_save_and_coop_payload()
	test_variant_rate_and_determinism()
	await test_bottle_drops_on_flee_once()
	await test_bottle_drops_on_death_if_attached()
	quit(1 if failures > 0 else 0)

func test_registration() -> void:
	var def := ItemDatabase.get_item(ID)
	check(def != null, "cracked_glass_vial is registered")
	if def == null:
		return
	var glass := ItemDatabase.get_item("glass_vial")
	check(def.is_container and is_equal_approx(def.container_capacity, glass.container_capacity), "cracked vial is a container with glass_vial capacity")
	check(def.shatter_radius > 0.0, "cracked vial is throwable (shatter_radius > 0)")
	check(def.max_stack == 1, "cracked vial does not stack")
	var inst := make_cracked()
	check(WandAssembly.can_load_as_bottle(inst), "cracked vial can be loaded as a wand bottle")
	check(Icons.get_icon(ID) != null, "cracked vial has a base icon")
	check(Icons.get_icon_for_instance(inst) != null, "cracked vial instance has a dynamic icon")
	var vis := ItemMeshBuilder.build_world_visual(ID)
	check(ItemMeshBuilder.compute_local_aabb(vis).size.length() > 0.05, "cracked vial builds a world mesh")
	check(vis.find_child("CrackOverlay", true, false) != null, "cracked vial mesh carries a crack overlay")
	vis.free()
	var held := ItemInstance.new("glass_vial")
	var moved := inst.transfer_to(held, 1.0)
	check(is_equal_approx(Mixture_total(moved), 1.0), "liquid can be poured out of a cracked vial")
	var back := held.transfer_to(inst, 0.5)
	check(is_equal_approx(Mixture_total(back), 0.5), "liquid can be poured into a cracked vial")

func Mixture_total(parts: Dictionary) -> float:
	var t := 0.0
	for k in parts:
		t += float(parts[k])
	return t

func test_crack_stages_and_text() -> void:
	var inst := make_cracked()
	check(CrackedVial.get_stage(inst.states) == 0, "fresh cracked vial is stage 0")
	inst.advance_states(110.0)
	check(CrackedVial.get_stage(inst.states) == 1, "stage 1 after 110 s")
	inst.advance_states(90.0)
	check(CrackedVial.get_stage(inst.states) == 2, "stage 2 after 200 s")
	inst.advance_states(60.0)
	check(CrackedVial.get_stage(inst.states) == 3, "stage 3 after 260 s")
	var text := inst.get_inspection_contents()
	check(text.contains("濒临碎裂") and text.contains("0:40") and text.contains("完好的药瓶"), "inspection text shows crack stage, remaining time and the decant hint")
	var icon_a := Icons.get_icon_for_instance(make_cracked())
	var icon_b := Icons.get_icon_for_instance(inst)
	check(icon_a != icon_b, "inventory icon changes as cracks spread")
	var bare := ItemInstance.new(ID)
	bare.advance_states(1.0)
	check(CrackedVial.has_valid_state(bare.states) and bare.count == 1, "a cracked vial without a timer gets one instead of becoming permanent")

func test_open_inventory_crack_details() -> void:
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	var bottle := make_cracked()
	inv.add_instance(bottle)
	var ui := InventoryUI.new()
	root.add_child(ui)
	ui.setup(stats, inv, null)
	ui.open_panel()
	var grid := ui._grid_widget._grid
	var initial_cell := grid.get_child(0)
	var initial_icon := ui._preview_icon.texture
	inv.advance_states(1.1)
	ui._process(0.0)
	check(ui._preview_desc_lbl.text.contains("4:59"), "open detail countdown advances within a crack stage")
	check(grid.get_child(0) == initial_cell and ui._preview_icon.texture == initial_icon, "countdown does not rebuild grid cells or change their crack stage")
	inv.advance_states(104.0)
	var next_icon := Icons.get_icon_for_instance(bottle)
	var grid_icon := grid.get_child(0).find_child("PixelIcon", true, false) as TextureRect
	check(next_icon != initial_icon and ui._preview_icon.texture == next_icon and grid_icon.texture == next_icon,
		"the backpack cell and details preview show the same new crack stage")
	check(grid.get_child(0) == initial_cell, "a crack stage transition keeps the existing draggable cell")
	inv.advance_states(CrackedVial.LIFETIME_SEC)
	check(grid.get_child_count() == 0 and ui._preview_icon.texture == null, "shattering clears both the grid cell and the details preview")
	var wand := WandAssembly.create_starter_simple_wand()
	WandAssembly.set_inlet_bottle(wand, make_cracked())
	inv.add_instance(wand)
	inv.advance_states(2.2)
	ui._process(0.0)
	check(ui._preview_desc_lbl.text.contains("4:58"), "open wand details also show the live inlet countdown")
	ui.free()
	inv.free()
	stats.free()

func test_inventory_and_hotbar_expiry() -> void:
	var inv := Inventory.new()
	var events: Array = []
	inv.cracked_vial_shattered.connect(func(e: Dictionary): events.append(e))
	var in_pack := make_cracked(2.0)
	var in_hand := make_cracked(1.0)
	in_hand.states["cracking"]["remaining"] = 150.0
	var keeper := ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 1.0})
	inv.stacks.append(in_pack)
	inv.stacks.append(keeper)
	inv.hotbar_slots[0] = in_hand
	inv.advance_states(10.0)
	check(is_equal_approx(CrackedVial.get_remaining(in_pack.states), 290.0), "timer ticks in backpack stacks")
	check(is_equal_approx(CrackedVial.get_remaining(in_hand.states), 140.0), "timer ticks in hotbar / main hand")
	inv.advance_states(140.0)
	check(inv.hotbar_slots[0] == null, "hotbar vial shatters and is removed at expiry")
	check(inv.stacks.has(in_pack) and inv.stacks.has(keeper), "other items are untouched when the hand vial shatters")
	inv.advance_states(150.0)
	check(not inv.stacks.has(in_pack), "backpack vial shatters and is removed at expiry")
	check(inv.stacks.has(keeper) and is_equal_approx(keeper.get_contents_total_units(), 1.0), "sound glass vial and its liquid are kept")
	check(events.size() == 2 and String(events[0].get("location")) == "hand" and String(events[1].get("location")) == "backpack", "shatter events report where the vial was")
	check(events.size() == 2 and is_equal_approx(float(events[1].get("units", 0.0)), 2.0), "shatter event reports the lost liquid")
	inv.free()

func test_decanted_liquid_survives() -> void:
	var inv := Inventory.new()
	var cracked := make_cracked(2.5)
	var sound := ItemInstance.new("glass_vial")
	inv.stacks.append(cracked)
	inv.stacks.append(sound)
	var moved := inv.transfer_contents(cracked, sound, 2.0)
	check(is_equal_approx(Mixture_total(moved), 2.0), "inventory pour moves liquid from cracked vial into a sound vial")
	inv.advance_states(301.0)
	check(not inv.stacks.has(cracked), "cracked vial is lost at expiry")
	check(inv.stacks.has(sound) and is_equal_approx(sound.get_contents_total_units(), 2.0), "decanted liquid survives the shatter")
	inv.free()

func test_wand_inlet_expiry() -> void:
	var wand := WandAssembly.create_starter_simple_wand()
	var asm := WandAssembly.ensure_assembly(wand)
	(asm["inlets"] as Array).append({"id": "inlet_1", "row": 0, "col": 0, "side": "left", "bottle": null})
	var spare := ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 1.0})
	WandAssembly.set_inlet_bottle(wand, make_cracked(2.0), 0)
	WandAssembly.set_inlet_bottle(wand, spare, 1)
	var module_count := (asm["modules"] as Array).size()
	var inv := Inventory.new()
	var events: Array = []
	inv.cracked_vial_shattered.connect(func(e: Dictionary): events.append(e))
	inv.hotbar_slots[0] = wand
	inv.advance_states(100.0)
	var loaded := WandAssembly.get_inlet_bottle(wand, 0)
	check(loaded != null and is_equal_approx(CrackedVial.get_remaining(loaded.states), 200.0), "timer ticks for a cracked vial loaded in a wand inlet")
	check(wand.get_inspection_contents().contains("裂纹"), "wand inspection mentions the cracked bottle")
	inv.advance_states(201.0)
	check(WandAssembly.get_inlet_bottle(wand, 0) == null, "cracked inlet bottle shatters out of the wand")
	var other := WandAssembly.get_inlet_bottle(wand, 1)
	check(other != null and is_equal_approx(other.get_contents_total_units(), 1.0), "the wand's other bottle and liquid are kept")
	check(inv.hotbar_slots[0] == wand and (WandAssembly.ensure_assembly(wand)["modules"] as Array).size() == module_count, "the wand and its modules are kept")
	check(events.size() == 1 and String(events[0].get("location")) == "wand", "wand shatter is reported")
	inv.free()

func test_world_item_timer() -> void:
	var arena := Node3D.new()
	root.add_child(arena)
	var pi := PhysicalItem.new()
	arena.add_child(pi)
	pi.setup_from_instance(make_cracked(2.0, false))
	check(CrackedVial.has_valid_state(pi.states) and is_equal_approx(CrackedVial.get_remaining(pi.states), 300.0), "dropping a cracked vial without a timer starts the 5-minute timer")
	check(pi.is_in_group("timed_item_states"), "world cracked vial is ticked")
	check(pi.get_crack_stage_visual() == 0, "world mesh starts at crack stage 0")
	pi.advance_states(200.0)
	check(is_equal_approx(CrackedVial.get_remaining(pi.states), 100.0), "timer ticks for a world item")
	check(pi.get_crack_stage_visual() == 2, "world mesh crack overlay follows the stage")
	check(String(pi.get_hover_info(false).body).contains("1:40"), "world hover shows remaining time")
	var world_wand := WandAssembly.create_starter_simple_wand()
	WandAssembly.set_inlet_bottle(world_wand, make_cracked(1.0), 0)
	var wand_body := PhysicalItem.new()
	arena.add_child(wand_body)
	wand_body.setup_from_instance(world_wand)
	pi.advance_states(101.0)
	check(pi.is_claimed and pi.is_queued_for_deletion(), "world cracked vial shatters and despawns at expiry")
	wand_body.advance_states(301.0)
	var wand_back := wand_body.to_item_instance()
	check(not wand_body.is_queued_for_deletion() and WandAssembly.get_inlet_bottle(wand_back, 0) == null, "a wand lying in the world loses only its cracked bottle")
	await frames(1)
	arena.free()

func test_save_and_coop_payload() -> void:
	var inst := make_cracked(1.5)
	inst.advance_states(42.0)
	var data := SaveManagerScript.serialize_item_instance(inst)
	var parsed: Variant = JSON.parse_string(JSON.stringify(data))
	var restored := SaveManagerScript.deserialize_item_instance(parsed)
	check(restored != null and is_equal_approx(CrackedVial.get_remaining(restored.states), 258.0), "save/load keeps the remaining crack time")
	var wand := WandAssembly.create_starter_simple_wand()
	WandAssembly.set_inlet_bottle(wand, inst, 0)
	var wand_restored := SaveManagerScript.deserialize_item_instance(JSON.parse_string(JSON.stringify(SaveManagerScript.serialize_item_instance(wand))))
	var wb := WandAssembly.get_inlet_bottle(wand_restored, 0)
	check(wb != null and wb.item_id == ID and is_equal_approx(CrackedVial.get_remaining(wb.states), 258.0), "save/load keeps the crack time of a wand bottle")
	var net := SharedItemsScript.new()
	var payload := {"contents": inst.contents.duplicate(true), "states": inst.states.duplicate(true), "surface": {}}
	check(net._valid_drop_contents(ItemInstance.new(ID), payload), "co-op drop validation accepts the cracking state")
	net.free()

func test_variant_rate_and_determinism() -> void:
	var variants := 0
	var cracked := 0
	var samples := 3000
	var colors_ok := true
	for i in samples:
		var pos := Vector3(float(i % 97) * 3.17 - 150.0, 0.02 + float(i % 7) * 0.13, float(i / 97) * 4.41 - 70.0)
		var roll := Beetle.roll_back_bottle(pos)
		if roll.is_empty():
			continue
		variants += 1
		if String(roll.item_id) == ID:
			cracked += 1
		var inst := ItemInstance.new(String(roll.item_id), 1, 100.0, roll.contents)
		if inst.get_contents_total_units() <= 0.0 or inst.get_contents_total_units() > inst.get_container_capacity() + 0.001:
			colors_ok = false
	var rate := float(variants) / samples
	check(rate >= 0.10 and rate <= 0.17, "bottle beetle variant rate is ~13%% (got %.3f)" % rate)
	var cracked_share := float(cracked) / maxf(1.0, variants)
	check(cracked_share >= 0.30 and cracked_share <= 0.50, "~40%% of carried bottles are cracked (got %.2f)" % cracked_share)
	check(colors_ok, "every rolled bottle holds a valid liquid amount")
	var p := Vector3(12.34, 1.5, -56.78)
	check(Beetle.roll_back_bottle(p) == Beetle.roll_back_bottle(p), "variant roll is deterministic for the same spawn position")

func _find_variant_pos(want_cracked: bool) -> Vector3:
	for i in 5000:
		var pos := Vector3(float(i) * 1.37, 0.0, float(i % 13) * 2.1)
		var roll := Beetle.roll_back_bottle(pos)
		if not roll.is_empty() and (String(roll.item_id) == ID) == want_cracked:
			return pos
	return Vector3.INF

func _make_beetle_arena(pos: Vector3) -> Dictionary:
	var arena := Node3D.new()
	root.add_child(arena)
	var spy := SpawnSpy.new()
	spy.parent = arena
	spy.add_to_group("world_loot_spawners")
	arena.add_child(spy)
	var beetle := Beetle.new()
	beetle.position = pos
	arena.add_child(beetle)
	beetle.setup()
	return {"arena": arena, "spy": spy, "beetle": beetle}

func test_bottle_drops_on_flee_once() -> void:
	var pos := _find_variant_pos(true)
	check(pos.is_finite(), "found a spawn position that rolls a cracked bottle beetle")
	var ctx := _make_beetle_arena(pos)
	var beetle = ctx.beetle
	var spy: SpawnSpy = ctx.spy
	check(beetle.bottle_attached and String(beetle.back_bottle.item_id) == ID, "variant beetle carries the rolled bottle")
	check(beetle.find_child("BackBottle", true, false) != null, "variant beetle shows a back bottle")
	check(not beetle.back_bottle.has("states") or not CrackedVial.has_valid_state(beetle.back_bottle.get("states", {})), "carried cracked bottle has no running timer yet")
	check(bool(beetle.enemy_network_state()[7]), "network state reports the bottle attached")
	check(String(beetle.get_hover_info(true).body).contains("药瓶"), "beetle hover mentions the bottle")
	await frames(30)
	beetle.hp = Beetle.MAX_HP * 0.2
	beetle._enter(Beetle.Mode.FLEE)
	check(spy.bodies.size() == 1, "bottle rolls off when the beetle starts fleeing")
	if spy.bodies.size() == 1:
		var drop: PhysicalItem = spy.bodies[0]
		check(drop.item_id == ID and is_equal_approx(CrackedVial.get_remaining(drop.states), CrackedVial.LIFETIME_SEC), "dropped cracked vial starts its full timer at drop time")
		var expected := ItemInstance.new(String(beetle.back_bottle.item_id), 1, 100.0, beetle.back_bottle.contents)
		check(drop.contents == expected.contents, "dropped bottle holds exactly the rolled liquid")
	check(not beetle.bottle_attached and not bool(beetle.enemy_network_state()[7]), "network state reports the bottle gone")
	var back := beetle.find_child("BackBottle", true, false) as Node3D
	check(back == null or not back.visible, "back bottle visual is hidden after the drop")
	beetle._enter(Beetle.Mode.WANDER)
	beetle._enter(Beetle.Mode.FLEE)
	InteractionResolver.apply_damage_points(beetle, 200.0, {"source": "test"})
	check(spy.bodies.size() == 1, "bottle never drops twice (re-flee and death)")
	check(spy.shells == 1, "shell still drops on death")
	# Client replica: applying a network state with the bottle gone hides it without spawning anything.
	var replica = Beetle.new()
	replica.position = pos
	ctx.arena.add_child(replica)
	replica.setup()
	var state: Array = replica.enemy_network_state()
	state[7] = false
	replica.apply_enemy_network_state(state)
	check(not replica.bottle_attached and spy.bodies.size() == 1, "network state hides the back bottle on replicas without spawning a drop")
	await frames(1)
	ctx.arena.free()

func test_bottle_drops_on_death_if_attached() -> void:
	var pos := _find_variant_pos(false)
	var ctx := _make_beetle_arena(pos)
	var beetle = ctx.beetle
	var spy: SpawnSpy = ctx.spy
	var rolled_id := String(beetle.back_bottle.item_id)
	InteractionResolver.apply_damage_points(beetle, 200.0, {"source": "test"})
	check(spy.bodies.size() == 1 and spy.bodies[0].item_id == rolled_id, "bottle still on the back drops with the corpse")
	check(spy.shells == 1, "shell drops alongside the bottle")
	await frames(1)
	ctx.arena.free()
	var plain_pos := Vector3.INF
	for i in 500:
		var p := Vector3(float(i) * 0.91, 0.0, 3.0)
		if Beetle.roll_back_bottle(p).is_empty():
			plain_pos = p
			break
	var ctx2 := _make_beetle_arena(plain_pos)
	var plain = ctx2.beetle
	check(not plain.bottle_attached and plain.find_child("BackBottle", true, false) == null, "normal beetle has no bottle")
	InteractionResolver.apply_damage_points(plain, 200.0, {"source": "test"})
	check((ctx2.spy as SpawnSpy).bodies.is_empty(), "normal beetle drops no bottle")
	await frames(1)
	ctx2.arena.free()
