class_name DayNightController
extends Node

# ==============================================================================
# Smooth 24-Hour Day-Night Cycle Controller
# - 1 real minute = 1 game hour (24 real minutes = 1 full 24h cycle)
# - Independent from SimulationClock.world_time / sim_time
# - Drives DirectionalLight3D, WorldEnvironment, and global shader uniforms
# ==============================================================================

const HOURS_PER_DAY := 24.0
const SECONDS_PER_GAME_HOUR := 60.0
const START_TIME_HOURS := 8.5
const MIN_TIME_SCALE := 0.0
const MAX_TIME_SCALE := 600.0
# Optional angle quantization step (0.0 = smooth continuous sun motion).
# Pixel shadow stability is achieved via single-cascade SHADOW_ORTHOGONAL
# (4096 shadow map + PCF) and anti-shimmer smoothstep on ATTENUATION.
const SUN_ANGLE_QUANTIZE_DEG := 0.0

const INDOOR_SHADOW_DARK := Color(0.25, 0.36, 0.52, 1.0)
const INDOOR_SHADOW_LIGHT := Color(0.48, 0.62, 0.80, 1.0)
const DEFAULT_SUN_DIR := Vector3(-0.48, 0.56, 0.67)

const KEYFRAMES: Array[Dictionary] = [
	{
		"hour": 0.0,
		"sun_pitch": -42.0,
		"sun_yaw": 135.0,
		"sun_color": Color(0.54, 0.72, 1.0),
		"sun_energy": 0.56,
		"env_tint": Color(0.36, 0.48, 0.74),
		"daylight": 0.0,
		"shadow_dark": Color(0.08, 0.14, 0.28),
		"shadow_light": Color(0.18, 0.28, 0.48),
		"sky_color": Color(0.06, 0.11, 0.22),
		"ambient_energy": 0.24,
	},
	{
		"hour": 4.5,
		"sun_pitch": -30.0,
		"sun_yaw": -145.0,
		"sun_color": Color(0.68, 0.70, 0.96),
		"sun_energy": 0.60,
		"env_tint": Color(0.48, 0.52, 0.76),
		"daylight": 0.08,
		"shadow_dark": Color(0.12, 0.16, 0.34),
		"shadow_light": Color(0.26, 0.32, 0.54),
		"sky_color": Color(0.18, 0.22, 0.40),
		"ambient_energy": 0.28,
	},
	{
		"hour": 5.75,
		"sun_pitch": -18.0,
		"sun_yaw": -112.0,
		"sun_color": Color(1.0, 0.76, 0.64),
		"sun_energy": 0.86,
		"env_tint": Color(0.94, 0.80, 0.80),
		"daylight": 0.48,
		"shadow_dark": Color(0.24, 0.26, 0.48),
		"shadow_light": Color(0.46, 0.48, 0.72),
		"sky_color": Color(0.64, 0.54, 0.68),
		"ambient_energy": 0.40,
	},
	{
		"hour": 7.25,
		"sun_pitch": -26.0,
		"sun_yaw": -84.0,
		"sun_color": Color(1.0, 0.91, 0.78),
		"sun_energy": 0.95,
		"env_tint": Color(0.98, 0.94, 0.88),
		"daylight": 0.84,
		"shadow_dark": Color(0.28, 0.48, 0.74),
		"shadow_light": Color(0.50, 0.74, 0.92),
		"sky_color": Color(0.46, 0.64, 0.80),
		"ambient_energy": 0.44,
	},
	{
		"hour": 9.0,
		"sun_pitch": -34.0,
		"sun_yaw": -60.0,
		"sun_color": Color(1.0, 0.97, 0.90),
		"sun_energy": 1.0,
		"env_tint": Color(1.0, 1.0, 1.0),
		"daylight": 1.0,
		"shadow_dark": Color(0.30, 0.56, 0.80),
		"shadow_light": Color(0.52, 0.80, 0.95),
		"sky_color": Color(0.38, 0.64, 0.78),
		"ambient_energy": 0.45,
	},
	{
		"hour": 12.0,
		"sun_pitch": -46.0,
		"sun_yaw": -30.0,
		"sun_color": Color(1.0, 0.97, 0.90),
		"sun_energy": 1.0,
		"env_tint": Color(1.0, 1.0, 1.0),
		"daylight": 1.0,
		"shadow_dark": Color(0.30, 0.56, 0.80),
		"shadow_light": Color(0.52, 0.80, 0.95),
		"sky_color": Color(0.38, 0.64, 0.78),
		"ambient_energy": 0.45,
	},
	{
		"hour": 15.0,
		"sun_pitch": -34.0,
		"sun_yaw": 12.0,
		"sun_color": Color(1.0, 0.97, 0.90),
		"sun_energy": 1.0,
		"env_tint": Color(1.0, 1.0, 1.0),
		"daylight": 1.0,
		"shadow_dark": Color(0.30, 0.56, 0.80),
		"shadow_light": Color(0.52, 0.80, 0.95),
		"sky_color": Color(0.38, 0.64, 0.78),
		"ambient_energy": 0.45,
	},
	{
		"hour": 17.25,
		"sun_pitch": -22.0,
		"sun_yaw": 46.0,
		"sun_color": Color(1.0, 0.74, 0.44),
		"sun_energy": 0.92,
		"env_tint": Color(1.0, 0.84, 0.66),
		"daylight": 0.74,
		"shadow_dark": Color(0.28, 0.24, 0.46),
		"shadow_light": Color(0.56, 0.42, 0.58),
		"sky_color": Color(0.64, 0.46, 0.44),
		"ambient_energy": 0.42,
	},
	{
		"hour": 18.5,
		"sun_pitch": -15.0,
		"sun_yaw": 68.0,
		"sun_color": Color(1.0, 0.54, 0.32),
		"sun_energy": 0.80,
		"env_tint": Color(0.92, 0.64, 0.50),
		"daylight": 0.38,
		"shadow_dark": Color(0.20, 0.16, 0.38),
		"shadow_light": Color(0.42, 0.30, 0.52),
		"sky_color": Color(0.50, 0.32, 0.46),
		"ambient_energy": 0.34,
	},
	{
		"hour": 19.75,
		"sun_pitch": -28.0,
		"sun_yaw": 98.0,
		"sun_color": Color(0.62, 0.70, 0.95),
		"sun_energy": 0.62,
		"env_tint": Color(0.50, 0.58, 0.80),
		"daylight": 0.10,
		"shadow_dark": Color(0.11, 0.17, 0.32),
		"shadow_light": Color(0.24, 0.34, 0.52),
		"sky_color": Color(0.12, 0.18, 0.34),
		"ambient_energy": 0.26,
	},
	{
		"hour": 21.5,
		"sun_pitch": -38.0,
		"sun_yaw": 122.0,
		"sun_color": Color(0.55, 0.73, 1.0),
		"sun_energy": 0.58,
		"env_tint": Color(0.38, 0.50, 0.76),
		"daylight": 0.0,
		"shadow_dark": Color(0.08, 0.15, 0.29),
		"shadow_light": Color(0.19, 0.30, 0.49),
		"sky_color": Color(0.07, 0.12, 0.24),
		"ambient_energy": 0.24,
	},
]

