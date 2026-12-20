class_name WandModuleCatalog
extends RefCounted

# get_module_specs() returns extended modules. get_all_module_specs() also includes starter parts.

const DIR_UP := 0
const DIR_RIGHT := 1
const DIR_DOWN := 2
const DIR_LEFT := 3

const CAT_ROUTING := "routing"
const CAT_CONDITIONER := "conditioner"
const CAT_NOZZLE := "nozzle"
const CAT_COUPLER := "coupler"

const RARITY_CRAFTABLE := "craftable"
const RARITY_COMMON := "common"
const RARITY_UNCOMMON := "uncommon"
const RARITY_RARE := "rare"

const VALID_CATEGORIES: Array[String] = [
	CAT_ROUTING,
	CAT_CONDITIONER,
	CAT_NOZZLE,
	CAT_COUPLER,
]

const VALID_RARITIES: Array[String] = [
	RARITY_CRAFTABLE,
	RARITY_COMMON,
	RARITY_UNCOMMON,
	RARITY_RARE,
]

const VALID_EFFECT_OPS: Array[String] = [
	"mult_channel",
	"add_conc",
	"convert",
	"swap",
	"purify",
	"scale_all",
	"chaos",
	"purity_resonance",
	"cocktail_resonance",
	"reflux_save",
	"ash",
	"convert_all",
]

const RARITY_LABELS := {
	RARITY_CRAFTABLE: "可制作",
	RARITY_COMMON: "普通",
	RARITY_UNCOMMON: "罕见",
	RARITY_RARE: "稀有",
}

const RARITY_COLORS := {
	RARITY_CRAFTABLE: Color(0.62, 0.80, 0.86),
	RARITY_COMMON: Color(0.78, 0.84, 0.88),
	RARITY_UNCOMMON: Color(0.45, 0.86, 0.62),
	RARITY_RARE: Color(0.95, 0.72, 0.34),
}

const STRAIGHT_PORTS := [DIR_LEFT, DIR_RIGHT]
const ELBOW_PORTS := [DIR_LEFT, DIR_UP]
const TEE_PORTS := [DIR_LEFT, DIR_RIGHT, DIR_UP]
const CROSS_PORTS := [DIR_LEFT, DIR_RIGHT, DIR_UP, DIR_DOWN]

static var _all_specs_cache: Dictionary = {}
static var _specs_cache: Dictionary = {}
static var _items_cache: Array[Dictionary] = []


static func _ensure_built() -> void:
	if _all_specs_cache.is_empty():
		_build_catalog()


static func get_module_specs() -> Dictionary:
	_ensure_built()
	return _specs_cache


static func get_all_module_specs() -> Dictionary:
	_ensure_built()
	return _all_specs_cache


static func get_module_spec(item_id: String) -> Dictionary:
	_ensure_built()
	if _all_specs_cache.has(item_id):
		return (_all_specs_cache[item_id] as Dictionary).duplicate(true)
	return {}


static func is_valid_module(item_id: String) -> bool:
	_ensure_built()
	return _all_specs_cache.has(item_id)


static func is_exchangeable(item_id: String) -> bool:
	# Basic pipes are craftable. Advanced routing parts such as the alternator
	# still have a functional rarity and can trade within that tier.
	return is_valid_module(item_id) and get_rarity(item_id) in [RARITY_COMMON, RARITY_UNCOMMON, RARITY_RARE]


static func get_item_entries() -> Array[Dictionary]:
	_ensure_built()
	return _items_cache


static func get_module_ids_by_rarity(rarity: String = "all") -> Array[String]:
	_ensure_built()
	var out: Array[String] = []
	for entry in _items_cache:
		if rarity == "all" or String(entry.get("rarity", "")) == rarity:
			out.append(String(entry["id"]))
	return out


static func get_all_module_ids_by_rarity(rarity: String = "all") -> Array[String]:
	_ensure_built()
	var out: Array[String] = []
	for id_key in _all_specs_cache.keys():
		var spec: Dictionary = _all_specs_cache[id_key]
		if rarity == "all" or String(spec.get("rarity", "")) == rarity:
			out.append(String(id_key))
	return out


static func get_loot_pool_ids(rarity: String, layer: int = 1, from_chest := true) -> Array[String]:
	_ensure_built()
	var max_layer := maxi(1, layer)
	var out: Array[String] = []
	for id_key in _all_specs_cache.keys():
		var spec: Dictionary = _all_specs_cache[id_key]
		if not bool(spec.get("loot_eligible", false)):
			continue
		if not from_chest and String(spec.get("category", "")) == CAT_NOZZLE:
			continue
		if String(spec.get("rarity", "")) != rarity:
			continue
		if int(spec.get("layer", 1)) <= max_layer:
			out.append(String(id_key))
	return out


static func get_rarity(item_id: String) -> String:
	_ensure_built()
	if _all_specs_cache.has(item_id):
		return String((_all_specs_cache[item_id] as Dictionary).get("rarity", RARITY_COMMON))
	return RARITY_COMMON


