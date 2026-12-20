extends SceneTree

const Combustion := preload("res://scripts/interaction/combustion.gd")
const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")
const Patroller := preload("res://scripts/world/ancient_patroller.gd")

var _failed := false

func _check(ok: bool) -> void:
	if not ok:
		_failed = true
		print_stack()

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	ItemDatabase.ensure_init()
	_test_shared_state()
	_test_adhesion()
	_test_player_multipliers()
	_test_weighted_vitality()
	_test_combustion()
	await _test_patrol_movement()
	print("Actor status effects failed" if _failed else "Actor status effects passed")
	quit(1 if _failed else 0)

func _test_shared_state() -> void:
	var effects := StatusEffects.new()
	_check(effects.define_state("custom", 4.0, 2.0, {"tool_speed": 3.0, StatusEffects.MOVEMENT: 0.5}))
	_check(not effects.define_state("broken", 4.0, 1.0, {"tool_speed": INF}))
	_check(is_equal_approx(effects.stack("custom", 3.0), 2.0))
	_check(is_zero_approx(effects.stack("unknown", 1.0)))
	effects.tick(1.0)
	_check(is_equal_approx(effects.get_strength("custom"), 1.5))
	_check(is_equal_approx(effects.modifier_multiplier("tool_speed"), 2.5))
	_check(is_equal_approx(effects.get_movement_multiplier(), 0.625))
	effects.stack("agility", 0.5)
	_check(is_equal_approx(effects.get_movement_multiplier(), 0.625 * 1.35))
	_check(is_equal_approx(effects.modifier_multiplier("unrelated"), 1.0))
	effects.set_wet_contact(true)
	effects.tick(GameConfig.WET_DECAY_SECONDS)
	_check(is_equal_approx(effects.get_strength("wet"), 1.0))
	effects.set_wet_contact(false)
	effects.tick(GameConfig.WET_DECAY_SECONDS * 0.25)
	_check(is_equal_approx(effects.get_strength("wet"), 0.75))
	effects.set_wet_contact(true)
	_check(is_equal_approx(effects.get_strength("wet"), 1.0))
	effects.reset()
	effects.tick(0.1)
	_check(is_zero_approx(effects.get_strength("wet")))

func _test_adhesion() -> void:
	var effects := StatusEffects.new()
	_check(not effects.define_state("extension", 10.0))
	_check(effects.define_state("other", 20.0))
	_check(is_equal_approx(effects.stack(StatusEffects.AGILITY, 0.35), 0.35))
	_check(is_equal_approx(effects.get_effective_jump_ability(), 11.0 / 24.0))
	effects.stack(StatusEffects.ADHESION, 1.0)
	effects.stack("other", 1.0)
	effects.queue_recovery(1.0)
	_check(effects.get_effective_jump_ability() < 11.0 / 24.0)
	_check(is_equal_approx(effects.get_movement_multiplier(), lerpf(1.0, GameConfig.AGILITY_MOVE_MULT, 11.0 / 24.0) * StatusEffects.ADHESION_MOBILITY_MULT))
	_check(is_equal_approx(effects.get_seconds_remaining(StatusEffects.ADHESION), 20.0))
	_check(is_equal_approx(effects.get_seconds_remaining("other"), 25.0))
	_check(is_equal_approx(effects.advance_recovery(10.0), 6.25 * GameConfig.RECOVERY_FRACTION_PER_SECOND))
	effects.tick(10.0)
	_check(is_equal_approx(effects.get_strength(StatusEffects.ADHESION), 0.5))
	_check(is_equal_approx(effects.get_strength("other"), 0.6875))
	effects.tick(15.0)
	_check(is_zero_approx(effects.get_strength(StatusEffects.ADHESION)))
	_check(is_zero_approx(effects.get_strength("other")))
	var launch := Vector3(6.0, 8.0, 0.0)
	_check(PlayerController.mass_scaled_impact_velocity(launch, GameConfig.SLIME_INITIAL_MASS) == launch)
	_check(PlayerController.mass_scaled_impact_velocity(launch, 2.0 * GameConfig.SLIME_INITIAL_MASS) == launch * 0.5)

