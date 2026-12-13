class_name CraftChainResolver
extends RefCounted

static func get_recipe_station_tier(recipe: Dictionary) -> int:
	return int(recipe.get("station_tier", 1 if bool(recipe.get("requires_workbench", false)) else 0))

static func resolve(recipe: Dictionary, inventory: Inventory, available_station_tier: int, check_unlocked: bool = true) -> Dictionary:
	var empty_consume: Array[Dictionary] = []
	var empty_missing: Array[Dictionary] = []
	var empty_expanded: Array[Dictionary] = []
	var empty_leftovers: Array[Dictionary] = []
	if recipe.is_empty():
		return {
			"can_craft": false,
			"used_chain": false,
			"consume_items": empty_consume,
			"missing_items": empty_missing,
			"expanded_steps": empty_expanded,
			"leftover_outputs": empty_leftovers,
		}

	var inv_pool: Dictionary = {}
	if inventory != null:
		for s in inventory.stacks:
			if s == null or s.count <= 0:
				continue
			if Inventory.is_stack_craftable_ingredient(s):
				inv_pool[s.item_id] = int(inv_pool.get(s.item_id, 0)) + s.count

	var state := {
		"inv_pool": inv_pool,
		"initial_inv_pool": inv_pool.duplicate(),
		"surplus_pool": {},
		"surplus_order": [] as Array[String],
		"consume_map": {},
		"consume_order": [] as Array[String],
		"missing_deficit": {},
		"missing_order": [] as Array[String],
		"expanded_map": {},
		"expanded_order": [] as Array[String],
		"used_chain": false,
		"can_craft": true,
		"visiting": {},
	}

	var root_output := String(recipe.get("output_id", ""))
	if not root_output.is_empty():
		state["visiting"][root_output] = true

	var inputs: Array = recipe.get("inputs", [])
	for inp in inputs:
		var item_id := String(inp.get("item_id", ""))
		var count := int(inp.get("count", 0))
		_resolve_requirement(item_id, count, available_station_tier, check_unlocked, state)

	var consume_items: Array[Dictionary] = []
	for id: String in state["consume_order"]:
		var cnt := int(state["consume_map"].get(id, 0))
		if cnt > 0:
			consume_items.append({"item_id": id, "count": cnt})

	var missing_items: Array[Dictionary] = []
	for id: String in state["missing_order"]:
		var def_cnt := int(state["missing_deficit"].get(id, 0))
		if def_cnt > 0:
			var have := int(state["initial_inv_pool"].get(id, 0))
			var need := int(state["consume_map"].get(id, 0)) + def_cnt
			missing_items.append({"item_id": id, "have": have, "need": need})

	var expanded_steps: Array[Dictionary] = []
	for rid: String in state["expanded_order"]:
		expanded_steps.append(state["expanded_map"][rid])

	var leftover_outputs: Array[Dictionary] = []
	if bool(state["can_craft"]):
		for id: String in state["surplus_order"]:
			var extra := int(state["surplus_pool"].get(id, 0))
			if extra > 0:
				leftover_outputs.append({"item_id": id, "count": extra})

	return {
		"can_craft": bool(state["can_craft"]),
		"used_chain": bool(state["used_chain"]),
		"consume_items": consume_items,
		"missing_items": missing_items,
		"expanded_steps": expanded_steps,
		"leftover_outputs": leftover_outputs,
	}

static func _resolve_requirement(
	item_id: String,
	count: int,
	available_station_tier: int,
	check_unlocked: bool,
	state: Dictionary
) -> void:
	if item_id.is_empty() or count <= 0:
		return

	var remaining := count

	# 1) Reuse surplus produced by earlier sub-recipe batches in this same plan
	var surplus_avail := int(state["surplus_pool"].get(item_id, 0))
	if surplus_avail > 0:
		var take_surplus := mini(surplus_avail, remaining)
		state["surplus_pool"][item_id] = surplus_avail - take_surplus
		remaining -= take_surplus
		if remaining <= 0:
			return

	# 2) Consume directly from available inventory pool (empty containers only for containers)
	var inv_avail := int(state["inv_pool"].get(item_id, 0))
	if inv_avail > 0:
		var take_inv := mini(inv_avail, remaining)
		state["inv_pool"][item_id] = inv_avail - take_inv
		if not state["consume_map"].has(item_id):
			state["consume_order"].append(item_id)
		state["consume_map"][item_id] = int(state["consume_map"].get(item_id, 0)) + take_inv
		remaining -= take_inv
		if remaining <= 0:
			return

	# 3) Deficit remains — try to expand via an eligible craft sub-recipe
	var sub := _find_sub_recipe(item_id, available_station_tier, check_unlocked, state["visiting"])
	if sub.is_empty():
		state["can_craft"] = false
		if not state["missing_deficit"].has(item_id):
			state["missing_order"].append(item_id)
		state["missing_deficit"][item_id] = int(state["missing_deficit"].get(item_id, 0)) + remaining
		return

	var sub_id := String(sub.get("id", ""))
	var out_cnt := maxi(1, int(sub.get("output_count", 1)))
	var batches := int(ceili(float(remaining) / float(out_cnt)))
	var produced := batches * out_cnt
	var surplus := produced - remaining

	state["used_chain"] = true
	if not state["expanded_map"].has(sub_id):
		state["expanded_order"].append(sub_id)
		state["expanded_map"][sub_id] = {
			"item_id": item_id,
			"count": remaining,
			"recipe_id": sub_id,
		}
	else:
		state["expanded_map"][sub_id]["count"] = int(state["expanded_map"][sub_id]["count"]) + remaining

	state["visiting"][item_id] = true
	var sub_inputs: Array = sub.get("inputs", [])
	for sub_inp in sub_inputs:
		var sub_item_id := String(sub_inp.get("item_id", ""))
		var sub_need := int(sub_inp.get("count", 0)) * batches
		_resolve_requirement(sub_item_id, sub_need, available_station_tier, check_unlocked, state)
	state["visiting"].erase(item_id)

	if surplus > 0:
		if not state["surplus_pool"].has(item_id):
			state["surplus_order"].append(item_id)
		state["surplus_pool"][item_id] = int(state["surplus_pool"].get(item_id, 0)) + surplus

static func _find_sub_recipe(
	item_id: String,
	available_station_tier: int,
	check_unlocked: bool,
	visiting: Dictionary
) -> Dictionary:
	if visiting.has(item_id):
		return {}
	for r in ItemDatabase.get_craft_recipes():
		if String(r.get("output_id", "")) != item_id:
			continue
		if get_recipe_station_tier(r) > available_station_tier:
			continue
		var rid := String(r.get("id", ""))
		if check_unlocked and not RecipeUnlockManager.is_unlocked(rid):
			continue
		var inputs: Array = r.get("inputs", [])
		if inputs.is_empty():
			continue
		return r
	return {}

static func consume_resolved(inventory: Inventory, plan: Dictionary) -> bool:
	if inventory == null or plan.is_empty() or not bool(plan.get("can_craft", false)):
		return false
	var raw_items: Array = plan.get("consume_items", [])
	var typed_items: Array[Dictionary] = []
	for entry in raw_items:
		if entry is Dictionary:
			typed_items.append(entry)
	return inventory.consume_craftable_items(typed_items, true)
