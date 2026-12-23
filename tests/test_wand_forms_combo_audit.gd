extends SceneTree

const WandBolt := preload("res://scripts/world/wand_bolt.gd")
const WandLob := preload("res://scripts/world/wand_lob.gd")
const WandSpray := preload("res://scripts/world/wand_spray.gd")
const WandJet := preload("res://scripts/world/wand_jet.gd")
const WandNova := preload("res://scripts/world/wand_nova.gd")
const WandOrb := preload("res://scripts/world/wand_orb.gd")

var _passed := 0
var _failed := 0


class _MockStatusEffects extends RefCounted:
	var _strengths: Dictionary = {}

	func set_strength(id: String, val: float) -> void:
		_strengths[id] = val

	func get_strength(id: String) -> float:
		return float(_strengths.get(id, 0.0))


class _MockActor extends CharacterBody3D:
	var hp := 100.0
	var effects := _MockStatusEffects.new()
	var hits: Array[Dictionary] = []

	func _init(pos: Vector3, layer_mask: int = 128, wet_strength: float = 0.0) -> void:
		position = pos
		collision_layer = layer_mask
		collision_mask = 0
		if wet_strength > 0.0:
			effects.set_strength("wet", wet_strength)
		var cs := CollisionShape3D.new()
		var s := SphereShape3D.new()
		s.radius = 0.45
		cs.shape = s
		add_child(cs)

	func get_interaction_responses(_context: Dictionary = {}) -> Dictionary:
		return {
			"damage_strength": 1.0,
			"wet": 1.0,
			"burning": 1.0,
			"frost": 1.0,
			"shock": 1.0,
			"paralyze": 1.0,
			"heal_fraction": 1.0,
			"flammable": 1.0,
			"gust": 1.0,
			"gravity": 1.0,
		}

	func apply_interaction(accepted: Dictionary, context: Dictionary = {}) -> Dictionary:
		hits.append({"effects": accepted.duplicate(true), "context": context.duplicate(true)})
		return accepted


func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		push_error("FAIL: " + msg)
		print("FAIL: ", msg)


