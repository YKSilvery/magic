extends RefCounted

# Samples must remain self-contained through pouring, wand shots and RPCs.
# A stock ID is shorthand for an exact standard profile, never provenance.
const PROFILE := "solution:"
static var _profiles := {}
static var _standards := {}

# Liquid and wand effects use heal_fraction. Older solutions can carry an
# additional recovery component. Actor status/save data keeps its own timer.
static func canonical_properties(effects: Dictionary) -> Dictionary:
	if not effects.has("recovery"):
		return effects
	var result := effects.duplicate()
	var fraction := float(result.get("heal_fraction", 0.0)) + float(result["recovery"])
	result.erase("recovery")
	if fraction == 0.0:
		result.erase("heal_fraction")
	else:
		result["heal_fraction"] = fraction
	return result

static func same_properties(a: Dictionary, b: Dictionary) -> bool:
	for key in a:
		var value := float(a[key])
		if not is_finite(value) or (not b.has(key) and value != 0.0):
			return false
	for key in b:
		if absf(float(a.get(key, 0.0)) - float(b[key])) > 1e-12:
			return false
	return true

static func solution(effects: Dictionary, units: float, density: float) -> Dictionary:
	if units <= 0.0:
		return {}
	effects = canonical_properties(effects)
	if _standards.is_empty():
		for id in ItemDatabase.get_liquid_ids_for_layer(999):
			var def := ItemDatabase.get_item(id)
			# Equal concentrations can have different densities (e.g. gravity liquids).
			if not _standards.has(def.effects):
				_standards[def.effects] = []
			_standards[def.effects].append(def)
	for standard: ItemDefinition in _standards.get(effects, []):
		if absf(standard.mass_kg - density) < 1e-12:
			return {standard.id: units}
	var key := PROFILE + JSON.stringify([density, effects], "", true, true)
	return {key: units}

static func substance(key: String) -> ItemDefinition:
	if not key.begins_with(PROFILE):
		return ItemDatabase.get_item(key)
	if _profiles.has(key):
		return _profiles[key]
	if key.length() > 4096:
		return null
	var data: Variant = JSON.parse_string(key.substr(PROFILE.length()))
	if not data is Array or data.size() != 2 or not data[0] is float or not is_finite(data[0]) or data[0] < 0.0 or not _numbers(data[1], false):
		return null
	var def := ItemDefinition.new()
	def.is_liquid = true
	def.is_consumable = true
	def.mass_kg = data[0]
	def.effects = canonical_properties(data[1])
	def.color = LiquidNamer.get_visual_palette(def.effects).get("primary", Color.WHITE)
	if _profiles.size() >= 512:
		_profiles.clear()
	_profiles[key] = def
	return def

# A mixture is a dictionary of substance ID -> units. Returned samples never
# share storage with either vessel. A transfer accepts only what fits and
# subtracts exactly those pre-reaction amounts from its source.
static func total(parts: Dictionary) -> float:
	# Canonical order and compensated summation keep capacity decisions repeatable,
	# including a vessel that contains a large component and many trace amounts.
	var ids := parts.keys()
	ids.sort()
	var units := 0.0
	var correction := 0.0
	for id in ids:
		var value := float(parts[id])
		var next := units + value
		correction += (units - next) + value if absf(units) >= absf(value) else (value - next) + units
		units = next
	return units + correction

static func fits(units: float, limit: float) -> bool:
	return units <= limit or (is_finite(units) and units - limit <= absf(limit) * 2.0e-15)

static func _numbers(values: Variant, positive: bool) -> bool:
	if not values is Dictionary:
		return false
	for id in values:
		if not (id is String or id is StringName) or String(id).is_empty():
			return false
		var n: Variant = values[id]
		if not (n is int or n is float) or not is_finite(float(n)):
			return false
		if positive and n <= 0.0:
			return false
	return true

static func _valid_parts(parts: Dictionary) -> bool:
	if not _numbers(parts, false):
		return false
	for n in parts.values():
		if n < 0.0:
			return false
	return is_finite(total(parts))

