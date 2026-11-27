class_name ShakeFX
extends RefCounted

# ==============================================================================
# Reusable 2D Shake FX Engine
# - Supports stacked transient impulses (intensity, duration, frequency, decay,
#   optional directional bias) AND named continuous channels (e.g. collapse edge
#   rumble) with deterministic multi-frequency organic oscillation.
# - Frame-rate independent, zero scene-tree dependencies, zero allocations per
#   idle frame.
# ==============================================================================

var _clock: float = 0.0
var _phase_counter: int = 0
var _impulses: Array[Dictionary] = []
var _continuous: Dictionary = {} # channel_name -> { intensity, frequency, phase }

func add_impulse(
	intensity: float,
	duration: float,
	frequency: float = 24.0,
	decay_power: float = 1.8,
	dir_bias: Vector2 = Vector2.ZERO
) -> void:
	if intensity <= 0.0001 or duration <= 0.0001:
		return
	_phase_counter += 1
	var phase := fmod(float(_phase_counter) * 1.6180339 * TAU, TAU)
	var bias := dir_bias.normalized() if dir_bias.length_squared() > 0.0001 else Vector2.ZERO
	_impulses.append({
		"intensity": intensity,
		"duration": duration,
		"elapsed": 0.0,
		"frequency": maxf(frequency, 1.0),
		"decay_power": maxf(decay_power, 0.25),
		"dir_bias": bias,
		"phase": phase,
	})

func set_continuous(channel: String, intensity: float, frequency: float = 20.0) -> void:
	if intensity <= 0.0001:
		_continuous.erase(channel)
		return
	if _continuous.has(channel):
		var entry: Dictionary = _continuous[channel]
		entry["intensity"] = intensity
		entry["frequency"] = maxf(frequency, 1.0)
	else:
		_phase_counter += 1
		var phase := fmod(float(_phase_counter) * 2.3999632, TAU)
		_continuous[channel] = {
			"intensity": intensity,
			"frequency": maxf(frequency, 1.0),
			"phase": phase,
		}

func clear_continuous(channel: String) -> void:
	_continuous.erase(channel)

func clear_all() -> void:
	_impulses.clear()
	_continuous.clear()

func is_active() -> bool:
	return not _impulses.is_empty() or not _continuous.is_empty()

func get_total_intensity() -> float:
	var total := 0.0
	for imp in _impulses:
		var dur := maxf(float(imp["duration"]), 0.0001)
		var rem := clampf(1.0 - float(imp["elapsed"]) / dur, 0.0, 1.0)
		total += float(imp["intensity"]) * pow(rem, float(imp["decay_power"]))
	for ch in _continuous.values():
		total += float(ch["intensity"])
	return total

func update(delta: float) -> Vector2:
	var dt := maxf(delta, 0.0)
	_clock += dt
	if _impulses.is_empty() and _continuous.is_empty():
		return Vector2.ZERO

	var out := Vector2.ZERO

	# Evaluate & prune transient impulses
	var keep: Array[Dictionary] = []
	for imp in _impulses:
		var elapsed := float(imp["elapsed"]) + dt
		var dur := maxf(float(imp["duration"]), 0.0001)
		if elapsed >= dur:
			continue
		imp["elapsed"] = elapsed
		var rem := clampf(1.0 - elapsed / dur, 0.0, 1.0)
		var amp := float(imp["intensity"]) * pow(rem, float(imp["decay_power"]))
		var freq := float(imp["frequency"])
		var ph := float(imp["phase"])
		var osc := _eval_organic_wave(elapsed, freq, ph)
		var bias: Vector2 = imp["dir_bias"]
		if bias.length_squared() > 0.0001:
			# Combine directional kick (smoothly decaying) with orthogonal rattle
			var ortho := Vector2(-bias.y, bias.x)
			out += bias * (amp * (0.55 + 0.45 * osc.x)) + ortho * (amp * 0.55 * osc.y)
		else:
			out += osc * amp
		keep.append(imp)
	_impulses = keep

	# Evaluate named continuous channels
	for ch in _continuous.values():
		var amp := float(ch["intensity"])
		if amp <= 0.0001:
			continue
		var freq := float(ch["frequency"])
		var ph := float(ch["phase"])
		out += _eval_organic_wave(_clock, freq, ph) * amp

	return out

static func _eval_organic_wave(t: float, freq: float, phase: float) -> Vector2:
	var wx := t * freq * TAU
	var wy := t * freq * 1.13 * TAU
	var ox := sin(wx + phase) * 0.65 + sin(wx * 1.73 + phase * 2.13) * 0.35
	var oy := cos(wy + phase * 1.37) * 0.65 + sin(wy * 1.61 + phase * 0.71) * 0.35
	return Vector2(ox, oy)