static func validate_catalog() -> Array[String]:
	_ensure_built()
	var errors: Array[String] = []
	if _all_specs_cache.is_empty():
		errors.append("catalog is empty")
		return errors
	for raw_id in _all_specs_cache.keys():
		var id := String(raw_id)
		var spec: Variant = _all_specs_cache[raw_id]
		if not (spec is Dictionary):
			errors.append("%s: spec is not a Dictionary" % id)
			continue
		var s: Dictionary = spec
		if id.is_empty():
			errors.append("empty module id")
		if String(s.get("name", "")).strip_edges().is_empty():
			errors.append("%s: missing name" % id)
		if String(s.get("emblem", "")).strip_edges().is_empty():
			errors.append("%s: missing emblem" % id)
		var rarity := String(s.get("rarity", ""))
		if not (rarity in VALID_RARITIES):
			errors.append("%s: invalid rarity '%s'" % [id, rarity])
		var category := String(s.get("category", ""))
		if not (category in VALID_CATEGORIES):
			errors.append("%s: invalid category '%s'" % [id, category])
		if int(s.get("layer", 0)) < 1:
			errors.append("%s: invalid layer %s" % [id, str(s.get("layer", 0))])
		if not (s.get("loot_eligible", null) is bool):
			errors.append("%s: loot_eligible must be bool" % id)
		var ports: Variant = s.get("ports", null)
		if not (ports is Array) or (ports as Array).is_empty():
			errors.append("%s: ports must be a non-empty Array" % id)
		else:
			var seen_ports := {}
			for raw_p in (ports as Array):
				var p := int(raw_p)
				if p < DIR_UP or p > DIR_LEFT:
					errors.append("%s: port %d out of range 0..3" % [id, p])
				elif seen_ports.has(p):
					errors.append("%s: duplicate port %d" % [id, p])
				seen_ports[p] = true
		if category == CAT_NOZZLE and String(s.get("form", "")).is_empty():
			errors.append("%s: nozzle module missing form" % id)
		if category == CAT_COUPLER:
			var coupler_cfg: Variant = s.get("coupler", null)
			if not (coupler_cfg is Dictionary) or (coupler_cfg as Dictionary).is_empty():
				errors.append("%s: coupler module missing coupler config" % id)
		if s.has("effect_ops"):
			var ops: Variant = s["effect_ops"]
			if not (ops is Array):
				errors.append("%s: effect_ops must be Array" % id)
			else:
				for raw_op in (ops as Array):
					if not (raw_op is Dictionary):
						errors.append("%s: effect_op entry is not Dictionary" % id)
						continue
					var op_name := String((raw_op as Dictionary).get("op", ""))
					if not (op_name in VALID_EFFECT_OPS):
						errors.append("%s: unknown effect_op '%s'" % [id, op_name])
	return errors


static func _reg_starter(cfg: Dictionary) -> void:
	var id := String(cfg["id"])
	var display_name := String(cfg["name"])
	var rarity := String(cfg.get("rarity", RARITY_COMMON))
	var category := String(cfg.get("category", CAT_ROUTING))
	var ports: Array = cfg.get("ports", STRAIGHT_PORTS)
	var loot_eligible := bool(cfg.get("loot_eligible", rarity != RARITY_CRAFTABLE))
	var spec := {
		"size": Vector2i(1, 1),
		"ports": ports.duplicate(),
		"kind": String(cfg.get("kind", id)),
		"category": category,
		"name": display_name,
		"rarity": rarity,
		"loot_eligible": loot_eligible,
		"layer": int(cfg.get("layer", 1)),
		"icon_group": String(cfg.get("icon_group", category)),
		"emblem": String(cfg.get("emblem", "")),
	}
	if cfg.has("form"):
		spec["form"] = String(cfg["form"])
	_all_specs_cache[id] = spec


static func _reg(cfg: Dictionary) -> void:
	var id := String(cfg["id"])
	var display_name := String(cfg["display_name"])
	var rarity := String(cfg.get("rarity", RARITY_COMMON))
	var category := String(cfg.get("category", CAT_CONDITIONER))
	var ports: Array = cfg.get("ports", STRAIGHT_PORTS)
	var layer := int(cfg.get("layer", 1))
	var loot_eligible := bool(cfg.get("loot_eligible", rarity != RARITY_CRAFTABLE))
	var spec := {
		"size": Vector2i(1, 1),
		"ports": ports.duplicate(),
		"kind": String(cfg.get("kind", id)),
		"category": category,
		"name": display_name,
		"rarity": rarity,
		"loot_eligible": loot_eligible,
		"layer": layer,
		"icon_group": String(cfg.get("icon_group", "conditioner")),
		"emblem": String(cfg.get("emblem", "")),
	}
	if cfg.has("form"):
		spec["form"] = String(cfg["form"])
	if cfg.has("modifiers"):
		spec["modifiers"] = (cfg["modifiers"] as Dictionary).duplicate(true)
	if cfg.has("effect_ops"):
		spec["effect_ops"] = (cfg["effect_ops"] as Array).duplicate(true)
	if cfg.has("coupler"):
		spec["coupler"] = (cfg["coupler"] as Dictionary).duplicate(true)
	if cfg.has("split_fan"):
		spec["split_fan"] = (cfg["split_fan"] as Dictionary).duplicate(true)
	if cfg.has("burst"):
		spec["burst"] = (cfg["burst"] as Dictionary).duplicate(true)
	if cfg.has("stateful"):
		spec["stateful"] = (cfg["stateful"] as Dictionary).duplicate(true)
	if cfg.has("hv_electrode"):
		spec["hv_electrode"] = (cfg["hv_electrode"] as Dictionary).duplicate(true)
	_specs_cache[id] = spec
	_all_specs_cache[id] = spec

	var rarity_label := String(RARITY_LABELS.get(rarity, "普通"))
	var desc := String(cfg.get("description", ""))
	if not desc.is_empty() and not desc.begins_with("["):
		desc = "[%s] %s" % [rarity_label, desc]
	_items_cache.append({
		"id": id,
		"display_name": display_name,
		"category": "wand_module",
		"layer": layer,
		"mass_kg": float(cfg.get("mass_kg", 0.08)),
		"volume_units": float(cfg.get("volume_units", 0.16)),
		"max_stack": int(cfg.get("max_stack", 16)),
		"color": cfg.get("color", RARITY_COLORS.get(rarity, Color(0.7, 0.8, 0.85))),
		"shape_type": "cylinder",
		"rarity": rarity,
		"description": desc,
	})


