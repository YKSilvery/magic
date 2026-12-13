class_name WandDeliveryCommon
extends RefCounted

# Shared runtime helpers across all 6 wand delivery forms
# (WandBolt, WandLob, WandSpray, WandJet, WandNova, WandOrb).
# Centralizes resolve context building, homing strength extraction,
# drip timer ticking, trigger firing, and hostile effect classification
# so cross-form fixes apply uniformly in one place.

const _EffectOps = preload("res://scripts/systems/wand_effect_ops.gd")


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
