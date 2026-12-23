class_name WandAssembly
extends RefCounted

const Mixture = preload("res://scripts/data/mixture.gd")
const _EffectOps = preload("res://scripts/systems/wand_effect_ops.gd")
const _ModuleCatalog = preload("res://scripts/systems/wand_module_catalog.gd")

const STATE_KEY := "wand_assembly"

const DIR_UP := 0
const DIR_RIGHT := 1
const DIR_DOWN := 2
const DIR_LEFT := 3

const DIR_OFFSETS := {
	DIR_UP: Vector2i(0, -1),
	DIR_RIGHT: Vector2i(1, 0),
	DIR_DOWN: Vector2i(0, 1),
	DIR_LEFT: Vector2i(-1, 0),
}

const SIDE_TO_DIR := {
	"up": DIR_UP,
	"right": DIR_RIGHT,
	"down": DIR_DOWN,
	"left": DIR_LEFT,
}

const FALLBACK_LIQUID_COLOR := Color(0.35, 0.86, 0.96)
const MAX_TRACE_STEPS_PER_INLET := 256
const MAX_TRIGGER_DEPTH := 2

const CAT_ROUTING := "routing"
const CAT_CONDITIONER := "conditioner"
const CAT_NOZZLE := "nozzle"
const CAT_COUPLER := "coupler"

const FORM_BOLT := "bolt"
const FORM_LOB := "lob"
const FORM_SPRAY := "spray"
const FORM_JET := "jet"
const FORM_NOVA := "nova"
const FORM_ORB := "orb"
const FORM_GEL_POD := "gel_pod"

const DELIVERY_FORMS := {
	FORM_BOLT: {"label": "液弹", "dose_mult": 1.0, "cooldown_mult": 1.0},
	FORM_LOB: {"label": "抛投", "dose_mult": 1.15, "cooldown_mult": 1.10},
	FORM_SPRAY: {"label": "雾化", "dose_mult": 1.20, "cooldown_mult": 1.05},
	FORM_JET: {"label": "射流", "dose_mult": 1.50, "cooldown_mult": 1.25},
	FORM_NOVA: {"label": "汽化环", "dose_mult": 1.40, "cooldown_mult": 1.30},
	FORM_ORB: {"label": "驻留体", "dose_mult": 1.25, "cooldown_mult": 1.15},
	FORM_GEL_POD: {"label": "凝液囊", "dose_mult": 1.10, "cooldown_mult": 1.15},
}

const MODULE_SPECS := {
	"pipe_straight": {
		"size": Vector2i(1, 1),
		"ports": [DIR_LEFT, DIR_RIGHT],
		"kind": "straight",
		"category": CAT_ROUTING,
		"name": "直通导液管",
	},
	"pipe_elbow": {
		"size": Vector2i(1, 1),
		"ports": [DIR_LEFT, DIR_UP],
		"kind": "elbow",
		"category": CAT_ROUTING,
		"name": "L形弯液管",
	},
	"pipe_tee": {
		"size": Vector2i(1, 1),
		"ports": [DIR_LEFT, DIR_RIGHT, DIR_UP],
		"kind": "tee",
		"category": CAT_ROUTING,
		"name": "T形三通管",
	},
	"nozzle_lob": {
		"size": Vector2i(1, 1),
		"ports": [DIR_LEFT, DIR_RIGHT],
		"kind": "nozzle_lob",
		"category": CAT_NOZZLE,
		"form": FORM_LOB,
		"name": "抛投嘴",
	},
	"nozzle_spray": {
		"size": Vector2i(1, 1),
		"ports": [DIR_LEFT, DIR_RIGHT],
		"kind": "nozzle_spray",
		"category": CAT_NOZZLE,
		"form": FORM_SPRAY,
		"name": "雾化喷嘴",
	},
	"nozzle_jet": {
		"size": Vector2i(1, 1),
		"ports": [DIR_LEFT, DIR_RIGHT],
		"kind": "nozzle_jet",
		"category": CAT_NOZZLE,
		"form": FORM_JET,
		"name": "高压射流嘴",
	},
	"nozzle_nova": {
		"size": Vector2i(1, 1),
		"ports": [DIR_LEFT, DIR_RIGHT],
		"kind": "nozzle_nova",
		"category": CAT_NOZZLE,
		"form": FORM_NOVA,
		"name": "汽化环",
	},
	"nozzle_orb": {
		"size": Vector2i(1, 1),
		"ports": [DIR_LEFT, DIR_RIGHT],
		"kind": "nozzle_orb",
		"category": CAT_NOZZLE,
		"form": FORM_ORB,
		"name": "驻留嘴",
	},
}

static func get_form_label(form: String) -> String:
	var info: Dictionary = DELIVERY_FORMS.get(form, DELIVERY_FORMS[FORM_BOLT])
	return String(info.get("label", "液弹"))

static var _next_module_uid: int = 1


static func opposite_dir(dir: int) -> int:
	return posmod(dir + 2, 4)


static func rotate_dir(dir: int, rot: int) -> int:
	return posmod(dir + rot, 4)


static func dir_offset(dir: int) -> Vector2i:
	return DIR_OFFSETS.get(posmod(dir, 4), Vector2i.ZERO)


static func is_valid_module_id(item_id: String, extra_specs: Dictionary = {}) -> bool:
	if not extra_specs.is_empty() and extra_specs.has(item_id):
		return true
	return _ModuleCatalog.get_all_module_specs().has(item_id)


static func is_module_item(item_id: String, extra_specs: Dictionary = {}) -> bool:
	return is_valid_module_id(item_id, extra_specs)


static func get_module_spec(item_id: String, extra_specs: Dictionary = {}) -> Dictionary:
	if not extra_specs.is_empty() and extra_specs.has(item_id):
		return (extra_specs[item_id] as Dictionary).duplicate(true)
	var all_specs := _ModuleCatalog.get_all_module_specs()
	if all_specs.has(item_id):
		return (all_specs[item_id] as Dictionary).duplicate(true)
	return {}


static func get_rotated_ports(item_id: String, rot: int, extra_specs: Dictionary = {}) -> Array[int]:
	var result: Array[int] = []
	var spec := get_module_spec(item_id, extra_specs)
	if spec.is_empty():
		return result
	var r := posmod(rot, 4)
	var base_ports: Array = spec.get("ports", [])
	for p in base_ports:
		result.append(posmod(int(p) + r, 4))
	return result


static func _default_assembly_for(item_id: String) -> Dictionary:
	if item_id == "ancient_wand":
		return {
			"grid_w": 4,
			"grid_h": 3,
			"inlets": [
				{"id": "inlet_0", "row": 1, "col": 0, "side": "left", "bottle": null},
			],
			"outlet_rows": [0, 1, 2],
			"modules": [
				{
					"uid": "builtin_ancient_tee",
					"item_id": "pipe_tee",
					"col": 1,
					"row": 1,
					"rot": 0,
					"locked": true,
				},
			],
		}
	return {
		"grid_w": 3,
		"grid_h": 3,
		"inlets": [
			{"id": "inlet_0", "row": 1, "col": 0, "side": "left", "bottle": null},
		],
		"outlet_rows": [0, 1, 2],
		"modules": [],
	}


static func ensure_assembly(inst: ItemInstance) -> Dictionary:
	if inst == null:
		return {}
	var def := inst.get_def()
	if def == null or not def.is_wand():
		return {}
	var defaults := _default_assembly_for(inst.item_id)
	if not inst.states.has(STATE_KEY) or not (inst.states[STATE_KEY] is Dictionary):
		inst.states[STATE_KEY] = defaults
		return inst.states[STATE_KEY]
	var asm: Dictionary = inst.states[STATE_KEY]
	if not asm.has("grid_w") or int(asm["grid_w"]) <= 0:
		asm["grid_w"] = defaults["grid_w"]
	if not asm.has("grid_h") or int(asm["grid_h"]) <= 0:
		asm["grid_h"] = defaults["grid_h"]
	if not asm.has("inlets") or not (asm["inlets"] is Array) or (asm["inlets"] as Array).is_empty():
		asm["inlets"] = defaults["inlets"]
	else:
		var inlets: Array = asm["inlets"]
		for i in range(inlets.size()):
			if not (inlets[i] is Dictionary):
				inlets[i] = {"id": "inlet_%d" % i, "row": 1, "col": 0, "side": "left", "bottle": null}
			else:
				var inlet: Dictionary = inlets[i]
				if not inlet.has("id"):
					inlet["id"] = "inlet_%d" % i
				if not inlet.has("row"):
					inlet["row"] = 1
				if not inlet.has("col"):
					inlet["col"] = 0
				if not inlet.has("side"):
					inlet["side"] = "left"
				if not inlet.has("bottle"):
					inlet["bottle"] = null
	if not asm.has("outlet_rows") or not (asm["outlet_rows"] is Array):
		asm["outlet_rows"] = defaults["outlet_rows"]
	if not asm.has("modules") or not (asm["modules"] is Array):
		asm["modules"] = defaults["modules"]
	if not asm.has("cast_counter"):
		asm["cast_counter"] = 0
	return asm


static func get_cast_counter(wand: ItemInstance) -> int:
	var asm := ensure_assembly(wand)
	if asm.is_empty():
		return 0
	return maxi(0, int(asm.get("cast_counter", 0)))


static func advance_cast_counter(wand: ItemInstance) -> int:
	var asm := ensure_assembly(wand)
	if asm.is_empty():
		return 0
	var next_val := maxi(0, int(asm.get("cast_counter", 0))) + 1
	asm["cast_counter"] = next_val
	return next_val


static func create_starter_simple_wand() -> ItemInstance:
	var wand := ItemInstance.new("simple_wand", 1, 100.0)
	ensure_assembly(wand)
	for col in range(3):
		place_module(wand, "pipe_straight", col, 1, 0, false)
	var vial := ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 3.0})
	set_inlet_bottle(wand, vial, 0)
	return wand


# --- Bottle Serialization Helpers ---

static func serialize_bottle(inst: ItemInstance) -> Dictionary:
	if inst == null:
		return {}
	return {
		"item_id": inst.item_id,
		"count": inst.count,
		"durability": inst.durability,
		"contents": inst.contents.duplicate(true),
		"states": inst.states.duplicate(true),
		"surface_channels": inst.surface_channels.duplicate(true),
	}


static func deserialize_bottle(data: Dictionary) -> ItemInstance:
	if data.is_empty():
		return null
	var item_id := String(data.get("item_id", ""))
	if item_id.is_empty():
		return null
	var count := int(data.get("count", 1))
	var durability := float(data.get("durability", 100.0))
	var contents: Dictionary = data.get("contents", {}) if data.get("contents") is Dictionary else {}
	var states: Dictionary = data.get("states", {}) if data.get("states") is Dictionary else {}
	var surface_channels: Dictionary = data.get("surface_channels", {}) if data.get("surface_channels") is Dictionary else {}
	return ItemInstance.new(item_id, count, durability, contents, states, surface_channels)


