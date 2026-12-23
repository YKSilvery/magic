class_name Inventory
extends Node

const Mix = preload("res://scripts/data/mixture.gd")
const Resolver = preload("res://scripts/interaction/interaction_resolver.gd")

const WAND_CAST_COOLDOWN_MS := 750
const SLING_SHOT_COOLDOWN_MS := 650
const SLING_SHOT_DURABILITY_WEAR := 4.5
const SLING_AMMO_ID := "mat_pebble"
const TOOL_BELT_WEAR_RATIO := 0.5
const TOOL_BELT_ACTION_WEAR := 1.0
const MODULE_EXCHANGE_COUNT := 3
const MODULE_EXCHANGE_REQUIREMENT := "「可制作」等级的构件不可转换。请放入普通、罕见或稀有构件。"

const PORTAL_METAL_COST := 3
const PORTAL_FUEL_COST := 1.0
const FLOAT_SAC_WATER_BUOYANCY_KG := 6.0
const FLOAT_RAFT_WATER_BUOYANCY_KG := 28.0
const FLOAT_RAFT_WATER_SPEED_MULT := 1.55

signal dose_consumed(sample: Dictionary, vessel_radius: float, effect_context: Dictionary)
signal inventory_changed()
signal inventory_reset()
signal main_hand_changed(item: ItemInstance)
signal items_auto_ejected(ejected_instances: Array[ItemInstance])
signal item_destroyed_by_durability(item_id: String, count: int)
signal item_broken_by_durability(item_id: String, count: int)
# A 破损晶石药瓶 carried by the player shattered (backpack, hand or wand inlet).
# event: {item_id, display_name, units, liquid_name, liquid_color, location}
signal cracked_vial_shattered(event: Dictionary)

signal wand_charged
var manual_charge := 0.0
const WAND_CHARGE_TIME := 2.5
var _wand_idle_s := WAND_CHARGE_TIME
var _wand_ready_at_ms := 0
var free_wand_casts := false
var _sling_ready_at_ms := 0
var _module_exchange_seed := RandomNumberGenerator.new().randi()
var _module_exchange_input := ""
var module_exchange_site := ""
var _module_exchange_choices: Array[String] = []
var stacks: Array[ItemInstance] = []
var hotbar_slots: Array[ItemInstance] = [null]
var active_hotbar_index: int = 0
var main_hand_item: ItemInstance:
	get:
		if active_hotbar_index >= 0 and active_hotbar_index < hotbar_slots.size():
			return hotbar_slots[active_hotbar_index]
		return null
	set(value):
		_ensure_hotbar_array()
		hotbar_slots[active_hotbar_index] = value
var slime_stats: SlimeStats = null

func _ensure_hotbar_array() -> void:
	if hotbar_slots.is_empty():
		hotbar_slots = [null]
	active_hotbar_index = clampi(active_hotbar_index, 0, hotbar_slots.size() - 1)

func setup(stats: SlimeStats) -> void:
	slime_stats = stats
	if not slime_stats.mass_changed.is_connected(_on_mass_changed):
		slime_stats.mass_changed.connect(_on_mass_changed)

func reset() -> void:
	manual_charge = 0.0
	free_wand_casts = false
	_wand_idle_s = WAND_CHARGE_TIME
	_wand_ready_at_ms = 0
	_module_exchange_seed = RandomNumberGenerator.new().randi()
	_module_exchange_input = ""
	module_exchange_site = ""
	_module_exchange_choices.clear()
	stacks.clear()
	hotbar_slots = [null]
	active_hotbar_index = 0
	main_hand_changed.emit(null)
	inventory_reset.emit()
	inventory_changed.emit()

func get_total_mass() -> float:
	var total := 0.0
	for s in stacks:
		total += s.get_total_mass()
	for slot in hotbar_slots:
		if slot != null:
			total += slot.get_total_mass()
	return total

func get_float_sac_count() -> int:
	var total := 0
	for s in stacks:
		if s.item_id == "mat_float_sac":
			total += s.count
	for slot in hotbar_slots:
		if slot != null and slot.item_id == "mat_float_sac":
			total += slot.count
	return total

func get_float_raft_count() -> int:
	var total := 0
	for s in stacks:
		if s.item_id == "float_raft" and s.durability > 0.001:
			total += s.count
	for slot in hotbar_slots:
		if slot != null and slot.item_id == "float_raft" and slot.durability > 0.001:
			total += slot.count
	return total

func has_float_raft() -> bool:
	return get_float_raft_count() > 0

func get_water_surface_speed_mult() -> float:
	return FLOAT_RAFT_WATER_SPEED_MULT if has_float_raft() else 1.0

func get_water_effective_mass() -> float:
	var buoyancy_offset := float(get_float_sac_count()) * FLOAT_SAC_WATER_BUOYANCY_KG \
		+ float(get_float_raft_count()) * FLOAT_RAFT_WATER_BUOYANCY_KG
	return maxf(0.0, get_total_mass() - buoyancy_offset)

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
	for slot in hotbar_slots:
		if slot != null:
			total += slot.get_total_volume()
	return total

