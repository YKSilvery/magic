class_name ItemInstance
extends RefCounted

const Mixture = preload("res://scripts/data/mixture.gd")
const CrackedVial = preload("res://scripts/data/cracked_vial.gd")
const BACKPACK_DRINK_UNITS := 1.0
const MIN_DISTILL_UNITS := 0.05
const DISTILLED_EFFECTS_STATE := "distilled_effects"
const UNBOUNDED_CONCENTRATION_CHANNELS := ["damage_strength", "heal_fraction", "heal", "recovery"]

static var _next_uid: int = 1

var uid: int = 0
var item_id: String = ""
var count: int = 1
var durability: float = 100.0 # 0..100 (for materials: quality/integrity; for equipment: durability)

# The internal carrier channel is always contents, including legacy bowl saves.
# Only additional, explicitly declared channels belong in surface_channels.
var contents: Dictionary = {}
var states: Dictionary = {}
var surface_channels: Dictionary = {}

func _init(p_item_id: String = "", p_count: int = 1, p_durability: float = 100.0,
		p_contents: Dictionary = {}, p_states: Dictionary = {}, p_surface_channels: Dictionary = {}) -> void:
	uid = _next_uid
	_next_uid += 1
	item_id = p_item_id
	count = maxi(p_count, 0)
	durability = clampf(p_durability, 0.0, 100.0)
	contents = p_contents.duplicate(true)
	states = p_states.duplicate(true)
	_normalize_bottle()
	for channel in p_surface_channels:
		if channel != "contents" and get_channel_capacity(channel) > 0.0 and p_surface_channels[channel] is Dictionary:
			surface_channels[channel] = p_surface_channels[channel].duplicate(true)

# A bottle holds one homogeneous solution. Legacy saves and recipe outputs
# enter as ingredients; only the resulting properties and density survive.
func _normalize_bottle() -> void:
	if contents.is_empty():
		return
	var def := get_def()
	if def == null or def.shape_type != "vial" or not def.is_container:
		return
	var units := Mixture.total(contents)
	if units > 0.0:
		contents.assign(Mixture.solution(get_contents_unit_effects(), units, get_contents_mass() / units))

func get_def() -> ItemDefinition:
	return ItemDatabase.get_item(item_id)

func is_broken() -> bool:
	return durability <= 0.001

func get_contents_total_units() -> float:
	var def := get_def()
	if def != null and def.is_wand():
		return WandAssembly.get_total_liquid_units(self)
	return Mixture.total(contents)

func get_channel_capacity(channel: String = "contents") -> float:
	var def := get_def()
	if def == null or count <= 0:
		return 0.0
	if channel == "contents" and def.is_wand():
		return WandAssembly.get_total_bottle_capacity(self)
	var fallback := def.container_capacity if channel == "contents" and def.is_container else 0.0
	var capacity := float(def.channel_capacities.get(channel, fallback))
	return capacity * count if is_finite(capacity) and capacity > 0.0 else 0.0

func get_container_capacity() -> float:
	var def := get_def()
	return get_channel_capacity("contents") if def != null and def.is_container and not def.is_chargeable_weapon() else 0.0

func _parts(channel: String) -> Dictionary:
	return contents if channel == "contents" else surface_channels.get(channel, {})

func get_channel_parts(channel: String = "contents") -> Dictionary:
	return _parts(channel).duplicate(true)

func add_mixture(parts: Dictionary, channel: String = "contents") -> Dictionary:
	var prev_total := get_contents_total_units() if channel == "contents" else 0.0
	var prev_unit := get_contents_unit_effects() if channel == "contents" and states.has(DISTILLED_EFFECTS_STATE) else {}
	var dest := _parts(channel)
	var added := Mixture.add(dest, parts, get_channel_capacity(channel))
	if channel != "contents" and not added.is_empty():
		surface_channels[channel] = dest
	elif channel == "contents" and not added.is_empty() and states.has(DISTILLED_EFFECTS_STATE):
		var added_units := Mixture.total(added)
		var added_effects := InteractionResolver.dose_effects(added, {})
		var next_total := prev_total + added_units
		if next_total > 0.0:
			var merged := {}
			var keys := {}
			for k in prev_unit:
				keys[k] = true
			for k in added_effects:
				keys[k] = true
			for k in keys:
				var val := (prev_total * float(prev_unit.get(k, 0.0)) + float(added_effects.get(k, 0.0))) / next_total
				if val != 0.0:
					merged[k] = val
			states[DISTILLED_EFFECTS_STATE] = merged
	if channel == "contents" and not added.is_empty():
		_normalize_bottle()
	return added

