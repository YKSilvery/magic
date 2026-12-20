extends SceneTree

const STONE := ResourceNode.GRAVITY_STONE
const LEAF := ResourceNode.PURIFICATION_LEAF
const Beetle := preload("res://scripts/world/giant_beetle.gd")
const WandBolt := preload("res://scripts/world/wand_bolt.gd")
const SlingStone := preload("res://scripts/world/sling_stone.gd")
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
	print("PASS " if ok else "FAIL ", label)

func frames(n: int) -> void:
	for i in n:
		await physics_frame

func deposit(id: String, at: Vector3) -> ResourceNode:
	var site := ResourceNode.new()
	site.item_id = id
	site.position = at
	root.add_child(site)
	return site

func drop(id: String, x: float, z: float, contents := {}) -> PhysicalItem:
	var body := PhysicalItem.new()
	body.position = Vector3(x, 0.26, z)
	root.add_child(body)
	body.setup_from_instance(ItemInstance.new(id, 1, 100.0, contents))
	return body

func harvest(id: String, tool: String, wrong: String, hits: int) -> void:
	var site := deposit(id, Vector3(30, 0, 0))
	for bad in ["crude_" + tool, "refined_" + wrong]:
		InteractionResolver.strike(site, ItemInstance.new(bad), Vector3.ZERO)
	check(site.current_hp == site.max_hp and not site.can_break_with_ram(), id + " rejects weak tools, wrong tools and rams")
	var result: Variant
	for i in hits:
		result = InteractionResolver.strike(site, ItemInstance.new("refined_" + tool), Vector3.ZERO)
	check(result is Dictionary and result.dropped > 0 and not site.is_harvestable(), id + " yields drops with refined " + tool)

