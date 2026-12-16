extends SceneTree

const GiantFrogScript := preload("res://scripts/world/giant_frog.gd")
const BubbleFlowerScript := preload("res://scripts/world/bubble_flower.gd")
const EcoFaction := preload("res://scripts/core/eco_faction.gd")
const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")
const WorldHPBar := preload("res://scripts/visual/world_hp_bar.gd")


class DummyPlayer extends CharacterBody3D:
	var damage_taken := 0.0
	var launch_velocity := Vector3.ZERO
	var launch_count := 0
	var received_statuses: Dictionary = {}

	func _ready() -> void:
		add_to_group("player")
		collision_layer = 4
		collision_mask = 1 | 2
		var col := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.32
		cap.height = 0.80
		col.shape = cap
		col.position.y = 0.40
		add_child(col)

	func get_interaction_responses(_context: Dictionary) -> Dictionary:
		return {
			InteractionResolver.DAMAGE_STRENGTH: 1.0,
			StatusEffects.ADHESION: 1.0,
			StatusEffects.WET: 1.0,
		}

	func apply_interaction(accepted: Dictionary, _context: Dictionary) -> Dictionary:
		var out := {}
		var pts := InteractionResolver.damage_points(float(accepted.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)))
		if pts > 0.0:
			damage_taken += pts
			out["damaged"] = true
		for key in [StatusEffects.ADHESION, StatusEffects.WET]:
			if accepted.has(key):
				received_statuses[key] = float(received_statuses.get(key, 0.0)) + float(accepted[key])
				out[key] = float(accepted[key])
		return out

	func launch_from_trap(impulse: Vector3) -> void:
		launch_velocity = impulse
		launch_count += 1
		velocity = impulse


class WaterWorldStub extends Node:
	var water_min_x := 1.2

	func _ready() -> void:
		add_to_group("world_controller")

	func get_water_depth_at(world_pos: Vector3) -> float:
		return 1.2 if world_pos.x >= water_min_x else 0.0


class PondWakeSpy extends Node:
	var splashes: Array = []

	func _ready() -> void:
		add_to_group("pond_wake")

	func add_splash(surface_pos: Vector3, strength: float = 0.95, radius: float = 0.55) -> void:
		splashes.append({"pos": surface_pos, "strength": strength, "radius": radius})


class LootSpy extends Node:
	var drops: Array = []

	func _ready() -> void:
		add_to_group("world_loot_spawners")

	func spawn_burst_loot(item_id: String, count: int, pos: Vector3) -> void:
		drops.append({"item_id": item_id, "count": count, "pos": pos})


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


func make_arena(floor_y: float = 0.0) -> Dictionary:
	var arena := Node3D.new()
	root.add_child(arena)
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(160.0, 1.0, 160.0)
	col.shape = box
	floor_body.position.y = floor_y - 0.5
	floor_body.add_child(col)
	arena.add_child(floor_body)

	var player := DummyPlayer.new()
	arena.add_child(player)

	var frog: GiantFrogScript = GiantFrogScript.new()
	arena.add_child(frog)
	frog.setup(Vector3.ZERO, Vector3(0.0, floor_y, 0.0))
	return {"arena": arena, "player": player, "frog": frog}


func run() -> void:
	await test_faction_allied_with_bubble_flower()
	await test_flee_hop_when_player_too_close()
	await test_ultra_long_tongue_yank_and_fling_zero_damage()
	await test_water_hop_triggers_pond_wake_splash()
	await test_hover_info_hp_bar_loot_and_petrify()

	print("GiantFrog tests complete. Failures: %d" % failures)
	quit(1 if failures > 0 else 0)


func test_faction_allied_with_bubble_flower() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var frog: GiantFrogScript = env["frog"]

	var flower := BubbleFlowerScript.new()
	arena.add_child(flower)
	flower.setup(Vector3(3.0, 0.0, 0.0))
	EcoFaction.set_faction(flower, EcoFaction.FLORA)

	check(EcoFaction.get_faction(frog) == EcoFaction.FLORA, "GiantFrog faction is EcoFaction.FLORA")
	check(EcoFaction.is_ally(frog, flower), "GiantFrog is allied with BubbleFlower")
	check(not EcoFaction.is_hostile(frog, flower), "GiantFrog is not hostile to BubbleFlower")
	check(EcoFaction.is_hostile(frog, player), "GiantFrog is hostile to Player")

	arena.queue_free()
	await frames(2)


