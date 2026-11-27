class_name Inventory
extends Node

signal inventory_changed()
signal main_hand_changed(item: ItemInstance)
signal items_auto_ejected(ejected_instances: Array[ItemInstance])
signal item_destroyed_by_durability(item_id: String, count: int)

var stacks: Array[ItemInstance] = []
var main_hand_item: ItemInstance = null
var slime_stats: SlimeStats = null

func setup(stats: SlimeStats) -> void:
	slime_stats = stats
	if not slime_stats.mass_changed.is_connected(_on_mass_changed):
		slime_stats.mass_changed.connect(_on_mass_changed)

func reset() -> void:
	stacks.clear()
	main_hand_item = null
	main_hand_changed.emit(null)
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

func has_workbench() -> bool:
	return get_item_count("simple_workbench") > 0

func get_containers() -> Array[ItemInstance]:
	var out: Array[ItemInstance] = []
	for s in stacks:
		var def := s.get_def()
		if def != null and def.is_container and s.durability > 0.001:
			out.append(s)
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
	for s in stacks:
		if s.contents.has(content_id):
			total += float(s.contents[content_id])
	return total

func consume_container_content(content_id: String, units: float) -> bool:
	if units <= 0.0 or get_total_container_content(content_id) + 0.0001 < units:
		return false
	var remaining := units
	for s in stacks:
		if remaining <= 0.0001:
			break
		if s.contents.has(content_id):
			var avail := float(s.contents[content_id])
			var take := minf(avail, remaining)
			var left := avail - take
			if left <= 0.001:
				s.contents.erase(content_id)
			else:
				s.contents[content_id] = left
			remaining -= take
	inventory_changed.emit()
	return true

func get_total_fuel_units() -> float:
	return float(get_item_count("fuel")) + get_total_container_content("fuel")

func consume_fuel_units(max_amount: float) -> float:
	if max_amount <= 0.0001:
		return 0.0
	var remaining := max_amount
	var consumed := 0.0
	var changed := false

	# Consume directly from containers (e.g. wood_bowl, reinforced_bowl, glass_vial) first
	for s in stacks:
		if remaining <= 0.0001:
			break
		if s.contents.has("fuel"):
			var avail := float(s.contents["fuel"])
			if avail <= 0.0001:
				s.contents.erase("fuel")
				changed = true
				continue
			var take := minf(avail, remaining)
			var left := avail - take
			if left <= 0.001:
				s.contents.erase("fuel")
			else:
				s.contents["fuel"] = left
			remaining -= take
			consumed += take
			changed = true

	# Then consume whole units from loose "fuel" stacks if still needed
	var whole_needed := int(floor(remaining + 0.0001))
	if whole_needed > 0:
		var i := 0
		while i < stacks.size() and whole_needed > 0:
			var s := stacks[i]
			if s.item_id == "fuel":
				var take_i := mini(s.count, whole_needed)
				if take_i > 0:
					s.count -= take_i
					whole_needed -= take_i
					remaining -= float(take_i)
					consumed += float(take_i)
					changed = true
				if s.count <= 0:
					stacks.remove_at(i)
					continue
			i += 1

	if changed:
		inventory_changed.emit()
	return consumed

func take_one_unit_for_brewing(item_id: String) -> ItemInstance:
	for i in range(stacks.size()):
		var s := stacks[i]
		if s.item_id == item_id and s.count > 0:
			var taken := s.duplicate_split(1)
			if s.count <= 0:
				stacks.remove_at(i)
			if taken != null:
				inventory_changed.emit()
			return taken
	return null

func take_one_unit_from_stack(stack_index: int) -> ItemInstance:
	if stack_index < 0 or stack_index >= stacks.size():
		return null
	var s := stacks[stack_index]
	if s == null or s.count <= 0:
		return null
	var iid := s.item_id
	var dur := s.durability
	s.count -= 1
	if s.count <= 0:
		stacks.remove_at(stack_index)
	inventory_changed.emit()
	return ItemInstance.new(iid, 1, dur)

# Adds an already constructed ItemInstance (preserving container contents & durability)
func add_instance(inst: ItemInstance) -> bool:
	if inst == null or inst.count <= 0 or inst.durability <= 0.0:
		return false
	var def := inst.get_def()
	if def == null:
		return false
	if inst.get_total_mass() > get_free_carry_mass() + 0.0001:
		return false
	if inst.contents.is_empty() and not def.is_container and not def.is_mortar_tool and def.max_stack > 1:
		var added := add_item(inst.item_id, inst.count, inst.durability)
		return added == inst.count
	stacks.append(inst)
	inventory_changed.emit()
	return true

# Returns how many units were actually added; limited ONLY by total carry mass W_max.
func add_item(item_id: String, count: int, durability: float = 100.0) -> int:
	if count <= 0 or durability <= 0.0:
		return 0
	var def := ItemDatabase.get_item(item_id)
	if def == null:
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
			if s.item_id == item_id and s.contents.is_empty() and absf(s.durability - durability) < 0.01 and s.count < def.max_stack:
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

func has_ingredients(inputs: Array) -> bool:
	for req in inputs:
		if get_item_count(String(req["item_id"])) < int(req["count"]):
			return false
	return true

func consume_ingredients(inputs: Array) -> bool:
	if not has_ingredients(inputs):
		return false
	for req in inputs:
		remove_item(String(req["item_id"]), int(req["count"]), true)
	return true