func _test_player_multipliers() -> void:
	var stats := SlimeStats.new()
	_check(stats.effects.define_state("custom", 4.0))
	var mass := stats.mass
	var custom: Dictionary = InteractionResolver.resolve(stats, {"custom": 0.55}, {})
	_check(is_equal_approx(float(custom.custom), 0.55) and stats.mass == mass)
	var carry := stats.get_max_carry_mass() * 0.8
	var movement := stats.get_total_move_mult(carry)
	var horizontal := stats.get_jump_h_mult(carry)
	var vertical := stats.get_jump_v_mult(carry)
	InteractionResolver.consume_sample(stats, {"mat_moss": 2.0, "potion_jump": 0.5})
	_check(is_equal_approx(stats.effects.get_strength("agility"), 0.5))
	_check(is_equal_approx(stats.effects.get_movement_multiplier(), 1.35))
	_check(is_equal_approx(stats.effects.get_jump_horizontal_multiplier(), 1.35))
	_check(is_equal_approx(stats.effects.get_jump_vertical_multiplier(), 1.175))
	_check(is_equal_approx(stats.effects.get_seconds_remaining("agility"), 150.0))
	_check(is_equal_approx(stats.get_total_move_mult(carry), movement * lerpf(1.0, GameConfig.AGILITY_MOVE_MULT, 7.0 / 12.0)))
	_check(is_equal_approx(stats.get_jump_h_mult(carry), horizontal * lerpf(1.0, GameConfig.AGILITY_JUMP_H_MULT, 7.0 / 12.0)))
	_check(is_equal_approx(stats.get_jump_v_mult(carry), vertical * lerpf(1.0, GameConfig.AGILITY_JUMP_V_MULT, 7.0 / 12.0)))
	stats.tick(GameConfig.AGILITY_DECAY_SECONDS * 0.25)
	_check(is_equal_approx(stats.effects.get_strength("agility"), 0.25))
	InteractionResolver.consume_sample(stats, {"potion_jump": 1.0})
	_check(is_equal_approx(stats.effects.get_strength("agility"), 0.75))
	stats.reset()
	_check(is_zero_approx(stats.effects.get_strength("agility")))
	stats.free()

func _test_weighted_vitality() -> void:
	var stats := SlimeStats.new()
	stats.mass = 80.0
	var mixture := {"bubble_water": 0.5, "gel_paste": 0.25, "potion_jump": 0.25}
	var copy := mixture.duplicate()
	var result := InteractionResolver.apply_sample(stats, mixture, 0.5)
	_check(mixture == copy)
	_check(is_equal_approx(result.heal_fraction, 1.5) and is_equal_approx(result.damage_strength, 8.75))
	_check(is_equal_approx(result.wet, 0.125) and is_equal_approx(result.agility, 0.0625) and is_equal_approx(result.adhesion, 0.05))
	_check(is_equal_approx(stats.mass, 71.25))
	stats.effects.reset()
	stats.effects.queue_recovery(0.015)
	stats.mass = 77.5
	stats.tick(0.25)
	_check(is_equal_approx(stats.mass, 78.0))
	_check(is_equal_approx(stats.effects.get_strength(SlimeStats.StatusEffects.RECOVERY), 0.01))
	var healing: Dictionary = InteractionResolver.resolve(stats, {"heal_fraction": 1.25})
	_check(is_equal_approx(healing.heal_fraction, GameConfig.SLIME_INITIAL_MASS * 1.25))
	var fixed: Dictionary = InteractionResolver.resolve(stats, {"heal": 24.0})
	_check(is_equal_approx(fixed.heal, 24.0))
	_check(is_equal_approx(stats.effects.get_strength(SlimeStats.StatusEffects.RECOVERY), 1.5))
	var single_tick := SlimeStats.new()
	single_tick.mass = 78.0
	InteractionResolver.resolve(single_tick, {"heal": 150.0})
	single_tick.tick(76.0)
	for i in 4560:
		stats.tick(1.0 / 60.0)
	_check(is_equal_approx(stats.mass, 228.0) and is_equal_approx(stats.mass, single_tick.mass))
	_check(is_zero_approx(stats.effects.get_strength(SlimeStats.StatusEffects.RECOVERY)))
	single_tick.free()
	var restoration: Dictionary = InteractionResolver.resolve(stats, {"heal": -10.0})
	_check(is_equal_approx(restoration.heal, -10.0))
	var fractional_loss: Dictionary = InteractionResolver.resolve(stats, {"heal_fraction": -0.25})
	_check(is_equal_approx(fractional_loss.heal_fraction, -GameConfig.SLIME_INITIAL_MASS * 0.25))
	_check(InteractionResolver.apply_sample(stats, mixture, 0.0).is_empty())
	_check(InteractionResolver.apply_sample(stats, mixture, -1.0).is_empty())
	for starting_mass in [40.0, 200.0]:
		stats.mass = starting_mass
		var exact := InteractionResolver.apply_sample(stats, {"bubble_water": 1.0})
		_check(is_equal_approx(exact.damage_strength, 35.0) and is_equal_approx(stats.mass, starting_mass - 35.0))
	_check(InteractionResolver.apply_damage_points(stats, -12.0).is_empty())
	stats.mass = 290.0
	var strong := InteractionResolver.apply_sample(stats, {"bubble_water": 1.0}, 6.0)
	_check(is_equal_approx(strong.damage_strength, 210.0) and is_equal_approx(stats.mass, 80.0))
	InteractionResolver.resolve(stats, {"heal": 30.0})
	var lethal := InteractionResolver.apply_damage_points(stats, 120.0)
	stats.tick(20.0)
	_check(is_equal_approx(lethal.damage_strength, 80.0) and stats.is_dead and is_zero_approx(stats.mass))
	stats.reset()
	_check(is_zero_approx(stats.effects.get_strength(SlimeStats.StatusEffects.RECOVERY)))
	stats.free()

