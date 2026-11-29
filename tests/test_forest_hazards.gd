extends SceneTree

const Patroller := preload("res://scripts/world/ancient_patroller.gd")
const Mechanism := preload("res://scripts/world/ruin_mechanism.gd")

class Events extends Node:
	func spawn_harvest_loot(id: String, quantity: int, at: Vector3) -> void:
		spawn_burst_loot(id, quantity, at)

	var shakes := 0
	var loot: Array[String] = []

	func shake_impact_at(_origin: Vector3, _strength: float) -> void:
		shakes += 1

	func spawn_burst_loot(id: String, quantity: int, _at: Vector3) -> void:
		if quantity > 0:
			loot.append(id)

var court := Node3D.new()
var clocked := Events.new()
var player: PlayerController
var stats := SlimeStats.new()
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(value: bool, label: String) -> void:
	print("[PASS] " if value else "[FAIL] ", label)
	if not value:
		failures += 1

func frames(n: int) -> void:
	for i in n:
		await physics_frame

func solid(pos: Vector3, dims: Vector3, layer: int) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.position = pos
	body.collision_layer = layer
	body.collision_mask = 0
	var shape := BoxShape3D.new()
	shape.size = dims
	var col := CollisionShape3D.new()
	col.shape = shape
	body.add_child(col)
	court.add_child(body)
	return body

func mechanism(type: String, pos: Vector3) -> Node3D:
	var obj := Mechanism.new()
	obj.position = pos
	court.add_child(obj)
	obj.setup(type)
	return obj

func enemy(pos: Vector3) -> CharacterBody3D:
	var obj := Patroller.new()
	obj.position = pos
	court.add_child(obj)
	obj.setup()
	return obj

func run() -> void:
	ItemDatabase.ensure_init()
	root.add_child(court)
	court.add_child(stats)
	court.add_child(clocked)
	clocked.add_to_group("impact_camera")
	clocked.add_to_group("world_loot_spawners")
	solid(Vector3(0, -0.5, 0), Vector3(48, 1, 48), 1)
	player = preload("res://scenes/player/player.tscn").instantiate()
	court.add_child(player)
	player.setup(stats, null, null)
	player.reset_position(Vector3(-18, 0.05, 0))
	await frames(12)
	environmental_damage()
	await traps()
	await pursuit()
	await ram_contact()
	await interactions()
	court.free()
	quit(1 if failures else 0)

func environmental_damage() -> void:
	var events: Array[Dictionary] = []
	var watch := func(amount: float, source: String): events.append({"amount": amount, "source": source})
	stats.direct_damage_taken.connect(watch)
	var spores := HazardZone.new()
	spores.zone_name = "测试孢子"
	spores.damage_amount = 7.5
	spores.tick_interval = 0.5
	court.add_child(spores)
	spores._on_body_entered(player)
	spores._physics_process(0.49)
	check(events.size() == 1 and is_equal_approx(stats.mass, 92.5),
		"Spore damage uses actual points and keeps its original repeat delay")
	spores._physics_process(0.02)
	spores._on_body_exited(player)
	spores._physics_process(1.0)
	check(events.size() == 2 and events[-1].source == spores.zone_name and is_equal_approx(stats.mass, 85.0),
		"Spore exposure repeats once per interval and stops when leaving")
	spores.free()
	var timer := SimulationClock.new()
	court.add_child(timer)
	timer.time_scale = 2.0
	var collapse := CollapseController.new()
	court.add_child(collapse)
	collapse.setup(timer, player, stats, null, null)
	collapse.set_debug_radius(3.0)
	collapse._process(0.25)
	check(events.size() == 2 and is_equal_approx(stats.mass, 85.0 - GameConfig.COLLAPSE_PLAYER_MASS_DPS * 0.5),
		"Collapse damage remains gradual and does not emit an interrupting hit")
	collapse.free()
	timer.free()
	stats.set_in_collapse(false)
	stats.set_mass_direct(100.0)
	var safe := Vector3(-18, 0.05, 0)
	player.reset_position(safe)
	player.global_position.y = GameConfig.KILL_PLANE_Y - 1.0
	player._handle_kill_plane()
	check(events.size() == 3 and events[-1].source == "坠入深渊"
		and is_equal_approx(stats.mass, 100.0 - GameConfig.KILL_PLANE_MASS_PENALTY)
		and player.global_position.is_equal_approx(safe + Vector3.UP * 0.25),
		"The kill plane retains its direct penalty and restores the last safe position")
	stats.direct_damage_taken.disconnect(watch)
	stats.set_mass_direct(100.0)
	player.reset_position(safe)