func _approx(a: float, b: float, eps: float = 0.005) -> bool:
	return absf(a - b) <= eps


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_hv_electrode_resolver_non_mutation()
	_test_hv_electrode_all_six_forms()
	_test_coupler_drip_bolt_lob_orb()
	_test_drip_lob_heading()
	_test_effect_ops_and_dose_compensation()
	_test_nova_has_hostile_post_effect_ops()
	_test_speed_and_range_combos()
	_test_builtin_effects_empty_sample_all_forms()
	_test_aftershock_chase()
	_test_reworked_modules()
	await _test_wall_impact()

	print("test_wand_forms_combo_audit: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _test_hv_electrode_resolver_non_mutation() -> void:
	var wet_full := _MockActor.new(Vector3.ZERO, 128, 1.0)
	var wet_half := _MockActor.new(Vector3.ZERO, 128, 0.5)
	var dry := _MockActor.new(Vector3.ZERO, 128, 0.0)
	var offered := {"shock": 0.20, "paralyze": 0.10}
	var ctx := {"source": "test", "hv_wet_max_mult": 1.6}

	InteractionResolver.resolve(wet_full, offered, ctx)
	InteractionResolver.resolve(wet_half, offered, ctx)
	InteractionResolver.resolve(dry, offered, ctx)

	_check(_approx(float(offered["shock"]), 0.20, 0.0001), "InteractionResolver._match does not mutate offered.shock")
	_check(_approx(float(offered["paralyze"]), 0.10, 0.0001), "InteractionResolver._match does not mutate offered.paralyze")
	_check(_approx(float(wet_full.hits[0].effects["shock"]), 0.32, 0.001), "Full wet target gets 1.6x shock")
	_check(_approx(float(wet_full.hits[0].effects["paralyze"]), 0.16, 0.001), "Full wet target gets 1.6x paralyze")
	_check(_approx(float(wet_half.hits[0].effects["shock"]), 0.26, 0.001), "Half wet target gets 1.3x shock")
	_check(_approx(float(dry.hits[0].effects["shock"]), 0.20, 0.001), "Dry target gets 1.0x shock after wet target")

	wet_full.free()
	wet_half.free()
	dry.free()


func _test_hv_electrode_all_six_forms() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var caster := _MockActor.new(Vector3(0, 0, 0), 4, 0.0)
	world.add_child(caster)

	var stream_meta := {
		"builtin_effects": {"shock": 0.8},
		"builtin_dose": 0.20,
		"hv_electrode": {"min_shock_conc": 0.5, "pierce_bonus": 1, "wet_max_mult": 1.6},
	}

	# 1. WandSpray: hits both wet and dry enemies in cone on tick 0.
	var spray_wet := _MockActor.new(Vector3(-0.3, 0.45, -2.5), 128, 1.0)
	var spray_dry := _MockActor.new(Vector3(0.3, 0.45, -2.5), 128, 0.0)
	spray_wet.add_to_group("enemies")
	spray_dry.add_to_group("enemies")
	world.add_child(spray_wet)
	world.add_child(spray_dry)
	var spray := WandSpray.new()
	world.add_child(spray)
	spray.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 6.0, false, {}, stream_meta)
	_check(spray_wet.hits.size() == 1 and spray_dry.hits.size() == 1, "WandSpray hits both wet and dry enemies")
	if spray_wet.hits.size() > 0 and spray_dry.hits.size() > 0:
		var ratio := float(spray_wet.hits[0].effects.get("shock", 0.0)) / maxf(0.0001, float(spray_dry.hits[0].effects.get("shock", 0.0)))
		_check(_approx(ratio, 1.6, 0.02), "WandSpray forwards hv_wet_max_mult (ratio=%.3f)" % ratio)
	spray.free()
	spray_wet.free()
	spray_dry.free()

	# 2. WandJet: hits both wet and dry enemies along beam.
	var jet_wet := _MockActor.new(Vector3(0.0, 0.45, -2.0), 128, 1.0)
	var jet_dry := _MockActor.new(Vector3(0.0, 0.45, -4.0), 128, 0.0)
	jet_wet.add_to_group("enemies")
	jet_dry.add_to_group("enemies")
	world.add_child(jet_wet)
	world.add_child(jet_dry)
	var jet := WandJet.new()
	world.add_child(jet)
	jet.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 10.0, false, {}, stream_meta)
	_check(jet_wet.hits.size() == 1 and jet_dry.hits.size() == 1, "WandJet hits both wet and dry enemies")
	if jet_wet.hits.size() > 0 and jet_dry.hits.size() > 0:
		var ratio := float(jet_wet.hits[0].effects.get("shock", 0.0)) / maxf(0.0001, float(jet_dry.hits[0].effects.get("shock", 0.0)))
		_check(_approx(ratio, 1.6, 0.02), "WandJet forwards hv_wet_max_mult (ratio=%.3f)" % ratio)
	jet.free()
	jet_wet.free()
	jet_dry.free()

	# 3. WandNova: hits both wet and dry enemies during expansion.
	var nova_wet := _MockActor.new(Vector3(1.5, 0.45, 0.0), 128, 1.0)
	var nova_dry := _MockActor.new(Vector3(-1.5, 0.45, 0.0), 128, 0.0)
	nova_wet.add_to_group("enemies")
	nova_dry.add_to_group("enemies")
	world.add_child(nova_wet)
	world.add_child(nova_dry)
	var nova := WandNova.new()
	world.add_child(nova)
	nova.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 6.0, false, {}, stream_meta)
	nova._physics_process(0.30)
	_check(nova_wet.hits.size() == 1 and nova_dry.hits.size() == 1, "WandNova hits both wet and dry enemies")
	if nova_wet.hits.size() > 0 and nova_dry.hits.size() > 0:
		var ratio := float(nova_wet.hits[0].effects.get("shock", 0.0)) / maxf(0.0001, float(nova_dry.hits[0].effects.get("shock", 0.0)))
		_check(_approx(ratio, 1.6, 0.02), "WandNova forwards hv_wet_max_mult (ratio=%.3f)" % ratio)
	nova.free()
	nova_wet.free()
	nova_dry.free()

	# 4. WandOrb: hits both wet and dry enemies inside orb radius on tick 0.
	var orb_wet := _MockActor.new(Vector3(0.4, 0.45, -2.0), 128, 1.0)
	var orb_dry := _MockActor.new(Vector3(-0.4, 0.45, -2.0), 128, 0.0)
	orb_wet.add_to_group("enemies")
	orb_dry.add_to_group("enemies")
	world.add_child(orb_wet)
	world.add_child(orb_dry)
	var orb := WandOrb.new()
	world.add_child(orb)
	orb.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 6.0, false, {}, stream_meta)
	_check(orb_wet.hits.size() == 1 and orb_dry.hits.size() == 1, "WandOrb hits both wet and dry enemies")
	if orb_wet.hits.size() > 0 and orb_dry.hits.size() > 0:
		var ratio := float(orb_wet.hits[0].effects.get("shock", 0.0)) / maxf(0.0001, float(orb_dry.hits[0].effects.get("shock", 0.0)))
		_check(_approx(ratio, 1.6, 0.02), "WandOrb forwards hv_wet_max_mult (ratio=%.3f)" % ratio)
	orb.free()
	orb_wet.free()
	orb_dry.free()

	# 5 & 6. WandBolt and WandLob store _hv_wet_max_mult and pierce bonus.
	var bolt := WandBolt.new()
	world.add_child(bolt)
	bolt.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 8.0, false, {}, stream_meta)
	_check(_approx(bolt._hv_wet_max_mult, 1.6, 0.001), "WandBolt stores hv_wet_max_mult=1.6")
	_check(bolt._remaining_pierce == 1, "WandBolt gets +1 pierce from hv_electrode")
	bolt.free()

	var lob := WandLob.new()
	world.add_child(lob)
	lob.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 8.0, false, {}, stream_meta)
	_check(_approx(lob._hv_wet_max_mult, 1.6, 0.001), "WandLob stores hv_wet_max_mult=1.6")
	lob.free()

	world.free()


