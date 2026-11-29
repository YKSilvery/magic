class_name Inventory
extends Node

const Mix = preload("res://scripts/data/mixture.gd")
const Resolver = preload("res://scripts/interaction/interaction_resolver.gd")

const WAND_CAST_COOLDOWN_MS := 1000

const PORTAL_METAL_COST := 3
const PORTAL_FUEL_COST := 1.0

signal dose_consumed(sample: Dictionary, vessel_radius: float)
signal inventory_changed()
signal inventory_reset()
signal main_hand_changed(item: ItemInstance)
signal items_auto_ejected(ejected_instances: Array[ItemInstance])
signal item_destroyed_by_durability(item_id: String, count: int)

var _wand_ready_at_ms := 0
var stacks: Array[ItemInstance] = []
var main_hand_item: ItemInstance = null
var slime_stats: SlimeStats = null

func setup(stats: SlimeStats) -> void:
	slime_stats = stats
	if not slime_stats.mass_changed.is_connected(_on_mass_changed):
		slime_stats.mass_changed.connect(_on_mass_changed)

func reset() -> void:
	_wand_ready_at_ms = 0
	stacks.clear()
	main_hand_item = null
	main_hand_changed.emit(null)
	inventory_reset.emit()
	inventory_changed.emit()

func get_total_mass() -> float:
	var total := 0.0
	for s in stacks:
		total += s.get_total_mass()
	if main_hand_item != null:
		total += main_hand_item.get_total_mass()
	return total

func get_max_carry_mass() -> float:
	if slime_stats == null:
		return GameConfig.SLIME_INITIAL_MASS * GameConfig.SLIME_MAX_CARRY_RATIO
	return slime_stats.get_max_carry_mass()

func get_free_carry_mass() -> float:
	return maxf(0.0, get_max_carry_mass() - get_total_mass())

# Volume is now infinite (merged into mass limit); kept for backwards-compatible callers
func get_total_volume() -> float:
	var total := 0.0
	for s in stacks:
		total += s.get_total_volume()
	if main_hand_item != null:
		total += main_hand_item.get_total_volume()
	return total

func get_max_volume() -> float:
	return INF

func get_item_count(item_id: String) -> int:
	var total := 0
	for s in stacks:
		if s.item_id == item_id:
			total += s.count
	return total

func get_containers(include_main_hand := false) -> Array[ItemInstance]:
	var out: Array[ItemInstance] = []
	for s in stacks:
		var def := s.get_def()
		if def != null and def.is_container and not def.is_chargeable_weapon() and s.durability > 0.001:
			out.append(s)
	if include_main_hand and main_hand_item != null and main_hand_item.get_container_capacity() > 0.0 and main_hand_item.durability > 0.001:
		out.append(main_hand_item)
	return out

func get_mortar_tools() -> Array[ItemInstance]:
	var out: Array[ItemInstance] = []
	for s in stacks:
		var def := s.get_def()
		if def != null and def.is_mortar_tool and s.durability > 0.001:
			out.append(s)
	return out

func get_total_container_content(content_id: String) -> float:
	var total := 0.0
	for s in get_containers():
		if s.contents.has(content_id):
			total += float(s.contents[content_id])
	return total

func _pure_liquid_units(content_id: String) -> float:
	var total := 0.0
	for vessel in get_containers(true):
		if vessel.contents.size() == 1:
			total += float(vessel.contents.get(content_id, 0.0))
	return total

func _draw_pure_liquid(content_id: String, units: float) -> float:
	var remaining := units
	for vessel in get_containers(true):
		if remaining <= 0.0:
			break
		if vessel.contents.size() == 1 and vessel.contents.has(content_id):
			remaining -= Mix.total(vessel.take_sample(remaining))
	return units - remaining

func consume_container_content(content_id: String, units: float) -> bool:
	if not is_finite(units) or units <= 0.0 or not Mix.fits(units, _pure_liquid_units(content_id)):
		return false
	_draw_pure_liquid(content_id, units)
	inventory_changed.emit()
	return true

func get_total_fuel_units() -> float:
	return _pure_liquid_units("fuel")