static func get_inlet_bottle(wand: ItemInstance, inlet_index: int = 0) -> ItemInstance:
	var asm := ensure_assembly(wand)
	if asm.is_empty():
		return null
	var inlets: Array = asm["inlets"]
	if inlet_index < 0 or inlet_index >= inlets.size():
		return null
	var inlet: Dictionary = inlets[inlet_index]
	var bottle_data: Variant = inlet.get("bottle", null)
	if bottle_data is Dictionary and not (bottle_data as Dictionary).is_empty():
		return deserialize_bottle(bottle_data as Dictionary)
	return null


static func set_inlet_bottle(wand: ItemInstance, bottle: ItemInstance, inlet_index: int = 0) -> void:
	var asm := ensure_assembly(wand)
	if asm.is_empty():
		return
	var inlets: Array = asm["inlets"]
	if inlet_index < 0 or inlet_index >= inlets.size():
		return
	var inlet: Dictionary = inlets[inlet_index]
	if bottle == null:
		inlet["bottle"] = null
	else:
		inlet["bottle"] = serialize_bottle(bottle)


static func can_load_as_bottle(item: ItemInstance) -> bool:
	if item == null or item.count != 1:
		return false
	var def := item.get_def()
	return def != null and def.is_container


# --- Module Manipulation Helpers ---

static func _generate_module_uid(modules: Array) -> String:
	var used := {}
	for m in modules:
		if m is Dictionary:
			used[String(m.get("uid", ""))] = true
	while true:
		var candidate := "mod_%d" % _next_module_uid
		_next_module_uid += 1
		if not used.has(candidate):
			return candidate
	return "mod_0"


static func get_module_at(wand: ItemInstance, col: int, row: int) -> Dictionary:
	var asm := ensure_assembly(wand)
	if asm.is_empty():
		return {}
	var modules: Array = asm["modules"]
	for m in modules:
		if m is Dictionary and int(m.get("col", -1)) == col and int(m.get("row", -1)) == row:
			return (m as Dictionary).duplicate(true)
	return {}


static func can_place_module(wand: ItemInstance, item_id: String, col: int, row: int, _rot: int, ignore_uid: String = "") -> bool:
	var asm := ensure_assembly(wand)
	var spec := get_module_spec(item_id)
	if asm.is_empty() or spec.is_empty():
		return false
	var grid_w := int(asm["grid_w"])
	var grid_h := int(asm["grid_h"])
	var size: Vector2i = spec.get("size", Vector2i(1, 1))
	if col < 0 or row < 0 or col + size.x > grid_w or row + size.y > grid_h:
		return false
	var modules: Array = asm["modules"]
	for m in modules:
		if not (m is Dictionary):
			continue
		if not ignore_uid.is_empty() and String(m.get("uid", "")) == ignore_uid:
			continue
		if int(m.get("col", -1)) == col and int(m.get("row", -1)) == row:
			return false
	return true


static func place_module(wand: ItemInstance, item_id: String, col: int, row: int, rot: int, locked: bool = false, uid: String = "") -> Dictionary:
	if not can_place_module(wand, item_id, col, row, rot):
		return {}
	var asm := ensure_assembly(wand)
	var modules: Array = asm["modules"]
	var actual_uid := uid if not uid.is_empty() else _generate_module_uid(modules)
	var entry := {
		"uid": actual_uid,
		"item_id": item_id,
		"col": col,
		"row": row,
		"rot": posmod(rot, 4),
		"locked": locked,
	}
	modules.append(entry)
	return entry.duplicate(true)


static func move_module(wand: ItemInstance, uid: String, new_col: int, new_row: int, new_rot: int) -> bool:
	var asm := ensure_assembly(wand)
	if asm.is_empty() or uid.is_empty():
		return false
	var modules: Array = asm["modules"]
	for m in modules:
		if not (m is Dictionary) or String(m.get("uid", "")) != uid:
			continue
		if bool(m.get("locked", false)):
			return false
		var item_id := String(m.get("item_id", ""))
		if not can_place_module(wand, item_id, new_col, new_row, new_rot, uid):
			return false
		m["col"] = new_col
		m["row"] = new_row
		m["rot"] = posmod(new_rot, 4)
		return true
	return false


static func rotate_module(wand: ItemInstance, col: int, row: int, delta: int = 1) -> bool:
	var asm := ensure_assembly(wand)
	if asm.is_empty():
		return false
	var modules: Array = asm["modules"]
	for m in modules:
		if not (m is Dictionary):
			continue
		if int(m.get("col", -1)) == col and int(m.get("row", -1)) == row:
			if bool(m.get("locked", false)):
				return false
			m["rot"] = posmod(int(m.get("rot", 0)) + delta, 4)
			return true
	return false


static func remove_module_at(wand: ItemInstance, col: int, row: int) -> Dictionary:
	var asm := ensure_assembly(wand)
	if asm.is_empty():
		return {}
	var modules: Array = asm["modules"]
	for i in range(modules.size()):
		var m: Variant = modules[i]
		if not (m is Dictionary):
			continue
		if int(m.get("col", -1)) == col and int(m.get("row", -1)) == row:
			if bool(m.get("locked", false)):
				return {}
			var removed: Dictionary = (m as Dictionary).duplicate(true)
			modules.remove_at(i)
			return removed
	return {}


static func remove_all_unlocked_modules(wand: ItemInstance) -> Array[Dictionary]:
	var removed: Array[Dictionary] = []
	var asm := ensure_assembly(wand)
	if asm.is_empty():
		return removed
	var modules: Array = asm["modules"]
	var kept: Array = []
	for m in modules:
		if not (m is Dictionary):
			continue
		if bool(m.get("locked", false)):
			kept.append(m)
		else:
			removed.append((m as Dictionary).duplicate(true))
	asm["modules"] = kept
	return removed


# --- Circuit Evaluation ---

static func _cell_key(col: int, row: int) -> String:
	return "%d,%d" % [col, row]


static func _edge_key(from_pos: Vector2i, to_pos: Vector2i, is_inlet: bool, is_outlet: bool) -> String:
	return "%d,%d->%d,%d|%d|%d" % [from_pos.x, from_pos.y, to_pos.x, to_pos.y, int(is_inlet), int(is_outlet)]


static func _compute_dominant_color(combined_contents: Dictionary) -> Color:
	var r := 0.0
	var g := 0.0
	var b := 0.0
	var total_weight := 0.0
	for cid in combined_contents:
		var amt := float(combined_contents[cid])
		if amt <= 0.0:
			continue
		var def := Mixture.substance(String(cid))
		if def == null:
			continue
		r += def.color.r * amt
		g += def.color.g * amt
		b += def.color.b * amt
		total_weight += amt
	if total_weight <= 0.000001:
		return FALLBACK_LIQUID_COLOR
	return Color(r / total_weight, g / total_weight, b / total_weight, 1.0)


static func make_initial_packet(inlet_index: int) -> Dictionary:
	return {
		"inlet_weights": {inlet_index: 1.0},
		"flow": 1.0,
		"form": FORM_BOLT,
		"dose_mult": 1.0,
		"consume_mult": 1.0,
		"potency_mult": 1.0,
		"delay_s": 0.0,
		"cooldown_mult": 1.0,
		"durability_mult": 1.0,
		"recoil": 0.0,
		"recoil_sources": {},
		"self_damage": 0.0,
		"self_damage_sources": {},
		"self_leak_dose": 0.0,
		"self_leak_sources": {},
		"alternator_stride": 1,
		"angle_add_deg": 0.0,
		"speed_mult": 1.0,
		"range_mult": 1.0,
		"scale_mult": 1.0,
		"pierce_add": 0,
		"bounce_add": 0,
		"gravity_mult": 1.0,
		"effect_ops": [] as Array[Dictionary],
		"split_fan": {},
		"burst": {},
		"hv_electrode": {},
		"coupler_refs": [] as Array[Dictionary],
	}


static func _clone_packet(packet: Dictionary, next_flow: float = -1.0) -> Dictionary:
	var out := packet.duplicate(true)
	if next_flow >= 0.0:
		var old_flow := maxf(0.000001, float(packet.get("flow", 1.0)))
		var scale := next_flow / old_flow
		out["flow"] = next_flow
		var weights: Dictionary = out.get("inlet_weights", {})
		for k in weights.keys():
			weights[k] = float(weights[k]) * scale
		out["inlet_weights"] = weights
	return out


