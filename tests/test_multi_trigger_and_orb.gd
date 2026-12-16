extends SceneTree

const WandAssembly := preload("res://scripts/systems/wand_assembly.gd")
const WandDeliveryRunner := preload("res://scripts/world/wand_delivery_runner.gd")
const WandBolt := preload("res://scripts/world/wand_bolt.gd")
const WandLob := preload("res://scripts/world/wand_lob.gd")
const WandSpray := preload("res://scripts/world/wand_spray.gd")
const WandNova := preload("res://scripts/world/wand_nova.gd")
const WandOrb := preload("res://scripts/world/wand_orb.gd")
const PixelIcons := preload("res://scripts/ui/pixel_icons.gd")

var _passed := 0
var _failed := 0


class _MockActor extends CharacterBody3D:
	var hp := 100.0
	var hits: Array[Dictionary] = []
	var aim_dir := Vector3.FORWARD

	func _init(pos: Vector3, layer_mask: int = 4) -> void:
		position = pos
		collision_layer = layer_mask
		collision_mask = 0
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
			"gust": 1.0,
			"gravity": 1.0,
		}

	func apply_interaction(effects: Dictionary, context: Dictionary = {}) -> Dictionary:
		hits.append({"effects": effects.duplicate(true), "context": context.duplicate(true)})
		return effects

	func get_wand_aim_direction() -> Vector3:
		return aim_dir


func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		push_error("FAIL: " + msg)
		print("FAIL: ", msg)