static func sample(parts: Dictionary, units: float) -> Dictionary:
	if units <= 0.0 or is_nan(units) or not _valid_parts(parts):
		return {}
	var available := total(parts)
	if available <= 0.0:
		return {}
	var fraction := 1.0 if fits(available, units) else units / available
	var ids := parts.keys()
	ids.sort()
	var result := {}
	var largest: String = ""
	for id in ids:
		var n := float(parts[id]) * fraction
		if n > 0.0:
			result[id] = n
			if largest.is_empty() or n > float(result[largest]):
				largest = id
	if fraction < 1.0 and not largest.is_empty():
		var residual := units - total(result)
		result[largest] = clampf(float(result[largest]) + residual, 0.0, float(parts[largest]))
	return result

static func _subtract(parts: Dictionary, amounts: Dictionary) -> void:
	for id in amounts:
		var left := float(parts[id]) - float(amounts[id])
		if left <= 0.0:
			parts.erase(id)
		else:
			parts[id] = left

static func take(parts: Dictionary, units: float) -> Dictionary:
	var result := sample(parts, units)
	_subtract(parts, result)
	return result

static func add(dest: Dictionary, incoming: Dictionary, capacity: float) -> Dictionary:
	if is_same(dest, incoming):
		return {}
	return _deposit(dest, incoming, INF, capacity)

static func transfer(source: Dictionary, dest: Dictionary, units: float, capacity: float) -> Dictionary:
	if is_same(source, dest):
		return {}
	var moved := _deposit(dest, source, units, capacity)
	_subtract(source, moved)
	return moved

static func _deposit(dest: Dictionary, source: Dictionary, units: float, capacity: float) -> Dictionary:
	if is_nan(capacity) or is_nan(units) or not _valid_parts(dest):
		return {}
	var accepted := sample(source, minf(units, capacity - total(dest)))
	if accepted.is_empty():
		return {}
	var rules := ItemDatabase.get_mixture_rules()
	var result := dest if rules.is_empty() else dest.duplicate()
	for id in accepted:
		result[id] = float(result.get(id, 0.0)) + float(accepted[id])
	if not rules.is_empty():
		if not react(result, rules, capacity).ok:
			return {}
		dest.assign(result)
	return accepted

static func _rule_order(a: Dictionary, b: Dictionary) -> bool:
	var first := int(a.get("priority", 0))
	var second := int(b.get("priority", 0))
	return first > second if first != second else String(a.id) < String(b.id)

# Unit volume can change during reaction. Physical mass must balance, using the
# game's substance definitions or the supplied unit-mass table for isolated data.
static func _mass(recipe: Dictionary, unit_masses: Dictionary) -> float:
	var masses := {}
	for id in recipe:
		var m: Variant = unit_masses.get(id)
		if unit_masses.is_empty():
			var def := ItemDatabase.get_item(id)
			if def == null:
				return NAN
			m = def.mass_kg
		if not (m is int or m is float) or not is_finite(float(m)) or m <= 0.0:
			return NAN
		masses[id] = float(m) * float(recipe[id])
	return total(masses)

static func _valid_header(rule: Dictionary, seen: Dictionary) -> bool:
	var id: Variant = rule.get("id")
	if not (id is String or id is StringName) or String(id).is_empty() or seen.has(id):
		return false
	var priority: Variant = rule.get("priority", 0)
	if not (priority is int or priority is float) or not is_finite(float(priority)) or floorf(priority) != float(priority):
		return false
	seen[id] = true
	return true

static func _extent(parts: Dictionary, ingredients: Dictionary) -> float:
	var limit := INF
	for id in ingredients:
		limit = minf(limit, float(parts.get(id, 0.0)) / float(ingredients[id]))
	return limit