func get_max_volume() -> float:
	return INF

func get_item_count(item_id: String) -> int:
	var total := 0
	for s in stacks:
		if s.item_id == item_id:
			total += s.count
	return total

func get_active_tool_belt() -> ItemInstance:
	var best: ItemInstance = null
	var best_bonus := 0
	for candidate in stacks + hotbar_slots:
		if candidate == null or candidate.durability <= 0.001:
			continue
		var def := candidate.get_def()
		if def == null or def.hotbar_bonus_slots <= 0:
			continue
		var bonus := def.hotbar_bonus_slots
		if best == null or bonus > best_bonus or (bonus == best_bonus and candidate.durability < best.durability):
			best = candidate
			best_bonus = bonus
	return best

func has_tool_belt() -> bool:
	return get_active_tool_belt() != null

func wear_active_tool_belt(amount: float = TOOL_BELT_ACTION_WEAR) -> bool:
	if active_hotbar_index <= 0 or amount <= 0.0:
		return false
	var belt := get_active_tool_belt()
	if belt == null:
		return false
	return damage_instance(belt, amount)

func get_hotbar_size() -> int:
	var belt := get_active_tool_belt()
	if belt == null:
		return 1
	var def := belt.get_def()
	return 1 + (def.hotbar_bonus_slots if def != null else 0)

func get_hotbar_item(slot_index: int) -> ItemInstance:
	_sync_hotbar_capacity(false)
	if slot_index < 0 or slot_index >= hotbar_slots.size():
		return null
	return hotbar_slots[slot_index]

func find_hotbar_slot(inst: ItemInstance) -> int:
	if inst == null:
		return -1
	for i in range(hotbar_slots.size()):
		if hotbar_slots[i] == inst:
			return i
	return -1

func _sync_hotbar_capacity(emit_signals := true) -> bool:
	var target_size := get_hotbar_size()
	var changed := false
	var hand_changed := false
	while hotbar_slots.size() < target_size:
		hotbar_slots.append(null)
		changed = true
	if hotbar_slots.size() > target_size:
		for i in range(hotbar_slots.size() - 1, target_size - 1, -1):
			var extra := hotbar_slots[i]
			hotbar_slots.remove_at(i)
			if extra != null:
				_insert_instance_direct(extra)
			if i == active_hotbar_index:
				hand_changed = true
			changed = true
	var clamped := clampi(active_hotbar_index, 0, hotbar_slots.size() - 1)
	if clamped != active_hotbar_index:
		active_hotbar_index = clamped
		hand_changed = true
		changed = true
	if emit_signals:
		if hand_changed:
			main_hand_changed.emit(main_hand_item)
		if changed:
			inventory_changed.emit()
	return hand_changed

func select_hotbar_slot(slot_index: int) -> bool:
	_sync_hotbar_capacity(false)
	if slot_index < 0 or slot_index >= hotbar_slots.size():
		return false
	if slot_index == active_hotbar_index:
		return true
	active_hotbar_index = slot_index
	main_hand_changed.emit(main_hand_item)
	inventory_changed.emit()
	return true

func get_containers(include_main_hand := false) -> Array[ItemInstance]:
	var out: Array[ItemInstance] = []
	for s in stacks:
		var def := s.get_def()
		if def != null and def.is_container and not def.is_chargeable_weapon() and s.durability > 0.001:
			out.append(s)
	if include_main_hand:
		for slot in hotbar_slots:
			if slot != null and slot.get_container_capacity() > 0.0 and slot.durability > 0.001:
				out.append(slot)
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
		total += s.refinement_units(content_id)
	return total

func _pure_liquid_units(content_id: String) -> float:
	var total := 0.0
	for vessel in get_containers(true):
		if vessel.matches_liquid(content_id):
			total += vessel.get_contents_total_units()
	return total

func _draw_pure_liquid(content_id: String, units: float) -> float:
	var remaining := units
	for vessel in get_containers(true):
		if remaining <= 0.0:
			break
		if vessel.matches_liquid(content_id):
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
	for candidate in stacks + hotbar_slots:
		if candidate == null or candidate.durability <= 0.001:
			continue
		var definition: ItemDefinition = candidate.get_def()
		if definition != null and definition.is_chargeable_weapon():
			targets.append(candidate)
	targets.erase(source)
	return targets

func _physics_process(delta: float) -> void:
	if _wand_idle_s < WAND_CHARGE_TIME:
		_wand_idle_s += delta
		if is_wand_charged():
			wand_charged.emit()

func is_wand_charged() -> bool:
	return _wand_idle_s >= WAND_CHARGE_TIME

func is_wand_cooling_down() -> bool:
	return Time.get_ticks_msec() < _wand_ready_at_ms

