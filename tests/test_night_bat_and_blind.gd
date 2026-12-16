extends SceneTree

const FrostBatScript := preload("res://scripts/world/frost_bat.gd")
const NightBatScript := preload("res://scripts/world/night_bat.gd")
const NightSpawnerScript := preload("res://scripts/world/night_creature_spawner.gd")
const DebugSpawnScript := preload("res://scripts/world/debug_spawn.gd")
const BlindVignetteOverlay := preload("res://scripts/ui/blind_vignette_overlay.gd")
const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")


class DummyBlindPlayer extends CharacterBody3D:
	var damage_taken: float = 0.0
	var frost_received: float = 0.0
	var blind_received: float = 0.0
	var launch_impulse: Vector3 = Vector3.ZERO
	var hit_sources: Array[String] = []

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
			"impact": 1.0,
			InteractionResolver.DAMAGE_STRENGTH: 1.0,
			"frost": 1.0,
			"blind": 1.0,
		}

	func apply_interaction(accepted: Dictionary, context: Dictionary) -> Dictionary:
		var applied := {}
		if accepted.has(InteractionResolver.DAMAGE_STRENGTH):
			var dmg := InteractionResolver.damage_points(float(accepted[InteractionResolver.DAMAGE_STRENGTH]))
			damage_taken += dmg
			applied[InteractionResolver.DAMAGE_STRENGTH] = dmg
		if accepted.has("impact"):
			var imp := float(accepted["impact"])
			damage_taken += imp
			applied["impact"] = imp
		if accepted.has("frost"):
			var f := float(accepted["frost"])
			frost_received += f
			applied["frost"] = f
		if accepted.has("blind"):
			var b := float(accepted["blind"])
			blind_received += b
			applied["blind"] = b
		var src := String(context.get("source", ""))
		if not src.is_empty():
			hit_sources.append(src)
		return applied

	func launch_from_trap(impulse: Vector3) -> void:
		launch_impulse = impulse


var failures: int = 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	if not ok:
		failures += 1


func frames(count: int) -> void:
	for _i in count:
		await physics_frame


func make_arena(player_pos: Vector3 = Vector3.ZERO) -> Dictionary:
	var arena := Node3D.new()
	root.add_child(arena)
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200.0, 1.0, 200.0)
	col.shape = box
	floor_body.position.y = -0.5
	floor_body.add_child(col)
	arena.add_child(floor_body)

	var player := DummyBlindPlayer.new()
	player.position = player_pos
	arena.add_child(player)
	return {"arena": arena, "player": player}


func run() -> void:
	var prev_daylight := DayNightController.current_daylight

	await test_night_bat_identity_and_blind_immunity()
	await test_night_bat_melee_and_dash_apply_blind()
	await test_night_spawner_and_debug_spawn()
	await test_blind_overlay_shader()

	DayNightController.current_daylight = prev_daylight
	print("Summary: %d failures" % failures)
	quit(1 if failures > 0 else 0)


func test_night_bat_identity_and_blind_immunity() -> void:
	var dnc := DayNightController.new()
	dnc.set_time_hours(22.0)

	var env := make_arena(Vector3(50.0, 0.0, 50.0))
	var arena: Node3D = env["arena"]

	var bat := NightBatScript.new()
	bat.position = Vector3(0.0, 0.85, 0.0)
	arena.add_child(bat)
	bat.setup()
	await frames(10)

	check(bat is FrostBatScript, "NightBat extends FrostBat")
	check(bat.is_in_group("night_bats") and not bat.is_in_group("frost_bats"), "NightBat belongs to night_bats group and not frost_bats")
	check(bat.is_in_group("enemies") and bat.is_in_group("creatures") and bat.is_in_group("flying_enemies"), "NightBat belongs to common enemy groups")

	var info := bat.get_hover_info(true)
	check(String(info.get("title", "")) == "暗夜蝙蝠", "NightBat hover title is 暗夜蝙蝠")
	check(String(info.get("body", "")).contains("免疫失明"), "NightBat hover description mentions blind immunity")

	var responses := bat.get_interaction_responses({})
	check(not responses.has(StatusEffects.BLIND), "NightBat excludes blind from interaction responses")
	check(responses.has("frost"), "NightBat accepts frost (unlike FrostBat)")

	bat.apply_interaction({StatusEffects.BLIND: 0.9}, {"source": "test_blind"})
	check(bat.effects.get_strength(StatusEffects.BLIND) == 0.0, "NightBat ignores direct blind interaction")

	bat.apply_interaction({"frost": 0.6, "impact": 10.0}, {"source": "test_frost"})
	check(bat.effects.get_strength("frost") > 0.0, "NightBat can be frosted")
	check(is_equal_approx(bat.hp, FrostBatScript.MAX_HP - 10.0), "NightBat takes normal impact damage")

	dnc.free()
	arena.free()
	await frames(2)