func consume_fuel_units(max_amount: float) -> float:
	if max_amount <= 0.0 or not is_finite(max_amount):
		return 0.0
	var moved := _draw_pure_liquid("fuel", minf(max_amount, get_total_fuel_units()))
	if moved > 0.0:
		inventory_changed.emit()
	return moved

func portal_repair_metal_count(include_hand := true) -> int:
	var count := 0
	for stack in stacks:
		if stack.item_id == "mat_metal" and not stack.has_instance_data():
			count += stack.count
	if include_hand and main_hand_item != null and main_hand_item.item_id == "mat_metal" and not main_hand_item.has_instance_data():
		count += main_hand_item.count
	return count

func can_pay_portal_repair() -> bool:
	return portal_repair_metal_count() >= PORTAL_METAL_COST and Mix.fits(PORTAL_FUEL_COST, get_total_fuel_units())

func try_repair_portal() -> bool:
	if not can_pay_portal_repair():
		return false
	var from_bag := mini(PORTAL_METAL_COST, portal_repair_metal_count(false))
	var from_hand := PORTAL_METAL_COST - from_bag
	if from_bag > 0 and take_ingredients([{"item_id": "mat_metal", "count": from_bag}], false).is_empty():
		return false
	_draw_pure_liquid("fuel", PORTAL_FUEL_COST)
	if from_hand > 0:
		for piece in from_hand:
			_spend_unit(main_hand_item)
		main_hand_changed.emit(main_hand_item)
	inventory_changed.emit()
	return true

# Transfer between owned carriers. Only the accepted fraction leaves the source.
func get_pour_targets(source: ItemInstance) -> Array[ItemInstance]:
	var targets: Array[ItemInstance] = []
	if not owns_instance(source) or source.get_container_capacity() <= 0.0:
		return targets
	targets = get_containers(true)
	for candidate in stacks + [main_hand_item]:
		if candidate == null or candidate.durability <= 0.001:
			continue
		var definition: ItemDefinition = candidate.get_def()
		if definition != null and definition.is_chargeable_weapon():
			targets.append(candidate)
	targets.erase(source)
	return targets

func is_wand_cooling_down() -> bool:
	return Time.get_ticks_msec() < _wand_ready_at_ms

func take_wand_dose() -> Dictionary:
	var wand := main_hand_item
	var definition := wand.get_def() if wand != null else null
	if is_wand_cooling_down() or definition == null or not definition.is_wand() or wand.durability <= 0.001:
		return {}
	var units := 0.10
	if definition.wear_per_charge_unit > 0.0:
		units = minf(units, wand.durability / definition.wear_per_charge_unit)
	var sample := wand.take_weapon_charge(units)
	if not sample.is_empty():
		_wand_ready_at_ms = Time.get_ticks_msec() + WAND_CAST_COOLDOWN_MS
		if definition.wear_per_charge_unit > 0.0:
			damage_instance(wand, ItemInstance.Mixture.total(sample) * definition.wear_per_charge_unit)
		else:
			inventory_changed.emit()
	return sample

func transfer_contents(source: ItemInstance, target: ItemInstance, units: float) -> Dictionary:
	if not owns_instance(source) or not owns_instance(target) or source == target:
		return {}
	var target_definition := target.get_def()
	if target_definition != null and target_definition.is_chargeable_weapon() and (source.get_container_capacity() <= 0.0
			or target.durability <= 0.001):
		return {}
	var moved := source.transfer_to(target, units)
	if not moved.is_empty():
		inventory_changed.emit()
	return moved

func advance_states(dt: float) -> void:
	var expired := false
	for s in stacks:
		if not s.states.is_empty() and s.advance_states(dt):
			expired = true
	if main_hand_item != null and not main_hand_item.states.is_empty() and main_hand_item.advance_states(dt):
		main_hand_changed.emit(main_hand_item)
		expired = true
	if expired:
		inventory_changed.emit()

func take_one_unit_for_brewing(item_id: String) -> ItemInstance:
	for i in range(stacks.size()):
		var s := stacks[i]
		if s.item_id == item_id and s.count > 0 and not s.has_instance_data():
			var taken := s.duplicate_split(1)
			if s.count <= 0:
				stacks.remove_at(i)
			if taken != null:
				inventory_changed.emit()
			return taken
	return null