func _test_combustion() -> void:
	var sample := {"magic_glycerin": 0.5, "potion_jump": 0.5}
	var profile := Combustion.profile(sample, 2.5, InteractionResolver.dose_effects(sample, {}))
	_check(profile.explosive and is_equal_approx(profile.radius, 2.5))
	sample.potion_jump = 0.51
	profile = Combustion.profile(sample, 2.5, InteractionResolver.dose_effects(sample, {}))
	_check(not profile.explosive and not profile.burning and is_equal_approx(profile.radius, 2.5))
	profile = Combustion.profile({"magic_glycerin": 1.0}, 2.5, {"burning": 0.5, "damage_strength": 0.2})
	_check(not profile.explosive and profile.burning and is_equal_approx(profile.radius, 2.5))
	var stats := SlimeStats.new()
	InteractionResolver.apply_sample(stats, {"magic_glycerin": 0.25, "potion_jump": 0.75})
	_check(is_equal_approx(stats.effects.get_strength(StatusEffects.BURNING), 0.25))
	stats.reset()
	stats.effects.stack(StatusEffects.BURNING, 1.0)
	var before := stats.mass
	stats.tick(1.0)
	_check(stats.mass < before and stats.effects.get_strength(StatusEffects.BURNING) > 0.0)
	stats.effects.set_wet_contact(true)
	before = stats.mass
	stats.tick(0.1)
	_check(stats.effects.get_strength(StatusEffects.BURNING) == 0.0 and before - stats.mass < 0.2)
	stats.free()