func get_effect_context(channel: String = "contents") -> Dictionary:
	if channel == "contents":
		var def := get_def()
		if def != null and def.is_wand():
			return WandAssembly.get_combined_effect_context(self)
		if states.has(DISTILLED_EFFECTS_STATE) and states[DISTILLED_EFFECTS_STATE] is Dictionary:
			return {DISTILLED_EFFECTS_STATE: Mixture.canonical_properties(states[DISTILLED_EFFECTS_STATE]).duplicate(true)}
	return {}

func get_contents_unit_effects() -> Dictionary:
	var total := get_contents_total_units()
	if total <= 0.0:
		return {}
	var def := get_def()
	if def != null and def.is_wand():
		var ctx := WandAssembly.get_combined_effect_context(self)
		if ctx.has(DISTILLED_EFFECTS_STATE) and ctx[DISTILLED_EFFECTS_STATE] is Dictionary:
			return (ctx[DISTILLED_EFFECTS_STATE] as Dictionary).duplicate(true)
		var wand_effects := InteractionResolver.dose_effects(WandAssembly.get_combined_contents(self), {})
		var wand_per_unit := {}
		for ch in wand_effects:
			var val := float(wand_effects[ch]) / total
			if absf(val) > 0.000001:
				wand_per_unit[ch] = val
		return wand_per_unit
	if states.has(DISTILLED_EFFECTS_STATE) and states[DISTILLED_EFFECTS_STATE] is Dictionary:
		return Mixture.canonical_properties(states[DISTILLED_EFFECTS_STATE]).duplicate(true)
	var effects := InteractionResolver.dose_effects(contents, {})
	var per_unit := {}
	for ch in effects:
		var val := float(effects[ch]) / total
		if val != 0.0:
			per_unit[ch] = val
	return per_unit

func matches_liquid(id: String) -> bool:
	var template := ItemDatabase.get_item(id)
	if template == null or not template.is_liquid or get_contents_total_units() <= 0.0:
		return false
	return Mixture.same_properties(get_contents_unit_effects(), template.effects)

func is_warp_fuel() -> bool:
	return get_container_capacity() > 0.0 and not is_broken() and matches_liquid("fuel")

# Refining can use a diluted dose. Compute the limiting property rather
# than trying to recover the ingredients that produced the solution.
func refinement_units(id: String) -> float:
	var recipe := ItemDatabase.get_item(id)
	if recipe == null or recipe.effects.is_empty():
		return 0.0
	var effects := get_contents_unit_effects()
	var fraction := 1.0
	for key in recipe.effects:
		fraction = minf(fraction, float(effects.get(key, 0.0)) / float(recipe.effects[key]))
	return maxf(0.0, fraction) * get_contents_total_units()

func distill_evaporate(evap_units: float) -> float:
	if evap_units <= 0.0 or not is_finite(evap_units):
		return 0.0
	var old_total := get_contents_total_units()
	if old_total <= MIN_DISTILL_UNITS + 0.000001:
		return 0.0
	var actual := clampf(evap_units, 0.0, old_total - MIN_DISTILL_UNITS)
	if actual <= 0.0:
		return 0.0
	var new_total := old_total - actual
	var scale := old_total / new_total
	var unit_eff := get_contents_unit_effects()
	var next_eff := {}
	for ch in unit_eff:
		var val := float(unit_eff[ch]) * scale
		if not (String(ch) in UNBOUNDED_CONCENTRATION_CHANNELS):
			val = minf(val, 1.0)
		next_eff[ch] = val
	var shrink := new_total / old_total
	for id in contents.keys():
		var next_amt := float(contents[id]) * shrink
		if next_amt <= 0.0:
			contents.erase(id)
		else:
			contents[id] = next_amt
	states[DISTILLED_EFFECTS_STATE] = next_eff
	_normalize_bottle()
	return actual