func take_one_unit_from_stack(stack_index: int) -> ItemInstance:
	return remove_from_stack(stack_index, 1)

# Adds an already constructed ItemInstance (preserving container contents & durability)
func add_instance(inst: ItemInstance) -> bool:
	if inst == null or inst.count <= 0 or inst.durability <= 0.0:
		return false
	var def := inst.get_def()
	if def == null or not def.can_pick_up or def.requires_container:
		return false
	if inst.get_total_mass() > get_free_carry_mass() + 0.0001:
		return false
	if stacks.has(inst) or inst == main_hand_item:
		return false
	if not inst.has_instance_data() and not def.is_container and not def.is_mortar_tool and def.max_stack > 1:
		var added := add_item(inst.item_id, inst.count, inst.durability)
		return added == inst.count
	stacks.append(inst)
	inventory_changed.emit()
	return true

# Adds loose items up to the available carry mass. Container contents enter with their vessel.
func add_item(item_id: String, count: int, durability: float = 100.0) -> int:
	if count <= 0 or durability <= 0.0:
		return 0
	var def := ItemDatabase.get_item(item_id)
	if def == null or not def.can_pick_up or def.requires_container:
		return 0

	var free_m := get_free_carry_mass()
	var can_fit: int = count
	if def.mass_kg > 0.0:
		can_fit = mini(count, int(floor((free_m + 0.0001) / def.mass_kg)))
	if can_fit <= 0:
		return 0

	var remaining := can_fit
	var allow_stack := (not def.is_container and not def.is_mortar_tool and def.max_stack > 1)
	if allow_stack:
		for s in stacks:
			if remaining <= 0:
				break
			if s.item_id == item_id and not s.has_instance_data() and absf(s.durability - durability) < 0.01 and s.count < def.max_stack:
				var space := def.max_stack - s.count
				var put := mini(space, remaining)
				s.count += put
				remaining -= put

	while remaining > 0:
		var put := 1 if not allow_stack else mini(def.max_stack, remaining)
		stacks.append(ItemInstance.new(item_id, put, durability))
		remaining -= put

	inventory_changed.emit()
	return can_fit

func remove_item(item_id: String, count: int, atomic: bool = true) -> Array[ItemInstance]:
	var result: Array[ItemInstance] = []
	if count <= 0:
		return result
	if atomic and get_item_count(item_id) < count:
		return result

	var remaining := count
	var i := 0
	while i < stacks.size() and remaining > 0:
		var s := stacks[i]
		if s.item_id == item_id:
			var take := mini(s.count, remaining)
			var taken := s.duplicate_split(take)
			if taken != null:
				result.append(taken)
			remaining -= take
			if s.count <= 0:
				stacks.remove_at(i)
				continue
		i += 1

	if not result.is_empty():
		inventory_changed.emit()
	return result

func consume_item(item_id: String, count: int) -> bool:
	var removed := remove_item(item_id, count, true)
	return not removed.is_empty()

func remove_from_stack(stack_index: int, count: int) -> ItemInstance:
	if stack_index < 0 or stack_index >= stacks.size() or count <= 0:
		return null
	var s := stacks[stack_index]
	var taken := s.duplicate_split(count)
	if s.count <= 0:
		stacks.remove_at(stack_index)
	if taken != null:
		inventory_changed.emit()
	return taken

func split_stack(stack_index: int, split_count: int) -> bool:
	if stack_index < 0 or stack_index >= stacks.size():
		return false
	var s := stacks[stack_index]
	if split_count <= 0 or split_count >= s.count:
		return false
	var new_s := s.duplicate_split(split_count)
	if new_s == null:
		return false
	stacks.insert(stack_index + 1, new_s)
	inventory_changed.emit()
	return true

func _ingredient_counts(inputs: Array) -> Dictionary:
	var counts := {}
	for req in inputs:
		var id := String(req["item_id"])
		counts[id] = int(counts.get(id, 0)) + int(req["count"])
	return counts

func has_ingredients(inputs: Array) -> bool:
	var counts := _ingredient_counts(inputs)
	for s in stacks:
		if counts.has(s.item_id) and not s.has_instance_data():
			counts[s.item_id] -= s.count
	for needed in counts.values():
		if needed > 0:
			return false
	return true