func traps() -> void:
	var plate := mechanism("plate", Vector3(-4, 0, 0))
	var gate := mechanism("gate", Vector3(-4, 0, 3))
	var spikes := mechanism("spikes", Vector3(4, 0, 0))
	var spring := mechanism("spring", Vector3(7, 0, 0))
	plate.link(gate)
	check(not spikes.get_collision_layer_value(5) and not spring.is_in_group("interactables"), "Armed traps cannot be selected")
	var pebble := PhysicalItem.new()
	court.add_child(pebble)
	pebble.setup_raw("mat_pebble", 1)
	pebble.global_position = plate.global_position + Vector3.UP * 0.33
	await frames(35)
	check(not gate.gate_open, "One pebble is below the pressure threshold")
	pebble.queue_free()
	var weight := PhysicalItem.new()
	court.add_child(weight)
	weight.setup_raw("mat_crystal", 1)
	weight.global_position = plate.global_position + Vector3.UP * 0.4
	await frames(45)
	check(plate.pressed and gate.gate_open and gate._selector.disabled, "A heavy loose item opens the linked solid gate")
	var health := stats.mass
	player.reset_position(spikes.global_position)
	await frames(8)
	check(spikes.revealed and spikes.is_in_group("interactables") and is_equal_approx(health - stats.mass, 26), "Touching a concealed spike immediately hurts and reveals it")
	await frames(12)
	check(is_equal_approx(health - stats.mass, 26), "The same spike cannot hit twice")
	InteractionResolver.resolve(spikes, {"hammer": 32.0})
	await frames(2)
	check(not is_instance_valid(spikes) and clocked.loot.has("mat_parts"), "Revealed spent trap can be salvaged using hammer force")
	health = stats.mass
	player.reset_position(spring.global_position)
	await frames(185)
	check(spring.revealed and stats.mass < health - 10 and player.is_on_floor(), "Real spring launches the player and landing deals fall damage")
	player.reset_position(Vector3(-18, 0.1, 0))
	for node in [plate, gate, spring, weight]:
		node.queue_free()
	await frames(3)

func pursuit() -> void:
	var sentry := enemy(Vector3(0, 0, 0))
	await frames(28)
	check(sentry.mode == Patroller.Mode.DORMANT and not sentry.is_in_group("interactables"), "Outside perception the disguised block sleeps")
	var wall := solid(Vector3(2, 1.1, 0), Vector3(0.5, 2.2, 3), 2)
	player.reset_position(Vector3(5, 0.05, 0))
	await frames(28)
	check(sentry.mode == Patroller.Mode.DORMANT, "Stone wall hides a player within sensing distance")
	wall.queue_free()
	player.reset_position(Vector3(5, 0.05, 2))
	var waited := 0
	while sentry.mode != Patroller.Mode.WINDUP and waited < 190:
		waited += 1
		await physics_frame
	check(sentry.mode == Patroller.Mode.WINDUP and absf(sentry.position.z) > 0.8, "Patroller repositions to a reachable attack lane")
	var locked: Vector3 = sentry.rush_dir
	var before := stats.mass
	player.reset_position(player.position + Vector3(0, 0, 2.6))
	solid(sentry.position + locked * 4.0 + Vector3.UP, Vector3(0.65, 2, 1.6), 2)
	await frames(67)
	check(sentry.mode == Patroller.Mode.STUN and sentry.rush_dir.is_equal_approx(locked) and clocked.shakes > 0 and stats.mass == before, "Player sidesteps the locked telegraph and the wall stuns the ramming block")
	player.reset_position(Vector3(-18, 0.05, 0))
	await frames(810)
	check(sentry.mode == Patroller.Mode.DORMANT, "Losing sight leads to local search and eventual dormancy")
	sentry.queue_free()
	await frames(3)

