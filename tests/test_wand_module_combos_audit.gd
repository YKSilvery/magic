extends SceneTree

const WAND_BOLT_SCRIPT := preload("res://scripts/world/wand_bolt.gd")
const RUNNER := preload("res://scripts/world/wand_delivery_runner.gd")

var _failures: Array[String] = []
var _checks: int = 0


class _MockCaster extends CharacterBody3D:
	var received: Array[Dictionary] = []

	func get_interaction_responses(_context: Dictionary) -> Dictionary:
		return {
			"damage_strength": 1.0,
			"burning": 1.0,
			"wet": 1.0,
			"frost": 1.0,
			"shock": 1.0,
			"heal_fraction": 1.0,
		}

	func apply_interaction(accepted: Dictionary, context: Dictionary) -> Variant:
		received.append({"accepted": accepted.duplicate(true), "context": context.duplicate(true)})
		return true


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures.append(msg)
		push_error("FAIL: " + msg)


func _approx(a: float, b: float, eps: float = 0.005) -> bool:
	return absf(a - b) <= eps


func _make_custom_wand(grid_w: int, grid_h: int, inlets: Array, outlet_rows: Array) -> ItemInstance:
	var wand := ItemInstance.new("simple_wand", 1, 100.0)
	var asm := WandAssembly.ensure_assembly(wand)
	asm["grid_w"] = grid_w
	asm["grid_h"] = grid_h
	asm["inlets"] = inlets
	asm["outlet_rows"] = outlet_rows
	asm["modules"] = []
	asm["cast_counter"] = 0
	return wand


func _make_distilled_vial(effects: Dictionary, units: float = 2.0) -> ItemInstance:
	var vial := ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": units})
	vial.states[ItemInstance.DISTILLED_EFFECTS_STATE] = effects.duplicate(true)
	return vial


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_area1_heterogeneous_branch_merging()
	_test_area2_stacked_multipliers_and_partial_draw()
	_test_area3_stateful_valves_multi_branch()
	_test_area4_coupler_combos_and_nesting()
	_test_area5_nutrient_reflux_and_effect_ops()

	if _failures.is_empty():
		print("ALL AUDIT COMBO TESTS PASSED (%d checks)" % _checks)
		quit(0)
	else:
		print("AUDIT COMBO TESTS FAILED (%d failures / %d checks)" % [_failures.size(), _checks])
		for f in _failures:
			print("  - " + f)
		quit(1)


