extends SceneTree

const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")
const AlchemicalForces := preload("res://scripts/interaction/alchemical_forces.gd")
const WandSpray := preload("res://scripts/world/wand_spray.gd")
const WandBolt := preload("res://scripts/world/wand_bolt.gd")
const WandNova := preload("res://scripts/world/wand_nova.gd")
const WandJet := preload("res://scripts/world/wand_jet.gd")
const LiquidVfx := preload("res://scripts/world/wand_liquid_vfx.gd")
const BlindVignetteOverlay := preload("res://scripts/ui/blind_vignette_overlay.gd")
const PixelIcons := preload("res://scripts/ui/pixel_icons.gd")
const GiantBeetle := preload("res://scripts/world/giant_beetle.gd")
const TrainingDummy := preload("res://scripts/world/training_dummy.gd")

var _checks: int = 0
var _failures: int = 0


class _MockCaster extends CharacterBody3D:
	var aim_dir: Vector3 = Vector3.FORWARD
	var received: Array[Dictionary] = []

	func get_wand_aim_direction() -> Vector3:
		return aim_dir

	func get_interaction_responses(_context: Dictionary = {}) -> Dictionary:
		return {"armor": 1.0, "heal_fraction": 1.0, "recovery": 1.0}

	func apply_interaction(effects: Dictionary, _context: Dictionary = {}) -> Dictionary:
		received.append(effects.duplicate(true))
		return effects


class _MockEnemy extends CharacterBody3D:
	var gravity_motion: AlchemicalForces.GravityMotion
	var hp: float = 100.0
	var hits: Array[Dictionary] = []
	var knockbacks: Array[Vector3] = []

	func _init(p_pos: Vector3, radius: float = 0.5) -> void:
		collision_layer = 128
		collision_mask = 0
		position = p_pos
		var cs := CollisionShape3D.new()
		var sp := SphereShape3D.new()
		sp.radius = radius
		cs.shape = sp
		add_child(cs)

	func get_interaction_responses(_context: Dictionary = {}) -> Dictionary:
		return {
			"damage_strength": 1.0,
			"burning": 1.0,
			"brittle": 1.0,
			"armor": 1.0,
			"blind": 1.0,
			"gravity": 1.0,
		}

	func apply_interaction(effects: Dictionary, context: Dictionary = {}) -> Dictionary:
		hits.append({"effects": effects.duplicate(true), "context": context.duplicate(true)})
		return effects

	func apply_knockback(impulse: Vector3) -> void:
		knockbacks.append(impulse)
		velocity += impulse


class _MockPlayer extends CharacterBody3D:
	var knockbacks: Array[Vector3] = []

	func _init(p_pos: Vector3) -> void:
		position = p_pos
		add_to_group("player")

	func apply_knockback(impulse: Vector3) -> void:
		knockbacks.append(impulse)
		velocity += impulse


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		push_error("[FAIL] " + msg)
	else:
		print("[PASS] " + msg)