static func apply_module_to_packet(packet: Dictionary, spec: Dictionary, cell_key: String = "") -> Dictionary:
	var out := _clone_packet(packet)
	if spec.is_empty():
		return out
	var form_override := String(spec.get("form", ""))
	if not form_override.is_empty() and DELIVERY_FORMS.has(form_override):
		out["form"] = form_override
	var mods: Variant = spec.get("modifiers", {})
	if mods is Dictionary and not (mods as Dictionary).is_empty():
		var m: Dictionary = mods
		if m.has("traits"):
			var traits: Dictionary = out.get("traits", {})
			traits.merge(m.traits)
			out["traits"] = traits
		if m.has("companion"):
			out["companion"] = m["companion"]
		if m.has("idle_power") and not out.has("charged"):
			out["charged"] = true
			out["potency_mult"] = float(out["potency_mult"]) * float(m["idle_power"])
		out["dose_mult"] = float(out["dose_mult"]) * float(m.get("dose_mult", 1.0))
		out["consume_mult"] = maxf(0.05, float(out.get("consume_mult", 1.0)) * float(m.get("consume_mult", 1.0)))
		out["potency_mult"] = float(out["potency_mult"]) * float(m.get("potency_mult", 1.0))
		out["delay_s"] = maxf(0.0, float(out["delay_s"]) + float(m.get("delay_add", 0.0)))
		out["cooldown_mult"] = float(out["cooldown_mult"]) * float(m.get("cooldown_mult", 1.0))
		out["durability_mult"] = float(out["durability_mult"]) * float(m.get("durability_mult", 1.0))
		var recoil_add := float(m.get("recoil_add", 0.0))
		var self_dmg_add := float(m.get("self_damage_add", 0.0))
		var self_leak_add := float(m.get("self_leak_dose_add", 0.0))
		out["recoil"] = maxf(0.0, float(out["recoil"]) + recoil_add)
		out["self_damage"] = maxf(0.0, float(out.get("self_damage", 0.0)) + self_dmg_add)
		out["self_leak_dose"] = maxf(0.0, float(out.get("self_leak_dose", 0.0)) + self_leak_add)
		if not cell_key.is_empty():
			if recoil_add > 0.000001:
				var r_src: Dictionary = out.get("recoil_sources", {})
				r_src[cell_key] = recoil_add
				out["recoil_sources"] = r_src
			if self_dmg_add > 0.000001:
				var d_src: Dictionary = out.get("self_damage_sources", {})
				d_src[cell_key] = self_dmg_add
				out["self_damage_sources"] = d_src
			if self_leak_add > 0.000001:
				var l_src: Dictionary = out.get("self_leak_sources", {})
				l_src[cell_key] = self_leak_add
				out["self_leak_sources"] = l_src
		out["angle_add_deg"] = float(out["angle_add_deg"]) + float(m.get("angle_add_deg", 0.0))
		out["speed_mult"] = float(out["speed_mult"]) * float(m.get("speed_mult", 1.0))
		out["range_mult"] = float(out["range_mult"]) * float(m.get("range_mult", 1.0))
		out["scale_mult"] = float(out["scale_mult"]) * float(m.get("scale_mult", 1.0))
		out["pierce_add"] = int(out["pierce_add"]) + int(m.get("pierce_add", 0))
		out["bounce_add"] = int(out["bounce_add"]) + int(m.get("bounce_add", 0))
		out["gravity_mult"] = float(out["gravity_mult"]) * float(m.get("gravity_mult", 1.0))
	var spec_ops: Variant = spec.get("effect_ops", [])
	if spec_ops is Array and not (spec_ops as Array).is_empty():
		var ops: Array[Dictionary] = []
		for existing_op in out.get("effect_ops", []):
			if existing_op is Dictionary:
				ops.append((existing_op as Dictionary).duplicate(true))
		for op in (spec_ops as Array):
			if op is Dictionary:
				ops.append((op as Dictionary).duplicate(true))
		out["effect_ops"] = ops
	var spec_sf: Variant = spec.get("split_fan", {})
	if spec_sf is Dictionary and not (spec_sf as Dictionary).is_empty():
		var sf: Dictionary = spec_sf
		var cur_sf: Dictionary = out.get("split_fan", {}) if out.get("split_fan") is Dictionary else {}
		if cur_sf.is_empty():
			out["split_fan"] = sf.duplicate(true)
		else:
			out["split_fan"] = {
				"count": mini(8, maxi(1, int(cur_sf.get("count", 1))) * maxi(1, int(sf.get("count", 1)))),
				"spread_deg": minf(90.0, float(cur_sf.get("spread_deg", 24.0)) + float(sf.get("spread_deg", 24.0)) * 0.5),
				"dose_mult": float(cur_sf.get("dose_mult", 1.0)) * float(sf.get("dose_mult", 1.0)),
			}
	var spec_burst: Variant = spec.get("burst", {})
	if spec_burst is Dictionary and not (spec_burst as Dictionary).is_empty():
		var b: Dictionary = spec_burst
		var cur_b: Dictionary = out.get("burst", {}) if out.get("burst") is Dictionary else {}
		if cur_b.is_empty():
			out["burst"] = b.duplicate(true)
		else:
			out["burst"] = {
				"count": mini(12, maxi(1, int(cur_b.get("count", 1))) * maxi(1, int(b.get("count", 1)))),
				"interval_s": minf(float(cur_b.get("interval_s", 0.12)), float(b.get("interval_s", 0.12))),
				"dose_mult": float(cur_b.get("dose_mult", 1.0)) * float(b.get("dose_mult", 1.0)),
			}
	var spec_hv: Variant = spec.get("hv_electrode", {})
	if spec_hv is Dictionary and not (spec_hv as Dictionary).is_empty():
		var hv: Dictionary = spec_hv
		var cur_hv: Dictionary = out.get("hv_electrode", {}) if out.get("hv_electrode") is Dictionary else {}
		if cur_hv.is_empty():
			out["hv_electrode"] = hv.duplicate(true)
		else:
			out["hv_electrode"] = {
				"min_shock_conc": minf(float(cur_hv.get("min_shock_conc", 0.5)), float(hv.get("min_shock_conc", 0.5))),
				"pierce_bonus": int(cur_hv.get("pierce_bonus", 0)) + int(hv.get("pierce_bonus", 0)),
				"wet_max_mult": maxf(float(cur_hv.get("wet_max_mult", 1.0)), float(hv.get("wet_max_mult", 1.0))),
			}
	return out


static func _normalize_inlet_shares(inlet_weights: Dictionary) -> Dictionary:
	var total := 0.0
	for k in inlet_weights.keys():
		total += maxf(0.0, float(inlet_weights[k]))
	var shares := {}
	if total <= 0.000001:
		return shares
	for k in inlet_weights.keys():
		var w := maxf(0.0, float(inlet_weights[k]))
		if w > 0.000001:
			shares[int(k)] = w / total
	return shares


