extends RefCounted

signal changed()

const RECOVERY := "recovery"
const AGILITY := "agility"
const ADHESION := "adhesion"
const ADHESION_DECAY_SECONDS := 20.0
const ADHESION_MOBILITY_MULT := 0.65
const ADHESION_MAX_DECAY_REDUCTION := 0.5
const WET := "wet"
const FLAMMABLE := "flammable"
const BURNING := "burning"
const BURN_DAMAGE_PER_SECOND := 4.0
const BURN_DURATION := "burn_duration"
const FROST := "frost"
const FROST_DECAY_SECONDS := 14.0
const FROST_DAMAGE_PER_SECOND := 1.8
const FROST_MOBILITY_MULT := 0.42
const FROST_DURATION := "frost_duration"
const BRITTLE := "brittle"
const BRITTLE_DECAY_SECONDS := 15.0
const BRITTLE_DAMAGE_MULT := 1.5
const ARMOR := "armor"
const ARMOR_DECAY_SECONDS := 45.0
const ARMOR_DAMAGE_MULT := 0.6
const BLIND := "blind"
const BLIND_DECAY_SECONDS := 12.0
const BLIND_SIGHT_MULT := 0.55
const GRAVITY := "gravity"
const GRAVITY_DECAY_SECONDS := 12.0
const GRAVITY_MOVE_MULT := 0.62
const GRAVITY_JUMP_H_MULT := 0.65
const GRAVITY_JUMP_V_MULT := 0.52
const PARALYZE := "paralyze"
const PARALYZE_DECAY_SECONDS := 1.0
const PROPERTY_ALIASES := {
	InteractionResolver.SHOCK: PARALYZE,
}
const DISPLAY := {
	RECOVERY: ["持续恢复", "剩余恢复比例按标准质量换算，基础速度为每秒恢复 2 kg。", "buff_recovery"],
	AGILITY: ["敏捷", "提升移动速度、跳跃距离和高度。", "buff_agility"],
	ADHESION: ["黏附", "降低移动和跳跃能力，并减缓其他状态的衰减。", "buff_adhesion"],
	WET: ["潮湿", "体表附着水分，可缩短燃烧时间并延缓霜冻消退。", "buff_wet"],
	BURNING: ["燃烧", "燃烧强度随时间衰退，易燃与潮湿会改变持续时间。", "buff_burning"],
	FROST: ["霜冻", "体表凝结寒霜，大幅降低移动速度并持续造成冻伤；潮湿会延缓消退，燃烧会加速融化。", "buff_frost"],
	FLAMMABLE: ["易燃", "体表附着燃料，可延长燃烧时间。", "category_fuel"],
	BRITTLE: ["脆蚀", "受到的所有伤害按浓度提高，满浓度时最高提升至 1.5 倍。", "buff_brittle"],
	ARMOR: ["护甲", "受到的所有伤害按浓度降低，满浓度时最低降至 0.6 倍。", "buff_armor"],
	BLIND: ["失明", "大幅遮蔽视野并缩小感知范围。", "buff_blind"],
	GRAVITY: ["重力", "降低移速与跳跃，吸引附近的生物、物品和弹幕。逆着引力仍可移动。", "buff_gravity"],
	PARALYZE: ["麻痹", "受电击麻痹，暂时完全无法移动或行动。", "buff_paralyze"],
}
const MOVEMENT := "movement"
const JUMP_HORIZONTAL := "jump_horizontal"
const JUMP_VERTICAL := "jump_vertical"
const DAMAGE_TAKEN := "damage_taken"
const SIGHT_RANGE := "sight_range"
const DEFAULT_MAXIMUM := 1.0
const RESERVED_CHANNELS := [RECOVERY, "heal", "heal_fraction", "impact", "damage_strength", "pick", "cut", "gust", "purify"]

