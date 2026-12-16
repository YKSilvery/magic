extends SceneTree

const PondWakeScript := preload("res://scripts/world/pond_wake.gd")
const PondSurfaceShader := preload("res://shaders/pond_surface.gdshader")

class FakePondWorld extends WorldController:
	func get_water_depth_at(world_pos: Vector3) -> float:
		return 2.0 if absf(world_pos.x) < 10.0 and absf(world_pos.z) < 10.0 else 0.0

var _failures := 0

func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  [PASS] ", msg)
	else:
		print("  [FAIL] ", msg)
		_failures += 1

func _initialize() -> void:
	call_deferred("_run")

func _make_wake(depth_fn: Callable, with_material: bool = true) -> Node3D:
	var wake: Node3D = PondWakeScript.new()
	wake.surface_level = WorldController.WATER_LEVEL
	wake.depth_at = depth_fn
	if with_material:
		var mat := ShaderMaterial.new()
		mat.shader = PondSurfaceShader
		wake.material = mat
	return wake

func _run() -> void:
	print("=== Water Wave-Equation Ripple Tests ===")
	var stage := Node3D.new()
	root.add_child(stage)

	# 1. Group membership, splash spawning, interior patch reuse, and dry-land ignore
	var open_depth := func(_x: float, _z: float) -> float: return 2.0
	var wake := _make_wake(open_depth)
	stage.add_child(wake, false, Node.INTERNAL_MODE_BACK)
	_check(wake.is_in_group("pond_wake"), "PondWake registers in group 'pond_wake' even as internal child")
	_check(wake.get_active_patch_count() == 0, "Starts with 0 active wave patches")

	call_group("pond_wake", "add_splash", Vector3(0.0, WorldController.WATER_LEVEL, 0.0), 0.95, 0.45)
	_check(wake.get_active_patch_count() == 1, "add_splash via group call spawns 1 WavePatch")
	_check(int(wake.material.get_shader_parameter("wave_active_count")) == 1, "Shader wave_active_count updated to 1")

	# Nearby splash should reuse the existing patch
	wake.add_splash(Vector3(1.0, WorldController.WATER_LEVEL, 0.5), 0.5, 0.4)
	_check(wake.get_active_patch_count() == 1, "Nearby splash reuses existing WavePatch")

	# Dry-land wake should not spawn a patch
	var dry_wake := _make_wake(func(_x: float, _z: float) -> float: return 0.0, false)
	stage.add_child(dry_wake)
	dry_wake.add_splash(Vector3(0.0, WorldController.WATER_LEVEL, 0.0), 0.9, 0.45)
	_check(dry_wake.get_active_patch_count() == 0, "Splash on dry land spawns 0 patches")
	dry_wake.free()

	# 2. 2D wave-equation outward propagation & radial symmetry
	wake.free()
	var prop_wake := _make_wake(open_depth)
	stage.add_child(prop_wake)
	prop_wake.add_splash(Vector3(0.0, WorldController.WATER_LEVEL, 0.0), 1.0, 0.45)
	var h_far_initial: float = prop_wake.get_wave_height_at(Vector3(2.0, 0.0, 0.0))
	_check(absf(h_far_initial) < 0.001, "Initial height at r=2.0m is ~0 (%.5f)" % h_far_initial)

	var max_far_amp := 0.0
	var sym_err_at_peak := 0.0
	for _i in range(80):
		prop_wake._physics_process(1.0 / 60.0)
		var hx_pos: float = prop_wake.get_wave_height_at(Vector3(2.0, 0.0, 0.0))
		var hx_neg: float = prop_wake.get_wave_height_at(Vector3(-2.0, 0.0, 0.0))
		var hz_pos: float = prop_wake.get_wave_height_at(Vector3(0.0, 0.0, 2.0))
		if absf(hx_pos) > max_far_amp:
			max_far_amp = absf(hx_pos)
			sym_err_at_peak = maxf(absf(hx_pos - hx_neg), absf(hx_pos - hz_pos))
	_check(max_far_amp > 0.035, "Wave propagates outward to r=2.0m (peak amp=%.4f)" % max_far_amp)
	_check(sym_err_at_peak < 0.01, "Wave propagation is radially symmetric (max diff=%.5f)" % sym_err_at_peak)
	prop_wake.free()

	# 3. Shore boundary reflection (Neumann reflective boundary vs open water)
	var wall_x := 1.6
	var walled_depth := func(x: float, _z: float) -> float: return 2.0 if x < wall_x else 0.0
	var wake_open := _make_wake(open_depth, false)
	var wake_wall := _make_wake(walled_depth, false)
	stage.add_child(wake_open)
	stage.add_child(wake_wall)
	wake_open.add_splash(Vector3(0.0, WorldController.WATER_LEVEL, 0.0), 1.0, 0.45)
	wake_wall.add_splash(Vector3(0.0, WorldController.WATER_LEVEL, 0.0), 1.0, 0.45)

	var probe := Vector3(0.8, 0.0, 0.0)
	var max_reflect_diff := 0.0
	var max_land_amp := 0.0
	for step_i in range(90): # 1.5s at 60Hz
		wake_open._physics_process(1.0 / 60.0)
		wake_wall._physics_process(1.0 / 60.0)
		var t := float(step_i + 1) / 60.0
		max_land_amp = maxf(max_land_amp, absf(wake_wall.get_wave_height_at(Vector3(wall_x + 0.3, 0.0, 0.0))))
		if t >= 0.65 and t <= 1.35:
			var ho: float = wake_open.get_wave_height_at(probe)
			var hw: float = wake_wall.get_wave_height_at(probe)
			max_reflect_diff = maxf(max_reflect_diff, absf(hw - ho))

	_check(max_reflect_diff > 0.03, "Wave reflects off shore boundary back into water (max |hw - ho|=%.4f)" % max_reflect_diff)
	_check(max_land_amp == 0.0, "Land cells beyond shore have zero wave height (%.5f)" % max_land_amp)
	wake_open.free()
	wake_wall.free()

	# 4. Alpha decay & automatic WavePatch release
	var decay_wake := _make_wake(open_depth)
	stage.add_child(decay_wake)
	decay_wake.add_splash(Vector3(0.0, WorldController.WATER_LEVEL, 0.0), 0.9, 0.45)
	var alpha_start: float = decay_wake._patches[0].alpha
	var alpha_mid := 1.0
	var alpha_late := 1.0
	for step_i in range(300): # 5.0s at 60Hz
		decay_wake._physics_process(1.0 / 60.0)
		if step_i == 160 and decay_wake.get_active_patch_count() > 0:
			alpha_mid = decay_wake._patches[0].alpha
		if step_i == 220 and decay_wake.get_active_patch_count() > 0:
			alpha_late = decay_wake._patches[0].alpha
	_check(alpha_start >= 0.99 and alpha_mid < alpha_start and alpha_late < alpha_mid,
		"Patch alpha decays smoothly over time (start=%.3f -> mid=%.3f -> late=%.3f)" % [alpha_start, alpha_mid, alpha_late])
	_check(decay_wake.get_active_patch_count() == 0, "WavePatch instance released after decay (active=%d)" % decay_wake.get_active_patch_count())
	_check(int(decay_wake.material.get_shader_parameter("wave_active_count")) == 0, "Shader wave_active_count reset to 0 after release")
	decay_wake.free()

	# 5. PhysicalItem water-entry triggers add_splash
	var world := FakePondWorld.new()
	world.add_to_group("world_controller")
	stage.add_child(world)
	var item_wake := _make_wake(open_depth)
	stage.add_child(item_wake)
	var pebble := PhysicalItem.new()
	stage.add_child(pebble)
	pebble.setup_from_instance(ItemInstance.new("mat_pebble", 1))
	pebble.position = Vector3(0.0, WorldController.WATER_LEVEL + 0.8, 0.0)
	var triggered := false
	for _i in range(60):
		await physics_frame
		if item_wake.get_active_patch_count() > 0:
			triggered = true
			break
	_check(triggered, "Dropped PhysicalItem entering water triggers PondWake ripple patch")

	stage.free()
	print("=== Summary: failures=%d ===" % _failures)
	quit(1 if _failures > 0 else 0)