func test_night_bat_melee_and_dash_apply_blind() -> void:
	var dnc := DayNightController.new()
	dnc.set_time_hours(23.0)

	var env := make_arena(Vector3(0.0, 0.0, 0.0))
	var arena: Node3D = env["arena"]
	var player: DummyBlindPlayer = env["player"]

	var bat := NightBatScript.new()
	bat.position = Vector3(1.5, 0.82, 0.0)
	arena.add_child(bat)
	bat.setup()

	for _i in 120:
		await physics_frame
		if player.blind_received > 0.0:
			break

	check(player.blind_received >= NightBatScript.NIGHT_MELEE_BLIND - 0.01, "NightBat melee bite inflicts blind (got %.2f)" % player.blind_received)
	check(player.frost_received == 0.0, "NightBat melee bite does not inflict frost")
	check(player.hit_sources.has("暗夜蝙蝠扑咬"), "NightBat melee hit source is 暗夜蝙蝠扑咬")

	# Reset player and test dash strike directly
	player.blind_received = 0.0
	player.frost_received = 0.0
	player.hit_sources.clear()
	bat.global_position = Vector3(6.0, 0.82, 0.0)
	bat.dash_dir = Vector3(-1.0, 0.0, 0.0)
	bat._enter(FrostBatScript.Mode.DASH_RUSH)

	for _i in 90:
		await physics_frame
		if player.blind_received > 0.0:
			break

	check(player.blind_received >= NightBatScript.NIGHT_DASH_BLIND - 0.01, "NightBat dash dive inflicts blind (got %.2f)" % player.blind_received)
	check(player.frost_received == 0.0, "NightBat dash dive does not inflict frost")
	check(player.hit_sources.has("暗夜蝙蝠俯冲"), "NightBat dash hit source is 暗夜蝙蝠俯冲")

	dnc.free()
	arena.free()
	await frames(2)


func test_night_spawner_and_debug_spawn() -> void:
	check(DebugSpawnScript.SPAWN_TYPES.has("night_bat"), "DebugSpawn registers night_bat")
	check(DebugSpawnScript.SPAWN_TYPES.has("shadow_bat"), "DebugSpawn registers shadow_bat alias")

	var dnc := DayNightController.new()
	dnc.set_time_hours(23.0)

	var world := Node3D.new()
	root.add_child(world)
	var spawner := NightSpawnerScript.new()
	world.add_child(spawner)
	spawner.setup(world, func(_p: Vector3) -> float: return 0.0, func(_p: Vector3) -> float: return 0.0)

	var nb := spawner.try_spawn_bat(Vector3.ZERO, "night_bat")
	check(nb != null and nb is NightBatScript, "NightCreatureSpawner spawns NightBat when species='night_bat'")
	var fb := spawner.try_spawn_bat(Vector3.ZERO, "frost_bat")
	check(fb != null and fb is FrostBatScript and not (fb is NightBatScript), "NightCreatureSpawner spawns FrostBat when species='frost_bat'")

	dnc.free()
	world.free()
	await frames(2)


func test_blind_overlay_shader() -> void:
	var overlay := BlindVignetteOverlay.new()
	root.add_child(overlay)

	overlay.set_blind_strength(0.0, 0.0)
	check(not overlay.visible, "BlindVignetteOverlay hidden at 0 strength")

	overlay.set_blind_strength(0.5, 0.0)
	check(overlay.visible, "BlindVignetteOverlay visible at 0.5 strength")
	var mat := overlay.material as ShaderMaterial
	check(mat != null and is_equal_approx(float(mat.get_shader_parameter("intensity")), 0.5), "BlindVignetteOverlay sets intensity=0.5")

	overlay.set_blind_strength(1.0, 0.0)
	check(is_equal_approx(float(mat.get_shader_parameter("intensity")), 1.0), "BlindVignetteOverlay sets intensity=1.0")
	check(BlindVignetteOverlay.SHADER_CODE.contains("hint_screen_texture"), "BlindVignetteOverlay samples screen_texture for blur/grayscale/ghosting")
	check(BlindVignetteOverlay.SHADER_CODE.contains("ghost_off_a"), "BlindVignetteOverlay includes swaying afterimage offsets")

	overlay.free()
	await frames(2)