var _profiles := {
	AGILITY: {
		"dry_time": GameConfig.AGILITY_DECAY_SECONDS, "maximum": DEFAULT_MAXIMUM,
		"modifiers": {
			MOVEMENT: GameConfig.AGILITY_MOVE_MULT,
			JUMP_HORIZONTAL: GameConfig.AGILITY_JUMP_H_MULT,
			JUMP_VERTICAL: GameConfig.AGILITY_JUMP_V_MULT,
		},
	},
	ADHESION: {
		"dry_time": ADHESION_DECAY_SECONDS, "maximum": DEFAULT_MAXIMUM,
		"modifiers": {
			MOVEMENT: ADHESION_MOBILITY_MULT,
			JUMP_HORIZONTAL: ADHESION_MOBILITY_MULT,
			JUMP_VERTICAL: ADHESION_MOBILITY_MULT,
		},
	},
	WET: {"dry_time": GameConfig.WET_DECAY_SECONDS, "maximum": DEFAULT_MAXIMUM, "modifiers": {BURN_DURATION: 0.5, FROST_DURATION: 1.8}},
	BURNING: {"dry_time": 10.0, "maximum": DEFAULT_MAXIMUM, "modifiers": {FROST_DURATION: 0.25}},
	FROST: {
		"dry_time": FROST_DECAY_SECONDS, "maximum": DEFAULT_MAXIMUM,
		"modifiers": {
			MOVEMENT: FROST_MOBILITY_MULT,
			JUMP_HORIZONTAL: 0.55,
			JUMP_VERTICAL: 0.65,
			BURN_DURATION: 0.25,
		},
	},
	FLAMMABLE: {"dry_time": 60.0, "maximum": DEFAULT_MAXIMUM, "modifiers": {BURN_DURATION: 2.0}},
	BRITTLE: {"dry_time": BRITTLE_DECAY_SECONDS, "maximum": DEFAULT_MAXIMUM, "modifiers": {DAMAGE_TAKEN: BRITTLE_DAMAGE_MULT}},
	ARMOR: {"dry_time": ARMOR_DECAY_SECONDS, "maximum": DEFAULT_MAXIMUM, "modifiers": {DAMAGE_TAKEN: ARMOR_DAMAGE_MULT}},
	BLIND: {"dry_time": BLIND_DECAY_SECONDS, "maximum": DEFAULT_MAXIMUM, "modifiers": {SIGHT_RANGE: BLIND_SIGHT_MULT}},
	GRAVITY: {
		"dry_time": GRAVITY_DECAY_SECONDS, "maximum": DEFAULT_MAXIMUM,
		"modifiers": {
			MOVEMENT: GRAVITY_MOVE_MULT,
			JUMP_HORIZONTAL: GRAVITY_JUMP_H_MULT,
			JUMP_VERTICAL: GRAVITY_JUMP_V_MULT,
		},
	},
	PARALYZE: {"dry_time": PARALYZE_DECAY_SECONDS, "maximum": DEFAULT_MAXIMUM, "modifiers": {}},
}
var _strengths: Dictionary = {}
var _wet_contact := false
var _recovery := 0.0

func define_state(id: String, decay_seconds: float, maximum: float = DEFAULT_MAXIMUM, modifiers: Dictionary = {}) -> bool:
	if id.is_empty() or id in RESERVED_CHANNELS or InteractionResolver.OPERATION_PROPERTIES.has(id) or _profiles.has(id) or not is_finite(decay_seconds) or not is_finite(maximum) or decay_seconds <= 0.0 or maximum <= 0.0:
		return false
	for channel in modifiers:
		var multiplier: Variant = modifiers[channel]
		if not (channel is String or channel is StringName) or String(channel).is_empty():
			return false
		if not (multiplier is float or multiplier is int) or not is_finite(float(multiplier)) or multiplier < 0.0:
			return false
	_profiles[id] = {"dry_time": decay_seconds, "maximum": maximum, "modifiers": modifiers.duplicate()}
	return true

func get_responses() -> Dictionary:
	var responses := {"purify": 1.0}
	for id in _profiles:
		responses[id] = 1.0
	for alias in PROPERTY_ALIASES:
		if _profiles.has(PROPERTY_ALIASES[alias]):
			responses[alias] = 1.0
	return responses