const TIME_PRESETS := {
	"midnight": 0.0,
	"深夜": 0.0,
	"predawn": 4.5,
	"pre_dawn": 4.5,
	"拂晓": 4.5,
	"dawn": 5.75,
	"sunrise": 5.75,
	"黎明": 5.75,
	"morning": 7.25,
	"清晨": 7.25,
	"forenoon": 9.0,
	"上午": 9.0,
	"noon": 12.0,
	"midday": 12.0,
	"day": 12.0,
	"正午": 12.0,
	"白天": 12.0,
	"afternoon": 15.0,
	"午后": 15.0,
	"下午": 15.0,
	"golden": 17.25,
	"golden_hour": 17.25,
	"落日": 17.25,
	"dusk": 18.5,
	"sunset": 18.5,
	"黄昏": 18.5,
	"twilight": 19.75,
	"blue_hour": 19.75,
	"暮色": 19.75,
	"night": 21.5,
	"夜晚": 21.5,
}

signal time_of_day_changed(hours: float, phase_name: String)
signal time_controls_changed()

static var current_daylight: float = 1.0

var time_of_day_hours: float = START_TIME_HOURS
var time_scale: float = 1.0
var paused: bool = false
var is_world_b: bool = false
var sun_angle_step_deg: float = SUN_ANGLE_QUANTIZE_DEG

