extends SceneTree

const Spring = preload("res://scripts/world/liquid_spring.gd")
const Mix = preload("res://scripts/data/mixture.gd")
var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	if ok:
		print("[PASS] ", label)
	else:
		failures += 1
		push_error(label)


func run() -> void:
	var gen := BiomeWorldGenerator.new()
	gen.configure(WorldDefinition.create_world_a(905217), 905217)
	var world := gen._create_world_scaffold()
	root.add_child(world)
	var wc := WorldController.new()
	root.add_child(wc)
	wc._generator = gen
	gen.ponds.build(world.get_node("Ponds"), gen.water_depth, gen._make_terrain_mat())
	var list := get_nodes_in_group("liquid_springs")
	check(list.size() > 0 and list.size() == gen.stats.springs, "World A builds all spring cells")
	if list.is_empty():
		quit(1)
		return
	var spring: Spring = list.front()
	var valid := true
	var pure := 0
	var mixed := 0
	var fastest := 1000.0
	var slowest := 0.0
	var strongest := 0.0
	var weakest := 1.0
	for site: Spring in list:
		var strength := 0.0
		for ratio in site.properties.values():
			strength += float(ratio)
		valid = valid and strength > 0.0 and strength <= 0.500001
		valid = valid and site.properties.size() in [1, 2] and wc.get_spring_at(site.position) == site
		valid = valid and is_equal_approx(wc.get_ground_height_at(site.position), WorldController.WATER_LEVEL - wc.get_water_depth_at(site.position))
		valid = valid and not wc.can_draw_pond_water(site.position)
		valid = valid and site._surface.get_node_or_null("BedCollision") != null
		valid = valid and not site.liquid_name.is_empty()
		pure += int(site.properties.size() == 1)
		mixed += int(site.properties.size() == 2)
		if strength > strongest:
			slowest = site.refill_seconds
			strongest = strength
		if strength < weakest:
			fastest = site.refill_seconds
			weakest = strength
	check(valid and pure > 0 and mixed > 0, "Pure and double profiles, bounded sum, distinct water source and shallow bed")
	check(slowest > fastest, "Higher concentration refills more slowly")
	var bottle := PhysicalItem.new()
	world.add_child(bottle)
	bottle.setup_raw("glass_vial", 1)
	bottle.global_position = spring.position + Vector3.UP * 1.3
	# Drop under gravity so the real water contact and auto-fill paths run.
	for frame in 100:
		await physics_frame
		if not bottle.contents.is_empty():
			break
	var inst := bottle.to_item_instance()
	check(is_equal_approx(inst.get_contents_total_units(), Spring.CAPACITY) and spring.depleted, "A falling bottle takes exactly the available stock")
	check(Mix.same_properties(inst.get_contents_unit_effects(), spring.properties) and inst.get_liquid_name() == spring.liquid_name, "Filled bottle matches spring name and effects")
	check(spring.get_hover_info(true).property_entries.size() == spring.properties.size() and spring.get_hover_info(true).body.contains("重新充满") and spring.get_hover_info(false).property_entries.is_empty(), "Detailed inspection shows strength and remaining time")
	bottle.setup_raw("glass_vial", 1)
	bottle.position = spring.position + Vector3.DOWN * 0.2
	bottle._try_fill_from_water()
	check(bottle.contents.is_empty() and wc.get_water_depth_at(spring.position) == 0.0 and spring._surface.layers == 0, "Dry spring never supplies plain water")
	spring._recover(spring.refill_seconds / 2)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(Spring.capture_all(self)))
	var eta := spring.seconds_to_full()
	spring._recover(500)
	Spring.restore_all(self, saved)
	check(is_equal_approx(eta, spring.seconds_to_full()) and spring.draw(1.0).is_empty(), "Half-recovered dry spring stays locked through JSON restore")
	spring._recover(eta + 0.01)
	bottle.contents = {"water": 2.0}
	bottle._try_fill_from_water()
	check(is_equal_approx(Mix.total(bottle.contents), 3.0) and is_equal_approx(spring.volume, 2.0), "Only the free capacity is drawn")
	bottle.position = Vector3(gen.ponds.basins[0].center.x, -0.2, gen.ponds.basins[0].center.y)
	bottle.setup_raw("glass_vial", 1)
	bottle._try_fill_from_water()
	check(bottle.contents == {"water": 3.0}, "Ordinary water still fills the bottle")
	bottle.free()
	# Actual right-click vial flight uses a separate impact path from drops.
	var flight := preload("res://scripts/world/thrown_vial.gd").new()
	var items := world.get_node("WorldItems")
	items.add_child(flight)
	spring.restore({})
	flight.launch(ItemInstance.new("glass_vial", 1, 79.0), spring.position + Vector3.UP, Vector3.DOWN, wc)
	for frame in 80:
		await physics_frame
		if not is_instance_valid(flight):
			break
	check(not is_instance_valid(flight) and items.find_children("*", "RigidBody3D", false, false).is_empty() and spring.volume == Spring.CAPACITY,
		"Aimed splash has no spring-specific catch or withdrawal")
	spring.restore({"volume": 2.0})
	var player := PlayerController.new()
	player.slime_stats = SlimeStats.new()
	player.add_child(player.slime_stats)
	world.add_child(player)
	player._world_controller = wc
	var inv := Inventory.new()
	player.add_child(inv)
	player.inventory = inv
	var partial := ItemInstance.new("glass_vial", 1, 100, {"fuel": 1.0})
	var full := ItemInstance.new("glass_vial", 1, 100, {"fuel": 3.0})
	var bowl := ItemInstance.new("wood_bowl")
	var spare := ItemInstance.new("glass_vial")
	inv.stacks.append(spare)
	inv.hotbar_slots = [full, partial, bowl]
	player.global_position = Vector3(gen.ponds.basins[0].center.x, -0.2, gen.ponds.basins[0].center.y)
	player._update_wetness(0.25)
	check(is_equal_approx(partial.get_contents_total_units(), 1.25) and bowl.contents == {"water": 0.25} and partial.get_contents_unit_effects().get("wet", 0.0) > 0.0, "Pond gradually dilutes inactive hotbar vessels")
	check(full.contents == {"fuel": 3.0} and spare.contents.is_empty(), "Full and packed vessels stay unchanged")
	player.global_position = spring.position + Vector3.DOWN * 0.2
	spring.restore({"volume": 0.3})
	player._update_wetness(0.25)
	check(spring.depleted and is_equal_approx(bowl.get_contents_total_units(), 0.4) and is_equal_approx(partial.get_contents_total_units(), 1.4), "Two open vessels share the remaining spring stock")
	player._update_wetness(0.25)
	check(is_equal_approx(bowl.get_contents_total_units(), 0.4), "No plain water after depletion")
	spring.restore({"volume": 2.0})
	player.global_position = spring.position + Vector3.UP * 1.0
	player._update_wetness(0.25)
	check(is_equal_approx(bowl.get_contents_total_units(), 0.4), "Leaving the liquid stops filling")
	spring._physics_process(0.5)
	check(spring.volume > 2.0, "Jumping above the surface does not consume stock")
	player.global_position.y = -0.21
	spring.restore({})
	spring._pulse_time = 0.0
	for tick in 32:
		spring._physics_process(0.25)
	var applied := true
	for id in spring.properties:
		var state: String = "recovery" if id == "heal_fraction" else id
		applied = applied and player.slime_stats.effects.get_strength(state) > 0.0
	check(applied and spring.depleted, "Immersion applies the generated effects until dry")
	spring._physics_process(1.0)
	check(spring.depleted and spring.volume > 0.0, "Dry spring cannot be farmed one tick at a time")
	spring.restore({})
	spring.set_collapsed_state(true)
	check(spring.draw(3).is_empty(), "Collapsed spring cannot be harvested")
	world.free()
	wc.free()
	print("Spring failures: ", failures)
	quit(int(failures > 0))
