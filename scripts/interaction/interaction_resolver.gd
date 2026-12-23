class_name InteractionResolver
extends RefCounted

const Mixture = preload("res://scripts/data/mixture.gd")
const BASE_CONTACT_POWER := 20.0
const DAMAGE_STRENGTH := "damage_strength"
const GUST := "gust"
const HOMING := "homing"
const SHOCK := "shock"
# Operation properties change delivery geometry before contact. Never dispatch them to actors.
const OPERATION_PROPERTIES := {"extension": "延展", "contraction": "收缩", "homing": "追踪"}
const INSTANT_PROPERTIES := {"gust": "疾风", "purify": "净化"}
const SIGNED_RESTORATION := ["heal", "heal_fraction", "recovery"]
const RESTORATION_RESPONSES := {"heal": 1.0, "heal_fraction": 1.0, "recovery": 1.0}

static func _target_wet_strength(target: Object) -> float:
	if not is_instance_valid(target):
		return 0.0
	var eff_obj: Variant = target.get("effects")
	if eff_obj is Object and is_instance_valid(eff_obj) and (eff_obj as Object).has_method("get_strength"):
		return clampf(float((eff_obj as Object).call("get_strength", "wet")), 0.0, 1.0)
	var stats_obj: Variant = target.get("stats")
	if stats_obj is Object and is_instance_valid(stats_obj):
		if (stats_obj as Object).has_method("get_strength"):
			return clampf(float((stats_obj as Object).call("get_strength", "wet")), 0.0, 1.0)
		var s_eff: Variant = (stats_obj as Object).get("effects")
		if s_eff is Object and is_instance_valid(s_eff) and (s_eff as Object).has_method("get_strength"):
			return clampf(float((s_eff as Object).call("get_strength", "wet")), 0.0, 1.0)
	var slime_stats_obj: Variant = target.get("slime_stats")
	if slime_stats_obj is Object and is_instance_valid(slime_stats_obj):
		var ss_eff: Variant = (slime_stats_obj as Object).get("effects")
		if ss_eff is Object and is_instance_valid(ss_eff) and (ss_eff as Object).has_method("get_strength"):
			return clampf(float((ss_eff as Object).call("get_strength", "wet")), 0.0, 1.0)
	return 0.0

# Properties are absolute amounts by channel: e.g. {"cut": 20} or {"heal": 6}.
# Targets advertise eligible channels/multipliers for this contact and own all side effects.
static func _match(target: Object, offered: Dictionary, context: Dictionary) -> Dictionary:
	var accepted := {}
	if offered.is_empty() or not is_instance_valid(target) or not target.has_method("get_interaction_responses") or not target.has_method("apply_interaction"):
		return accepted
	var hv_wet_max_mult := float(context.get("hv_wet_max_mult", 1.0))
	var hv_shock_mult := 1.0
	if is_finite(hv_wet_max_mult) and hv_wet_max_mult > 1.0001 and (offered.has(SHOCK) or offered.has("paralyze")):
		var wet_strength := _target_wet_strength(target)
		if wet_strength > 0.0001:
			hv_shock_mult = lerpf(1.0, hv_wet_max_mult, wet_strength)
	var responses: Dictionary = target.get_interaction_responses(context)
	for channel in offered:
		if OPERATION_PROPERTIES.has(channel):
			continue
		var magnitude := float(offered[channel])
		if not is_finite(magnitude) or magnitude == 0.0:
			continue
		if hv_shock_mult > 1.0001 and (channel == SHOCK or channel == "paralyze"):
			magnitude *= hv_shock_mult
		var response_channel: String = channel
		var response_strength := magnitude
		if magnitude < 0.0:
			if channel not in SIGNED_RESTORATION:
				continue
			response_channel = DAMAGE_STRENGTH
			response_strength = -magnitude
			if channel == "heal":
				response_strength /= GameConfig.DAMAGE_POINTS_PER_FULL_STRENGTH
		var entry: Variant = responses.get(response_channel, 0.0)
		if entry is Dictionary and response_strength < float(entry.get("minimum", 0.0)):
			continue
		var response := float(entry.get("multiplier", 1.0)) if entry is Dictionary else float(entry)
		if response <= 0.0:
			continue
		var amount := magnitude * response
		if is_finite(amount) and amount != 0.0:
			accepted[channel] = amount
	return accepted

static func resolve(target: Object, properties: Dictionary, context: Dictionary = {}) -> Variant:
	var accepted := _match(target, properties, context)
	if accepted.is_empty():
		return null
	return target.apply_interaction(accepted, context)

static func item_actions(item: ItemInstance) -> Dictionary:
	if item == null or item.count <= 0 or item.durability <= 0.001:
		return {}
	var def := item.get_def()
	if def == null:
		return {}
	var actions := def.actions.duplicate()
	for state in item.states.values():
		if float(state.get("remaining", INF)) <= 0.0:
			continue
		var factors: Dictionary = state.get("action_multipliers", {})
		for channel in factors:
			if actions.has(channel):
				var strength := clampf(float(state.get("strength", 1.0)), 0.0, 1.0)
				actions[channel] *= lerpf(1.0, maxf(0.0, factors[channel]), strength)
	return actions

