extends SceneTree

const PlayerControllerScript := preload("res://scripts/player/player_controller.gd")
const SlimeStatsScript := preload("res://scripts/player/slime_stats.gd")
const InventoryScript := preload("res://scripts/player/inventory.gd")
const WandDeliveryRunnerScript := preload("res://scripts/world/wand_delivery_runner.gd")
const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")
const Combustion := preload("res://scripts/interaction/combustion.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		push_error("FAIL: " + msg)
		print("FAIL: ", msg)


func _approx(a: float, b: float, eps: float = 0.02) -> bool:
	return absf(a - b) <= eps


func _initialize() -> void:
	call_deferred("_run")


func _make_bottle(liquid_id: String, units: float = 2.0) -> ItemInstance:
	var bottle := ItemInstance.new("glass_vial", 1)
	bottle.contents = {liquid_id: units}
	return bottle


func _make_wand_with_layout(modules: Array, bottle_liquid: String = "bubble_water") -> ItemInstance:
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
	return player


func _reset_player(player: PlayerController, armor_strength: float = 0.0) -> void:
	var stats: SlimeStats = player.slime_stats
	stats.reset()
	if armor_strength > 0.0:
		stats.effects.stack(StatusEffects.ARMOR, armor_strength)


func _cast_and_measure_loss(arena: Node3D, player: PlayerController, modules: Array, liquid_id: String = "bubble_water") -> float:
	var wand := _make_wand_with_layout(modules, liquid_id)
	var plan: Dictionary = WandAssembly.evaluate_circuit(wand).get("cast_plan", {})
	var aim_ctx := {"start": Vector3(0, 0.9, 0), "direction": Vector3(1, 0, 0), "default_distance": 6.0}
	var payload := {
		"total_sample": {liquid_id: 0.10},
		"samples_by_inlet": {0: {liquid_id: 0.10}},
		"contexts_by_inlet": {},
		"effect_context": {},
	}
	var before := player.slime_stats.mass
	WandDeliveryRunnerScript.execute(arena, player, plan, payload, aim_ctx)
	return before - player.slime_stats.mass


func _run() -> void:
	ItemDatabase.ensure_init()
	await process_frame

	var arena := Node3D.new()
	root.add_child(arena)
	var player := _make_real_player(arena)
	var stats: SlimeStats = player.slime_stats
	await process_frame

	var mult_0 := 1.0
	var mult_06 := lerpf(1.0, StatusEffects.ARMOR_DAMAGE_MULT, 0.6) # 0.76
	var mult_10 := StatusEffects.ARMOR_DAMAGE_MULT # 0.60

	# 1. Verify multiplier curve sanity
	_reset_player(player, 0.0)
	_check(_approx(stats.effects.get_damage_taken_multiplier(), mult_0, 0.001), "0.0 armor multiplier == 1.00")
	_reset_player(player, 0.6)
	_check(_approx(stats.effects.get_damage_taken_multiplier(), mult_06, 0.001), "0.6 armor multiplier == 0.76")
	_reset_player(player, 1.0)
	_check(_approx(stats.effects.get_damage_taken_multiplier(), mult_10, 0.001), "1.0 armor multiplier == 0.60")

	# 2. Blood-sacrifice modules: mod_blood_amp, mod_blood_brew, mod_blood_overdrive
	var blood_cases := [
		{"id": "mod_blood_amp", "name": "失血增幅阀", "base_loss": 1.2},
		{"id": "mod_blood_brew", "name": "血酿导液管", "base_loss": 0.8},
		{"id": "mod_blood_overdrive", "name": "血祭高压阀", "base_loss": 2.2},
	]
	for bc in blood_cases:
		var layout := [
			{"col": 0, "row": 1, "id": bc.id},
			{"col": 1, "row": 1, "id": "pipe_straight"},
			{"col": 2, "row": 1, "id": "pipe_straight"},
			{"col": 3, "row": 1, "id": "pipe_straight"},
		]
		var base_loss: float = bc.base_loss

		_reset_player(player, 0.0)
		var loss_0 := _cast_and_measure_loss(arena, player, layout)
		_check(_approx(loss_0, base_loss * mult_0), "%s (0 armor) loses %.2f kg (got %.3f)" % [bc.name, base_loss * mult_0, loss_0])

		_reset_player(player, 0.6)
		var loss_06 := _cast_and_measure_loss(arena, player, layout)
		_check(_approx(loss_06, base_loss * mult_06), "%s (0.6 armor) loses %.2f kg (got %.3f)" % [bc.name, base_loss * mult_06, loss_06])
		_check(loss_06 < loss_0, "%s (0.6 armor) strictly less than 0 armor" % bc.name)

		_reset_player(player, 1.0)
		var loss_10 := _cast_and_measure_loss(arena, player, layout)
		_check(_approx(loss_10, base_loss * mult_10), "%s (1.0 armor) loses %.2f kg (got %.3f)" % [bc.name, base_loss * mult_10, loss_10])
		_check(loss_10 < loss_06, "%s (1.0 armor) strictly less than 0.6 armor" % bc.name)

	# 3. Stacked blood modules (mod_blood_amp + mod_blood_overdrive = 0.034 -> 3.4 kg base)
	var stacked_layout := [
		{"col": 0, "row": 1, "id": "mod_blood_amp"},
		{"col": 1, "row": 1, "id": "mod_blood_overdrive"},
		{"col": 2, "row": 1, "id": "pipe_straight"},
		{"col": 3, "row": 1, "id": "pipe_straight"},
	]
	_reset_player(player, 0.0)
	var stacked_0 := _cast_and_measure_loss(arena, player, stacked_layout)
	_reset_player(player, 0.6)
	var stacked_06 := _cast_and_measure_loss(arena, player, stacked_layout)
	_reset_player(player, 1.0)
	var stacked_10 := _cast_and_measure_loss(arena, player, stacked_layout)
	_check(_approx(stacked_0, 3.4 * mult_0), "stacked blood (0 armor) loses 3.40 kg (got %.3f)" % stacked_0)
	_check(_approx(stacked_06, 3.4 * mult_06), "stacked blood (0.6 armor) loses 2.58 kg (got %.3f)" % stacked_06)
	_check(_approx(stacked_10, 3.4 * mult_10), "stacked blood (1.0 armor) loses 2.04 kg (got %.3f)" % stacked_10)

	# 3B. Flow-scaling: mod_throttle (dose_mult=0.65) proportionally reduces self_damage & self_leak_dose; mod_high_flow (2.0) scales up
	var throttle_layout := [
		{"col": 0, "row": 1, "id": "mod_throttle"},
		{"col": 1, "row": 1, "id": "mod_blood_overdrive"},
		{"col": 2, "row": 1, "id": "pipe_straight"},
		{"col": 3, "row": 1, "id": "pipe_straight"},
	]
	_reset_player(player, 0.0)
	var loss_throttle := _cast_and_measure_loss(arena, player, throttle_layout)
	_check(_approx(loss_throttle, 2.2 * 0.65, 0.02), "mod_throttle (0.65x flow) scales 血祭高压阀 self-damage to %.3f kg (got %.3f)" % [2.2 * 0.65, loss_throttle])

	var high_flow_layout := [
		{"col": 0, "row": 1, "id": "mod_high_flow"},
		{"col": 1, "row": 1, "id": "mod_blood_overdrive"},
		{"col": 2, "row": 1, "id": "pipe_straight"},
		{"col": 3, "row": 1, "id": "pipe_straight"},
	]
	_reset_player(player, 0.0)
	var loss_high_flow := _cast_and_measure_loss(arena, player, high_flow_layout)
	_check(_approx(loss_high_flow, 2.2 * 2.0, 0.02), "mod_high_flow (2.0x flow) scales 血祭高压阀 self-damage to %.3f kg (got %.3f)" % [2.2 * 2.0, loss_high_flow])

	var ovl_throttle_wand := _make_wand_with_layout([
		{"col": 0, "row": 1, "id": "mod_throttle"},
		{"col": 1, "row": 1, "id": "mod_overload_vent"},
		{"col": 2, "row": 1, "id": "pipe_straight"},
		{"col": 3, "row": 1, "id": "pipe_straight"},
	], "magic_glycerin")
	var ev_ovl_th := WandAssembly.evaluate_circuit(ovl_throttle_wand)
	_check(_approx(float(ev_ovl_th["streams"][0]["self_leak_dose"]), 0.006 * 0.65, 0.0005),
		"mod_throttle (0.65x flow) scales 过载泄压阀 self_leak_dose to %.4f (got %.4f)" % [0.006 * 0.65, float(ev_ovl_th["streams"][0]["self_leak_dose"])])

	# 4. mod_overload_vent (过载泄压阀) with damaging + burning payload (magic_glycerin + mod_rocket)
	var ovl_layout := [
		{"col": 0, "row": 1, "id": "mod_overload_vent"},
		{"col": 1, "row": 1, "id": "mod_rocket"},
		{"col": 2, "row": 1, "id": "pipe_straight"},
		{"col": 3, "row": 1, "id": "pipe_straight"},
	]
	_reset_player(player, 0.0)
	var ovl_instant_0 := _cast_and_measure_loss(arena, player, ovl_layout, "magic_glycerin")
	var before_dot_0 := stats.mass
	stats.tick(0.5)
	var ovl_dot_0 := before_dot_0 - stats.mass

	_reset_player(player, 0.6)
	var ovl_instant_06 := _cast_and_measure_loss(arena, player, ovl_layout, "magic_glycerin")
	var before_dot_06 := stats.mass
	stats.tick(0.5)
	var ovl_dot_06 := before_dot_06 - stats.mass

	_reset_player(player, 1.0)
	var ovl_instant_10 := _cast_and_measure_loss(arena, player, ovl_layout, "magic_glycerin")
	var before_dot_10 := stats.mass
	stats.tick(0.5)
	var ovl_dot_10 := before_dot_10 - stats.mass

	_check(ovl_instant_0 > 0.5, "过载泄压阀 (0 armor) deals positive instant self-leak damage (got %.3f)" % ovl_instant_0)
	_check(_approx(ovl_instant_06, ovl_instant_0 * mult_06, 0.05), "过载泄压阀 (0.6 armor) instant damage == %.3f (got %.3f)" % [ovl_instant_0 * mult_06, ovl_instant_06])
	_check(_approx(ovl_instant_10, ovl_instant_0 * mult_10, 0.05), "过载泄压阀 (1.0 armor) instant damage == %.3f (got %.3f)" % [ovl_instant_0 * mult_10, ovl_instant_10])
	_check(ovl_instant_10 < ovl_instant_06 and ovl_instant_06 < ovl_instant_0, "过载泄压阀 instant self-damage strictly decreases with armor")
	_check(ovl_dot_0 > 0.001 and ovl_dot_06 < ovl_dot_0 and ovl_dot_10 < ovl_dot_06, "过载泄压阀 burning DoT self-damage strictly decreases with armor (0=%.4f, 0.6=%.4f, 1.0=%.4f)" % [ovl_dot_0, ovl_dot_06, ovl_dot_10])

	# 5. Consumable armor potions (石甲药液 / 坚甲药剂) + mod_blood_overdrive
	var od_layout := [
		{"col": 0, "row": 1, "id": "mod_blood_overdrive"},
		{"col": 1, "row": 1, "id": "pipe_straight"},
		{"col": 2, "row": 1, "id": "pipe_straight"},
		{"col": 3, "row": 1, "id": "pipe_straight"},
	]
	_reset_player(player, 0.0)
	InteractionResolver.consume_sample(player, {"armor_juice": 1.0})
	var expected_juice_mult := lerpf(1.0, StatusEffects.ARMOR_DAMAGE_MULT, 0.65)
	var loss_juice := _cast_and_measure_loss(arena, player, od_layout)
	_check(_approx(loss_juice, 2.2 * expected_juice_mult, 0.05), "石甲药液 (armor=0.65) mitigates 血祭高压阀 to %.2f kg (got %.3f)" % [2.2 * expected_juice_mult, loss_juice])

	_reset_player(player, 0.0)
	InteractionResolver.consume_sample(player, {"armor_elixir": 1.0})
	var loss_elixir := _cast_and_measure_loss(arena, player, od_layout)
	_check(_approx(loss_elixir, 2.2 * mult_10, 0.05), "坚甲药剂 (armor=1.0) mitigates 血祭高压阀 to %.2f kg (got %.3f)" % [2.2 * mult_10, loss_elixir])

	# 6. Explosive splash self-hit via Combustion._apply_splash (routes through InteractionResolver.resolve)
	_reset_player(player, 0.0)
	var splash_before_0 := stats.mass
	Combustion._apply_splash(player, player.global_position, 2.0, {"damage_strength": 0.20}, "药剂爆炸", false)
	var splash_loss_0 := splash_before_0 - stats.mass

	_reset_player(player, 1.0)
	var splash_before_10 := stats.mass
	Combustion._apply_splash(player, player.global_position, 2.0, {"damage_strength": 0.20}, "药剂爆炸", false)
	var splash_loss_10 := splash_before_10 - stats.mass

	_check(_approx(splash_loss_0, 20.0, 0.05), "Combustion splash self-hit (0 armor) loses 20.0 kg (got %.3f)" % splash_loss_0)
	_check(_approx(splash_loss_10, 12.0, 0.05), "Combustion splash self-hit (1.0 armor) loses 12.0 kg (got %.3f)" % splash_loss_10)

	arena.queue_free()
	await process_frame

	print("Armor self-damage mitigation tests: %d passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)