func apply_properties(properties: Dictionary) -> Dictionary:
	var applied := {}
	# Only attenuate the state present before this contact, including queued healing.
	var purify := float(properties.get("purify", 0.0))
	if is_finite(purify) and purify > 0.0:
		var keep := maxf(0.0, 1.0 - purify)
		applied["purify"] = 1.0 - keep
		if not is_inactive():
			_recovery *= keep
			for id in _strengths:
				_strengths[id] *= keep
			if keep == 0.0:
				_strengths.clear()
			changed.emit()
	for id in properties:
		var state_id: String = String(PROPERTY_ALIASES.get(id, id))
		if _profiles.has(state_id):
			var stacked := stack(state_id, float(properties[id]))
			applied[state_id] = float(applied.get(state_id, 0.0)) + stacked
	return applied

func is_paralyzed() -> bool:
	return get_strength(PARALYZE) > 0.0

func get_strength(id: String) -> float:
	if id == RECOVERY:
		return _recovery
	var state_id: String = String(PROPERTY_ALIASES.get(id, id))
	return float(_strengths.get(state_id, 0.0))

func get_seconds_remaining(id: String) -> float:
	if id == RECOVERY:
		return _decay_wall_time(_recovery / GameConfig.RECOVERY_FRACTION_PER_SECOND)
	var state_id: String = String(PROPERTY_ALIASES.get(id, id))
	if not _profiles.has(state_id):
		return 0.0
	var profile: Dictionary = _profiles[state_id]
	var seconds := get_strength(state_id) * float(profile.dry_time) / float(profile.maximum)
	if state_id == BURNING:
		seconds = get_burn_duration(seconds)
	elif state_id == FROST:
		seconds = get_frost_duration(seconds)
	return seconds if state_id == ADHESION else _decay_wall_time(seconds)

func stack(id: String, amount: float) -> float:
	var state_id: String = String(PROPERTY_ALIASES.get(id, id))
	if not _profiles.has(state_id) or not is_finite(amount) or amount <= 0.0:
		return 0.0
	var before := get_strength(state_id)
	var after := minf(before + amount, _profiles[state_id].maximum)
	if after <= before:
		return 0.0
	_strengths[state_id] = after
	changed.emit()
	return after - before

func queue_recovery(fraction: float) -> float:
	if not is_finite(fraction) or fraction <= 0.0 or not is_finite(_recovery + fraction):
		return 0.0
	_recovery += fraction
	changed.emit()
	return fraction

func advance_recovery(dt: float) -> float:
	if _recovery <= 0.0 or not is_finite(dt) or dt <= 0.0:
		return 0.0
	var before := _recovery
	_recovery = maxf(0.0, before - _decay_elapsed(dt) * GameConfig.RECOVERY_FRACTION_PER_SECOND)
	var released := before - _recovery
	if released > 0.0:
		changed.emit()
	return released

func set_wet_contact(in_water: bool) -> void:
	_wet_contact = in_water
	if in_water:
		stack(WET, _profiles[WET].maximum)

func reset() -> void:
	_wet_contact = false
	if _recovery > 0.0 or not _strengths.is_empty():
		_recovery = 0.0
		_strengths.clear()
		changed.emit()

func is_inactive() -> bool:
	return _strengths.is_empty() and _recovery == 0.0

