class_name ItemInstance
extends RefCounted

const Mixture = preload("res://scripts/data/mixture.gd")
const BACKPACK_DRINK_UNITS := 1.0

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
	for channel in p_surface_channels:
		if channel != "contents" and get_channel_capacity(channel) > 0.0 and p_surface_channels[channel] is Dictionary:
			surface_channels[channel] = p_surface_channels[channel].duplicate(true)

func get_def() -> ItemDefinition:
	return ItemDatabase.get_item(item_id)

func get_contents_total_units() -> float:
	return Mixture.total(contents)

func get_channel_capacity(channel: String = "contents") -> float:
	var def := get_def()
	if def == null or count <= 0:
		return 0.0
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
	var dest := _parts(channel)
	var added := Mixture.add(dest, parts, get_channel_capacity(channel))
	if channel != "contents" and not added.is_empty():
		surface_channels[channel] = dest
	return added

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
	return taken

func transfer_to(target: ItemInstance, units: float, from_channel: String = "contents", to_channel: String = "contents") -> Dictionary:
	if target == null or (target == self and from_channel == to_channel):
		return {}
	if from_channel == "contents" and _has_weapon_charge():
		return {}
	var source := _parts(from_channel)
	var dest := target._parts(to_channel)
	var moved := Mixture.transfer(source, dest, units, target.get_channel_capacity(to_channel))
	if not moved.is_empty():
		if to_channel != "contents":
			target.surface_channels[to_channel] = dest
		if from_channel != "contents" and source.is_empty():
			surface_channels.erase(from_channel)
	return moved

static func substance_mass(parts: Dictionary) -> float:
	if parts.is_empty():
		return 0.0
	var masses := {}
	for id in parts:
		var def := ItemDatabase.get_item(id)
		if def != null:
			masses[id] = def.mass_kg * float(parts[id])
	return Mixture.total(masses)

func get_contents_mass() -> float:
	return substance_mass(contents)

func get_total_mass() -> float:
	var def := get_def()
	var base := def.mass_kg * count if def != null else 0.0
	if surface_channels.is_empty():
		return base + get_contents_mass()
	var loads := {"contents": get_contents_mass()}
	for channel in surface_channels:
		if channel != "contents":
			loads[channel] = substance_mass(surface_channels[channel])
	return base + Mixture.total(loads)

static func _format_inspection_number(value: float) -> String:
	if value > 0.0 and value < 0.000001:
		return String.num_scientific(value)
	return String.num(value, 6)

static func format_weight(kg: float) -> String:
	if absf(kg - snappedf(kg, 0.01)) < 0.0000001 and (kg == 0.0 or kg >= 0.01):
		return "%.2f kg" % kg
	return "%s kg" % _format_inspection_number(kg)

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

func get_inspection_contents() -> String:
	var def := get_def()
	return "%s %s / %s 份 · %s" % [
		"充能" if def != null and def.is_chargeable_weapon() else "盛装", _format_inspection_number(get_contents_total_units()),
		_format_inspection_number(get_channel_capacity()), get_contents_summary(true),
	]

func get_drink_sample(units: float) -> Dictionary:
	return {} if _has_weapon_charge() else Mixture.sample(contents, units)

static func get_drink_blocker(sample: Dictionary) -> String:
	if sample.is_empty():
		return "容器是空的"
	for id in sample:
		var component := ItemDatabase.get_item(String(id))
		if component == null or not component.is_consumable:
			var name_ := component.display_name if component != null else "未知物质"
			return "混有不可食用的「%s」，无法饮用。" % name_
	return ""

func get_inspection_drink(units: float) -> String:
	if contents.is_empty():
		return ""
	var sample := get_drink_sample(units)
	var blocker := get_drink_blocker(sample)
	if not blocker.is_empty():
		return blocker
	var descriptions := describe_dose_effects(InteractionResolver.dose_effects(sample, {}))
	if descriptions.is_empty():
		descriptions.append("无额外效果")
	return "饮用 %s 份 · %s" % [_format_inspection_number(Mixture.total(sample)), "，".join(descriptions)]