static func _copy_effect_ops(raw_ops: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if raw_ops is Array:
		for op in (raw_ops as Array):
			if op is Dictionary:
				out.append((op as Dictionary).duplicate(true))
	return out


static func _make_builtin_delivery_spec(ref: Dictionary) -> Dictionary:
	var b_form := String(ref.get("builtin_form", FORM_NOVA))
	if not DELIVERY_FORMS.has(b_form):
		b_form = FORM_NOVA
	var b_effects: Dictionary = (ref.get("builtin_effects", {}) as Dictionary).duplicate(true)
	var b_dose := maxf(0.01, float(ref.get("builtin_dose", 0.12)))
	return {
		"form": b_form,
		"inlet_shares": {},
		"inlet_indices": [] as Array[int],
		"dose_units": 0.0,
		"consume_dose_units": 0.0,
		"consume_mult": 1.0,
		"builtin_effects": b_effects,
		"builtin_dose": b_dose,
		"power_scale": 1.0,
		"potency_mult": 1.0,
		"delay_s": float(ref.get("delay_s", 0.0)),
		"hit_damage_ratio": float(ref.get("hit_damage_ratio", 0.0)),
		"angle_offset_deg": 0.0,
		"merged_count": 1,
		"pierce_count": 0,
		"effect_ops": [] as Array[Dictionary],
		"self_damage": 0.0,
		"self_leak_dose": 0.0,
		"kinematics": {
			"speed_mult": 1.0,
			"range_mult": 1.0,
			"scale_mult": 1.0,
			"pierce": 0,
			"bounce": 0,
			"gravity_mult": 1.0,
		},
		"triggers": {"on_hit": [] as Array[Dictionary], "on_expire": [] as Array[Dictionary], "on_drip": [] as Array[Dictionary]},
	}


static func _extract_drip_interval(refs: Array, triggers: Dictionary) -> float:
	var best := 0.0
	for ref in refs:
		if ref is Dictionary and String((ref as Dictionary).get("mode", "")) == "on_drip":
			var iv := float((ref as Dictionary).get("drip_interval_s", 0.0))
			if iv > 0.001:
				best = iv if best <= 0.0 else minf(best, iv)
	var drip_list: Variant = triggers.get("on_drip", [])
	if best <= 0.0 and drip_list is Array and not (drip_list as Array).is_empty():
		best = 0.25
	return best


static func _zero_trigger_self_damage(delivery: Dictionary) -> void:
	var triggers: Dictionary = delivery.get("triggers", {})
	for mode in triggers.keys():
		var list: Variant = triggers[mode]
		if list is Array:
			for child in (list as Array):
				if child is Dictionary:
					var cdict: Dictionary = child
					cdict["self_damage"] = 0.0
					_zero_trigger_self_damage(cdict)


static func _expand_delivery_split_and_burst(
	base_spec: Dictionary,
	split_fan: Dictionary,
	burst: Dictionary
) -> Array[Dictionary]:
	var base_dose := float(base_spec.get("dose_units", 0.10))
	var base_angle := float(base_spec.get("angle_offset_deg", 0.0))
	var consume_mult := maxf(0.05, float(base_spec.get("consume_mult", 1.0)))

	var fan_specs: Array[Dictionary] = []
	var split_count := maxi(1, int(split_fan.get("count", 1)))
	if split_count >= 2:
		var spread_deg := float(split_fan.get("spread_deg", 24.0))
		var sf_dose_mult := maxf(0.1, float(split_fan.get("dose_mult", 0.6)))
		var split_dose := maxf(0.02, base_dose * sf_dose_mult)
		var split_consume := split_dose * consume_mult
		for s_idx in range(split_count):
			var t := float(s_idx) / float(split_count - 1)
			var fan_offset := lerpf(-spread_deg * 0.5, spread_deg * 0.5, t)
			var sub_spec := base_spec.duplicate(true)
			sub_spec["dose_units"] = split_dose
			sub_spec["consume_dose_units"] = split_consume
			sub_spec["angle_offset_deg"] = base_angle + fan_offset
			if s_idx > 0:
				sub_spec["self_damage"] = 0.0
				sub_spec["recoil"] = 0.0
				sub_spec["self_leak_dose"] = 0.0
				_zero_trigger_self_damage(sub_spec)
			fan_specs.append(sub_spec)
	else:
		fan_specs.append(base_spec)

	var out: Array[Dictionary] = []
	var burst_count := maxi(1, int(burst.get("count", 1)))
	if burst_count >= 2:
		var burst_interval := maxf(0.02, float(burst.get("interval_s", 0.12)))
		var burst_dose_mult := maxf(0.05, float(burst.get("dose_mult", 0.45)))
		for fan_s in fan_specs:
			var base_fan_dose := float(fan_s.get("dose_units", base_dose))
			var base_fan_delay := float(fan_s.get("delay_s", 0.0))
			var burst_dose := maxf(0.02, base_fan_dose * burst_dose_mult)
			var burst_consume := burst_dose * consume_mult
			for b_idx in range(burst_count):
				var b_spec := fan_s.duplicate(true)
				b_spec["burst_index"] = b_idx % 3
				b_spec["dose_units"] = burst_dose
				b_spec["consume_dose_units"] = burst_consume
				b_spec["delay_s"] = base_fan_delay + float(b_idx) * burst_interval
				if b_idx > 0:
					b_spec["self_damage"] = 0.0
					b_spec["recoil"] = 0.0
					b_spec["self_leak_dose"] = 0.0
					_zero_trigger_self_damage(b_spec)
				out.append(b_spec)
	else:
		for fan_s in fan_specs:
			out.append(fan_s)

	var traits: Dictionary = base_spec.get("traits", {})
	if traits.has("spores"):
		for main in out:
			main["consume_dose_units"] = float(main.consume_dose_units) * 1.5
	# Expand once, after real fan/burst costs and triggers have been computed.
	var companion: Dictionary = base_spec.get("companion", {})
	if not companion.is_empty():
		for i in range(out.size()):
			var main := out[i]
			for sign_dir in [-1.0, 1.0]:
				var side := main.duplicate()
				side["form"] = FORM_BOLT
				side["angle_offset_deg"] = float(main.get("angle_offset_deg", 0.0)) + sign_dir * float(companion["angle_deg"])
				side["power_scale"] = float(main["power_scale"]) * float(companion["power"])
				side["consume_dose_units"] = 0.0
				side["recoil"] = 0.0
				side["self_damage"] = 0.0
				side["self_leak_dose"] = 0.0
				side["triggers"] = {}
				side["drip_interval_s"] = 0.0
				side.erase("companion")
				side["traits"] = traits.duplicate()
				for trait_id in ["spores", "pulse", "streak"]:
					side.traits.erase(trait_id)
				side["is_companion"] = true
				out.append(side)
	return out


static func _build_triggers_from_refs(
	refs: Array,
	coupler_side_packets: Dictionary,
	depth: int,
	visited_couplers: Dictionary
) -> Dictionary:
	var triggers := {"on_hit": [] as Array[Dictionary], "on_expire": [] as Array[Dictionary], "on_drip": [] as Array[Dictionary]}
	if depth >= MAX_TRIGGER_DEPTH:
		return triggers
	for ref in refs:
		if not (ref is Dictionary):
			continue
		var r: Dictionary = ref
		var mode := String(r.get("mode", "on_hit"))
		if r.has("builtin_effects") and r["builtin_effects"] is Dictionary and not (r["builtin_effects"] as Dictionary).is_empty():
			var b_bucket: Array[Dictionary] = triggers.get(mode, [] as Array[Dictionary])
			b_bucket.append(_make_builtin_delivery_spec(r))
			triggers[mode] = b_bucket
			continue
		var ckey := String(r.get("ckey", ""))
		if ckey.is_empty() or visited_couplers.has(ckey) or not coupler_side_packets.has(ckey):
			continue
		var next_visited := visited_couplers.duplicate()
		next_visited[ckey] = true
		var forced_form := String(r.get("forced_form", ""))
		var side_list: Array = coupler_side_packets[ckey]
		var bucket: Array[Dictionary] = triggers.get(mode, [] as Array[Dictionary])
		for sp in side_list:
			if sp is Dictionary:
				var sp_dict: Dictionary = sp as Dictionary
				var child_spec := _packet_to_delivery_spec(sp_dict, coupler_side_packets, depth + 1, next_visited, 0.08)
				if not forced_form.is_empty() and DELIVERY_FORMS.has(forced_form):
					child_spec["form"] = forced_form
				var sp_sf: Dictionary = sp_dict.get("split_fan", {}) if sp_dict.get("split_fan") is Dictionary else {}
				var sp_burst: Dictionary = sp_dict.get("burst", {}) if sp_dict.get("burst") is Dictionary else {}
				var expanded := _expand_delivery_split_and_burst(child_spec, sp_sf, sp_burst)
				for ex_spec in expanded:
					bucket.append(ex_spec)
		triggers[mode] = bucket
	return triggers


static func _packet_to_delivery_spec(
	packet: Dictionary,
	coupler_side_packets: Dictionary,
	depth: int,
	visited_couplers: Dictionary,
	base_dose: float = 0.08
) -> Dictionary:
	var form := String(packet.get("form", FORM_BOLT))
	var form_info: Dictionary = DELIVERY_FORMS.get(form, DELIVERY_FORMS[FORM_BOLT])
	var form_dose_mult := float(form_info.get("dose_mult", 1.0))
	var dose := maxf(0.02, base_dose * float(packet.get("dose_mult", 1.0)) * form_dose_mult)
	var consume_mult := maxf(0.05, float(packet.get("consume_mult", 1.0)))
	var consume_dose := dose * consume_mult
	var potency := maxf(0.1, float(packet.get("potency_mult", 1.0)))
	var shares := _normalize_inlet_shares(packet.get("inlet_weights", {}))
	var inlet_indices: Array[int] = []
	for k in shares.keys():
		inlet_indices.append(int(k))
	inlet_indices.sort()
	var packet_refs: Array = packet.get("coupler_refs", [])
	var triggers := _build_triggers_from_refs(packet_refs, coupler_side_packets, depth, visited_couplers)
	var drip_interval_s := _extract_drip_interval(packet_refs, triggers)
	var hv_electrode: Dictionary = (packet.get("hv_electrode", {}) as Dictionary).duplicate(true) if packet.get("hv_electrode") is Dictionary else {}
	var pkt_dose_mult := maxf(0.1, float(packet.get("dose_mult", 1.0)))
	return {
		"form": form,
		"inlet_shares": shares,
		"inlet_indices": inlet_indices,
		"dose_units": dose,
		"consume_dose_units": consume_dose,
		"consume_mult": consume_mult,
		"power_scale": potency,
		"traits": packet.get("traits", {}),
		"companion": packet.get("companion", {}),
		"potency_mult": potency,
		"delay_s": maxf(0.0, float(packet.get("delay_s", 0.0))),
		"angle_offset_deg": float(packet.get("angle_add_deg", 0.0)),
		"merged_count": 1,
		"pierce_count": maxi(0, int(packet.get("pierce_add", 0))),
		"effect_ops": _copy_effect_ops(packet.get("effect_ops", [])),
		"hv_electrode": hv_electrode,
		"drip_interval_s": drip_interval_s,
		"self_damage": maxf(0.0, float(packet.get("self_damage", 0.0))) * pkt_dose_mult,
		"self_leak_dose": maxf(0.0, float(packet.get("self_leak_dose", 0.0))) * pkt_dose_mult,
		"kinematics": {
			"speed_mult": maxf(0.2, float(packet.get("speed_mult", 1.0))),
			"range_mult": maxf(0.2, float(packet.get("range_mult", 1.0))),
			"scale_mult": maxf(0.3, float(packet.get("scale_mult", 1.0))),
			"pierce": maxi(0, int(packet.get("pierce_add", 0))),
			"bounce": maxi(0, int(packet.get("bounce_add", 0))),
			"gravity_mult": maxf(0.0, float(packet.get("gravity_mult", 1.0))),
		},
		"triggers": triggers,
	}


static func _accumulate_delivery_inlet_doses(delivery: Dictionary, inlet_doses: Dictionary) -> float:
	var dose := maxf(0.0, float(delivery.get("consume_dose_units", delivery.get("dose_units", 0.0))))
	var shares: Dictionary = delivery.get("inlet_shares", {})
	for k in shares.keys():
		var idx := int(k)
		inlet_doses[idx] = float(inlet_doses.get(idx, 0.0)) + dose * float(shares[k])
	var total := dose
	var triggers: Dictionary = delivery.get("triggers", {})
	for mode in triggers.keys():
		var list: Variant = triggers[mode]
		if list is Array:
			for child in (list as Array):
				if child is Dictionary:
					total += _accumulate_delivery_inlet_doses(child as Dictionary, inlet_doses)
	return total


static func _accumulate_delivery_self_damage(delivery: Dictionary) -> float:
	var total := maxf(0.0, float(delivery.get("self_damage", 0.0)))
	var triggers: Dictionary = delivery.get("triggers", {})
	for mode in triggers.keys():
		var list: Variant = triggers[mode]
		if list is Array:
			for child in (list as Array):
				if child is Dictionary:
					total += _accumulate_delivery_self_damage(child as Dictionary)
	return total


static func _apply_reflux_save_to_delivery(wand: ItemInstance, delivery: Dictionary) -> void:
	if wand != null:
		var ops: Array = delivery.get("effect_ops", [])
		var has_reflux := false
		for raw_op in ops:
			if raw_op is Dictionary and String((raw_op as Dictionary).get("op", "")) == "reflux_save":
				has_reflux = true
				break
		if has_reflux:
			var shares: Dictionary = delivery.get("inlet_shares", {})
			var weight_sum := 0.0
			var sim_eff := {}
			for k in shares.keys():
				var idx := int(k)
				var w := maxf(0.0, float(shares[k]))
				if w <= 0.000001:
					continue
				var bottle := get_inlet_bottle(wand, idx)
				if bottle == null or bottle.get_contents_total_units() <= 0.000001:
					continue
				weight_sum += w
				var unit_eff := bottle.get_contents_unit_effects()
				for ch in unit_eff:
					sim_eff[ch] = float(sim_eff.get(ch, 0.0)) + float(unit_eff[ch]) * w
			if weight_sum > 0.000001:
				for ch in sim_eff.keys():
					sim_eff[ch] = float(sim_eff[ch]) / weight_sum
			var res := _EffectOps.apply_ops(sim_eff, 1.0, ops, false)
			var reflux_mult := float(res.get("reflux_mult", 1.0))
			var base_consume := float(delivery.get("consume_dose_units", delivery.get("dose_units", 0.0)))
			delivery["consume_dose_units"] = base_consume * reflux_mult
			delivery["reflux_save_ratio"] = 1.0 - reflux_mult
	var triggers: Dictionary = delivery.get("triggers", {})
	for mode in triggers.keys():
		var list: Variant = triggers[mode]
		if list is Array:
			for child in (list as Array):
				if child is Dictionary:
					_apply_reflux_save_to_delivery(wand, child as Dictionary)


static func _build_streams_from_outlets(
	outlet_map: Dictionary,
	coupler_side_packets: Dictionary = {}
) -> Array[Dictionary]:
	var streams: Array[Dictionary] = []
	if outlet_map.is_empty():
		return streams
	var rows: Array[int] = []
	for row_key in outlet_map.keys():
		rows.append(int(row_key))
	rows.sort()
	var count := rows.size()
	for idx in range(count):
		var row := rows[idx]
		var info: Dictionary = outlet_map[row]
		var merged_count := int(info["merged_count"])
		var flow_ratio := float(info["flow_ratio"])
		var packets: Array = info.get("packets", [])
		var inlet_indices: Array[int] = []
		var seen_inlets: Dictionary = info["inlet_set"]
		for i_key in seen_inlets.keys():
			inlet_indices.append(int(i_key))
		inlet_indices.sort()

		# Aggregate packet properties across branches converging into this outlet row.
		var agg_weights := {}
		var form := FORM_BOLT
		var total_w := 0.0
		var sum_dose_mult := 0.0
		var sum_consume_mult := 0.0
		var sum_potency := 0.0
		var max_delay := 0.0
		var sum_cd_mult := 0.0
		var sum_dur_mult := 0.0
		var sum_recoil := 0.0
		var merged_recoil_sources := {}
		var has_recoil_sources := false
		var max_self_damage := 0.0
		var merged_self_damage_sources := {}
		var has_self_damage_sources := false
		var max_self_leak := 0.0
		var merged_self_leak_sources := {}
		var has_self_leak_sources := false
		var sum_angle_add := 0.0
		var sum_speed := 0.0
		var sum_range := 0.0
		var sum_scale := 0.0
		var sum_gravity := 0.0
		var extra_pierce := 0
		var extra_bounce := 0
		var merged_effect_ops: Array[Dictionary] = []
		var merged_op_counts := {}
		var merged_traits := {}
		var merged_companion := {}
		var merged_split_fan := {}
		var merged_burst := {}
		var merged_hv := {}
		var merged_coupler_refs: Array[Dictionary] = []
		var seen_coupler_ref := {}

		for raw_p in packets:
			if not (raw_p is Dictionary):
				continue
			var p: Dictionary = raw_p
			var w := maxf(0.0001, float(p.get("flow", 1.0)))
			total_w += w
			var p_form := String(p.get("form", FORM_BOLT))
			if p_form != FORM_BOLT:
				form = p_form
			var p_weights: Dictionary = p.get("inlet_weights", {})
			for ik in p_weights.keys():
				agg_weights[int(ik)] = float(agg_weights.get(int(ik), 0.0)) + float(p_weights[ik])
			sum_dose_mult += float(p.get("dose_mult", 1.0)) * w
			sum_consume_mult += float(p.get("consume_mult", 1.0)) * w
			sum_potency += float(p.get("potency_mult", 1.0)) * w
			max_delay = maxf(max_delay, float(p.get("delay_s", 0.0)))
			sum_cd_mult += float(p.get("cooldown_mult", 1.0)) * w
			sum_dur_mult += float(p.get("durability_mult", 1.0)) * w
			sum_recoil += float(p.get("recoil", 0.0))
			var p_r_src: Variant = p.get("recoil_sources", {})
			if p_r_src is Dictionary and not (p_r_src as Dictionary).is_empty():
				has_recoil_sources = true
				for sk in (p_r_src as Dictionary).keys():
					merged_recoil_sources[sk] = float((p_r_src as Dictionary)[sk])
			max_self_damage = maxf(max_self_damage, float(p.get("self_damage", 0.0)))
			var p_d_src: Variant = p.get("self_damage_sources", {})
			if p_d_src is Dictionary and not (p_d_src as Dictionary).is_empty():
				has_self_damage_sources = true
				for sk in (p_d_src as Dictionary).keys():
					merged_self_damage_sources[sk] = float((p_d_src as Dictionary)[sk])
			max_self_leak = maxf(max_self_leak, float(p.get("self_leak_dose", 0.0)))
			var p_l_src: Variant = p.get("self_leak_sources", {})
			if p_l_src is Dictionary and not (p_l_src as Dictionary).is_empty():
				has_self_leak_sources = true
				for sk in (p_l_src as Dictionary).keys():
					merged_self_leak_sources[sk] = float((p_l_src as Dictionary)[sk])
			sum_angle_add += float(p.get("angle_add_deg", 0.0)) * w
			sum_speed += float(p.get("speed_mult", 1.0)) * w
			sum_range += float(p.get("range_mult", 1.0)) * w
			sum_scale += float(p.get("scale_mult", 1.0)) * w
			sum_gravity += float(p.get("gravity_mult", 1.0)) * w
			extra_pierce = maxi(extra_pierce, int(p.get("pierce_add", 0)))
			extra_bounce = maxi(extra_bounce, int(p.get("bounce_add", 0)))
			var p_ops: Array[Dictionary] = _copy_effect_ops(p.get("effect_ops", []))
			if merged_effect_ops.is_empty():
				for op in p_ops:
					var ok := JSON.stringify(op)
					merged_op_counts[ok] = int(merged_op_counts.get(ok, 0)) + 1
					merged_effect_ops.append(op)
			else:
				var local_counts := {}
				for op in p_ops:
					var ok := JSON.stringify(op)
					local_counts[ok] = int(local_counts.get(ok, 0)) + 1
					if int(local_counts[ok]) > int(merged_op_counts.get(ok, 0)):
						merged_op_counts[ok] = int(local_counts[ok])
						merged_effect_ops.append(op)
			merged_traits.merge(p.get("traits", {}))
			if p.has("companion"):
				merged_companion = p["companion"]
			var p_sf: Variant = p.get("split_fan", {})
			if p_sf is Dictionary and not (p_sf as Dictionary).is_empty():
				if merged_split_fan.is_empty() or int((p_sf as Dictionary).get("count", 1)) > int(merged_split_fan.get("count", 1)):
					merged_split_fan = (p_sf as Dictionary).duplicate(true)
			var p_burst: Variant = p.get("burst", {})
			if p_burst is Dictionary and not (p_burst as Dictionary).is_empty():
				if merged_burst.is_empty() or int((p_burst as Dictionary).get("count", 1)) > int(merged_burst.get("count", 1)):
					merged_burst = (p_burst as Dictionary).duplicate(true)
			var p_hv: Variant = p.get("hv_electrode", {})
			if p_hv is Dictionary and not (p_hv as Dictionary).is_empty():
				if merged_hv.is_empty():
					merged_hv = (p_hv as Dictionary).duplicate(true)
				else:
					merged_hv = {
						"min_shock_conc": minf(float(merged_hv.get("min_shock_conc", 0.5)), float((p_hv as Dictionary).get("min_shock_conc", 0.5))),
						"pierce_bonus": maxi(int(merged_hv.get("pierce_bonus", 0)), int((p_hv as Dictionary).get("pierce_bonus", 0))),
						"wet_max_mult": maxf(float(merged_hv.get("wet_max_mult", 1.0)), float((p_hv as Dictionary).get("wet_max_mult", 1.0))),
					}
			for ref in p.get("coupler_refs", []):
				if ref is Dictionary:
					var rk := "%s:%s" % [String(ref.get("ckey", "")), String(ref.get("mode", "on_hit"))]
					if not seen_coupler_ref.has(rk):
						seen_coupler_ref[rk] = true
						merged_coupler_refs.append(ref)

		var inv_w := (1.0 / total_w) if total_w > 0.0001 else 1.0
		var dose_mult := (sum_dose_mult * inv_w) if total_w > 0.0001 else 1.0
		var consume_mult := maxf(0.05, (sum_consume_mult * inv_w) if total_w > 0.0001 else 1.0)
		var potency_mult := (sum_potency * inv_w) if total_w > 0.0001 else 1.0
		var cd_mult := (sum_cd_mult * inv_w) if total_w > 0.0001 else 1.0
		var dur_mult := (sum_dur_mult * inv_w) if total_w > 0.0001 else 1.0
		var angle_add := (sum_angle_add * inv_w) if total_w > 0.0001 else 0.0
		var speed_mult := (sum_speed * inv_w) if total_w > 0.0001 else 1.0
		var range_mult := (sum_range * inv_w) if total_w > 0.0001 else 1.0
		var scale_mult := (sum_scale * inv_w) if total_w > 0.0001 else 1.0
		var gravity_mult := (sum_gravity * inv_w) if total_w > 0.0001 else 1.0

		var form_info: Dictionary = DELIVERY_FORMS.get(form, DELIVERY_FORMS[FORM_BOLT])
		var form_dose_mult := float(form_info.get("dose_mult", 1.0))
		var form_cd_mult := float(form_info.get("cooldown_mult", 1.0))

		var base_dose_units := 0.10
		var merge_power := 1.0
		var merge_pierce := 0
		if merged_count >= 2:
			base_dose_units = 0.14
			merge_power = 1.35 + 0.25 * float(merged_count - 2)
			merge_pierce = merged_count - 1
		elif count > 1:
			base_dose_units = 0.075

		var dose_units := maxf(0.02, base_dose_units * dose_mult * form_dose_mult)
		var consume_dose_units := dose_units * consume_mult
		var power_scale := maxf(0.1, merge_power * potency_mult)
		var pierce_count := maxi(0, merge_pierce + extra_pierce)

		# Outlets translate the launch point; only installed modules change aim.
		var lateral_offset := (float(idx) - float(count - 1) * 0.5) * 0.45

		var inlet_shares := _normalize_inlet_shares(agg_weights)
		if inlet_shares.is_empty() and not inlet_indices.is_empty():
			var eq := 1.0 / float(inlet_indices.size())
			for i_idx in inlet_indices:
				inlet_shares[i_idx] = eq

		var triggers := _build_triggers_from_refs(merged_coupler_refs, coupler_side_packets, 0, {})
		var drip_interval_s := _extract_drip_interval(merged_coupler_refs, triggers)

		var merged_recoil := sum_recoil
		if has_recoil_sources:
			merged_recoil = 0.0
			for sk in merged_recoil_sources.keys():
				merged_recoil += float(merged_recoil_sources[sk])
		var flow_self_scale := maxf(0.1, dose_mult)
		var merged_self_damage := max_self_damage
		if has_self_damage_sources:
			merged_self_damage = 0.0
			for sk in merged_self_damage_sources.keys():
				merged_self_damage += float(merged_self_damage_sources[sk])
		merged_self_damage *= flow_self_scale
		var merged_self_leak := max_self_leak
		if has_self_leak_sources:
			merged_self_leak = 0.0
			for sk in merged_self_leak_sources.keys():
				merged_self_leak += float(merged_self_leak_sources[sk])
		merged_self_leak *= flow_self_scale

		var base_stream := {
			"row": row,
			"flow_ratio": flow_ratio,
			"merged_count": merged_count,
			"inlet_indices": inlet_indices,
			"inlet_shares": inlet_shares,
			"form": form,
			"dose_units": dose_units,
			"consume_dose_units": consume_dose_units,
			"consume_mult": consume_mult,
			"power_scale": power_scale,
			"traits": merged_traits,
			"companion": merged_companion,
			"potency_mult": potency_mult,
			"pierce_count": pierce_count,
			"angle_offset_deg": angle_add,
			"lateral_offset": lateral_offset,
			"delay_s": max_delay,
			"cooldown_mult": cd_mult * form_cd_mult,
			"durability_mult": dur_mult,
			"recoil": merged_recoil,
			"self_damage": merged_self_damage,
			"self_leak_dose": merged_self_leak,
			"effect_ops": merged_effect_ops,
			"hv_electrode": merged_hv,
			"drip_interval_s": drip_interval_s,
			"kinematics": {
				"speed_mult": maxf(0.2, speed_mult),
				"range_mult": maxf(0.2, range_mult),
				"scale_mult": maxf(0.3, scale_mult),
				"pierce": pierce_count,
				"bounce": maxi(0, extra_bounce),
				"gravity_mult": maxf(0.0, gravity_mult),
			},
			"triggers": triggers,
		}

		var expanded_streams := _expand_delivery_split_and_burst(base_stream, merged_split_fan, merged_burst)
		for ex_stream in expanded_streams:
			streams.append(ex_stream)
	return streams


static func _build_cast_plan(streams: Array[Dictionary], is_ready: bool, wand: ItemInstance = null) -> Dictionary:
	var inlet_doses := {}
	var total_dose := 0.0
	var has_streams := not streams.is_empty()
	var max_cd := 0.0 if has_streams else 1.0
	var max_dur := 0.0 if has_streams else 1.0
	var total_recoil := 0.0
	var total_self_damage := 0.0
	for s in streams:
		if wand != null:
			_apply_reflux_save_to_delivery(wand, s)
		total_dose += _accumulate_delivery_inlet_doses(s, inlet_doses)
		total_self_damage += _accumulate_delivery_self_damage(s)
		max_cd = maxf(max_cd, float(s.get("cooldown_mult", 1.0)))
		max_dur = maxf(max_dur, float(s.get("durability_mult", 1.0)))
		total_recoil += float(s.get("recoil", 0.0))
	return {
		"is_ready": is_ready,
		"cooldown_mult": clampf(max_cd, 0.35, 3.0),
		"durability_mult": clampf(max_dur, 0.25, 3.0),
		"recoil": maxf(0.0, total_recoil),
		"self_damage": maxf(0.0, total_self_damage),
		"total_dose_per_shot": total_dose,
		"inlet_doses": inlet_doses,
		"deliveries": streams,
	}


# Trim open ends before routing: a matching neighbour alone must not take a
# share of flow, light up, or occupy a turn on an alternator. Keep inlet and
# outlet ports as external connections, including feeds to coupler side ports.
static func _trim_open_branches(ports_map: Dictionary, inlets: Array, outlet_rows: Dictionary, grid_w: int) -> void:
	var external := {}
	for inlet in inlets:
		var key := _cell_key(int(inlet.col), int(inlet.row))
		var dir: int = SIDE_TO_DIR.get(inlet.side, DIR_LEFT)
		if dir in ports_map.get(key, []):
			external[key] = int(external.get(key, 0)) + 1
	for row in outlet_rows:
		var key := _cell_key(grid_w - 1, row)
		if DIR_RIGHT in ports_map.get(key, []):
			external[key] = int(external.get(key, 0)) + 1
	var neighbours := {}
	var pending: Array[String] = []
	for key in ports_map:
		var pos := String(key).split(",")
		var links: Array[String] = []
		for dir in ports_map[key]:
			var offset := dir_offset(dir)
			var other := _cell_key(int(pos[0]) + offset.x, int(pos[1]) + offset.y)
			if opposite_dir(dir) in ports_map.get(other, []):
				links.append(other)
		neighbours[key] = links
		if links.size() + int(external.get(key, 0)) < 2:
			pending.append(key)
	while not pending.is_empty():
		var key: String = pending.pop_back()
		ports_map.erase(key)
		for other in neighbours[key]:
			neighbours[other].erase(key)
			if neighbours[other].size() + int(external.get(other, 0)) == 1:
				pending.append(other)


static func _trace_circuit_pass(
	inlets: Array,
	active_inlet_set: Dictionary,
	ports_map: Dictionary,
	module_map: Dictionary,
	outlet_row_set: Dictionary,
	grid_w: int,
	grid_h: int,
	is_active_pass: bool,
	cast_counter: int
) -> Dictionary:
	var cells := {}
	var edges: Array[Dictionary] = []
	var edge_seen := {}
	var outlet_map := {}
	var coupler_side := {}
	var has_loop := false
	var accumulator_skipped := false
	var accumulator_charge := 0
	var accumulator_period := 3

	for i in range(inlets.size()):
		if is_active_pass and not active_inlet_set.has(i):
			continue
		var inlet: Dictionary = inlets[i]
		var start_col := int(inlet.get("col", 0))
		var start_row := int(inlet.get("row", 1))
		var side := String(inlet.get("side", "left"))
		var enter_dir: int = SIDE_TO_DIR.get(side, DIR_LEFT)
		var start_key := _cell_key(start_col, start_row)
		if not ports_map.has(start_key):
			continue
		var start_ports: Array[int] = ports_map[start_key]
		if not (enter_dir in start_ports):
			continue

		if is_active_pass:
			var in_from := Vector2i(start_col, start_row) + dir_offset(enter_dir)
			var in_to := Vector2i(start_col, start_row)
			var in_ek := _edge_key(in_from, in_to, true, false)
			if not edge_seen.has(in_ek):
				edge_seen[in_ek] = true
				edges.append({"from": in_from, "to": in_to, "is_inlet": true, "is_outlet": false})

		var stack: Array[Dictionary] = [{
			"col": start_col,
			"row": start_row,
			"enter_dir": enter_dir,
			"packet": make_initial_packet(i),
			"visited_edges": {},
			"visited_cells": {},
		}]
		var steps := 0
		while not stack.is_empty() and steps < MAX_TRACE_STEPS_PER_INLET:
			steps += 1
			var frame: Dictionary = stack.pop_back()
			var col := int(frame["col"])
			var row := int(frame["row"])
			var e_dir := int(frame["enter_dir"])
			var packet: Dictionary = frame["packet"]
			var visited_edges: Dictionary = frame["visited_edges"]
			var visited_cells: Dictionary = frame["visited_cells"]

			var ckey := _cell_key(col, row)
			var dir_edge_key := "%d,%d,%d" % [col, row, e_dir]
			if visited_edges.has(dir_edge_key) or visited_cells.has(ckey):
				has_loop = true
				continue

			var next_visited_edges := visited_edges.duplicate()
			next_visited_edges[dir_edge_key] = true
			var next_visited_cells := visited_cells.duplicate()
			next_visited_cells[ckey] = true

			cells[ckey] = true

			var mod_info: Dictionary = module_map.get(ckey, {})
			var spec: Dictionary = mod_info.get("spec", {})
			var rot := int(mod_info.get("rot", 0))

			var stateful_cfg: Dictionary = spec.get("stateful", {}) if spec.get("stateful") is Dictionary else {}
			var stateful_kind := String(stateful_cfg.get("kind", ""))

			# Coupler handling: builtin single-input, multi-payload, or side-port payload capture.
			var exclude_dirs: Array[int] = []
			if String(spec.get("category", "")) == CAT_COUPLER and spec.get("coupler") is Dictionary:
				var coupler_cfg: Dictionary = spec["coupler"]
				if coupler_cfg.has("builtin_effects"):
					packet = apply_module_to_packet(packet, spec, ckey)
					var b_refs: Array = packet.get("coupler_refs", [])
					var builtin_ref := coupler_cfg.duplicate(true)
					builtin_ref["ckey"] = ckey
					b_refs.append(builtin_ref)
					packet["coupler_refs"] = b_refs
				elif coupler_cfg.has("payload_dirs") and coupler_cfg["payload_dirs"] is Dictionary:
					var pdirs: Dictionary = coupler_cfg["payload_dirs"]
					var captured := false
					for base_d_key in pdirs.keys():
						var r_dir := rotate_dir(int(base_d_key), rot)
						exclude_dirs.append(r_dir)
						if e_dir == r_dir:
							var p_mode := String(pdirs[base_d_key])
							var side_key := "%s|%s" % [ckey, p_mode]
							if not coupler_side.has(side_key):
								coupler_side[side_key] = []
							(coupler_side[side_key] as Array).append(_clone_packet(packet))
							captured = true
					if captured:
						continue
					packet = apply_module_to_packet(packet, spec, ckey)
					var m_refs: Array = packet.get("coupler_refs", [])
					for base_d_key in pdirs.keys():
						var p_mode := String(pdirs[base_d_key])
						var m_ref := {"ckey": "%s|%s" % [ckey, p_mode], "mode": p_mode}
						if coupler_cfg.has("forced_form"):
							m_ref["forced_form"] = String(coupler_cfg["forced_form"])
						if coupler_cfg.has("drip_interval_s"):
							m_ref["drip_interval_s"] = float(coupler_cfg["drip_interval_s"])
						m_refs.append(m_ref)
					packet["coupler_refs"] = m_refs
				else:
					var payload_dir := rotate_dir(int(coupler_cfg.get("payload_dir", DIR_UP)), rot)
					exclude_dirs.append(payload_dir)
					if e_dir == payload_dir:
						if not coupler_side.has(ckey):
							coupler_side[ckey] = []
						(coupler_side[ckey] as Array).append(_clone_packet(packet))
						continue
					else:
						packet = apply_module_to_packet(packet, spec, ckey)
						var refs: Array = packet.get("coupler_refs", [])
						var ref_entry := {"ckey": ckey, "mode": String(coupler_cfg.get("mode", "on_hit"))}
						if coupler_cfg.has("forced_form"):
							ref_entry["forced_form"] = String(coupler_cfg["forced_form"])
						if coupler_cfg.has("drip_interval_s"):
							ref_entry["drip_interval_s"] = float(coupler_cfg["drip_interval_s"])
						refs.append(ref_entry)
						packet["coupler_refs"] = refs
			else:
				packet = apply_module_to_packet(packet, spec, ckey)

			var stride := maxi(1, int(packet.get("alternator_stride", 1)))
			var local_cast_index := int(cast_counter / stride)
			if is_active_pass and stateful_kind == "accumulator":
				var period := maxi(1, int(stateful_cfg.get("period", 3)))
				var phase := posmod(local_cast_index, period)
				if phase != period - 1:
					accumulator_skipped = true
					accumulator_charge = phase + 1
					accumulator_period = period
					continue
				packet["dose_mult"] = float(packet.get("dose_mult", 1.0)) * float(stateful_cfg.get("dose_mult", 2.5))
				packet["potency_mult"] = float(packet.get("potency_mult", 1.0)) * float(stateful_cfg.get("potency_mult", 2.5))

			var ports: Array[int] = ports_map.get(ckey, [] as Array[int])

			var valid_exits: Array[Dictionary] = []
			for exit_dir in ports:
				if exit_dir == e_dir or (exit_dir in exclude_dirs):
					continue
				if exit_dir == DIR_RIGHT and col == grid_w - 1 and outlet_row_set.has(row):
					valid_exits.append({"is_outlet": true, "exit_dir": exit_dir})
				else:
					var offset := dir_offset(exit_dir)
					var nc := col + offset.x
					var nr := row + offset.y
					if nc < 0 or nc >= grid_w or nr < 0 or nr >= grid_h:
						continue
					var nkey := _cell_key(nc, nr)
					if not ports_map.has(nkey):
						continue
					var opp := opposite_dir(exit_dir)
					var nports: Array[int] = ports_map[nkey]
					if opp in nports:
						valid_exits.append({
							"is_outlet": false,
							"exit_dir": exit_dir,
							"nc": nc,
							"nr": nr,
							"n_enter_dir": opp,
						})

			if is_active_pass and stateful_kind == "alternator" and valid_exits.size() >= 2:
				valid_exits.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
					return int(a.get("exit_dir", 0)) < int(b.get("exit_dir", 0))
				)
				var alt_count := valid_exits.size()
				valid_exits = [valid_exits[posmod(local_cast_index, alt_count)]]
				packet["alternator_stride"] = stride * alt_count

			var branch_count := valid_exits.size()
			if branch_count == 0:
				continue
			var child_flow := float(packet.get("flow", 1.0)) / float(branch_count)

			for ex in valid_exits:
				var child_packet := _clone_packet(packet, child_flow)
				if bool(ex["is_outlet"]):
					if is_active_pass:
						var out_from := Vector2i(col, row)
						var out_to := Vector2i(col + 1, row)
						var out_ek := _edge_key(out_from, out_to, false, true)
						if not edge_seen.has(out_ek):
							edge_seen[out_ek] = true
							edges.append({"from": out_from, "to": out_to, "is_inlet": false, "is_outlet": true})
					if not outlet_map.has(row):
						outlet_map[row] = {"flow_ratio": 0.0, "merged_count": 0, "inlet_set": {}, "packets": []}
					outlet_map[row]["flow_ratio"] = float(outlet_map[row]["flow_ratio"]) + child_flow
					outlet_map[row]["merged_count"] = int(outlet_map[row]["merged_count"]) + 1
					(outlet_map[row]["inlet_set"] as Dictionary)[i] = true
					(outlet_map[row]["packets"] as Array).append(child_packet)
				else:
					var nc := int(ex["nc"])
					var nr := int(ex["nr"])
					var n_enter_dir := int(ex["n_enter_dir"])
					var next_edge_key := "%d,%d,%d" % [nc, nr, n_enter_dir]
					var nckey := _cell_key(nc, nr)
					if next_visited_edges.has(next_edge_key) or next_visited_cells.has(nckey):
						has_loop = true
						continue
					if is_active_pass:
						var e_from := Vector2i(col, row)
						var e_to := Vector2i(nc, nr)
						var ek := _edge_key(e_from, e_to, false, false)
						if not edge_seen.has(ek):
							edge_seen[ek] = true
							edges.append({"from": e_from, "to": e_to, "is_inlet": false, "is_outlet": false})
					stack.append({
						"col": nc,
						"row": nr,
						"enter_dir": n_enter_dir,
						"packet": child_packet,
						"visited_edges": next_visited_edges,
						"visited_cells": next_visited_cells,
					})

	return {
		"cells": cells,
		"edges": edges,
		"outlet_map": outlet_map,
		"coupler_side": coupler_side,
		"has_loop": has_loop,
		"accumulator_skipped": accumulator_skipped,
		"accumulator_charge": accumulator_charge,
		"accumulator_period": accumulator_period,
	}