# Reserve a whole recipe before notifying the UI. Each piece keeps its own
# quality, so the mortar can wear and return it independently.
func take_ingredients(inputs: Array, notify: bool = true) -> Array[ItemInstance]:
	var result: Array[ItemInstance] = []
	if not has_ingredients(inputs):
		return result
	var counts := _ingredient_counts(inputs)
	for s: ItemInstance in stacks.duplicate():
		var needed := int(counts.get(s.item_id, 0))
		if needed <= 0 or s.has_instance_data():
			continue
		var take := mini(needed, s.count)
		for n in take:
			result.append(s.duplicate_split(1))
		counts[s.item_id] -= take
		if s.count == 0:
			stacks.erase(s)
	if notify and not result.is_empty():
		inventory_changed.emit()
	return result

func consume_ingredients(inputs: Array) -> bool:
	return inputs.is_empty() or not take_ingredients(inputs).is_empty()

# Debit only after finding a viable blueprint. Both costs and knowledge are
# committed before inventory observers can attempt a second transaction.
func discover_recipe(sample: String, from_scroll: bool = false, scroll: ItemInstance = null) -> Dictionary:
	if from_scroll != sample.is_empty():
		return {"ok": false, "reason": "请选择研究样本。"}
	var costs := [{"item_id": "recipe_scroll", "count": 1}] if from_scroll else [
		{"item_id": "cognition_crystal", "count": 1}, {"item_id": sample, "count": 1}]
	var options := RecipeUnlockManager.research_choices(sample)
	if options.is_empty():
		return {"ok": false, "reason": "当前可研究的范围内没有匹配的未知高级配方。"}
	if scroll != null:
		if not from_scroll or scroll.item_id != "recipe_scroll" or not owns_instance(scroll) or scroll.has_instance_data():
			return {"ok": false, "reason": "卷轴无法使用。"}
		_spend_unit(scroll)
	elif take_ingredients(costs, false).is_empty():
		return {"ok": false, "reason": "研究需要一枚认知水晶及一份样本。"}
	var id: String = options.pick_random()
	RecipeUnlockManager.unlock_recipe(id)
	inventory_changed.emit()
	return {"ok": true, "effect": "research", "recipe_id": id,
		"message": "学会配方 · " + String(ItemDatabase.get_recipe(id).name)}

func damage_instance(inst: ItemInstance, amount: float) -> bool:
	if inst == null or amount <= 0.0:
		return false
	var held := inst == main_hand_item
	var index := -1 if held else stacks.find(inst)
	if not held and index < 0:
		return false
	inst.durability = maxf(0.0, inst.durability - amount)
	var broken := inst.durability <= 0.001
	if broken:
		inst.durability = 0.0
		var def := inst.get_def()
		if def != null and def.is_chargeable_weapon():
			inst.contents.clear()
		if held:
			main_hand_item = null
		else:
			stacks.remove_at(index)
		item_destroyed_by_durability.emit(inst.item_id, inst.count)
	if held:
		main_hand_changed.emit(main_hand_item)
	inventory_changed.emit()
	return broken

func empty_container_at(stack_index: int) -> bool:
	if stack_index < 0 or stack_index >= stacks.size():
		return false
	var s := stacks[stack_index]
	if s.get_container_capacity() <= 0.0 or s.contents.is_empty():
		return false
	s.empty_container()
	inventory_changed.emit()
	return true

# Uses either a direct consumable item OR drinks/consumes 1.0 unit from a container's (possibly mixed) contents.
func use_item_at(stack_index: int) -> Dictionary:
	if stack_index < 0 or stack_index >= stacks.size():
		return {"ok": false, "reason": "invalid_index"}
	return _use_item(stacks[stack_index], stack_index)

func use_main_hand_item() -> Dictionary:
	if main_hand_item == null:
		return {"ok": false, "reason": "主手为空。"}
	var result := _use_item(main_hand_item, -1, main_hand_item.get_contents_total_units())
	if result.get("ok", false):
		main_hand_changed.emit(main_hand_item)
	return result

func owns_instance(item: ItemInstance) -> bool:
	return item != null and (item == main_hand_item or stacks.has(item))