static func _build_catalog() -> void:
	_all_specs_cache.clear()
	_specs_cache.clear()
	_items_cache.clear()

	# =========================================================================
	# 0. STARTER MODULES (8 canonical built-in modules: 3 pipes + 5 nozzles)
	# =========================================================================
	_reg_starter({
		"id": "pipe_straight",
		"name": "直通导液管",
		"rarity": RARITY_CRAFTABLE,
		"loot_eligible": false,
		"category": CAT_ROUTING,
		"ports": STRAIGHT_PORTS,
		"kind": "straight",
		"layer": 1,
		"icon_group": "routing",
		"emblem": "-",
	})
	_reg_starter({
		"id": "pipe_elbow",
		"name": "L形弯液管",
		"rarity": RARITY_CRAFTABLE,
		"loot_eligible": false,
		"category": CAT_ROUTING,
		"ports": ELBOW_PORTS,
		"kind": "elbow",
		"layer": 1,
		"icon_group": "routing",
		"emblem": "L",
	})
	_reg_starter({
		"id": "pipe_tee",
		"name": "T形三通管",
		"rarity": RARITY_CRAFTABLE,
		"loot_eligible": false,
		"category": CAT_ROUTING,
		"ports": TEE_PORTS,
		"kind": "tee",
		"layer": 1,
		"icon_group": "routing",
		"emblem": "T",
	})
	_reg_starter({
		"id": "nozzle_lob",
		"name": "抛投嘴",
		"rarity": RARITY_UNCOMMON,
		"loot_eligible": true,
		"category": CAT_NOZZLE,
		"ports": STRAIGHT_PORTS,
		"kind": "nozzle_lob",
		"form": "lob",
		"layer": 1,
		"icon_group": "nozzle",
		"emblem": "LOB",
	})
	_reg_starter({
		"id": "nozzle_spray",
		"name": "雾化喷嘴",
		"rarity": RARITY_UNCOMMON,
		"loot_eligible": true,
		"category": CAT_NOZZLE,
		"ports": STRAIGHT_PORTS,
		"kind": "nozzle_spray",
		"form": "spray",
		"layer": 1,
		"icon_group": "nozzle",
		"emblem": "SPR",
	})
	_reg_starter({
		"id": "nozzle_jet",
		"name": "高压射流嘴",
		"rarity": RARITY_RARE,
		"loot_eligible": true,
		"category": CAT_NOZZLE,
		"ports": STRAIGHT_PORTS,
		"kind": "nozzle_jet",
		"form": "jet",
		"layer": 1,
		"icon_group": "nozzle",
		"emblem": "JET",
	})
	_reg_starter({
		"id": "nozzle_nova",
		"name": "汽化环",
		"rarity": RARITY_RARE,
		"loot_eligible": true,
		"category": CAT_NOZZLE,
		"ports": STRAIGHT_PORTS,
		"kind": "nozzle_nova",
		"form": "nova",
		"layer": 1,
		"icon_group": "nozzle",
		"emblem": "NVA",
	})
	_reg_starter({
		"id": "nozzle_orb",
		"name": "驻留嘴",
		"rarity": RARITY_UNCOMMON,
		"loot_eligible": true,
		"category": CAT_NOZZLE,
		"ports": STRAIGHT_PORTS,
		"kind": "nozzle_orb",
		"form": "orb",
		"layer": 1,
		"icon_group": "nozzle",
		"emblem": "ORB",
	})

	# =========================================================================
	# 1. CRAFTABLE (+2, alongside pipe_straight / pipe_elbow / pipe_tee = 5)
	# =========================================================================
	_reg({
		"id": "pipe_cross",
		"display_name": "构件「十字汇流」",
		"rarity": RARITY_CRAFTABLE,
		"category": CAT_ROUTING,
		"ports": CROSS_PORTS,
		"kind": "cross",
		"icon_group": "pipe_cross",
		"emblem": "+",
		"color": Color(0.58, 0.82, 0.88),
		"description": "1×1 四向导液管，支持多路交叉分流与合流聚能。",
	})
	_reg({
		"id": "coupler_dual",
		"display_name": "构件「双芯封装腔」",
		"rarity": RARITY_CRAFTABLE,
		"category": CAT_COUPLER,
		"ports": TEE_PORTS,
		"kind": "coupler_dual",
		"icon_group": "coupler",
		"emblem": "2C",
		"color": Color(0.52, 0.78, 0.94),
		"coupler": {
			"payload_dir": DIR_UP,
			"mode": "on_hit",
		},
		"description": "1×1 双芯封装腔：主路左右贯通，上口接入内封支路；主弹幕命中时在目标处释放内封药液。",
	})

	# =========================================================================
	# 2. COMMON (18)
	# =========================================================================
	_reg({
		"id": "mod_delay_025",
		"display_name": "构件「延时管」",
		"rarity": RARITY_COMMON,
		"icon_group": "timing",
		"emblem": "0.25",
		"color": Color(0.70, 0.78, 0.86),
		"modifiers": {"delay_add": 0.25},
		"description": "发射延迟 +0.25 秒，用于错峰连击与节奏配合。",
	})
	_reg({
		"id": "mod_extend",
		"display_name": "构件「延展」",
		"rarity": RARITY_COMMON,
		"icon_group": "extend",
		"emblem": "EX",
		"color": Color(0.56, 0.88, 0.74),
		"modifiers": {"range_mult": 1.25, "scale_mult": 1.25},
		"description": "赋予延展特性，射程、溅射范围与驻留时长 ×1.25。",
	})
	_reg({
		"id": "mod_speed_up",
		"display_name": "构件「加速」",
		"rarity": RARITY_COMMON,
		"icon_group": "speed",
		"emblem": "V+",
		"color": Color(0.64, 0.88, 0.96),
		"modifiers": {"speed_mult": 1.25},
		"description": "弹速 ×1.25（抛投更快到达落点，驻留体获得小幅前推阻尼滑行，射流不受影响）。",
	})
	_reg({
		"id": "mod_pressurize",
		"display_name": "构件「增压」",
		"rarity": RARITY_COMMON,
		"icon_group": "damage",
		"emblem": "P+",
		"color": Color(0.92, 0.56, 0.44),
		"effect_ops": [{"op": "mult_channel", "channel": "damage_strength", "mult": 1.25}],
		"description": "经过液体原有伤害性质 ×1.25（无伤害性质时不生效）。",
	})
	_reg({
		"id": "mod_high_flow",
		"display_name": "构件「大流量管」",
		"rarity": RARITY_COMMON,
		"icon_group": "flow",
		"emblem": "2X",
		"color": Color(0.54, 0.76, 0.92),
		"modifiers": {"dose_mult": 2.0, "speed_mult": 0.5},
		"description": "单次流量 ×2（耗液与效果同步 ×2），弹速 ×0.5。",
	})
	_reg({
		"id": "mod_charge",
		"display_name": "构件「蓄力」",
		"rarity": RARITY_COMMON,
		"icon_group": "timing",
		"emblem": "CHG",
		"color": Color(0.86, 0.74, 0.46),
		"modifiers": {"delay_add": 0.8, "speed_mult": 0.75, "potency_mult": 1.45},
		"description": "发射延迟 +0.8 秒、弹速 ×0.75，换取全效果倍率 ×1.45。",
	})
	_reg({
		"id": "mod_heavy_hit",
		"display_name": "构件「重击」",
		"rarity": RARITY_COMMON,
		"icon_group": "damage",
		"emblem": "HVY",
		"color": Color(0.84, 0.48, 0.36),
		"modifiers": {"speed_mult": 0.4},
		"effect_ops": [
			{"op": "add_conc", "channel": "gust", "amount": 1.0},
			{"op": "mult_channel", "channel": "damage_strength", "mult": 1.5},
		],
		"description": "弹速 ×0.4，附加 100% 疾风强击退，并使液体原有伤害 ×1.5。",
	})
	_reg({
		"id": "mod_flame_core",
		"display_name": "构件「火焰核心」",
		"rarity": RARITY_COMMON,
		"category": CAT_COUPLER,
		"ports": STRAIGHT_PORTS,
		"icon_group": "coupler_fire",
		"emblem": "FC",
		"color": Color(0.98, 0.54, 0.24),
		"coupler": {
			"mode": "on_hit",
			"builtin_form": "nova",
			"builtin_effects": {"burning": 0.2, "damage_strength": 0.07, "contraction": 1.0},
			"builtin_dose": 0.12,
		},
		"description": "命中时立即释放小型汽化环，附加 7% 伤害和 20% 燃烧，收缩 100%。不额外耗液。",
	})
	_reg({
		"id": "mod_pierce",
		"display_name": "构件「穿透环」",
		"rarity": RARITY_COMMON,
		"icon_group": "pierce",
		"emblem": "PR",
		"color": Color(0.76, 0.86, 0.94),
		"modifiers": {"pierce_add": 1},
		"description": "弹幕穿透 +1（每次穿透命中都会触发封装腔 on_hit）。",
	})
	_reg({
		"id": "mod_throttle",
		"display_name": "构件「节流泵」",
		"rarity": RARITY_COMMON,
		"icon_group": "flow",
		"emblem": "RPM",
		"color": Color(0.62, 0.84, 0.80),
		"modifiers": {"cooldown_mult": 0.6, "dose_mult": 0.65, "range_mult": 0.75},
		"description": "冷却 ×0.6，单发流量 ×0.65（耗液与效果同步缩放），射程 ×0.75。",
	})
	_reg({
		"id": "mod_rocket",
		"display_name": "构件「火箭推进管」",
		"rarity": RARITY_COMMON,
		"icon_group": "rocket",
		"emblem": "RKT",
		"color": Color(0.94, 0.62, 0.34),
		"modifiers": {"recoil_add": 7.5},
		"effect_ops": [
			{"op": "add_conc", "channel": "damage_strength", "amount": 0.15},
			{"op": "add_conc", "channel": "gust", "amount": 0.15},
		],
		"description": "施法产生强后坐力（可用于反冲机动），并附加 15% 伤害与 15% 疾风击退。",
	})
	_reg({
		"id": "mod_scatter",
		"display_name": "构件「伴生棱镜」",
		"rarity": RARITY_COMMON,
		"icon_group": "companion",
		"emblem": "+2",
		"color": Color(0.74, 0.86, 0.98),
		"modifiers": {"companion": {"angle_deg": 8.0, "power": 0.20}},
		"description": "保留主弹，左右各偏转 8° 发射一枚 20% 效力的伴生液弹。副弹不耗液、不触发封装腔。同路不叠加。",
	})
	_reg({
		"id": "mod_aftershock",
		"display_name": "构件「余震腔」",
		"rarity": RARITY_UNCOMMON,
		"category": CAT_COUPLER,
		"icon_group": "aftershock",
		"emblem": "EQ",
		"color": Color(0.99, 0.76, 0.39),
		"coupler": {
			"mode": "on_hit",
			"builtin_form": "nova",
			"builtin_effects": {"contraction": 1.0},
			"delay_s": 1.15,
			"hit_damage_ratio": 0.35,
		},
		"description": "命中 1.15 秒后在原地释放收缩汽化环，造成主弹直伤的 35%。不额外耗液。可用减速留住目标。",
	})
	_reg({
		"id": "mod_ambush",
		"display_name": "构件「蓄势管」",
		"rarity": RARITY_UNCOMMON,
		"icon_group": "ambush",
		"emblem": "1.8",
		"color": Color(0.95, 0.81, 0.40),
		"stateful": {"kind": "idle_charge", "power": 1.8},
		"description": "停火 2.5 秒后，下一次施法经过此管的药液效力 ×1.8。连续开火保持原效力。同路不叠加。",
	})
	_reg({
		"id": "mod_blood_amp",
		"display_name": "构件「失血增幅阀」",
		"rarity": RARITY_COMMON,
		"icon_group": "blood",
		"emblem": "B+",
		"color": Color(0.84, 0.28, 0.36),
		"modifiers": {"potency_mult": 1.35, "self_damage_add": 0.012},
		"description": "质量牺牲：施法时按流量比例消耗少量质量（标准 1.2 kg，可受护甲与节流减免），全效果倍率 ×1.35。",
	})
	_reg({
		"id": "mod_blood_brew",
		"display_name": "构件「血酿导液管」",
		"rarity": RARITY_COMMON,
		"icon_group": "blood",
		"emblem": "B%",
		"color": Color(0.76, 0.26, 0.42),
		"modifiers": {"consume_mult": 0.5, "self_damage_add": 0.008},
		"description": "质量牺牲：施法时按流量比例消耗微量质量（标准 0.8 kg，可受护甲与节流减免），该支路耗液 -50%（效果不变）。",
	})
	_reg({
		"id": "mod_conv_wet_frost",
		"display_name": "构件「冷凝转化管」",
		"rarity": RARITY_COMMON,
		"icon_group": "convert",
		"emblem": "W>F",
		"color": Color(0.56, 0.88, 0.98),
		"effect_ops": [{"op": "convert", "from": "wet", "to": "frost"}],
		"description": "性质转化：将经过液体中的「潮湿」全量转化为等量「霜冻」。",
	})
	_reg({
		"id": "mod_conv_adh_flam",
		"display_name": "构件「黏火转化管」",
		"rarity": RARITY_COMMON,
		"icon_group": "convert",
		"emblem": "A>O",
		"color": Color(0.86, 0.64, 0.34),
		"effect_ops": [{"op": "convert", "from": "adhesion", "to": "flammable"}],
		"description": "性质转化：将经过液体中的「黏附」全量转化为等量「易燃」。",
	})
	_reg({
		"id": "mod_conv_flam_burn",
		"display_name": "构件「助燃喷口」",
		"rarity": RARITY_COMMON,
		"icon_group": "convert",
		"emblem": "O>B",
		"color": Color(0.96, 0.48, 0.24),
		"effect_ops": [{"op": "convert", "from": "flammable", "to": "burning"}],
		"description": "性质转化：将经过液体中的「易燃」全量转化为等量「燃烧」。",
	})
	_reg({
		"id": "mod_nutrient_reflux",
		"display_name": "构件「回流养分管」",
		"rarity": RARITY_COMMON,
		"icon_group": "convert",
		"emblem": "H>%",
		"color": Color(0.46, 0.86, 0.58),
		"effect_ops": [{"op": "reflux_save", "channel": "recovery", "rate": 0.5, "max_save": 0.6}],
		"description": "消耗经过液体中的「恢复」性质，按浓度线性折算为耗液减免（效果不变；每 100% 恢复省液 50%，上限 60%）。",
	})

	# =========================================================================
	# 3. UNCOMMON (+13, alongside nozzle_lob / nozzle_spray / nozzle_orb = 16)
	# =========================================================================
	_reg({
		"id": "mod_high_speed",
		"display_name": "构件「高速」",
		"rarity": RARITY_UNCOMMON,
		"icon_group": "speed",
		"emblem": "V2",
		"color": Color(0.42, 0.88, 0.92),
		"modifiers": {"speed_mult": 1.6},
		"description": "弹速 ×1.6（抛投显著提速，驻留体获得中距离前推阻尼滑行）。",
	})
	_reg({
		"id": "mod_extend_adv",
		"display_name": "构件「高级延展」",
		"rarity": RARITY_UNCOMMON,
		"icon_group": "extend",
		"emblem": "EX2",
		"color": Color(0.38, 0.90, 0.66),
		"modifiers": {"range_mult": 1.5, "scale_mult": 1.5},
		"description": "赋予高级延展特性，射程、溅射范围与驻留时长 ×1.5。",
	})
	_reg({
		"id": "mod_purify",
		"display_name": "构件「提纯」",
		"rarity": RARITY_UNCOMMON,
		"icon_group": "alchemy",
		"emblem": "PUR",
		"color": Color(0.72, 0.94, 0.88),
		"effect_ops": [{"op": "purify"}],
		"description": "过滤其余杂质，仅保留经过液体中浓度最高的那 1 种性质。",
	})
	_reg({
		"id": "mod_loan",
		"display_name": "构件「借贷」",
		"rarity": RARITY_UNCOMMON,
		"icon_group": "alchemy",
		"emblem": "LN",
		"color": Color(0.88, 0.72, 0.42),
		"effect_ops": [
			{"op": "add_conc", "channel": "damage_strength", "amount": 0.5},
			{"op": "add_conc", "channel": "recovery", "amount": 1.0},
		],
		"description": "直接给经过液体附加 +50% 伤害与 +100% 恢复（高风险斩杀或远程奶枪）。",
	})
	_reg({
		"id": "mod_overload_vent",
		"display_name": "构件「过载泄压阀」",
		"rarity": RARITY_UNCOMMON,
		"icon_group": "blood",
		"emblem": "OVL",
		"color": Color(0.92, 0.52, 0.36),
		"modifiers": {"potency_mult": 1.6, "self_leak_dose_add": 0.006},
		"description": "全效果倍率 ×1.6，但每次施法会按流量比例向自身泄漏微量同款药液（可受护甲与节流减免）。",
	})
	_reg({
		"id": "mod_flame_burst",
		"display_name": "构件「连发腔」",
		"rarity": RARITY_UNCOMMON,
		"loot_eligible": false,
		"layer": 1,
		"icon_group": "flame_burst",
		"emblem": "3X",
		"color": Color("#ff8125"),
		"burst": {"count": 3, "interval_s": 0.16, "dose_mult": 0.60},
		"description": "炽焰花芯制成的连发腔。每隔 0.16 秒发射一股，共三股，每股剂量 60%，总耗液量为原来的 1.8 倍。",
	})
	_reg({
		"id": "mod_rhino_pressure",
		"display_name": "构件「增压腔」",
		"rarity": RARITY_UNCOMMON,
		"loot_eligible": false,
		"layer": 1,
		"icon_group": "rhino_pressure",
		"emblem": "P+",
		"color": Color("#6874b8"),
		"modifiers": {"dose_mult": 1.75, "cooldown_mult": 1.45},
		"description": "重甲叉角制成的增压腔。单次释放量增加 75%，冷却时间延长 45%。",
	})
	_reg({
		"id": "mod_tiger_accel",
		"display_name": "构件「加速腔」",
		"rarity": RARITY_UNCOMMON,
		"loot_eligible": false,
		"layer": 1,
		"icon_group": "tiger_accel",
		"emblem": "V2",
		"color": Color("#17a49a"),
		"modifiers": {"speed_mult": 2.0, "cooldown_mult": 1.30},
		"description": "虎纹鞘翅制成的导流腔。弹速 ×2，冷却时间 ×1.3。适合对付快速移动的目标，射流不受弹速影响。",
	})
	_reg({
		"id": "mod_spore_scatter",
		"display_name": "构件「孢囊散射腔」",
		"rarity": RARITY_UNCOMMON,
		"loot_eligible": false,
		"layer": 1,
		"icon_group": "scatter",
		"emblem": "3V",
		"color": Color("#d65a78"),
		"split_fan": {"count": 3, "spread_deg": 32.0, "dose_mult": 0.50},
		"description": "以巨型孢子花的高能孢囊制成的三向分流腔：将液流散射为 3 股扇形射流（32° 散角，每股 50% 剂量）。",
	})
	_reg({
		"id": "mod_alternator",
		"display_name": "构件「轮替阀」",
		"rarity": RARITY_UNCOMMON,
		"layer": 2,
		"category": CAT_ROUTING,
		"ports": TEE_PORTS,
		"kind": "alternator",
		"icon_group": "routing_adv",
		"emblem": "ALT",
		"color": Color(0.48, 0.84, 0.72),
		"stateful": {"kind": "alternator"},
		"description": "交替三通：奇数次施法走一支路，偶数次走另一支路，不平分流量。",
	})
	_reg({
		"id": "mod_pulse_burst",
		"display_name": "构件「脉冲节拍器」",
		"rarity": RARITY_UNCOMMON,
		"layer": 2,
		"icon_group": "timing",
		"emblem": "3X",
		"color": Color(0.54, 0.86, 0.76),
		"burst": {"count": 3, "interval_s": 0.12, "dose_mult": 0.45},
		"description": "将单次发射拆分为间隔 0.12 秒的 3 连发，每发流量 ×0.45。",
	})
	_reg({
		"id": "mod_blood_overdrive",
		"display_name": "构件「血祭高压阀」",
		"rarity": RARITY_UNCOMMON,
		"icon_group": "blood",
		"emblem": "B++",
		"color": Color(0.88, 0.22, 0.34),
		"modifiers": {"cooldown_mult": 0.55, "potency_mult": 1.5, "self_damage_add": 0.022},
		"description": "质量牺牲：施法时按流量比例消耗质量（标准 2.2 kg，可受护甲与节流减免），冷却 ×0.55 且全效果倍率 ×1.5。",
	})
	_reg({
		"id": "mod_conv_burn_shock",
		"display_name": "构件「热电转化腔」",
		"rarity": RARITY_UNCOMMON,
		"layer": 2,
		"icon_group": "convert",
		"emblem": "B>S",
		"color": Color(0.96, 0.84, 0.32),
		"effect_ops": [{"op": "convert", "from": "burning", "to": "shock"}],
		"description": "性质转化：将经过液体中的「燃烧」全量转化为等量「电击」。",
	})
	_reg({
		"id": "mod_conv_heal_dmg",
		"display_name": "构件「逆生转化腔」",
		"rarity": RARITY_UNCOMMON,
		"icon_group": "convert",
		"emblem": "H<>D",
		"color": Color(0.80, 0.44, 0.78),
		"effect_ops": [{"op": "swap", "a": "recovery", "b": "damage_strength"}],
		"description": "性质转化：将经过液体中的「恢复」与「伤害」互相转化。",
	})
	_reg({
		"id": "mod_conv_agi_grav",
		"display_name": "构件「轻重倒置管」",
		"rarity": RARITY_UNCOMMON,
		"layer": 3,
		"icon_group": "convert",
		"emblem": "M>G",
		"color": Color(0.58, 0.52, 0.88),
		"effect_ops": [{"op": "convert", "from": "agility", "to": "gravity"}],
		"description": "性质转化：将经过液体中的「敏捷」全量转化为等量「重力」。",
	})
	_reg({
		"id": "mod_hv_electrode",
		"display_name": "构件「高压电极」",
		"rarity": RARITY_UNCOMMON,
		"layer": 3,
		"icon_group": "shock",
		"emblem": "HV",
		"color": Color(0.96, 0.88, 0.36),
		"hv_electrode": {"min_shock_conc": 0.5, "pierce_bonus": 1, "wet_max_mult": 1.6},
		"description": "电击浓度 ≥ 50% 时弹幕穿透 +1；对潮湿目标造成的麻痹按目标潮湿强度线性增幅（满潮湿 ×1.6）。",
	})
	_reg({
		"id": "mod_accumulator",
		"display_name": "构件「蓄压阀」",
		"rarity": RARITY_UNCOMMON,
		"layer": 3,
		"icon_group": "timing",
		"emblem": "ACC",
		"color": Color(0.58, 0.78, 0.94),
		"stateful": {"kind": "accumulator", "period": 3, "dose_mult": 2.5, "potency_mult": 2.5},
		"description": "前 2 次施法跳过该支路不耗液，第 3 次以 2.5× 流量与 2.5× 倍率爆发喷出。",
	})

	# =========================================================================
	# 4. RARE (+11, alongside nozzle_jet / nozzle_nova = 13)
	# =========================================================================
	_reg({
		"id": "mod_hyper_speed",
		"display_name": "构件「超高速」",
		"rarity": RARITY_RARE,
		"layer": 3,
		"icon_group": "speed",
		"emblem": "V3",
		"color": Color(0.96, 0.78, 0.36),
		"modifiers": {"speed_mult": 2.6},
		"description": "弹速 ×2.6（极速抛投，或将驻留体远距离高速推出）。",
	})
	_reg({
		"id": "coupler_triple",
		"display_name": "构件「三芯封装腔」",
		"rarity": RARITY_RARE,
		"layer": 3,
		"category": CAT_COUPLER,
		"ports": CROSS_PORTS,
		"kind": "coupler_triple",
		"icon_group": "coupler",
		"emblem": "3C",
		"color": Color(0.96, 0.74, 0.34),
		"coupler": {
			"payload_dirs": {
				DIR_UP: "on_hit",
				DIR_DOWN: "on_expire",
			},
		},
		"description": "1×1 三芯封装腔：主路左右贯通，上口接入命中触发（on_hit），下口接入结束触发（on_expire）。",
	})
	_reg({
		"id": "coupler_splash",
		"display_name": "构件「溅射封装腔」",
		"rarity": RARITY_RARE,
		"layer": 2,
		"category": CAT_COUPLER,
		"ports": TEE_PORTS,
		"kind": "coupler_splash",
		"icon_group": "coupler",
		"emblem": "SP",
		"color": Color(0.94, 0.66, 0.38),
		"coupler": {
			"payload_dir": DIR_UP,
			"mode": "on_hit",
			"forced_form": "nova",
		},
		"description": "双芯封装腔变体：上口自由接入任意液体，命中时固定以汽化环（Nova）形态炸开。",
	})
	_reg({
		"id": "mod_concentrate",
		"display_name": "构件「浓缩腔」",
		"rarity": RARITY_RARE,
		"icon_group": "alchemy",
		"emblem": "1.5",
		"color": Color(0.96, 0.76, 0.38),
		"effect_ops": [{"op": "scale_all", "mult": 1.5}],
		"description": "经过液体的所有性质浓度 ×1.5。",
	})
	_reg({
		"id": "mod_double_dmg",
		"display_name": "构件「倍伤」",
		"rarity": RARITY_RARE,
		"icon_group": "damage",
		"emblem": "D2",
		"color": Color(0.98, 0.42, 0.34),
		"effect_ops": [{"op": "mult_channel", "channel": "damage_strength", "mult": 2.0}],
		"description": "经过液体的伤害性质 ×2.0。",
	})
	_reg({
		"id": "mod_homing",
		"display_name": "构件「追踪」",
		"rarity": RARITY_RARE,
		"layer": 4,
		"icon_group": "homing",
		"emblem": "HM",
		"color": Color(0.76, 0.56, 0.98),
		"effect_ops": [{"op": "add_conc", "channel": "homing", "amount": 0.3}],
		"description": "给经过液体附加 30% 追踪制导性质（可与追踪药液叠加）。",
	})
	_reg({
		"id": "mod_chaos",
		"display_name": "构件「混沌」",
		"rarity": RARITY_RARE,
		"layer": 4,
		"icon_group": "chaos",
		"emblem": "??",
		"color": Color(0.86, 0.44, 0.92),
		"effect_ops": [{"op": "chaos", "amount": 0.5}],
		"description": "每次施法给经过液体随机附加 50% 某一种炼金性质。",
	})
	_reg({
		"id": "coupler_drip",
		"display_name": "构件「定时滴落腔」",
		"rarity": RARITY_RARE,
		"layer": 3,
		"category": CAT_COUPLER,
		"ports": TEE_PORTS,
		"kind": "coupler_drip",
		"icon_group": "coupler",
		"emblem": "DRP",
		"color": Color(0.92, 0.70, 0.40),
		"coupler": {
			"payload_dir": DIR_UP,
			"mode": "on_drip",
			"drip_interval_s": 0.25,
		},
		"description": "封装腔变体：外层弹幕飞行途中每 0.25 秒释放一次内封药液。抛射弹沿外层弹幕的发射方向抛出，其他形态向下释放。",
	})
	_reg({
		"id": "mod_purity_res",
		"display_name": "构件「纯度共鸣腔」",
		"rarity": RARITY_RARE,
		"layer": 2,
		"icon_group": "resonance",
		"emblem": "1P",
		"color": Color(0.78, 0.96, 0.98),
		"effect_ops": [{"op": "purity_resonance", "mult": 1.65, "min_conc": 0.01}],
		"description": "经过液体仅含 1 种性质时全效果 ×1.65（忽略 <1% 极微量残留）。",
	})
	_reg({
		"id": "mod_cocktail_res",
		"display_name": "构件「鸡尾酒共鸣腔」",
		"rarity": RARITY_RARE,
		"layer": 4,
		"icon_group": "resonance",
		"emblem": "MIX",
		"color": Color(0.96, 0.58, 0.78),
		"effect_ops": [{"op": "cocktail_resonance", "per_prop_bonus": 0.20, "min_conc": 0.15}],
		"description": "经过液体中每种浓度 ≥ 15% 的不同性质提供 +20% 全效果。",
	})
	_reg({
		"id": "mod_ash",
		"display_name": "构件「灰烬」",
		"rarity": RARITY_RARE,
		"layer": 4,
		"icon_group": "ash",
		"emblem": "ASH",
		"color": Color(0.98, 0.52, 0.22),
		"effect_ops": [{"op": "ash"}],
		"description": "将经过液体的所有性质全量转化为等量的「燃烧」与「伤害」浓度。",
	})