static func uses_manual_charge(wand: ItemInstance) -> bool:
	var candidates := []
	for m in ensure_assembly(wand).modules:
		if m.item_id == "mod_charge":
			candidates.append(_cell_key(m.col, m.row))
	if candidates.is_empty():
		return false
	var lit: Dictionary = evaluate_circuit(wand).lit_cells
	return candidates.any(func(key): return lit.has(key))


static func apply_manual_charge(deliveries: Array, amount: float) -> void:
	for d in deliveries:
		if d.get("traits", {}).has("charge"):
			d.power_scale *= lerpf(1.0, 2.5, amount)
			d.kinematics = d.kinematics.duplicate()
			d.kinematics.scale_mult *= lerpf(1.0, 1.8, amount)
		for children in d.get("triggers", {}).values():
			apply_manual_charge(children, amount)


static func evaluate_circuit(wand: ItemInstance, extra_module_specs: Dictionary = {}, idle_charged := false) -> Dictionary:
	var empty_result := {
		"streams": [] as Array[Dictionary],
		"cast_plan": _build_cast_plan([] as Array[Dictionary], false),
		"lit_cells": {},
		"structural_cells": {},
		"lit_edges": [] as Array[Dictionary],
		"dominant_color": FALLBACK_LIQUID_COLOR,
		"total_liquid_units": 0.0,
		"total_bottle_capacity": 0.0,
		"shots_remaining": 0,
		"total_dose_per_shot": 0.0,
		"has_bottle": false,
		"has_liquid": false,
		"structural_connected": false,
		"is_connected": false,
		"has_loop": false,
		"is_ready": false,
		"status_reason": "未装配引液杖",
	}
	if wand == null:
		return empty_result
	var asm := ensure_assembly(wand)
	if asm.is_empty():
		return empty_result

	var grid_w := int(asm["grid_w"])
	var grid_h := int(asm["grid_h"])
	var inlets: Array = asm["inlets"]
	var outlet_rows_raw: Array = asm["outlet_rows"]
	var outlet_row_set := {}
	for r in outlet_rows_raw:
		outlet_row_set[int(r)] = true

	var ports_map := {}
	var module_map := {}
	var modules: Array = asm["modules"]
	for m in modules:
		if not (m is Dictionary):
			continue
		var c := int(m.get("col", -1))
		var r := int(m.get("row", -1))
		var item_id := String(m.get("item_id", ""))
		var rot := int(m.get("rot", 0))
		var ckey := _cell_key(c, r)
		ports_map[ckey] = get_rotated_ports(item_id, rot, extra_module_specs)
		var module_spec := get_module_spec(item_id, extra_module_specs)
		var stateful: Dictionary = module_spec.get("stateful", {})
		if idle_charged and stateful.get("kind") == "idle_charge":
			module_spec = module_spec.duplicate()
			module_spec["modifiers"] = {"idle_power": stateful["power"]}
		module_map[ckey] = {
			"item_id": item_id,
			"rot": rot,
			"spec": module_spec,
		}

	var has_bottle := false
	var total_liquid_units := 0.0
	var total_bottle_capacity := 0.0
	var combined_contents := {}
	var active_inlet_set := {}
	var inlet_units_map := {}

	for i in range(inlets.size()):
		var bottle := get_inlet_bottle(wand, i)
		if bottle == null:
			continue
		has_bottle = true
		total_bottle_capacity += bottle.get_container_capacity()
		var units := bottle.get_contents_total_units()
		total_liquid_units += units
		inlet_units_map[i] = units
		if units > 0.0001:
			active_inlet_set[i] = true
			for cid in bottle.contents:
				var amt := float(bottle.contents[cid])
				if amt > 0.0:
					combined_contents[cid] = float(combined_contents.get(cid, 0.0)) + amt

	var has_liquid := total_liquid_units > 0.0001
	var dominant_color := _compute_dominant_color(combined_contents)
	var cast_counter := get_cast_counter(wand)

	_trim_open_branches(ports_map, inlets, outlet_row_set, grid_w)
	var structural_trace := _trace_circuit_pass(
		inlets, active_inlet_set, ports_map, module_map, outlet_row_set, grid_w, grid_h, false, cast_counter
	)
	var active_trace := _trace_circuit_pass(
		inlets, active_inlet_set, ports_map, module_map, outlet_row_set, grid_w, grid_h, true, cast_counter
	) if has_liquid else {
		"cells": {},
		"edges": [] as Array[Dictionary],
		"outlet_map": {},
		"coupler_side": {},
		"has_loop": false,
		"accumulator_skipped": false,
	}

	var structural_cells: Dictionary = structural_trace["cells"]
	var lit_cells: Dictionary = active_trace["cells"]
	var lit_edges: Array[Dictionary] = active_trace["edges"]
	var structural_outlet_map: Dictionary = structural_trace["outlet_map"]
	var active_outlet_map: Dictionary = active_trace["outlet_map"]
	var structural_coupler_side: Dictionary = structural_trace["coupler_side"]
	var active_coupler_side: Dictionary = active_trace["coupler_side"]
	var has_loop := bool(structural_trace["has_loop"]) or bool(active_trace["has_loop"])
	var accumulator_skipped := bool(active_trace["accumulator_skipped"])

	var structural_connected := not structural_outlet_map.is_empty()
	var streams := _build_streams_from_outlets(active_outlet_map, active_coupler_side) if has_liquid else ([] as Array[Dictionary])
	var is_connected := (not streams.is_empty() or (accumulator_skipped and structural_connected)) if has_liquid else structural_connected

	var is_ready := false
	var status_reason := ""
	if wand.is_broken():
		status_reason = "引液杖已损坏"
	elif not has_bottle:
		status_reason = "未装入药瓶"
	elif not has_liquid:
		status_reason = "药瓶已空"
	elif not is_connected or (streams.is_empty() and not accumulator_skipped):
		status_reason = "液路未连通至杖尖"
	else:
		is_ready = true
		status_reason = "蓄压充能中" if (streams.is_empty() and accumulator_skipped) else "液路畅通"

	var active_plan := _build_cast_plan(streams, is_ready, wand)
	if streams.is_empty() and accumulator_skipped and is_ready:
		active_plan["accumulator_skipped"] = true
		active_plan["accumulator_charge"] = int(active_trace.get("accumulator_charge", 1))
		active_plan["accumulator_period"] = int(active_trace.get("accumulator_period", 3))
	var total_dose_per_shot := float(active_plan["total_dose_per_shot"])
	if streams.is_empty() and structural_connected:
		var preview_streams := _build_streams_from_outlets(structural_outlet_map, structural_coupler_side)
		var preview_plan := _build_cast_plan(preview_streams, false, wand)
		total_dose_per_shot = float(preview_plan["total_dose_per_shot"])

	var shots_remaining := 0
	if has_liquid and total_dose_per_shot > 0.000001 and not streams.is_empty():
		var inlet_doses: Dictionary = active_plan.get("inlet_doses", {})
		if not inlet_doses.is_empty():
			var min_shots := 999999
			for idx_key in inlet_doses.keys():
				var req := float(inlet_doses[idx_key])
				if req <= 0.000001:
					continue
				var avail := float(inlet_units_map.get(int(idx_key), 0.0))
				min_shots = mini(min_shots, maxi(1, int(ceil(avail / req - 0.0001)))) if avail > 0.000001 else 0
			shots_remaining = min_shots if min_shots < 999999 else 0
		else:
			shots_remaining = maxi(1, int(ceil(total_liquid_units / total_dose_per_shot - 0.0001)))

	return {
		"streams": streams,
		"cast_plan": active_plan,
		"lit_cells": lit_cells,
		"structural_cells": structural_cells,
		"lit_edges": lit_edges,
		"dominant_color": dominant_color,
		"total_liquid_units": total_liquid_units,
		"total_bottle_capacity": total_bottle_capacity,
		"shots_remaining": shots_remaining,
		"total_dose_per_shot": total_dose_per_shot,
		"has_bottle": has_bottle,
		"has_liquid": has_liquid,
		"structural_connected": structural_connected,
		"is_connected": is_connected,
		"has_loop": has_loop,
		"is_ready": is_ready,
		"status_reason": status_reason,
	}