func tick(dt: float) -> float:
	if _strengths.is_empty():
		return 0.0
	if not is_finite(dt) or dt <= 0.0:
		return 0.0
	var affected_dt := _decay_elapsed(dt)
	var burn_damage := 0.0
	var frost_damage := 0.0
	var touched := false
	# Read the surface before advancing any state, independent of application order.
	var burn_seconds := get_burn_duration(_profiles[BURNING].dry_time) if _strengths.has(BURNING) else 0.0
	var burn_active_time := 0.0
	if burn_seconds > 0.0:
		var burn_remaining := burn_seconds * get_strength(BURNING) / float(_profiles[BURNING].maximum)
		burn_active_time = minf(dt, _decay_wall_time(burn_remaining))
	var frost_seconds := get_frost_duration(_profiles[FROST].dry_time) if _strengths.has(FROST) else 0.0
	var frost_active_time := 0.0
	if frost_seconds > 0.0:
		var frost_remaining := frost_seconds * get_strength(FROST) / float(_profiles[FROST].maximum)
		frost_active_time = minf(dt, _decay_wall_time(frost_remaining))
	for id in _strengths.keys():
		if id == WET and _wet_contact:
			continue
		var before := get_strength(id)
		var profile: Dictionary = _profiles[id]
		var duration := float(profile.dry_time)
		if id == BURNING:
			duration = burn_seconds
		elif id == FROST:
			duration = frost_seconds
		var after := maxf(0.0, before - (dt if id == ADHESION else affected_dt) * float(profile.maximum) / duration) if duration > 0.0 else 0.0
		if id == BURNING:
			burn_damage = BURN_DAMAGE_PER_SECOND * burn_active_time * (before + after) * 0.5
		elif id == FROST:
			frost_damage = FROST_DAMAGE_PER_SECOND * frost_active_time * (before + after) * 0.5
		if after <= 0.0:
			_strengths.erase(id)
		else:
			_strengths[id] = after
		touched = touched or after < before
	if touched:
		changed.emit()

	return burn_damage + frost_damage

# Integrate the linearly weakening adhesion so a tick can span its expiry.
func _decay_elapsed(dt: float) -> float:
	var strength := get_strength(ADHESION)
	var active_time := minf(dt, strength * ADHESION_DECAY_SECONDS)
	var end_strength := strength - active_time / ADHESION_DECAY_SECONDS
	return dt - ADHESION_MAX_DECAY_REDUCTION * active_time * (strength + end_strength) * 0.5

func _decay_wall_time(elapsed: float) -> float:
	var strength := get_strength(ADHESION)
	var adhesion_time := strength * ADHESION_DECAY_SECONDS
	var slowed_time := _decay_elapsed(adhesion_time)
	if elapsed >= slowed_time:
		return elapsed + adhesion_time - slowed_time
	# Invert elapsed = initial_rate * t + acceleration * t² / 2.
	var initial_rate := 1.0 - ADHESION_MAX_DECAY_REDUCTION * strength
	var acceleration := ADHESION_MAX_DECAY_REDUCTION / ADHESION_DECAY_SECONDS
	return 2.0 * elapsed / (initial_rate + sqrt(initial_rate * initial_rate + 2.0 * acceleration * elapsed))

# Only motion uses the early bonus. Raw dose still controls decay, damage and reactions.
static func mobility_response(strength: float) -> float:
	var s := clampf(strength, 0.0, 1.0)
	if s <= 0.10:
		return 2.5 * s
	return remap(s, 0.10, 1.0, 0.25, 1.0)

func modifier_multiplier(channel: String) -> float:
	var multiplier := 1.0
	for id in _strengths:
		var profile: Dictionary = _profiles[id]
		var modifiers: Dictionary = profile.get("modifiers", {})
		if modifiers.has(channel):
			var strength := get_strength(id) / float(profile.maximum)
			if (id == AGILITY or id == FROST) and (channel == MOVEMENT or channel == JUMP_HORIZONTAL or channel == JUMP_VERTICAL):
				strength = mobility_response(strength)
			multiplier *= lerpf(1.0, float(modifiers[channel]), strength)
	return multiplier

# Burn duration at the current surface strengths.
func get_burn_duration(base_seconds: float) -> float:
	if not is_finite(base_seconds):
		return 0.0
	var wet := get_strength(WET)
	var extinguish := lerpf(1.0, 0.005, smoothstep(0.90, 1.0, wet))
	return maxf(0.0, base_seconds) * modifier_multiplier(BURN_DURATION) * extinguish

# Frost duration at the current surface strengths.
func get_frost_duration(base_seconds: float) -> float:
	if not is_finite(base_seconds):
		return 0.0
	return maxf(0.0, base_seconds) * modifier_multiplier(FROST_DURATION)

func get_movement_multiplier() -> float:
	if is_paralyzed():
		return 0.0
	return modifier_multiplier(MOVEMENT)

