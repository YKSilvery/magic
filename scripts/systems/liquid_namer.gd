class_name LiquidNamer
extends RefCounted

const DEFAULT_DATA_PATH := "res://data/liquid_archetypes.json"
const CACHE_MAX_SIZE := 512

const DEFAULT_PROPERTY_ORDER := [
	"damage_strength", "heal_fraction", "burning", "frost", "wet",
	"adhesion", "flammable", "agility", "extension", "contraction",
	"homing", "gust", "gravity", "brittle", "shock", "blind", "armor",
]

const EXTRA_CANONICAL_RECIPES := [
	{
		"id": "spore_toxin",
		"zh_CN": "孢子毒浆",
		"en": "Spore Toxin",
		"tier": "canonical",
		"effects": {"damage_strength": 0.55, "adhesion": 0.70, "blind": 0.70},
	},
	{
		"id": "concentrated_spore_elixir",
		"zh_CN": "浓孢蚀液",
		"en": "Concentrated Spore Slurry",
		"tier": "canonical",
		"effects": {"damage_strength": 0.80, "adhesion": 0.90, "blind": 0.90},
	},
]

static var _loaded: bool = false
static var _loaded_path: String = ""

static var _prop_order: PackedStringArray = PackedStringArray()
static var _prop_index: Dictionary = {}
static var _prop_count: int = 0

static var _magnitude_weight: float = 1.0
static var _cosine_weight: float = 0.65
static var _presence_weight: float = 0.45
static var _total_conc_weight: float = 0.35
static var _active_threshold: float = 0.04

static var _archetypes: Array[Dictionary] = []
static var _water_entry: Dictionary = {}

# Flattened anchor tables for <0.2ms pure-GDScript inference
static var _anchor_count: int = 0
static var _anchor_vectors: PackedFloat32Array = PackedFloat32Array()
static var _anchor_norms: PackedFloat32Array = PackedFloat32Array()
static var _anchor_sums: PackedFloat32Array = PackedFloat32Array()
static var _anchor_active_masks: PackedInt32Array = PackedInt32Array()
static var _anchor_arch_idx: PackedInt32Array = PackedInt32Array()
static var _anchor_bias: PackedFloat32Array = PackedFloat32Array()

# Fingerprint -> classification Dictionary cache
static var _classify_cache: Dictionary = {}
static var _item_cache: Dictionary = {}


static func ensure_loaded() -> void:
	if _loaded:
		return
	reload_data(DEFAULT_DATA_PATH)


static func get_archetype_count() -> int:
	ensure_loaded()
	return _archetypes.size()


static func get_anchor_count() -> int:
	ensure_loaded()
	return _anchor_count