# Aggregate before dispatch, so response multipliers and mixture rules act
# once on the actual dose instead of separately on each ingredient.
static func dose_effects(sample: Dictionary, context: Dictionary) -> Dictionary:
	if context.has(ItemInstance.DISTILLED_EFFECTS_STATE) and context[ItemInstance.DISTILLED_EFFECTS_STATE] is Dictionary:
		var total_units := Mixture.total(sample)
		if not is_finite(total_units) or total_units <= 0.0:
			return {}
		var override := Mixture.canonical_properties(context[ItemInstance.DISTILLED_EFFECTS_STATE])
		var distilled := {}
		for channel in override:
			var amount := float(override[channel]) * total_units
			if is_finite(amount) and absf(amount) > 0.0000001:
				distilled[channel] = amount
		return distilled
	var effects := {}
	var ids := sample.keys()
	ids.sort()
	for id in ids:
		var dose := float(sample[id])
		var def := Mixture.substance(id)
		if def == null or not is_finite(dose) or dose <= 0.0:
			continue
		for channel in def.effects:
			var amount := float(def.effects[channel]) * dose
			effects[channel] = float(effects.get(channel, 0.0)) + amount
	var rules := ItemDatabase.get_mixture_rules()
	if not rules.is_empty():
		return Mixture.resolve_compatibility(sample, effects, rules)
	return effects

static func concentration(effects: Dictionary, units: float, channel: String) -> float:
	return clampf(float(effects.get(channel, 0.0)) / units, 0.0, 1.0) if units > 0.0 else 0.0

static func reach_multiplier(effects: Dictionary, units: float, base_effects: Dictionary = {}) -> float:
	var ext := concentration(effects, units, "extension") + maxf(0.0, float(base_effects.get("extension", 0.0)))
	var con := concentration(effects, units, "contraction") + maxf(0.0, float(base_effects.get("contraction", 0.0)))
	return clampf(1.0 + ext - con, 0.25, 2.0)

static func actor_effects(effects: Dictionary) -> Dictionary:
	var result := effects.duplicate()
	for channel in OPERATION_PROPERTIES:
		result.erase(channel)
	return result

static func apply_sample(target: Object, sample: Dictionary, scale: float = 1.0, context: Dictionary = {}) -> Dictionary:
	if not is_finite(scale) or scale <= 0.0:
		return {}
	var effects := dose_effects(sample, context)
	for channel in effects:
		effects[channel] *= scale
	var result: Variant = resolve(target, effects, context)
	return result if result is Dictionary else {}

static func consume_sample(target: Object, sample: Dictionary, context: Dictionary = {}) -> Dictionary:
	var ctx := context.duplicate()
	ctx["source"] = "饮用效果"
	return apply_sample(target, sample, 1.0, ctx)

static func damage_points(strength: float) -> float:
	var points := strength * GameConfig.DAMAGE_POINTS_PER_FULL_STRENGTH
	return maxf(0.0, points) if is_finite(points) else 0.0

static func apply_damage_points(target: Object, points: float, context: Dictionary = {}) -> Dictionary:
	if not is_finite(points) or points <= 0.0:
		return {}
	var strength := points / GameConfig.DAMAGE_POINTS_PER_FULL_STRENGTH
	var result: Variant = resolve(target, {DAMAGE_STRENGTH: strength}, context)
	return result if result is Dictionary else {}

static func restoration_amount(channel: String, amount: float, standard_vitality: float) -> float:
	var is_fraction := channel == "heal_fraction" or channel == "recovery"
	if is_fraction and amount < 0.0:
		return -damage_points(-amount)
	var resolved := amount * standard_vitality if is_fraction else amount
	return resolved if is_finite(resolved) else 0.0

# A landed contact spends the actual dose once, before callbacks can reuse it.
# Refused contacts (including immunity to every offered channel) spend nothing.
static func use_item(target: Object, item: ItemInstance, units: float, channel: String = "coating", context: Dictionary = {}) -> Variant:
	if item == null or item.count <= 0 or item.durability <= 0.001:
		return null
	var offered := item_actions(item)
	var scale_actions := float(context.get("action_scale", 1.0))
	if scale_actions != 1.0:
		for key in offered:
			offered[key] *= scale_actions
	# Gathering can still strike with bare-hand force while holding a non-impact tool.
	offered.merge(context.get("fallback_actions", {}), false)
	var sample := {}
	var definition := item.get_def()
	var locked_charge := channel == "contents" and definition != null and definition.is_chargeable_weapon()
	if units > 0.0 and item.get_channel_capacity(channel) > 0.0 and not locked_charge:
		sample = Mixture.sample(item.get_channel_parts(channel), units)
	if sample.is_empty():
		return resolve(target, offered, context)
	var contact := context.duplicate()
	if channel == "contents":
		contact.merge(item.get_effect_context(), false)
	var effects := dose_effects(sample, contact)
	for key in effects:
		offered[key] = float(offered.get(key, 0.0)) + effects[key]
	var accepted := _match(target, offered, contact)
	if accepted.is_empty():
		return null
	item.take_sample(units, channel)
	return target.apply_interaction(accepted, contact)

static func strike(target: Object, held: ItemInstance, hit_from: Vector3, power: float = BASE_CONTACT_POWER, fallback_actions: Dictionary = {}) -> Variant:
	var context := {"hit_from": hit_from, "direct": true, "source": "近身打击"}
	var result: Variant
	if held != null and held.count > 0 and held.durability > 0.001:
		context["action_scale"] = maxf(0.0, power) / BASE_CONTACT_POWER
		context["fallback_actions"] = fallback_actions
		result = use_item(target, held, 1.0, "coating", context)
	else:
		result = resolve(target, {"impact": power}, context)
	if result == null and power > 0.0 and is_instance_valid(target) and target.has_method("play_harvest_contact"):
		var responses: Dictionary = target.get_interaction_responses(context)
		if not responses.is_empty():
			target.play_harvest_contact(hit_from)
	return result