func consume_placed_item(item: ItemInstance) -> bool:
	if not owns_instance(item) or item.count <= 0 or item.get_def().placed_scene == null:
		return false
	var held := item == main_hand_item
	_spend_unit(item)
	if held:
		main_hand_changed.emit(main_hand_item)
	inventory_changed.emit()
	return true

func _spend_unit(item: ItemInstance) -> void:
	if item.count > 1:
		item.count -= 1
	elif item == main_hand_item:
		main_hand_item = null
	else:
		stacks.erase(item)

func _use_item(s: ItemInstance, stack_index: int, drink_units := ItemInstance.BACKPACK_DRINK_UNITS) -> Dictionary:
	if slime_stats == null or slime_stats.is_dead:
		return {"ok": false, "reason": "dead"}
	var def := s.get_def()
	if def == null:
		return {"ok": false, "reason": "invalid_def"}

	if def.placed_scene != null:
		return {"ok": true, "effect": "place", "item": s}
	if def.category == "knowledge":
		return discover_recipe("", true, s)
	# Reserve the requested dose before applying any effects.
	if def.is_container and not def.is_chargeable_weapon():
		var sample := s.get_drink_sample(drink_units)
		var blocker := ItemInstance.get_drink_blocker(sample)
		if not blocker.is_empty():
			return {"ok": false, "reason": blocker}
		var consumed := s.take_sample(Mix.total(sample))
		var actions := Resolver.consume_sample(slime_stats, consumed)
		dose_consumed.emit(consumed, def.shatter_radius)
		inventory_changed.emit()
		return {"ok": true, "effect": "container_use", "healed": _healed_by_dose(actions), "effects": actions,
			"sample": consumed, "message": "饮用 %.2f 份，%s" % [Mix.total(consumed), _describe_consumption(actions)]}

	if not def.is_consumable:
		return {"ok": false, "reason": "该物品不可食用"}
	if not s.contents.is_empty() or not s.surface_channels.is_empty():
		return {"ok": false, "reason": "请先移出附带的物质。"}
	# Reserve before the resolver fires synchronous mass or buff signals. This
	# same unit must no longer be available to listeners such as auto-eject.
	var last := s.count == 1
	_spend_unit(s)
	var sample := {s.item_id: 1.0}
	var actions := Resolver.consume_sample(slime_stats, sample)
	if actions.is_empty():
		if last and stack_index == -1 and main_hand_item == null:
			main_hand_item = s
		elif last:
			stacks.insert(clampi(stack_index, 0, stacks.size()), s)
		else:
			s.count += 1
		return {"ok": false, "reason": "no_effect"}
	dose_consumed.emit(sample, def.shatter_radius)
	inventory_changed.emit()
	var healed := _healed_by_dose(actions)
	if actions.size() == 1 and healed > 0.0:
		return {"ok": true, "effect": "heal", "amount": healed, "effects": actions}
	if actions.size() == 1 and actions.has("agility"):
		return {"ok": true, "effect": "buff", "effects": actions}
	return {"ok": true, "effect": "dose", "effects": actions, "message": _describe_consumption(actions)}

static func _healed_by_dose(actions: Dictionary) -> float:
	return maxf(0.0, float(actions.get("heal", 0.0))) + maxf(0.0, float(actions.get("heal_fraction", 0.0)))

static func _describe_consumption(actions: Dictionary) -> String:
	var messages := PackedStringArray()
	var healed := _healed_by_dose(actions)
	if healed > 0.0:
		messages.append("将持续恢复 %.2f kg" % healed)
	var lost := minf(0.0, float(actions.get("heal", 0.0))) + minf(0.0, float(actions.get("heal_fraction", 0.0)))
	for id in ["impact", Resolver.DAMAGE_STRENGTH]:
		lost -= float(actions.get(id, 0.0))
	if lost < 0.0:
		messages.append("受到 %.2f kg 伤害" % -lost)
	for id in SlimeStats.StatusEffects.DISPLAY:
		if not actions.has(id):
			continue
		var label: String = SlimeStats.StatusEffects.DISPLAY[id][0]
		var amount := float(actions[id])
		messages.append("%s +%.1f%%" % [label, amount * 100.0] if amount > 0.0 else "%s已达上限" % label)
	return "无额外效果" if messages.is_empty() else "，".join(messages)