func _test_coupler_drip_bolt_lob_orb() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var caster := _MockActor.new(Vector3(0, 5.0, 0), 4, 0.0)
	world.add_child(caster)

	var drip_events: Array[Dictionary] = []
	var expire_events: Array[Dictionary] = []
	var cb := func(mode: String, _specs: Array, pos: Vector3, dir: Vector3, _actor: Object) -> void:
		if mode == "on_drip":
			drip_events.append({"pos": pos, "dir": dir})
		elif mode == "on_expire":
			expire_events.append({"pos": pos, "dir": dir})

	var drip_meta := {
		"builtin_effects": {"wet": 0.5},
		"builtin_dose": 0.12,
		"drip_interval_s": 0.25,
		"triggers": {
			"on_drip": [{"form": "bolt"}],
			"on_expire": [{"form": "nova"}],
		},
		"_trigger_callback": cb,
	}

	# WandBolt: drips while flying and while falling, stops on expiry.
	drip_events.clear()
	expire_events.clear()
	var bolt := WandBolt.new()
	world.add_child(bolt)
	bolt.launch(caster, {}, Vector3(0, 5.0, 0), Vector3.FORWARD, 6.0, false, {}, drip_meta)
	# Step 0.26s -> distance 24*0.26 = 6.24 > 6.0 -> enters falling + 1 drip.
	bolt._physics_process(0.26)
	_check(drip_events.size() == 1, "WandBolt fires on_drip during flight (got %d)" % drip_events.size())
	_check(bolt._falling, "WandBolt entered falling state")
	# Step 0.26s while falling -> 2nd drip.
	bolt._physics_process(0.26)
	_check(drip_events.size() == 2, "WandBolt fires on_drip while falling (got %d)" % drip_events.size())
	# Jump to fall expiry -> should NOT drip on expiry tick or after queue_free.
	bolt._fall_time = WandBolt.MAX_FALL_TIME - 0.01
	var drips_before_expire := drip_events.size()
	bolt._physics_process(0.30)
	_check(drip_events.size() == drips_before_expire, "WandBolt does not fire on_drip on expiry tick")
	bolt._physics_process(0.30)
	_check(drip_events.size() == drips_before_expire, "WandBolt does not fire on_drip after queue_free")
	bolt.free()

	# WandLob: high speed short flight & expiry guard.
	drip_events.clear()
	expire_events.clear()
	var lob := WandLob.new()
	world.add_child(lob)
	var fast_lob_meta := drip_meta.duplicate(true)
	fast_lob_meta["kinematics"] = {"speed_mult": 4.16}
	lob.launch(caster, {}, Vector3(0, 5.0, 0), Vector3.FORWARD, 8.0, false, {}, fast_lob_meta)
	lob._physics_process(0.10)
	_check(drip_events.size() == 0, "WandLob does not drip before drip_interval_s")
	lob._physics_process(0.16)
	_check(drip_events.size() == 1, "WandLob drips once after 0.26s")
	lob._flight_time = WandLob.MAX_FLIGHT_TIME - 0.01
	lob._physics_process(0.30)
	_check(drip_events.size() == 1, "WandLob does not drip on expiry tick")
	lob._physics_process(0.30)
	_check(drip_events.size() == 1, "WandLob does not drip after queue_free")
	lob.free()

	# WandOrb: hovers and drips downward periodically, stops on/after expiry.
	drip_events.clear()
	expire_events.clear()
	var orb := WandOrb.new()
	world.add_child(orb)
	orb.launch(caster, {}, Vector3(0, 2.0, 0), Vector3.FORWARD, 6.0, false, {}, drip_meta)
	orb._physics_process(0.26)
	_check(drip_events.size() == 1, "WandOrb fires on_drip while hovering (got %d)" % drip_events.size())
	if drip_events.size() > 0:
		_check(drip_events[0].dir == Vector3.DOWN, "WandOrb on_drip fires downward (Vector3.DOWN)")
	orb._physics_process(0.25)
	_check(drip_events.size() == 2, "WandOrb fires periodic second on_drip (got %d)" % drip_events.size())
	# Advance past lifetime (3.0s) -> on_expire fires, no drip on or after expiry.
	orb._elapsed = orb._lifetime - 0.05
	var orb_drips_before := drip_events.size()
	orb._physics_process(0.30)
	_check(expire_events.size() == 1, "WandOrb fires on_expire at lifetime")
	_check(drip_events.size() == orb_drips_before, "WandOrb does not fire on_drip on expiry tick")
	orb._physics_process(0.30)
	_check(drip_events.size() == orb_drips_before, "WandOrb does not fire on_drip after expiry")
	orb.free()

	world.free()


func _test_drip_lob_heading() -> void:
	for form: String in ["bolt", "lob", "orb"]:
		var world := Node3D.new()
		root.add_child(world)
		var start := Vector3.UP * 6.0
		var aim := Vector3.RIGHT if form == "bolt" else Vector3(-1, 0, 1).normalized()
		var stream := {"form": form, "angle_offset_deg": 18.0, "triggers": {"on_drip": [
			{"form": "lob", "angle_offset_deg": -7.0, "delay_s": 0.05}, {"form": "bolt"},
		]}}
		var carrier := WandDeliveryRunner.execute(world, null, {"deliveries": [stream]},
			{"total_sample": {"bubble_water": 0.2}}, {"start": start, "direction": aim, "aim_point": start + aim * 8.0})[0]
		carrier._physics_process(0.26)
		var drip_pos: Vector3 = carrier.global_position
		var delayed := world.get_child(1)
		var drop := world.get_child(2) as WandBolt
		_check(drop != null and drop._direction.is_equal_approx(Vector3.DOWN), "%s: ordinary drip still falls straight down" % form)
		delayed._process(0.06)
		var lob := world.get_child(-1) as WandLob
		_check(lob != null and lob.global_position.is_equal_approx(drip_pos), "%s: delayed lob starts at the drip point" % form)
		lob._physics_process(0.05)
		var travel := (lob.global_position - drip_pos).slide(Vector3.UP).normalized()
		_check(travel.dot(aim.rotated(Vector3.UP, deg_to_rad(11.0))) > 0.9999,
			"%s: lob travels along launch bearing with both stream and child spread" % form)
		world.free()


