extends SceneTree

var _passed := 0
var _failed := 0

func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		push_error("FAIL: %s" % msg)
		print("FAIL: %s" % msg)

class MockCamera extends Node:
	var shake_calls: Array[Dictionary] = []
	var impact_calls: Array[Dictionary] = []
	var cleared_warp_base := false

	func set_continuous_shake_at(channel: String, source: Vector3, intensity: float, frequency: float = 22.0, reach: float = 34.0) -> void:
		shake_calls.append({
			"channel": channel,
			"source": source,
			"intensity": intensity,
			"frequency": frequency,
			"reach": reach,
		})

	func set_continuous_camera_shake(channel: String, intensity: float, _frequency: float = 22.0) -> void:
		if channel == "warp_base" and is_zero_approx(intensity):
			cleared_warp_base = true

	func shake_impact_at(source: Vector3, strength: float) -> void:
		impact_calls.append({"source": source, "strength": strength})

class MockParticles extends Node:
	var dust_calls: Array[Dictionary] = []
	var burst_calls: Array[Dictionary] = []
	var ember_calls: Array[Dictionary] = []

	func dust(at: Vector3, intensity: float, drift := Vector3.ZERO) -> void:
		dust_calls.append({"at": at, "intensity": intensity, "drift": drift})

	func landing_dust_burst(origin: Vector3, ring_radius: float, intensity: float = 1.0) -> void:
		burst_calls.append({"origin": origin, "ring_radius": ring_radius, "intensity": intensity})

	func ember_ash(at: Vector3, intensity: float, lift: float = 1.0) -> void:
		ember_calls.append({"at": at, "intensity": intensity, "lift": lift})

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var base := PersistentBase.new()
	var mock_cam := MockCamera.new()
	mock_cam.add_to_group("impact_camera")
	var mock_fx := MockParticles.new()
	mock_fx.add_to_group("world_particles")

	root.add_child(base)
	root.add_child(mock_cam)
	root.add_child(mock_fx)
	await process_frame

	var rest_roof_pos := base.roof_details_root.position if base.roof_details_root != null else Vector3.ZERO
	_check(not base.is_warp_countdown_fx_active(), "Warp countdown FX starts inactive")

	# Early phase (p = 0.15)
	base.set_warp_countdown_intensity(0.15, true)
	_check(base.is_warp_countdown_fx_active(), "Warp countdown FX activates")
	for i in 12:
		base._process(0.1)
	var early_shake := float(mock_cam.shake_calls[-1]["intensity"]) if not mock_cam.shake_calls.is_empty() else 0.0
	var early_freq := float(mock_cam.shake_calls[-1]["frequency"]) if not mock_cam.shake_calls.is_empty() else 0.0
	var early_dust_count := mock_fx.dust_calls.size()
	var early_dust_intensity := float(mock_fx.dust_calls[-1]["intensity"]) if early_dust_count > 0 else 0.0
	var early_burst_count := mock_fx.burst_calls.size()
	var early_burst_radius := float(mock_fx.burst_calls[-1]["ring_radius"]) if early_burst_count > 0 else 0.0
	var early_burst_intensity := float(mock_fx.burst_calls[-1]["intensity"]) if early_burst_count > 0 else 0.0

	_check(early_shake > 0.01, "Early countdown emits positional shake at base (got %.4f)" % early_shake)
	_check(early_dust_count > 0, "Early countdown emits perimeter dust (count=%d)" % early_dust_count)
	_check(early_burst_count > 0, "Early countdown emits dust ring burst (count=%d)" % early_burst_count)

	# Late phase (p = 0.90)
	mock_cam.shake_calls.clear()
	mock_cam.impact_calls.clear()
	mock_fx.dust_calls.clear()
	mock_fx.burst_calls.clear()
	mock_fx.ember_calls.clear()

	base.set_warp_countdown_intensity(0.90, true)
	for i in 12:
		base._process(0.1)
	var late_shake := float(mock_cam.shake_calls[-1]["intensity"]) if not mock_cam.shake_calls.is_empty() else 0.0
	var late_freq := float(mock_cam.shake_calls[-1]["frequency"]) if not mock_cam.shake_calls.is_empty() else 0.0
	var late_dust_count := mock_fx.dust_calls.size()
	var late_dust_intensity := float(mock_fx.dust_calls[-1]["intensity"]) if late_dust_count > 0 else 0.0
	var late_burst_count := mock_fx.burst_calls.size()
	var late_burst_radius := float(mock_fx.burst_calls[-1]["ring_radius"]) if late_burst_count > 0 else 0.0
	var late_burst_intensity := float(mock_fx.burst_calls[-1]["intensity"]) if late_burst_count > 0 else 0.0

	_check(late_shake > early_shake * 4.0, "Late shake is much stronger than early shake (%.4f vs %.4f)" % [late_shake, early_shake])
	_check(late_freq > early_freq, "Late shake frequency rises (%.1f vs %.1f)" % [late_freq, early_freq])
	_check(late_dust_count > early_dust_count, "Late countdown emits dust much more frequently (%d vs %d)" % [late_dust_count, early_dust_count])
	_check(late_dust_intensity > early_dust_intensity * 2.0, "Late dust plumes are much stronger (%.2f vs %.2f)" % [late_dust_intensity, early_dust_intensity])
	_check(late_burst_radius > early_burst_radius, "Late dust ring grows wider (%.2f vs %.2f)" % [late_burst_radius, early_burst_radius])
	_check(late_burst_intensity > early_burst_intensity * 2.0, "Late dust ring is much denser (%.2f vs %.2f)" % [late_burst_intensity, early_burst_intensity])
	_check(mock_fx.ember_calls.size() > 0, "Late countdown emits ember ash sparks")
	_check(mock_cam.impact_calls.size() > 0, "Late countdown triggers seismic thump pulses")

	# Positional attenuation check on real CameraRig
	var rig := CameraRig.new()
	var dummy_target := Node3D.new()
	root.add_child(rig)
	root.add_child(dummy_target)
	rig.target = dummy_target
	dummy_target.global_position = base.global_position + Vector3(1.5, 0.0, 0.0)
	rig.set_continuous_shake_at("warp_base", base.global_position, 0.24, 30.0, 36.0)
	var near_amp := float(rig._shake_fx.call("get_continuous_intensity", "warp_base")) if rig._shake_fx.has_method("get_continuous_intensity") else float(rig._shake_fx._continuous["warp_base"]["intensity"])
	dummy_target.global_position = base.global_position + Vector3(24.0, 0.0, 0.0)
	rig.set_continuous_shake_at("warp_base", base.global_position, 0.24, 30.0, 36.0)
	var far_amp := float(rig._shake_fx._continuous["warp_base"]["intensity"])
	dummy_target.global_position = base.global_position + Vector3(45.0, 0.0, 0.0)
	rig.set_continuous_shake_at("warp_base", base.global_position, 0.24, 30.0, 36.0)
	var cont: Dictionary = rig._shake_fx._continuous
	var out_of_range: bool = cont.has("warp_base") and float((cont["warp_base"] as Dictionary).get("intensity", 0.0)) > 0.0001
	_check(near_amp > far_amp and far_amp > 0.0, "Positional vibration attenuates with distance (near=%.4f, far=%.4f)" % [near_amp, far_amp])
	_check(not out_of_range, "Positional vibration fades to zero beyond reach")

	# Reset cleanly stops everything and restores roof details
	base.reset_warp_countdown_fx()
	_check(not base.is_warp_countdown_fx_active(), "reset_warp_countdown_fx deactivates FX")
	_check(mock_cam.cleared_warp_base, "reset_warp_countdown_fx clears warp_base continuous shake")
	if base.roof_details_root != null:
		_check(base.roof_details_root.position.is_equal_approx(rest_roof_pos), "reset_warp_countdown_fx restores roof_details_root position")

	base.queue_free()
	mock_cam.queue_free()
	mock_fx.queue_free()
	rig.queue_free()
	dummy_target.queue_free()
	await process_frame

	print("Warp countdown FX tests: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