# Ordered single pass: products may feed later rules. Even cyclic recipe data
# cannot re-enter a previously visited rule in this mixing operation.
static func react(parts: Dictionary, rules: Array, capacity: float, unit_masses: Dictionary = {}) -> Dictionary:
	var invalid := {"ok": false, "applied": [], "reason": "invalid_reaction"}
	if not _valid_parts(parts) or is_nan(capacity) or capacity < 0.0 or not fits(total(parts), capacity):
		return invalid
	var ordered: Array[Dictionary] = []
	var seen := {}
	for rule in rules:
		if not rule is Dictionary:
			return invalid
		if not rule.has("inputs") and not rule.has("outputs") and rule.has("requires"):
			continue
		if rule.has("requires") or not _valid_header(rule, seen):
			return invalid
		var inputs: Variant = rule.get("inputs")
		var outputs: Variant = rule.get("outputs")
		if not _numbers(inputs, true) or not _numbers(outputs, true):
			return invalid
		if inputs.is_empty() or outputs.is_empty() or inputs == outputs:
			return invalid
		var catalysts: Variant = rule.get("catalysts", {})
		if not _numbers(catalysts, true):
			return invalid
		for id in catalysts:
			if inputs.has(id) or outputs.has(id):
				return invalid
			if (not unit_masses.is_empty() and not unit_masses.has(id)) or (unit_masses.is_empty() and ItemDatabase.get_item(id) == null):
				return invalid
		var mass_in := _mass(inputs, unit_masses)
		var mass_out := _mass(outputs, unit_masses)
		if not is_finite(mass_in) or not is_finite(mass_out) or absf(mass_in - mass_out) > 1.0e-9 * maxf(mass_in, mass_out):
			return invalid
		ordered.append(rule)
	ordered.sort_custom(_rule_order)
	var applied := []
	var result := parts.duplicate()
	for rule in ordered:
		var inputs: Dictionary = rule.inputs
		var outputs: Dictionary = rule.outputs
		# A catalyst is an absolute presence requirement for this vessel. Once
		# present, it assists all batches without being debited or produced.
		var catalyzed := true
		for id in rule.get("catalysts", {}):
			if not fits(float(rule.catalysts[id]), float(result.get(id, 0.0))):
				catalyzed = false
				break
		if not catalyzed:
			continue
		var batches := _extent(result, inputs)
		var expansion := total(outputs) - total(inputs)
		if expansion > 0.0:
			batches = minf(batches, (capacity - total(result)) / expansion)
		if batches <= 0.0:
			continue
		var consumed := {}
		for id in inputs:
			consumed[id] = float(inputs[id]) * batches
		_subtract(result, consumed)
		for id in outputs:
			result[id] = float(result.get(id, 0.0)) + float(outputs[id]) * batches
		applied.append({"id": rule.id, "batches": batches})
	if not applied.is_empty():
		if not _valid_parts(result) or not fits(total(result), capacity):
			return invalid
		parts.assign(result)
	return {"ok": true, "applied": applied}

# Matching concentrations modulate effect channels. Extra side effects scale
# with the matched dose, so two half sips give the same exposure as a full sip.
static func resolve_compatibility(parts: Dictionary, base_effects: Dictionary, rules: Array) -> Dictionary:
	var effects := base_effects.duplicate(true)
	if parts.is_empty() or not _valid_parts(parts) or not _numbers(base_effects, false):
		return effects
	var ordered: Array[Dictionary] = []
	var seen := {}
	for rule in rules:
		if not rule is Dictionary or not rule.has("requires") or rule.has("inputs") or rule.has("outputs"):
			continue
		if not _valid_header(rule, seen) or not _numbers(rule.requires, true) or rule.requires.is_empty():
			return effects
		var multipliers: Variant = rule.get("multipliers", {})
		if not _numbers(multipliers, false) or not _numbers(rule.get("add_effects", {}), false):
			return effects
		for factor in multipliers.values():
			if factor < 0.0:
				return effects
		ordered.append(rule)
	ordered.sort_custom(_rule_order)
	for rule in ordered:
		var dose := _extent(parts, rule.requires)
		if dose <= 0.0:
			continue
		var proportion := clampf(dose * total(rule.requires) / total(parts), 0.0, 1.0)
		for effect in rule.get("multipliers", {}):
			if effects.has(effect):
				effects[effect] *= lerpf(1.0, float(rule.multipliers[effect]), proportion)
		for effect in rule.get("add_effects", {}):
			effects[effect] = float(effects.get(effect, 0.0)) + dose * float(rule.add_effects[effect])
	return effects if _numbers(effects, false) else base_effects.duplicate(true)