func _test_effect_ops_and_dose_compensation() -> void:
	# 1. mod_ash with operation properties (extension, contraction, homing) + wet.
	var ash_profile := WandBolt.cast_profile({}, false, {}, {
		"builtin_effects": {"extension": 0.4, "homing": 0.3, "wet": 0.3},
		"builtin_dose": 0.20,
		"effect_ops": [{"op": "ash"}],
	})
	_check(_approx(float(ash_profile.effects.get("burning", 0.0)), 0.20, 0.001), "mod_ash sums all channels into burning")
	_check(_approx(float(ash_profile.effects.get("damage_strength", 0.0)), 0.60, 0.001), "mod_ash sums all channels into damage_strength * 3.0")
	_check(not ash_profile.effects.has("extension") and not ash_profile.effects.has("homing"), "mod_ash clears operation properties")
	_check(_approx(float(ash_profile.reach_multiplier), 1.0, 0.001), "mod_ash resets reach_multiplier to 1.0 after consuming extension")
	_check(bool(ash_profile.fire) and bool(ash_profile.explosive) and not bool(ash_profile.wet), "mod_ash updates fire=true, explosive=true, wet=false")

	# 2. mod_purify + mod_purity_res + deterministic tie-breaking.
	var pur_profile := WandBolt.cast_profile({}, false, {}, {
		"builtin_effects": {"burning": 0.6, "wet": 0.4},
		"builtin_dose": 0.20,
		"effect_ops": [
			{"op": "purify"},
			{"op": "purity_resonance", "mult": 1.65, "min_conc": 0.01},
		],
	})
	_check(pur_profile.effects.size() == 1 and pur_profile.effects.has("burning"), "mod_purify keeps only highest channel")
	_check(_approx(float(pur_profile.effects["burning"]), 0.6 * 0.20 * 1.65, 0.001), "mod_purify + mod_purity_res applies 1.65x")

	var tie_a := WandBolt.cast_profile({}, false, {}, {
		"builtin_effects": {"wet": 0.5, "burning": 0.5},
		"builtin_dose": 0.20,
		"effect_ops": [{"op": "purify"}],
	})
	var tie_b := WandBolt.cast_profile({}, false, {}, {
		"builtin_effects": {"burning": 0.5, "wet": 0.5},
		"builtin_dose": 0.20,
		"effect_ops": [{"op": "purify"}],
	})
	_check(tie_a.effects.keys() == tie_b.effects.keys(), "mod_purify tie-breaking is deterministic regardless of dict order")

	# 3. mod_cocktail_res skips operation properties.
	var cock_profile := WandBolt.cast_profile({}, false, {}, {
		"builtin_effects": {"burning": 0.5, "wet": 0.5, "extension": 0.5},
		"builtin_dose": 0.20,
		"effect_ops": [{"op": "cocktail_resonance", "per_prop_bonus": 0.20, "min_conc": 0.15}],
	})
	# 2 actor props -> 1.4x; extension untouched.
	_check(_approx(float(cock_profile.effects["burning"]), 0.5 * 0.20 * 1.4, 0.001), "cocktail_resonance counts only actor props (2 -> 1.4x)")
	_check(_approx(float(cock_profile.effects["extension"]), 0.5 * 0.20, 0.001), "cocktail_resonance does not scale operation props")

	# 4. mod_loan + mod_conv_heal_dmg (both orders).
	var loan_then_swap := WandBolt.cast_profile({}, false, {}, {
		"builtin_effects": {"wet": 1.0},
		"builtin_dose": 0.20,
		"effect_ops": [
			{"op": "add_conc", "channel": "damage_strength", "amount": 0.5},
			{"op": "add_conc", "channel": "heal_fraction", "amount": 1.0},
			{"op": "swap", "a": "heal_fraction", "b": "damage_strength"},
		],
	})
	_check(_approx(float(loan_then_swap.effects.get("heal_fraction", 0.0)), 0.10, 0.001), "loan -> swap gives recovery=0.5*units")
	_check(_approx(float(loan_then_swap.effects.get("damage_strength", 0.0)), 0.60, 0.001), "loan -> swap gives damage_strength=1.0*units*3.0")

	var swap_then_loan := WandBolt.cast_profile({}, false, {}, {
		"builtin_effects": {"heal_fraction": 1.0},
		"builtin_dose": 0.20,
		"effect_ops": [
			{"op": "swap", "a": "heal_fraction", "b": "damage_strength"},
			{"op": "add_conc", "channel": "damage_strength", "amount": 0.5},
			{"op": "add_conc", "channel": "heal_fraction", "amount": 1.0},
		],
	})
	_check(_approx(float(swap_then_loan.effects.get("heal_fraction", 0.0)), 0.20, 0.001), "swap -> loan on recovery gives recovery=1.0*units")
	_check(_approx(float(swap_then_loan.effects.get("damage_strength", 0.0)), 0.90, 0.001), "swap -> loan on recovery gives damage_strength=1.5*units*3.0")

	# 5. Conversion chain + hv_electrode post-conversion checks.
	var conv_profile := WandBolt.cast_profile({}, false, {}, {
		"builtin_effects": {"wet": 0.8, "flammable": 0.8},
		"builtin_dose": 0.20,
		"effect_ops": [
			{"op": "convert", "from": "wet", "to": "frost"},
			{"op": "convert", "from": "flammable", "to": "burning"},
			{"op": "convert", "from": "burning", "to": "shock"},
		],
		"hv_electrode": {"min_shock_conc": 0.5, "pierce_bonus": 1, "wet_max_mult": 1.6},
	})
	_check(not bool(conv_profile.wet), "Post-conversion wet->frost sets profile.wet=false")
	_check(not bool(conv_profile.fire), "Post-conversion flam->burn->shock sets profile.fire=false")
	_check(int(conv_profile.pierce_count) == 1, "Post-conversion burn->shock triggers hv_electrode pierce_bonus (+1)")
	_check(_approx(float(conv_profile.effects.get("frost", 0.0)), 0.16, 0.001), "Post-conversion wet->frost preserves amount")
	_check(_approx(float(conv_profile.effects.get("shock", 0.0)), 0.16, 0.001), "Post-conversion flam->burn->shock preserves amount")

	# 6. dose_compensation preserves operation property concentration (extension/homing).
	var comp_profile := WandBolt.cast_profile({}, false, {}, {
		"builtin_effects": {"extension": 1.0, "homing": 0.5, "wet": 1.0},
		"builtin_dose": 0.10,
		"dose_compensation": 2.0,
	})
	_check(_approx(float(comp_profile.units), 0.20, 0.001), "dose_compensation scales units to 0.20")
	_check(_approx(float(comp_profile.reach_multiplier), 2.0, 0.001), "dose_compensation preserves 100% extension -> reach_multiplier=2.0")
	var homing_conc := InteractionResolver.concentration(comp_profile.effects, float(comp_profile.units), InteractionResolver.HOMING)
	_check(_approx(homing_conc, 0.5, 0.001), "dose_compensation preserves homing concentration=0.5")


