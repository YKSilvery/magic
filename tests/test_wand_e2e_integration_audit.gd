extends SceneTree

const PlayerControllerScript := preload("res://scripts/player/player_controller.gd")
const SlimeStatsScript := preload("res://scripts/player/slime_stats.gd")
const InventoryScript := preload("res://scripts/player/inventory.gd")
const WandDeliveryRunnerScript := preload("res://scripts/world/wand_delivery_runner.gd")
const WandBolt := preload("res://scripts/world/wand_bolt.gd")
const WandNova := preload("res://scripts/world/wand_nova.gd")
const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")

var _passed := 0
var _failed := 0


class _DummyEnemy extends CharacterBody3D:
	var hp := 100.0
	var effects := StatusEffects.new()
	var hits: Array[Dictionary] = []

	func _init(pos: Vector3, wet_strength: float = 0.0) -> void:
		position = pos
		collision_layer = 128
		collision_mask = 0
		add_to_group("enemies")
		if wet_strength > 0.0:
			effects.apply_properties({"wet": wet_strength})
		var cs := CollisionShape3D.new()
		var s := SphereShape3D.new()
		s.radius = 0.5
		cs.shape = s
		add_child(cs)

	func get_interaction_responses(_context: Dictionary = {}) -> Dictionary:
		return effects.get_responses().merged({
			"damage_strength": 1.0,
			"impact": 1.0,
		})

	func apply_interaction(accepted: Dictionary, context: Dictionary = {}) -> Dictionary:
		hits.append({"effects": accepted.duplicate(true), "context": context.duplicate(true)})
		var applied := effects.apply_properties(accepted)
		var dmg := InteractionResolver.damage_points(float(accepted.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)))
		if dmg > 0.0:
			hp = maxf(0.0, hp - dmg)
		return applied


func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		push_error("FAIL: " + msg)
		print("FAIL: ", msg)


func _approx(a: float, b: float, eps: float = 0.05) -> bool:
	return absf(a - b) <= eps


func _initialize() -> void:
	call_deferred("_run")


func _make_bottle(liquid_id: String, units: float = 1.0) -> ItemInstance:
	var bottle := ItemInstance.new("glass_vial", 1)
	bottle.contents = {liquid_id: units}
	return bottle


func _make_wand_with_layout(modules: Array, bottle_liquid: String = "burning_juice") -> ItemInstance:
	var wand := ItemInstance.new("simple_wand", 1)
	WandAssembly.ensure_assembly(wand)
	WandAssembly.set_inlet_bottle(wand, _make_bottle(bottle_liquid, 2.0), 0)
	for entry in modules:
		WandAssembly.place_module(wand, String(entry.id), int(entry.col), int(entry.row), int(entry.get("rot", 0)))
	return wand


func _make_real_player(parent: Node) -> PlayerController:
	var stats := SlimeStatsScript.new()
	var inv := InventoryScript.new()
	var player := PlayerControllerScript.new()
	player.slime_stats = stats
	player.inventory = inv
	parent.add_child(stats)
	parent.add_child(inv)
	parent.add_child(player)
	player.global_position = Vector3(0.0, 0.5, 0.0)
	return player