func get_jump_horizontal_multiplier() -> float:
	if is_paralyzed():
		return 0.0
	return modifier_multiplier(JUMP_HORIZONTAL)

func get_jump_vertical_multiplier() -> float:
	if is_paralyzed():
		return 0.0
	return modifier_multiplier(JUMP_VERTICAL)

func get_damage_taken_multiplier() -> float:
	return modifier_multiplier(DAMAGE_TAKEN)

func get_sight_range_multiplier() -> float:
	return modifier_multiplier(SIGHT_RANGE)

func get_effective_jump_ability() -> float:
	# Express the combined vertical modifiers in units of the base agility bonus.
	return (get_jump_vertical_multiplier() - 1.0) / (GameConfig.AGILITY_JUMP_V_MULT - 1.0)

func describe() -> String:
	var lines := PackedStringArray()
	if _recovery > 0.0:
		lines.append("持续恢复 %.1f%% · 剩余 %.1f 秒" % [_recovery * 100.0, get_seconds_remaining(RECOVERY)])
	var agility := get_strength(AGILITY)
	if agility > 0.0:
		lines.append("敏捷 %.0f%% · 剩余 %.1f 秒" % [agility * 100.0, get_seconds_remaining(AGILITY)])
	var adhesion := get_strength(ADHESION)
	if adhesion > 0.0:
		lines.append("黏附 %.0f%% · 剩余 %.1f 秒" % [adhesion * 100.0, get_seconds_remaining(ADHESION)])
	var wet := get_strength(WET)
	if wet > 0.0:
		var duration := "接触水体" if _wet_contact else "预计 %.1f 秒后干燥" % get_seconds_remaining(WET)
		lines.append("潮湿 %.0f%% · %s" % [wet * 100.0, duration])
	if get_strength(FLAMMABLE) > 0.0:
		lines.append("易燃 %.0f%%" % (get_strength(FLAMMABLE) * 100.0))
	if get_strength(BURNING) > 0.0:
		lines.append("燃烧 · 预计剩余 %.1f 秒" % get_seconds_remaining(BURNING))
	var frost := get_strength(FROST)
	if frost > 0.0:
		lines.append("霜冻 %.0f%% · 预计剩余 %.1f 秒" % [frost * 100.0, get_seconds_remaining(FROST)])
	var brittle := get_strength(BRITTLE)
	if brittle > 0.0:
		lines.append("脆蚀 %.0f%% · 剩余 %.1f 秒" % [brittle * 100.0, get_seconds_remaining(BRITTLE)])
	var armor := get_strength(ARMOR)
	if armor > 0.0:
		lines.append("护甲 %.0f%% · 剩余 %.1f 秒" % [armor * 100.0, get_seconds_remaining(ARMOR)])
	var blind := get_strength(BLIND)
	if blind > 0.0:
		lines.append("失明 %.0f%% · 剩余 %.1f 秒" % [blind * 100.0, get_seconds_remaining(BLIND)])
	var gravity := get_strength(GRAVITY)
	if gravity > 0.0:
		lines.append("重力 %.0f%% · 剩余 %.1f 秒" % [gravity * 100.0, get_seconds_remaining(GRAVITY)])
	var paralyze := get_strength(PARALYZE)
	if paralyze > 0.0:
		lines.append("麻痹 %.0f%% · 剩余 %.1f 秒" % [paralyze * 100.0, get_seconds_remaining(PARALYZE)])
	if wet > 0.0 or get_strength(FLAMMABLE) > 0.0 or frost > 0.0:
		lines.append("燃烧时长 ×%.2f" % get_burn_duration(1.0))
	if wet > 0.0 or get_strength(BURNING) > 0.0:
		lines.append("霜冻时长 ×%.2f" % get_frost_duration(1.0))
	return "\n".join(lines)


func snapshot_strengths() -> Dictionary:
	return _strengths.duplicate()

func load_strengths(strengths: Dictionary) -> void:
	if strengths != _strengths:
		_strengths = strengths.duplicate()
		changed.emit()
