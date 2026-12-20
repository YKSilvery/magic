class_name SlimeStats
extends Node

signal mass_changed(new_mass: float, old_mass: float)
signal direct_damage_taken(amount: float, source: String)
signal died()
signal buffs_changed()

# Relative to fresh water. Cargo sits inside the gel and adds weight to its displacement.
const GEL_RELATIVE_DENSITY := 0.84
const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")
const PASSIVE_DOT_SOURCES: PackedStringArray = ["燃烧", "空间褪色", "空间坍缩", "持续伤害"]
const DIRECT_DAMAGE_MIN_AMOUNT := 0.01

static func is_passive_dot_source(source: String) -> bool:
	return source in PASSIVE_DOT_SOURCES

static func has_instant_damage(properties: Dictionary) -> bool:
	if float(properties.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)) > 0.0:
		return true
	if float(properties.get("impact", 0.0)) > 0.0:
		return true
	if float(properties.get("heal", 0.0)) < 0.0:
		return true
	if float(properties.get("heal_fraction", 0.0)) < 0.0:
		return true
	if float(properties.get("recovery", 0.0)) < 0.0:
		return true
	return false

var mass: float = GameConfig.SLIME_INITIAL_MASS
var ignore_encumbrance := false
var is_dead: bool = false
var in_collapse_zone: bool = false

var effects := StatusEffects.new()

func _init() -> void:
	effects.changed.connect(func(): buffs_changed.emit())

func reset() -> void:
	mass = GameConfig.SLIME_INITIAL_MASS
	is_dead = false
	in_collapse_zone = false
	effects.reset()
	mass_changed.emit(mass, mass)
	buffs_changed.emit()

func tick(dt: float) -> void:
	if not is_dead:
		heal_mass(effects.advance_recovery(dt) * GameConfig.SLIME_INITIAL_MASS)
		apply_damage(effects.tick(dt), false, "燃烧")
		if not is_dead and not in_collapse_zone and effects.get_strength("burning") <= 0.0 and mass > 0.0 and mass < GameConfig.SLIME_EMERGENCY_REGEN_THRESHOLD:
			heal_mass(minf(GameConfig.SLIME_EMERGENCY_REGEN_RATE * dt, GameConfig.SLIME_EMERGENCY_REGEN_THRESHOLD - mass))

func get_relative_water_density(carry_mass: float) -> float:
	var living_mass := maxf(mass, 0.001)
	return GEL_RELATIVE_DENSITY * (living_mass + maxf(carry_mass, 0.0)) / living_mass

func get_max_carry_mass() -> float:
	if ignore_encumbrance:
		return 9999.0
	return GameConfig.SLIME_MAX_CARRY_RATIO * maxf(mass, 0.0)

func get_max_volume() -> float:
	return GameConfig.SLIME_VOLUME_PER_MASS * maxf(mass, 0.0)

func get_size_scale() -> float:
	if mass <= 0.0:
		return 0.15
	return maxf(0.25, pow(mass / GameConfig.SLIME_INITIAL_MASS, 1.0 / 3.0))

func get_state_mobility() -> float:
	if mass <= 0.0:
		return 0.0
	if mass <= GameConfig.SLIME_INITIAL_MASS:
		return 1.0
	# An oversized body moves and jumps more slowly, while a depleted body retains full agility.
	var ratio := mass / GameConfig.SLIME_INITIAL_MASS
	return maxf(GameConfig.SLIME_MIN_MOBILITY, sqrt(1.0 / ratio))

func get_encumbrance_mult(carry_mass: float) -> float:
	if ignore_encumbrance:
		return 1.0
	return 1.0 / (1.0 + maxf(carry_mass, 0.0) / maxf(mass, 1.0))

func get_total_move_mult(carry_mass: float) -> float:
	var s := get_state_mobility()
	var l := get_encumbrance_mult(carry_mass)
	var env := GameConfig.COLLAPSE_PLAYER_MOBILITY_MULT if in_collapse_zone else 1.0
	return s * l * env * effects.get_movement_multiplier()