# --- Weight & Mixture Aggregation ---

static func get_assembly_mass(wand: ItemInstance) -> float:
	var asm := ensure_assembly(wand)
	if asm.is_empty():
		return 0.0
	var total := 0.0
	var inlets: Array = asm["inlets"]
	for i in range(inlets.size()):
		var bottle := get_inlet_bottle(wand, i)
		if bottle != null:
			total += bottle.get_total_mass()
	var modules: Array = asm["modules"]
	for m in modules:
		if not (m is Dictionary) or bool(m.get("locked", false)):
			continue
		var def := ItemDatabase.get_item(String(m.get("item_id", "")))
		if def != null:
			total += def.mass_kg
	return total


static func get_total_liquid_units(wand: ItemInstance) -> float:
	var asm := ensure_assembly(wand)
	if asm.is_empty():
		return 0.0
	var total := 0.0
	var inlets: Array = asm["inlets"]
	for i in range(inlets.size()):
		var bottle := get_inlet_bottle(wand, i)
		if bottle != null:
			total += bottle.get_contents_total_units()
	return total


static func get_total_bottle_capacity(wand: ItemInstance) -> float:
	var asm := ensure_assembly(wand)
	if asm.is_empty():
		return 0.0
	var total := 0.0
	var inlets: Array = asm["inlets"]
	for i in range(inlets.size()):
		var bottle := get_inlet_bottle(wand, i)
		if bottle != null:
			total += bottle.get_container_capacity()
	return total


