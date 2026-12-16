extends SceneTree

const WorldParticles := preload("res://scripts/visual/world_particles.gd")
const DayNightControllerScript := preload("res://scripts/core/day_night_controller.gd")

var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	if not ok:
		failures += 1


func run() -> void:
	var dnc := DayNightControllerScript.new()
	dnc.name = "DayNightController"
	root.add_child(dnc)

	var fx := WorldParticles.new()
	var anchor := Node3D.new()
	anchor.add_to_group("player")
	anchor.position = Vector3.ZERO
	root.add_child(anchor)
	root.add_child(fx)

	# 1. Verify old ring ripple system is completely removed
	check(not fx.has_method("_update_ambient_ripples"), "Old _update_ambient_ripples method is removed")
	check(fx.get("_ripple_mesh") == null and fx.get("_ripples") == null, "Old _ripple_mesh and _ripples state are removed")
	var src := (WorldParticles as Script).source_code
	check(not src.contains("RIPPLE_SHADER_CODE") and not src.contains("MAX_AMBIENT_RIPPLES"), "Old ripple shader and constant are removed")

	# 2. Verify Night Firefly Fluorescence (mid-air additive halo, no ground-washing OmniLight3D pool) vs Daytime
	check(fx.get("_firefly_light_pool") == null and not src.contains("MAX_FIREFLY_LIGHTS"),
		"Fireflies do not spawn ground-washing OmniLight3D pool")
	check(WorldParticles.SPORE_SHADER_CODE.contains("blend_add") and WorldParticles.SPORE_SHADER_CODE.contains("global uniform float world_daylight"),
		"SPORE_SHADER_CODE uses blend_add and global uniform float world_daylight")
	var sl_src := FileAccess.get_file_as_string("res://shaders/stylized_light.gdshaderinc")
	check(sl_src.contains("void sl_point_light") and not sl_src.contains("max(albedo, vec3(0.14))"),
		"stylized_light.gdshaderinc uses albedo-preserving sl_point_light")

	fx.setup(null, func(_x: float, _z: float) -> float: return 0.0, 0.0, func(_x: float, _z: float) -> float: return 0.0)

	# Nighttime (midnight = 0.0h -> daylight = 0.0)
	dnc.set_time_hours(0.0)
	for _i in 60:
		fx._process(0.05)

	check(fx._spores.size() > 0 and fx._spore_mesh.visible_instance_count == fx._spores.size(),
		"Nighttime spawns ambient fireflies (%d active)" % fx._spores.size())

	var max_glow := 0.0
	var night_scale_sum := 0.0
	for s: Dictionary in fx._spores:
		max_glow = maxf(max_glow, float(s.get("glow", 0.0)))
		night_scale_sum += float(s.get("scale", 0.0))
	var night_avg_scale := night_scale_sum / float(fx._spores.size())
	check(max_glow > 0.3, "Nighttime fireflies compute fluorescence glow_boost (max=%.2f)" % max_glow)

	# Daytime (noon = 12.0h -> daylight = 1.0)
	dnc.set_time_hours(12.0)
	fx._process(0.05)

	var day_max_glow := 0.0
	var day_scale_sum := 0.0
	for s: Dictionary in fx._spores:
		day_max_glow = maxf(day_max_glow, float(s.get("glow", 0.0)))
		day_scale_sum += float(s.get("scale", 0.0))
	var day_avg_scale := day_scale_sum / float(fx._spores.size())
	check(is_zero_approx(day_max_glow), "Daytime spores have zero firefly glow_boost")
	check(night_avg_scale > day_avg_scale * 1.5,
		"Nighttime firefly halo expands around core in mid-air (night=%.3f > day=%.3f)" % [night_avg_scale, day_avg_scale])

	# 3. Verify water_quench_smoke() dark smoke behavior and sleep cleanup
	var smoke_fx := WorldParticles.new()
	root.add_child(smoke_fx)
	check(not smoke_fx.is_processing(), "Idle WorldParticles without ambient enabled starts sleeping")

	smoke_fx.water_quench_smoke(Vector3(2.0, 0.0, -3.0), 1.2)
	check(smoke_fx.is_processing() and smoke_fx._quench_smokes.size() > 0,
		"water_quench_smoke() spawns dark smoke puffs and wakes _process()")

	smoke_fx._process(0.05)
	var early_count := smoke_fx._quench_smoke_mesh.visible_instance_count
	check(early_count == smoke_fx._quench_smokes.size() and early_count >= 5,
		"Quench smoke MultiMesh renders all spawned puffs (%d)" % early_count)

	var early_y_sum := 0.0
	var early_scale_sum := 0.0
	var all_dark := true
	for q: Dictionary in smoke_fx._quench_smokes:
		early_y_sum += (q.pos as Vector3).y
		early_scale_sum += float(q.get("scale", 0.0))
		var col: Color = q.get("tint", Color.WHITE)
		if col.r > 0.05 or col.g > 0.05 or col.b > 0.05:
			all_dark = false
	var early_avg_y := early_y_sum / float(early_count)
	var early_avg_scale := early_scale_sum / float(early_count)
	check(all_dark, "Quench smoke particles have dark charcoal-black color")

	# Advance 0.55s and confirm puffs rise and expand
	for _i in 11:
		smoke_fx._process(0.05)
	var mid_count := smoke_fx._quench_smoke_mesh.visible_instance_count
	check(mid_count > 0, "Quench smoke puffs persist mid-lifetime (%d)" % mid_count)
	var mid_y_sum := 0.0
	var mid_scale_sum := 0.0
	for q: Dictionary in smoke_fx._quench_smokes:
		mid_y_sum += (q.pos as Vector3).y
		mid_scale_sum += float(q.get("scale", 0.0))
	var mid_avg_y := mid_y_sum / float(mid_count)
	var mid_avg_scale := mid_scale_sum / float(mid_count)
	check(mid_avg_y > early_avg_y + 0.35,
		"Quench smoke puffs rise upward (early=%.2f -> mid=%.2f)" % [early_avg_y, mid_avg_y])
	check(mid_avg_scale > early_avg_scale * 1.25,
		"Quench smoke puffs expand as they billow (early=%.2f -> mid=%.2f)" % [early_avg_scale, mid_avg_scale])

	# Advance past max lifetime (1.65s) and confirm cleanup & sleep
	for _i in 40:
		smoke_fx._process(0.05)
	check(smoke_fx._quench_smokes.is_empty() and smoke_fx._quench_smoke_mesh.visible_instance_count == 0 and not smoke_fx.is_processing(),
		"Quench smoke cleans up to 0 instances and puts _process() back to sleep")

	# Clean up
	fx.free()
	smoke_fx.free()
	anchor.free()
	dnc.free()

	if failures > 0:
		print("FAILED: %d check(s) failed" % failures)
		quit(1)
	else:
		print("ALL CHECKS PASSED")
		quit(0)