func take_wand_cast() -> Dictionary:
	var held := main_hand_item
	if held == null:
		return {"ok": false, "reason": ""}
	var def := held.get_def()
	if def == null or not def.is_wand():
		return {"ok": false, "reason": ""}
	if is_wand_cooling_down():
		return {"ok": false, "reason": "cooldown"}
	if held.is_broken():
		return {"ok": false, "reason": "引液杖已损坏，请打开装配面板取出药瓶与构件"}
	var eval := WandAssembly.evaluate_circuit(held, {}, is_wand_charged())
	if not bool(eval.get("is_ready", false)):
		return {"ok": false, "reason": str(eval.get("status_reason", "液路未连通至杖尖"))}
	var cast_plan: Dictionary = eval.get("cast_plan", {})
	var effect_ctx := WandAssembly.get_combined_effect_context(held)
	# Sample a copy in the lab: retain real per-inlet doses, timing and cast counters.
	var source := held
	if free_wand_casts:
		source = ItemInstance.new(held.item_id, 1, held.durability, {}, held.states)
	var consumed := WandAssembly.consume_plan_from_bottles(source, cast_plan)
	var sample: Dictionary = consumed.get("total_sample", {})
	if sample.is_empty():
		if bool(cast_plan.get("accumulator_skipped", false)):
			var skip_cd_mult := clampf(float(cast_plan.get("cooldown_mult", 1.0)) * 0.5, 0.25, 1.0)
			_wand_ready_at_ms = Time.get_ticks_msec() + int(round(float(WAND_CAST_COOLDOWN_MS) * skip_cd_mult))
			WandAssembly.advance_cast_counter(held)
			inventory_changed.emit()
			return {
				"ok": true,
				"sample": {},
				"samples_by_inlet": {},
				"contexts_by_inlet": {},
				"cast_plan": cast_plan,
				"streams": [],
				"effect_context": effect_ctx,
				"ancient": held.item_id == "ancient_wand",
				"wand": held,
				"accumulator_skipped": true,
				"accumulator_charge": int(cast_plan.get("accumulator_charge", 1)),
				"accumulator_period": int(cast_plan.get("accumulator_period", 3)),
			}
		return {"ok": false, "reason": "药瓶已空"}
	if manual_charge > 0.0:
		WandAssembly.apply_manual_charge(cast_plan.deliveries, manual_charge)
	_wand_idle_s = 0.0
	var cd_mult := clampf(float(cast_plan.get("cooldown_mult", 1.0)), 0.35, 3.0)
	_wand_ready_at_ms = Time.get_ticks_msec() + int(round(float(WAND_CAST_COOLDOWN_MS) * cd_mult))
	var dur_mult := clampf(float(cast_plan.get("durability_mult", 1.0)), 0.25, 3.0)
	var wear := ItemInstance.Mixture.total(sample) * def.wear_per_charge_unit * dur_mult
	if not free_wand_casts:
		if wear > 0.0:
			damage_instance(held, wear)
		wear_active_tool_belt(TOOL_BELT_ACTION_WEAR)
	WandAssembly.advance_cast_counter(held)
	inventory_changed.emit()
	return {
		"ok": true,
		"sample": sample,
		"samples_by_inlet": consumed.get("samples_by_inlet", {}),
		"contexts_by_inlet": consumed.get("contexts_by_inlet", {}),
		"cast_plan": cast_plan,
		"streams": eval.get("streams", []),
		"effect_context": effect_ctx,
		"ancient": held.item_id == "ancient_wand",
		"wand": held,
	}

func take_wand_dose() -> Dictionary:
	var res := take_wand_cast()
	if bool(res.get("ok", false)):
		return res.get("sample", {})
	return {}

func is_sling_cooling_down() -> bool:
	return Time.get_ticks_msec() < _sling_ready_at_ms

func take_sling_shot() -> Dictionary:
	var sling := main_hand_item
	var definition := sling.get_def() if sling != null else null
	if sling == null or sling.is_broken():
		return {}
	if is_sling_cooling_down() or definition == null or not definition.is_sling():
		return {"ok": false, "reason": "not_ready"}
	if get_item_count(SLING_AMMO_ID) < 1:
		return {"ok": false, "reason": "no_ammo"}
	var base_effects := definition.effects.duplicate(true)
	if not consume_item(SLING_AMMO_ID, 1):
		return {"ok": false, "reason": "no_ammo"}
	_sling_ready_at_ms = Time.get_ticks_msec() + SLING_SHOT_COOLDOWN_MS
	damage_instance(sling, SLING_SHOT_DURABILITY_WEAR)
	wear_active_tool_belt(TOOL_BELT_ACTION_WEAR)
	inventory_changed.emit()
	return {
		"ok": true,
		"base_effects": base_effects,
	}

func get_wand_assembly_inventory_entries() -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	for i in range(hotbar_slots.size()):
		var inst := hotbar_slots[i]
		if inst == null or inst.count <= 0:
			continue
		var def := inst.get_def()
		if def == null:
			continue
		if def.is_container:
			entries.append({
				"instance": inst,
				"is_hotbar": true,
				"slot_index": i,
				"stack_index": -1,
				"kind": "bottle",
			})
		elif def.is_wand_module():
			entries.append({
				"instance": inst,
				"is_hotbar": true,
				"slot_index": i,
				"stack_index": -1,
				"kind": "module",
			})
	for i in range(stacks.size()):
		var inst := stacks[i]
		if inst == null or inst.count <= 0:
			continue
		var def := inst.get_def()
		if def == null:
			continue
		if def.is_container:
			entries.append({
				"instance": inst,
				"is_hotbar": false,
				"slot_index": -1,
				"stack_index": i,
				"kind": "bottle",
			})
		elif def.is_wand_module():
			entries.append({
				"instance": inst,
				"is_hotbar": false,
				"slot_index": -1,
				"stack_index": i,
				"kind": "module",
			})
	return entries

