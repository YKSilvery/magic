class_name WandEffectOps
extends RefCounted

# Single source of truth for wand liquid effect operators (`effect_ops`),
# high-voltage electrode evaluation, and hostile effect classification.
# Shared by WandBolt.cast_profile() (runtime) and WandAssembly (consumption estimation)
# so new module operators never drift between planning and execution.

const CHAOS_CHANNELS: Array[String] = [
	"damage_strength",
	"burning",
	"wet",
	"frost",
	"adhesion",
	"flammable",
	"gust",
	"brittle",
	"armor",
	"blind",
	"gravity",
	"shock",
	"heal_fraction",
	"agility",
	"homing",
]

const DEFAULT_REFLUX_CHANNEL := "heal_fraction"

const HOSTILE_CHANNELS: Array[String] = [
	"damage_strength",
	"burning",
	"frost",
	"adhesion",
	"flammable",
	"gust",
	"brittle",
	"blind",
	"gravity",
	"shock",
	"paralyze",
]


static func apply_ops(effects: Dictionary, units: float, ops: Array, allow_random := true) -> Dictionary:
	var reflux_mult := 1.0
	var applied_count := 0
	var damage_factor := 1.0
	for raw_op in ops:
		if not (raw_op is Dictionary):
			continue
		var op: Dictionary = raw_op
		var kind := String(op.get("op", ""))
		if kind.is_empty():
			continue
		applied_count += 1
		match kind:
			"mult_channel":
				if op.get("diminishing", false):
					# Correct the next multiplicative step to give +100%, +50%, +25%...
					var next := 1.5 + damage_factor * 0.5
					_op_mult_channel(effects, {"channel": op.channel, "mult": next / damage_factor})
					damage_factor = next
				else:
					_op_mult_channel(effects, op)
			"add_conc":
				_op_add_conc(effects, units, op)
			"convert":
				_op_convert(effects, op)
			"swap":
				_op_swap(effects, op)
			"purify":
				_op_purify(effects, float(op.get("reclaim", 0.0)))
			"scale_all":
				_op_scale_all(effects, op)
			"chaos":
				if allow_random:
					_op_chaos(effects, units, op)
			"purity_resonance":
				_op_purity_resonance(effects, units, op)
			"cocktail_resonance":
				_op_cocktail_resonance(effects, units, op)
			"reflux_save":
				reflux_mult *= _op_reflux_save(effects, units, op)
			"ash":
				_op_convert_all(effects, ["burning", "damage_strength"])
			"convert_all":
				var targets: Array = op.get("targets", [])
				_op_convert_all(effects, targets)
	return {
		"effects": effects,
		"reflux_mult": reflux_mult,
		"reflux_save_ratio": 1.0 - reflux_mult,
		"applied_count": applied_count,
	}


static func evaluate_hv_electrode(effects: Dictionary, units: float, hv_cfg: Dictionary) -> Dictionary:
	if hv_cfg.is_empty():
		return {"pierce_bonus": 0, "wet_max_mult": 1.0}
	var wet_max_mult := maxf(1.0, float(hv_cfg.get("wet_max_mult", 1.6)))
	var min_conc := float(hv_cfg.get("min_shock_conc", 0.5))
	var shock_conc := float(effects.get(InteractionResolver.SHOCK, 0.0)) / maxf(0.0001, units)
	var pierce_bonus := int(hv_cfg.get("pierce_bonus", 1)) if shock_conc >= min_conc - 0.0001 else 0
	return {
		"pierce_bonus": pierce_bonus,
		"wet_max_mult": wet_max_mult,
	}


static func is_hostile_effects(effects: Dictionary) -> bool:
	for ch in HOSTILE_CHANNELS:
		if float(effects.get(ch, 0.0)) > 0.001:
			return true
	if float(effects.get("heal_fraction", 0.0)) < -0.001 or float(effects.get("heal", 0.0)) < -0.001 or float(effects.get("recovery", 0.0)) < -0.001:
		return true
	return false


static func _op_mult_channel(effects: Dictionary, op: Dictionary) -> void:
	var ch := String(op.get("channel", ""))
	var mult := float(op.get("mult", 1.0))
	if not ch.is_empty() and effects.has(ch) and float(effects[ch]) > 0.0:
		effects[ch] = float(effects[ch]) * mult


static func _op_add_conc(effects: Dictionary, units: float, op: Dictionary) -> void:
	var ch := String(op.get("channel", ""))
	var amount := float(op.get("amount", 0.0))
	if not ch.is_empty() and absf(amount) > 0.000001:
		effects[ch] = float(effects.get(ch, 0.0)) + amount * units


