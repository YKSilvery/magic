extends SceneTree

const _WandDeliveryRunner := preload("res://scripts/world/wand_delivery_runner.gd")
const _WandLiquidVFX := preload("res://scripts/world/wand_liquid_vfx.gd")
const _WandBolt := preload("res://scripts/world/wand_bolt.gd")

var _failures: int = 0
var _checks: int = 0


class _DummyEnemy extends CharacterBody3D:
	var hp: float = 100.0
	var hits: Array[Dictionary] = []
	var launch_count: int = 0

	func _init(p_pos: Vector3, radius: float = 0.45) -> void:
		collision_layer = 128
		collision_mask = 0
		position = p_pos
		var cs := CollisionShape3D.new()
		var sp := SphereShape3D.new()
		sp.radius = radius
		cs.shape = sp
		add_child(cs)

	func get_interaction_responses(_context: Dictionary = {}) -> Dictionary:
		return {
			"damage_strength": 1.0,
			"burning": 1.0,
			"frost": 1.0,
			"wet": 1.0,
			"adhesion": 1.0,
			"heal_fraction": 1.0,
			"recovery": 1.0,
		}

	func apply_interaction(effects: Dictionary, context: Dictionary = {}) -> void:
		hits.append({"effects": effects.duplicate(true), "context": context.duplicate(true)})

	func launch_from_explosion(_impulse: Vector3) -> void:
		launch_count += 1


class _DummyStaticInteractable extends StaticBody3D:
	var hits: Array[Dictionary] = []

	func _init(p_pos: Vector3, layer: int = 2) -> void:
		collision_layer = layer
		collision_mask = 0
		position = p_pos
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(0.8, 1.4, 0.8)
		cs.shape = box
		add_child(cs)

	func get_interaction_responses(_context: Dictionary = {}) -> Dictionary:
		return {
			"damage_strength": 1.0,
			"burning": 1.0,
			"frost": 1.0,
			"wet": 1.0,
		}

	func apply_interaction(effects: Dictionary, context: Dictionary = {}) -> void:
		hits.append({"effects": effects.duplicate(true), "context": context.duplicate(true)})


class _FakeWorldParticles extends Node:
	var bursts: Array[Dictionary] = []

	func combustion_burst(at: Vector3, radius: float, explosive: bool) -> void:
		bursts.append({"at": at, "radius": radius, "explosive": explosive})

	func wet_splash(_at: Vector3, _radius: float, _units: float) -> void:
		pass


class _DummyCaster extends CharacterBody3D:
	var hp: float = 50.0
	var self_hits: Array[Dictionary] = []
	var launch_count: int = 0

	func _init(p_pos: Vector3) -> void:
		collision_layer = 8
		collision_mask = 0
		position = p_pos
		var cs := CollisionShape3D.new()
		var sp := SphereShape3D.new()
		sp.radius = 0.4
		cs.shape = sp
		add_child(cs)

	func get_interaction_responses(_context: Dictionary = {}) -> Dictionary:
		return {
			"damage_strength": 1.0,
			"burning": 1.0,
			"frost": 1.0,
			"wet": 1.0,
			"heal_fraction": 1.0,
			"recovery": 1.0,
		}

	func apply_interaction(effects: Dictionary, context: Dictionary = {}) -> void:
		self_hits.append({"effects": effects.duplicate(true), "context": context.duplicate(true)})

	func launch_from_explosion(_impulse: Vector3) -> void:
		launch_count += 1