func get_jump_h_mult(carry_mass: float) -> float:
	var base := get_state_mobility() * get_encumbrance_mult(carry_mass)
	var env := GameConfig.COLLAPSE_PLAYER_MOBILITY_MULT if in_collapse_zone else 1.0
	return base * env * effects.get_jump_horizontal_multiplier()

func get_jump_v_mult(carry_mass: float) -> float:
	var base := get_state_mobility() * get_encumbrance_mult(carry_mass)
	var env := GameConfig.COLLAPSE_PLAYER_MOBILITY_MULT if in_collapse_zone else 1.0
	return base * env * effects.get_jump_vertical_multiplier()

func apply_damage(amount: float, is_direct: bool, source: String = "unknown") -> void:
	if is_dead or not is_finite(amount) or amount <= 0.0:
		return
	var scaled_amount := amount * effects.get_damage_taken_multiplier()
	if not is_finite(scaled_amount) or scaled_amount <= 0.0:
		return
	var old_m := mass
	mass = maxf(0.0, mass - scaled_amount)
	var lost := old_m - mass
	mass_changed.emit(mass, old_m)
	var is_instant := is_direct or not is_passive_dot_source(source)
	if is_instant and lost > DIRECT_DAMAGE_MIN_AMOUNT:
		direct_damage_taken.emit(lost, source)
	if mass <= 0.0001:
		mass = 0.0
		is_dead = true
		died.emit()

func set_mass_direct(new_mass: float) -> void:
	if not is_finite(new_mass):
		return
	var old_m := mass
	mass = maxf(new_mass, 0.0)
	if mass > 0.0:
		is_dead = false
	mass_changed.emit(mass, old_m)
	if mass <= 0.0001:
		mass = 0.0
		is_dead = true
		died.emit()

func heal_mass(amount: float) -> float:
	if is_dead or not is_finite(amount) or amount <= 0.0:
		return 0.0
	var old_m := mass
	mass += amount
	var gained := mass - old_m
	if gained > 0.0:
		mass_changed.emit(mass, old_m)
	return gained

func get_interaction_responses(_context: Dictionary) -> Dictionary:
	if is_dead:
		return {}
	return effects.get_responses().merged(InteractionResolver.RESTORATION_RESPONSES).merged({"impact": 1.0, InteractionResolver.DAMAGE_STRENGTH: 1.0})

func apply_interaction(properties: Dictionary, context: Dictionary) -> Dictionary:
	var applied := effects.apply_properties(properties)
	var direct: bool = context.get("direct", true)
	for channel in InteractionResolver.SIGNED_RESTORATION:
		if not properties.has(channel):
			continue
		var amount := InteractionResolver.restoration_amount(channel, properties[channel], GameConfig.SLIME_INITIAL_MASS)
		var before := mass
		if amount < 0.0:
			apply_damage(-amount, direct, context.get("source", "负恢复效果"))
			applied[channel] = mass - before
		elif not is_dead:
			var queued := effects.queue_recovery(amount / GameConfig.SLIME_INITIAL_MASS)
			applied[channel] = queued * GameConfig.SLIME_INITIAL_MASS
	for channel in ["impact", InteractionResolver.DAMAGE_STRENGTH]:
		if not properties.has(channel):
			continue
		var amount := float(properties[channel])
		if channel == InteractionResolver.DAMAGE_STRENGTH:
			amount = InteractionResolver.damage_points(amount)
		var before := mass
		apply_damage(amount, direct, context.get("source", "冲击" if channel == "impact" else "环境伤害"))
		applied[channel] = before - mass
	return applied

func set_in_collapse(active: bool) -> void:
	if in_collapse_zone != active:
		in_collapse_zone = active
		buffs_changed.emit()