func _approx(a: float, b: float, eps: float = 0.02) -> bool:
	return absf(a - b) <= eps


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_nozzle_orb_registration()
	_test_spray_multi_trigger_quarter_scale()
	_test_nova_multi_trigger_and_no_empty_fallback()
	_test_orb_external_internal_self_hit_and_triggers()
	_test_orb_extension_and_speed_damping()
	_test_free_pierce_on_trigger_hit_actor()

	print("test_multi_trigger_and_orb: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _test_nozzle_orb_registration() -> void:
	var spec := WandAssembly.get_module_spec("nozzle_orb")
	_check(not spec.is_empty(), "nozzle_orb is registered in WandAssembly.MODULE_SPECS")
	_check(String(spec.get("form", "")) == WandAssembly.FORM_ORB, "nozzle_orb maps to FORM_ORB")
	_check(WandAssembly.get_form_label(WandAssembly.FORM_ORB) == "驻留体", "FORM_ORB label is 驻留体")
	var def := ItemDatabase.get_item("nozzle_orb")
	_check(def != null and def.display_name == "驻留嘴", "nozzle_orb registered in ItemDatabase as 驻留嘴")
	var icon := PixelIcons.get_icon("nozzle_orb")
	_check(icon != null, "nozzle_orb has a pixel icon")


func _test_spray_multi_trigger_quarter_scale() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var caster := _MockActor.new(Vector3.ZERO, 2)
	holder.add_child(caster)
	var e1 := _MockActor.new(Vector3(0.0, 0.5, -2.2), 4)
	e1.add_to_group("enemies")
	holder.add_child(e1)
	var e2 := _MockActor.new(Vector3(0.6, 0.5, -3.0), 4)
	e2.add_to_group("enemies")
	holder.add_child(e2)

	var on_hit_events: Array[Dictionary] = []
	var on_expire_events: Array[Dictionary] = []
	var cb := func(mode: String, specs: Array, pos: Vector3, dir: Vector3, actor: Object):
		if mode == "on_hit":
			on_hit_events.append({"specs": specs, "pos": pos, "dir": dir, "actor": actor})
		elif mode == "on_expire":
			on_expire_events.append({"specs": specs, "pos": pos, "dir": dir, "actor": actor})

	var sample := {"bubble_water": 0.12}
	var child_spec := {"form": WandAssembly.FORM_BOLT, "power_scale": 1.0, "triggers": {"on_hit": [], "on_expire": []}}
	var spray := WandSpray.new()
	holder.add_child(spray)
	spray.launch(caster, sample, Vector3(0.0, 0.45, 0.0), Vector3.FORWARD, 5.0, false, {}, {
		"_trigger_depth": 0,
		"triggers": {"on_hit": [child_spec], "on_expire": [child_spec]},
		"_trigger_callback": cb,
	})

	_check(on_hit_events.size() == 2, "Spray tick 0 triggers on_hit once per hit enemy (got %d)" % on_hit_events.size())
	if not on_hit_events.is_empty():
		var scaled_spec: Dictionary = on_hit_events[0]["specs"][0]
		_check(_approx(float(scaled_spec.get("power_scale", 0.0)), 0.25, 0.001), "Spray on_hit scales child power_scale to 1/4")

	for _i in range(95):
		if is_instance_valid(spray) and not spray.is_queued_for_deletion():
			spray._physics_process(1.0 / 60.0)

	_check(on_hit_events.size() == 16, "Spray 8 ticks x 2 enemies triggers 16 on_hit events (got %d)" % on_hit_events.size())
	_check(on_expire_events.size() == 1, "Spray triggers on_expire once at end (got %d)" % on_expire_events.size())
	if not on_expire_events.is_empty():
		var exp_spec: Dictionary = on_expire_events[0]["specs"][0]
		_check(_approx(float(exp_spec.get("power_scale", 0.0)), 1.0, 0.001), "Spray on_expire keeps full 1.0 power_scale")

	root.remove_child(holder)
	holder.free()


func _test_nova_multi_trigger_and_no_empty_fallback() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var caster := _MockActor.new(Vector3.ZERO, 2)
	holder.add_child(caster)
	var e1 := _MockActor.new(Vector3(1.5, 0.5, 0.0), 4)
	e1.add_to_group("enemies")
	holder.add_child(e1)
	var e2 := _MockActor.new(Vector3(-1.8, 0.5, 0.4), 4)
	e2.add_to_group("enemies")
	holder.add_child(e2)
	var e3 := _MockActor.new(Vector3(0.0, 0.5, -2.1), 4)
	e3.add_to_group("enemies")
	holder.add_child(e3)

	var on_hit_actors: Array[Object] = []
	var on_expire_count := [0]
	var cb := func(mode: String, _specs: Array, _pos: Vector3, _dir: Vector3, actor: Object):
		if mode == "on_hit":
			on_hit_actors.append(actor)
		elif mode == "on_expire":
			on_expire_count[0] += 1

	var child_spec := {"form": WandAssembly.FORM_BOLT, "power_scale": 1.0, "triggers": {"on_hit": [], "on_expire": []}}
	var nova := WandNova.new()
	holder.add_child(nova)
	nova.launch(caster, {"bubble_water": 0.12}, Vector3(0.0, 0.45, 0.0), Vector3.FORWARD, 5.0, false, {}, {
		"triggers": {"on_hit": [child_spec], "on_expire": [child_spec]},
		"_trigger_callback": cb,
	})
	for _i in range(30):
		if is_instance_valid(nova) and not nova.is_queued_for_deletion():
			nova._physics_process(1.0 / 60.0)

	_check(on_hit_actors.size() == 3, "Nova triggers on_hit once per enemy hit (got %d)" % on_hit_actors.size())
	_check(on_expire_count[0] == 1, "Nova triggers on_expire once (got %d)" % on_expire_count[0])

	# Empty cast should trigger 0 on_hit and 1 on_expire
	e1.queue_free()
	e2.queue_free()
	e3.queue_free()
	e1.visible = false
	e2.visible = false
	e3.visible = false
	var empty_hits := [0]
	var empty_expires := [0]
	var empty_cb := func(mode: String, _specs: Array, _pos: Vector3, _dir: Vector3, _actor: Object):
		if mode == "on_hit":
			empty_hits[0] += 1
		elif mode == "on_expire":
			empty_expires[0] += 1
	var nova2 := WandNova.new()
	holder.add_child(nova2)
	nova2.launch(caster, {"bubble_water": 0.12}, Vector3(0.0, 0.45, 0.0), Vector3.FORWARD, 5.0, false, {}, {
		"triggers": {"on_hit": [child_spec], "on_expire": [child_spec]},
		"_trigger_callback": empty_cb,
	})
	for _i in range(30):
		if is_instance_valid(nova2) and not nova2.is_queued_for_deletion():
			nova2._physics_process(1.0 / 60.0)
	_check(empty_hits[0] == 0, "Nova empty cast does NOT fire fallback on_hit (got %d)" % empty_hits[0])
	_check(empty_expires[0] == 1, "Nova empty cast still fires on_expire once (got %d)" % empty_expires[0])

	root.remove_child(holder)
	holder.free()


func _test_orb_external_internal_self_hit_and_triggers() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var caster := _MockActor.new(Vector3(0.0, 0.0, 0.0), 2)
	holder.add_child(caster)
	var enemy := _MockActor.new(Vector3(0.0, 0.0, -2.0), 4)
	enemy.add_to_group("enemies")
	holder.add_child(enemy)

	var on_hit_events: Array[Dictionary] = []
	var on_expire_events: Array[Dictionary] = []
	var cb := func(mode: String, specs: Array, pos: Vector3, dir: Vector3, actor: Object):
		if mode == "on_hit":
			on_hit_events.append({"specs": specs, "pos": pos, "dir": dir, "actor": actor})
		elif mode == "on_expire":
			on_expire_events.append({"specs": specs, "pos": pos, "dir": dir, "actor": actor})

	var child_spec := {"form": WandAssembly.FORM_BOLT, "power_scale": 1.0, "triggers": {"on_hit": [], "on_expire": []}}
	var sample := {"bubble_water": 0.12}
	var full_dmg := float(WandBolt.cast_profile(sample, false, {}, {}).effects.get(InteractionResolver.DAMAGE_STRENGTH, 0.0))

	# External orb (depth 0): spawns ahead of caster (~2.0m along Vector3.FORWARD -> z = -2.0)
	var orb := WandOrb.new()
	holder.add_child(orb)
	orb.launch(caster, sample, Vector3(0.0, 0.45, 0.0), Vector3.FORWARD, 5.0, false, {}, {
		"_trigger_depth": 0,
		"triggers": {"on_hit": [child_spec], "on_expire": [child_spec]},
		"_trigger_callback": cb,
	})

	_check(orb.global_position.distance_to(Vector3(0.0, 0.45, -2.0)) < 0.05, "External WandOrb spawns 2.0m ahead of stationary caster (pos=%s)" % str(orb.global_position))
	_check(caster.hits.is_empty(), "Stationary caster is NOT damaged by external WandOrb on spawn")
	_check(enemy.hits.size() == 1, "Enemy standing at orb position takes immediate tick 0 hit")
	if not enemy.hits.is_empty():
		var tick_dmg := float(enemy.hits[0].effects.get(InteractionResolver.DAMAGE_STRENGTH, 0.0))
		_check(_approx(tick_dmg, full_dmg * 0.25, 0.02), "WandOrb tick damage is 1/4 of full damage (got %.3f vs %.3f)" % [tick_dmg, full_dmg * 0.25])
	_check(on_hit_events.size() == 1 and on_hit_events[0]["actor"] == enemy, "WandOrb tick 0 triggers on_hit for enemy")
	if not on_hit_events.is_empty():
		var sc: Dictionary = on_hit_events[0]["specs"][0]
		_check(_approx(float(sc.get("power_scale", 0.0)), 0.25, 0.001), "WandOrb on_hit child power_scale is 0.25")

	# Now caster walks into the orb!
	caster.position = Vector3(0.0, 0.0, -1.8)
	orb._physics_process(0.21)
	_check(caster.hits.size() == 1, "Caster walking into own WandOrb takes tick damage")
	var caster_triggered := false
	for ev in on_hit_events:
		if ev["actor"] == caster:
			caster_triggered = true
	_check(caster_triggered, "Caster walking into own WandOrb also triggers coupler on_hit")
	_check(enemy.hits.size() == 2, "WandOrb persists after hitting enemy and continues ticking every 0.2s")

	# Advance to expiration (~3.0s total)
	for _i in range(20):
		if is_instance_valid(orb) and not orb.is_queued_for_deletion():
			orb._physics_process(0.16)
	_check(on_expire_events.size() == 1, "WandOrb fires on_expire once when lifetime ends (got %d)" % on_expire_events.size())

	# Internal orb (depth 1): spawns directly at trigger point with zero offset
	var internal_orb := WandOrb.new()
	holder.add_child(internal_orb)
	var trig_pos := Vector3(7.5, 0.45, -4.0)
	internal_orb.launch(caster, sample, trig_pos, Vector3.RIGHT, 5.0, false, {}, {
		"_trigger_depth": 1,
	})
	_check(internal_orb.global_position.distance_to(trig_pos) < 0.01, "Internal WandOrb (depth > 0) spawns at trigger point without offset")

	root.remove_child(holder)
	holder.free()


func _test_orb_extension_and_speed_damping() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var caster := _MockActor.new(Vector3.ZERO, 2)
	holder.add_child(caster)

	# Extension extends lifetime
	var orb_plain := WandOrb.new()
	holder.add_child(orb_plain)
	orb_plain.launch(caster, {"bubble_water": 0.12}, Vector3(0.0, 0.45, 0.0), Vector3.FORWARD, 5.0, false, {}, {"_trigger_depth": 1})

	var orb_ext := WandOrb.new()
	holder.add_child(orb_ext)
	orb_ext.launch(caster, {"bubble_water": 0.06, "extension_juice": 0.06}, Vector3(5.0, 0.45, 0.0), Vector3.FORWARD, 5.0, false, {}, {"_trigger_depth": 1})
	_check(orb_ext._lifetime > orb_plain._lifetime + 0.5, "Extension increases WandOrb lifetime (%.2fs vs %.2fs)" % [orb_ext._lifetime, orb_plain._lifetime])

	# Default orb has zero velocity; speed-mod orb moves then damps to stop
	_check(orb_plain._velocity.length() < 0.001, "Default WandOrb has zero initial velocity")
	var start_plain := orb_plain.global_position
	orb_plain._physics_process(0.25)
	_check(orb_plain.global_position.distance_to(start_plain) < 0.001, "Default WandOrb stays stationary")

	var orb_fast := WandOrb.new()
	holder.add_child(orb_fast)
	orb_fast.launch(caster, {"bubble_water": 0.12}, Vector3(10.0, 0.45, 0.0), Vector3.FORWARD, 5.0, false, {}, {
		"_trigger_depth": 1,
		"kinematics": {"speed_mult": 1.35},
	})
	var v0 := orb_fast._velocity.length()
	_check(v0 > 3.0, "Speed module gives WandOrb initial velocity (got %.2f)" % v0)
	var pos0 := orb_fast.global_position
	for _i in range(60):
		orb_fast._physics_process(1.0 / 60.0)
	var moved := orb_fast.global_position.distance_to(pos0)
	var v1 := orb_fast._velocity.length()
	_check(moved > 0.8 and v1 < v0 * 0.1, "Speed-boosted WandOrb glides forward (%.2fm) and damps nearly to stop (v1=%.2f)" % [moved, v1])

	root.remove_child(holder)
	holder.free()


func _test_free_pierce_on_trigger_hit_actor() -> void:
	var holder := Node3D.new()
	root.add_child(holder)

	var caster := _MockActor.new(Vector3(0.0, 0.0, 5.0), 2)
	holder.add_child(caster)
	var enemy_a := _MockActor.new(Vector3(0.0, 0.0, 0.0), 4)
	enemy_a.add_to_group("enemies")
	holder.add_child(enemy_a)
	var enemy_b := _MockActor.new(Vector3(0.0, 0.0, -2.0), 4)
	enemy_b.add_to_group("enemies")
	holder.add_child(enemy_b)

	# WandBolt with 0 pierce and _trigger_hit_actor = enemy_a should hit enemy_a WITHOUT destroying itself,
	# then continue and hit + destroy itself on enemy_b.
	var bolt := WandBolt.new()
	holder.add_child(bolt)
	bolt.launch(caster, {"bubble_water": 0.12}, Vector3(0.0, 0.45, 0.0), Vector3.FORWARD, 10.0, false, {}, {
		"_trigger_hit_actor": enemy_a,
	})
	bolt._physics_process(0.04)
	_check(enemy_a.hits.size() == 1, "Child WandBolt damages trigger hit_actor enemy_a")
	_check(not bolt.is_queued_for_deletion(), "Child WandBolt is NOT destroyed by trigger hit_actor enemy_a (free pierce)")

	for _i in range(15):
		if is_instance_valid(bolt) and not bolt.is_queued_for_deletion():
			bolt._physics_process(0.04)
	_check(enemy_b.hits.size() == 1, "Child WandBolt continues past enemy_a and hits enemy_b")
	_check(bolt.is_queued_for_deletion(), "Child WandBolt is destroyed normally upon hitting enemy_b")

	# WandLob with _trigger_hit_actor = enemy_a should damage enemy_a WITHOUT detonating, then fly on to enemy_b.
	enemy_a.hits.clear()
	enemy_b.hits.clear()
	var lob := WandLob.new()
	holder.add_child(lob)
	lob.launch(caster, {"bubble_water": 0.12}, Vector3(0.0, 0.45, 0.0), Vector3.FORWARD, 10.0, false, {}, {
		"_trigger_hit_actor": enemy_a,
	})
	lob._physics_process(0.04)
	_check(enemy_a.hits.size() == 1, "Child WandLob damages trigger hit_actor enemy_a")
	_check(not lob.is_queued_for_deletion(), "Child WandLob is NOT destroyed by trigger hit_actor enemy_a (free pierce)")

	root.remove_child(holder)
	holder.free()