func take_sample(units: float, channel: String = "contents") -> Dictionary:
	if channel == "contents" and _has_weapon_charge():
		return {}
	return _extract_sample(units, channel)

func take_weapon_charge(units: float) -> Dictionary:
	return _extract_sample(units, "contents") if _has_weapon_charge() else {}

func _has_weapon_charge() -> bool:
	var definition := get_def()
	return definition != null and definition.is_chargeable_weapon()

func _extract_sample(units: float, channel: String) -> Dictionary:
	var parts := _parts(channel)
	var taken := Mixture.take(parts, units)
	if channel != "contents" and parts.is_empty():
		surface_channels.erase(channel)
	elif channel == "contents" and parts.is_empty():
		states.erase(DISTILLED_EFFECTS_STATE)
	return taken

func transfer_to(target: ItemInstance, units: float, from_channel: String = "contents", to_channel: String = "contents") -> Dictionary:
	if target == null or (target == self and from_channel == to_channel):
		return {}
	if from_channel == "contents" and _has_weapon_charge():
		return {}
	var track_distill := (from_channel == "contents" and to_channel == "contents"
		and (states.has(DISTILLED_EFFECTS_STATE) or target.states.has(DISTILLED_EFFECTS_STATE)))
	var src_unit := get_contents_unit_effects() if track_distill else {}
	var dst_old := target.get_contents_total_units() if track_distill else 0.0
	var dst_unit := target.get_contents_unit_effects() if track_distill else {}
	var source := _parts(from_channel)
	var dest := target._parts(to_channel)
	var moved := Mixture.transfer(source, dest, units, target.get_channel_capacity(to_channel))
	if not moved.is_empty():
		if to_channel != "contents":
			target.surface_channels[to_channel] = dest
		if from_channel != "contents" and source.is_empty():
			surface_channels.erase(from_channel)
		elif from_channel == "contents" and source.is_empty():
			states.erase(DISTILLED_EFFECTS_STATE)
		if track_distill:
			var moved_units := Mixture.total(moved)
			var next_total := dst_old + moved_units
			if next_total > 0.0:
				var merged := {}
				var keys := {}
				for k in dst_unit:
					keys[k] = true
				for k in src_unit:
					keys[k] = true
				for k in keys:
					var val := (dst_old * float(dst_unit.get(k, 0.0)) + moved_units * float(src_unit.get(k, 0.0))) / next_total
					if val != 0.0:
						merged[k] = val
				target.states[DISTILLED_EFFECTS_STATE] = merged
		if to_channel == "contents":
			target._normalize_bottle()
	return moved

static func substance_mass(parts: Dictionary) -> float:
	if parts.is_empty():
		return 0.0
	var masses := {}
	for id in parts:
		var def := Mixture.substance(id)
		if def != null:
			masses[id] = def.mass_kg * float(parts[id])
	return Mixture.total(masses)

func get_contents_mass() -> float:
	return substance_mass(contents)

func get_total_mass() -> float:
	var def := get_def()
	var base := def.mass_kg * count if def != null else 0.0
	var extra_wand := WandAssembly.get_assembly_mass(self) if def != null and def.is_wand() else 0.0
	if surface_channels.is_empty():
		return base + get_contents_mass() + extra_wand
	var loads := {"contents": get_contents_mass(), "wand_assembly": extra_wand}
	for channel in surface_channels:
		if channel != "contents":
			loads[channel] = substance_mass(surface_channels[channel])
	return base + Mixture.total(loads)

static func _format_inspection_number(value: float, decimals: int = 2) -> String:
	var mag := absf(value)
	if mag > 0.0 and mag < 0.005:
		return "<0.01" if value > 0.0 else ">-0.01"
	var step := pow(10.0, -decimals)
	var rounded := snappedf(value, step)
	if absf(rounded - roundf(rounded)) < 0.0001:
		return str(int(roundf(rounded)))
	return String.num(rounded, decimals)