func take_single_unit_of_instance(target: ItemInstance) -> ItemInstance:
	if target == null:
		return null
	var hotbar_idx := find_hotbar_slot(target)
	if hotbar_idx >= 0:
		if target.count > 1:
			target.count -= 1
			var unit := ItemInstance.new(target.item_id, 1, target.durability)
			inventory_changed.emit()
			return unit
		hotbar_slots[hotbar_idx] = null
		var hand_changed := hotbar_idx == active_hotbar_index
		if _sync_hotbar_capacity(false):
			hand_changed = true
		if hand_changed:
			main_hand_changed.emit(main_hand_item)
		inventory_changed.emit()
		return target
	var stack_idx := stacks.find(target)
	if stack_idx >= 0:
		if target.count > 1:
			target.count -= 1
			var unit := ItemInstance.new(target.item_id, 1, target.durability)
			inventory_changed.emit()
			return unit
		stacks.remove_at(stack_idx)
		if _sync_hotbar_capacity(false):
			main_hand_changed.emit(main_hand_item)
		inventory_changed.emit()
		return target
	return null

func return_disassembled_item(inst: ItemInstance) -> bool:
	if inst == null or inst.count <= 0:
		return false
	if add_instance(inst):
		return true
	if owns_instance(inst):
		return true
	_insert_instance_direct(inst)
	_sync_hotbar_capacity(false)
	inventory_changed.emit()
	return true

const IMMERSION_INTERVAL := 0.25
const IMMERSION_UNITS_PER_SECOND := 1.0

func _vessel_space(vessel: ItemInstance) -> float:
	if vessel == null or vessel.durability <= 0.001:
		return 0.0
	var capacity := vessel.get_container_capacity()
	return maxf(0.0, capacity - vessel.get_contents_total_units()) if capacity > 0.0 else 0.0

func water_fill_limit(vessel: ItemInstance) -> float:
	if vessel != main_hand_item:
		return 0.0
	return minf(_vessel_space(vessel), get_free_carry_mass() / ItemDatabase.get_item("water").mass_kg)

# Store vessel references, not slot indices: a network reply may arrive after a swap.
func immersion_plan() -> Dictionary:
	var plan := {}
	for vessel in hotbar_slots:
		var amount := minf(_vessel_space(vessel), IMMERSION_INTERVAL * IMMERSION_UNITS_PER_SECOND)
		if amount > 0.0001:
			plan[vessel] = amount
	return plan

func immersion_demand(plan: Dictionary) -> float:
	var total := 0.0
	for vessel in plan:
		total += float(plan[vessel])
	return minf(total, get_free_carry_mass() / ItemDatabase.get_item("water").mass_kg)

func fill_immersed(plan: Dictionary, sample: Dictionary) -> void:
	if sample.is_empty():
		return
	var requested := 0.0
	for vessel in plan:
		requested += float(plan[vessel])
	if requested <= 0.0:
		return
	# Share limited stock and carrying capacity proportionally across open vessels.
	var ratio := minf(Mix.total(sample), immersion_demand(plan)) / requested
	var changed := false
	for vessel: ItemInstance in plan:
		if not hotbar_slots.has(vessel):
			continue
		var amount := minf(_vessel_space(vessel), float(plan[vessel]) * ratio)
		if amount > 0.0 and not vessel.add_mixture(Mix.sample(sample, amount)).is_empty():
			changed = true
	if changed:
		inventory_changed.emit()

func draw_water(vessel: ItemInstance, units: float) -> float:
	if not is_finite(units) or units <= 0.0:
		return 0.0
	var amount := minf(units, water_fill_limit(vessel))
	if amount <= 0.0:
		return 0.0
	var added := float(vessel.add_mixture({"water": amount}).get("water", 0.0))
	if added > 0.0:
		inventory_changed.emit()
	return added

func get_pour_capacity(target: ItemInstance) -> float:
	if target == null:
		return 0.0
	var def := target.get_def()
	if def != null and def.is_container and target.count > 1:
		return def.container_capacity
	return target.get_channel_capacity()

func transfer_contents(source: ItemInstance, target: ItemInstance, units: float) -> Dictionary:
	if not owns_instance(source) or not owns_instance(target) or source == target:
		return {}
	var target_definition := target.get_def()
	if target_definition != null and target_definition.is_chargeable_weapon() and (source.get_container_capacity() <= 0.0
			or target.durability <= 0.001):
		return {}
	if target.count > 1 and target.contents.is_empty():
		var single := target.duplicate_split(1)
		if single == null:
			return {}
		var moved_single := source.transfer_to(single, units)
		if moved_single.is_empty():
			target.count += 1
			return {}
		stacks.append(single)
		inventory_changed.emit()
		return moved_single
	var moved := source.transfer_to(target, units)
	if not moved.is_empty():
		inventory_changed.emit()
	return moved