func _test_patrol_movement() -> void:
	var level := Node3D.new()
	root.add_child(level)
	var floor_body := StaticBody3D.new()
	floor_body.position.y = -0.5
	var collider := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(50.0, 1.0, 50.0)
	collider.shape = shape
	floor_body.add_child(collider)
	level.add_child(floor_body)
	var patrol := Patroller.new()
	level.add_child(patrol)
	patrol.setup()
	patrol.set_physics_process(false)
	await physics_frame

	_check(patrol.effects.define_state("custom", 4.0))
	var custom: Dictionary = InteractionResolver.resolve(patrol, {"custom": 0.5}, {})
	_check(is_equal_approx(float(custom.custom), 0.5) and patrol.hp == Patroller.MAX_HP)
	_check(InteractionResolver.resolve(patrol, {"arbitrary": 99.0}, {}) == null)
	_check(patrol.apply_interaction({"arbitrary": 99.0}, {}).is_empty())
	_check(patrol.hp == Patroller.MAX_HP)
	patrol._enter(Patroller.Mode.ALIGN)
	var damage: Dictionary = InteractionResolver.resolve(patrol, {"impact": 0.5}, {})
	_check(damage.damaged and patrol.hp < Patroller.MAX_HP)
	var hit := InteractionResolver.apply_sample(patrol, {"bubble_water": 0.5}, 0.5)
	_check(is_equal_approx(hit.wet, 0.125) and is_equal_approx(hit.damage_strength, 8.75) and is_equal_approx(hit.adhesion, 0.05))
	var before_heal := patrol.hp
	var healed: Variant = InteractionResolver.resolve(patrol, {"heal_fraction": 1.4})
	_check(is_equal_approx(healed.heal_fraction, Patroller.MAX_HP * 1.4) and is_equal_approx(patrol.hp, before_heal))
	InteractionResolver.resolve(patrol, {"purify": 0.75})
	_check(is_equal_approx(patrol.effects.get_strength(StatusEffects.RECOVERY), 0.35))
	_check(is_equal_approx(patrol.effects.get_strength("custom"), 0.125))
	var injured: Dictionary = InteractionResolver.resolve(patrol, {"heal_fraction": -0.3})
	_check(injured.damaged and is_equal_approx(injured.heal_fraction, -0.3 * GameConfig.DAMAGE_POINTS_PER_FULL_STRENGTH))
	patrol.hp = 45.0
	var fixed_hit := InteractionResolver.apply_sample(patrol, {"bubble_water": 1.0})
	_check(is_equal_approx(fixed_hit.damage_strength, 35.0) and is_equal_approx(patrol.hp, 10.0))
	patrol.hp = 20.0
	var healed_gel := InteractionResolver.consume_sample(patrol, {"gel_paste": 0.5})
	_check(is_equal_approx(healed_gel.heal_fraction, Patroller.MAX_HP * 0.06) and is_equal_approx(patrol.hp, 20.0))
	var remaining_hp := patrol.hp
	patrol.effects.reset()

	patrol._set_path(PackedVector3Array([Vector3(8.0, 0.0, 0.0)]))
	patrol._probe_in = 1.0
	var dt := 1.0 / 60.0
	patrol._walk(dt)
	var base_velocity := patrol.velocity.x
	InteractionResolver.consume_sample(patrol, {"potion_jump": 2.0})
	_check(patrol.hp == remaining_hp)
	patrol._walk(dt)
	_check(is_equal_approx(patrol.velocity.x, base_velocity * GameConfig.AGILITY_MOVE_MULT))

	var start := Vector3(0.0, 0.04, 0.0)
	var target := Vector3(4.0, 0.02, 0.0)
	var boosted := _measure_landing(patrol, start, target, dt)
	_check(patrol._slam_height_multiplier == GameConfig.AGILITY_JUMP_V_MULT)
	patrol.tick_status_effects(GameConfig.AGILITY_DECAY_SECONDS)
	var plain := _measure_landing(patrol, start, target, dt)
	_check(patrol._slam_height_multiplier == 1.0)
	_check(boosted.seconds < plain.seconds)
	_check(boosted.position.distance_to(plain.position) < 0.07)
	_check(boosted.position.distance_to(target) < 0.15)
	_check(patrol.effects.define_state("immobilized", 1.0, 1.0, {StatusEffects.JUMP_HORIZONTAL: 0.0}))
	patrol.effects.stack("immobilized", 1.0)
	patrol._slam_target = target
	patrol._launch_slam()
	_check(patrol.mode == Patroller.Mode.STUN)
	var adhered: Dictionary = InteractionResolver.resolve(patrol, {"adhesion": 1.0})
	_check(is_equal_approx(adhered.adhesion, 1.0))
	_check(is_equal_approx(patrol.effects.get_movement_multiplier(), StatusEffects.ADHESION_MOBILITY_MULT))
	_check(is_equal_approx(patrol.effects.get_jump_vertical_multiplier(), StatusEffects.ADHESION_MOBILITY_MULT))
	level.free()

func _measure_landing(patrol: Patroller, start: Vector3, target: Vector3, dt: float) -> Dictionary:
	patrol.global_position = start
	patrol._slam_target = target
	patrol._launch_slam()
	_check(patrol.mode == Patroller.Mode.SLAM_FLIGHT)
	var seconds := 0.0
	while patrol.mode == Patroller.Mode.SLAM_FLIGHT and seconds < 2.0:
		patrol._fly_slam(dt)
		seconds += dt
	_check(patrol.mode == Patroller.Mode.STUN)
	return {"seconds": seconds, "position": patrol.global_position}