static func get_combined_contents(wand: ItemInstance) -> Dictionary:
	var combined := {}
	var asm := ensure_assembly(wand)
	if asm.is_empty():
		return combined
	var inlets: Array = asm["inlets"]
	for i in range(inlets.size()):
		var bottle := get_inlet_bottle(wand, i)
		if bottle == null:
			continue
		for cid in bottle.contents:
			var amt := float(bottle.contents[cid])
			if amt > 0.0:
				combined[cid] = float(combined.get(cid, 0.0)) + amt
	return combined


static func get_combined_effect_context(wand: ItemInstance) -> Dictionary:
	var asm := ensure_assembly(wand)
	if asm.is_empty():
		return {}
	var inlets: Array = asm["inlets"]
	var has_distilled := false
	var bottles: Array[ItemInstance] = []
	var total_units := 0.0
	for i in range(inlets.size()):
		var bottle := get_inlet_bottle(wand, i)
		if bottle == null:
			continue
		var u := bottle.get_contents_total_units()
		if u <= 0.000001:
			continue
		bottles.append(bottle)
		total_units += u
		if bottle.states.has(ItemInstance.DISTILLED_EFFECTS_STATE):
			has_distilled = true
	if not has_distilled or total_units <= 0.000001:
		return {}
	if bottles.size() == 1:
		return bottles[0].get_effect_context("contents")
	var merged := {}
	for bottle in bottles:
		var u := bottle.get_contents_total_units()
		var unit_eff := bottle.get_contents_unit_effects()
		for ch in unit_eff:
			merged[ch] = float(merged.get(ch, 0.0)) + float(unit_eff[ch]) * (u / total_units)
	for ch in merged.keys():
		if absf(float(merged[ch])) <= 0.000001:
			merged.erase(ch)
	if merged.is_empty():
		return {}
	return {ItemInstance.DISTILLED_EFFECTS_STATE: merged}