static func _op_convert(effects: Dictionary, op: Dictionary) -> void:
	var from_ch := String(op.get("from", ""))
	var to_ch := String(op.get("to", ""))
	if not from_ch.is_empty() and not to_ch.is_empty() and from_ch != to_ch:
		var v := float(effects.get(from_ch, 0.0))
		if v > 0.0:
			var spent := v * float(op.get("fraction", 1.0))
			effects[to_ch] = float(effects.get(to_ch, 0.0)) + spent * float(op.get("yield", 1.0))
			if spent >= v:
				effects.erase(from_ch)
			else:
				effects[from_ch] = v - spent


static func _op_swap(effects: Dictionary, op: Dictionary) -> void:
	var ch_a := String(op.get("a", ""))
	var ch_b := String(op.get("b", ""))
	if not ch_a.is_empty() and not ch_b.is_empty() and ch_a != ch_b:
		var va := float(effects.get(ch_a, 0.0))
		var vb := float(effects.get(ch_b, 0.0))
		if absf(vb) > 0.000001:
			effects[ch_a] = vb
		else:
			effects.erase(ch_a)
		if absf(va) > 0.000001:
			effects[ch_b] = va
		else:
			effects.erase(ch_b)


static func _op_purify(effects: Dictionary, reclaim: float) -> void:
	var best_ch := ""
	var best_val := 0.0
	var total := 0.0
	var keys := effects.keys()
	keys.sort()
	for ch in keys:
		var v := float(effects[ch])
		total += maxf(0.0, v)
		if v > best_val:
			best_val = v
			best_ch = String(ch)
	effects.clear()
	if not best_ch.is_empty() and best_val > 0.0:
		effects[best_ch] = best_val + (total - best_val) * reclaim


static func _op_scale_all(effects: Dictionary, op: Dictionary) -> void:
	var mult := float(op.get("mult", 1.0))
	for ch in effects.keys():
		effects[ch] = float(effects[ch]) * mult


static func _op_chaos(effects: Dictionary, units: float, op: Dictionary) -> void:
	var amount := float(op.get("amount", 0.5))
	var pool: Array = op.get("channels", CHAOS_CHANNELS)
	if pool.is_empty():
		pool = CHAOS_CHANNELS
	var picked := String(pool[randi() % pool.size()])
	if float(effects.get(picked, 0.0)) > 0.0:
		amount = float(op.get("repeat_amount", amount))
	effects[picked] = float(effects.get(picked, 0.0)) + amount * units


static func _count_significant_non_op_channels(effects: Dictionary, units: float, min_conc: float) -> int:
	var denom := maxf(0.0001, units)
	var sig_count := 0
	for ch in effects.keys():
		if InteractionResolver.OPERATION_PROPERTIES.has(ch):
			continue
		if float(effects[ch]) / denom >= min_conc:
			sig_count += 1
	return sig_count


static func _scale_non_op_channels(effects: Dictionary, mult: float) -> void:
	for ch in effects.keys():
		if InteractionResolver.OPERATION_PROPERTIES.has(ch):
			continue
		effects[ch] = float(effects[ch]) * mult


static func _op_purity_resonance(effects: Dictionary, units: float, op: Dictionary) -> void:
	var min_conc := float(op.get("min_conc", 0.01))
	var mult := float(op.get("mult", 1.65))
	if _count_significant_non_op_channels(effects, units, min_conc) == 1:
		_scale_non_op_channels(effects, mult)


static func _op_cocktail_resonance(effects: Dictionary, units: float, op: Dictionary) -> void:
	var min_conc := float(op.get("min_conc", 0.15))
	var per_bonus := float(op.get("per_prop_bonus", 0.20))
	var sig_count := _count_significant_non_op_channels(effects, units, min_conc)
	if sig_count >= 1:
		_scale_non_op_channels(effects, 1.0 + float(sig_count) * per_bonus)


static func _op_reflux_save(effects: Dictionary, units: float, op: Dictionary) -> float:
	var ch := String(op.get("channel", DEFAULT_REFLUX_CHANNEL))
	var rate := float(op.get("rate", 0.5))
	var max_save := float(op.get("max_save", 0.6))
	var denom := maxf(0.0001, units)
	var rec_conc := maxf(0.0, float(effects.get(ch, 0.0))) / denom
	var save := clampf(rec_conc * rate, 0.0, max_save)
	effects.erase(ch)
	return 1.0 - save


static func _op_convert_all(effects: Dictionary, targets: Array) -> void:
	var total_val := 0.0
	for ch in effects.keys():
		var v := float(effects[ch])
		if v > 0.0:
			total_val += v
	effects.clear()
	if total_val > 0.0:
		for raw_t in targets:
			var t := String(raw_t)
			if not t.is_empty():
				effects[t] = total_val
