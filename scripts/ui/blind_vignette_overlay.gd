class_name BlindVignetteOverlay
extends ColorRect

const SHADER_CODE := """
shader_type canvas_item;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform float intensity : hint_range(0.0, 1.0) = 0.0;

vec2 clamp_uv(vec2 uv) {
	return clamp(uv, vec2(0.001), vec2(0.999));
}

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void fragment() {
	float t = clamp(intensity, 0.0, 1.0);
	if (t <= 0.0001) {
		COLOR = vec4(0.0);
	} else {
		vec2 suv = SCREEN_UV;
		vec2 px = SCREEN_PIXEL_SIZE;

		vec2 d = UV - vec2(0.5, 0.5);
		float aspect = px.y / max(px.x, 1e-6);
		d.x *= aspect;
		float dist = length(d);

		// Subtle breathing / heartbeat constriction as blind intensifies.
		float pulse = (sin(TIME * 3.4) * 0.65 + sin(TIME * 7.1) * 0.35) * 0.011 * t * t;
		float inner_r = max(0.04, mix(0.47, 0.11, t) + pulse);
		float outer_r = max(inner_r + 0.10, mix(0.80, 0.27, t) + pulse * 1.35);
		float edge = smoothstep(inner_r, outer_r, dist);

		// Progressive blur stronger with intensity and slightly heavier toward tunnel rim.
		float rim_factor = smoothstep(inner_r * 0.45, outer_r, dist);
		float blur_px = (t * 8.5 + t * t * 3.5) * mix(0.85, 1.35, rim_factor);
		vec2 r1 = px * blur_px * 0.55;
		vec2 r2 = px * blur_px;

		vec3 base_col = texture(screen_texture, clamp_uv(suv)).rgb;
		vec3 blur_col = base_col * 0.20;
		blur_col += texture(screen_texture, clamp_uv(suv + vec2( r1.x,  0.0))).rgb * 0.10;
		blur_col += texture(screen_texture, clamp_uv(suv + vec2(-r1.x,  0.0))).rgb * 0.10;
		blur_col += texture(screen_texture, clamp_uv(suv + vec2( 0.0,  r1.y))).rgb * 0.10;
		blur_col += texture(screen_texture, clamp_uv(suv + vec2( 0.0, -r1.y))).rgb * 0.10;
		blur_col += texture(screen_texture, clamp_uv(suv + vec2( r2.x,  r2.y) * 0.7071)).rgb * 0.065;
		blur_col += texture(screen_texture, clamp_uv(suv + vec2(-r2.x,  r2.y) * 0.7071)).rgb * 0.065;
		blur_col += texture(screen_texture, clamp_uv(suv + vec2( r2.x, -r2.y) * 0.7071)).rgb * 0.065;
		blur_col += texture(screen_texture, clamp_uv(suv + vec2(-r2.x, -r2.y) * 0.7071)).rgb * 0.065;
		blur_col += texture(screen_texture, clamp_uv(suv + vec2( r2.x,  0.0))).rgb * 0.035;
		blur_col += texture(screen_texture, clamp_uv(suv + vec2(-r2.x,  0.0))).rgb * 0.035;
		blur_col += texture(screen_texture, clamp_uv(suv + vec2( 0.0,  r2.y))).rgb * 0.035;
		blur_col += texture(screen_texture, clamp_uv(suv + vec2( 0.0, -r2.y))).rgb * 0.035;

		// Swaying / trembling afterimages (double-vision ghosting) scaling with blind strength.
		float sway_px = pow(t, 1.15) * 16.0;
		float tremor = sin(TIME * 12.7) * 0.18 * t * t;
		vec2 ghost_off_a = vec2(
			sin(TIME * 2.35) + cos(TIME * 4.1) * 0.35 + tremor,
			cos(TIME * 1.85) * 0.72 + sin(TIME * 3.7) * 0.25
		) * px * sway_px;
		vec2 ghost_off_b = vec2(
			-sin(TIME * 1.95 + 1.1) * 0.85 - tremor,
			sin(TIME * 2.65 + 0.6) * 0.65
		) * px * (sway_px * 0.82);

		vec3 ghost_a = texture(screen_texture, clamp_uv(suv + ghost_off_a)).rgb;
		vec3 ghost_b = texture(screen_texture, clamp_uv(suv + ghost_off_b)).rgb;
		vec3 ghost_col = ghost_a * 0.58 + ghost_b * 0.42;

		float ghost_mix = clamp(pow(t, 1.1) * 0.44, 0.0, 0.46);
		vec3 col = mix(blur_col, ghost_col, ghost_mix);

		// Monochrome / grayscale filter with heightened stark contrast at high intensity.
		float luma = dot(col, vec3(0.299, 0.587, 0.114));
		float contrast_luma = clamp((luma - 0.5) * mix(1.0, 1.32, t) + 0.5 - t * 0.06, 0.0, 1.0);
		vec3 mono = vec3(contrast_luma) * vec3(0.95, 0.96, 1.0);
		float desat = clamp(smoothstep(0.0, 0.85, t) * 0.96, 0.0, 0.96);
		col = mix(col, mono, desat);

		// Subtle oppressive film grain to heighten tension in the visible tunnel.
		float grain = (hash21(floor(FRAGCOORD.xy * 0.5) + vec2(floor(TIME * 18.0) * 7.13)) - 0.5) * 0.075 * t;
		col = clamp(col + vec3(grain), 0.0, 1.0);

		// Blend smoothly from raw screen at very low t so there is no harsh pop-in.
		float fx_alpha = smoothstep(0.0, 0.14, t);
		vec3 visible_col = mix(base_col, col, fx_alpha);

		// Constricting darkness vignette over the processed visible area.
		float darkness_alpha = edge * clamp(t * 2.5, 0.0, 1.0) * 0.98;
		vec3 final_col = mix(visible_col, vec3(0.008, 0.008, 0.016), darkness_alpha);
		COLOR = vec4(final_col, 1.0);
	}
}
"""

var _shader_mat: ShaderMaterial = null
var _displayed_intensity: float = 0.0
var _target_intensity: float = 0.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	color = Color(0.0, 0.0, 0.0, 0.0)
	visible = false
	_ensure_material()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ensure_material()
	_apply_intensity()


func _ensure_material() -> void:
	if _shader_mat != null:
		return
	var shader := Shader.new()
	shader.code = SHADER_CODE
	_shader_mat = ShaderMaterial.new()
	_shader_mat.shader = shader
	_shader_mat.set_shader_parameter("intensity", _displayed_intensity)
	material = _shader_mat


func set_blind_strength(strength: float, dt: float = -1.0) -> void:
	_target_intensity = clampf(strength, 0.0, 1.0) if is_finite(strength) else 0.0
	var step_dt := dt
	if step_dt < 0.0:
		step_dt = get_process_delta_time() if is_inside_tree() else 0.0
	if step_dt <= 0.0:
		_displayed_intensity = _target_intensity
	else:
		var weight := 1.0 - exp(-8.0 * step_dt)
		_displayed_intensity = lerpf(_displayed_intensity, _target_intensity, weight)
		if absf(_displayed_intensity - _target_intensity) <= 0.002:
			_displayed_intensity = _target_intensity
	_apply_intensity()


func get_displayed_intensity() -> float:
	return _displayed_intensity


func _apply_intensity() -> void:
	_ensure_material()
	_shader_mat.set_shader_parameter("intensity", _displayed_intensity)
	visible = _displayed_intensity > 0.002