func damage_instance(inst: ItemInstance, amount: float) -> bool:
	if inst == null or amount <= 0.0:
		return false
	if inst == main_hand_item:
		main_hand_item.durability = maxf(0.0, main_hand_item.durability - amount)
		if main_hand_item.durability <= 0.001:
			var did := main_hand_item.item_id
			var dcnt := main_hand_item.count
			item_destroyed_by_durability.emit(did, dcnt)
			main_hand_item = null
			main_hand_changed.emit(null)
			inventory_changed.emit()
			return true
		main_hand_changed.emit(main_hand_item)
		inventory_changed.emit()
		return false
	var idx := stacks.find(inst)
	if idx < 0:
		return false
	inst.durability = maxf(0.0, inst.durability - amount)
	var broken := false
	if inst.durability <= 0.001:
		broken = true
		var did := inst.item_id
		var dcnt := inst.count
		stacks.remove_at(idx)
		item_destroyed_by_durability.emit(did, dcnt)
	inventory_changed.emit()
	return broken

func empty_container_at(stack_index: int) -> bool:
	if stack_index < 0 or stack_index >= stacks.size():
		return false
	var s := stacks[stack_index]
	if s.contents.is_empty():
		return false
	s.empty_container()
	inventory_changed.emit()
	return true

# Uses either a direct consumable item OR drinks/consumes 1.0 unit from a container's (possibly mixed) contents.
func use_item_at(stack_index: int) -> Dictionary:
	if stack_index < 0 or stack_index >= stacks.size():
		return {"ok": false, "reason": "invalid_index"}
	if slime_stats == null or slime_stats.is_dead:
		return {"ok": false, "reason": "dead"}
	var s := stacks[stack_index]
	var def := s.get_def()
	if def == null:
		return {"ok": false, "reason": "invalid_def"}

	# Case A: Container -> drink/consume up to 1.0 unit proportionally from its contents
	if def.is_container:
		var total_u := s.get_contents_total_units()
		if total_u <= 0.001:
			return {"ok": false, "reason": "容器是空的"}
		# Check if contaminated by non-consumable (e.g. fuel)
		for cid in s.contents.keys():
			var cdef := ItemDatabase.get_item(String(cid))
			if cdef != null and not cdef.is_consumable and float(s.contents[cid]) > 0.001:
				return {"ok": false, "reason": "容器内混入了不可食用的「%s」，无法饮用（请先倒空）" % cdef.display_name}

		var sip := minf(1.0, total_u)
		var healed_total := 0.0
		var applied_buffs: Array[String] = []
		var keys := s.contents.keys()
		for cid in keys:
			var amt := float(s.contents[cid])
			if amt <= 0.001:
				continue
			var frac := amt / total_u
			var take := sip * frac
			var cid_str := String(cid)
			var cdef := ItemDatabase.get_item(cid_str)
			if cdef != null:
				if cdef.heal_mass_kg > 0.0:
					healed_total += slime_stats.heal_mass(cdef.heal_mass_kg * take)
				if not cdef.buff_id.is_empty():
					slime_stats.apply_buff(cdef.buff_id, clampf(take, 0.35, 1.0))
					var buff_nm := "未知药液" if not RecipeUnlockManager.is_product_known(cid_str) else cdef.display_name
					applied_buffs.append(buff_nm)
			var left := amt - take
			if left <= 0.001:
				s.contents.erase(cid)
			else:
				s.contents[cid] = left

		inventory_changed.emit()
		var msg_parts: Array[String] = []
		if healed_total > 0.05:
			msg_parts.append("恢复 +%.1f kg" % healed_total)
		if not applied_buffs.is_empty():
			msg_parts.append("获得 %s 效果" % "+".join(applied_buffs))
		if msg_parts.is_empty():
			msg_parts.append("质量已满或无额外效果")
		return {"ok": true, "effect": "container_use", "message": "饮用 %s：".format([]) + "，".join(msg_parts), "healed": healed_total}

	# Case B: Direct consumable item (凝胶果 / 轻跃苔 / 裸凝胶 / 药水)
	if not def.is_consumable:
		return {"ok": false, "reason": "该物品不可食用"}

	if def.heal_mass_kg > 0.0:
		if slime_stats.mass >= slime_stats.max_mass - 0.001:
			return {"ok": false, "reason": "mass_full"}
		s.count -= 1
		if s.count <= 0:
			stacks.remove_at(stack_index)
		var gained := slime_stats.heal_mass(def.heal_mass_kg)
		inventory_changed.emit()
		return {"ok": true, "effect": "heal", "amount": gained}

	if not def.buff_id.is_empty():
		s.count -= 1
		if s.count <= 0:
			stacks.remove_at(stack_index)
		slime_stats.apply_buff(def.buff_id)
		inventory_changed.emit()
		return {"ok": true, "effect": "buff", "buff_id": def.buff_id}

	return {"ok": false, "reason": "no_effect"}

func apply_durability_decay(amount: float) -> void:
	if amount <= 0.0 or (stacks.is_empty() and main_hand_item == null):
		return
	var changed := false
	var i := stacks.size() - 1
	while i >= 0:
		var s := stacks[i]
		s.durability = maxf(0.0, s.durability - amount)
		changed = true
		if s.durability <= 0.001:
			var destroyed_id := s.item_id
			var destroyed_count := s.count
			stacks.remove_at(i)
			item_destroyed_by_durability.emit(destroyed_id, destroyed_count)
		i -= 1
	if main_hand_item != null:
		main_hand_item.durability = maxf(0.0, main_hand_item.durability - amount)
		changed = true
		if main_hand_item.durability <= 0.001:
			var destroyed_id := main_hand_item.item_id
			var destroyed_count := main_hand_item.count
			main_hand_item = null
			item_destroyed_by_durability.emit(destroyed_id, destroyed_count)
			main_hand_changed.emit(null)
		else:
			main_hand_changed.emit(main_hand_item)
	if changed:
		inventory_changed.emit()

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
		s.count -= 1
		new_item = ItemInstance.new(s.item_id, 1, s.durability)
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
