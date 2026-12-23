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
		"description": "四个方向都能接管，可分流或合流。",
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
		"description": "主弹命中时释放内封药液。默认左右是主路，上口接入另一路药液。",
	})

	# =========================================================================
	# 2. COMMON (18)
	# =========================================================================
	_reg({
		"id": "mod_delay_025",
		"display_name": "构件「延时管」",
		"rarity": RARITY_CRAFTABLE,
		"icon_group": "timing",
		"emblem": "0.25",
		"color": Color(0.70, 0.78, 0.86),
		"modifiers": {"delay_add": 0.25},
		"description": "让这一路晚 0.25 秒发射。",
	})
	_reg({
		"id": "mod_extend",
		"display_name": "构件「延展」",
		"rarity": RARITY_COMMON,
		"icon_group": "extend",
		"emblem": "EX",
		"color": Color(0.56, 0.88, 0.74),
		"modifiers": {"range_mult": 1.25, "scale_mult": 1.25},
		"description": "射程、溅射范围和药球停留时间提高 25%。",
	})
	_reg({
		"id": "mod_speed_up",
		"display_name": "构件「加速」",
		"rarity": RARITY_COMMON,
		"icon_group": "speed",
		"emblem": "V+",
		"color": Color(0.64, 0.88, 0.96),
		"modifiers": {"speed_mult": 1.25},
		"description": "飞弹速度提高 25%。抛投更快落地，悬浮药球会向前滑行。射流不受影响。",
	})
	_reg({
		"id": "mod_pressurize",
		"display_name": "构件「增压」",
		"rarity": RARITY_COMMON,
		"icon_group": "damage",
		"emblem": "P+",
		"color": Color(0.92, 0.56, 0.44),
		"effect_ops": [{"op": "mult_channel", "channel": "damage_strength", "mult": 1.25}],
		"description": "将原有的伤害浓度提高 25%。",
	})
	_reg({
		"id": "mod_high_flow",
		"display_name": "构件「大流量管」",
		"rarity": RARITY_COMMON,
		"icon_group": "flow",
		"emblem": "2X",
		"color": Color(0.54, 0.76, 0.92),
		"modifiers": {"dose_mult": 2.0, "speed_mult": 0.5},
		"description": "每发流量翻倍，消耗的液体也翻倍。飞弹速度减半。",
	})
	_reg({
		"id": "mod_charge",
		"display_name": "构件「蓄力」",
		"rarity": RARITY_COMMON,
		"icon_group": "timing",
		"emblem": "CHG",
		"color": Color(0.86, 0.74, 0.46),
		"modifiers": {"traits": {"charge": true}},
		"description": "点按直接发射，按住蓄力，松开发射。1.5 秒蓄满时，效力为 2.5 倍，弹体直径为 1.8 倍。",
	})
	_reg({
		"id": "mod_heavy_hit",
		"display_name": "构件「重击」",
		"rarity": RARITY_COMMON,
		"icon_group": "damage",
		"emblem": "HVY",
		"color": Color(0.84, 0.48, 0.36),
		"modifiers": {"speed_mult": 0.65},
		"effect_ops": [
			{"op": "add_conc", "channel": "gust", "amount": 1.0},
			{"op": "mult_channel", "channel": "damage_strength", "mult": 1.5},
		],
		"description": "附加 100% 疾风，原有的伤害浓度提高 50%。飞弹速度降低 35%。",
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
		"description": "命中时放出小型火环，含 7% 伤害、20% 燃烧和 100% 收缩。不额外消耗液体。",
	})
	_reg({
		"id": "mod_pierce",
		"display_name": "构件「穿透环」",
		"rarity": RARITY_COMMON,
		"icon_group": "pierce",
		"emblem": "PR",
		"color": Color(0.76, 0.86, 0.94),
		"modifiers": {"pierce_add": 1},
		"description": "飞弹可多穿透 1 个目标。每次命中都能触发内封效果。",
	})
	_reg({
		"id": "mod_throttle",
		"display_name": "构件「节流泵」",
		"rarity": RARITY_COMMON,
		"icon_group": "flow",
		"emblem": "RPM",
		"color": Color(0.62, 0.84, 0.80),
		"modifiers": {"cooldown_mult": 0.5, "dose_mult": 0.55},
		"description": "施法冷却时间减半，每发流量降低 45%。射程不变。",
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
		"description": "施法时把你猛地推向后方。药液附加 15% 伤害和 15% 疾风。",
	})
	_reg({
		"id": "mod_scatter",
		"display_name": "构件「伴生棱镜」",
		"rarity": RARITY_COMMON,
		"icon_group": "companion",
		"emblem": "+2",
		"color": Color(0.74, 0.86, 0.98),
		"modifiers": {"companion": {"angle_deg": 8.0, "power": 0.20}},
		"description": "主弹照常发射，左右各偏 8° 加发一枚效力为 20% 的飞弹。副弹不消耗液体，也不触发内封效果。同一路只生效一次。",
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
		"description": "命中 1.15 秒后，在原命中处引发余震，造成主弹直接伤害的 35%。不额外消耗液体。",
	})
	_reg({
		"id": "mod_ambush",
		"display_name": "构件「蓄势管」",
		"rarity": RARITY_UNCOMMON,
		"icon_group": "ambush",
		"emblem": "1.8",
		"color": Color(0.95, 0.81, 0.40),
		"stateful": {"kind": "idle_charge", "power": 1.8},
		"description": "停火 2.5 秒后，下次施法时这一路的效力提高 80%。同一路只生效一次。",
	})
	_reg({
		"id": "mod_blood_amp",
		"display_name": "构件「失血增幅阀」",
		"rarity": RARITY_COMMON,
		"icon_group": "blood",
		"emblem": "B+",
		"color": Color(0.84, 0.28, 0.36),
		"modifiers": {"potency_mult": 1.35, "self_damage_add": 0.012},
		"description": "效力提高 35%。施法时默认损失 1.2 kg 质量，流量越大损失越多，护甲可减免。",
	})
	_reg({
		"id": "mod_blood_brew",
		"display_name": "构件「血酿导液管」",
		"rarity": RARITY_COMMON,
		"icon_group": "blood",
		"emblem": "B%",
		"color": Color(0.76, 0.26, 0.42),
		"modifiers": {"consume_mult": 0.5, "self_damage_add": 0.008},
		"description": "这一路消耗的液体减半，流量不变。施法时默认损失 0.8 kg 质量，流量越大损失越多，护甲可减免。",
	})
	_reg({
		"id": "mod_conv_wet_frost",
		"display_name": "构件「冷凝转化管」",
		"rarity": RARITY_COMMON,
		"icon_group": "convert",
		"emblem": "W>F",
		"color": Color(0.56, 0.88, 0.98),
		"effect_ops": [{"op": "convert", "from": "wet", "to": "frost"}],
		"description": "将全部潮湿转为等量霜冻。",
	})
	_reg({
		"id": "mod_conv_adh_flam",
		"display_name": "构件「黏火转化管」",
		"rarity": RARITY_COMMON,
		"icon_group": "convert",
		"emblem": "A>O",
		"color": Color(0.86, 0.64, 0.34),
		"effect_ops": [{"op": "convert", "from": "adhesion", "to": "flammable", "fraction": 0.5, "yield": 2.0}, {"op": "add_conc", "channel": "flammable", "amount": 0.15}],
		"description": "消耗一半黏附，获得消耗量 2 倍的易燃。另附加 15% 易燃。",
	})
	_reg({
		"id": "mod_conv_flam_burn",
		"display_name": "构件「助燃喷口」",
		"rarity": RARITY_COMMON,
		"icon_group": "convert",
		"emblem": "O>B",
		"color": Color(0.96, 0.48, 0.24),
		"effect_ops": [{"op": "convert", "from": "flammable", "to": "burning", "yield": 1.5}, {"op": "add_conc", "channel": "burning", "amount": 0.10}],
		"description": "消耗全部易燃，获得消耗量 1.5 倍的燃烧。另附加 10% 燃烧。",
	})
	_reg({
		"id": "mod_nutrient_reflux",
		"display_name": "构件「回流养分管」",
		"rarity": RARITY_COMMON,
		"icon_group": "convert",
		"emblem": "H>%",
		"color": Color(0.46, 0.86, 0.58),
		"effect_ops": [{"op": "reflux_save", "channel": "heal_fraction", "rate": 0.5, "max_save": 0.6}],
		"description": "消耗全部恢复。每 10% 恢复可节省 5% 液体，最多节省 60%。流量不变。",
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
		"modifiers": {"speed_mult": 1.25, "traits": {"accelerate": true}},
		"description": "飞弹初速提高 25%，飞得越远越快。飞满 8 米时，速度达到基础的 3 倍，直接伤害提高 50%。",
	})
	_reg({
		"id": "mod_extend_adv",
		"display_name": "构件「高级延展」",
		"rarity": RARITY_UNCOMMON,
		"icon_group": "extend",
		"emblem": "EX2",
		"color": Color(0.38, 0.90, 0.66),
		"modifiers": {"range_mult": 1.5, "scale_mult": 1.5, "traits": {"grow": true}},
		"description": "射程、溅射范围和药球停留时间提高 50%。飞弹越飞越大，飞满 8 米时直径达到基础的 2 倍。",
	})
	_reg({
		"id": "mod_purify",
		"display_name": "构件「提纯」",
		"rarity": RARITY_UNCOMMON,
		"icon_group": "alchemy",
		"emblem": "PUR",
		"color": Color(0.72, 0.94, 0.88),
		"effect_ops": [{"op": "purify", "reclaim": 0.4}],
		"description": "只保留浓度最高的一种性质。把其余性质的浓度相加，取 40% 加到保留的性质上。",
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
			{"op": "add_conc", "channel": "heal_fraction", "amount": 1.0},
		],
		"description": "附加 50% 伤害和 100% 恢复。被击中的敌人也会回血。",
	})
	_reg({
		"id": "mod_overload_vent",
		"display_name": "构件「过载泄压阀」",
		"rarity": RARITY_UNCOMMON,
		"icon_group": "blood",
		"emblem": "OVL",
		"color": Color(0.92, 0.52, 0.36),
		"modifiers": {"potency_mult": 1.6, "self_leak_dose_add": 0.006},
		"description": "效力提高 60%。施法时少量药液会溅到你身上，流量越大，回溅越多。",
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
		"modifiers": {"traits": {"streak": true}},
		"burst": {"count": 3, "interval_s": 0.16, "dose_mult": 0.50},
		"description": "每隔 0.16 秒发射一发，共 3 发，每发流量减半。连续命中同一目标时，效力依次为 1 倍、1.5 倍、2 倍。",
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
		"modifiers": {"dose_mult": 1.5, "cooldown_mult": 1.3, "pierce_add": 1, "traits": {"penetration": true}},
		"description": "流量提高 50%，施法冷却时间延长 30%。飞弹多穿透 1 个目标，每穿过一个目标，后续效力提高 30%。",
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
		"description": "飞弹速度翻倍，施法冷却时间延长 30%。射流不受速度加成影响。",
	})
	_reg({
		"id": "mod_spore_scatter",
		"display_name": "构件「孢囊散射腔」",
		"rarity": RARITY_UNCOMMON,
		"loot_eligible": false,
		"layer": 1,
		"icon_group": "scatter",
		"emblem": "5V",
		"color": Color("#d65a78"),
		"modifiers": {"traits": {"spores": true}},
		"description": "主弹首次命中时，向四周发射 5 枚效力为 25% 的孢子。多消耗 50% 液体。孢子不会再分裂，同一路只生效一次。",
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
		"description": "两条支路轮流发射，每次施法只走一路，保留全部流量。",
	})
	_reg({
		"id": "mod_pulse_burst",
		"display_name": "构件「脉冲节拍器」",
		"rarity": RARITY_UNCOMMON,
		"layer": 2,
		"icon_group": "timing",
		"emblem": "3X",
		"color": Color(0.54, 0.86, 0.76),
		"modifiers": {"traits": {"pulse": true}},
		"burst": {"count": 3, "interval_s": 0.12, "dose_mult": 0.4},
		"description": "每隔 0.12 秒发射一发，共 3 发，每发流量为原来的 40%。第三发命中时，把前两发对该目标施加的异常状态再施加一半。",
	})
	_reg({
		"id": "mod_blood_overdrive",
		"display_name": "构件「血祭高压阀」",
		"rarity": RARITY_UNCOMMON,
		"icon_group": "blood",
		"emblem": "B++",
		"color": Color(0.88, 0.22, 0.34),
		"modifiers": {"cooldown_mult": 0.55, "potency_mult": 1.5, "self_damage_add": 0.022},
		"description": "施法冷却时间缩短 45%，效力提高 50%。施法时默认损失 2.2 kg 质量，流量越大损失越多，护甲可减免。",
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
		"description": "将全部燃烧转为等量电击。",
	})
	_reg({
		"id": "mod_conv_heal_dmg",
		"display_name": "构件「逆生转化腔」",
		"rarity": RARITY_UNCOMMON,
		"icon_group": "convert",
		"emblem": "H<>D",
		"color": Color(0.80, 0.44, 0.78),
		"effect_ops": [{"op": "swap", "a": "heal_fraction", "b": "damage_strength"}],
		"description": "交换恢复和伤害的浓度。",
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
		"description": "将全部敏捷转为等量重力。",
	})
	_reg({
		"id": "mod_hv_electrode",
		"display_name": "构件「高压电极」",
		"rarity": RARITY_UNCOMMON,
		"layer": 3,
		"icon_group": "shock",
		"emblem": "HV",
		"color": Color(0.96, 0.88, 0.36),
		"effect_ops": [{"op": "add_conc", "channel": "shock", "amount": 0.15}],
		"hv_electrode": {"min_shock_conc": 0.5, "pierce_bonus": 1, "wet_max_mult": 1.6},
		"description": "附加 15% 电击。电击浓度达到 50% 时，飞弹多穿透 1 个目标。目标越潮湿，麻痹越久，最多延长 60%。",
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
		"description": "每 3 次施法只在第 3 次发射，流量和效力各为 2.5 倍。前两次这一路不消耗液体。",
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
		"modifiers": {"speed_mult": 2.6, "traits": {"velocity_pierce": true}},
		"description": "飞弹速度变为 2.6 倍。发射时速度达到基础的 3 倍，可多穿透 1 个目标。",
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
		"description": "主弹可携带两路内封药液。默认上口的药液在命中时释放，下口的在主弹消散时释放。",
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
		"description": "主弹命中时，内封药液从命中处向四周扩散成环。默认从上口接入。",
	})
	_reg({
		"id": "mod_concentrate",
		"display_name": "构件「浓缩腔」",
		"rarity": RARITY_RARE,
		"icon_group": "alchemy",
		"emblem": "1.5",
		"color": Color(0.96, 0.76, 0.38),
		"effect_ops": [{"op": "scale_all", "mult": 1.5}],
		"description": "将药液中每种性质的浓度提高 50%。",
	})
	_reg({
		"id": "mod_double_dmg",
		"display_name": "构件「倍伤」",
		"rarity": RARITY_RARE,
		"icon_group": "damage",
		"emblem": "D2",
		"color": Color(0.98, 0.42, 0.34),
		"effect_ops": [{"op": "mult_channel", "channel": "damage_strength", "mult": 2.0, "diminishing": true}],
		"description": "原有的伤害浓度翻倍。同一路每多装一个，新增的加成减半（2 倍、2.5 倍、2.75 倍…）。",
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
		"description": "附加 30% 追踪，可与药液原有的追踪叠加。",
	})
	_reg({
		"id": "mod_chaos",
		"display_name": "构件「混沌」",
		"rarity": RARITY_RARE,
		"layer": 4,
		"icon_group": "chaos",
		"emblem": "??",
		"color": Color(0.86, 0.44, 0.92),
		"effect_ops": [{"op": "chaos", "amount": 0.5, "repeat_amount": 1.0}],
		"description": "随机附加一种性质，浓度为 50%。若已有这种性质，改为额外附加 100%。",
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
		"description": "主弹飞行时，每 0.25 秒释放一次内封药液。抛投向前，其他形态向下。默认从上口接入。",
	})
	_reg({
		"id": "mod_purity_res",
		"display_name": "构件「纯度共鸣腔」",
		"rarity": RARITY_RARE,
		"layer": 1,
		"icon_group": "resonance",
		"emblem": "1P",
		"color": Color(0.78, 0.96, 0.98),
		"effect_ops": [{"op": "purity_resonance", "mult": 1.65, "min_conc": 0.01}],
		"description": "药液只有一种接触性质时，浓度提高 65%。低于 1% 的残留不计入种类，但也享受加成。",
	})
	_reg({
		"id": "mod_cocktail_res",
		"display_name": "构件「鸡尾酒共鸣腔」",
		"rarity": RARITY_RARE,
		"layer": 1,
		"icon_group": "resonance",
		"emblem": "MIX",
		"color": Color(0.96, 0.58, 0.78),
		"effect_ops": [{"op": "cocktail_resonance", "per_prop_bonus": 0.15, "min_conc": 0.15}],
		"description": "每有一种接触性质的浓度达到 15%，就让所有接触性质的浓度提高 15%。",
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
		"description": "把所有性质的浓度相加，再全部转为燃烧和伤害。两者的浓度都等于原来的总和。",
	})
