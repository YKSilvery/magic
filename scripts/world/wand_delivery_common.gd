class_name WandDeliveryCommon
extends RefCounted

# Shared runtime helpers across all 6 wand delivery forms
# (WandBolt, WandLob, WandSpray, WandJet, WandNova, WandOrb).
# Centralizes resolve context building, homing strength extraction,
# drip timer ticking, trigger firing, and hostile effect classification
# so cross-form fixes apply uniformly in one place.

const _EffectOps = preload("res://scripts/systems/wand_effect_ops.gd")


# One shared ledger per three-shot group. Repeated ticks are not new projectiles.
class BurstHits:
	var targets := {}
	var streak := false
	var pulse := false

	func resolve(target: Object, effects: Dictionary, context: Dictionary, index: int) -> void:
		var key := target.get_instance_id()
		var shots: Dictionary = targets.get(key, {})
		var streak_count := 0
		while shots.has(index - streak_count - 1):
			streak_count += 1
		var offered := effects.duplicate()
		if streak:
			for ch in offered:
				offered[ch] *= 1.0 + 0.5 * streak_count
		var first := not shots.has(index)
		if pulse and index == 2 and first:
			for previous in [0, 1]:
				if shots.has(previous):
					for ch in shots[previous]:
						offered[ch] = float(offered.get(ch, 0.0)) + 0.5 * float(shots[previous][ch])
		var accepted := InteractionResolver._match(target, offered, context)
		if accepted.is_empty():
			return
		var statuses: Dictionary = shots.get(index, {})
		if pulse and index < 2:
			for ch in ["wet", "adhesion", "flammable", "burning", "frost", "shock", "paralyze", "blind", "brittle", "gravity"]:
				if accepted.has(ch):
					statuses[ch] = float(statuses.get(ch, 0.0)) + float(offered[ch])
		shots[index] = statuses
		targets[key] = shots
		target.apply_interaction(accepted, context)


static func resolve_hit(meta: Dictionary, target: Object, effects: Dictionary, context: Dictionary) -> void:
	var sequence: BurstHits = meta.get("_burst_hits")
	if sequence == null:
		InteractionResolver.resolve(target, effects, context)
	else:
		sequence.resolve(target, effects, context, int(meta.burst_index))


static func build_resolve_context(
	source_label: String,
	direct: bool,
	hv_wet_max_mult := 1.0,
	extra: Dictionary = {}
) -> Dictionary:
	var ctx := {
		"source": source_label,
		"direct": direct,
	}
	if hv_wet_max_mult > 1.001:
		ctx["hv_wet_max_mult"] = hv_wet_max_mult
	for k in extra.keys():
		ctx[k] = extra[k]
	return ctx


static func extract_homing_strength(profile: Dictionary) -> float:
	var effects: Dictionary = profile.get("effects", {})
	var units := maxf(0.0, float(profile.get("units", 0.0)))
	var h_raw := float(effects.get(InteractionResolver.HOMING, 0.0))
	if h_raw <= 0.0001 or units <= 0.0001:
		return 0.0
	return clampf(h_raw / units, 0.0, 2.0)


static func is_hostile_effects(effects: Dictionary) -> bool:
	return _EffectOps.is_hostile_effects(effects)


static func has_triggers_for(triggers: Dictionary, mode: String) -> bool:
	if triggers.is_empty():
		return false
	var list: Variant = triggers.get(mode, [])
	return list is Array and not (list as Array).is_empty()


static func fire_trigger(
	mode: String,
	origin: Vector3,
	direction: Vector3,
	hit_actor: Node,
	triggers: Dictionary,
	fired_set: Dictionary,
	callback: Callable,
	power_ratio := 1.0,
	allow_repeat := false
) -> bool:
	if not callback.is_valid():
		return false
	if not allow_repeat and fired_set.has(mode):
		return false
	if not has_triggers_for(triggers, mode):
		return false
	if not allow_repeat:
		fired_set[mode] = true
	callback.call(mode, origin, direction, hit_actor, power_ratio)
	return true


static func tick_drip(
	timer: float,
	delta: float,
	interval_s: float,
	triggers: Dictionary,
	callback: Callable,
	origin: Vector3,
	direction := Vector3.DOWN
) -> float:
	if not callback.is_valid() or not has_triggers_for(triggers, "on_drip"):
		return timer
	var step := maxf(0.05, interval_s)
	var next_timer := timer + delta
	while next_timer >= step:
		next_timer -= step
		callback.call("on_drip", origin, direction, null, 1.0)
	return next_timer