func advance_states(dt: float) -> void:
	var expired := false
	var events: Array = []
	for i in range(stacks.size() - 1, -1, -1):
		var s := stacks[i]
		if s.states.is_empty() and not s.is_cracked_vial():
			continue
		var start := events.size()
		if s.advance_states(dt, events):
			expired = true
		_tag_events(events, start, "backpack")
		if s.is_shattered():
			stacks.remove_at(i)
	for i in range(hotbar_slots.size()):
		var slot := hotbar_slots[i]
		if slot == null or (slot.states.is_empty() and not slot.is_cracked_vial()):
			continue
		var start := events.size()
		if slot.advance_states(dt, events):
			_tag_events(events, start, "hand")
			if slot.is_shattered():
				hotbar_slots[i] = null
			if i == active_hotbar_index:
				main_hand_changed.emit(main_hand_item)
			expired = true
	if expired:
		inventory_changed.emit()
	for event in events:
		cracked_vial_shattered.emit(event)

static func _tag_events(events: Array, start: int, location: String) -> void:
	for i in range(start, events.size()):
		if String(events[i].get("location", "")).is_empty():
			events[i]["location"] = location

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

func take_one_unit_from_hotbar(slot_index: int) -> ItemInstance:
	var item := get_hotbar_item(slot_index)
	if item == null:
		return null
	if item.count == 1:
		return drop_hotbar_slot(slot_index)
	var taken := item.duplicate_split(1)
	if taken != null:
		if slot_index == active_hotbar_index:
			main_hand_changed.emit(item)
		inventory_changed.emit()
	return taken

# Adds an already constructed ItemInstance (preserving container contents & durability)
func add_instance(inst: ItemInstance) -> bool:
	if inst == null or inst.count <= 0 or inst.durability <= 0.0:
		return false
	var def := inst.get_def()
	if def == null or not def.can_pick_up or def.requires_container:
		return false
	if inst.get_total_mass() > get_free_carry_mass() + 0.0001:
		return false
	if stacks.has(inst) or find_hotbar_slot(inst) >= 0:
		return false
	if not inst.has_instance_data() and not def.is_mortar_tool and def.max_stack > 1:
		var added := add_item(inst.item_id, inst.count, inst.durability)
		return added == inst.count
	stacks.append(inst)
	_sync_hotbar_capacity(false)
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
	var allow_stack := (not def.is_mortar_tool and def.max_stack > 1)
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

	_sync_hotbar_capacity(false)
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
		if _sync_hotbar_capacity(false):
			main_hand_changed.emit(main_hand_item)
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
		if _sync_hotbar_capacity(false):
			main_hand_changed.emit(main_hand_item)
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

static func is_stack_craftable_ingredient(inst: ItemInstance) -> bool:
	if inst == null or inst.count <= 0:
		return false
	var def := inst.get_def()
	if def != null and def.is_container:
		return inst.get_contents_total_units() <= 0.0001
	return not inst.has_instance_data()

func count_craftable_item(item_id: String) -> int:
	var total := 0
	for s in stacks:
		if s != null and s.item_id == item_id and is_stack_craftable_ingredient(s):
			total += s.count
	return total

func consume_craftable_items(items: Array[Dictionary], notify: bool = true) -> bool:
	var counts := {}
	for req in items:
		var id := String(req.get("item_id", ""))
		var cnt := int(req.get("count", 0))
		if id.is_empty() or cnt <= 0:
			continue
		counts[id] = int(counts.get(id, 0)) + cnt
	if counts.is_empty():
		return true
	for id in counts.keys():
		if count_craftable_item(String(id)) < int(counts[id]):
			return false
	var removed_any := false
	for s: ItemInstance in stacks.duplicate():
		var needed := int(counts.get(s.item_id, 0))
		if needed <= 0 or not is_stack_craftable_ingredient(s):
			continue
		var take := mini(needed, s.count)
		s.count -= take
		counts[s.item_id] = needed - take
		removed_any = true
		if s.count <= 0:
			stacks.erase(s)
	if removed_any:
		if _sync_hotbar_capacity(false):
			main_hand_changed.emit(main_hand_item)
		if notify:
			inventory_changed.emit()
	return true

func _read_recipe_scroll(scroll: ItemInstance) -> Dictionary:
	if not owns_instance(scroll) or scroll.item_id != "recipe_scroll" or scroll.count <= 0 or scroll.has_instance_data():
		return {"ok": false, "reason": "卷轴无法使用。"}
	var options := RecipeUnlockManager.scroll_choices()
	if options.is_empty():
		return {"ok": false, "reason": "当前没有可通过卷轴学会的高级配方。"}
	_spend_unit(scroll)
	var id: String = options.pick_random()
	RecipeUnlockManager.unlock_recipe(id)
	inventory_changed.emit()
	return {"ok": true, "effect": "research", "recipe_id": id,
		"message": "学会配方 · " + String(ItemDatabase.get_recipe(id).name)}