# A vessel describes the material in storage, before any target response.
static func describe_component(properties: Dictionary) -> PackedStringArray:
	var names := {"heal_fraction": "恢复", InteractionResolver.DAMAGE_STRENGTH: "伤害"}
	for id: String in SlimeStats.StatusEffects.DISPLAY:
		names[id] = SlimeStats.StatusEffects.DISPLAY[id][0]
	var lines := PackedStringArray()
	for id in names:
		if properties.has(id):
			lines.append("%s %s%%" % [names[id], _format_inspection_number(100.0 * float(properties[id]))])
	if properties.has("heal"):
		lines.append("恢复 %s" % format_weight(properties.heal))
	return lines

static func describe_dose_effects(properties: Dictionary) -> PackedStringArray:
	var descriptions := PackedStringArray()
	var healing := float(properties.get("heal", 0.0))
	if healing > 0.0:
		descriptions.append("持续恢复 %s" % format_weight(healing))
	var proportional_healing := float(properties.get("heal_fraction", 0.0))
	if proportional_healing > 0.0:
		descriptions.append("持续恢复相当于标准生命 %s%%" % _format_inspection_number(proportional_healing * 100.0))
	var damage := InteractionResolver.damage_points(float(properties.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)))
	damage += -minf(0.0, healing) + InteractionResolver.damage_points(-proportional_healing)
	damage += maxf(0.0, float(properties.get("impact", 0.0)))
	if damage > 0.0:
		descriptions.append("造成 %s 点伤害" % _format_inspection_number(damage))
	for state in SlimeStats.StatusEffects.DISPLAY:
		var dose := float(properties.get(state, 0.0))
		if dose > 0.0:
			var label: String = SlimeStats.StatusEffects.DISPLAY[state][0]
			descriptions.append("增加 %s%% %s（可叠加，上限 100%%）" % [_format_inspection_number(dose * 100.0), label])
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

func advance_states(dt: float) -> bool:
	return advance_state_map(states, dt)

func has_instance_data() -> bool:
	return not states.is_empty() or not contents.is_empty() or not surface_channels.is_empty()

func get_total_volume() -> float:
	var def := get_def()
	if def == null:
		return 0.0
	return def.volume_units * float(count)

func is_mixed_contents() -> bool:
	var non_zero := 0
	for v in contents.values():
		if float(v) > 0.0:
			non_zero += 1
	return non_zero > 1

# Legacy mortar callers report excess output as overflow. Vessel-to-vessel
# pouring uses transfer_to(), which leaves the excess in its source.
func add_to_container(content_id: String, amount: float) -> Dictionary:
	var accepted := add_mixture({content_id: amount})
	var added := float(accepted.get(content_id, 0.0))
	return {"added": added, "overflow": maxf(amount - added, 0.0), "mixed": is_mixed_contents()}

func empty_container() -> void:
	if not _has_weapon_charge():
		contents.clear()

static func format_units(amount: float) -> String:
	if amount > 0.0 and amount < 0.000001:
		return String.num_scientific(amount)
	return "%.1f" % amount if amount >= 0.1 else String.num(amount, 6)

func get_contents_summary(precise := false) -> String:
	if contents.is_empty():
		return "空"
	var parts: Array[String] = []
	var ids := contents.keys()
	ids.sort()
	for cid in ids:
		var amt := float(contents[cid])
		if amt <= 0.0:
			continue
		var cid_str := String(cid)
		var cdef := ItemDatabase.get_item(cid_str)
		var nm := "未知药液" if not RecipeUnlockManager.is_product_known(cid_str) else (cdef.display_name if cdef != null else cid_str)
		var part := "%s %s" % [nm, _format_inspection_number(amt) if precise else format_units(amt)]
		if precise and cdef != null:
			var properties := describe_component(cdef.effects)
			if not properties.is_empty():
				part += "（每份：" + "，".join(properties) + "）"
		parts.append(part)
	if parts.is_empty():
		return "空"
	var prefix := "[混合] " if parts.size() > 1 else ""
	return prefix + " + ".join(parts)

func can_stack_with(other: ItemInstance) -> bool:
	if other == null or other.item_id != item_id:
		return false
	var def := get_def()
	if def != null and (def.is_container or def.is_mortar_tool or def.max_stack <= 1):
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