# Environmental wear reaches only the item outside the Slime's body.
func apply_durability_decay(amount: float) -> void:
	damage_instance(main_hand_item, amount)

func get_main_hand_item() -> ItemInstance:
	return main_hand_item

func is_holding_tool(p_tool_type: String) -> bool:
	return main_hand_item != null and main_hand_item.durability > 0.001 and main_hand_item.get_def() != null and main_hand_item.get_def().tool_type == p_tool_type

func _insert_instance_direct(inst: ItemInstance) -> void:
	if inst == null or inst.count <= 0:
		return
	var def := inst.get_def()
	if def != null and def.max_stack > 1:
		for s in stacks:
			if inst.count <= 0:
				return
			if s.can_stack_with(inst) and s.count < def.max_stack:
				var space := def.max_stack - s.count
				var put := mini(space, inst.count)
				s.count += put
				inst.count -= put
	if inst.count > 0:
		stacks.append(inst)

func equip_to_main_hand_from_stack(stack_index: int) -> bool:
	if stack_index < 0 or stack_index >= stacks.size():
		return false
	var s := stacks[stack_index]
	if s == null or s.count <= 0:
		return false
	var new_item: ItemInstance
	if s.count == 1:
		new_item = s
		stacks.remove_at(stack_index)
	else:
		new_item = s.duplicate_split(1)
	if main_hand_item != null:
		var prev := main_hand_item
		_insert_instance_direct(prev)
	main_hand_item = new_item
	main_hand_changed.emit(main_hand_item)
	inventory_changed.emit()
	return true

func unequip_main_hand() -> bool:
	if main_hand_item == null:
		return false
	_insert_instance_direct(main_hand_item)
	main_hand_item = null
	main_hand_changed.emit(null)
	inventory_changed.emit()
	return true

func drop_main_hand() -> ItemInstance:
	if main_hand_item == null:
		return null
	var out := main_hand_item
	main_hand_item = null
	main_hand_changed.emit(null)
	inventory_changed.emit()
	return out

func _on_mass_changed(_new_mass: float, _old_mass: float) -> void:
	if slime_stats != null and slime_stats.is_dead:
		return
	enforce_capacity()

# Deterministic greedy algorithm minimizing item count ejected when max carry mass drops:
# Sort stacks by unit mass DESC (heaviest single items first -> fewest items dropped!),
# then stable item_id ASC, then durability ASC.
func enforce_capacity() -> Array[ItemInstance]:
	var ejected: Array[ItemInstance] = []
	if slime_stats != null and slime_stats.is_dead:
		return ejected

	var wmax := get_max_carry_mass()
	var current_w := get_total_mass()
	var excess := current_w - wmax
	if excess <= 0.0001:
		return ejected

	var indices: Array[int] = []
	for i in range(stacks.size()):
		indices.append(i)

	indices.sort_custom(func(a: int, b: int) -> bool:
		var sa := stacks[a]
		var sb := stacks[b]
		var ma := _effective_unit_mass(sa)
		var mb := _effective_unit_mass(sb)
		if absf(ma - mb) > 0.0001:
			return ma > mb # heaviest single item first -> minimizes dropped item count!
		if sa.item_id != sb.item_id:
			return sa.item_id < sb.item_id
		return sa.durability < sb.durability
	)

	var to_remove_indices: Array[int] = []
	for idx in indices:
		if excess <= 0.0001:
			break
		var s := stacks[idx]
		var unit_m := _effective_unit_mass(s)
		if unit_m <= 0.0001:
			continue
		var units_needed := int(ceil((excess - 0.0001) / unit_m))
		var take := mini(units_needed, s.count)
		if take > 0:
			var out := s.duplicate_split(take)
			if out != null:
				ejected.append(out)
			excess -= unit_m * float(take)
			if s.count <= 0:
				to_remove_indices.append(idx)

	to_remove_indices.sort()
	for j in range(to_remove_indices.size() - 1, -1, -1):
		stacks.remove_at(to_remove_indices[j])

	if not ejected.is_empty():
		inventory_changed.emit()
		items_auto_ejected.emit(ejected)
	return ejected

func _effective_unit_mass(s: ItemInstance) -> float:
	if s.count <= 0:
		return 0.0
	return s.get_total_mass() / float(s.count)