static func format_weight(kg: float) -> String:
	if kg > 0.0 and kg < 0.005:
		return "<0.01 kg"
	return "%.2f kg" % snappedf(kg, 0.01)

static func get_inspection_weights(def: ItemDefinition, quantity: int, total_mass: float, contents_mass: float) -> PackedStringArray:
	var lines := PackedStringArray()
	if quantity > 1:
		lines.append("数量 %d · 单件 %s" % [quantity, format_weight(def.mass_kg)])
	var base_mass := def.mass_kg * quantity
	var extra_mass := maxf(0.0, total_mass - base_mass)
	if extra_mass > 0.0000001:
		var label := "空容器" if def.is_container else "物品本体"
		lines.append("%s %s" % [label, format_weight(base_mass)])
		if contents_mass > 0.0:
			lines.append("内容物 %s" % format_weight(contents_mass))
		var surface_mass := extra_mass - contents_mass
		if surface_mass > 0.0000001:
			lines.append("附着物 %s" % format_weight(surface_mass))
	lines.append("%s %s" % ["总重" if quantity > 1 or extra_mass > 0.0000001 else "重量", format_weight(total_mass)])
	return lines

func get_liquid_name(locale: String = "zh_CN") -> String:
	return LiquidNamer.name_for_item(self, locale)

# Short inspection for hover, shared by carried, loaded and loose vessels.
func add_hover_summary(info: Dictionary, contents_text := "") -> void:
	var def := get_def()
	if def == null:
		return
	info.summary = def.description
	if not (def.is_container or def.is_chargeable_weapon() or def.is_wand()):
		return
	var entries := describe_component_entries(get_contents_unit_effects())
	if not entries.is_empty():
		info.summary = contents_text if not contents_text.is_empty() else get_inspection_contents()
		info.summary_entries = entries

func get_inspection_contents() -> String:
	var def := get_def()
	if def != null and def.is_wand():
		return _get_wand_inspection_contents()
	var verb := "充能" if def != null and def.is_chargeable_weapon() else "盛装"
	var total := get_contents_total_units()
	var cap := get_channel_capacity()
	if contents.is_empty() or total <= 0.0:
		return _with_crack_status("%s %s / %s 份 · 空" % [
			verb,
			_format_inspection_number(0.0),
			_format_inspection_number(cap),
		])
	var liq_name := get_liquid_name("zh_CN")
	if liq_name.is_empty():
		liq_name = "炼金溶液"
	var distilled_tag := "（浓缩）" if states.has(DISTILLED_EFFECTS_STATE) else ""
	return _with_crack_status("%s · %s%s %s / %s 份" % [
		verb,
		liq_name,
		distilled_tag,
		_format_inspection_number(total),
		_format_inspection_number(cap),
	])

static func get_crack_seconds(inst: ItemInstance) -> Array[int]:
	var seconds: Array[int] = []
	if inst == null or inst.count <= 0:
		return seconds
	if inst.is_cracked_vial():
		seconds.append(ceili(CrackedVial.get_remaining(inst.states)))
	elif inst.states.has(WandAssembly.STATE_KEY):
		var assembly: Dictionary = inst.states[WandAssembly.STATE_KEY]
		for inlet in assembly.get("inlets", []):
			var bottle: Variant = inlet.get("bottle")
			if bottle is Dictionary and CrackedVial.is_cracked_id(String(bottle.get("item_id", ""))):
				seconds.append(ceili(CrackedVial.get_remaining(bottle.get("states", {}))))
	return seconds

func _with_crack_status(text: String) -> String:
	if not is_cracked_vial() or count <= 0:
		return text
	return text + "\n" + CrackedVial.describe_states(states)