func test_flee_hop_when_player_too_close() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var frog: GiantFrogScript = env["frog"]

	frog.global_position = Vector3(0.0, 0.05, 0.0)
	player.global_position = Vector3(2.2, 0.05, 0.0)
	await frames(3)

	var entered_flee := false
	var start_dist := Vector2(frog.global_position.x - player.global_position.x, frog.global_position.z - player.global_position.z).length()
	for _i in 90:
		await physics_frame
		if frog.mode == GiantFrogScript.Mode.FLEE_HOP:
			entered_flee = true

	var end_dist := Vector2(frog.global_position.x - player.global_position.x, frog.global_position.z - player.global_position.z).length()
	check(entered_flee, "Frog enters FLEE_HOP when player is inside FLEE_RADIUS")
	check(end_dist > start_dist + 1.5, "Frog increases distance from player during FLEE_HOP (%.2fm -> %.2fm)" % [start_dist, end_dist])

	arena.queue_free()
	await frames(2)


func test_ultra_long_tongue_yank_and_fling_zero_damage() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var frog: GiantFrogScript = env["frog"]

	frog.global_position = Vector3(0.0, 0.05, 0.0)
	player.global_position = Vector3(7.5, 0.05, 0.0)
	await frames(4)

	var saw_windup := false
	var saw_sac_puff := false
	var saw_extend := false
	var saw_pull := false
	var saw_retract := false
	var saw_cooldown := false
	var max_tongue_len := 0.0

	for _i in 180:
		await physics_frame
		match frog.mode:
			GiantFrogScript.Mode.TONGUE_WINDUP:
				saw_windup = true
				if frog._throat_sac != null and frog._throat_sac.scale.x > 1.35:
					saw_sac_puff = true
			GiantFrogScript.Mode.TONGUE_EXTEND:
				saw_extend = true
				max_tongue_len = maxf(max_tongue_len, frog._tongue_length)
			GiantFrogScript.Mode.TONGUE_PULL:
				saw_pull = true
				max_tongue_len = maxf(max_tongue_len, frog._tongue_length)
			GiantFrogScript.Mode.TONGUE_RETRACT:
				saw_retract = true
			GiantFrogScript.Mode.COOLDOWN:
				saw_cooldown = true
				break

	check(saw_windup, "Frog enters TONGUE_WINDUP at 7.5m medium-long range")
	check(saw_sac_puff, "Frog throat sac puffs up dramatically during TONGUE_WINDUP")
	check(saw_extend, "Frog transitions to TONGUE_EXTEND")
	check(max_tongue_len >= 5.5, "Ultra-long tongue stretches to reach 7.5m target (max len %.2fm)" % max_tongue_len)
	check(saw_pull, "Tongue sticks and enters TONGUE_PULL")
	check(saw_retract, "Tongue retracts smoothly in TONGUE_RETRACT")
	check(saw_cooldown, "Frog enters COOLDOWN after tongue retraction")

	check(player.launch_count == 1, "Player was flung exactly once by tongue yank")
	var to_frog := Vector2(frog.global_position.x - player.global_position.x, frog.global_position.z - player.global_position.z).normalized()
	var launch_h := Vector2(player.launch_velocity.x, player.launch_velocity.z)
	var toward_dot := launch_h.normalized().dot(to_frog) if launch_h.length() > 0.01 else 0.0
	check(toward_dot > 0.85, "Player launch horizontal direction is toward frog (dot=%.2f)" % toward_dot)
	check(launch_h.length() >= 10.0, "Player launch horizontal speed is strong (%.2f m/s)" % launch_h.length())
	check(player.launch_velocity.y >= 5.8, "Player launch includes strong upward arc (vy=%.2f m/s)" % player.launch_velocity.y)
	check(is_zero_approx(player.damage_taken), "Tongue yank deals 0 HP damage (pure harassment)")
	check(float(player.received_statuses.get(StatusEffects.ADHESION, 0.0)) > 0.0, "Tongue yank applies sticky adhesion status")
	check(float(player.received_statuses.get(StatusEffects.WET, 0.0)) > 0.0, "Tongue yank applies wet status")

	arena.queue_free()
	await frames(2)