func get_module_exchange_choices() -> Array[String]:
	return _module_exchange_choices.duplicate()

static func _same_tier_alternatives(item_id: String) -> Array[String]:
	if not WandModuleCatalog.is_valid_module(item_id):
		return []
	var pool := WandModuleCatalog.get_all_module_ids_by_rarity(WandModuleCatalog.get_rarity(item_id))
	pool.erase(item_id)
	return pool

func begin_module_exchange(item_id: String, site := "") -> Dictionary:
	if not _module_exchange_choices.is_empty():
		return {"ok": false, "reason": "请先领取上次的构件。"}
	if not WandModuleCatalog.is_exchangeable(item_id):
		return {"ok": false, "reason": MODULE_EXCHANGE_REQUIREMENT}
	var pool := _same_tier_alternatives(item_id)
	if pool.size() < MODULE_EXCHANGE_COUNT:
		return {"ok": false, "reason": "没有足够的同等级构件可供转换。"}
	var costs := [{"item_id": "cognition_crystal", "count": 1}, {"item_id": item_id, "count": 1}]
	if take_ingredients(costs, false).is_empty():
		return {"ok": false, "reason": "背包中需要一枚认知水晶和一个所选构件。"}

	# Save the next draw as well as paid offers: loading a pre-payment save
	# and repeating the same exchange must not reroll it.
	var rng := RandomNumberGenerator.new()
	rng.seed = _module_exchange_seed
	_module_exchange_input = item_id
	module_exchange_site = site
	for i in MODULE_EXCHANGE_COUNT:
		_module_exchange_choices.append(pool.pop_at(rng.randi_range(0, pool.size() - 1)))
	_module_exchange_seed = rng.randi()
	inventory_changed.emit()
	return {"ok": true, "choices": get_module_exchange_choices(), "message": "请选择一个构件，其余两个将销毁。"}

func claim_module_exchange(item_id: String) -> Dictionary:
	if not _module_exchange_choices.has(item_id):
		return {"ok": false, "reason": "请选择本次提供的构件。"}
	# add_item emits inventory_changed on success. Retire the offer before
	# notifying listeners, and restore it unchanged on insufficient capacity.
	var choices := _module_exchange_choices
	var source := _module_exchange_input
	var site := module_exchange_site
	_module_exchange_choices = []
	_module_exchange_input = ""
	module_exchange_site = ""
	if add_item(item_id, 1) != 1:
		_module_exchange_choices = choices
		_module_exchange_input = source
		module_exchange_site = site
		return {"ok": false, "reason": "背包负重不足，腾出空间后可再来领取。"}
	return {"ok": true, "item_id": item_id, "site": site, "message": "获得构件 · " + ItemDatabase.get_item(item_id).display_name}

func serialize_module_exchange() -> Dictionary:
	return {"seed": _module_exchange_seed, "input": _module_exchange_input, "choices": get_module_exchange_choices(), "site": module_exchange_site}

# Called after reset(), before restored inventory observers are notified.
func restore_module_exchange(data: Variant) -> void:
	if not data is Dictionary:
		return
	if data.get("seed") is int or data.get("seed") is float:
		_module_exchange_seed = int(data.seed)
	if not data.get("input") is String or not data.get("choices") is Array or data.choices.size() != MODULE_EXCHANGE_COUNT:
		return
	# Previously paid craftable offers may still be claimed once. Dropping one
	# here would strand its reserved prototype and lose both paid ingredients.
	var pool := _same_tier_alternatives(data.input)
	for id in data.choices:
		if not id is String or not pool.has(id):
			return
		pool.erase(id)
	_module_exchange_input = data.input
	module_exchange_site = str(data.get("site", ""))
	_module_exchange_choices.assign(data.choices)

func damage_instance(inst: ItemInstance, amount: float) -> bool:
	if inst == null or amount <= 0.0:
		return false
	var hotbar_idx := find_hotbar_slot(inst)
	var held := hotbar_idx >= 0
	var index := -1 if held else stacks.find(inst)
	if not held and index < 0:
		return false
	inst.durability = maxf(0.0, inst.durability - amount)
	var broken := inst.durability <= 0.001
	var hand_changed := hotbar_idx == active_hotbar_index
	if broken:
		inst.durability = 0.0
		var def := inst.get_def()
		if def != null and def.category == "weapon":
			item_broken_by_durability.emit(inst.item_id, inst.count)
			if hand_changed:
				main_hand_changed.emit(main_hand_item)
			inventory_changed.emit()
			return true
		if def != null and def.is_chargeable_weapon():
			inst.contents.clear()
		if held:
			hotbar_slots[hotbar_idx] = null
		else:
			stacks.remove_at(index)
		if _sync_hotbar_capacity(false):
			hand_changed = true
		item_destroyed_by_durability.emit(inst.item_id, inst.count)
	if hand_changed:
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
		var eff := String(result.get("effect", ""))
		if eff not in ["remote_portal_teleport", "read_record"]:
			wear_active_tool_belt(TOOL_BELT_ACTION_WEAR)
		main_hand_changed.emit(main_hand_item)
	return result