func _test_nova_has_hostile_post_effect_ops() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var caster := _MockActor.new(Vector3.ZERO, 4, 0.0)
	world.add_child(caster)

	# Case 1: recovery swapped to damage_strength -> hostile, must NOT hit caster!
	var nova1 := WandNova.new()
	world.add_child(nova1)
	nova1.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 6.0, false, {}, {
		"builtin_effects": {"heal_fraction": 1.0},
		"builtin_dose": 0.20,
		"effect_ops": [{"op": "swap", "a": "heal_fraction", "b": "damage_strength"}],
	})
	_check(caster.hits.is_empty(), "WandNova with recovery->damage_strength swap does NOT hit caster")
	nova1.free()

	# Case 2: damage_strength swapped to recovery -> beneficial only, MUST self-heal caster!
	var nova2 := WandNova.new()
	world.add_child(nova2)
	nova2.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 6.0, false, {}, {
		"builtin_effects": {"damage_strength": 1.0},
		"builtin_dose": 0.20,
		"effect_ops": [{"op": "swap", "a": "heal_fraction", "b": "damage_strength"}],
	})
	_check(caster.hits.size() == 1 and float(caster.hits[0].effects.get("heal_fraction", 0.0)) > 0.0, "WandNova with damage->recovery swap DOES self-heal caster")
	nova2.free()
	caster.hits.clear()

	# Case 3: mod_ash on recovery -> burning + damage_strength -> hostile, must NOT hit caster!
	var nova3 := WandNova.new()
	world.add_child(nova3)
	nova3.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 6.0, false, {}, {
		"builtin_effects": {"heal_fraction": 1.0},
		"builtin_dose": 0.20,
		"effect_ops": [{"op": "ash"}],
	})
	_check(caster.hits.is_empty(), "WandNova with mod_ash on recovery is hostile and does NOT hit caster")
	nova3.free()

	# Case 4: recovery + flammable (via mod_conv_adh_flam) -> hostile, must NOT self-coat caster!
	var nova4 := WandNova.new()
	world.add_child(nova4)
	nova4.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 6.0, false, {}, {
		"builtin_effects": {"heal_fraction": 0.5, "adhesion": 0.5},
		"builtin_dose": 0.20,
		"effect_ops": [{"op": "convert", "from": "adhesion", "to": "flammable"}],
	})
	_check(caster.hits.is_empty(), "WandNova with recovery+flammable is hostile and does NOT self-coat caster")
	nova4.free()

	world.free()