static func reload_data(path: String = DEFAULT_DATA_PATH) -> bool:
	_loaded = true
	_loaded_path = path
	_classify_cache.clear()
	_item_cache.clear()
	_archetypes.clear()
	_water_entry = {
		"id": "water",
		"zh_CN": "清水",
		"en": "Clear Water",
		"tier": "base",
		"distance": 0.0,
	}
	_anchor_count = 0
	_anchor_vectors = PackedFloat32Array()
	_anchor_norms = PackedFloat32Array()
	_anchor_sums = PackedFloat32Array()
	_anchor_active_masks = PackedInt32Array()
	_anchor_arch_idx = PackedInt32Array()
	_anchor_bias = PackedFloat32Array()

	_magnitude_weight = 1.0
	_cosine_weight = 0.65
	_presence_weight = 0.45
	_total_conc_weight = 0.35
	_active_threshold = 0.04
	_set_property_order(DEFAULT_PROPERTY_ORDER)

	if not FileAccess.file_exists(path):
		return false
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var raw_text := file.get_as_text()
	file.close()
	if raw_text.strip_edges().is_empty():
		return false

	var parsed: Variant = JSON.parse_string(raw_text)
	if not (parsed is Dictionary):
		return false
	var data: Dictionary = parsed

	var order_var: Variant = data.get("property_order", null)
	if order_var is Array and not (order_var as Array).is_empty():
		_set_property_order(order_var as Array)

	var metric_var: Variant = data.get("metric", null)
	if metric_var is Dictionary:
		var m: Dictionary = metric_var
		_magnitude_weight = float(m.get("magnitude_weight", _magnitude_weight))
		_cosine_weight = float(m.get("cosine_weight", _cosine_weight))
		_presence_weight = float(m.get("presence_weight", _presence_weight))
		_total_conc_weight = float(m.get("total_conc_weight", _total_conc_weight))
		_active_threshold = float(m.get("active_threshold", _active_threshold))

	var arch_list_var: Variant = data.get("archetypes", null)
	if not (arch_list_var is Array):
		return false
	var arch_list: Array = arch_list_var

	# First pass: count anchors and collect archetypes
	var total_anchors := 0
	var parsed_archs: Array[Dictionary] = []
	for item in arch_list:
		if not (item is Dictionary):
			continue
		var a: Dictionary = item
		var aid := String(a.get("id", ""))
		if aid.is_empty():
			continue
		var names_var: Variant = a.get("names", {})
		var names: Dictionary = names_var if names_var is Dictionary else {}
		var zh_name := String(names.get("zh_CN", aid))
		var en_name := String(names.get("en", zh_name))
		var tier := String(a.get("tier", "base"))
		var bias := float(a.get("priority_bias", 0.0))
		var anchors_var: Variant = a.get("anchors", [])
		var anchors: Array = anchors_var if anchors_var is Array else []
		if aid == "water":
			_water_entry = {
				"id": aid,
				"zh_CN": zh_name,
				"en": en_name,
				"tier": tier,
				"distance": 0.0,
			}
		var arch_entry := {
			"id": aid,
			"zh_CN": zh_name,
			"en": en_name,
			"tier": tier,
			"priority_bias": bias,
			"anchors": anchors,
		}
		parsed_archs.append(arch_entry)
		for anc in anchors:
			if anc is Dictionary:
				total_anchors += 1

	_archetypes.resize(parsed_archs.size())
	_anchor_count = total_anchors
	_anchor_vectors.resize(total_anchors * _prop_count)
	_anchor_norms.resize(total_anchors)
	_anchor_sums.resize(total_anchors)
	_anchor_active_masks.resize(total_anchors)
	_anchor_arch_idx.resize(total_anchors)
	_anchor_bias.resize(total_anchors)

	var a_idx := 0
	for i in range(parsed_archs.size()):
		var entry: Dictionary = parsed_archs[i]
		_archetypes[i] = {
			"id": entry["id"],
			"zh_CN": entry["zh_CN"],
			"en": entry["en"],
			"tier": entry["tier"],
			"priority_bias": entry["priority_bias"],
		}
		var bias: float = entry["priority_bias"]
		var anchors: Array = entry["anchors"]
		for anc_var in anchors:
			if not (anc_var is Dictionary):
				continue
			var anc: Dictionary = anc_var
			var base := a_idx * _prop_count
			var sum_sq := 0.0
			var sum_v := 0.0
			var mask := 0
			for p in range(_prop_count):
				var pname := _prop_order[p]
				var v := maxf(0.0, float(anc.get(pname, 0.0)))
				_anchor_vectors[base + p] = v
				sum_sq += v * v
				sum_v += v
				if v > _active_threshold and p < 31:
					mask |= (1 << p)
			_anchor_norms[a_idx] = sqrt(sum_sq)
			_anchor_sums[a_idx] = sum_v
			_anchor_active_masks[a_idx] = mask
			_anchor_arch_idx[a_idx] = i
			_anchor_bias[a_idx] = bias
			a_idx += 1

	return _anchor_count > 0


static func _set_property_order(order_arr: Array) -> void:
	_prop_order = PackedStringArray()
	_prop_index.clear()
	for i in range(order_arr.size()):
		var pname := String(order_arr[i])
		_prop_order.append(pname)
		_prop_index[pname] = i
	_prop_count = _prop_order.size()


static func _popcount32(x: int) -> int:
	var v := x
	v = v - ((v >> 1) & 0x55555555)
	v = (v & 0x33333333) + ((v >> 2) & 0x33333333)
	return (((v + (v >> 4)) & 0x0F0F0F0F) * 0x01010101) >> 24