func run() -> void:
	ItemDatabase.ensure_init()
	var motion := AlchemicalForces.GravityMotion.new()
	for i in 5:
		motion.add(Vector3.RIGHT)
		await physics_frame
	motion.add(Vector3.LEFT)
	check(motion.take().is_zero_approx(), "opposite sources across ticks cancel without banking idle impulses")
	motion.add(Vector3.LEFT)
	await frames(2)
	check(motion.take().is_zero_approx(), "stale pull expires while motion is suspended")
	harvest(STONE, "pick", "axe", 4)
	harvest(LEAF, "axe", "pick", 3)
	var recipes := ItemDatabase.get_mortar_recipes()
	var plan := BrewingMinigame.compute_free_mix_plan_from_units({STONE: 1.0}, recipes)
	check(plan.outputs == {"gravity_juice": 1.0} and plan.expected_effects == {"gravity": 1.0}, "one stone grinds into one pure gravity dose")
	check(ItemInstance.Mixture.solution({"gravity": 1.0}, 1.0, ItemDatabase.get_item("gravity_juice").mass_kg) == plan.outputs, "pouring retains the standard gravity liquid")
	check(not BrewingMinigame.compute_free_mix_plan_from_units({LEAF: 5.0}, recipes).valid, "leaves cannot be ground")
	var mixed := BrewingMinigame.compute_free_mix_plan_from_units({STONE: 1.0, LEAF: 2.0}, recipes)
	check(mixed.outputs == plan.outputs and mixed.total_consumed == {STONE: 1.0} and mixed.leftovers == {LEAF: 2.0}, "grinding a mixed batch leaves both leaves intact")
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	root.add_child(stats)
	root.add_child(inv)
	inv.setup(stats)
	inv.add_item(LEAF, 2)
	stats.effects.stack("gravity", 1.0)
	stats.effects.stack("armor", 0.8)
	stats.effects.queue_recovery(0.4)
	for factor in [0.25, 0.0625]:
		var use := inv.use_item_at(0)
		check(use.ok and is_equal_approx(stats.effects.get_strength("gravity"), factor) and is_equal_approx(stats.effects.get_strength("armor"), 0.8 * factor) and is_equal_approx(stats.effects.get_strength("recovery"), 0.4 * factor), "edible leaf scales debuffs, buffs and healing to %s" % factor)
	check(inv.get_item_count(LEAF) == 0, "each use consumes exactly one leaf")
	stats.effects.reset()

	var ground := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = Vector3(120, 1, 120)
	ground.position.y = -0.5
	ground.add_child(shape)
	root.add_child(ground)
	var player := PlayerController.new()
	root.add_child(player)
	player.setup(stats, inv, null)
	player.reset_position(Vector3(3, 0.1, 0))
	var ore := deposit(STONE, Vector3.ZERO)
	var beetle := Beetle.new()
	beetle.position = Vector3(3, 0.1, 42)
	root.add_child(beetle)
	beetle.setup()
	deposit(STONE, Vector3(0, 0, 42))
	var a := drop(STONE, -1.0, 12)
	var b := drop(STONE, 1.0, 12)
	var loose := drop("mat_wood", 0, 14)
	drop("glass_vial", 0, 23, {"gravity_juice": 1.0})
	var iron := drop("mat_metal", 2.8, 23)
	var far := drop("mat_wood", -7, 0)
	var resting := drop("mat_metal", 2.4, -30)
	var pebble := SlingStone.new()
	root.add_child(pebble)
	pebble.launch(null, Vector3(-3, 2, 2), Vector3(0, 1, -8))
	var spore := GiantSporeFlower.SporePellet.new()
	root.add_child(spore)
	spore.launch_visual(Vector3(3, 2, 2), Vector3(0, 1, -8), Vector3(3, 0, -2), 0.5)
	var bolts := []
	for x in [-1.0, 1.0]:
		var bolt := WandBolt.new()
		root.add_child(bolt)
		bolt.launch(null, {"gravity_juice": 0.1}, Vector3(x, 6, -10), Vector3.FORWARD, 30, false)
		bolts.append(bolt)
	await frames(10)
	check(pebble.position.x > -2.95, "ore deflects an ordinary sling stone in flight")
	check(spore.position.x < 2.95 and spore._marker.ring.global_position.x < spore.position.x and not spore._landing.is_finite(), "a deflected spore forecasts a new landing instead of hitting the original target")
	check(bolts[0].position.x > -0.96 and bolts[1].position.x < 0.96, "parallel gravity bolts bend towards one another")
	await frames(25)
	check(player.position.x < 2.75, "idle player drifts to ore")
	check(beetle.position.x < 2.65, "dormant beetle drifts to ore")
	check(iron.position.x < 2.45, "gravity liquid in a vial attracts a loose item")
	# Overlapping sources must not pin a walking actor, even at full strength.
	for i in 4:
		AlchemicalForces.spawn_gravity_well(root, ore.position, 5.2, 2.0, 2.4)
	var start := player.position.x
	player.command_move_to(Vector3(9, 0, 0))
	await frames(30)
	var traveled := player.position.x - start
	check(traveled > 0.4 and traveled < player.get_navigation_move_speed() * 0.49, "player climbs out more slowly (%.2f m in half a second)" % traveled)
	await frames(70)
	check(player.position.x > 5.2, "player escapes the field")
	check(a.position.x > -0.6 and b.position.x < 0.6 and a.position.distance_to(b.position) < 0.9, "stones converge on rough ground: %s / %s" % [a.position, b.position])
	check(loose.position.z < 13.0, "stone cluster gathers ordinary items: %s" % loose.position)
	check(absf(far.position.x + 7.0) < 0.1, "no pull beyond the radius")
	# Don't rely on the physics backend's automatic sleep timeout.
	resting.sleeping = true
	await frames(2)
	check(resting.sleeping and absf(resting.position.x - 2.4) < 0.1, "metal is stationary before a stone enters range")
	drop(STONE, 0, -30)
	player.reset_position(Vector3(9, 0.1, 42))
	beetle._enter(Beetle.Mode.CHASE)
	var beetle_start := beetle.position.x
	await frames(30)
	var beetle_travel := beetle.position.x - beetle_start
	check(beetle_travel > 0.2 and beetle_travel < Beetle.CHASE_SPEED * 0.49, "a pursuing beetle moves out against gravity")
	await frames(230)
	check(beetle.position.x > 5.2, "beetle escapes the field")
	check(resting.position.x < 1.5, "a single stone wakes and draws in a stationary item")
	ore.set_collapsed_state(true)
	player.reset_position(Vector3(3, 0.1, 0))
	await frames(15)
	check(absf(player.position.x - 3.0) < 0.05, "faded ore stops attracting")
	quit(1 if failures else 0)
