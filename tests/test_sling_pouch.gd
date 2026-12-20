extends SceneTree

const SlingStone := preload("res://scripts/world/sling_stone.gd")

var _failures := 0

class MockWaterWorld extends WorldController:
	func get_water_depth_at(_pos: Vector3) -> float:
		return 0.0

class Witness extends StaticBody3D:
	var damage := 0.0
	var wet := 0.0
	var adhesion := 0.0
	var burning := 0.0

	func get_interaction_responses(_context: Dictionary = {}) -> Dictionary:
		return {
			"damage_strength": 1.0,
			"wet": 1.0,
			"adhesion": 1.0,
			"burning": 1.0,
		}

	func apply_interaction(properties: Dictionary, _context: Dictionary = {}) -> Dictionary:
		damage += InteractionResolver.damage_points(float(properties.get("damage_strength", 0.0)))
		wet += float(properties.get("wet", 0.0))
		adhesion += float(properties.get("adhesion", 0.0))
		burning += float(properties.get("burning", 0.0))
		return {}

func check(cond: bool, msg: String) -> void:
	if cond:
		print("[PASS] ", msg)
	else:
		_failures += 1
		push_error("[FAIL] " + msg)
		print("[FAIL] ", msg)

func _make_witness(x: float) -> Witness:
	var w := Witness.new()
	w.collision_layer = 128
	w.collision_mask = 0
	var col := CollisionShape3D.new()
	var shape := SphereShape3D.new()
	shape.radius = 0.25
	col.shape = shape
	w.add_child(col)
	root.add_child(w)
	w.global_position = Vector3(x, 0.12, 0.0)
	return w

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	# 1. Item definition & crafting recipe
	var def := ItemDatabase.get_item("sling_pouch")
	check(def != null and def.category == "weapon" and def.weapon_type == "sling"
		and def.is_sling() and not def.is_chargeable_weapon() and not def.is_container
		and def.max_stack == 1 and is_equal_approx(SlingStone.impact_radius(def.effects), 1.25),
		"sling_pouch fires plain stones with a contracted 1.25m impact radius")

	var recipe := ItemDatabase.get_recipe("craft_sling_pouch")
	check(recipe != null and recipe.output_id == "sling_pouch" and recipe.output_count == 1
		and recipe.requires_workbench and recipe.station_tier == 1,
		"craft_sling_pouch produces 1 sling_pouch at tier 1 workbench")

	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	inv.add_item("mat_beetle_shell", 2)
	inv.add_item("mat_fiber", 1)
	inv.add_item("mat_wood", 1)
	var all_consumed := true
	for inp in recipe.inputs:
		if not inv.consume_item(String(inp["item_id"]), int(inp["count"])):
			all_consumed = false
	var added_count := inv.add_item(recipe.output_id, recipe.output_count) if all_consumed else 0
	check(all_consumed and added_count == 1 and inv.get_item_count("sling_pouch") == 1
		and inv.get_item_count("mat_beetle_shell") == 0,
		"Crafting craft_sling_pouch consumes ingredients and yields 1 sling_pouch")

	# Equip sling_pouch to main hand
	var sling: ItemInstance = null
	var sling_idx := -1
	for i in inv.stacks.size():
		if inv.stacks[i].item_id == "sling_pouch":
			sling = inv.stacks[i]
			sling_idx = i
			break
	check(sling != null and inv.equip_to_main_hand_from_stack(sling_idx), "Crafted sling_pouch equips into main hand")

	# 2. Firing without mat_pebble fails cleanly without consuming durability or liquid
	var bowl := ItemInstance.new("wood_bowl", 1, 100.0, {"bubble_water": 1.0})
	inv.add_instance(bowl)
	check(not inv.get_pour_targets(bowl).has(sling), "sling_pouch does not accept liquids")

	var no_ammo_shot := inv.take_sling_shot()
	check(not no_ammo_shot.get("ok", false) and String(no_ammo_shot.get("reason", "")) == "no_ammo"
		and is_equal_approx(sling.durability, 100.0)
		and is_equal_approx(bowl.get_contents_total_units(), 1.0),
		"Firing without mat_pebble fails cleanly without losing durability or liquid")

	# 3. Uncharged firing with mat_pebble consumes 1 pebble + durability and deals base stone damage
	inv.add_item("mat_pebble", 3)
	var plain_shot := inv.take_sling_shot()
	check(plain_shot.get("ok", false)
		and inv.get_item_count("mat_pebble") == 2
		and is_equal_approx(sling.durability, 100.0 - Inventory.SLING_SHOT_DURABILITY_WEAR)
		and (plain_shot.get("sample", {}) as Dictionary).is_empty(),
		"Uncharged firing consumes 1 mat_pebble and durability with empty liquid sample")

	var world := MockWaterWorld.new()
	world.name = "WorldController"
	root.add_child(world)
	var near_plain := _make_witness(1.0)
	var far_plain := _make_witness(2.0)
	await physics_frame
	await physics_frame

	var plain_stone := SlingStone.new()
	root.add_child(plain_stone)
	plain_stone.launch(null, Vector3(0.0, 0.12, 0.0), Vector3.ZERO, plain_shot.base_effects, world)
	plain_stone._impact(Vector3(0.0, 0.12, 0.0))
	check(is_equal_approx(near_plain.damage, 15.0) and is_zero_approx(near_plain.wet) and is_zero_approx(far_plain.damage),
		"Uncharged stone deals 15 base damage inside 1.25m and misses 2.0m")

	# 4. A gravity field bends a flying stone. Damage follows actual ground contact.
	var floor_body := StaticBody3D.new()
	var floor_shape := CollisionShape3D.new()
	floor_shape.shape = BoxShape3D.new()
	floor_shape.shape.size = Vector3(30, 1, 30)
	floor_body.position.y = -0.5
	floor_body.add_child(floor_shape)
	root.add_child(floor_body)
	var ore := ResourceNode.new()
	ore.item_id = ResourceNode.GRAVITY_STONE
	ore.position = Vector3(3.8, 0, -2.0)
	root.add_child(ore)
	var aimed := _make_witness(0.0)
	var deflected := _make_witness(2.6)
	await physics_frame
	inv._sling_ready_at_ms = 0
	var shot := inv.take_sling_shot()
	var stone := SlingStone.new()
	root.add_child(stone)
	var start := Vector3(0, 1.5, -5)
	stone.launch(null, start, SlingStone.launch_velocity(start, Vector3.ZERO), shot.base_effects, world)
	for i in 65:
		await physics_frame
	check(not is_instance_valid(stone) and is_zero_approx(aimed.damage) and is_equal_approx(deflected.damage, 15.0),
		"Deflected stone hits beside the original aim point exactly once")

	# 5. The last shot breaks the sling and prevents further firing.
	sling.durability = 3.0
	inv._sling_ready_at_ms = 0
	var final_shot := inv.take_sling_shot()
	check(final_shot.get("ok", false)
		and inv.get_main_hand_item() == sling and sling.is_broken()
		and inv.get_item_count("mat_pebble") == 0,
		"Final shot consumes one stone and leaves a repairable broken sling")
	inv._sling_ready_at_ms = 0
	inv.add_item("mat_pebble", 1)
	check(not inv.take_sling_shot().get("ok", false) and inv.get_item_count("mat_pebble") == 1, "Broken sling cannot fire")
	inv.free()
	stats.free()

	print("test_sling_pouch complete. failures=%d" % _failures)
	quit(1 if _failures > 0 else 0)
