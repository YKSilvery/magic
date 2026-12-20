extends SceneTree

const WAND_BOLT_SCRIPT := preload("res://scripts/world/wand_bolt.gd")
const WAND_LOB_SCRIPT := preload("res://scripts/world/wand_lob.gd")
const RUNNER := preload("res://scripts/world/wand_delivery_runner.gd")

var _failures: Array[String] = []


class _MockEffects extends RefCounted:
	var wet_strength: float = 0.0

	func _init(p_wet: float = 0.0) -> void:
		wet_strength = p_wet

	func get_strength(effect_id: String) -> float:
		if effect_id == "wet":
			return wet_strength
		return 0.0


class _MockWetActor extends Node3D:
	var effects: _MockEffects
	var received: Array[Dictionary] = []

	func _init(p_wet: float = 0.0) -> void:
		effects = _MockEffects.new(p_wet)

	func get_interaction_responses(_context: Dictionary) -> Dictionary:
		return {"shock": 1.0, "paralyze": 1.0, "damage_strength": 1.0, "burning": 1.0}

	func apply_interaction(accepted: Dictionary, context: Dictionary) -> Variant:
		received.append({"accepted": accepted.duplicate(true), "context": context.duplicate(true)})
		return true


func _check(cond: bool, msg: String) -> void:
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


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_mod_alternator()
	_test_mod_accumulator()
	_test_mod_pulse_burst()
	_test_coupler_triple()
	_test_coupler_drip()
	_test_mod_hv_electrode()

	if _failures.is_empty():
		print("ALL BATCH 2 TESTS PASSED")
		quit(0)
	else:
		print("BATCH 2 TESTS FAILED: %d" % _failures.size())
		for f in _failures:
			print("  - " + f)
		quit(1)


func _test_mod_alternator() -> void:
	# Grid 3x3, inlet at (0,1) left.
	# (0,1): mod_alternator (rot 0 -> ports LEFT, RIGHT, UP)
	# Branch A (UP=0): (0,0) pipe_elbow rot=1 (RIGHT, DOWN) -> (1,0) pipe_straight -> (2,0) pipe_straight -> outlet row 0
	# Branch B (RIGHT=1): (1,1) pipe_straight -> (2,1) pipe_straight -> outlet row 1
	var wand := _make_custom_wand(3, 3, [
		{"id": "inlet_0", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [0, 1, 2])
	WandAssembly.place_module(wand, "mod_alternator", 0, 1, 0)
	WandAssembly.place_module(wand, "pipe_elbow", 0, 0, 2)
	WandAssembly.place_module(wand, "pipe_straight", 1, 0, 0)
	WandAssembly.place_module(wand, "pipe_straight", 2, 0, 0)
	WandAssembly.place_module(wand, "pipe_straight", 1, 1, 0)
	WandAssembly.place_module(wand, "pipe_straight", 2, 1, 0)
	var vial := ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0})
	WandAssembly.set_inlet_bottle(wand, vial, 0)

	_check(WandAssembly.get_cast_counter(wand) == 0, "alternator: initial cast_counter should be 0")

	var eval0 := WandAssembly.evaluate_circuit(wand)
	_check(bool(eval0.get("structural_connected", false)), "alternator: structural_connected should be true")
	_check(bool(eval0.get("is_ready", false)), "alternator: cast 0 should be ready")
	var s0: Array = eval0.get("streams", [])
	_check(s0.size() == 1, "alternator: cast 0 should emit 1 stream, got %d" % s0.size())
	if s0.size() == 1:
		_check(int(s0[0].get("row", -1)) == 0, "alternator: cast 0 should route to row 0 (UP exit), got %d" % int(s0[0].get("row", -1)))
		_check(_approx(float(s0[0].get("flow_ratio", 0.0)), 1.0), "alternator: cast 0 should not split flow, got %f" % float(s0[0].get("flow_ratio", 0.0)))

	WandAssembly.advance_cast_counter(wand)
	var eval1 := WandAssembly.evaluate_circuit(wand)
	var s1: Array = eval1.get("streams", [])
	_check(s1.size() == 1, "alternator: cast 1 should emit 1 stream, got %d" % s1.size())
	if s1.size() == 1:
		_check(int(s1[0].get("row", -1)) == 1, "alternator: cast 1 should route to row 1 (RIGHT exit), got %d" % int(s1[0].get("row", -1)))
		_check(_approx(float(s1[0].get("flow_ratio", 0.0)), 1.0), "alternator: cast 1 should not split flow, got %f" % float(s1[0].get("flow_ratio", 0.0)))

	WandAssembly.advance_cast_counter(wand)
	var eval2 := WandAssembly.evaluate_circuit(wand)
	var s2: Array = eval2.get("streams", [])
	_check(s2.size() == 1 and int(s2[0].get("row", -1)) == 0, "alternator: cast 2 should wrap back to row 0")

	# Verify Inventory.take_wand_cast() advances cast counter automatically.
	var inv := Inventory.new()
	inv.main_hand_item = wand
	var before_counter := WandAssembly.get_cast_counter(wand)
	inv._wand_ready_at_ms = 0
	var cast_res := inv.take_wand_cast()
	_check(bool(cast_res.get("ok", false)), "alternator: take_wand_cast should succeed")
	_check(WandAssembly.get_cast_counter(wand) == before_counter + 1, "alternator: take_wand_cast should advance cast_counter")
	inv.free()