func test_water_hop_triggers_pond_wake_splash() -> void:
	# Floor slightly below WATER_LEVEL so hopping into x >= 1.2 lands in water
	var floor_y := WorldController.WATER_LEVEL - 0.35
	var env := make_arena(floor_y)
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var frog: GiantFrogScript = env["frog"]

	var water_world := WaterWorldStub.new()
	water_world.water_min_x = 1.2
	arena.add_child(water_world)

	var wake_spy := PondWakeSpy.new()
	arena.add_child(wake_spy)

	# Place player far away so frog doesn't target it, and place frog right beside water
	player.global_position = Vector3(-40.0, floor_y + 0.05, 0.0)
	frog.global_position = Vector3(0.4, floor_y + 0.05, 0.0)
	await frames(2)

	# Queue a hop straight into the pond (+X)
	frog._queue_hop(Vector3(1.0, 0.0, 0.0), 4.8, 4.2, 0.04)
	await frames(80)

	check(wake_spy.splashes.size() >= 1, "Hopping into water triggers pond_wake.add_splash (count=%d)" % wake_spy.splashes.size())
	if not wake_spy.splashes.is_empty():
		var first: Dictionary = wake_spy.splashes[0]
		check(is_equal_approx((first["pos"] as Vector3).y, WorldController.WATER_LEVEL), "Splash occurs at WorldController.WATER_LEVEL")
		check(float(first["strength"]) >= 0.7 and float(first["radius"]) >= 0.4, "Splash strength and radius are valid")

	arena.queue_free()
	await frames(2)


func test_hover_info_hp_bar_loot_and_petrify() -> void:
	var env := make_arena()
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var frog: GiantFrogScript = env["frog"]

	player.global_position = Vector3(-30.0, 0.05, 0.0)
	frog.global_position = Vector3(0.0, 0.05, 0.0)
	await frames(2)

	var brief := frog.get_hover_info(false)
	var detailed := frog.get_hover_info(true)
	check(String(brief.get("title", "")) == "大青蛙", "Hover info title is '大青蛙'")
	check(brief.get("accent") == Color("#59c266"), "Hover info accent is #59c266")
	var body_text := String(detailed.get("body", ""))
	check(body_text.contains("90 / 90"), "Detailed hover info shows HP")
	check(body_text.contains("水泡花"), "Detailed hover info mentions BubbleFlower pond faction")
	check(body_text.contains("黏舌"), "Detailed hover info describes ultra-long tongue harassment")

	var hp_bar := frog.get_node_or_null(WorldHPBar.NODE_NAME) as MeshInstance3D
	check(hp_bar != null, "WorldHPBar is attached to GiantFrog")
	check(hp_bar != null and not hp_bar.visible, "WorldHPBar is hidden at full HP")

	frog.take_damage(25.0, {"source": "测试", "direct": true})
	check(is_equal_approx(frog.hp, 65.0), "take_damage reduces HP (90 -> 65)")
	check(hp_bar != null and hp_bar.visible, "WorldHPBar becomes visible after taking damage")

	# Test petrify on a separate frog
	var stone_frog: GiantFrogScript = GiantFrogScript.new()
	arena.add_child(stone_frog)
	stone_frog.setup(Vector3(4.0, 0.0, 0.0), Vector3(4.0, 0.0, 0.0))
	stone_frog.take_damage(10.0, {"source": "测试", "direct": true})
	stone_frog.petrify()
	var stone_bar := stone_frog.get_node_or_null(WorldHPBar.NODE_NAME) as MeshInstance3D
	check(stone_frog.mode == GiantFrogScript.Mode.STONE, "petrify transitions GiantFrog to Mode.STONE")
	check(stone_bar != null and not stone_bar.visible, "WorldHPBar hides when petrified")
	check(not stone_frog.is_in_group("enemies"), "Petrified GiantFrog leaves 'enemies' group")

	# Test loot drops on defeat
	var loot_spy := LootSpy.new()
	arena.add_child(loot_spy)
	frog.take_damage(200.0, {"source": "测试", "direct": true})
	var dropped_ids: Array[String] = []
	for d in loot_spy.drops:
		dropped_ids.append(String(d["item_id"]))
	check("mat_moss" in dropped_ids and "mat_gel" not in dropped_ids, "Defeated GiantFrog drops moss, not gel")
	check("mat_bubble_fruit" in dropped_ids, "Defeated GiantFrog drops mat_bubble_fruit")

	arena.queue_free()
	await frames(2)