func _run() -> void:
	await _test_mod_rocket_recoil_on_real_player()
	await _test_mod_accumulator_cycle_via_inventory()
	await _test_blood_self_damage_and_overload_vent_on_real_player()
	_test_item_mesh_builder_all_wand_modules()
	await _test_flame_core_and_pierce_on_hit_live()
	await _test_coupler_triple_drip_alternator_and_hv_electrode()

	print("test_wand_e2e_integration_audit: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _test_mod_rocket_recoil_on_real_player() -> void:
	var arena := Node3D.new()
	root.add_child(arena)
	var player := _make_real_player(arena)

	var wand := _make_wand_with_layout([
		{"col": 0, "row": 1, "id": "mod_rocket"},
		{"col": 1, "row": 1, "id": "pipe_straight"},
		{"col": 2, "row": 1, "id": "pipe_straight"},
		{"col": 3, "row": 1, "id": "pipe_straight"},
	], "bubble_water")
	var eval := WandAssembly.evaluate_circuit(wand)
	var cast_plan: Dictionary = eval.get("cast_plan", {})
	_check(float(cast_plan.get("recoil", 0.0)) >= 7.0, "mod_rocket cast_plan recoil >= 7.0")

	# 1) IDLE state: recoil applies via apply_knockback -> _external_knockback
	player.state = PlayerController.MoveState.IDLE
	player._external_knockback = Vector3.ZERO
	player.velocity = Vector3.ZERO
	var aim_ctx := {"start": Vector3(0, 0.9, 0), "direction": Vector3(1, 0, 0), "default_distance": 6.0}
	var payload := {"total_sample": {"bubble_water": 0.10}, "samples_by_inlet": {0: {"bubble_water": 0.10}}, "contexts_by_inlet": {}, "effect_context": {}}
	WandDeliveryRunnerScript.execute(arena, player, cast_plan, payload, aim_ctx)
	_check(player._external_knockback.x < -5.0, "IDLE mod_rocket populates PlayerController._external_knockback.x (got %.2f)" % player._external_knockback.x)
	_check(player.velocity.x < -5.0, "IDLE mod_rocket sets velocity.x backward (got %.2f)" % player.velocity.x)

	# 2) MOVING state: _process_navigation must NOT wipe out recoil
	player.state = PlayerController.MoveState.MOVING
	player._move_target_pos = Vector3(10.0, 0.5, 0.0)
	player._nav_waypoints = PackedVector3Array([Vector3(10.0, 0.5, 0.0)])
	player._nav_wp_idx = 0
	player._external_knockback = Vector3.ZERO
	WandDeliveryRunnerScript.execute(arena, player, cast_plan, payload, aim_ctx)
	_check(player._external_knockback.x < -5.0, "MOVING mod_rocket populates _external_knockback.x (got %.2f)" % player._external_knockback.x)
	player._process_navigation(0.016)
	_check(player.velocity.x < 0.0, "MOVING mod_rocket recoil overcomes forward nav speed instead of being overwritten (vel.x=%.2f)" % player.velocity.x)

	arena.queue_free()
	await process_frame


func _bottle_total_volume(wand: ItemInstance) -> float:
	var asm := WandAssembly.ensure_assembly(wand)
	var inlets: Array = asm.get("inlets", [])
	if inlets.is_empty():
		return 0.0
	var bottle_dict: Variant = (inlets[0] as Dictionary).get("bottle", null)
	if not (bottle_dict is Dictionary):
		return 0.0
	var contents: Variant = (bottle_dict as Dictionary).get("contents", {})
	return ItemInstance.Mixture.total(contents as Dictionary) if contents is Dictionary else 0.0


func _test_mod_accumulator_cycle_via_inventory() -> void:
	var inv := InventoryScript.new()
	var wand := _make_wand_with_layout([
		{"col": 0, "row": 1, "id": "mod_accumulator"},
		{"col": 1, "row": 1, "id": "pipe_straight"},
		{"col": 2, "row": 1, "id": "pipe_straight"},
		{"col": 3, "row": 1, "id": "pipe_straight"},
	], "burning_juice")
	inv.main_hand_item = wand
	var before_vol := _bottle_total_volume(wand)

	# Cast 1 -> skipped (1/3)
	inv._wand_ready_at_ms = 0
	var r1 := inv.take_wand_cast()
	_check(bool(r1.get("ok", false)), "accumulator cast 1 ok")
	_check(bool(r1.get("accumulator_skipped", false)), "accumulator cast 1 skipped")
	_check(int(r1.get("accumulator_charge", 0)) == 1 and int(r1.get("accumulator_period", 0)) == 3, "accumulator cast 1 reports 1/3")
	_check((r1.get("sample", {}) as Dictionary).is_empty(), "accumulator cast 1 consumes no liquid")
	_check(_approx(_bottle_total_volume(wand), before_vol, 0.0001), "accumulator cast 1 bottle unchanged")

	# Cast 2 -> skipped (2/3)
	inv._wand_ready_at_ms = 0
	var r2 := inv.take_wand_cast()
	_check(bool(r2.get("ok", false)) and bool(r2.get("accumulator_skipped", false)), "accumulator cast 2 skipped")
	_check(int(r2.get("accumulator_charge", 0)) == 2 and int(r2.get("accumulator_period", 0)) == 3, "accumulator cast 2 reports 2/3")

	# Cast 3 -> fires at 2.5x!
	inv._wand_ready_at_ms = 0
	var r3 := inv.take_wand_cast()
	_check(bool(r3.get("ok", false)), "accumulator cast 3 ok")
	_check(not bool(r3.get("accumulator_skipped", false)), "accumulator cast 3 fires")
	var spent := ItemInstance.Mixture.total(r3.get("sample", {}))
	_check(spent > 0.20, "accumulator cast 3 spends 2.5x burst dose (got %.3f)" % spent)

	inv.free()

	# Verify game_root handles accumulator_skipped with toast & SFX and guards paralysis
	var game_root_src := FileAccess.get_file_as_string("res://scripts/main/game_root.gd")
	_check(game_root_src.contains("accumulator_skipped"), "game_root.gd explicitly handles accumulator_skipped")
	_check(game_root_src.contains("蓄压阀充能中"), "game_root.gd shows charging toast for mod_accumulator")
	_check(game_root_src.contains("player.is_paralyzed()"), "game_root.gd blocks wand/sling/vial/throw while player.is_paralyzed()")


func _test_blood_self_damage_and_overload_vent_on_real_player() -> void:
	var arena := Node3D.new()
	root.add_child(arena)
	var player := _make_real_player(arena)
	var stats: SlimeStats = player.slime_stats
	var aim_ctx := {"start": Vector3(0, 0.9, 0), "direction": Vector3(1, 0, 0), "default_distance": 6.0}

	# 1) mod_blood_amp (self_damage = 0.012 -> 1.2 kg mass loss)
	var wand_amp := _make_wand_with_layout([
		{"col": 0, "row": 1, "id": "mod_blood_amp"},
		{"col": 1, "row": 1, "id": "pipe_straight"},
		{"col": 2, "row": 1, "id": "pipe_straight"},
		{"col": 3, "row": 1, "id": "pipe_straight"},
	], "bubble_water")
	var plan_amp: Dictionary = WandAssembly.evaluate_circuit(wand_amp).get("cast_plan", {})
	var mass_before := stats.mass
	WandDeliveryRunnerScript.execute(arena, player, plan_amp, {"total_sample": {"bubble_water": 0.10}, "samples_by_inlet": {0: {"bubble_water": 0.10}}, "contexts_by_inlet": {}, "effect_context": {}}, aim_ctx)
	_check(_approx(mass_before - stats.mass, 1.2, 0.1), "mod_blood_amp deals 1.2 kg self-damage to real PlayerController (lost %.2f)" % (mass_before - stats.mass))

	# 2) mod_blood_overdrive (self_damage = 0.022 -> 2.2 kg mass loss)
	var wand_od := _make_wand_with_layout([
		{"col": 0, "row": 1, "id": "mod_blood_overdrive"},
		{"col": 1, "row": 1, "id": "pipe_straight"},
		{"col": 2, "row": 1, "id": "pipe_straight"},
		{"col": 3, "row": 1, "id": "pipe_straight"},
	], "bubble_water")
	var plan_od: Dictionary = WandAssembly.evaluate_circuit(wand_od).get("cast_plan", {})
	mass_before = stats.mass
	WandDeliveryRunnerScript.execute(arena, player, plan_od, {"total_sample": {"bubble_water": 0.10}, "samples_by_inlet": {0: {"bubble_water": 0.10}}, "contexts_by_inlet": {}, "effect_context": {}}, aim_ctx)
	_check(_approx(mass_before - stats.mass, 2.2, 0.1), "mod_blood_overdrive deals 2.2 kg self-damage to real PlayerController (lost %.2f)" % (mass_before - stats.mass))

	# 3) mod_overload_vent with healing potion -> queues recovery on player, no damage
	var wand_ovl_heal := _make_wand_with_layout([
		{"col": 0, "row": 1, "id": "mod_overload_vent"},
		{"col": 1, "row": 1, "id": "pipe_straight"},
		{"col": 2, "row": 1, "id": "pipe_straight"},
		{"col": 3, "row": 1, "id": "pipe_straight"},
	], "potion_heal")
	var plan_ovl_heal: Dictionary = WandAssembly.evaluate_circuit(wand_ovl_heal).get("cast_plan", {})
	mass_before = stats.mass
	WandDeliveryRunnerScript.execute(arena, player, plan_ovl_heal, {"total_sample": {"potion_heal": 0.10}, "samples_by_inlet": {0: {"potion_heal": 0.10}}, "contexts_by_inlet": {}, "effect_context": {}}, aim_ctx)
	stats.tick(1.0)
	_check(stats.mass > mass_before, "mod_overload_vent with potion_heal heals real PlayerController (%.2f -> %.2f)" % [mass_before, stats.mass])

	# 4) mod_overload_vent with burning + damage -> burns and damages player without crashing
	var wand_ovl_burn := _make_wand_with_layout([
		{"col": 0, "row": 1, "id": "mod_overload_vent"},
		{"col": 1, "row": 1, "id": "mod_rocket"},
		{"col": 2, "row": 1, "id": "pipe_straight"},
		{"col": 3, "row": 1, "id": "pipe_straight"},
	], "burning_juice")
	var plan_ovl_burn: Dictionary = WandAssembly.evaluate_circuit(wand_ovl_burn).get("cast_plan", {})
	mass_before = stats.mass
	WandDeliveryRunnerScript.execute(arena, player, plan_ovl_burn, {"total_sample": {"burning_juice": 0.10}, "samples_by_inlet": {0: {"burning_juice": 0.10}}, "contexts_by_inlet": {}, "effect_context": {}}, aim_ctx)
	_check(stats.effects.get_strength("burning") > 0.0, "mod_overload_vent with burning_juice ignites real PlayerController")
	_check(stats.mass < mass_before, "mod_overload_vent with damage_strength hurts real PlayerController without type error")

	# 5) mod_overload_vent + mod_conv_burn_shock -> paralyzes real PlayerController
	var wand_ovl_shock := _make_wand_with_layout([
		{"col": 0, "row": 1, "id": "mod_conv_burn_shock"},
		{"col": 1, "row": 1, "id": "mod_overload_vent"},
		{"col": 2, "row": 1, "id": "pipe_straight"},
		{"col": 3, "row": 1, "id": "pipe_straight"},
	], "burning_juice")
	var plan_ovl_shock: Dictionary = WandAssembly.evaluate_circuit(wand_ovl_shock).get("cast_plan", {})
	WandDeliveryRunnerScript.execute(arena, player, plan_ovl_shock, {"total_sample": {"burning_juice": 0.10}, "samples_by_inlet": {0: {"burning_juice": 0.10}}, "contexts_by_inlet": {}, "effect_context": {}}, aim_ctx)
	_check(player.is_paralyzed(), "mod_overload_vent with shock liquid paralyzes real PlayerController")

	arena.queue_free()
	await process_frame


func _test_item_mesh_builder_all_wand_modules() -> void:
	var module_ids: Array[String] = []
	for id in ItemDatabase.get_all_item_ids():
		var def := ItemDatabase.get_item(id)
		if def != null and def.category == "wand_module":
			module_ids.append(id)
	_check(module_ids.size() == WandModuleCatalog.get_all_module_specs().size(), "ItemDatabase registers all wand modules (got %d)" % module_ids.size())
	var visual_ok := 0
	for id in module_ids:
		var node := ItemMeshBuilder.build_item_visual(id)
		if node != null:
			var aabb := ItemMeshBuilder.compute_local_aabb(node)
			if aabb.size.length() > 0.01:
				visual_ok += 1
			node.free()
	_check(visual_ok == module_ids.size(), "ItemMeshBuilder.build_item_visual succeeds with non-zero AABB for all %d wand modules (ok=%d)" % [module_ids.size(), visual_ok])


func _test_flame_core_and_pierce_on_hit_live() -> void:
	var arena := Node3D.new()
	root.add_child(arena)
	var player := _make_real_player(arena)
	var e1 := _DummyEnemy.new(Vector3(2.2, 0.5, 0.0))
	var e2 := _DummyEnemy.new(Vector3(4.2, 0.5, 0.0))
	arena.add_child(e1)
	arena.add_child(e2)

	# mod_pierce + mod_flame_core on WandBolt -> hits e1 (pierce) AND e2, firing builtin Nova on BOTH!
	var wand := _make_wand_with_layout([
		{"col": 0, "row": 1, "id": "mod_pierce"},
		{"col": 1, "row": 1, "id": "mod_flame_core"},
		{"col": 2, "row": 1, "id": "pipe_straight"},
		{"col": 3, "row": 1, "id": "pipe_straight"},
	], "bubble_water")
	var plan: Dictionary = WandAssembly.evaluate_circuit(wand).get("cast_plan", {})
	var aim_ctx := {"start": Vector3(0.0, 0.9, 0.0), "direction": Vector3(1, 0, 0), "default_distance": 10.0}
	var payload := {"total_sample": {"bubble_water": 0.10}, "samples_by_inlet": {0: {"bubble_water": 0.10}}, "contexts_by_inlet": {}, "effect_context": {}}
	WandDeliveryRunnerScript.execute(arena, player, plan, payload, aim_ctx)

	for _i in range(35):
		await physics_frame

	_check(e1.effects.get_strength("burning") > 0.0, "mod_pierce + mod_flame_core ignites pierced enemy 1 via builtin Nova")
	_check(e2.effects.get_strength("burning") > 0.0, "mod_pierce + mod_flame_core ignites final enemy 2 via builtin Nova")

	arena.queue_free()
	await process_frame


func _test_coupler_triple_drip_alternator_and_hv_electrode() -> void:
	var arena := Node3D.new()
	root.add_child(arena)
	var player := _make_real_player(arena)

	# 1) mod_hv_electrode: wet enemy gets longer paralysis than dry enemy
	var dry_enemy := _DummyEnemy.new(Vector3(2.5, 0.5, 0.0), 0.0)
	var wet_enemy := _DummyEnemy.new(Vector3(2.5, 0.5, 4.0), 0.9)
	arena.add_child(dry_enemy)
	arena.add_child(wet_enemy)

	var wand_hv := _make_wand_with_layout([
		{"col": 0, "row": 1, "id": "mod_conv_burn_shock"},
		{"col": 1, "row": 1, "id": "mod_hv_electrode"},
		{"col": 2, "row": 1, "id": "pipe_straight"},
		{"col": 3, "row": 1, "id": "pipe_straight"},
	], "burning_juice")
	var plan_hv: Dictionary = WandAssembly.evaluate_circuit(wand_hv).get("cast_plan", {})
	var payload_hv := {"total_sample": {"burning_juice": 0.10}, "samples_by_inlet": {0: {"burning_juice": 0.10}}, "contexts_by_inlet": {}, "effect_context": {}}
	WandDeliveryRunnerScript.execute(arena, player, plan_hv, payload_hv, {"start": Vector3(0.0, 0.9, 0.0), "direction": Vector3(1, 0, 0), "default_distance": 6.0})
	WandDeliveryRunnerScript.execute(arena, player, plan_hv, payload_hv, {"start": Vector3(0.0, 0.9, 4.0), "direction": Vector3(1, 0, 0), "default_distance": 6.0})

	for _i in range(25):
		await physics_frame

	var dry_para := dry_enemy.effects.get_seconds_remaining("paralyze")
	var wet_para := wet_enemy.effects.get_seconds_remaining("paralyze")
	_check(dry_para > 0.0 and wet_para > dry_para * 1.15, "mod_hv_electrode extends paralysis on wet enemy (dry=%.2fs, wet=%.2fs)" % [dry_para, wet_para])

	# 2) mod_alternator 2-branch toggle on simple_wand (grid_w=3, outlet col=2)
	var wand_alt := ItemInstance.new("simple_wand", 1)
	WandAssembly.ensure_assembly(wand_alt)
	WandAssembly.set_inlet_bottle(wand_alt, _make_bottle("bubble_water", 2.0), 0)
	# Alternator at (0,1) rot 0 (ports: LEFT, RIGHT, UP) -> branch A: (1,1)->(2,1) nozzle_orb; branch B: (0,0)[rot=2: RIGHT,DOWN]->(1,0)->(2,0) nozzle_nova
	WandAssembly.place_module(wand_alt, "mod_alternator", 0, 1, 0)
	WandAssembly.place_module(wand_alt, "pipe_straight", 1, 1, 0)
	WandAssembly.place_module(wand_alt, "nozzle_orb", 2, 1, 0)
	WandAssembly.place_module(wand_alt, "pipe_elbow", 0, 0, 2)
	WandAssembly.place_module(wand_alt, "pipe_straight", 1, 0, 0)
	WandAssembly.place_module(wand_alt, "nozzle_nova", 2, 0, 0)
	var e_alt0 := WandAssembly.evaluate_circuit(wand_alt)
	var form0 := String((e_alt0.get("cast_plan", {}).get("deliveries", [{}])[0] as Dictionary).get("form", ""))
	WandAssembly.advance_cast_counter(wand_alt)
	var e_alt1 := WandAssembly.evaluate_circuit(wand_alt)
	var form1 := String((e_alt1.get("cast_plan", {}).get("deliveries", [{}])[0] as Dictionary).get("form", ""))
	_check(form0 != form1 and (form0 in ["nova", "orb"]) and (form1 in ["nova", "orb"]), "mod_alternator toggles between nova and orb branches (%s -> %s)" % [form0, form1])

	# 3) coupler_drip live on_drip execution on WandBolt
	var drip_plan := {
		"deliveries": [{
			"form": WandAssembly.FORM_BOLT,
			"dose_units": 0.10,
			"drip_interval_s": 0.12,
			"triggers": {
				"on_drip": [{
					"form": WandAssembly.FORM_ORB,
					"dose_units": 0.05,
					"builtin_effects": {"wet": 0.5},
					"builtin_dose": 0.08,
				}],
			},
		}],
	}
	var before_children := arena.get_child_count()
	WandDeliveryRunnerScript.execute(arena, player, drip_plan, {"total_sample": {"bubble_water": 0.10}, "samples_by_inlet": {0: {"bubble_water": 0.10}}, "contexts_by_inlet": {}, "effect_context": {}}, {"start": Vector3(0.0, 1.0, -4.0), "direction": Vector3(1, 0, 0), "default_distance": 12.0})
	for _i in range(18):
		await physics_frame
	_check(arena.get_child_count() > before_children + 1, "coupler_drip spawns child deliveries mid-flight on live WandBolt")

	# 4) coupler_triple live on_hit + on_expire on WandBolt
	var triple_enemy := _DummyEnemy.new(Vector3(2.0, 0.5, -8.0))
	arena.add_child(triple_enemy)
	var triple_plan := {
		"deliveries": [{
			"form": WandAssembly.FORM_BOLT,
			"dose_units": 0.10,
			"triggers": {
				"on_hit": [{
					"form": WandAssembly.FORM_NOVA,
					"builtin_effects": {"burning": 0.4},
					"builtin_dose": 0.12,
				}],
				"on_expire": [{
					"form": WandAssembly.FORM_NOVA,
					"builtin_effects": {"frost": 0.4},
					"builtin_dose": 0.12,
				}],
			},
		}],
	}
	WandDeliveryRunnerScript.execute(arena, player, triple_plan, {"total_sample": {"bubble_water": 0.10}, "samples_by_inlet": {0: {"bubble_water": 0.10}}, "contexts_by_inlet": {}, "effect_context": {}}, {"start": Vector3(0.0, 0.9, -8.0), "direction": Vector3(1, 0, 0), "default_distance": 8.0})
	for _i in range(25):
		await physics_frame
	_check(triple_enemy.effects.get_strength("burning") > 0.0, "coupler_triple on_hit spawns burning Nova on enemy hit")

	arena.queue_free()
	await process_frame