static func consume_dose_from_bottles(wand: ItemInstance, total_units: float) -> Dictionary:
	if total_units <= 0.0 or not is_finite(total_units):
		return {}
	var asm := ensure_assembly(wand)
	if asm.is_empty():
		return {}
	var inlets: Array = asm["inlets"]
	var active_entries: Array[Dictionary] = []
	var available_total := 0.0
	for i in range(inlets.size()):
		var bottle := get_inlet_bottle(wand, i)
		if bottle == null:
			continue
		var units := bottle.get_contents_total_units()
		if units > 0.000001:
			active_entries.append({"index": i, "bottle": bottle, "units": units})
			available_total += units
	if available_total <= 0.000001:
		return {}

	var to_take := minf(total_units, available_total)
	var taken_total := {}
	for entry in active_entries:
		var idx := int(entry["index"])
		var bottle: ItemInstance = entry["bottle"]
		var units := float(entry["units"])
		var share := to_take * (units / available_total)
		var sample := bottle.take_sample(share, "contents")
		set_inlet_bottle(wand, bottle, idx)
		for cid in sample:
			var amt := float(sample[cid])
			if amt > 0.0:
				taken_total[cid] = float(taken_total.get(cid, 0.0)) + amt
	return taken_total


static func _annotate_delivery_draw_ratios(delivery: Dictionary, draw_ratios: Dictionary) -> void:
	delivery["_inlet_draw_ratios"] = draw_ratios.duplicate()
	var triggers: Dictionary = delivery.get("triggers", {})
	for mode in triggers.keys():
		var list: Variant = triggers[mode]
		if list is Array:
			for child in (list as Array):
				if child is Dictionary:
					_annotate_delivery_draw_ratios(child as Dictionary, draw_ratios)


static func consume_plan_from_bottles(wand: ItemInstance, cast_plan: Dictionary) -> Dictionary:
	var asm := ensure_assembly(wand)
	if asm.is_empty():
		return {"total_sample": {}, "samples_by_inlet": {}, "contexts_by_inlet": {}, "draw_ratios_by_inlet": {}}
	var inlet_doses: Dictionary = cast_plan.get("inlet_doses", {})
	var samples_by_inlet := {}
	var contexts_by_inlet := {}
	var draw_ratios_by_inlet := {}
	var total_sample := {}

	if bool(cast_plan.get("accumulator_skipped", false)) and inlet_doses.is_empty():
		return {
			"total_sample": {},
			"samples_by_inlet": {},
			"contexts_by_inlet": {},
			"draw_ratios_by_inlet": {},
		}

	if inlet_doses.is_empty():
		var total_dose := maxf(0.01, float(cast_plan.get("total_dose_per_shot", 0.10)))
		var fallback := consume_dose_from_bottles(wand, total_dose)
		return {
			"total_sample": fallback,
			"samples_by_inlet": {},
			"contexts_by_inlet": {},
			"draw_ratios_by_inlet": {},
		}

	var has_partial_draw := false
	for idx_key in inlet_doses.keys():
		var idx := int(idx_key)
		var req := maxf(0.0, float(inlet_doses[idx_key]))
		if req <= 0.000001:
			continue
		var bottle := get_inlet_bottle(wand, idx)
		if bottle == null:
			draw_ratios_by_inlet[idx] = 0.0
			has_partial_draw = true
			continue
		var avail := bottle.get_contents_total_units()
		if avail <= 0.000001:
			draw_ratios_by_inlet[idx] = 0.0
			has_partial_draw = true
			continue
		contexts_by_inlet[idx] = bottle.get_effect_context("contents")
		var sample := bottle.take_sample(minf(req, avail), "contents")
		set_inlet_bottle(wand, bottle, idx)
		var taken := Mixture.total(sample)
		var ratio := clampf(taken / req, 0.0, 1.0)
		draw_ratios_by_inlet[idx] = ratio
		if ratio < 0.9999:
			has_partial_draw = true
		if not sample.is_empty():
			samples_by_inlet[idx] = sample
			for cid in sample:
				var amt := float(sample[cid])
				if amt > 0.0:
					total_sample[cid] = float(total_sample.get(cid, 0.0)) + amt

	if has_partial_draw:
		var deliveries: Variant = cast_plan.get("deliveries", [])
		if deliveries is Array:
			for d in (deliveries as Array):
				if d is Dictionary:
					_annotate_delivery_draw_ratios(d as Dictionary, draw_ratios_by_inlet)

	return {
		"total_sample": total_sample,
		"samples_by_inlet": samples_by_inlet,
		"contexts_by_inlet": contexts_by_inlet,
		"draw_ratios_by_inlet": draw_ratios_by_inlet,
	}


static func build_delivery_payload(
	delivery: Dictionary,
	samples_by_inlet: Dictionary,
	contexts_by_inlet: Dictionary,
	fallback_sample: Dictionary = {},
	fallback_ctx: Dictionary = {}
) -> Dictionary:
	var builtin_eff: Variant = delivery.get("builtin_effects", null)
	if builtin_eff is Dictionary and not (builtin_eff as Dictionary).is_empty():
		return {"sample": {}, "effect_context": {}}
	var shares: Dictionary = delivery.get("inlet_shares", {})
	var target_dose := maxf(0.01, float(delivery.get("dose_units", 0.10)))
	if shares.is_empty() or samples_by_inlet.is_empty():
		return {"sample": fallback_sample.duplicate(true), "effect_context": fallback_ctx.duplicate(true)}

	var active_inlets: Array[int] = []
	var weight_sum := 0.0
	for k in shares.keys():
		var idx := int(k)
		if samples_by_inlet.has(idx) and Mixture.total(samples_by_inlet[idx]) > 0.000001:
			var w := maxf(0.0, float(shares[k]))
			if w > 0.000001:
				active_inlets.append(idx)
				weight_sum += w
	if active_inlets.is_empty() or weight_sum <= 0.000001:
		return {"sample": fallback_sample.duplicate(true), "effect_context": fallback_ctx.duplicate(true)}

	var draw_ratios: Dictionary = delivery.get("_inlet_draw_ratios", {}) if delivery.get("_inlet_draw_ratios") is Dictionary else {}
	var blended_sample := {}
	var has_distilled := false
	var actual_part_doses := {}
	var total_actual_dose := 0.0
	for idx in active_inlets:
		var frac := float(shares[idx]) / weight_sum
		var draw_ratio := clampf(float(draw_ratios.get(idx, 1.0)), 0.0, 1.0)
		var part_dose := target_dose * frac * draw_ratio
		var src_sample: Dictionary = samples_by_inlet[idx]
		var src_total := Mixture.total(src_sample)
		if src_total <= 0.000001 or part_dose <= 0.000001:
			continue
		actual_part_doses[idx] = part_dose
		total_actual_dose += part_dose
		for cid in src_sample:
			var amt := float(src_sample[cid])
			if amt > 0.0:
				blended_sample[cid] = float(blended_sample.get(cid, 0.0)) + part_dose * (amt / src_total)
		var ctx: Dictionary = contexts_by_inlet.get(idx, {})
		if ctx.has(ItemInstance.DISTILLED_EFFECTS_STATE):
			has_distilled = true

	var blended_ctx := {}
	if has_distilled and total_actual_dose > 0.000001:
		if actual_part_doses.size() == 1:
			var only_idx := int(actual_part_doses.keys()[0])
			blended_ctx = (contexts_by_inlet.get(only_idx, {}) as Dictionary).duplicate(true)
		else:
			var merged_eff := {}
			for idx in active_inlets:
				var p_dose := float(actual_part_doses.get(idx, 0.0))
				if p_dose <= 0.000001:
					continue
				var w_frac := p_dose / total_actual_dose
				var src_sample: Dictionary = samples_by_inlet[idx]
				var ctx: Dictionary = contexts_by_inlet.get(idx, {})
				var src_total := maxf(0.000001, Mixture.total(src_sample))
				var unit_eff := InteractionResolver.dose_effects(src_sample, ctx)
				for ch in unit_eff:
					merged_eff[ch] = float(merged_eff.get(ch, 0.0)) + (float(unit_eff[ch]) / src_total) * w_frac
			if not merged_eff.is_empty():
				blended_ctx = {ItemInstance.DISTILLED_EFFECTS_STATE: merged_eff}

	return {"sample": blended_sample, "effect_context": blended_ctx}