func _test_speed_and_range_combos() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var caster := _MockActor.new(Vector3.ZERO, 4, 0.0)
	world.add_child(caster)

	var slow_meta := {
		"builtin_effects": {"wet": 0.5},
		"builtin_dose": 0.12,
		"kinematics": {"speed_mult": 0.4 * 0.5},
	}
	var fast_meta := {
		"builtin_effects": {"wet": 0.5},
		"builtin_dose": 0.12,
		"kinematics": {"speed_mult": 2.6 * 1.6},
	}
	var range_meta := {
		"builtin_effects": {"wet": 0.5},
		"builtin_dose": 0.12,
		"kinematics": {"range_mult": 1.25 * 1.5 * 0.75, "scale_mult": 1.25 * 1.5},
	}

	# Slow combo (speed_mult = 0.2)
	var slow_bolt := WandBolt.new()
	world.add_child(slow_bolt)
	slow_bolt.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 10.0, false, {}, slow_meta)
	_check(_approx(slow_bolt._speed, WandBolt.SPEED * 0.2, 0.01), "Slow WandBolt speed = 4.8")
	slow_bolt.free()

	var slow_lob := WandLob.new()
	world.add_child(slow_lob)
	var slow_lob_meta := slow_meta.duplicate(true)
	slow_lob_meta["_aim_point"] = Vector3(0, 0.45, -8.0)
	slow_lob.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 10.0, false, {}, slow_lob_meta)
	_check(slow_lob._velocity.is_finite() and slow_lob._velocity.length() > 0.5, "Slow aimed WandLob has finite valid velocity")
	slow_lob.free()

	var slow_orb := WandOrb.new()
	world.add_child(slow_orb)
	slow_orb.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 10.0, false, {}, slow_meta)
	_check(slow_orb._velocity == Vector3.ZERO, "Slow WandOrb has zero initial velocity")
	slow_orb.free()

	# Fast combo (speed_mult = 4.16)
	var fast_lob := WandLob.new()
	world.add_child(fast_lob)
	var fast_lob_meta := fast_meta.duplicate(true)
	fast_lob_meta["_aim_point"] = Vector3(0, 0.45, -8.0)
	fast_lob.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 10.0, false, {}, fast_lob_meta)
	_check(fast_lob._velocity.is_finite() and fast_lob._velocity.length() < 120.0, "Fast aimed WandLob clamps flight_time and has finite velocity")
	fast_lob.free()

	var fast_orb := WandOrb.new()
	world.add_child(fast_orb)
	fast_orb.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 10.0, false, {}, fast_meta)
	_check(fast_orb._velocity.is_finite() and _approx(fast_orb._velocity.length(), (4.16 - 1.0) * WandOrb.SPEED_MOD_SCALE, 0.05), "Fast WandOrb gets expected launch velocity")
	fast_orb.free()

	# WandJet unaffected by speed_mult
	var jet_slow := WandJet.new()
	var jet_fast := WandJet.new()
	world.add_child(jet_slow)
	world.add_child(jet_fast)
	jet_slow.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 10.0, false, {}, slow_meta)
	jet_fast.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 10.0, false, {}, fast_meta)
	_check(jet_slow.last_beam_points == jet_fast.last_beam_points, "WandJet is unaffected by speed_mult")
	jet_slow.free()
	jet_fast.free()

	# Range/scale combo across forms
	var r_spray := WandSpray.new()
	world.add_child(r_spray)
	r_spray.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 10.0, false, {}, range_meta)
	_check(r_spray._range_len >= WandSpray.MIN_RANGE and r_spray._range_len <= WandSpray.MAX_RANGE, "WandSpray range_len clamped")
	_check(r_spray._half_angle_deg <= WandSpray.MAX_HALF_ANGLE_DEG, "WandSpray half_angle_deg clamped to MAX")
	r_spray.free()

	var r_nova := WandNova.new()
	world.add_child(r_nova)
	r_nova.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 10.0, false, {}, range_meta)
	_check(r_nova._max_radius >= 2.0 and r_nova._max_radius <= 7.5, "WandNova max_radius clamped")
	r_nova.free()

	var r_orb := WandOrb.new()
	world.add_child(r_orb)
	r_orb.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 10.0, false, {}, range_meta)
	_check(r_orb._lifetime >= WandOrb.MIN_LIFETIME and r_orb._lifetime <= WandOrb.MAX_LIFETIME, "WandOrb lifetime clamped")
	_check(r_orb._radius >= WandOrb.MIN_RADIUS and r_orb._radius <= WandOrb.MAX_RADIUS, "WandOrb radius clamped")
	r_orb.free()

	world.free()