var _sun_light: DirectionalLight3D = null
var _world_env: WorldEnvironment = null
var _last_applied_sun_rot := Vector3(INF, INF, INF)


func setup(p_sun: DirectionalLight3D, p_env: WorldEnvironment) -> void:
	_sun_light = p_sun
	_world_env = p_env
	_last_applied_sun_rot = Vector3(INF, INF, INF)
	if _sun_light != null and is_instance_valid(_sun_light):
		_sun_light.shadow_enabled = true
		_sun_light.shadow_bias = 0.02
		_sun_light.shadow_normal_bias = 0.35
		_sun_light.shadow_blur = 1.2
		_sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL


func set_world_context(p_is_world_b: bool) -> void:
	is_world_b = p_is_world_b


func reset_for_new_run() -> void:
	time_of_day_hours = START_TIME_HOURS
	time_scale = 1.0
	paused = false


func apply_time_state(hours: float, scale: float, is_paused: bool) -> void:
	time_of_day_hours = fposmod(hours, HOURS_PER_DAY)
	time_scale = scale
	paused = is_paused
	apply_current_lighting()
	time_of_day_changed.emit(time_of_day_hours, get_phase_name(time_of_day_hours))


func tick(delta: float, is_outdoor_running: bool) -> void:
	if not is_outdoor_running or paused or time_scale <= 0.0 or delta <= 0.0:
		return
	var delta_hours := (delta * time_scale) / SECONDS_PER_GAME_HOUR
	time_of_day_hours = fposmod(time_of_day_hours + delta_hours, HOURS_PER_DAY)
	apply_current_lighting()
	time_of_day_changed.emit(time_of_day_hours, get_phase_name(time_of_day_hours))


func set_time_hours(hours: float) -> void:
	apply_time_state(hours, time_scale, paused)
	time_controls_changed.emit()


func add_time_hours(delta_hours: float) -> void:
	set_time_hours(time_of_day_hours + delta_hours)


func set_time_scale(scale: float) -> void:
	time_scale = clampf(scale, MIN_TIME_SCALE, MAX_TIME_SCALE)
	time_controls_changed.emit()


func set_paused(p: bool) -> void:
	paused = p
	time_controls_changed.emit()