func _get_wand_inspection_contents() -> String:
	var circuit := WandAssembly.evaluate_circuit(self)
	var lines := PackedStringArray()
	if is_broken():
		lines.append("【已损坏】耐久耗尽，无法继续发射")
	var status_line := "回路状态 · %s" % String(circuit["status_reason"])
	var streams: Array = circuit["streams"]
	if not streams.is_empty():
		var merged_any := false
		for s in streams:
			if int(s.get("merged_count", 1)) >= 2:
				merged_any = true
				break
		if streams.size() > 1:
			status_line += "（%d 束）" % streams.size()
		elif merged_any:
			status_line += "（合流聚能）"
		else:
			status_line += "（单束）"
	lines.append(status_line)
	if float(circuit["total_dose_per_shot"]) > 0.0 and not streams.is_empty():
		lines.append("每次施法消耗液体 %s 份" % format_units(circuit["total_dose_per_shot"]))
	if not bool(circuit["has_bottle"]):
		lines.append("弹匣药瓶 · 未装入")
		return "\n".join(lines)
	var asm := WandAssembly.ensure_assembly(self)
	for i in range((asm.get("inlets", []) as Array).size()):
		var inlet_bottle := WandAssembly.get_inlet_bottle(self, i)
		if inlet_bottle != null and inlet_bottle.is_cracked_vial():
			lines.append("弹匣中的%s有裂纹 · %s 后碎裂（仅损失该瓶及瓶中药液）" % [
				inlet_bottle.get_def().display_name, CrackedVial.format_remaining(CrackedVial.get_remaining(inlet_bottle.states))])
	var total_liq := float(circuit["total_liquid_units"])
	var total_cap := float(circuit["total_bottle_capacity"])
	if total_liq <= 0.0001:
		lines.append("弹匣药液 %s / %s 份 · 空" % [
			_format_inspection_number(total_liq),
			_format_inspection_number(total_cap),
		])
		return "\n".join(lines)
	var liq_name := get_liquid_name("zh_CN")
	if liq_name.is_empty():
		liq_name = "炼金溶液"
	var liquid_header := "弹匣药液 · %s %s / %s 份" % [
		liq_name,
		_format_inspection_number(total_liq),
		_format_inspection_number(total_cap),
	]
	if int(circuit["shots_remaining"]) > 0:
		liquid_header += "（余\u00a0%d\u00a0发）" % int(circuit["shots_remaining"])
	lines.append(liquid_header)
	return "\n".join(lines)

func get_inspection_mixture_property_data() -> Dictionary:
	var total := get_contents_total_units()
	if total <= 0.0:
		return {}
	var concentrations := get_contents_unit_effects()
	var entries := describe_component_entries(concentrations)
	if entries.is_empty():
		return {}
	var def := get_def()
	var title := "瓶内液体性质"
	if def != null and def.is_wand():
		title = "弹匣药液性质"
	elif def != null and def.is_chargeable_weapon():
		title = "注能液体性质"
	var is_distilled := get_effect_context("contents").has(DISTILLED_EFFECTS_STATE) if (def != null and def.is_wand()) else states.has(DISTILLED_EFFECTS_STATE)
	if is_distilled:
		title += "（浓缩）"
	return {
		"title": title,
		"is_distilled": is_distilled,
		"entries": entries,
	}

func get_inspection_mixture_properties() -> String:
	var data := get_inspection_mixture_property_data()
	if data.is_empty():
		return ""
	var lines := PackedStringArray([String(data["title"]) + " · 浓度"])
	for entry in data["entries"]:
		lines.append("  · %s %s" % [String(entry["label"]), String(entry["value_text"])])
	lines.append("在「捣药」界面可查看配方、原料和药液性质。")
	return "\n".join(lines)

func get_drink_sample(units: float) -> Dictionary:
	return {} if _has_weapon_charge() else Mixture.sample(contents, units)

static func get_drink_blocker(sample: Dictionary) -> String:
	if Mixture.total(sample) <= 0.0:
		return "容器是空的"
	return ""

func get_inspection_drink(units: float) -> String:
	if contents.is_empty():
		return ""
	var sample := get_drink_sample(units)
	var blocker := get_drink_blocker(sample)
	if not blocker.is_empty():
		return blocker
	var descriptions := describe_dose_effects(InteractionResolver.dose_effects(sample, get_effect_context()))
	if descriptions.is_empty():
		descriptions.append("无额外效果")
	var lines := PackedStringArray(["饮用 %s 份" % _format_inspection_number(Mixture.total(sample))])
	for desc in descriptions:
		lines.append("  · " + desc)
	return "\n".join(lines)

