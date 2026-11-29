extends RefCounted

signal changed()

const RECOVERY := "recovery"
const AGILITY := "agility"
const WET := "wet"
const FLAMMABLE := "flammable"
const BURNING := "burning"
const BURN_DAMAGE_PER_SECOND := 4.0
const BURN_DURATION := "burn_duration"
const DISPLAY := {
	RECOVERY: ["持续恢复", "剩余恢复比例按标准质量换算，每秒恢复 2 kg。", "buff_recovery"],
	AGILITY: ["敏捷", "提升移动速度、跳跃距离和高度。", "buff_agility"],
	WET: ["潮湿", "体表附着水分，可缩短燃烧时间。", "buff_wet"],
	BURNING: ["燃烧", "燃烧强度随时间衰退，易燃与潮湿会改变持续时间。", "buff_burning"],
	FLAMMABLE: ["易燃", "体表附着燃料，可延长燃烧时间。", "category_fuel"],
}
const MOVEMENT := "movement"
const JUMP_HORIZONTAL := "jump_horizontal"
const JUMP_VERTICAL := "jump_vertical"
const DEFAULT_MAXIMUM := 1.0
const RESERVED_CHANNELS := [RECOVERY, "heal", "heal_fraction", "impact", "damage_strength", "hammer", "pick", "cut"]

var _profiles := {
	AGILITY: {
		"dry_time": GameConfig.AGILITY_DECAY_SECONDS, "maximum": DEFAULT_MAXIMUM,
		"modifiers": {
			MOVEMENT: GameConfig.AGILITY_MOVE_MULT,
			JUMP_HORIZONTAL: GameConfig.AGILITY_JUMP_H_MULT,
			JUMP_VERTICAL: GameConfig.AGILITY_JUMP_V_MULT,
		},
	},
	WET: {"dry_time": GameConfig.WET_DECAY_SECONDS, "maximum": DEFAULT_MAXIMUM, "modifiers": {BURN_DURATION: 0.5}},
	BURNING: {"dry_time": 10.0, "maximum": DEFAULT_MAXIMUM},
	FLAMMABLE: {"dry_time": 60.0, "maximum": DEFAULT_MAXIMUM, "modifiers": {BURN_DURATION: 2.0}},
}
var _strengths: Dictionary = {}
var _wet_contact := false
var _recovery := 0.0

func define_state(id: String, decay_seconds: float, maximum: float = DEFAULT_MAXIMUM, modifiers: Dictionary = {}) -> bool:
	if id.is_empty() or id in RESERVED_CHANNELS or _profiles.has(id) or not is_finite(decay_seconds) or not is_finite(maximum) or decay_seconds <= 0.0 or maximum <= 0.0:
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
	var responses := {}
	for id in _profiles:
		responses[id] = 1.0
	return responses

func apply_properties(properties: Dictionary) -> Dictionary:
	var applied := {}
	for id in properties:
		if _profiles.has(id):
			applied[id] = stack(id, float(properties[id]))
	return applied

func get_strength(id: String) -> float:
	if id == RECOVERY:
		return _recovery
	return float(_strengths.get(id, 0.0))

func get_seconds_remaining(id: String) -> float:
	if id == RECOVERY:
		return _recovery / GameConfig.RECOVERY_FRACTION_PER_SECOND
	if not _profiles.has(id):
		return 0.0
	var profile: Dictionary = _profiles[id]
	var seconds := get_strength(id) * float(profile.dry_time) / float(profile.maximum)
	return get_burn_duration(seconds) if id == BURNING else seconds

func stack(id: String, amount: float) -> float:
	if not _profiles.has(id) or not is_finite(amount) or amount <= 0.0:
		return 0.0
	var before := get_strength(id)
	var after := minf(before + amount, _profiles[id].maximum)
	if after <= before:
		return 0.0
	_strengths[id] = after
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
	_recovery = maxf(0.0, before - dt * GameConfig.RECOVERY_FRACTION_PER_SECOND)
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

func tick(dt: float) -> float:
	if not is_finite(dt) or dt <= 0.0:
		return 0.0
	var burn_damage := 0.0
	var touched := false
	# Read the surface before advancing any state, independent of application order.
	var burn_seconds := get_burn_duration(_profiles[BURNING].dry_time) if _strengths.has(BURNING) else 0.0
	for id in _strengths.keys():
		if id == WET and _wet_contact:
			continue
		var before := get_strength(id)
		var profile: Dictionary = _profiles[id]
		var duration := burn_seconds if id == BURNING else float(profile.dry_time)
		var after := maxf(0.0, before - dt * float(profile.maximum) / duration) if duration > 0.0 else 0.0
		if id == BURNING:
			var active_time := minf(dt, duration * before / float(profile.maximum))
			burn_damage = BURN_DAMAGE_PER_SECOND * active_time * (before + after) * 0.5
		if after <= 0.0:
			_strengths.erase(id)
		else:
			_strengths[id] = after
		touched = touched or after < before
	if touched:
		changed.emit()

	return burn_damage

func modifier_multiplier(channel: String) -> float:
	var multiplier := 1.0
	for id in _strengths:
		var profile: Dictionary = _profiles[id]
		var modifiers: Dictionary = profile.get("modifiers", {})
		if modifiers.has(channel):
			var strength := get_strength(id) / float(profile.maximum)
			multiplier *= lerpf(1.0, float(modifiers[channel]), strength)
	return multiplier

# Burn duration at the current surface strengths.
func get_burn_duration(base_seconds: float) -> float:
	if not is_finite(base_seconds):
		return 0.0
	var wet := get_strength(WET)
	var extinguish := lerpf(1.0, 0.005, smoothstep(0.90, 1.0, wet))
	return maxf(0.0, base_seconds) * modifier_multiplier(BURN_DURATION) * extinguish

func get_movement_multiplier() -> float:
	return modifier_multiplier(MOVEMENT)

func get_jump_horizontal_multiplier() -> float:
	return modifier_multiplier(JUMP_HORIZONTAL)

func get_jump_vertical_multiplier() -> float:
	return modifier_multiplier(JUMP_VERTICAL)

func describe() -> String:
	var lines := PackedStringArray()
	if _recovery > 0.0:
		lines.append("持续恢复 %.1f%% · 剩余 %.1f 秒" % [_recovery * 100.0, get_seconds_remaining(RECOVERY)])
	var agility := get_strength(AGILITY)
	if agility > 0.0:
		lines.append("敏捷 %.0f%% · 剩余 %.1f 秒" % [agility * 100.0, get_seconds_remaining(AGILITY)])
	var wet := get_strength(WET)
	if wet > 0.0:
		var duration := "接触水体" if _wet_contact else "预计 %.1f 秒后干燥" % get_seconds_remaining(WET)
		lines.append("潮湿 %.0f%% · %s" % [wet * 100.0, duration])
	if get_strength(FLAMMABLE) > 0.0:
		lines.append("易燃 %.0f%%" % (get_strength(FLAMMABLE) * 100.0))
	if get_strength(BURNING) > 0.0:
		lines.append("燃烧 · 预计剩余 %.1f 秒" % get_seconds_remaining(BURNING))
	if wet > 0.0 or get_strength(FLAMMABLE) > 0.0:
		lines.append("燃烧时长 ×%.2f" % get_burn_duration(1.0))
	return "\n".join(lines)


func snapshot_strengths() -> Dictionary:
	return _strengths.duplicate()

func load_strengths(strengths: Dictionary) -> void:
	if strengths != _strengths:
		_strengths = strengths.duplicate()
		changed.emit()
