class_name SlimeStats
extends Node

signal mass_changed(new_mass: float, old_mass: float)
signal direct_damage_taken(amount: float, source: String)
signal died()
signal buffs_changed()

# Relative to fresh water. Cargo sits inside the gel and adds weight to its displacement.
const GEL_RELATIVE_DENSITY := 0.84

var mass: float = GameConfig.SLIME_INITIAL_MASS
var max_mass: float = GameConfig.SLIME_MAX_MASS
var is_dead: bool = false
var in_collapse_zone: bool = false

# Active timed buffs: { buff_id: { "name": String, "remaining": float, "h_mult": float, "v_mult": float, "move_mult": float } }
var active_buffs: Dictionary = {}

func reset() -> void:
	mass = GameConfig.SLIME_INITIAL_MASS
	max_mass = GameConfig.SLIME_MAX_MASS
	is_dead = false
	in_collapse_zone = false
	active_buffs.clear()
	mass_changed.emit(mass, mass)
	buffs_changed.emit()

func tick(dt: float) -> void:
	if is_dead:
		return
	var changed := false
	var to_remove: Array[String] = []
	for bid in active_buffs.keys():
		active_buffs[bid]["remaining"] -= dt
		if active_buffs[bid]["remaining"] <= 0.0:
			to_remove.append(String(bid))
			changed = true
	for bid in to_remove:
		active_buffs.erase(bid)
	if changed:
		buffs_changed.emit()

func get_relative_water_density(carry_mass: float) -> float:
	var living_mass := maxf(mass, 0.001)
	return GEL_RELATIVE_DENSITY * (living_mass + maxf(carry_mass, 0.0)) / living_mass

func get_max_carry_mass() -> float:
	return GameConfig.SLIME_MAX_CARRY_RATIO * maxf(mass, 0.0)

func get_max_volume() -> float:
	return GameConfig.SLIME_VOLUME_PER_MASS * maxf(mass, 0.0)

func get_size_scale() -> float:
	if mass <= 0.0:
		return 0.15
	return clampf(pow(mass / GameConfig.SLIME_INITIAL_MASS, 1.0 / 3.0), 0.25, 1.2)

func get_state_mobility() -> float:
	if mass <= 0.0:
		return 0.0
	return clampf(pow(mass / GameConfig.SLIME_INITIAL_MASS, 0.5), GameConfig.SLIME_MIN_MOBILITY, 1.0)

func get_encumbrance_mult(carry_mass: float) -> float:
	return 1.0 / (1.0 + maxf(carry_mass, 0.0) / maxf(mass, 1.0))

func get_total_move_mult(carry_mass: float) -> float:
	var s := get_state_mobility()
	var l := get_encumbrance_mult(carry_mass)
	var env := GameConfig.COLLAPSE_PLAYER_MOBILITY_MULT if in_collapse_zone else 1.0
	var buff_m := 1.0
	for b in active_buffs.values():
		buff_m *= float(b.get("move_mult", 1.0))
	return s * l * env * buff_m

func get_jump_h_mult(carry_mass: float) -> float:
	var base := get_state_mobility() * get_encumbrance_mult(carry_mass)
	var env := GameConfig.COLLAPSE_PLAYER_MOBILITY_MULT if in_collapse_zone else 1.0
	var buff_h := 1.0
	for b in active_buffs.values():
		buff_h *= float(b.get("h_mult", 1.0))
	return base * env * buff_h

func get_jump_v_mult(carry_mass: float) -> float:
	var base := get_state_mobility() * get_encumbrance_mult(carry_mass)
	var env := GameConfig.COLLAPSE_PLAYER_MOBILITY_MULT if in_collapse_zone else 1.0
	var buff_v := 1.0
	for b in active_buffs.values():
		buff_v *= float(b.get("v_mult", 1.0))
	return base * env * buff_v

func apply_damage(amount: float, is_direct: bool, source: String = "unknown") -> void:
	if is_dead or amount <= 0.0:
		return
	var old_m := mass
	mass = maxf(0.0, mass - amount)
	mass_changed.emit(mass, old_m)
	if is_direct:
		direct_damage_taken.emit(amount, source)
	if mass <= 0.0001:
		mass = 0.0
		is_dead = true
		died.emit()

func set_mass_direct(new_mass: float) -> void:
	var old_m := mass
	mass = clampf(new_mass, 0.0, max_mass)
	if mass > 0.0:
		is_dead = false
	mass_changed.emit(mass, old_m)
	if mass <= 0.0001:
		mass = 0.0
		is_dead = true
		died.emit()

func heal_mass(amount: float) -> float:
	if is_dead or amount <= 0.0:
		return 0.0
	var old_m := mass
	mass = minf(max_mass, mass + amount)
	var gained := mass - old_m
	if gained > 0.0:
		mass_changed.emit(mass, old_m)
	return gained

func apply_buff(buff_id: String, scale: float = 1.0) -> void:
	var s := clampf(scale, 0.25, 1.0)
	if buff_id == "buff_jump":
		# Refresh duration, do not infinitely stack
		active_buffs[buff_id] = {
			"name": "轻跃药水" if s >= 0.99 else "稀释轻跃药水",
			"remaining": GameConfig.JUMP_POTION_DURATION * s,
			"h_mult": lerpf(1.0, GameConfig.JUMP_POTION_H_MULT, s),
			"v_mult": lerpf(1.0, GameConfig.JUMP_POTION_V_MULT, s),
			"move_mult": 1.0,
		}
		buffs_changed.emit()
	elif buff_id == "buff_moss_raw":
		active_buffs[buff_id] = {
			"name": "轻跃苔微效",
			"remaining": GameConfig.MOSS_RAW_DURATION * s,
			"h_mult": lerpf(1.0, GameConfig.MOSS_RAW_H_MULT, s),
			"v_mult": lerpf(1.0, GameConfig.MOSS_RAW_V_MULT, s),
			"move_mult": 1.0,
		}
		buffs_changed.emit()

func set_in_collapse(active: bool) -> void:
	if in_collapse_zone != active:
		in_collapse_zone = active
		buffs_changed.emit()