# A vessel describes the material in storage, before any target response.
static func describe_component_entries(properties: Dictionary) -> Array[Dictionary]:
	properties = Mixture.canonical_properties(properties)
	var names := {"heal_fraction": "恢复", InteractionResolver.DAMAGE_STRENGTH: "伤害", InteractionResolver.SHOCK: "电击"}
	names.merge(InteractionResolver.OPERATION_PROPERTIES)
	names.merge(InteractionResolver.INSTANT_PROPERTIES)
	for id: String in SlimeStats.StatusEffects.DISPLAY:
		names[id] = SlimeStats.StatusEffects.DISPLAY[id][0]
	var entries: Array[Dictionary] = []
	for id in names:
		if properties.has(id):
			var raw := float(properties[id])
			entries.append({
				"id": String(id),
				"label": String(names[id]),
				"ratio": raw,
				"value_text": "%s%%" % _format_inspection_number(100.0 * raw),
				"is_percent": true,
			})
	if properties.has("heal"):
		var raw_heal := float(properties.heal)
		entries.append({
			"id": "heal",
			"label": "恢复",
			"ratio": clampf(raw_heal / 20.0, 0.0, 1.0),
			"value_text": format_weight(raw_heal),
			"is_percent": false,
		})
	return entries

static func describe_component(properties: Dictionary) -> PackedStringArray:
	var lines := PackedStringArray()
	for entry in describe_component_entries(properties):
		lines.append("%s %s" % [String(entry["label"]), String(entry["value_text"])])
	return lines

static func describe_dose_effects(properties: Dictionary) -> PackedStringArray:
	properties = Mixture.canonical_properties(properties)
	var descriptions := PackedStringArray()
	var purify := float(properties.get("purify", 0.0))
	if purify > 0.0:
		descriptions.append("当前所有状态减弱 %s%%" % _format_inspection_number(minf(purify, 1.0) * 100.0))
	var healing := float(properties.get("heal", 0.0))
	if healing > 0.0:
		descriptions.append("逐渐恢复 %s" % format_weight(healing))
	var proportional_healing := float(properties.get("heal_fraction", 0.0))
	if proportional_healing > 0.0:
		descriptions.append("逐渐恢复 %s kg 质量" % _format_inspection_number(proportional_healing * GameConfig.SLIME_INITIAL_MASS))
	var damage := InteractionResolver.damage_points(float(properties.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)))
	damage += -minf(0.0, healing) + InteractionResolver.damage_points(-proportional_healing)
	damage += maxf(0.0, float(properties.get("impact", 0.0)))
	if damage > 0.0:
		descriptions.append("造成 %s 点直接伤害" % _format_inspection_number(damage))
	for state in SlimeStats.StatusEffects.DISPLAY:
		var dose := float(properties.get(state, 0.0))
		if dose > 0.0:
			var label: String = SlimeStats.StatusEffects.DISPLAY[state][0]
			descriptions.append("增加 %s%% %s（上限 100%%）" % [_format_inspection_number(dose * 100.0), label])
	var shock := float(properties.get(InteractionResolver.SHOCK, 0.0))
	if shock > 0.0:
		descriptions.append("电击：增加 %s%% 麻痹（上限 100%%）" % _format_inspection_number(shock * 100.0))
	var gust := float(properties.get(InteractionResolver.GUST, 0.0))
	if gust > 0.0:
		descriptions.append("释放 %s%% 疾风击退冲击" % _format_inspection_number(gust * 100.0))
	var homing := float(properties.get(InteractionResolver.HOMING, 0.0))
	if homing > 0.0:
		descriptions.append("赋予弹道 %s%% 追踪制导" % _format_inspection_number(homing * 100.0))
	return descriptions

static func get_inspection_drop(item_id: String, minimum: int, maximum: int) -> String:
	var definition := ItemDatabase.get_item(item_id)
	if definition == null:
		return ""
	var quantity := str(minimum) if minimum == maximum else "%d–%d" % [minimum, maximum]
	return "%s ×%s · 每件 %s" % [definition.display_name, quantity, format_weight(definition.mass_kg)]