func _test_builtin_effects_empty_sample_all_forms() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var caster := _MockActor.new(Vector3.ZERO, 4, 0.0)
	world.add_child(caster)

	# 1. mod_flame_core on WandNova with empty sample
	var enemy := _MockActor.new(Vector3(1.2, 0.45, 0.0), 128, 0.0)
	enemy.add_to_group("enemies")
	world.add_child(enemy)
	var fc_meta := {
		"builtin_effects": {"burning": 0.2, "contraction": 1.0},
		"builtin_dose": 0.12,
	}
	var fc_profile := WandBolt.cast_profile({}, false, {}, fc_meta)
	_check(_approx(float(fc_profile.units), 0.12, 0.001), "mod_flame_core profile.units = 0.12")
	_check(_approx(float(fc_profile.reach_multiplier), 0.25, 0.001), "mod_flame_core reach_multiplier = 0.25 from contraction=1.0")
	_check(bool(fc_profile.fire), "mod_flame_core profile.fire = true")

	var fc_nova := WandNova.new()
	world.add_child(fc_nova)
	fc_nova.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 6.0, false, {}, fc_meta)
	fc_nova._physics_process(0.30)
	_check(_approx(fc_nova._max_radius, 2.0, 0.01), "mod_flame_core WandNova radius clamped cleanly to 2.0")
	_check(caster.hits.is_empty(), "mod_flame_core WandNova does not self-hit caster")
	_check(enemy.hits.size() == 1 and float(enemy.hits[0].effects.get("burning", 0.0)) > 0.0, "mod_flame_core WandNova burns enemy in range")
	fc_nova.free()
	enemy.free()

	# 2. Homing concentration with empty sample (builtin_effects) on Bolt, Lob, Orb
	var homing_meta := {
		"builtin_effects": {"homing": 0.6, "shock": 0.5},
		"builtin_dose": 0.12,
	}
	var h_bolt := WandBolt.new()
	world.add_child(h_bolt)
	h_bolt.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 8.0, false, {}, homing_meta)
	_check(_approx(h_bolt._homing_strength, 0.6, 0.01), "WandBolt builtin_effects homing_strength = 0.6 (not 0.072)")
	_check(h_bolt._color.b > 0.5, "WandBolt non-fire builtin_effects uses bright fallback tint (not dark gray)")
	h_bolt.free()

	var h_lob := WandLob.new()
	world.add_child(h_lob)
	h_lob.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 8.0, false, {}, homing_meta)
	_check(_approx(h_lob._homing_strength, 0.6, 0.01), "WandLob builtin_effects homing_strength = 0.6")
	h_lob.free()

	var h_orb := WandOrb.new()
	world.add_child(h_orb)
	h_orb.launch(caster, {}, Vector3(0, 0.45, 0), Vector3.FORWARD, 8.0, false, {}, homing_meta)
	_check(_approx(h_orb._homing_strength, 0.6, 0.01), "WandOrb builtin_effects homing_strength = 0.6 (was 0.0!)")
	h_orb.free()

	world.free()

# Run the actual delayed delivery and expanding ring in fixed steps. The beetle is
# approaching the shooter, so its front surface is closer to the shooter at impact.
func _test_aftershock_chase() -> void:
	const Beetle := preload("res://scripts/world/giant_beetle.gd")
	var wand := ItemInstance.new("simple_wand")
	var asm := WandAssembly.ensure_assembly(wand)
	asm.modules = []
	for col in asm.grid_w:
		WandAssembly.place_module(wand, "mod_aftershock" if col == 0 else "pipe_straight", col, 1, 0)
	WandAssembly.set_inlet_bottle(wand, ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 2.0}), 0)
	var plan: Dictionary = WandAssembly.evaluate_circuit(wand).cast_plan
	var bundle := WandAssembly.consume_plan_from_bottles(wand, plan)
	var arena := Node3D.new()
	root.add_child(arena)
	var bolts := WandDeliveryRunner.execute(arena, null, plan, bundle, {"start": Vector3.LEFT * 4.0, "direction": Vector3.RIGHT})
	_check(bolts.size() == 1, "aftershock launches only one main shot")
	if bolts.size() != 1:
		arena.free()
		return
	var targets := []
	var speeds := [0.0, Beetle.CHASE_SPEED * 0.7, Beetle.CHASE_SPEED]
	for i in speeds.size():
		var actor := _MockActor.new(Vector3.RIGHT * Beetle.BODY_HALF_Z)
		actor.get_child(0).shape.radius = Beetle.BODY_HALF_Z
		arena.add_child(actor)
		actor.add_to_group("enemies")
		targets.append(actor)
	bolts[0]._fire_trigger("on_hit", Vector3.ZERO, Vector3.RIGHT, targets[2])
	var timer := arena.get_child(-1)
	_check(timer is WandDeliveryRunner._DelayedDelivery, "aftershock arms a delay")
	if not timer is WandDeliveryRunner._DelayedDelivery:
		arena.free()
		return
	_check(_approx(timer.remaining, 1.15) and timer.get_child_count() == 1, "ring warns before the delayed hit")
	var dt := 1.0 / 60.0
	for tick in 92:
		for i in targets.size():
			targets[i].position.x -= speeds[i] * dt
		if not timer.is_queued_for_deletion():
			timer._process(dt)
		else:
			for child in arena.get_children():
				if child is WandNova:
					child._physics_process(dt)
	_check(targets[0].hits.size() == 1, "stationary target takes one aftershock at the original position")
	if not targets[0].hits.is_empty():
		_check(_approx(targets[0].hits[0].effects.damage_strength, 0.105 * 0.35, 0.0001), "aftershock copies 35% of direct damage")
	_check(targets[1].hits.size() == 1, "30% slower beetle stays within the ring")
	_check(targets[2].hits.is_empty(), "full chase speed escapes the ring")
	arena.free()

func _launch_route(arena: Node3D, parts: Array, charge := 0.0) -> Array[Node]:
	var wand := WandAssembly.create_starter_simple_wand()
	for i in parts.size():
		WandAssembly.remove_module_at(wand, i, 1)
		WandAssembly.place_module(wand, parts[i], i, 1, 0)
	var inv := Inventory.new()
	inv.main_hand_item = wand
	inv.manual_charge = charge
	var cast := inv.take_wand_cast()
	inv.free()
	return WandDeliveryRunner.execute(arena, null, cast.cast_plan, cast, {"start": Vector3.ZERO, "direction": Vector3.RIGHT})