static func _build_query_vector(effects: Dictionary) -> PackedFloat32Array:
	var q := PackedFloat32Array()
	q.resize(_prop_count)
	if effects.is_empty():
		return q
	effects = ItemInstance.Mixture.canonical_properties(effects)
	var heal_scale := float(GameConfig.SLIME_INITIAL_MASS)
	if heal_scale <= 0.0:
		heal_scale = 100.0
	for k in effects:
		var key := String(k)
		var val := float(effects[k])
		if key == "heal":
			var hf_idx: int = _prop_index.get("heal_fraction", -1)
			if hf_idx >= 0:
				q[hf_idx] += val / heal_scale
		elif _prop_index.has(key):
			var idx: int = _prop_index[key]
			q[idx] += val
	for i in range(_prop_count):
		if q[i] < 0.0:
			q[i] = 0.0
	return q


static func _fingerprint_query(q: PackedFloat32Array) -> String:
	var parts := PackedStringArray()
	for i in range(q.size()):
		var v := q[i]
		if v > 0.0001:
			parts.append("%d:%d" % [i, roundi(v * 10000.0)])
	return "|".join(parts)


static func classify_effects(effects: Dictionary) -> Dictionary:
	ensure_loaded()
	if effects.is_empty():
		return _water_entry.duplicate()

	var q := _build_query_vector(effects)
	var sum_q := 0.0
	var sum_sq_q := 0.0
	var max_q := 0.0
	var q_mask := 0
	for i in range(_prop_count):
		var v := q[i]
		sum_q += v
		sum_sq_q += v * v
		if v > max_q:
			max_q = v
		if v > _active_threshold and i < 31:
			q_mask |= (1 << i)

	if max_q <= 0.0001:
		return _water_entry.duplicate()

	var fp := _fingerprint_query(q)
	if _classify_cache.has(fp):
		return (_classify_cache[fp] as Dictionary).duplicate()

	var best_extra_dist := 0.08
	var best_extra: Dictionary = {}
	for extra_var in EXTRA_CANONICAL_RECIPES:
		var extra: Dictionary = extra_var
		var extra_q := _build_query_vector(extra["effects"] as Dictionary)
		var extra_mask := 0
		var diff_sq := 0.0
		for p in range(_prop_count):
			var ev := extra_q[p]
			if ev > _active_threshold and p < 31:
				extra_mask |= (1 << p)
			var d := q[p] - ev
			diff_sq += d * d
		if extra_mask == q_mask:
			var edist := sqrt(diff_sq)
			if edist < best_extra_dist:
				best_extra_dist = edist
				best_extra = extra
	if not best_extra.is_empty():
		var extra_res := {
			"id": String(best_extra["id"]),
			"zh_CN": String(best_extra["zh_CN"]),
			"en": String(best_extra["en"]),
			"tier": String(best_extra.get("tier", "canonical")),
			"distance": best_extra_dist,
		}
		if _classify_cache.size() >= CACHE_MAX_SIZE:
			_classify_cache.clear()
		_classify_cache[fp] = extra_res
		return extra_res.duplicate()

	if _anchor_count <= 0:
		var fallback := {
			"id": "alchemical_solution",
			"zh_CN": "炼金溶液",
			"en": "Alchemical Solution",
			"tier": "base",
			"distance": 0.0,
		}
		return fallback

	var norm_q := sqrt(sum_sq_q)
	var use_bitmask := _prop_count <= 30
	var best_dist := INF
	var best_arch_idx := 0

	var w_mag := _magnitude_weight
	var w_cos := _cosine_weight
	var w_pres := _presence_weight
	var w_tot := _total_conc_weight
	var act_thr := _active_threshold
	var n_props := _prop_count

	for a_idx in range(_anchor_count):
		var base := a_idx * n_props
		var diff_sq := 0.0
		var dot_qa := 0.0
		for p in range(n_props):
			var qv := q[p]
			var av := _anchor_vectors[base + p]
			var d := qv - av
			diff_sq += d * d
			dot_qa += qv * av

		var mag_dist := sqrt(diff_sq)
		var norm_a := _anchor_norms[a_idx]
		var cos_dist := 1.0
		if norm_q > 1.0e-6 and norm_a > 1.0e-6:
			var cos_sim := clampf(dot_qa / (norm_q * norm_a), -1.0, 1.0)
			cos_dist = 1.0 - cos_sim

		var sym_diff := 0
		var union_cnt := 0
		if use_bitmask:
			var a_mask := _anchor_active_masks[a_idx]
			sym_diff = _popcount32(q_mask ^ a_mask)
			union_cnt = _popcount32(q_mask | a_mask)
		else:
			for p in range(n_props):
				var qa := q[p] > act_thr
				var aa := _anchor_vectors[base + p] > act_thr
				if qa or aa:
					union_cnt += 1
					if qa != aa:
						sym_diff += 1

		var pres_dist := float(sym_diff) / float(maxi(1, union_cnt))
		var total_dist := absf(sum_q - _anchor_sums[a_idx])
		var dist := (
			w_mag * mag_dist
			+ w_cos * cos_dist
			+ w_pres * pres_dist
			+ w_tot * total_dist
			+ _anchor_bias[a_idx]
		)

		if dist < best_dist:
			best_dist = dist
			best_arch_idx = _anchor_arch_idx[a_idx]

	var arch: Dictionary = _archetypes[best_arch_idx]
	var result := {
		"id": String(arch["id"]),
		"zh_CN": String(arch["zh_CN"]),
		"en": String(arch["en"]),
		"tier": String(arch["tier"]),
		"distance": best_dist,
	}

	if _classify_cache.size() >= CACHE_MAX_SIZE:
		_classify_cache.clear()
	_classify_cache[fp] = result
	return result.duplicate()