func owns_instance(item: ItemInstance) -> bool:
	return item != null and (find_hotbar_slot(item) >= 0 or stacks.has(item))

func _find_teleport_device(preferred: ItemInstance = null) -> ItemInstance:
	if preferred != null and owns_instance(preferred) and preferred.item_id == "simple_teleport_device" and preferred.count > 0:
		return preferred
	if main_hand_item != null and main_hand_item.item_id == "simple_teleport_device" and main_hand_item.count > 0:
		return main_hand_item
	for slot_item in hotbar_slots:
		if slot_item != null and slot_item.item_id == "simple_teleport_device" and slot_item.count > 0:
			return slot_item
	for stack in stacks:
		if stack.item_id == "simple_teleport_device" and stack.count > 0:
			return stack
	return null

func has_teleport_device(preferred: ItemInstance = null) -> bool:
	return _find_teleport_device(preferred) != null

func consume_teleport_device(preferred: ItemInstance = null) -> bool:
	var target := _find_teleport_device(preferred)
	if target == null:
		return false
	var held := target == main_hand_item
	_spend_unit(target)
	if held:
		wear_active_tool_belt(TOOL_BELT_ACTION_WEAR)
	if _sync_hotbar_capacity(false) or held:
		main_hand_changed.emit(main_hand_item)
	inventory_changed.emit()
	return true

func consume_placed_item(item: ItemInstance) -> bool:
	if not owns_instance(item) or item.count <= 0 or item.get_def().placed_scene == null:
		return false
	var held := item == main_hand_item
	_spend_unit(item)
	if _sync_hotbar_capacity(false) or held:
		main_hand_changed.emit(main_hand_item)
	inventory_changed.emit()
	return true

func _spend_unit(item: ItemInstance) -> void:
	if item.count > 1:
		item.count -= 1
		return
	var hotbar_idx := find_hotbar_slot(item)
	if hotbar_idx >= 0:
		hotbar_slots[hotbar_idx] = null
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
	if s.item_id == "simple_teleport_device":
		return {"ok": true, "effect": "remote_portal_teleport", "item": s}
	if s.item_id == "old_electronic_record":
		return {"ok": true, "effect": "read_record", "item": s}
	if s.item_id == "recipe_scroll":
		return _read_recipe_scroll(s)
	# Reserve the requested dose before applying any effects.
	if def.is_container and not def.is_chargeable_weapon():
		var sample := s.get_drink_sample(drink_units)
		var blocker := ItemInstance.get_drink_blocker(sample)
		if not blocker.is_empty():
			return {"ok": false, "reason": blocker}
		var effect_ctx := s.get_effect_context()
		var consumed := s.take_sample(Mix.total(sample))
		var actions := Resolver.consume_sample(slime_stats, consumed, effect_ctx)
		dose_consumed.emit(consumed, def.shatter_radius, effect_ctx)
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
	dose_consumed.emit(sample, def.shatter_radius, {})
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
	if actions.has("purify"):
		messages.append("当前所有状态减弱 %.0f%%" % (float(actions.purify) * 100.0))
	var healed := _healed_by_dose(actions)
	if healed > 0.0:
		messages.append("将逐渐恢复 %.2f kg" % healed)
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

func equip_to_hotbar_from_stack(stack_index: int, slot_index: int) -> bool:
	_sync_hotbar_capacity(false)
	if stack_index < 0 or stack_index >= stacks.size():
		return false
	if slot_index < 0 or slot_index >= hotbar_slots.size():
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
	if hotbar_slots[slot_index] != null:
		var prev := hotbar_slots[slot_index]
		_insert_instance_direct(prev)
	hotbar_slots[slot_index] = new_item
	var hand_changed := slot_index == active_hotbar_index
	if _sync_hotbar_capacity(false):
		hand_changed = true
	if hand_changed:
		main_hand_changed.emit(main_hand_item)
	inventory_changed.emit()
	return true

func equip_to_main_hand_from_stack(stack_index: int) -> bool:
	return equip_to_hotbar_from_stack(stack_index, active_hotbar_index)

func swap_hotbar_slots(slot_a: int, slot_b: int) -> bool:
	_sync_hotbar_capacity(false)
	if slot_a < 0 or slot_a >= hotbar_slots.size() or slot_b < 0 or slot_b >= hotbar_slots.size():
		return false
	if slot_a == slot_b:
		return false
	var tmp := hotbar_slots[slot_a]
	hotbar_slots[slot_a] = hotbar_slots[slot_b]
	hotbar_slots[slot_b] = tmp
	if slot_a == active_hotbar_index or slot_b == active_hotbar_index:
		main_hand_changed.emit(main_hand_item)
	inventory_changed.emit()
	return true