func sample_state(hours: float) -> Dictionary:
	var h := fposmod(hours, HOURS_PER_DAY)
	var count := KEYFRAMES.size()
	var idx_a := count - 1
	var idx_b := 0
	for i in range(count):
		var curr_h: float = KEYFRAMES[i]["hour"]
		var next_i := (i + 1) % count
		var next_h: float = KEYFRAMES[next_i]["hour"]
		if next_i == 0:
			if h >= curr_h or h < next_h:
				idx_a = i
				idx_b = next_i
				break
		elif h >= curr_h and h < next_h:
			idx_a = i
			idx_b = next_i
			break

	var kf_a := KEYFRAMES[idx_a]
	var kf_b := KEYFRAMES[idx_b]
	var ha: float = kf_a["hour"]
	var hb: float = kf_b["hour"]
	var span := hb - ha if hb > ha else (HOURS_PER_DAY - ha) + hb
	var elapsed := h - ha if h >= ha else (HOURS_PER_DAY - ha) + h
	var t := clampf(elapsed / maxf(span, 0.0001), 0.0, 1.0)
	var s := t * t * (3.0 - 2.0 * t)

	var sun_pitch := lerpf(float(kf_a["sun_pitch"]), float(kf_b["sun_pitch"]), s)
	var sun_yaw := rad_to_deg(lerp_angle(deg_to_rad(float(kf_a["sun_yaw"])), deg_to_rad(float(kf_b["sun_yaw"])), s))
	if sun_angle_step_deg > 0.0:
		sun_pitch = snappedf(sun_pitch, sun_angle_step_deg)
		sun_yaw = snappedf(sun_yaw, sun_angle_step_deg)
	var sun_color: Color = (kf_a["sun_color"] as Color).lerp(kf_b["sun_color"] as Color, s)
	var sun_energy := lerpf(float(kf_a["sun_energy"]), float(kf_b["sun_energy"]), s)
	var env_tint: Color = (kf_a["env_tint"] as Color).lerp(kf_b["env_tint"] as Color, s)
	var daylight := lerpf(float(kf_a["daylight"]), float(kf_b["daylight"]), s)
	var shadow_dark: Color = (kf_a["shadow_dark"] as Color).lerp(kf_b["shadow_dark"] as Color, s)
	var shadow_light: Color = (kf_a["shadow_light"] as Color).lerp(kf_b["shadow_light"] as Color, s)
	var sky_color: Color = (kf_a["sky_color"] as Color).lerp(kf_b["sky_color"] as Color, s)
	var ambient_energy := lerpf(float(kf_a["ambient_energy"]), float(kf_b["ambient_energy"]), s)

	if is_world_b:
		var night_factor := clampf(1.0 - daylight, 0.0, 1.0)
		sun_energy += 0.04 * night_factor
		ambient_energy += 0.03 * night_factor
		env_tint = env_tint.lerp(Color(0.42, 0.56, 0.76), 0.14 * night_factor)
		sky_color = sky_color.lerp(Color(0.06, 0.14, 0.25), 0.16 * night_factor)

	var rot := Vector3(deg_to_rad(sun_pitch), deg_to_rad(sun_yaw), 0.0)
	var sun_dir := (Basis.from_euler(rot) * Vector3.BACK).normalized()

	return {
		"hours": h,
		"phase_name": get_phase_name(h),
		"sun_pitch": sun_pitch,
		"sun_yaw": sun_yaw,
		"sun_dir": sun_dir,
		"sun_color": sun_color,
		"sun_energy": sun_energy,
		"env_tint": env_tint,
		"daylight": daylight,
		"shadow_dark": shadow_dark,
		"shadow_light": shadow_light,
		"sky_color": sky_color,
		"ambient_energy": ambient_energy,
	}


func apply_current_lighting() -> void:
	var state := sample_state(time_of_day_hours)
	var target_rot := Vector3(float(state["sun_pitch"]), float(state["sun_yaw"]), 0.0)
	var rot_changed := not target_rot.is_equal_approx(_last_applied_sun_rot)
	if _sun_light != null and is_instance_valid(_sun_light):
		if rot_changed:
			_sun_light.rotation_degrees = target_rot
			# Grazing light makes the PCF footprint self-shadow even flat turf.
			# Fade the extra bias out as the sun rises to keep contact shadows tight.
			_sun_light.shadow_normal_bias = lerpf(1.0, 0.35, smoothstep(18.0, 28.0, absf(target_rot.x)))
		_sun_light.light_color = state["sun_color"] as Color
		_sun_light.light_energy = float(state["sun_energy"])
	if rot_changed:
		_last_applied_sun_rot = target_rot
		RenderingServer.global_shader_parameter_set("world_sun_dir", state["sun_dir"] as Vector3)
	if _world_env != null and is_instance_valid(_world_env) and _world_env.environment != null:
		_world_env.environment.background_mode = Environment.BG_COLOR
		_world_env.environment.background_color = state["sky_color"] as Color
		_world_env.environment.ambient_light_color = state["shadow_light"] as Color
		_world_env.environment.ambient_light_energy = float(state["ambient_energy"])

	RenderingServer.global_shader_parameter_set("world_shadow_dark", state["shadow_dark"] as Color)
	RenderingServer.global_shader_parameter_set("world_shadow_light", state["shadow_light"] as Color)
	RenderingServer.global_shader_parameter_set("world_env_tint", (state["env_tint"] as Color).srgb_to_linear())
	var daylight := clampf(float(state["daylight"]), 0.0, 1.0)
	current_daylight = daylight
	RenderingServer.global_shader_parameter_set("world_daylight", daylight)