static func name_for_effects(effects: Dictionary, locale: String = "zh_CN") -> String:
	var res := classify_effects(effects)
	if res.has(locale):
		return String(res[locale])
	return String(res.get("zh_CN", ""))


static func name_for_item(inst: ItemInstance, locale: String = "zh_CN") -> String:
	if inst == null or inst.get_contents_total_units() <= 0.0001:
		return ""
	ensure_loaded()
	var effects := inst.get_contents_unit_effects()
	var q := _build_query_vector(effects)
	var fp := _fingerprint_query(q)
	var uid := inst.uid
	if _item_cache.has(uid):
		var cached: Dictionary = _item_cache[uid]
		if String(cached.get("fp", "")) == fp:
			var cls: Dictionary = cached["res"]
			return String(cls.get(locale, cls.get("zh_CN", "")))
	var res := classify_effects(effects)
	if _item_cache.size() >= CACHE_MAX_SIZE:
		_item_cache.clear()
	_item_cache[uid] = {"fp": fp, "res": res}
	return String(res.get(locale, res.get("zh_CN", "")))


static func get_visual_palette(effects: Dictionary) -> Dictionary:
	ensure_loaded()
	var folded := {}
	effects = ItemInstance.Mixture.canonical_properties(effects)
	var heal_scale := float(GameConfig.SLIME_INITIAL_MASS)
	if heal_scale <= 0.0:
		heal_scale = 100.0
	for k in effects:
		var key := String(k)
		var val := float(effects[k])
		if key == "heal":
			folded["heal_fraction"] = float(folded.get("heal_fraction", 0.0)) + val / heal_scale
		else:
			folded[key] = float(folded.get(key, 0.0)) + val

	var top1_id := ""
	var top1_val := 0.0
	var top2_id := ""
	var top2_val := 0.0
	var total_conc := 0.0
	var max_ch := 0.0

	for k in folded:
		var v := maxf(0.0, float(folded[k]))
		if v <= 0.0001:
			continue
		total_conc += v
		if v > max_ch:
			max_ch = v
		if v > top1_val:
			top2_id = top1_id
			top2_val = top1_val
			top1_id = String(k)
			top1_val = v
		elif v > top2_val:
			top2_id = String(k)
			top2_val = v

	if total_conc <= 0.0001:
		return {
			"primary": Color("#74c7e8"),
			"secondary": Color("#a8e4f7"),
			"total_conc": 0.0,
			"shimmer": false,
			"has_secondary": false,
		}

	var primary := UIPanelStyle.property_bar_color(top1_id)
	var has_secondary := top2_val > 0.0001 and not top2_id.is_empty()
	var secondary := UIPanelStyle.property_bar_color(top2_id) if has_secondary else primary.lightened(0.24)
	var shimmer := total_conc >= 1.35 or max_ch > 1.05
	return {
		"primary": primary,
		"secondary": secondary,
		"total_conc": total_conc,
		"shimmer": shimmer,
		"has_secondary": has_secondary,
	}