func unequip_hotbar_slot(slot_index: int) -> bool:
	_sync_hotbar_capacity(false)
	if slot_index < 0 or slot_index >= hotbar_slots.size() or hotbar_slots[slot_index] == null:
		return false
	var prev := hotbar_slots[slot_index]
	hotbar_slots[slot_index] = null
	_insert_instance_direct(prev)
	var hand_changed := slot_index == active_hotbar_index
	if _sync_hotbar_capacity(false):
		hand_changed = true
	if hand_changed:
		main_hand_changed.emit(main_hand_item)
	inventory_changed.emit()
	return true

func unequip_main_hand() -> bool:
	return unequip_hotbar_slot(active_hotbar_index)

func drop_hotbar_slot(slot_index: int) -> ItemInstance:
	_sync_hotbar_capacity(false)
	if slot_index < 0 or slot_index >= hotbar_slots.size() or hotbar_slots[slot_index] == null:
		return null
	var out := hotbar_slots[slot_index]
	hotbar_slots[slot_index] = null
	var hand_changed := slot_index == active_hotbar_index
	if _sync_hotbar_capacity(false):
		hand_changed = true
	if hand_changed:
		main_hand_changed.emit(main_hand_item)
	inventory_changed.emit()
	return out

func drop_main_hand() -> ItemInstance:
	return drop_hotbar_slot(active_hotbar_index)

func _on_mass_changed(new_mass: float, old_mass: float) -> void:
	if new_mass < old_mass:
		enforce_capacity()

const CARRY_EPS := 0.0001

func enforce_capacity() -> Array[ItemInstance]:
	var ejected: Array[ItemInstance] = []
	if slime_stats != null and slime_stats.is_dead:
		return ejected
	var excess := get_total_mass() - get_max_carry_mass()
	if excess <= CARRY_EPS:
		return ejected

	var held := main_hand_item
	while excess > CARRY_EPS and not stacks.is_empty():
		var raw: Array[ItemInstance] = []
		var made: Array[ItemInstance] = []
		var raw_mass := 0.0
		for item in stacks:
			if item.count <= 0:
				continue
			var def := item.get_def()
			if def != null and def.category == "material" and not def.is_craft_output:
				raw.append(item)
				raw_mass += item.get_total_mass()
			else:
				made.append(item)
		# Only sacrifice finished goods for the shortfall. Their indivisible mass
		# can cover some or all of the raw materials we would otherwise lose.
		var goods := _ejection_plan(made, excess - raw_mass)
		for item: ItemInstance in goods:
			excess -= item.get_total_mass() * int(goods[item]) / item.count
		var plan := _ejection_plan(raw, excess)
		plan.merge(goods)
		if plan.is_empty():
			break
		for item: ItemInstance in plan:
			ejected.append(item.duplicate_split(plan[item]))
			if item.count == 0:
				stacks.erase(item)
		# Losing a belt can remove the selected slot. Keep the same instance
		# in hand and only reconsider items returned to the backpack.
		var slots_left := get_hotbar_size()
		if slots_left >= hotbar_slots.size():
			break
		if held != null and active_hotbar_index >= slots_left:
			hotbar_slots[active_hotbar_index] = hotbar_slots[0]
			hotbar_slots[0] = held
			active_hotbar_index = 0
		_sync_hotbar_capacity(false)
		excess = get_total_mass() - get_max_carry_mass()

	if not ejected.is_empty():
		if main_hand_item != held:
			main_hand_changed.emit(main_hand_item)
		inventory_changed.emit()
		items_auto_ejected.emit(ejected)
	return ejected

# Bounded subset sum. Keep one partial plan per gram; use actual mass for
# completion so fractional liquid loads never round up to a false success.
func _ejection_plan(items: Array[ItemInstance], target: float) -> Dictionary:
	var result := {}
	if target <= CARRY_EPS:
		return result
	var available := 0.0
	for item in items:
		available += item.get_total_mass()
	if available <= target + CARRY_EPS:
		for item in items:
			if item.get_total_mass() > 0.0:
				result[item] = item.count
		return result
	var partial := {0: {"mass": 0.0, "count": 0, "quality": 0.0}}
	var best := {}
	for item in items:
		var unit := item.get_total_mass() / item.count
		if unit <= 0.0:
			continue
		# Binary bundles allow every split without iterating over every unit.
		var remaining := item.count
		var bundle := 1
		while remaining > 0:
			var take := mini(bundle, remaining)
			remaining -= take
			bundle *= 2
			for prev: Dictionary in partial.values():
				var mass: float = prev.mass + unit * take
				var complete := mass + CARRY_EPS >= target
				var key := roundi(mass * 1000.0)
				var old: Dictionary = best if complete else partial.get(key, {})
				var count: int = prev.count + take
				var quality: float = prev.quality + item.durability * take
				if not old.is_empty():
					var diff: float = mass - old.mass
					if absf(diff) < 1e-9:
						if count > old.count or (count == old.count and quality >= old.quality):
							continue
					elif (complete and diff > 0) or (not complete and diff < 0):
						continue
				var step := {"mass": mass, "count": count, "quality": quality, "prev": prev, "item": item, "take": take}
				if complete:
					best = step
				else:
					partial[key] = step
	while best.has("item"):
		result[best.item] = int(result.get(best.item, 0)) + best.take
		best = best.prev
	return result