# =============================================================================
# Area 1: Merging heterogeneous branches (pipe_tee / pipe_cross)
# =============================================================================
func _test_area1_heterogeneous_branch_merging() -> void:
	# 1A: mod_conv_wet_frost (branch A) + mod_double_dmg (branch B) merge at pipe_tee
	var w1 := _make_custom_wand(3, 2, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
		{"id": "inlet_1", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [0, 1])
	# Row 0: (0,0) mod_conv_wet_frost -> (1,0) elbow rot 3 (LEFT, DOWN) -> enters (1,1) from UP
	WandAssembly.place_module(w1, "mod_conv_wet_frost", 0, 0, 0)
	WandAssembly.place_module(w1, "pipe_elbow", 1, 0, 3)
	# Row 1: (0,1) mod_double_dmg -> (1,1) pipe_tee rot 0 (LEFT, RIGHT, UP) -> (2,1) straight -> outlet 1
	WandAssembly.place_module(w1, "mod_double_dmg", 0, 1, 0)
	WandAssembly.place_module(w1, "pipe_tee", 1, 1, 0)
	WandAssembly.place_module(w1, "pipe_straight", 2, 1, 0)
	WandAssembly.set_inlet_bottle(w1, _make_distilled_vial({"wet": 1.0, "damage_strength": 1.0}), 0)
	WandAssembly.set_inlet_bottle(w1, _make_distilled_vial({"wet": 1.0, "damage_strength": 1.0}), 1)

	var ev1 := WandAssembly.evaluate_circuit(w1)
	var s1: Array = ev1["streams"]
	_check(s1.size() == 1, "1A: merged branch produces 1 stream")
	if s1.size() == 1:
		var ops: Array = s1[0].get("effect_ops", [])
		_check(ops.size() == 2, "1A: merged effect_ops preserves both branches' ops (got %d)" % ops.size())
		var consumed1 := WandAssembly.consume_plan_from_bottles(w1, ev1["cast_plan"])
		var p1 := WandAssembly.build_delivery_payload(s1[0], consumed1["samples_by_inlet"], consumed1["contexts_by_inlet"])
		var prof1 := WAND_BOLT_SCRIPT.cast_profile(p1["sample"], false, p1["effect_context"], s1[0])
		var eff1: Dictionary = prof1["effects"]
		_check(not eff1.has("wet") and float(eff1.get("frost", 0.0)) > 0.0, "1A: wet converted to frost on merged stream")
		_check(float(eff1.get("damage_strength", 0.0)) > float(eff1.get("frost", 0.0)), "1A: double_dmg amplified damage_strength on merged stream")

	# 1B: mod_blood_brew (branch A, consume_mult=0.5) + normal branch (branch B, consume_mult=1.0)
	var w2 := _make_custom_wand(3, 2, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
		{"id": "inlet_1", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [0, 1])
	WandAssembly.place_module(w2, "mod_blood_brew", 0, 0, 0)
	WandAssembly.place_module(w2, "pipe_elbow", 1, 0, 3)
	WandAssembly.place_module(w2, "pipe_straight", 0, 1, 0)
	WandAssembly.place_module(w2, "pipe_tee", 1, 1, 0)
	WandAssembly.place_module(w2, "pipe_straight", 2, 1, 0)
	WandAssembly.set_inlet_bottle(w2, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 0)
	WandAssembly.set_inlet_bottle(w2, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 1)

	var ev2 := WandAssembly.evaluate_circuit(w2)
	var s2: Array = ev2["streams"]
	_check(s2.size() == 1, "1B: blood_brew + normal branch merges into 1 stream")
	if s2.size() == 1:
		_check(_approx(float(s2[0]["consume_mult"]), 0.75, 0.001), "1B: weighted consume_mult == 0.75")
		_check(_approx(float(s2[0]["dose_units"]), 0.14, 0.001), "1B: merged dose_units == 0.14")
		_check(_approx(float(s2[0]["consume_dose_units"]), 0.105, 0.001), "1B: consume_dose_units == 0.105")
		var consumed2 := WandAssembly.consume_plan_from_bottles(w2, ev2["cast_plan"])
		_check(_approx(ItemInstance.Mixture.total(consumed2["total_sample"]), 0.105, 0.002), "1B: bottle consumed 0.105")
		var p2 := WandAssembly.build_delivery_payload(s2[0], consumed2["samples_by_inlet"], consumed2["contexts_by_inlet"])
		_check(_approx(ItemInstance.Mixture.total(p2["sample"]), 0.14, 0.002), "1B: delivered payload retains full 0.14 dose")

	# 1C: mod_hv_electrode + non-HV branch
	var w3 := _make_custom_wand(3, 2, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
		{"id": "inlet_1", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [0, 1])
	WandAssembly.place_module(w3, "mod_hv_electrode", 0, 0, 0)
	WandAssembly.place_module(w3, "pipe_elbow", 1, 0, 3)
	WandAssembly.place_module(w3, "pipe_straight", 0, 1, 0)
	WandAssembly.place_module(w3, "pipe_tee", 1, 1, 0)
	WandAssembly.place_module(w3, "pipe_straight", 2, 1, 0)
	WandAssembly.set_inlet_bottle(w3, _make_distilled_vial({"shock": 1.0}), 0)
	WandAssembly.set_inlet_bottle(w3, _make_distilled_vial({"shock": 0.2}), 1)

	var ev3 := WandAssembly.evaluate_circuit(w3)
	var s3: Array = ev3["streams"]
	_check(s3.size() == 1 and not (s3[0].get("hv_electrode", {}) as Dictionary).is_empty(),
		"1C: merged stream preserves hv_electrode from HV branch")
	if s3.size() == 1:
		var consumed3 := WandAssembly.consume_plan_from_bottles(w3, ev3["cast_plan"])
		var p3 := WandAssembly.build_delivery_payload(s3[0], consumed3["samples_by_inlet"], consumed3["contexts_by_inlet"])
		var prof3 := WAND_BOLT_SCRIPT.cast_profile(p3["sample"], false, p3["effect_context"], s3[0])
		# Merged shock conc = (1.0 + 0.2) / 2 = 0.6 >= 0.5 -> pierce_bonus +1 on top of merge_pierce 1 = 2
		_check(int(prof3["pierce_count"]) == 2, "1C: merged HV electrode grants pierce_bonus when merged shock >= 0.5 (got %d)" % int(prof3["pierce_count"]))
		_check(_approx(float(prof3["hv_wet_max_mult"]), 1.6, 0.01), "1C: merged HV electrode preserves hv_wet_max_mult=1.6")

	# 1D: mod_scatter (branch A) + mod_pulse_burst (branch B) merging at pipe_tee -> 9 deliveries
	var w4 := _make_custom_wand(3, 2, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
		{"id": "inlet_1", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [0, 1])
	WandAssembly.place_module(w4, "mod_scatter", 0, 0, 0)
	WandAssembly.place_module(w4, "pipe_elbow", 1, 0, 3)
	WandAssembly.place_module(w4, "mod_pulse_burst", 0, 1, 0)
	WandAssembly.place_module(w4, "pipe_tee", 1, 1, 0)
	WandAssembly.place_module(w4, "pipe_straight", 2, 1, 0)
	WandAssembly.set_inlet_bottle(w4, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 0)
	WandAssembly.set_inlet_bottle(w4, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 1)
	var ev4 := WandAssembly.evaluate_circuit(w4)
	_check((ev4["streams"] as Array).size() == 9, "1D: scatter + pulse_burst across merged branches produces 9 deliveries (got %d)" % (ev4["streams"] as Array).size())

	# 1E: Distinct branches with mod_blood_amp (0.08) + mod_blood_overdrive (0.16) merge -> self_damage sums to 0.24 (Bug #2)
	var w5 := _make_custom_wand(3, 2, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
		{"id": "inlet_1", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [0, 1])
	WandAssembly.place_module(w5, "mod_blood_amp", 0, 0, 0)
	WandAssembly.place_module(w5, "pipe_elbow", 1, 0, 3)
	WandAssembly.place_module(w5, "mod_blood_overdrive", 0, 1, 0)
	WandAssembly.place_module(w5, "pipe_tee", 1, 1, 0)
	WandAssembly.place_module(w5, "pipe_straight", 2, 1, 0)
	WandAssembly.set_inlet_bottle(w5, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 0)
	WandAssembly.set_inlet_bottle(w5, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 1)
	var ev5 := WandAssembly.evaluate_circuit(w5)
	_check(_approx(float(ev5["cast_plan"]["self_damage"]), 0.034, 0.001),
		"1E: merged distinct blood_amp + blood_overdrive sums self_damage to 0.034 (got %.3f)" % float(ev5["cast_plan"]["self_damage"]))

	# 1F: Distinct branches with two mod_overload_vent (0.006 each) merge -> self_leak_dose sums to 0.012 (Bug #2)
	var w6 := _make_custom_wand(3, 2, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
		{"id": "inlet_1", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [0, 1])
	WandAssembly.place_module(w6, "mod_overload_vent", 0, 0, 0)
	WandAssembly.place_module(w6, "pipe_elbow", 1, 0, 3)
	WandAssembly.place_module(w6, "mod_overload_vent", 0, 1, 0)
	WandAssembly.place_module(w6, "pipe_tee", 1, 1, 0)
	WandAssembly.place_module(w6, "pipe_straight", 2, 1, 0)
	WandAssembly.set_inlet_bottle(w6, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 0)
	WandAssembly.set_inlet_bottle(w6, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 1)
	var ev6 := WandAssembly.evaluate_circuit(w6)
	_check(_approx(float(ev6["streams"][0]["self_leak_dose"]), 0.012, 0.001),
		"1F: merged distinct overload_vent branches sum self_leak_dose to 0.012 (got %.3f)" % float(ev6["streams"][0]["self_leak_dose"]))

	# 1G: Diamond with single upstream mod_rocket (7.5) and mod_blood_amp (0.012) -> NOT double-counted (Bug #2)
	var w7 := _make_custom_wand(5, 2, [
		{"id": "inlet_0", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [0, 1])
	# (0,1) mod_rocket -> (1,1) mod_blood_amp -> (2,1) pipe_tee (splits UP and RIGHT)
	# UP: (2,0) elbow rot 2 (RIGHT, DOWN) -> (3,0) elbow rot 3 (LEFT, DOWN) -> enters (3,1) pipe_tee from UP
	# RIGHT: (2,1) -> (3,1) pipe_tee -> (4,1) straight -> outlet 1
	WandAssembly.place_module(w7, "mod_rocket", 0, 1, 0)
	WandAssembly.place_module(w7, "mod_blood_amp", 1, 1, 0)
	WandAssembly.place_module(w7, "pipe_tee", 2, 1, 0)
	WandAssembly.place_module(w7, "pipe_elbow", 2, 0, 2)
	WandAssembly.place_module(w7, "pipe_elbow", 3, 0, 3)
	WandAssembly.place_module(w7, "pipe_tee", 3, 1, 0)
	WandAssembly.place_module(w7, "pipe_straight", 4, 1, 0)
	WandAssembly.set_inlet_bottle(w7, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 0)
	var ev7 := WandAssembly.evaluate_circuit(w7)
	_check(int(ev7["streams"][0]["merged_count"]) == 2, "1G: diamond actually merges 2 branches (got %d)" % int(ev7["streams"][0]["merged_count"]))
	_check(_approx(float(ev7["cast_plan"]["recoil"]), 7.5, 0.01),
		"1G: diamond with single upstream mod_rocket does not double-count recoil (got %.2f)" % float(ev7["cast_plan"]["recoil"]))
	_check(_approx(float(ev7["cast_plan"]["self_damage"]), 0.012, 0.001),
		"1G: diamond with single upstream mod_blood_amp does not double-count self_damage (got %.3f)" % float(ev7["cast_plan"]["self_damage"]))


# =============================================================================
# Area 2: Stacked multipliers & division/clamping edge cases
# =============================================================================
func _test_area2_stacked_multipliers_and_partial_draw() -> void:
	# 2A: Two mod_blood_brew + mod_nutrient_reflux on 100% recovery vial
	var w1 := _make_custom_wand(4, 1, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
	], [0])
	WandAssembly.place_module(w1, "mod_blood_brew", 0, 0, 0)
	WandAssembly.place_module(w1, "mod_blood_brew", 1, 0, 0)
	WandAssembly.place_module(w1, "mod_nutrient_reflux", 2, 0, 0)
	WandAssembly.place_module(w1, "pipe_straight", 3, 0, 0)
	WandAssembly.set_inlet_bottle(w1, _make_distilled_vial({"recovery": 1.0, "damage_strength": 1.0}, 2.0), 0)

	var ev1 := WandAssembly.evaluate_circuit(w1)
	var d1: Dictionary = ev1["cast_plan"]["deliveries"][0]
	# dose_units = 0.10, consume_mult = 0.25 -> 0.025, reflux save 50% -> 0.0125
	_check(_approx(float(d1["dose_units"]), 0.10, 0.001), "2A: dose_units remains 0.10")
	_check(_approx(float(d1["consume_dose_units"]), 0.0125, 0.0005),
		"2A: 2x blood_brew + 50%% reflux -> consume_dose_units == 0.0125 (got %.5f)" % float(d1["consume_dose_units"]))
	var c1 := WandAssembly.consume_plan_from_bottles(w1, ev1["cast_plan"])
	_check(_approx(ItemInstance.Mixture.total(c1["total_sample"]), 0.0125, 0.0005), "2A: bottle consumed 0.0125")
	var p1 := WandAssembly.build_delivery_payload(d1, c1["samples_by_inlet"], c1["contexts_by_inlet"])
	_check(_approx(ItemInstance.Mixture.total(p1["sample"]), 0.10, 0.001), "2A: full bottle delivers full 0.10 payload")

	# 2B: Partial bottle draw consistency (Bug #1): bottle has 0.02 units, normal wand requires 0.10
	var w2 := _make_custom_wand(3, 1, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
	], [0])
	WandAssembly.place_module(w2, "pipe_straight", 0, 0, 0)
	WandAssembly.place_module(w2, "pipe_straight", 1, 0, 0)
	WandAssembly.place_module(w2, "pipe_straight", 2, 0, 0)
	WandAssembly.set_inlet_bottle(w2, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 0.02}), 0)
	var ev2 := WandAssembly.evaluate_circuit(w2)
	var c2 := WandAssembly.consume_plan_from_bottles(w2, ev2["cast_plan"])
	var p2 := WandAssembly.build_delivery_payload(ev2["cast_plan"]["deliveries"][0], c2["samples_by_inlet"], c2["contexts_by_inlet"])
	_check(_approx(ItemInstance.Mixture.total(c2["total_sample"]), 0.02, 0.0005), "2B: partial draw took 0.02")
	_check(_approx(ItemInstance.Mixture.total(p2["sample"]), 0.02, 0.0005),
		"2B: partial draw payload scaled to 0.02 instead of fabricating 0.10 (got %.4f)" % ItemInstance.Mixture.total(p2["sample"]))

	# 2C: Partial bottle draw with mod_blood_brew (needs 0.05, bottle has 0.025 -> draw_ratio=0.5 -> payload 0.05)
	var w3 := _make_custom_wand(3, 1, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
	], [0])
	WandAssembly.place_module(w3, "mod_blood_brew", 0, 0, 0)
	WandAssembly.place_module(w3, "pipe_straight", 1, 0, 0)
	WandAssembly.place_module(w3, "pipe_straight", 2, 0, 0)
	WandAssembly.set_inlet_bottle(w3, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 0.025}), 0)
	var ev3 := WandAssembly.evaluate_circuit(w3)
	var c3 := WandAssembly.consume_plan_from_bottles(w3, ev3["cast_plan"])
	var p3 := WandAssembly.build_delivery_payload(ev3["cast_plan"]["deliveries"][0], c3["samples_by_inlet"], c3["contexts_by_inlet"])
	_check(_approx(ItemInstance.Mixture.total(p3["sample"]), 0.05, 0.001),
		"2C: blood_brew half-empty bottle delivers 0.05 (half of 0.10), got %.4f" % ItemInstance.Mixture.total(p3["sample"]))

	# 2D: mod_scatter + mod_pulse_burst + mod_delay_025 + mod_charge + mod_throttle (Bug #4 cooldown_mult < 1.0)
	var w4 := _make_custom_wand(5, 1, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
	], [0])
	WandAssembly.place_module(w4, "mod_scatter", 0, 0, 0)
	WandAssembly.place_module(w4, "mod_pulse_burst", 1, 0, 0)
	WandAssembly.place_module(w4, "mod_delay_025", 2, 0, 0)
	WandAssembly.place_module(w4, "mod_charge", 3, 0, 0)
	WandAssembly.place_module(w4, "mod_throttle", 4, 0, 0)
	WandAssembly.set_inlet_bottle(w4, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 0)
	var ev4 := WandAssembly.evaluate_circuit(w4)
	var d4: Array = ev4["cast_plan"]["deliveries"]
	_check(d4.size() == 9, "2D: scatter + pulse_burst yields 9 deliveries (got %d)" % d4.size())
	if d4.size() == 9:
		_check(_approx(float(d4[0]["delay_s"]), 0.25, 0.005), "2D: delay[0] == 0.25 (0.25 + 0.00)")
		_check(_approx(float(d4[1]["delay_s"]), 0.37, 0.005), "2D: delay[1] == 0.37")
		_check(_approx(float(d4[2]["delay_s"]), 0.49, 0.005), "2D: delay[2] == 0.49")
		_check(_approx(float(d4[3]["delay_s"]), 0.25, 0.005), "2D: delay[3] == 0.25")
		_check(_approx(float(ev4["cast_plan"]["cooldown_mult"]), 0.5, 0.005),
			"2D: multi-stream cast preserves mod_throttle cooldown_mult == 0.5 (got %.3f)" % float(ev4["cast_plan"]["cooldown_mult"]))