func _check(cond: bool, label: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		printerr("FAIL: ", label)


func _initialize() -> void:
	ItemDatabase.ensure_init()
	_run.call_deferred()


func _run() -> void:
	_test_nozzle_defs_recipes_and_parallel_layout()
	_test_liquid_vfx_analysis()
	await _test_spray_and_wall_cover()
	await _test_spray_hits_static_interactable_and_water_vfx()
	await _test_jet_pierce_and_wall_stop()
	await _test_nova_radial_and_self_heal()
	await _test_nova_explosive_mini_burst()
	await _test_lob_arc_and_splash()
	await _test_lob_cursor_landing_and_max_range()

	print("test_wand_nozzles_and_vfx: checks=%d failures=%d" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func _test_nozzle_defs_recipes_and_parallel_layout() -> void:
	var nozzles := {
		"nozzle_lob": WandAssembly.FORM_LOB,
		"nozzle_spray": WandAssembly.FORM_SPRAY,
		"nozzle_jet": WandAssembly.FORM_JET,
		"nozzle_nova": WandAssembly.FORM_NOVA,
		"nozzle_orb": WandAssembly.FORM_ORB,
	}
	for nid in nozzles:
		var def := ItemDatabase.get_item(nid)
		_check(def != null and def.is_wand_module(), "%s registered as wand_module" % nid)
		var has_recipe := false
		for recipe in ItemDatabase.get_craft_recipes():
			if recipe.output_id == nid:
				has_recipe = true
				break
		_check(not has_recipe, "%s has no crafting recipe" % nid)
		var spec := WandAssembly.get_module_spec(nid)
		_check(String(spec.get("category", "")) == WandAssembly.CAT_NOZZLE, "%s is CAT_NOZZLE" % nid)
		_check(String(spec.get("form", "")) == nozzles[nid], "%s maps to form %s" % [nid, nozzles[nid]])
		_check((spec.get("ports", []) as Array) == [WandAssembly.DIR_LEFT, WandAssembly.DIR_RIGHT], "%s is 1-in 1-out" % nid)

	# Parallel outlets shift the launch point; a scatter module changes aim.
	var wand := ItemInstance.new("simple_wand", 1, 100.0)
	WandAssembly.ensure_assembly(wand)
	var vial := ItemInstance.new("glass_vial", 1, 100.0)
	vial.add_mixture({"bubble_water": 2.0})
	WandAssembly.set_inlet_bottle(wand, vial, 0)
	# 3-way split:
	# (0,1) tee rot 0 (LEFT, RIGHT, UP) -> (1,1) tee rot 2 (RIGHT, LEFT, DOWN) -> (2,1) straight -> outlet 1
	# (0,0) elbow rot 2 (RIGHT, DOWN) -> (1,0) straight -> (2,0) straight -> outlet 0
	# (1,2) elbow rot 1 (UP, RIGHT) -> (2,2) straight -> outlet 2
	WandAssembly.place_module(wand, "pipe_tee", 0, 1, 0)
	WandAssembly.place_module(wand, "pipe_tee", 1, 1, 2)
	WandAssembly.place_module(wand, "pipe_straight", 2, 1, 0)
	WandAssembly.place_module(wand, "pipe_elbow", 0, 0, 2)
	WandAssembly.place_module(wand, "pipe_straight", 1, 0, 0)
	WandAssembly.place_module(wand, "pipe_straight", 2, 0, 0)
	WandAssembly.place_module(wand, "pipe_elbow", 1, 2, 1)
	WandAssembly.place_module(wand, "pipe_straight", 2, 2, 0)

	var eval_par := WandAssembly.evaluate_circuit(wand)
	var s_par: Array = eval_par.get("streams", [])
	_check(s_par.size() == 3, "3-way parallel circuit has 3 streams")
	if s_par.size() == 3:
		_check(absf(float(s_par[0]["angle_offset_deg"])) < 0.001 and absf(float(s_par[2]["angle_offset_deg"])) < 0.001, "parallel layout keeps angle_offset_deg == 0")
		_check(float(s_par[0].get("lateral_offset", 0.0)) < -0.1 and float(s_par[2].get("lateral_offset", 0.0)) > 0.1, "parallel layout assigns distinct lateral_offset")

	var fan := ItemInstance.new("simple_wand", 1, 100.0)
	WandAssembly.set_inlet_bottle(fan, vial, 0)
	WandAssembly.place_module(fan, "mod_spore_scatter", 0, 1, 0)
	WandAssembly.place_module(fan, "pipe_straight", 1, 1, 0)
	WandAssembly.place_module(fan, "pipe_straight", 2, 1, 0)
	var s_fan: Array = WandAssembly.evaluate_circuit(fan).get("streams", [])
	_check(s_fan.size() == 3, "spore scatter splits one outlet into 3 streams")
	if s_fan.size() == 3:
		_check(is_equal_approx(s_fan[0].angle_offset_deg, -16.0) and is_equal_approx(s_fan[2].angle_offset_deg, 16.0), "spore scatter spreads angles")
		_check(is_zero_approx(s_fan[0].lateral_offset) and is_zero_approx(s_fan[2].lateral_offset), "scatter shares one launch point")


func _test_liquid_vfx_analysis() -> void:
	var cases := [
		[{"water": 0.2}, "wet"],
		[{"bubble_water": 0.2}, "wet"],
		[{"burning_juice": 0.2}, "fire"],
		[{"frost_juice": 0.2}, "frost"],
		[{"gel_paste": 0.2}, "heal"],
	]
	for c in cases:
		var sample: Dictionary = c[0]
		var expected_tag: String = c[1]
		var prof := _WandBolt.cast_profile(sample, false)
		var vfx := _WandLiquidVFX.analyze(sample, prof)
		_check(String(vfx.get("tag", "")) == expected_tag, "VFX tag for %s is %s (got %s)" % [str(sample.keys()), expected_tag, str(vfx.get("tag", ""))])


func _make_wall(pos: Vector3, size: Vector3) -> StaticBody3D:
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	wall.position = pos
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	cs.shape = box
	wall.add_child(cs)
	return wall


func _test_spray_and_wall_cover() -> void:
	var arena := Node3D.new()
	root.add_child(arena)
	var caster := _DummyCaster.new(Vector3(0, 0.5, 0))
	var e_hit := _DummyEnemy.new(Vector3(0, 0.5, -3.0))
	var e_behind_wall := _DummyEnemy.new(Vector3(0, 0.5, -4.5))
	var wall := _make_wall(Vector3(0, 0.5, -3.75), Vector3(3.0, 2.0, 0.3))
	arena.add_child(caster)
	arena.add_child(e_hit)
	arena.add_child(e_behind_wall)
	arena.add_child(wall)
	e_hit.add_to_group("enemies")
	e_behind_wall.add_to_group("enemies")
	await physics_frame
	await physics_frame

	var plan := {"deliveries": [{"form": WandAssembly.FORM_SPRAY, "inlet_shares": {0: 1.0}, "dose_units": 0.12}]}
	var bundle := {"total_sample": {"burning_juice": 0.12}, "samples_by_inlet": {0: {"burning_juice": 0.12}}, "contexts_by_inlet": {0: {}}}
	var spawned := _WandDeliveryRunner.execute(arena, caster, plan, bundle, {"start": Vector3(0, 0.5, 0), "direction": Vector3.FORWARD})
	await physics_frame

	_check(spawned.size() == 1, "spray runner spawned 1 delivery node")
	_check(e_hit.hits.size() == 1 and float(e_hit.hits[0]["effects"].get("burning", 0.0)) > 0.0, "burning spray coats enemy in cone with burning (flamethrower)")
	_check(e_behind_wall.hits.size() == 0, "solid wall blocks spray from hitting enemy behind cover")
	var has_particles := false
	if spawned.size() == 1 and is_instance_valid(spawned[0]):
		for ch in spawned[0].get_children():
			if ch is CPUParticles3D:
				has_particles = true
				break
	_check(has_particles, "spray mounts CPUParticles3D cone VFX")
	arena.queue_free()
	await process_frame


func _test_jet_pierce_and_wall_stop() -> void:
	var arena := Node3D.new()
	root.add_child(arena)
	var caster := _DummyCaster.new(Vector3(0, 0.5, 0))
	var e1 := _DummyEnemy.new(Vector3(0, 0.5, -3.0))
	var e2 := _DummyEnemy.new(Vector3(0, 0.5, -5.5))
	var e3_behind := _DummyEnemy.new(Vector3(0, 0.5, -9.0))
	var wall := _make_wall(Vector3(0, 0.5, -7.2), Vector3(3.0, 2.0, 0.3))
	arena.add_child(caster)
	arena.add_child(e1)
	arena.add_child(e2)
	arena.add_child(e3_behind)
	arena.add_child(wall)
	e1.add_to_group("enemies")
	e2.add_to_group("enemies")
	e3_behind.add_to_group("enemies")
	await physics_frame
	await physics_frame

	var plan := {"deliveries": [{"form": WandAssembly.FORM_JET, "inlet_shares": {0: 1.0}, "dose_units": 0.15}]}
	var bundle := {"total_sample": {"frost_juice": 0.15}, "samples_by_inlet": {0: {"frost_juice": 0.15}}, "contexts_by_inlet": {0: {}}}
	var spawned := _WandDeliveryRunner.execute(arena, caster, plan, bundle, {"start": Vector3(0, 0.5, 0), "direction": Vector3.FORWARD})
	await physics_frame

	_check(spawned.size() == 1, "jet runner spawned 1 delivery node")
	_check(e1.hits.size() == 1 and e2.hits.size() == 1, "jet pierces both e1 and e2 along the beam")
	_check(e3_behind.hits.size() == 0, "jet stops at solid wall before e3")
	arena.queue_free()
	await process_frame


func _test_nova_radial_and_self_heal() -> void:
	var arena := Node3D.new()
	root.add_child(arena)
	var caster := _DummyCaster.new(Vector3(0, 0.5, 0))
	var e_near := _DummyEnemy.new(Vector3(2.2, 0.5, 0.0))
	var e_far := _DummyEnemy.new(Vector3(9.0, 0.5, 0.0))
	arena.add_child(caster)
	arena.add_child(e_near)
	arena.add_child(e_far)
	e_near.add_to_group("enemies")
	e_far.add_to_group("enemies")
	await physics_frame
	await physics_frame

	var plan := {"deliveries": [{"form": WandAssembly.FORM_NOVA, "inlet_shares": {0: 1.0}, "dose_units": 0.14}]}
	var bundle := {"total_sample": {"frost_juice": 0.14}, "samples_by_inlet": {0: {"frost_juice": 0.14}}, "contexts_by_inlet": {0: {}}}
	_WandDeliveryRunner.execute(arena, caster, plan, bundle, {"start": Vector3(0, 0.5, 0), "direction": Vector3.FORWARD})
	for _i in range(24):
		await physics_frame

	_check(e_near.hits.size() == 1, "nova expanding ring hits nearby enemy exactly once")
	_check(e_far.hits.size() == 0, "nova does not hit enemy far outside radius")
	_check(caster.self_hits.size() == 0, "hostile frost nova does not hit caster")

	# Pure healing nova gently heals caster
	var heal_bundle := {"total_sample": {"potion_heal": 0.14}, "samples_by_inlet": {0: {"potion_heal": 0.14}}, "contexts_by_inlet": {0: {}}}
	_WandDeliveryRunner.execute(arena, caster, plan, heal_bundle, {"start": Vector3(0, 0.5, 0), "direction": Vector3.FORWARD})
	await physics_frame
	_check(caster.self_hits.size() == 1, "pure healing nova applies self-heal to caster")
	arena.queue_free()
	await process_frame


func _test_lob_arc_and_splash() -> void:
	var arena := Node3D.new()
	root.add_child(arena)
	var floor_body := _make_wall(Vector3(0, -0.5, 0), Vector3(40.0, 1.0, 40.0))
	var caster := _DummyCaster.new(Vector3(0, 0.6, 0))
	# Place enemy near landing zone of parabolic arc (initial vy=5.8, g=2.2*9.8=21.56 -> t_land ~ 0.63s, vx=11.5 -> dist ~ 7.2m)
	var e_splash := _DummyEnemy.new(Vector3(0.6, 0.5, -7.2))
	arena.add_child(floor_body)
	arena.add_child(caster)
	arena.add_child(e_splash)
	e_splash.add_to_group("enemies")
	await physics_frame
	await physics_frame

	var plan := {"deliveries": [{"form": WandAssembly.FORM_LOB, "inlet_shares": {0: 1.0}, "dose_units": 0.12}]}
	var bundle := {"total_sample": {"frost_juice": 0.12}, "samples_by_inlet": {0: {"frost_juice": 0.12}}, "contexts_by_inlet": {0: {}}}
	var spawned := _WandDeliveryRunner.execute(arena, caster, plan, bundle, {"start": Vector3(0, 0.6, 0), "direction": Vector3.FORWARD})
	_check(spawned.size() == 1, "lob runner spawned 1 delivery node")
	var peak_y := 0.6
	var lob_node: Node3D = spawned[0] as Node3D if spawned.size() == 1 else null
	for _i in range(60):
		await physics_frame
		if lob_node != null and is_instance_valid(lob_node):
			peak_y = maxf(peak_y, lob_node.global_position.y)
		elif e_splash.hits.size() > 0:
			break

	_check(peak_y > 1.1, "lob arcs upward before falling (peak_y=%.2f)" % peak_y)
	_check(e_splash.hits.size() == 1, "lob landing splashes nearby enemy (hits=%d)" % e_splash.hits.size())
	arena.queue_free()
	await process_frame


func _test_spray_hits_static_interactable_and_water_vfx() -> void:
	var arena := Node3D.new()
	root.add_child(arena)
	var caster := _DummyCaster.new(Vector3(0, 0.5, 0))
	# TrainingDummy-like StaticBody3D on layer 2 (NOT in "enemies" group!)
	var dummy := _DummyStaticInteractable.new(Vector3(0, 0.5, -2.8), 2)
	arena.add_child(caster)
	arena.add_child(dummy)
	await physics_frame
	await physics_frame

	var plan := {"deliveries": [{"form": WandAssembly.FORM_SPRAY, "inlet_shares": {0: 1.0}, "dose_units": 0.14}]}
	var bundle := {"total_sample": {"bubble_water": 0.14}, "samples_by_inlet": {0: {"bubble_water": 0.14}}, "contexts_by_inlet": {0: {}}}
	var spawned := _WandDeliveryRunner.execute(arena, caster, plan, bundle, {"start": Vector3(0, 0.5, 0), "direction": Vector3.FORWARD})
	await physics_frame

	_check(dummy.hits.size() == 1, "spray hits StaticBody3D interactable not in enemies group (hits=%d)" % dummy.hits.size())
	if dummy.hits.size() == 1:
		var eff: Dictionary = dummy.hits[0]["effects"]
		var ctx: Dictionary = dummy.hits[0]["context"]
		_check(float(eff.get("damage_strength", 0.0)) > 0.0 and float(eff.get("wet", 0.0)) > 0.0, "spray delivers both damage_strength and wet status")
		_check(bool(ctx.get("direct", false)), "spray sets direct=true for hit feedback")

	# Verify clear water cone VFX mounts 3 translucent particle layers (mist + droplets + glints)
	var particle_nodes: Array[CPUParticles3D] = []
	if spawned.size() == 1 and is_instance_valid(spawned[0]):
		for ch in spawned[0].get_children():
			if ch is CPUParticles3D:
				particle_nodes.append(ch as CPUParticles3D)
	_check(particle_nodes.size() >= 3, "clear water spray mounts 3 particle layers (got %d)" % particle_nodes.size())
	arena.queue_free()
	await process_frame


func _test_nova_explosive_mini_burst() -> void:
	var arena := Node3D.new()
	root.add_child(arena)
	var fake_wp := _FakeWorldParticles.new()
	fake_wp.add_to_group("world_particles")
	arena.add_child(fake_wp)

	var caster := _DummyCaster.new(Vector3(0, 0.5, 0))
	var e_hit := _DummyEnemy.new(Vector3(1.8, 0.5, 0.0))
	arena.add_child(caster)
	arena.add_child(e_hit)
	e_hit.add_to_group("enemies")
	await physics_frame
	await physics_frame

	var plan := {"deliveries": [{"form": WandAssembly.FORM_NOVA, "inlet_shares": {0: 1.0}, "dose_units": 0.20}]}
	var exp_bundle := {
		"total_sample": {"magic_glycerin": 0.20},
		"samples_by_inlet": {0: {"magic_glycerin": 0.20}},
		"contexts_by_inlet": {0: {}},
	}
	_WandDeliveryRunner.execute(arena, caster, plan, exp_bundle, {"start": Vector3(0, 0.5, 0), "direction": Vector3.FORWARD})
	for _i in range(24):
		await physics_frame

	var has_explosive_burst := false
	for b in fake_wp.bursts:
		if bool(b.get("explosive", false)):
			has_explosive_burst = true
			break
	_check(has_explosive_burst, "explosive nova triggers mini combustion_burst on creature hit")
	_check(e_hit.launch_count >= 1, "explosive nova mini-burst launches hit creature (launches=%d)" % e_hit.launch_count)
	_check(caster.self_hits.size() == 0 and caster.launch_count == 0, "explosive nova mini-burst does not damage or launch caster")
	arena.queue_free()
	await process_frame


func _test_lob_cursor_landing_and_max_range() -> void:
	var arena := Node3D.new()
	root.add_child(arena)
	var floor_body := _make_wall(Vector3(0, -0.5, 0), Vector3(60.0, 1.0, 60.0))
	var caster := _DummyCaster.new(Vector3(0, 0.6, 0))
	# Case 1: Near cursor at z = -3.2 -> should hit enemy at z = -3.2, NOT fly past to 7m
	var e_near := _DummyEnemy.new(Vector3(0.0, 0.5, -3.2))
	# Case 2: Very far cursor at z = -25.0 -> should clamp to ~9.5m max range, hitting enemy at z = -9.5, NOT reaching -20m
	var e_clamped := _DummyEnemy.new(Vector3(0.0, 0.5, -9.5))
	var e_too_far := _DummyEnemy.new(Vector3(0.0, 0.5, -20.0))
	arena.add_child(floor_body)
	arena.add_child(caster)
	arena.add_child(e_near)
	arena.add_child(e_clamped)
	arena.add_child(e_too_far)
	e_near.add_to_group("enemies")
	e_clamped.add_to_group("enemies")
	e_too_far.add_to_group("enemies")
	await physics_frame
	await physics_frame

	var plan := {"deliveries": [{"form": WandAssembly.FORM_LOB, "inlet_shares": {0: 1.0}, "dose_units": 0.12}]}
	var bundle := {"total_sample": {"frost_juice": 0.12}, "samples_by_inlet": {0: {"frost_juice": 0.12}}, "contexts_by_inlet": {0: {}}}

	# Fire at near cursor (-3.2)
	_WandDeliveryRunner.execute(arena, caster, plan, bundle, {
		"start": Vector3(0, 0.6, 0),
		"direction": Vector3.FORWARD,
		"aim_point": Vector3(0, 0.6, -3.2),
	})
	for _i in range(45):
		await physics_frame
	_check(e_near.hits.size() >= 1, "cursor-targeted lob lands on near cursor target at 3.2m (hits=%d)" % e_near.hits.size())
	_check(e_clamped.hits.size() == 0, "near cursor lob does not overshoot to 9.5m")

	# Move near enemy out of the way, then fire at far cursor (-25.0)
	e_near.position = Vector3(12.0, 0.5, 0.0)
	await physics_frame
	_WandDeliveryRunner.execute(arena, caster, plan, bundle, {
		"start": Vector3(0, 0.6, 0),
		"direction": Vector3.FORWARD,
		"aim_point": Vector3(0, 0.6, -25.0),
	})
	for _i in range(70):
		await physics_frame
	_check(e_clamped.hits.size() >= 1, "far cursor lob clamps to max range ~9.5m and hits target there (hits=%d)" % e_clamped.hits.size())
	_check(e_too_far.hits.size() == 0, "far cursor lob does not exceed max range to 20m")
	arena.queue_free()
	await process_frame