func ram_contact() -> void:
	player.reset_position(Vector3(4, 0.05, 6))
	var sentry := enemy(Vector3(-3, 0.05, 6))
	var waited := 0
	while sentry.mode != Patroller.Mode.WINDUP and waited < 140:
		waited += 1
		await physics_frame
	var node := ResourceNode.new()
	node.position = Vector3(0, 0, 6)
	court.add_child(node)
	node.setup("mat_moss", 2)
	var health := stats.mass
	var shakes := clocked.shakes
	await frames(125)
	check(not is_instance_valid(node) and clocked.loot.has("mat_moss"), "A charging block breaks a harvestable plant into physical loot")
	check(stats.mass < health and clocked.shakes >= shakes + 2, "Both the plant impact and the player impact shake the view")
	var count := clocked.loot.size()
	InteractionResolver.resolve(sentry, {"hammer": 100})
	await frames(2)
	check(not is_instance_valid(sentry) and clocked.loot.size() == count + 1 and clocked.loot.back() in ["mat_metal", "mat_parts", "mat_crystal"], "A destroyed patroller drops one of the three intended materials")
	player.reset_position(Vector3(-18, 0.05, 0))
	await frames(4)

func interactions() -> void:
	var sentry := enemy(Vector3(-4, 0, -4))
	var spikes := mechanism("spikes", Vector3(-4, 0, -4))
	await frames(8)
	check(spikes.revealed and is_equal_approx(sentry.hp, Patroller.MAX_HP - 26), "Enemies trigger and take the same spike hit")
	var spring := mechanism("spring", Vector3(-2, 0, -4))
	sentry.position = spring.position
	var before: float = sentry.hp
	await frames(185)
	check(spring.revealed and sentry.hp < before - 10, "A launched enemy takes landing damage")
	sentry.queue_free()
	await frames(2)
	sentry = enemy(Vector3(4, 0, -4))
	await frames(8)
	var stone := PhysicalItem.new()
	court.add_child(stone)
	stone.setup_raw("mat_pebble", 2)
	stone.global_position = sentry.global_position + Vector3(0, 0.60, 2)
	stone.linear_velocity = Vector3(0, 0, -8)
	before = sentry.hp
	await frames(18)
	check(sentry.hp < before, "An incoming physical projectile damages the mechanical shell")
	var reduced := false
	sentry.advance_collapse(3.5, true)
	reduced = is_equal_approx(sentry.decay, 0.5)
	sentry.advance_collapse(3.51, true)
	check(reduced and sentry.mode == Patroller.Mode.STONE and sentry.collision_layer == 2 and not sentry.is_in_group("enemies"), "Exposure progressively slows the patroller then leaves a permanent stone collider")

	var tree := HarvestableProp.new()
	tree.position = Vector3(-5, 0, 4)
	court.add_child(tree)
	tree.setup_prop("tree", 4.5)
	tree.make_unstable()
	player.reset_position(tree.position + Vector3(2, 0, 0))
	var hit := tree.apply_tool_attack(20.0, null, player.position)
	var log_node: FallenTreeLog = hit.get("fallen_log")
	check(is_instance_valid(log_node) and log_node.fall_dir.dot(Vector3.RIGHT) > 0.99, "Bare hands trigger the weak tree toward the Slime")
	player.reset_position(tree.position + Vector3.LEFT * 2)
	await frames(12)
	check(log_node.is_falling and log_node._fall_angle == 0.0, "Tree first shakes without changing its locked direction")
	await frames(42)
	check(not log_node.is_falling and log_node.fall_dir.dot(Vector3.RIGHT) > 0.99, "The warned tree quickly falls along its locked heading")