func _test_reworked_modules() -> void:
	var arena := Node3D.new()
	root.add_child(arena)
	var shots := _launch_route(arena, ["mod_charge", "mod_scatter"], 1.0)
	for i in 3:
		_check(_approx(shots[i]._effects.damage_strength, 0.105 * 2.5 * (1.0 if i == 0 else 0.2), 0.0001), "charged main and companion %d" % i)
	_check(_approx(shots[0]._visual_scale, 1.8), "fully charged diameter")
	var triple := _launch_route(arena, ["mod_double_dmg", "mod_double_dmg", "mod_double_dmg"])[0]
	_check(_approx(triple._effects.damage_strength, 0.105 * 2.75), "diminishing damage steps")
	var fast := _launch_route(arena, ["mod_high_speed", "mod_extend_adv"])[0]
	fast._evolve_flight(8.0)
	_check(_approx(fast._speed, WandBolt.SPEED * 3.0) and _approx(fast._visual_scale, 2.0), "flight reaches full speed and size")
	var hyper := _launch_route(arena, ["mod_hyper_speed", "mod_speed_up"])[0]
	_check(hyper._remaining_pierce == 1, "hyper velocity pierce threshold")
	arena.free()

	for part in ["mod_flame_burst", "mod_pulse_burst"]:
		arena = Node3D.new()
		root.add_child(arena)
		var target := _MockActor.new(Vector3.ZERO)
		arena.add_child(target)
		var launched := _launch_route(arena, [part])
		for timer in launched.slice(1):
			timer._process(1.0)
		for child in arena.get_children():
			if child is WandBolt:
				child._resolve_contact(target, {})
		_check(target.hits.size() == 3, "three contacts from " + part)
		if target.hits.size() == 3:
			if part == "mod_flame_burst":
				for i in 3:
					_check(_approx(target.hits[i].effects.damage_strength, 0.0525 * (1.0 + i * 0.5), 0.0001), "streak step %d" % i)
			else:
				_check(_approx(target.hits[2].effects.wet, 0.04, 0.0001) and _approx(target.hits[2].effects.damage_strength, 0.042, 0.0001), "pulse copies statuses only")
		arena.free()

	arena = Node3D.new()
	root.add_child(arena)
	var source := _launch_route(arena, ["mod_spore_scatter", "mod_pierce"])[0]
	for i in 2:
		source._fire_trigger("on_hit", Vector3.RIGHT, Vector3.RIGHT, null)
	var count := 0
	for node in arena.get_children():
		if node is WandBolt and node != source:
			count += 1
			_check(_approx(node._effects.damage_strength, 0.105 * 0.25, 0.0001) and node._triggers.is_empty(), "non-recursive spore damage")
	_check(count == 5, "pierce only splits once")
	arena.free()

	for form in ["nozzle_orb", "nozzle_spray", "mod_rhino_pressure"]:
		arena = Node3D.new()
		root.add_child(arena)
		var parent := _launch_route(arena, [form, "mod_aftershock"])[0]
		var expected := []
		if parent is WandBolt:
			for i in 2:
				var target := _MockActor.new(Vector3.RIGHT * i)
				arena.add_child(target)
				parent._resolve_contact(target, {})
				parent._fire_trigger("on_hit", target.position, Vector3.RIGHT, target)
				expected.append(0.105 * 1.5 * (1.0 + 0.3 * i) * 0.35)
		else:
			parent._fire_trigger("on_hit", Vector3.ZERO, Vector3.RIGHT, null, 0.25)
			expected.append(parent._tick_effects.damage_strength * 0.35)
		for child in arena.get_children():
			if child is WandDeliveryRunner._DelayedDelivery:
				child._process(2.0)
		for child in arena.get_children():
			if child is WandNova:
				_check(not expected.is_empty() and _approx(child._effects.damage_strength, expected.pop_front(), 0.0001), "aftershock damage snapshot " + form)
		_check(expected.is_empty(), "expected aftershocks " + form)
		arena.free()

func _test_wall_impact() -> void:
	var target := _MockActor.new(Vector3(0, 10, 0))
	target.collision_mask = 1
	root.add_child(target)
	var wall := StaticBody3D.new()
	var collision := CollisionShape3D.new()
	collision.shape = BoxShape3D.new()
	wall.add_child(collision)
	wall.position = Vector3(1.0, 10, 0)
	root.add_child(wall)
	await physics_frame
	target.velocity = Vector3.RIGHT * 9.0
	target.move_and_slide()
	var remaining := AlchemicalForces.resolve_wall_impact(target, Vector3.RIGHT * 9.0)
	_check(target.hits.size() == 1 and _approx(target.hits[0].effects.damage_strength, 0.1), "9 m/s knockback into wall deals 10 damage")
	AlchemicalForces.resolve_wall_impact(target, remaining)
	_check(target.hits.size() == 1 and remaining.is_zero_approx(), "resolved normal impulse cannot hit twice")
	target.free()
	wall.free()