func _approx(a: float, b: float, eps: float = 0.01) -> bool:
	return absf(a - b) <= eps


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	await process_frame
	_test_status_effects_and_multipliers()
	_test_items_and_icons()
	_test_slime_stats_damage_and_encumbrance()
	_test_blind_vignette_overlay()
	_test_training_dummy_damage_multipliers()
	_test_gust_gravity_homing_forces()
	_test_wand_spray_sustained_multitick()
	_test_wand_nova_and_jet_adaptations()
	_test_giant_beetle_blind_sight_and_panic()
	_test_shock_and_paralyze()

	await process_frame
	print("=== Spray & New Properties Tests: %d checks, %d failures ===" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func _test_status_effects_and_multipliers() -> void:
	var fx := StatusEffects.new()
	_check(_approx(fx.get_damage_taken_multiplier(), 1.0), "Default damage_taken multiplier is 1.0")
	_check(_approx(fx.get_sight_range_multiplier(), 1.0), "Default sight_range multiplier is 1.0")

	fx.stack(StatusEffects.BRITTLE, 1.0)
	_check(_approx(fx.get_damage_taken_multiplier(), 1.5), "Full brittle multiplies damage taken by 1.5x")
	fx.reset()
	fx.stack(StatusEffects.BRITTLE, 0.5)
	_check(_approx(fx.get_damage_taken_multiplier(), 1.25), "Half brittle multiplies damage taken by 1.25x")

	fx.reset()
	fx.stack(StatusEffects.ARMOR, 1.0)
	_check(_approx(fx.get_damage_taken_multiplier(), 0.6), "Full armor multiplies damage taken by 0.6x")
	fx.reset()
	fx.stack(StatusEffects.ARMOR, 0.5)
	_check(_approx(fx.get_damage_taken_multiplier(), 0.8), "Half armor multiplies damage taken by 0.8x")

	fx.reset()
	fx.stack(StatusEffects.BRITTLE, 1.0)
	fx.stack(StatusEffects.ARMOR, 1.0)
	_check(_approx(fx.get_damage_taken_multiplier(), 0.9), "Full brittle + full armor coexist multiplicatively (0.90x)")

	fx.reset()
	fx.stack(StatusEffects.BLIND, 1.0)
	_check(_approx(fx.get_sight_range_multiplier(), 0.55), "Full blind reduces monster sight range to 0.55x")

	fx.reset()
	fx.stack(StatusEffects.GRAVITY, 1.0)
	_check(fx.get_movement_multiplier() < 0.7, "Full gravity slows movement (< 0.7x)")
	_check(fx.get_jump_vertical_multiplier() < 0.6, "Full gravity weighs down jump (< 0.6x)")

	_check(InteractionResolver.OPERATION_PROPERTIES.has(InteractionResolver.HOMING), "homing is registered in OPERATION_PROPERTIES")
	_check(InteractionResolver.INSTANT_PROPERTIES.has(InteractionResolver.GUST), "gust is registered in INSTANT_PROPERTIES")
	var stripped := InteractionResolver.actor_effects({"homing": 1.0, "gust": 1.0, "brittle": 0.8})
	_check(not stripped.has("homing"), "homing is stripped from actor_effects")
	_check(stripped.has("gust") and stripped.has("brittle"), "gust and brittle remain in actor_effects")


func _test_items_and_icons() -> void:
	for id in [
		"test_liquid_gust",
		"test_liquid_brittle",
		"test_liquid_armor",
		"test_liquid_blind",
		"test_liquid_gravity",
		"test_liquid_homing",
	]:
		var def := ItemDatabase.get_item(id)
		_check(def != null and def.is_liquid, "ItemDatabase registers test liquid: " + id)

	var entries := ItemInstance.describe_component_entries({"gust": 1.0, "homing": 0.5, "brittle": 0.8, "armor": 0.6, "blind": 0.4, "gravity": 0.7})
	_check(entries.size() == 6, "describe_component_entries reports all 6 new properties (got %d)" % entries.size())

	var descs := ItemInstance.describe_dose_effects({"gust": 1.0, "homing": 1.0, "brittle": 1.0, "armor": 1.0, "blind": 1.0, "gravity": 1.0})
	_check(descs.size() >= 6, "describe_dose_effects describes all 6 new properties (got %d)" % descs.size())

	for icon_id in ["buff_brittle", "buff_armor", "buff_blind", "buff_gravity"]:
		var tex := PixelIcons.get_icon(icon_id)
		_check(tex != null and tex.get_width() > 0, "PixelIcons provides icon: " + icon_id)


func _test_slime_stats_damage_and_encumbrance() -> void:
	var stats := SlimeStats.new()
	var base_mass := stats.mass
	stats.effects.stack(StatusEffects.BRITTLE, 1.0)
	stats.apply_damage(10.0, true, "测试")
	_check(_approx(base_mass - stats.mass, 15.0), "SlimeStats full brittle scales 10 dmg -> 15 dmg")

	stats.reset()
	base_mass = stats.mass
	stats.effects.stack(StatusEffects.ARMOR, 1.0)
	stats.apply_damage(10.0, true, "测试")
	_check(_approx(base_mass - stats.mass, 6.0), "SlimeStats full armor scales 10 dmg -> 6 dmg")

	stats.reset()
	var normal_move := stats.get_total_move_mult(0.0)
	var normal_jump := stats.get_jump_v_mult(0.0)
	stats.effects.stack(StatusEffects.GRAVITY, 1.0)
	_check(stats.get_total_move_mult(0.0) < normal_move * 0.75, "SlimeStats gravity reduces move speed")
	_check(stats.get_jump_v_mult(0.0) < normal_jump * 0.65, "SlimeStats gravity reduces vertical jump")
	stats.free()


func _test_blind_vignette_overlay() -> void:
	var overlay := BlindVignetteOverlay.new()
	root.add_child(overlay)
	overlay.set_blind_strength(0.0, 0.0)
	_check(not overlay.visible, "BlindVignetteOverlay hidden when strength is 0")
	overlay.set_blind_strength(0.8, 0.0)
	_check(overlay.visible, "BlindVignetteOverlay visible when strength > 0")
	var mat := overlay.material as ShaderMaterial
	_check(mat != null and _approx(float(mat.get_shader_parameter("intensity")), 0.8), "BlindVignetteOverlay updates shader intensity")
	overlay.queue_free()


func _test_training_dummy_damage_multipliers() -> void:
	var dummy := TrainingDummy.new()
	var pad1 := Node3D.new()
	pad1.name = "Padding"
	dummy.add_child(pad1)
	root.add_child(dummy)
	InteractionResolver.resolve(dummy, {"brittle": 1.0, InteractionResolver.DAMAGE_STRENGTH: 0.5}, {"direct": true})
	var expected_base := InteractionResolver.damage_points(0.5)
	_check(_approx(dummy.last_damage, expected_base * 1.5, 0.05), "TrainingDummy applies brittle 1.5x damage multiplier")

	var dummy2 := TrainingDummy.new()
	var pad2 := Node3D.new()
	pad2.name = "Padding"
	dummy2.add_child(pad2)
	root.add_child(dummy2)
	InteractionResolver.resolve(dummy2, {"armor": 1.0, InteractionResolver.DAMAGE_STRENGTH: 0.5}, {"direct": true})
	_check(_approx(dummy2.last_damage, expected_base * 0.6, 0.05), "TrainingDummy applies armor 0.6x damage multiplier")
	dummy.queue_free()
	dummy2.queue_free()


func _test_gust_gravity_homing_forces() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var enemy := _MockEnemy.new(Vector3(0.0, 0.5, -3.0))
	enemy.add_to_group("enemies")
	holder.add_child(enemy)

	var player := _MockPlayer.new(Vector3(0.0, 0.5, 2.0))
	holder.add_child(player)

	# Directional gust
	var pushed := AlchemicalForces.apply_gust_impulse(enemy, Vector3.FORWARD, 1.0, false)
	_check(pushed and enemy.knockbacks.size() == 1 and enemy.knockbacks[0].z < -3.0, "Gust impulse knocks enemy along cast direction")

	# 360 vial gust burst: stronger on enemy, lighter on player
	enemy.knockbacks.clear()
	player.knockbacks.clear()
	var count := AlchemicalForces.apply_gust_burst(self, Vector3(0.0, 0.5, 0.0), 6.0, 1.0, null, true)
	_check(count >= 2, "Gust vial burst hits both nearby enemy and player (count=%d)" % count)
	_check(enemy.knockbacks.size() == 1 and player.knockbacks.size() == 1, "Both enemy and player received vial burst knockback")
	_check(player.knockbacks[0].length() < enemy.knockbacks[0].length(), "Vial gust push on player is lighter than on enemy")

	# Gravity pull routes through apply_knockback and scales above 2.0
	enemy.velocity = Vector3.ZERO
	enemy.knockbacks.clear()
	enemy.global_position = Vector3(4.0, 0.5, 0.0)
	var pulled_weak := AlchemicalForces.pull_nearby(self, Vector3(0.0, 0.5, 0.0), 6.0, 0.85, 0.1, player, false)
	var weak_mag := enemy.knockbacks[0].length() if enemy.knockbacks.size() == 1 else 0.0
	enemy.knockbacks.clear()
	var pulled_strong := AlchemicalForces.pull_nearby(self, Vector3(0.0, 0.5, 0.0), 6.0, 2.4, 0.1, player, false)
	var strong_mag := enemy.knockbacks[0].length() if enemy.knockbacks.size() == 1 else 0.0
	_check(pulled_weak >= 1 and pulled_strong >= 1 and enemy.velocity.x < -0.1, "Gravity pull_nearby routes through apply_knockback and pulls enemy inward")
	_check(strong_mag > weak_mag * 2.0, "Gravity well pull (2.4) is much stronger than aura pull (0.85) (%.2f vs %.2f)" % [strong_mag, weak_mag])

	# Player gravity pull keeps dv.y == 0 (no false airborne)
	player.knockbacks.clear()
	player.global_position = Vector3(3.0, 0.5, 0.0)
	AlchemicalForces.pull_nearby(self, Vector3(0.0, 3.0, 0.0), 6.0, 2.0, 0.1, null, true)
	_check(player.knockbacks.size() == 1 and _approx(player.knockbacks[0].y, 0.0, 0.001), "Gravity pull on player keeps vertical impulse at 0 (no false airborne)")

	# Gravity well spawn (2.2s)
	var well := AlchemicalForces.spawn_gravity_well(holder, Vector3(0.0, 0.5, 0.0), 5.0, 2.4, 2.2)
	_check(well != null and well.is_inside_tree(), "spawn_gravity_well creates active gravity well node")

	# Homing steering, range cutoff, 1st-order strength scaling, extension range, & excluded_targets (pierce)
	enemy.global_position = Vector3(4.0, 0.5, -8.0)
	var enemy2 := _MockEnemy.new(Vector3(-4.0, 0.5, -8.0))
	enemy2.add_to_group("enemies")
	holder.add_child(enemy2)
	var initial_dir := Vector3(0.0, 0.0, -1.0)
	var steered_weak := AlchemicalForces.steer_homing_direction(self, Vector3(0.0, 0.5, 0.0), initial_dir, 0.25, 0.1, player, 18.0)
	var steered_strong := AlchemicalForces.steer_homing_direction(self, Vector3(0.0, 0.5, 0.0), initial_dir, 1.0, 0.1, player, 18.0)
	_check(steered_strong.x > 0.05 and _approx(steered_strong.length(), 1.0, 0.01), "Homing steers projectile direction toward hostile enemy")
	_check(steered_strong.x > steered_weak.x * 2.0, "Stronger homing_strength turns noticeably faster (1st-order system: %.3f vs %.3f)" % [steered_strong.x, steered_weak.x])
	var steered_after_pierce := AlchemicalForces.steer_homing_direction(self, Vector3(0.0, 0.5, 0.0), initial_dir, 1.0, 0.1, player, 18.0, {enemy: true})
	_check(steered_after_pierce.x < -0.05, "Piercing homing skips already-hit enemy and steers toward next target")

	# Out-of-range target is NOT tracked until extension expands homing_range
	enemy.global_position = Vector3(3.0, 0.5, -14.0)
	enemy2.global_position = Vector3(0.0, 0.5, 50.0)
	var base_range := AlchemicalForces.homing_range(1.0)
	var ext_range := AlchemicalForces.homing_range(2.0)
	var steered_out := AlchemicalForces.steer_homing_direction(self, Vector3(0.0, 0.5, 0.0), initial_dir, 1.0, 0.1, player, base_range)
	var steered_ext := AlchemicalForces.steer_homing_direction(self, Vector3(0.0, 0.5, 0.0), initial_dir, 1.0, 0.1, player, ext_range)
	_check(steered_out.distance_to(initial_dir) < 0.0001, "Homing does NOT steer toward target outside max_range (%.1fm)" % base_range)
	_check(steered_ext.x > 0.02, "Extension expands homing_range (%.1fm -> %.1fm) to track farther targets" % [base_range, ext_range])

	# Dose scaling helpers for wand & vial
	_check(AlchemicalForces.wand_dose_scale(0.05) < AlchemicalForces.wand_dose_scale(0.10) and AlchemicalForces.wand_dose_scale(0.10) < AlchemicalForces.wand_dose_scale(0.20), "Wand dose scaling increases monotonically with consumed dose")
	_check(AlchemicalForces.vial_dose_scale(0.3) < AlchemicalForces.vial_dose_scale(1.5) and AlchemicalForces.vial_dose_scale(1.5) < AlchemicalForces.vial_dose_scale(3.0), "Vial dose scaling increases monotonically with bottle units")

	holder.queue_free()


func _test_wand_spray_sustained_multitick() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var caster := _MockCaster.new()
	caster.position = Vector3.ZERO
	caster.aim_dir = Vector3.FORWARD
	holder.add_child(caster)

	var enemy := _MockEnemy.new(Vector3(0.0, 0.5, -3.0))
	enemy.add_to_group("enemies")
	holder.add_child(enemy)

	var sample := {"magic_glycerin": 1.0}
	var expected_profile := WandBolt.cast_profile(sample, false, {}, {})
	var expected_total_dmg := float(expected_profile.effects.get(InteractionResolver.DAMAGE_STRENGTH, 0.0))

	var spray := WandSpray.new()
	holder.add_child(spray)
	spray.launch(caster, sample, Vector3(0.0, 0.45, 0.0), Vector3.FORWARD, 5.0, false, {}, {})

	_check(enemy.hits.size() == 1, "WandSpray fires tick 0 immediately on launch")

	# Simulate 1.5s of physics frames so all 8 ticks complete
	for _i in range(90):
		if is_instance_valid(spray) and not spray.is_queued_for_deletion():
			spray._physics_process(1.0 / 60.0)

	_check(enemy.hits.size() == WandSpray.SPRAY_TICK_COUNT, "WandSpray delivers all %d ticks over 1.4s (got %d)" % [WandSpray.SPRAY_TICK_COUNT, enemy.hits.size()])
	var summed_dmg := 0.0
	for h in enemy.hits:
		summed_dmg += float(h.effects.get(InteractionResolver.DAMAGE_STRENGTH, 0.0))
	var expected_all_hit_dmg := expected_total_dmg * float(WandSpray.SPRAY_TICK_COUNT) * WandSpray.SPRAY_TICK_EFFECT_SCALE
	_check(_approx(summed_dmg, expected_all_hit_dmg, 0.02), "WandSpray total damage across 8 ticks equals 200%% (8 x 1/4) damage (got %.3f vs %.3f)" % [summed_dmg, expected_all_hit_dmg])
	_check(enemy.hits[0].context.has("hit_from"), "WandSpray passes hit_from in interaction context")

	# Test caster-following rotation
	var enemy_right := _MockEnemy.new(Vector3(3.0, 0.5, 0.0))
	enemy_right.add_to_group("enemies")
	holder.add_child(enemy_right)

	var spray2 := WandSpray.new()
	holder.add_child(spray2)
	caster.aim_dir = Vector3.FORWARD
	spray2.launch(caster, sample, Vector3(0.0, 0.45, 0.0), Vector3.FORWARD, 5.0, false, {}, {})
	_check(enemy_right.hits.is_empty(), "Enemy to the right is not hit while aiming forward")
	caster.aim_dir = Vector3.RIGHT
	for _i in range(20):
		if is_instance_valid(spray2) and not spray2.is_queued_for_deletion():
			spray2._physics_process(1.0 / 60.0)
	_check(enemy_right.hits.size() >= 1, "WandSpray follows caster aim direction to hit enemy on the right")

	# Remote trigger-spawned spray stays at trigger origin (does not snap back to caster)
	var remote_spray := WandSpray.new()
	holder.add_child(remote_spray)
	remote_spray.launch(caster, sample, Vector3(12.0, 0.45, 0.0), Vector3.FORWARD, 5.0, false, {}, {})
	remote_spray._physics_process(0.1)
	_check(remote_spray.global_position.distance_to(Vector3(12.0, 0.45, 0.0)) < 0.01, "Remote trigger-spawned WandSpray stays at trigger position")

	holder.queue_free()


func _test_wand_nova_and_jet_adaptations() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var caster := _MockCaster.new()
	caster.position = Vector3.ZERO
	holder.add_child(caster)

	# Pure armor WandNova self-applies armor at 0.65x
	var nova_armor := WandNova.new()
	holder.add_child(nova_armor)
	nova_armor.launch(caster, {"test_liquid_armor": 1.0}, Vector3(0.0, 0.45, 0.0), Vector3.FORWARD, 5.0, false, {}, {})
	_check(caster.received.size() == 1 and _approx(float(caster.received[0].get("armor", 0.0)), 0.65, 0.02), "Pure armor WandNova self-applies armor to caster at 0.65x")

	# Gravity WandNova pulls nearby enemy inward during expansion
	var enemy := _MockEnemy.new(Vector3(2.8, 0.5, 0.0))
	enemy.gravity_motion = AlchemicalForces.GravityMotion.new()
	enemy.add_to_group("enemies")
	holder.add_child(enemy)
	var nova_grav := WandNova.new()
	holder.add_child(nova_grav)
	nova_grav.launch(caster, {"test_liquid_gravity": 1.0}, Vector3(0.0, 0.45, 0.0), Vector3.FORWARD, 5.0, false, {}, {})
	nova_grav._physics_process(0.1)
	_check(enemy.gravity_motion.take().x < -0.1 and enemy.knockbacks.is_empty(), "Gravity WandNova pulls nearby enemy inward without knockback during expansion")

	# Gravity WandJet pulls nearby enemy toward beam/impact
	enemy.knockbacks.clear()
	enemy.global_position = Vector3(1.8, 0.5, -5.0)
	var jet_grav := WandJet.new()
	holder.add_child(jet_grav)
	jet_grav.launch(caster, {"test_liquid_gravity": 0.15}, Vector3(0.0, 0.45, 0.0), Vector3.FORWARD, 10.0, false, {}, {})
	_check(enemy.gravity_motion.take().x < -0.1, "Gravity WandJet pulls nearby enemy toward beam/impact")

	# WandJet gust scales with consumed dose (0.05u vs 0.20u)
	enemy.global_position = Vector3(0.0, 0.45, -4.0)
	enemy.knockbacks.clear()
	var jet_gust_low := WandJet.new()
	holder.add_child(jet_gust_low)
	jet_gust_low.launch(caster, {"test_liquid_gust": 0.05}, Vector3(0.0, 0.45, 0.0), Vector3.FORWARD, 10.0, false, {}, {})
	var low_kb := enemy.knockbacks[0].length() if enemy.knockbacks.size() >= 1 else 0.0
	enemy.knockbacks.clear()
	var jet_gust_high := WandJet.new()
	holder.add_child(jet_gust_high)
	jet_gust_high.launch(caster, {"test_liquid_gust": 0.20}, Vector3(0.0, 0.45, 0.0), Vector3.FORWARD, 10.0, false, {}, {})
	var high_kb := enemy.knockbacks[0].length() if enemy.knockbacks.size() >= 1 else 0.0
	_check(high_kb > low_kb * 1.8, "WandJet gust scales with consumed dose (0.20u=%.2f vs 0.05u=%.2f)" % [high_kb, low_kb])

	# Homing WandJet curves like a fast bullet to hit off-axis enemy within homing_range
	enemy.hits.clear()
	enemy.global_position = Vector3(2.2, 0.45, -7.0)
	var jet_homing := WandJet.new()
	holder.add_child(jet_homing)
	jet_homing.launch(caster, {"test_liquid_homing": 0.15, "test_liquid_brittle": 0.15}, Vector3(0.0, 0.45, 0.0), Vector3.FORWARD, 10.0, false, {}, {})
	_check(jet_homing.last_beam_points.size() > 2, "Homing WandJet generates curved multi-point laser path (%d pts)" % jet_homing.last_beam_points.size())
	_check(enemy.hits.size() == 1, "Homing WandJet curves to hit off-axis enemy inside homing_range")
	var beam := holder.get_children().filter(func(n): return n is LiquidVfx._BeamFadeNode).back() as LiquidVfx._BeamFadeNode
	var core := beam.get_child(0) as MeshInstance3D
	var glow := beam.get_child(1) as MeshInstance3D
	var start_core := core.global_transform
	var start_glow := glow.global_transform
	var material := core.get_active_material(0) as StandardMaterial3D
	var alpha := material.albedo_color.a
	beam._process(0.15)
	_check(core.global_transform == start_core and glow.global_transform == start_glow and material.albedo_color.a > 0 and material.albedo_color.a < alpha, "Homing jet fades in place without pulling the core or glow toward the caster")
	beam._process(0.10)
	_check(not core.visible and not glow.visible, "Homing jet disappears at the end of the fade")

	holder.queue_free()


func _test_giant_beetle_blind_sight_and_panic() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var beetle := GiantBeetle.new()
	beetle.position = Vector3.ZERO
	holder.add_child(beetle)

	# Full blind reduces effective sight range
	beetle.effects.stack(StatusEffects.BLIND, 1.0)
	_check(_approx(beetle.effects.get_sight_range_multiplier(), 0.55), "GiantBeetle blind reduces sight_range multiplier to 0.55x")

	# Attack from far outside sight range (25m away) -> must trigger 5s panic/patrol timer
	InteractionResolver.resolve(
		beetle,
		{InteractionResolver.DAMAGE_STRENGTH: 0.2},
		{"direct": true, "source": "法杖射弹", "hit_from": Vector3(25.0, 0.5, 0.0)}
	)
	_check(beetle._blind_panic_timer >= 4.5, "GiantBeetle enters ~5s panic/patrol when hit from outside sight range (timer=%.2f)" % beetle._blind_panic_timer)

	holder.queue_free()


func _test_shock_and_paralyze() -> void:
	# 1. ItemDatabase, component/dose descriptions, icon, actor_effects
	var shock_def := ItemDatabase.get_item("test_liquid_shock")
	_check(shock_def != null and shock_def.is_liquid and _approx(float(shock_def.effects.get("shock", 0.0)), 1.0), "ItemDatabase registers test_liquid_shock with shock=1.0")

	var comp_entries := ItemInstance.describe_component_entries({"shock": 1.0})
	_check(comp_entries.size() == 1 and String(comp_entries[0].get("label", "")) == "电击", "describe_component_entries labels shock as 电击")
	var dose_descs := ItemInstance.describe_dose_effects({"shock": 1.0})
	_check(dose_descs.size() == 1 and dose_descs[0].contains("麻痹"), "describe_dose_effects describes shock applying 麻痹")

	var icon := PixelIcons.get_icon("buff_paralyze")
	_check(icon != null and icon.get_width() > 0, "PixelIcons provides buff_paralyze icon")

	var actor_eff := InteractionResolver.actor_effects({"shock": 0.8, "homing": 1.0})
	_check(actor_eff.has("shock") and not actor_eff.has("homing"), "shock remains in actor_effects while homing is stripped")

	# 2. ActorStatusEffects: shock -> paralyze, 1.0s linear decay, 0x movement/jump while active
	var fx := StatusEffects.new()
	var applied := fx.apply_properties({"shock": 1.0})
	_check(_approx(float(applied.get(StatusEffects.PARALYZE, 0.0)), 1.0), "apply_properties(shock=1.0) stacks paralyze=1.0")
	_check(fx.is_paralyzed(), "is_paralyzed() is true at strength 1.0")
	_check(_approx(fx.get_seconds_remaining(StatusEffects.PARALYZE), 1.0), "Full paralyze remaining duration is 1.0s")
	_check(_approx(fx.get_movement_multiplier(), 0.0), "Paralyzed movement multiplier is 0.0")
	_check(_approx(fx.get_jump_horizontal_multiplier(), 0.0) and _approx(fx.get_jump_vertical_multiplier(), 0.0), "Paralyzed jump multipliers are 0.0")
	_check(fx.describe().contains("麻痹"), "ActorStatusEffects.describe() includes 麻痹")

	fx.tick(0.5)
	_check(_approx(fx.get_strength(StatusEffects.PARALYZE), 0.5) and fx.is_paralyzed(), "After 0.5s paralyze decays to 0.5 and remains active")
	_check(_approx(fx.get_movement_multiplier(), 0.0), "Paralyzed movement multiplier remains 0.0 at 50% strength")
	fx.tick(0.5)
	_check(_approx(fx.get_strength(StatusEffects.PARALYZE), 0.0) and not fx.is_paralyzed(), "After 1.0s total paralyze fully expires")
	_check(_approx(fx.get_movement_multiplier(), 1.0), "Movement multiplier returns to 1.0 after paralyze expires")

	# 3. TrainingDummy receives shock -> paralyze via InteractionResolver
	var holder := Node3D.new()
	root.add_child(holder)
	var dummy := TrainingDummy.new()
	var pad := Node3D.new()
	pad.name = "Padding"
	dummy.add_child(pad)
	holder.add_child(dummy)
	InteractionResolver.apply_sample(dummy, {"test_liquid_shock": 1.0}, 1.0, {"direct": true})
	_check(dummy.effects.is_paralyzed() and dummy.effects.describe().contains("麻痹"), "TrainingDummy displays 麻痹 when hit by shock")

	# 4. Creature immobilization (GiantBeetle)
	var beetle := GiantBeetle.new()
	beetle.position = Vector3.ZERO
	holder.add_child(beetle)
	beetle.setup()
	InteractionResolver.apply_sample(beetle, {"test_liquid_shock": 1.0}, 1.0, {"direct": true})
	_check(beetle.effects.is_paralyzed(), "GiantBeetle is paralyzed by test_liquid_shock")
	beetle.velocity = Vector3(5.0, 0.0, 0.0)
	beetle._physics_process(0.1)
	_check(_approx(beetle.velocity.x, 0.0) and _approx(beetle.velocity.z, 0.0), "Paralyzed GiantBeetle zeroes horizontal velocity in _physics_process")
	beetle.tick_status_effects(1.0)
	_check(not beetle.effects.is_paralyzed(), "GiantBeetle recovers from paralyze after 1.0s")

	# 5. Player immobilization + knockback preservation
	var stats := SlimeStats.new()
	holder.add_child(stats)
	var player := PlayerController.new()
	player.slime_stats = stats
	holder.add_child(player)
	InteractionResolver.apply_sample(player, {"test_liquid_shock": 1.0}, 1.0, {"direct": true})
	_check(player.is_paralyzed(), "Player is paralyzed by test_liquid_shock")
	player.command_move_to(Vector3(10.0, 0.0, 0.0))
	_check(player.state == PlayerController.MoveState.IDLE, "Paralyzed player rejects command_move_to")
	player.handle_space_pressed(Vector3(5.0, 0.0, 0.0))
	_check(player.state == PlayerController.MoveState.IDLE, "Paralyzed player rejects jump charge")
	stats.tick(1.0)
	_check(not player.is_paralyzed(), "Player recovers from paralyze after 1.0s")

	holder.queue_free()