func _test_mod_accumulator() -> void:
	var wand := _make_custom_wand(3, 3, [
		{"id": "inlet_0", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [0, 1, 2])
	WandAssembly.place_module(wand, "mod_accumulator", 0, 1, 0)
	WandAssembly.place_module(wand, "pipe_straight", 1, 1, 0)
	WandAssembly.place_module(wand, "pipe_straight", 2, 1, 0)
	var vial := ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0})
	WandAssembly.set_inlet_bottle(wand, vial, 0)

	var inv := Inventory.new()
	inv.main_hand_item = wand
	var container := Node3D.new()
	root.add_child(container)

	# Cast 0 & 1: suppressed (0 liquid consumed, 0 deliveries, counter advances, is_ready stays true)
	for skip_i in range(2):
		var units_before := WandAssembly.get_total_liquid_units(wand)
		var eval_skip := WandAssembly.evaluate_circuit(wand)
		_check(bool(eval_skip.get("is_ready", false)), "accumulator: skip cast %d must remain is_ready" % skip_i)
		_check((eval_skip.get("streams", []) as Array).is_empty(), "accumulator: skip cast %d must have 0 streams" % skip_i)
		inv._wand_ready_at_ms = 0
		var res := inv.take_wand_cast()
		_check(bool(res.get("ok", false)), "accumulator: skip cast %d take_wand_cast must succeed" % skip_i)
		_check(bool(res.get("accumulator_skipped", false)), "accumulator: skip cast %d should set accumulator_skipped" % skip_i)
		_check(_approx(WandAssembly.get_total_liquid_units(wand), units_before, 0.0001), "accumulator: skip cast %d must consume 0 liquid" % skip_i)
		_check(WandAssembly.get_cast_counter(wand) == skip_i + 1, "accumulator: skip cast %d must advance counter" % skip_i)
		var spawned := RUNNER.execute(container, null, res.get("cast_plan", {}), {"total_sample": {}}, {"start": Vector3.ZERO, "direction": Vector3.FORWARD})
		_check(spawned.is_empty(), "accumulator: skip cast %d must spawn 0 deliveries" % skip_i)

	# Cast 2 (counter == 2, 2 % 3 == 2): burst fire with 2.5x dose & 2.5x potency!
	var units_before_fire := WandAssembly.get_total_liquid_units(wand)
	var eval_fire := WandAssembly.evaluate_circuit(wand)
	_check(bool(eval_fire.get("is_ready", false)), "accumulator: trigger cast should be ready")
	var fire_streams: Array = eval_fire.get("streams", [])
	_check(fire_streams.size() == 1, "accumulator: trigger cast should emit 1 stream")
	if fire_streams.size() == 1:
		_check(_approx(float(fire_streams[0].get("dose_units", 0.0)), 0.25), "accumulator: trigger dose should be 0.25 (2.5x), got %f" % float(fire_streams[0].get("dose_units", 0.0)))
		_check(_approx(float(fire_streams[0].get("potency_mult", 0.0)), 2.5), "accumulator: trigger potency should be 2.5x, got %f" % float(fire_streams[0].get("potency_mult", 0.0)))
	inv._wand_ready_at_ms = 0
	var fire_res := inv.take_wand_cast()
	_check(bool(fire_res.get("ok", false)), "accumulator: trigger cast take_wand_cast should succeed")
	_check(WandAssembly.get_total_liquid_units(wand) < units_before_fire - 0.20, "accumulator: trigger cast should consume ~0.25 liquid")
	_check(WandAssembly.get_cast_counter(wand) == 3, "accumulator: trigger cast should advance counter to 3")

	# Cast 3 (counter == 3): skips again
	var eval_next := WandAssembly.evaluate_circuit(wand)
	_check(bool(eval_next.get("is_ready", false)) and (eval_next.get("streams", []) as Array).is_empty(), "accumulator: cast 3 should skip again")

	inv.free()
	container.queue_free()


