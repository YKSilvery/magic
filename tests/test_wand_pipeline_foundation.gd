extends SceneTree

const _WandDeliveryRunner := preload("res://scripts/world/wand_delivery_runner.gd")

var _failures: int = 0
var _checks: int = 0


func _check(cond: bool, label: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		printerr("FAIL: ", label)


func _initialize() -> void:
	ItemDatabase.ensure_init()
	_run_async.call_deferred()


func _run_async() -> void:
	_test_starter_cast_plan()
	_test_dual_inlet_independent_no_dilution()
	_test_dual_inlet_in_pipe_mixing_preserves_bottles()
	_test_conditioner_and_nozzle_modifiers()
	_test_coupler_on_hit_attachment()
	await _test_runner_dispatch_delay_and_trigger()

	print("test_wand_pipeline_foundation: checks=%d failures=%d" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func _make_dual_inlet_wand() -> ItemInstance:
	var wand := ItemInstance.new("simple_wand", 1, 100.0)
	var asm := WandAssembly.ensure_assembly(wand)
	asm["inlets"] = [
		{"col": 0, "row": 0, "side": "left", "bottle": null},
		{"col": 0, "row": 2, "side": "left", "bottle": null},
	]
	asm["modules"] = []
	return wand


func _test_starter_cast_plan() -> void:
	var wand := WandAssembly.create_starter_simple_wand()
	var eval := WandAssembly.evaluate_circuit(wand)
	var plan: Dictionary = eval.get("cast_plan", {})
	_check(bool(plan.get("is_ready", false)), "starter cast_plan is ready")
	_check(absf(float(plan.get("cooldown_mult", 0.0)) - 1.0) < 0.001, "starter cooldown_mult == 1.0")
	_check(absf(float(plan.get("total_dose_per_shot", 0.0)) - 0.10) < 0.001, "starter total_dose_per_shot == 0.10")
	var deliveries: Array = plan.get("deliveries", [])
	_check(deliveries.size() == 1, "starter has 1 delivery")
	if deliveries.size() == 1:
		var d0: Dictionary = deliveries[0]
		_check(String(d0.get("form", "")) == WandAssembly.FORM_BOLT, "starter form is bolt")
		_check(absf(float((d0.get("inlet_shares", {}) as Dictionary).get(0, 0.0)) - 1.0) < 0.001, "starter inlet_shares {0: 1.0}")
		var kin: Dictionary = d0.get("kinematics", {})
		_check(int(kin.get("pierce", -1)) == 0 and int(kin.get("bounce", -1)) == 0, "starter kinematics default pierce/bounce 0")


func _test_dual_inlet_independent_no_dilution() -> void:
	var wand := _make_dual_inlet_wand()
	var b0 := ItemInstance.new("glass_vial", 1, 100.0)
	b0.add_mixture({"frost_juice": 1.0})
	var b1 := ItemInstance.new("glass_vial", 1, 100.0)
	b1.add_mixture({"burning_juice": 1.0})
	WandAssembly.set_inlet_bottle(wand, b0, 0)
	WandAssembly.set_inlet_bottle(wand, b1, 1)

	# Top row: inlet 0 -> straight -> straight -> straight -> outlet 0
	# Bottom row: inlet 1 -> straight -> straight -> straight -> outlet 2
	for c in range(3):
		WandAssembly.place_module(wand, "pipe_straight", c, 0, 0)
		WandAssembly.place_module(wand, "pipe_straight", c, 2, 0)

	var eval := WandAssembly.evaluate_circuit(wand)
	var plan: Dictionary = eval.get("cast_plan", {})
	var deliveries: Array = plan.get("deliveries", [])
	_check(deliveries.size() == 2, "dual independent routing yields 2 deliveries")
	var consumed := WandAssembly.consume_plan_from_bottles(wand, plan)
	var samples_by_inlet: Dictionary = consumed.get("samples_by_inlet", {})
	var contexts_by_inlet: Dictionary = consumed.get("contexts_by_inlet", {})
	_check(samples_by_inlet.has(0) and samples_by_inlet.has(1), "both inlets consumed independently")

	var p0 := WandAssembly.build_delivery_payload(deliveries[0], samples_by_inlet, contexts_by_inlet)
	var p1 := WandAssembly.build_delivery_payload(deliveries[1], samples_by_inlet, contexts_by_inlet)
	var s0: Dictionary = p0.get("sample", {})
	var s1: Dictionary = p1.get("sample", {})
	_check(s0.has("frost_juice") and not s0.has("burning_juice"), "delivery 0 gets 100% pure frost_juice (no dilution)")
	_check(s1.has("burning_juice") and not s1.has("frost_juice"), "delivery 1 gets 100% pure burning_juice (no dilution)")


func _test_dual_inlet_in_pipe_mixing_preserves_bottles() -> void:
	var wand := _make_dual_inlet_wand()
	var b0 := ItemInstance.new("glass_vial", 1, 100.0)
	b0.add_mixture({"frost_juice": 1.0})
	var b1 := ItemInstance.new("glass_vial", 1, 100.0)
	b1.add_mixture({"burning_juice": 1.0})
	WandAssembly.set_inlet_bottle(wand, b0, 0)
	WandAssembly.set_inlet_bottle(wand, b1, 1)

	# Converge row 0 and row 2 into row 1 at col 1, then exit at (2,1):
	# (0,0) elbow rot 3 (DOWN, LEFT) -> (0,1) elbow rot 1 (UP, RIGHT) -> (1,1) tee rot 2 (RIGHT, LEFT, DOWN) -> (2,1) straight
	# (0,2) straight -> (1,2) elbow rot 0 (LEFT, UP) -> (1,1) tee rot 2
	WandAssembly.place_module(wand, "pipe_elbow", 0, 0, 3)
	WandAssembly.place_module(wand, "pipe_elbow", 0, 1, 1)
	WandAssembly.place_module(wand, "pipe_straight", 0, 2, 0)
	WandAssembly.place_module(wand, "pipe_elbow", 1, 2, 0)
	WandAssembly.place_module(wand, "pipe_tee", 1, 1, 2)
	WandAssembly.place_module(wand, "pipe_straight", 2, 1, 0)

	var eval := WandAssembly.evaluate_circuit(wand)
	var plan: Dictionary = eval.get("cast_plan", {})
	var deliveries: Array = plan.get("deliveries", [])
	_check(deliveries.size() == 1, "in-pipe merge yields 1 delivery")
	if deliveries.size() == 1:
		var shares: Dictionary = deliveries[0].get("inlet_shares", {})
		_check(absf(float(shares.get(0, 0.0)) - 0.5) < 0.01 and absf(float(shares.get(1, 0.0)) - 0.5) < 0.01, "merged delivery has 50/50 inlet_shares")
		var consumed := WandAssembly.consume_plan_from_bottles(wand, plan)
		var payload := WandAssembly.build_delivery_payload(deliveries[0], consumed["samples_by_inlet"], consumed["contexts_by_inlet"])
		var s: Dictionary = payload["sample"]
		_check(s.has("frost_juice") and s.has("burning_juice"), "merged delivery blends both liquids in-pipe")
		var after_b0 := WandAssembly.get_inlet_bottle(wand, 0)
		var after_b1 := WandAssembly.get_inlet_bottle(wand, 1)
		_check(after_b0.contents.has("frost_juice") and not after_b0.contents.has("burning_juice"), "bottle 0 remains pure frost_juice")
		_check(after_b1.contents.has("burning_juice") and not after_b1.contents.has("frost_juice"), "bottle 1 remains pure burning_juice")


func _test_conditioner_and_nozzle_modifiers() -> void:
	var extra_specs := {
		"delay_coil": {
			"size": Vector2i(1, 1),
			"ports": [WandAssembly.DIR_LEFT, WandAssembly.DIR_RIGHT],
			"category": WandAssembly.CAT_CONDITIONER,
			"modifiers": {
				"delay_add": 0.25,
				"potency_mult": 1.25,
				"dose_mult": 0.8,
				"cooldown_mult": 1.2,
				"pierce_add": 1,
				"bounce_add": 2,
				"recoil_add": 1.5,
			},
		},
		"spray_nozzle": {
			"size": Vector2i(1, 1),
			"ports": [WandAssembly.DIR_LEFT, WandAssembly.DIR_RIGHT],
			"category": WandAssembly.CAT_NOZZLE,
			"form": WandAssembly.FORM_SPRAY,
		},
	}
	var wand := WandAssembly.create_starter_simple_wand()
	var asm := WandAssembly.ensure_assembly(wand)
	asm["modules"] = [
		{"uid": "m1", "item_id": "pipe_straight", "col": 0, "row": 1, "rot": 0, "locked": false},
		{"uid": "m2", "item_id": "delay_coil", "col": 1, "row": 1, "rot": 0, "locked": false},
		{"uid": "m3", "item_id": "spray_nozzle", "col": 2, "row": 1, "rot": 0, "locked": false},
	]
	var eval := WandAssembly.evaluate_circuit(wand, extra_specs)
	var plan: Dictionary = eval.get("cast_plan", {})
	var deliveries: Array = plan.get("deliveries", [])
	_check(deliveries.size() == 1, "conditioner + nozzle yields 1 delivery")
	if deliveries.size() == 1:
		var d0: Dictionary = deliveries[0]
		_check(String(d0.get("form", "")) == WandAssembly.FORM_SPRAY, "nozzle sets delivery form to spray")
		_check(absf(float(d0.get("delay_s", 0.0)) - 0.25) < 0.001, "delay_coil adds 0.25s delay")
		_check(absf(float(d0.get("power_scale", 0.0)) - 1.25) < 0.001, "delay_coil sets potency_mult 1.25")
		_check(int(d0.get("pierce_count", 0)) == 1, "delay_coil adds 1 pierce")
		_check(int((d0.get("kinematics", {}) as Dictionary).get("bounce", 0)) == 2, "delay_coil adds 2 bounce")
		_check(absf(float(plan.get("recoil", 0.0)) - 1.5) < 0.001, "cast_plan collects recoil 1.5")
		_check(float(plan.get("cooldown_mult", 1.0)) > 1.2, "cast_plan combines conditioner + spray cooldown_mult")


func _test_coupler_on_hit_attachment() -> void:
	var extra_specs := {
		"dual_core_coupler": {
			"size": Vector2i(1, 1),
			"ports": [WandAssembly.DIR_LEFT, WandAssembly.DIR_RIGHT, WandAssembly.DIR_DOWN],
			"category": WandAssembly.CAT_COUPLER,
			"coupler": {
				"mode": "on_hit",
				"payload_dir": WandAssembly.DIR_DOWN,
			},
		},
		"nova_ring": {
			"size": Vector2i(1, 1),
			"ports": [WandAssembly.DIR_LEFT, WandAssembly.DIR_UP],
			"category": WandAssembly.CAT_NOZZLE,
			"form": WandAssembly.FORM_NOVA,
		},
	}
	var wand := _make_dual_inlet_wand()
	var b0 := ItemInstance.new("glass_vial", 1, 100.0)
	b0.add_mixture({"bubble_water": 1.0})
	var b1 := ItemInstance.new("glass_vial", 1, 100.0)
	b1.add_mixture({"frost_juice": 1.0})
	WandAssembly.set_inlet_bottle(wand, b0, 0)
	WandAssembly.set_inlet_bottle(wand, b1, 1)

	# Main line (row 0): inlet 0 -> (0,0) straight -> (1,0) dual_core_coupler -> (2,0) straight -> outlet 0
	# Side line (inlet 1 at row 2): (0,2) straight -> (1,2) nova_ring (LEFT, UP) -> (1,1) straight rot 1 (UP, DOWN) -> enters (1,0) from DOWN (payload_dir)
	var asm := WandAssembly.ensure_assembly(wand)
	asm["modules"] = [
		{"uid": "m0", "item_id": "pipe_straight", "col": 0, "row": 0, "rot": 0, "locked": false},
		{"uid": "m1", "item_id": "dual_core_coupler", "col": 1, "row": 0, "rot": 0, "locked": false},
		{"uid": "m2", "item_id": "pipe_straight", "col": 2, "row": 0, "rot": 0, "locked": false},
		{"uid": "s0", "item_id": "pipe_straight", "col": 0, "row": 2, "rot": 0, "locked": false},
		{"uid": "s1", "item_id": "nova_ring", "col": 1, "row": 2, "rot": 0, "locked": false},
		{"uid": "s2", "item_id": "pipe_straight", "col": 1, "row": 1, "rot": 1, "locked": false},
	]
	var eval := WandAssembly.evaluate_circuit(wand, extra_specs)
	var plan: Dictionary = eval.get("cast_plan", {})
	var deliveries: Array = plan.get("deliveries", [])
	_check(deliveries.size() == 1, "coupler circuit yields 1 main delivery")
	if deliveries.size() == 1:
		var on_hit: Array = (deliveries[0].get("triggers", {}) as Dictionary).get("on_hit", [])
		_check(on_hit.size() == 1, "coupler attaches 1 on_hit child delivery")
		if on_hit.size() == 1:
			var child: Dictionary = on_hit[0]
			_check(String(child.get("form", "")) == WandAssembly.FORM_NOVA, "child delivery preserves side-line nova form")
			_check(absf(float((child.get("inlet_shares", {}) as Dictionary).get(1, 0.0)) - 1.0) < 0.001, "child delivery uses 100% inlet 1")
		var inlet_doses: Dictionary = plan.get("inlet_doses", {})
		_check(float(inlet_doses.get(0, 0.0)) > 0.05 and float(inlet_doses.get(1, 0.0)) > 0.05, "cast_plan accounts for both main and coupler side-line doses")


func _test_runner_dispatch_delay_and_trigger() -> void:
	var events: Array[String] = []
	_WandDeliveryRunner.register_form_handler("test_form", func(_parent: Node, _caster: CollisionObject3D, spec: Dictionary, payload: Dictionary, pos: Vector3, dir: Vector3, _aim_ctx: Dictionary):
		var s: Dictionary = payload.get("sample", {})
		events.append("form=%s delay=%.2f keys=%s" % [String(spec.get("form", "")), float(spec.get("delay_s", 0.0)), ",".join(s.keys())])
		var cb: Variant = spec.get("_trigger_callback", Callable())
		var triggers: Dictionary = spec.get("triggers", {})
		if cb is Callable and (cb as Callable).is_valid() and not (triggers.get("on_hit", []) as Array).is_empty():
			(cb as Callable).call("on_hit", triggers["on_hit"], pos + Vector3(1, 0, 0), dir, null)
		return null
	)
	var holder := Node3D.new()
	root.add_child(holder)
	var plan := {
		"recoil": 0.0,
		"deliveries": [
			{
				"form": "test_form",
				"inlet_shares": {0: 1.0},
				"dose_units": 0.10,
				"delay_s": 0.0,
				"triggers": {
					"on_hit": [
						{
							"form": "test_form",
							"inlet_shares": {1: 1.0},
							"dose_units": 0.08,
							"delay_s": 0.0,
							"triggers": {"on_hit": [], "on_expire": []},
						}
					],
					"on_expire": [],
				},
			},
			{
				"form": "test_form",
				"inlet_shares": {1: 1.0},
				"dose_units": 0.10,
				"delay_s": 0.03,
				"triggers": {"on_hit": [], "on_expire": []},
			},
		],
	}
	var bundle := {
		"total_sample": {"bubble_water": 0.10, "frost_juice": 0.18},
		"samples_by_inlet": {0: {"bubble_water": 0.10}, 1: {"frost_juice": 0.18}},
		"contexts_by_inlet": {0: {}, 1: {}},
		"effect_context": {},
	}
	_WandDeliveryRunner.execute(holder, null, plan, bundle, {"start": Vector3.ZERO, "direction": Vector3.FORWARD})
	_check(events.size() == 2, "immediate delivery + on_hit child fired synchronously (got %d)" % events.size())
	for _i in range(6):
		await process_frame
	_check(events.size() == 3, "delayed delivery fired after delay_s (got %d)" % events.size())
	_WandDeliveryRunner.unregister_form_handler("test_form")
	holder.queue_free()