static func advance_state_map(state_map: Dictionary, dt: float) -> bool:
	if not is_finite(dt) or dt <= 0.0:
		return false
	var expired := false
	for key in state_map.keys():
		var state: Variant = state_map[key]
		if state is Dictionary and state.has("remaining") and (state.remaining is float or state.remaining is int):
			if state.remaining <= dt:
				state_map.erase(key)
				expired = true
			else:
				state.remaining -= dt
	return expired

# Returns true when anything visible changed (a state expired, a crack stage
# advanced, or a cracked vial shattered). A shattered cracked vial is emptied
# and left with count 0 so every holder drops it; shatter details (including
# cracked bottles lost from a wand's inlets) are appended to `events`.
func advance_states(dt: float, events: Array = []) -> bool:
	var tick := CrackedVial.advance_item_states(item_id, states, dt, events)
	if tick == CrackedVial.TICK_SHATTERED:
		events.append(CrackedVial.make_event(item_id, contents, ""))
		shatter_cracked_vial()
		return true
	return tick != CrackedVial.TICK_NONE

func is_cracked_vial() -> bool:
	return CrackedVial.is_cracked_id(item_id)

func is_shattered() -> bool:
	return is_cracked_vial() and count <= 0

func shatter_cracked_vial() -> void:
	contents.clear()
	surface_channels.clear()
	states.clear()
	count = 0
	durability = 0.0

func has_instance_data() -> bool:
	return not states.is_empty() or not contents.is_empty() or not surface_channels.is_empty()

func get_total_volume() -> float:
	var def := get_def()
	if def == null:
		return 0.0
	return def.volume_units * float(count)

func is_mixed_contents() -> bool:
	return get_contents_unit_effects().size() > 1

# Legacy mortar callers report excess output as overflow. Vessel-to-vessel
# pouring uses transfer_to(), which leaves the excess in its source.
func add_to_container(content_id: String, amount: float) -> Dictionary:
	var accepted := add_mixture({content_id: amount})
	var added := float(accepted.get(content_id, 0.0))
	return {"added": added, "overflow": maxf(amount - added, 0.0), "mixed": is_mixed_contents()}

func empty_container() -> void:
	if not _has_weapon_charge():
		contents.clear()
		states.erase(DISTILLED_EFFECTS_STATE)

static func format_units(amount: float) -> String:
	if amount > 0.0 and amount < 0.005:
		return "<0.01"
	return _format_inspection_number(amount, 2)

func get_contents_summary(precise := false) -> String:
	var total := get_contents_total_units()
	if contents.is_empty() or total <= 0.0:
		return "空"
	var liq_name := get_liquid_name("zh_CN")
	if liq_name.is_empty():
		liq_name = "炼金溶液"
	var amt_str := _format_inspection_number(total) if precise else format_units(total)
	var summary := "%s %s 份" % [liq_name, amt_str]
	if precise:
		var properties := describe_component(get_contents_unit_effects())
		if not properties.is_empty():
			summary += "（每份：" + "，".join(properties) + "）"
	return summary

func can_stack_with(other: ItemInstance) -> bool:
	if other == null or other.item_id != item_id:
		return false
	var def := get_def()
	if def != null and (def.is_mortar_tool or def.max_stack <= 1):
		return false
	if has_instance_data() or other.has_instance_data():
		return false
	return absf(other.durability - durability) < 0.01

func duplicate_split(split_count: int) -> ItemInstance:
	var actual := mini(split_count, count)
	if actual <= 0:
		return null
	var fraction := float(actual) / count
	var separated := ItemInstance.new(item_id, actual, durability, {}, states)
	for channel in surface_channels.keys() + ["contents"]:
		var parts := _parts(channel)
		var units := INF if actual == count else Mixture.total(parts) * fraction
		var taken := _extract_sample(units, channel)
		if channel == "contents":
			separated.contents = taken
		elif not taken.is_empty():
			separated.surface_channels[channel] = taken
	count -= actual
	if count == 0:
		states.clear()
	return separated