func _test_mod_pulse_burst() -> void:
	# Test pulse burst + blood_overdrive (one-shot self_damage only on i==0)
	var wand := _make_custom_wand(3, 3, [
		{"id": "inlet_0", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [0, 1, 2])
	WandAssembly.place_module(wand, "mod_pulse_burst", 0, 1, 0)
	WandAssembly.place_module(wand, "mod_blood_overdrive", 1, 1, 0)
	WandAssembly.place_module(wand, "pipe_straight", 2, 1, 0)
	var vial := ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0})
	WandAssembly.set_inlet_bottle(wand, vial, 0)

	var eval := WandAssembly.evaluate_circuit(wand)
	var streams: Array = eval.get("streams", [])
	_check(streams.size() == 3, "pulse_burst: expected 3 streams, got %d" % streams.size())
	if streams.size() == 3:
		_check(_approx(float(streams[0].get("delay_s", -1.0)), 0.0), "pulse_burst: stream 0 delay should be 0.0")
		_check(_approx(float(streams[1].get("delay_s", -1.0)), 0.12), "pulse_burst: stream 1 delay should be 0.12")
		_check(_approx(float(streams[2].get("delay_s", -1.0)), 0.24), "pulse_burst: stream 2 delay should be 0.24")
		_check(_approx(float(streams[0].get("dose_units", 0.0)), 0.045), "pulse_burst: stream 0 dose should be 0.045, got %f" % float(streams[0].get("dose_units", 0.0)))
		_check(_approx(float(streams[0].get("self_damage", 0.0)), 0.022, 0.0001), "pulse_burst: stream 0 should keep self_damage")
		_check(_approx(float(streams[1].get("self_damage", -1.0)), 0.0), "pulse_burst: stream 1 self_damage should be 0")
		_check(_approx(float(streams[2].get("self_damage", -1.0)), 0.0), "pulse_burst: stream 2 self_damage should be 0")

	# Test compatibility with mod_scatter (3 bolts x 3 burst = 9 streams)
	var wand2 := _make_custom_wand(3, 3, [
		{"id": "inlet_0", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [0, 1, 2])
	WandAssembly.place_module(wand2, "mod_scatter", 0, 1, 0)
	WandAssembly.place_module(wand2, "mod_pulse_burst", 1, 1, 0)
	WandAssembly.place_module(wand2, "mod_blood_overdrive", 2, 1, 0)
	WandAssembly.set_inlet_bottle(wand2, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 0)
	var eval2 := WandAssembly.evaluate_circuit(wand2)
	var streams2: Array = eval2.get("streams", [])
	_check(streams2.size() == 9, "pulse_burst + companions: expected 9 streams, got %d" % streams2.size())
	var self_dmg_nonzero := 0
	for s in streams2:
		if float(s.get("self_damage", 0.0)) > 0.001:
			self_dmg_nonzero += 1
	_check(self_dmg_nonzero == 1, "pulse_burst + companions: self_damage should only be on 1 stream, got %d" % self_dmg_nonzero)


func _test_coupler_triple() -> void:
	# 3x3 grid, 3 inlets:
	# inlet 0 at (0,1) -> main stream -> coupler_triple(1,1) -> pipe_straight(2,1) -> outlet row 1
	# inlet 1 at (0,0) -> pipe_elbow(1,0, rot=2 -> LEFT, DOWN) -> enters coupler_triple(1,1) from DIR_UP (on_hit)
	# inlet 2 at (0,2) -> pipe_elbow(1,2, rot=3 -> UP, LEFT) -> enters coupler_triple(1,1) from DIR_DOWN (on_expire)
	var wand := _make_custom_wand(3, 3, [
		{"id": "inlet_0", "row": 1, "col": 0, "side": "left", "bottle": null},
		{"id": "inlet_1", "row": 0, "col": 0, "side": "left", "bottle": null},
		{"id": "inlet_2", "row": 2, "col": 0, "side": "left", "bottle": null},
	], [0, 1, 2])
	WandAssembly.place_module(wand, "pipe_straight", 0, 1, 0)
	WandAssembly.place_module(wand, "coupler_triple", 1, 1, 0)
	WandAssembly.place_module(wand, "pipe_straight", 2, 1, 0)

	WandAssembly.place_module(wand, "pipe_straight", 0, 0, 0)
	WandAssembly.place_module(wand, "pipe_elbow", 1, 0, 3)

	WandAssembly.place_module(wand, "pipe_straight", 0, 2, 0)
	WandAssembly.place_module(wand, "pipe_elbow", 1, 2, 0)

	WandAssembly.set_inlet_bottle(wand, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 0)
	WandAssembly.set_inlet_bottle(wand, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 1)
	WandAssembly.set_inlet_bottle(wand, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 2)

	var eval := WandAssembly.evaluate_circuit(wand)
	var streams: Array = eval.get("streams", [])
	_check(streams.size() == 1, "coupler_triple: expected 1 main stream, got %d" % streams.size())
	if streams.size() == 1:
		var triggers: Dictionary = streams[0].get("triggers", {})
		var on_hit: Array = triggers.get("on_hit", [])
		var on_expire: Array = triggers.get("on_expire", [])
		_check(on_hit.size() == 1, "coupler_triple: expected 1 on_hit trigger, got %d" % on_hit.size())
		_check(on_expire.size() == 1, "coupler_triple: expected 1 on_expire trigger, got %d" % on_expire.size())
		if on_hit.size() == 1:
			_check(int((on_hit[0].get("inlet_indices", []) as Array)[0]) == 1, "coupler_triple: on_hit should come from inlet 1")
		if on_expire.size() == 1:
			_check(int((on_expire[0].get("inlet_indices", []) as Array)[0]) == 2, "coupler_triple: on_expire should come from inlet 2")


func _test_coupler_drip() -> void:
	# inlet 0 at (0,1) -> coupler_drip(1,1) -> pipe_straight(2,1) -> outlet row 1
	# inlet 1 at (0,0) -> pipe_elbow(1,0, rot=2 -> LEFT, DOWN) -> enters coupler_drip(1,1) from DIR_UP (on_drip)
	var wand := _make_custom_wand(3, 3, [
		{"id": "inlet_0", "row": 1, "col": 0, "side": "left", "bottle": null},
		{"id": "inlet_1", "row": 0, "col": 0, "side": "left", "bottle": null},
	], [0, 1, 2])
	WandAssembly.place_module(wand, "pipe_straight", 0, 1, 0)
	WandAssembly.place_module(wand, "coupler_drip", 1, 1, 0)
	WandAssembly.place_module(wand, "pipe_straight", 2, 1, 0)
	WandAssembly.place_module(wand, "pipe_straight", 0, 0, 0)
	WandAssembly.place_module(wand, "pipe_elbow", 1, 0, 3)
	WandAssembly.set_inlet_bottle(wand, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 0)
	WandAssembly.set_inlet_bottle(wand, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 1)

	var eval := WandAssembly.evaluate_circuit(wand)
	var streams: Array = eval.get("streams", [])
	_check(streams.size() == 1, "coupler_drip: expected 1 main stream, got %d" % streams.size())
	if streams.size() == 1:
		var triggers: Dictionary = streams[0].get("triggers", {})
		var on_drip: Array = triggers.get("on_drip", [])
		_check(on_drip.size() == 1, "coupler_drip: expected 1 on_drip trigger, got %d" % on_drip.size())
		_check(_approx(float(streams[0].get("drip_interval_s", 0.0)), 0.25), "coupler_drip: drip_interval_s should be 0.25")

	# Runtime test on WandBolt
	var bolt_drips: Array[Dictionary] = []
	var bolt := WAND_BOLT_SCRIPT.new()
	root.add_child(bolt)
	var bolt_meta := {
		"drip_interval_s": 0.25,
		"triggers": {"on_drip": [{"form": WandAssembly.FORM_BOLT, "dose_units": 0.08}]},
		"_trigger_callback": func(mode: String, specs: Array, pos: Vector3, dir: Vector3, hit_actor: Object):
			bolt_drips.append({"mode": mode, "count": specs.size(), "pos": pos, "dir": dir, "hit_actor": hit_actor}),
	}
	bolt.launch(null, {"bubble_water": 0.1}, Vector3(0, 5, 0), Vector3.FORWARD, 50.0, false, {}, bolt_meta)
	for _i in range(4):
		bolt._physics_process(0.15)
	_check(bolt_drips.size() == 2, "coupler_drip (bolt): expected 2 drips in 0.60s at 0.25s interval, got %d" % bolt_drips.size())
	if not bolt_drips.is_empty():
		_check(String(bolt_drips[0]["mode"]) == "on_drip", "coupler_drip (bolt): mode should be on_drip")
		_check((bolt_drips[0]["dir"] as Vector3).is_equal_approx(Vector3.DOWN), "coupler_drip (bolt): dir should be Vector3.DOWN")
		_check(bolt_drips[0]["hit_actor"] == null, "coupler_drip (bolt): hit_actor should be null")
	bolt.queue_free()

	# Runtime test on WandLob
	var lob_drips: Array[Dictionary] = []
	var lob := WAND_LOB_SCRIPT.new()
	root.add_child(lob)
	var lob_meta := {
		"drip_interval_s": 0.25,
		"triggers": {"on_drip": [{"form": WandAssembly.FORM_BOLT, "dose_units": 0.08}]},
		"_trigger_callback": func(mode: String, specs: Array, pos: Vector3, dir: Vector3, hit_actor: Object):
			lob_drips.append({"mode": mode, "count": specs.size(), "pos": pos, "dir": dir, "hit_actor": hit_actor}),
	}
	lob.launch(null, {"bubble_water": 0.1}, Vector3(0, 8, 0), Vector3.FORWARD, 10.0, false, {}, lob_meta)
	for _i in range(4):
		lob._physics_process(0.15)
	_check(lob_drips.size() == 2, "coupler_drip (lob): expected 2 drips in 0.60s at 0.25s interval, got %d" % lob_drips.size())
	if not lob_drips.is_empty():
		_check(String(lob_drips[0]["mode"]) == "on_drip", "coupler_drip (lob): mode should be on_drip")
		_check((lob_drips[0]["dir"] as Vector3).is_equal_approx(Vector3.DOWN), "coupler_drip (lob): dir should be Vector3.DOWN")
	lob.queue_free()


func _test_mod_hv_electrode() -> void:
	# 1. Assembly propagation
	var wand := _make_custom_wand(3, 3, [
		{"id": "inlet_0", "row": 1, "col": 0, "side": "left", "bottle": null},
	], [0, 1, 2])
	WandAssembly.place_module(wand, "mod_hv_electrode", 0, 1, 0)
	WandAssembly.place_module(wand, "pipe_straight", 1, 1, 0)
	WandAssembly.place_module(wand, "pipe_straight", 2, 1, 0)
	WandAssembly.set_inlet_bottle(wand, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 0)
	var eval := WandAssembly.evaluate_circuit(wand)
	var streams: Array = eval.get("streams", [])
	_check(streams.size() == 1, "hv_electrode: expected 1 stream")
	var hv_cfg: Dictionary = streams[0].get("hv_electrode", {}) if streams.size() == 1 else {}
	_check(_approx(float(hv_cfg.get("min_shock_conc", 0.0)), 0.5), "hv_electrode: min_shock_conc should propagate")
	_check(int(hv_cfg.get("pierce_bonus", 0)) == 1, "hv_electrode: pierce_bonus should propagate")
	_check(_approx(float(hv_cfg.get("wet_max_mult", 0.0)), 1.6), "hv_electrode: wet_max_mult should propagate")

	# 2. cast_profile pierce bonus threshold (low shock vs high shock post-effect_ops)
	var low_prof := WAND_BOLT_SCRIPT.cast_profile({"bubble_water": 0.1}, false, {}, {
		"hv_electrode": hv_cfg,
		"effect_ops": [{"op": "add_conc", "channel": "shock", "amount": 0.3}],
	})
	_check(int(low_prof.get("pierce_count", -1)) == 0, "hv_electrode: shock conc 0.3 < 0.5 should not add pierce")
	_check(_approx(float(low_prof.get("hv_wet_max_mult", 0.0)), 1.6), "hv_electrode: cast_profile should return hv_wet_max_mult 1.6")

	var high_prof := WAND_BOLT_SCRIPT.cast_profile({"bubble_water": 0.1}, false, {}, {
		"hv_electrode": hv_cfg,
		"effect_ops": [{"op": "add_conc", "channel": "shock", "amount": 0.6}],
	})
	_check(int(high_prof.get("pierce_count", -1)) == 1, "hv_electrode: shock conc 0.6 >= 0.5 should add +1 pierce, got %d" % int(high_prof.get("pierce_count", -1)))

	# Post-effect_ops conversion (burning -> shock)
	var conv_prof := WAND_BOLT_SCRIPT.cast_profile({"bubble_water": 0.1}, false, {}, {
		"hv_electrode": hv_cfg,
		"effect_ops": [
			{"op": "add_conc", "channel": "burning", "amount": 0.6},
			{"op": "convert", "from": "burning", "to": "shock"},
		],
	})
	_check(int(conv_prof.get("pierce_count", -1)) == 1, "hv_electrode: post-convert shock >= 0.5 should add +1 pierce")

	# 3. InteractionResolver wet-target scaling
	var dry_actor := _MockWetActor.new(0.0)
	var half_wet_actor := _MockWetActor.new(0.5)
	var full_wet_actor := _MockWetActor.new(1.0)
	var offered := {"shock": 1.0, "damage_strength": 1.0}
	var ctx := {"hv_wet_max_mult": 1.6}

	InteractionResolver.resolve(dry_actor, offered, ctx)
	InteractionResolver.resolve(half_wet_actor, offered, ctx)
	InteractionResolver.resolve(full_wet_actor, offered, ctx)

	_check(dry_actor.received.size() == 1 and _approx(float(dry_actor.received[0]["accepted"]["shock"]), 1.0), "hv_electrode: dry target shock should be 1.0")
	_check(half_wet_actor.received.size() == 1 and _approx(float(half_wet_actor.received[0]["accepted"]["shock"]), 1.3), "hv_electrode: 0.5 wet target shock should be 1.3")
	_check(full_wet_actor.received.size() == 1 and _approx(float(full_wet_actor.received[0]["accepted"]["shock"]), 1.6), "hv_electrode: 1.0 wet target shock should be 1.6")
	_check(_approx(float(full_wet_actor.received[0]["accepted"]["damage_strength"]), 1.0), "hv_electrode: non-shock channel should remain 1.0")

	dry_actor.free()
	half_wet_actor.free()
	full_wet_actor.free()