func apply_indoor_override() -> void:
	_last_applied_sun_rot = Vector3(INF, INF, INF)
	current_daylight = 1.0
	RenderingServer.global_shader_parameter_set("world_env_tint", Color.WHITE)
	RenderingServer.global_shader_parameter_set("world_daylight", 1.0)
	RenderingServer.global_shader_parameter_set("world_shadow_dark", INDOOR_SHADOW_DARK)
	RenderingServer.global_shader_parameter_set("world_shadow_light", INDOOR_SHADOW_LIGHT)
	var sun_dir := DEFAULT_SUN_DIR.normalized()
	if _sun_light != null and is_instance_valid(_sun_light):
		var rot := _sun_light.rotation
		sun_dir = (Basis.from_euler(rot) * Vector3.BACK).normalized()
	RenderingServer.global_shader_parameter_set("world_sun_dir", sun_dir)


func format_clock(hours: float = -1.0) -> String:
	var h := time_of_day_hours if hours < 0.0 else hours
	h = fposmod(h, HOURS_PER_DAY)
	var total_minutes := int(floor(h * 60.0 + 0.0001)) % (24 * 60)
	var hh := total_minutes / 60
	var mm := total_minutes % 60
	return "%02d:%02d" % [hh, mm]


func get_phase_name(hours: float = -1.0) -> String:
	var h := time_of_day_hours if hours < 0.0 else hours
	h = fposmod(h, HOURS_PER_DAY)
	if h < 4.0 or h >= 23.0:
		return "深夜"
	if h < 5.25:
		return "拂晓"
	if h < 6.5:
		return "黎明"
	if h < 8.25:
		return "清晨"
	if h < 11.0:
		return "上午"
	if h < 13.5:
		return "正午"
	if h < 16.5:
		return "午后"
	if h < 18.0:
		return "落日"
	if h < 19.25:
		return "黄昏"
	if h < 20.75:
		return "暮色"
	return "夜晚"


func parse_time_spec(spec: String) -> float:
	var trimmed := spec.strip_edges()
	if trimmed.is_empty():
		return -1.0
	var key := trimmed.to_lower()
	if TIME_PRESETS.has(key):
		return float(TIME_PRESETS[key])

	var normalized_colon := trimmed.replace("：", ":")
	if normalized_colon.contains(":"):
		var parts := normalized_colon.split(":", false)
		if parts.size() != 2:
			return -1.0
		if not parts[0].is_valid_int() or not parts[1].is_valid_int():
			return -1.0
		var hh := int(parts[0])
		var mm := int(parts[1])
		if hh < 0 or hh > 24 or mm < 0 or mm >= 60:
			return -1.0
		if hh == 24 and mm != 0:
			return -1.0
		return fposmod(float(hh) + float(mm) / 60.0, HOURS_PER_DAY)

	if trimmed.is_valid_float():
		var val := float(trimmed)
		if not is_finite(val) or val < 0.0:
			return -1.0
		return fposmod(val, HOURS_PER_DAY)

	return -1.0