# =============================================================================
# Area 3: Stateful valves in multi-branch circuits
# =============================================================================
func _test_area3_stateful_valves_multi_branch() -> void:
	# 3A: mod_accumulator on Branch A + always-on Branch B
	var w1 := _make_custom_wand(3, 2, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
		{"id": "inlet_1", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [0, 1])
	WandAssembly.place_module(w1, "mod_accumulator", 0, 0, 0)
	WandAssembly.place_module(w1, "pipe_straight", 1, 0, 0)
	WandAssembly.place_module(w1, "pipe_straight", 2, 0, 0)
	WandAssembly.place_module(w1, "pipe_straight", 0, 1, 0)
	WandAssembly.place_module(w1, "pipe_straight", 1, 1, 0)
	WandAssembly.place_module(w1, "pipe_straight", 2, 1, 0)
	WandAssembly.set_inlet_bottle(w1, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 0)
	WandAssembly.set_inlet_bottle(w1, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 1)

	var inv := Inventory.new()
	inv.main_hand_item = w1
	for cast_i in range(2):
		inv._wand_ready_at_ms = 0
		var res := inv.take_wand_cast()
		_check(bool(res["ok"]), "3A: cast %d succeeds" % cast_i)
		_check(not bool(res.get("accumulator_skipped", false)), "3A: cast %d not skipped because Branch B fires" % cast_i)
		_check((res["streams"] as Array).size() == 1 and int(res["streams"][0]["row"]) == 1,
			"3A: cast %d fires only Branch B (row 1)" % cast_i)
	inv._wand_ready_at_ms = 0
	var res2 := inv.take_wand_cast()
	_check(bool(res2["ok"]) and (res2["streams"] as Array).size() == 2,
		"3A: cast 2 fires BOTH Branch A (accumulator burst) and Branch B")
	inv.free()

	# 3B: Two mod_alternator in series (Bug #5)
	# (0,1) alt1 (LEFT, RIGHT, UP):
	#   UP -> (0,0) elbow rot 2 (RIGHT, DOWN) -> (1,0) straight -> (2,0) straight -> outlet 0
	#   RIGHT -> (1,1) alt2 rot 2 (LEFT, RIGHT, DOWN):
	#     RIGHT -> (2,1) straight -> outlet 1
	#     DOWN -> (1,2) elbow rot 1 (UP, RIGHT) -> (2,2) straight -> outlet 2
	var w2 := _make_custom_wand(3, 3, [
		{"id": "inlet_0", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [0, 1, 2])
	WandAssembly.place_module(w2, "mod_alternator", 0, 1, 0)
	WandAssembly.place_module(w2, "pipe_elbow", 0, 0, 2)
	WandAssembly.place_module(w2, "pipe_straight", 1, 0, 0)
	WandAssembly.place_module(w2, "pipe_straight", 2, 0, 0)
	WandAssembly.place_module(w2, "mod_alternator", 1, 1, 2)
	WandAssembly.place_module(w2, "pipe_straight", 2, 1, 0)
	WandAssembly.place_module(w2, "pipe_elbow", 1, 2, 1)
	WandAssembly.place_module(w2, "pipe_straight", 2, 2, 0)
	WandAssembly.set_inlet_bottle(w2, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 0)

	var visited_rows := {}
	for i in range(4):
		var ev := WandAssembly.evaluate_circuit(w2)
		var st: Array = ev["streams"]
		_check(st.size() == 1, "3B: cascaded alternators cast %d emits 1 stream" % i)
		if st.size() == 1:
			visited_rows[int(st[0]["row"])] = true
		WandAssembly.advance_cast_counter(w2)
	_check(visited_rows.has(0) and visited_rows.has(1) and visited_rows.has(2),
		"3B: two mod_alternator in series visit all 3 outlets (0, 1, 2), got %s" % str(visited_rows.keys()))

	# 3C: mod_alternator feeding mod_accumulator (Bug #5: accumulator counts visits, not raw casts)
	var w3 := _make_custom_wand(3, 2, [
		{"id": "inlet_0", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [0, 1])
	WandAssembly.place_module(w3, "mod_alternator", 0, 1, 0)
	WandAssembly.place_module(w3, "pipe_elbow", 0, 0, 2)
	WandAssembly.place_module(w3, "mod_accumulator", 1, 0, 0)
	WandAssembly.place_module(w3, "pipe_straight", 2, 0, 0)
	WandAssembly.place_module(w3, "pipe_straight", 1, 1, 0)
	WandAssembly.place_module(w3, "pipe_straight", 2, 1, 0)
	WandAssembly.set_inlet_bottle(w3, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 0)

	# Alt visits row 0 on even casts (0, 2, 4): visit 0 (cast 0) skips, visit 1 (cast 2) skips, visit 2 (cast 4) fires 2.5x!
	var row0_fires := []
	for i in range(6):
		var ev := WandAssembly.evaluate_circuit(w3)
		var st: Array = ev["streams"]
		if i % 2 == 0:
			if st.size() == 1 and int(st[0]["row"]) == 0:
				row0_fires.append(i)
		else:
			_check(st.size() == 1 and int(st[0]["row"]) == 1, "3C: odd cast %d fires row 1" % i)
		WandAssembly.advance_cast_counter(w3)
	_check(row0_fires == [4], "3C: alt->acc skips 2 visits (casts 0,2) and fires on 3rd visit (cast 4), got %s" % str(row0_fires))

	# 3D: mod_accumulator solo with empty bottle -> is_ready == false
	var w4 := _make_custom_wand(3, 1, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
	], [0])
	WandAssembly.place_module(w4, "mod_accumulator", 0, 0, 0)
	WandAssembly.place_module(w4, "pipe_straight", 1, 0, 0)
	WandAssembly.place_module(w4, "pipe_straight", 2, 0, 0)
	WandAssembly.set_inlet_bottle(w4, ItemInstance.new("glass_vial", 1, 100.0, {}), 0)
	var ev4 := WandAssembly.evaluate_circuit(w4)
	_check(not bool(ev4["is_ready"]), "3D: mod_accumulator with empty bottle has is_ready == false")


# =============================================================================
# Area 4: Coupler combos & nesting
# =============================================================================
func _test_area4_coupler_combos_and_nesting() -> void:
	# 4A: Two mod_flame_core in series + coupler_dual on same main path
	var w1 := _make_custom_wand(4, 2, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
		{"id": "inlet_1", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [1])
	# Side path: (0,0) straight -> (1,0) straight -> (2,0) elbow rot 3 (LEFT, DOWN) -> enters (2,1) coupler_dual UP
	WandAssembly.place_module(w1, "pipe_straight", 0, 0, 0)
	WandAssembly.place_module(w1, "pipe_straight", 1, 0, 0)
	WandAssembly.place_module(w1, "pipe_elbow", 2, 0, 3)
	# Main path: (0,1) mod_flame_core -> (1,1) mod_flame_core -> (2,1) coupler_dual -> (3,1) straight -> outlet 1
	WandAssembly.place_module(w1, "mod_flame_core", 0, 1, 0)
	WandAssembly.place_module(w1, "mod_flame_core", 1, 1, 0)
	WandAssembly.place_module(w1, "coupler_dual", 2, 1, 0)
	WandAssembly.place_module(w1, "pipe_straight", 3, 1, 0)
	WandAssembly.set_inlet_bottle(w1, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 0)
	WandAssembly.set_inlet_bottle(w1, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 1)
	var ev1 := WandAssembly.evaluate_circuit(w1)
	var on_hit1: Array = ev1["streams"][0]["triggers"]["on_hit"]
	_check(on_hit1.size() == 3, "4A: 2x mod_flame_core + coupler_dual yields 3 on_hit triggers (got %d)" % on_hit1.size())

	# 4B: coupler_drip + coupler_triple on same main path
	var w2 := _make_custom_wand(4, 3, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
		{"id": "inlet_1", "row": 1, "col": 0, "side": "left", "bottle": null},
		{"id": "inlet_2", "row": 2, "col": 0, "side": "left", "bottle": null},
	], [1])
	# Inlet 0 -> (0,0) pipe_tee rot 2 (LEFT, RIGHT, DOWN) -> DOWN enters (0,1) coupler_drip? Wait, (0,1) is inlet_1!
	# Put coupler_drip at (1,1), coupler_triple at (2,1):
	# Inlet 0: (0,0) straight -> (1,0) pipe_tee rot 2 (LEFT, RIGHT, DOWN) -> DOWN into (1,1) coupler_drip UP, RIGHT -> (2,0) elbow rot 3 (LEFT, DOWN) -> DOWN into (2,1) coupler_triple UP
	WandAssembly.place_module(w2, "pipe_straight", 0, 0, 0)
	WandAssembly.place_module(w2, "pipe_tee", 1, 0, 2)
	WandAssembly.place_module(w2, "pipe_elbow", 2, 0, 3)
	# Inlet 1 (main): (0,1) straight -> (1,1) coupler_drip -> (2,1) coupler_triple -> (3,1) straight -> outlet 1
	WandAssembly.place_module(w2, "pipe_straight", 0, 1, 0)
	WandAssembly.place_module(w2, "coupler_drip", 1, 1, 0)
	WandAssembly.place_module(w2, "coupler_triple", 2, 1, 0)
	WandAssembly.place_module(w2, "pipe_straight", 3, 1, 0)
	# Inlet 2: (0,2) straight -> (1,2) straight -> (2,2) elbow rot 0 (LEFT, UP) -> UP into (2,1) coupler_triple DOWN
	WandAssembly.place_module(w2, "pipe_straight", 0, 2, 0)
	WandAssembly.place_module(w2, "pipe_straight", 1, 2, 0)
	WandAssembly.place_module(w2, "pipe_elbow", 2, 2, 0)
	for i in range(3):
		WandAssembly.set_inlet_bottle(w2, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), i)
	var ev2 := WandAssembly.evaluate_circuit(w2)
	var trig2: Dictionary = ev2["streams"][0]["triggers"]
	_check((trig2["on_drip"] as Array).size() == 1 and (trig2["on_hit"] as Array).size() == 1 and (trig2["on_expire"] as Array).size() == 1,
		"4B: coupler_drip + coupler_triple populates on_drip, on_hit, and on_expire")

	# 4C: Inner coupler payload with mod_scatter + mod_pulse_burst + mod_blood_brew (Bug #6)
	var w3 := _make_custom_wand(4, 2, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
		{"id": "inlet_1", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [1])
	WandAssembly.place_module(w3, "mod_scatter", 0, 0, 0)
	WandAssembly.place_module(w3, "mod_pulse_burst", 1, 0, 0)
	WandAssembly.place_module(w3, "mod_blood_brew", 2, 0, 0)
	WandAssembly.place_module(w3, "pipe_elbow", 3, 0, 3) # LEFT, DOWN -> enters (3,1)? Let's put coupler at (3,1)? Need grid_w=5
	var w3b := _make_custom_wand(5, 2, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
		{"id": "inlet_1", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [1])
	WandAssembly.place_module(w3b, "mod_scatter", 0, 0, 0)
	WandAssembly.place_module(w3b, "mod_pulse_burst", 1, 0, 0)
	WandAssembly.place_module(w3b, "mod_blood_brew", 2, 0, 0)
	WandAssembly.place_module(w3b, "pipe_elbow", 3, 0, 3)
	WandAssembly.place_module(w3b, "pipe_straight", 0, 1, 0)
	WandAssembly.place_module(w3b, "pipe_straight", 1, 1, 0)
	WandAssembly.place_module(w3b, "pipe_straight", 2, 1, 0)
	WandAssembly.place_module(w3b, "coupler_dual", 3, 1, 0)
	WandAssembly.place_module(w3b, "pipe_straight", 4, 1, 0)
	WandAssembly.set_inlet_bottle(w3b, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 0)
	WandAssembly.set_inlet_bottle(w3b, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 1)
	var ev3 := WandAssembly.evaluate_circuit(w3b)
	var inner3: Array = ev3["streams"][0]["triggers"]["on_hit"]
	_check(inner3.size() == 9, "4C: inner coupler scatter + pulse_burst expands to 9 child deliveries (got %d)" % inner3.size())
	_check(_approx(float(ev3["cast_plan"]["self_damage"]), 0.008, 0.001),
		"4C: inner coupler blood_brew self_damage charged once (0.008), got %.3f" % float(ev3["cast_plan"]["self_damage"]))

	# 4D: Outer mod_scatter + inner coupler mod_blood_amp -> self_damage NOT multiplied by scatter (Bug #3)
	var w4 := _make_custom_wand(3, 2, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
		{"id": "inlet_1", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [1])
	WandAssembly.place_module(w4, "mod_blood_amp", 0, 0, 0)
	WandAssembly.place_module(w4, "pipe_elbow", 1, 0, 3)
	WandAssembly.place_module(w4, "mod_scatter", 0, 1, 0)
	WandAssembly.place_module(w4, "coupler_dual", 1, 1, 0)
	WandAssembly.place_module(w4, "pipe_straight", 2, 1, 0)
	WandAssembly.set_inlet_bottle(w4, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 0)
	WandAssembly.set_inlet_bottle(w4, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 1)
	var ev4 := WandAssembly.evaluate_circuit(w4)
	_check(_approx(float(ev4["cast_plan"]["self_damage"]), 0.012, 0.001),
		"4D: outer scatter + inner blood_amp keeps self_damage == 0.012 (got %.3f)" % float(ev4["cast_plan"]["self_damage"]))

	# 4E: Inner coupler mod_overload_vent triggers self_leak_dose on caster once per slot (Bug #7)
	var w5 := _make_custom_wand(3, 2, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
		{"id": "inlet_1", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [1])
	WandAssembly.place_module(w5, "mod_overload_vent", 0, 0, 0)
	WandAssembly.place_module(w5, "pipe_elbow", 1, 0, 3)
	WandAssembly.place_module(w5, "pipe_straight", 0, 1, 0)
	WandAssembly.place_module(w5, "coupler_dual", 1, 1, 0)
	WandAssembly.place_module(w5, "pipe_straight", 2, 1, 0)
	WandAssembly.set_inlet_bottle(w5, _make_distilled_vial({"damage_strength": 1.0}), 0)
	WandAssembly.set_inlet_bottle(w5, _make_distilled_vial({"wet": 1.0}), 1)
	var ev5 := WandAssembly.evaluate_circuit(w5)
	var c5 := WandAssembly.consume_plan_from_bottles(w5, ev5["cast_plan"])
	var container := Node3D.new()
	var caster := _MockCaster.new()
	root.add_child(container)
	root.add_child(caster)
	var spawned := RUNNER.execute(container, caster, ev5["cast_plan"], c5, {"start": Vector3.ZERO, "direction": Vector3.FORWARD})
	_check(spawned.size() == 1, "4E: outer bolt spawned")
	_check(caster.received.is_empty(), "4E: caster has not leaked before inner coupler fires")
	if spawned.size() == 1:
		var cb: Variant = spawned[0].get("_trigger_callback")
		var trigs: Variant = spawned[0].get("_triggers")
		if cb is Callable and (cb as Callable).is_valid() and trigs is Dictionary:
			var on_hit_list: Array = (trigs as Dictionary).get("on_hit", [])
			# Trigger on_hit twice (simulating pierce) -> should leak ONCE, not twice
			(cb as Callable).call("on_hit", on_hit_list, Vector3.FORWARD, Vector3.FORWARD, null)
			(cb as Callable).call("on_hit", on_hit_list, Vector3.FORWARD, Vector3.FORWARD, null)
	var leak_events := 0
	for rec in caster.received:
		if String((rec["context"] as Dictionary).get("kind", "")) == "wand_overload_leak":
			leak_events += 1
	_check(leak_events == 1, "4E: inner coupler mod_overload_vent leaks to caster once per cast (got %d)" % leak_events)
	container.queue_free()
	caster.queue_free()


# =============================================================================
# Area 5: mod_nutrient_reflux interaction with effect_ops
# =============================================================================
func _test_area5_nutrient_reflux_and_effect_ops() -> void:
	# 5A: mod_loan BEFORE mod_nutrient_reflux -> saves 50% liquid on non-recovery bottle
	var w1 := _make_custom_wand(3, 1, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
	], [0])
	WandAssembly.place_module(w1, "mod_loan", 0, 0, 0)
	WandAssembly.place_module(w1, "mod_nutrient_reflux", 1, 0, 0)
	WandAssembly.place_module(w1, "pipe_straight", 2, 0, 0)
	WandAssembly.set_inlet_bottle(w1, _make_distilled_vial({"wet": 1.0}), 0)
	var ev1 := WandAssembly.evaluate_circuit(w1)
	var d1: Dictionary = ev1["cast_plan"]["deliveries"][0]
	_check(_approx(float(d1["consume_dose_units"]), 0.05, 0.001),
		"5A: mod_loan BEFORE mod_nutrient_reflux saves 50%% (consume_dose_units == 0.05, got %.4f)" % float(d1["consume_dose_units"]))

	# 5B: mod_loan AFTER mod_nutrient_reflux -> saves 0% liquid on non-recovery bottle
	var w2 := _make_custom_wand(3, 1, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
	], [0])
	WandAssembly.place_module(w2, "mod_nutrient_reflux", 0, 0, 0)
	WandAssembly.place_module(w2, "mod_loan", 1, 0, 0)
	WandAssembly.place_module(w2, "pipe_straight", 2, 0, 0)
	WandAssembly.set_inlet_bottle(w2, _make_distilled_vial({"wet": 1.0}), 0)
	var ev2 := WandAssembly.evaluate_circuit(w2)
	var d2: Dictionary = ev2["cast_plan"]["deliveries"][0]
	_check(_approx(float(d2["consume_dose_units"]), 0.10, 0.001),
		"5B: mod_loan AFTER mod_nutrient_reflux saves 0%% (consume_dose_units == 0.10, got %.4f)" % float(d2["consume_dose_units"]))

	# 5C: mod_purity_res BEFORE mod_nutrient_reflux on pure 100% recovery vial -> 1.65*0.5 clamped to 0.60 save (Bug #8)
	var w3 := _make_custom_wand(3, 1, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
	], [0])
	WandAssembly.place_module(w3, "mod_purity_res", 0, 0, 0)
	WandAssembly.place_module(w3, "mod_nutrient_reflux", 1, 0, 0)
	WandAssembly.place_module(w3, "pipe_straight", 2, 0, 0)
	WandAssembly.set_inlet_bottle(w3, _make_distilled_vial({"recovery": 1.0}), 0)
	var ev3 := WandAssembly.evaluate_circuit(w3)
	var d3: Dictionary = ev3["cast_plan"]["deliveries"][0]
	_check(_approx(float(d3["consume_dose_units"]), 0.04, 0.001),
		"5C: mod_purity_res BEFORE mod_nutrient_reflux reaches 60%% cap (consume == 0.04, got %.4f)" % float(d3["consume_dose_units"]))

	# 5D: mod_cocktail_res BEFORE mod_nutrient_reflux on 3-prop vial (recovery 0.5, wet 0.5, frost 0.5) (Bug #8)
	# cocktail_resonance: 3 props >= 0.15 -> mult = 1.45 -> recovery = 0.725 -> save = 0.3625 -> consume = 0.06375
	var w4 := _make_custom_wand(3, 1, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
	], [0])
	WandAssembly.place_module(w4, "mod_cocktail_res", 0, 0, 0)
	WandAssembly.place_module(w4, "mod_nutrient_reflux", 1, 0, 0)
	WandAssembly.place_module(w4, "pipe_straight", 2, 0, 0)
	WandAssembly.set_inlet_bottle(w4, _make_distilled_vial({"recovery": 0.5, "wet": 0.5, "frost": 0.5}), 0)
	var ev4 := WandAssembly.evaluate_circuit(w4)
	var d4: Dictionary = ev4["cast_plan"]["deliveries"][0]
	_check(_approx(float(d4["consume_dose_units"]), 0.06375, 0.001),
		"5D: mod_cocktail_res BEFORE mod_nutrient_reflux saves 36.25%% (consume == 0.06375, got %.4f)" % float(d4["consume_dose_units"]))

	# 5E: mod_purify tie-breaking matches WandBolt (alphabetical: damage_strength < recovery) (Bug #9)
	var w5 := _make_custom_wand(3, 1, [
		{"id": "inlet_0", "row": 0, "col": 0, "side": "left", "bottle": null},
	], [0])
	WandAssembly.place_module(w5, "mod_purify", 0, 0, 0)
	WandAssembly.place_module(w5, "mod_nutrient_reflux", 1, 0, 0)
	WandAssembly.place_module(w5, "pipe_straight", 2, 0, 0)
	WandAssembly.set_inlet_bottle(w5, _make_distilled_vial({"recovery": 0.5, "damage_strength": 0.5}), 0)
	var ev5 := WandAssembly.evaluate_circuit(w5)
	var d5: Dictionary = ev5["cast_plan"]["deliveries"][0]
	_check(_approx(float(d5["consume_dose_units"]), 0.10, 0.001),
		"5E: mod_purify tie keeps damage_strength (alphabetical), so reflux saves 0%% (got %.4f)" % float(d5["consume_dose_units"]))
