class_name LanternGuideStream
extends Node3D

# Guiding firefly-like light stream launched from a WaystoneLantern toward a child target.
# Reuses the MultiMesh + feathered luminous billboard shader pattern from world_particles.gd,
# 3D Boids flocking (separation / alignment / cohesion) from fish_school_field.gd,
# and smooth angular arc steering + gentle organic weave from guide_bug.gd.
#
# Motion feel:
#   - Particles stay soft, crisp luminous points (not laser-stretched lines).
#   - Gentle slow radial puff from the lantern wick -> continuous damped curve into a
#     serene staggered ribbon of firefly points drifting toward the next lantern.
#   - Staggered departure + gentle Boids randomness naturally stretches the flock into
#     a loose, flowing dotted line while staying clearly readable in midday daylight.

const MIN_PARTICLES := 16
const MAX_PARTICLES := 20

const TOTAL_DURATION := 5.20
const AMBIENT_DURATION := 3.60
const STREAM_RENDER_PRIORITY := 8
const SEPARATION_RADIUS := 0.72
const NEIGHBOR_RADIUS := 3.60

const STREAM_SHADER_CODE := """
shader_type spatial;
render_mode blend_add, unshaded, depth_draw_never, cull_disabled, shadows_disabled;

varying flat float v_opacity;
varying flat float v_sparkle;

void vertex() {
	v_opacity = INSTANCE_CUSTOM.r;
	v_sparkle = INSTANCE_CUSTOM.g;

	vec3 world_pos = MODEL_MATRIX[3].xyz;
	float sz = max(length(MODEL_MATRIX[0].xyz), 0.001);

	vec3 cam_right = INV_VIEW_MATRIX[0].xyz;
	vec3 cam_up = INV_VIEW_MATRIX[1].xyz;
	vec3 cam_fwd = INV_VIEW_MATRIX[2].xyz;

	mat4 billboard = mat4(
		vec4(cam_right * sz, 0.0),
		vec4(cam_up * sz, 0.0),
		vec4(cam_fwd * sz, 0.0),
		vec4(world_pos, 1.0)
	);
	MODELVIEW_MATRIX = VIEW_MATRIX * billboard;
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float d = length(p);
	if (d > 1.0) {
		discard;
	}

	// Crisp firefly point core + soft feathered halo, visible even at bright noon.
	float core = exp(-d * d * 26.0);
	float inner_halo = exp(-d * d * 7.2);
	float outer_halo = pow(max(0.0, 1.0 - d), 2.8);

	vec3 hot_core = mix(COLOR.rgb, vec3(1.0, 0.99, 0.92), 0.78);
	vec3 rgb = hot_core * (core * 2.65)
		+ COLOR.rgb * (inner_halo * 1.15 + outer_halo * 0.44);
	rgb *= mix(0.84, 1.22, v_sparkle);

	ALBEDO = rgb;
	ALPHA = clamp(v_opacity, 0.0, 1.0);
}
"""

static var _shared_shader: Shader = null

var _multimesh_instance: MultiMeshInstance3D = null
var _multimesh: MultiMesh = null

var _launched: bool = false
var _has_direction: bool = true
var _duration: float = TOTAL_DURATION
var _elapsed: float = 0.0
var _origin_world: Vector3 = Vector3.ZERO
var _target_world: Vector3 = Vector3.ZERO
var _target_dir: Vector3 = Vector3.FORWARD
var _target_flat_dir: Vector3 = Vector3.FORWARD
var _target_slope: float = 0.0
var _target_distance: float = 24.0
var _accent_color: Color = Color(1.0, 0.86, 0.44)

var _pos := PackedVector3Array()
var _heading_flat := PackedVector3Array()
var _burst_flat := PackedVector3Array()
var _vel := PackedVector3Array()
var _speed := PackedFloat32Array()
var _burst_speed := PackedFloat32Array()
var _turn_speed := PackedFloat32Array()
var _cruise_speed := PackedFloat32Array()
var _stagger_delay := PackedFloat32Array()
var _detour_sign := PackedFloat32Array()
var _weave_freq := PackedFloat32Array()
var _weave_phase := PackedFloat32Array()
var _base_size := PackedFloat32Array()
var _alt_bias := PackedFloat32Array()
var _vertical_vel := PackedFloat32Array()
var _colors: Array[Color] = []


static func _get_stream_shader() -> Shader:
	if _shared_shader == null:
		_shared_shader = Shader.new()
		_shared_shader.code = STREAM_SHADER_CODE
	return _shared_shader


static func spawn_stream(
		parent: Node,
		origin_world: Vector3,
		target_world: Vector3,
		accent_color: Color = Color(1.0, 0.86, 0.44),
		seed_val: int = 0) -> LanternGuideStream:
	var stream: LanternGuideStream = new()
	stream.name = "LanternGuideStream"
	if parent != null:
		parent.add_child(stream)
	stream.launch(origin_world, target_world, accent_color, seed_val)
	return stream


static func spawn_ambient_burst(
		parent: Node,
		origin_world: Vector3,
		accent_color: Color = Color(1.0, 0.86, 0.44),
		seed_val: int = 0) -> LanternGuideStream:
	var stream: LanternGuideStream = new()
	stream.name = "LanternGuideStream"
	if parent != null:
		parent.add_child(stream)
	stream.launch_ambient(origin_world, accent_color, seed_val)
	return stream


func _ready() -> void:
	set_process(_launched)


func launch(
		origin_world: Vector3,
		target_world: Vector3,
		accent_color: Color = Color(1.0, 0.86, 0.44),
		seed_val: int = 0) -> void:
	_has_direction = true
	_duration = TOTAL_DURATION
	_origin_world = origin_world
	_target_world = target_world
	_accent_color = accent_color
	_elapsed = 0.0
	_launched = true

	if is_inside_tree():
		global_position = origin_world
	else:
		position = origin_world

	var delta_vec := target_world - origin_world
	var flat_delta := Vector3(delta_vec.x, 0.0, delta_vec.z)
	_target_distance = maxf(delta_vec.length(), 1.0)
	if flat_delta.length_squared() > 0.0001:
		_target_flat_dir = flat_delta.normalized()
		_target_slope = clampf(delta_vec.y / maxf(flat_delta.length(), 8.0), -0.14, 0.20)
		_target_dir = Vector3(_target_flat_dir.x, _target_slope, _target_flat_dir.z).normalized()
	elif delta_vec.length_squared() > 0.0001:
		_target_dir = delta_vec.normalized()
		_target_flat_dir = Vector3.FORWARD
		_target_slope = 0.0
	else:
		_target_dir = Vector3.FORWARD
		_target_flat_dir = Vector3.FORWARD
		_target_slope = 0.0

	var rng := RandomNumberGenerator.new()
	if seed_val != 0:
		rng.seed = seed_val
	else:
		rng.randomize()

	var count := rng.randi_range(MIN_PARTICLES, MAX_PARTICLES)
	_pos.resize(count)
	_heading_flat.resize(count)
	_burst_flat.resize(count)
	_vel.resize(count)
	_speed.resize(count)
	_burst_speed.resize(count)
	_turn_speed.resize(count)
	_cruise_speed.resize(count)
	_stagger_delay.resize(count)
	_detour_sign.resize(count)
	_weave_freq.resize(count)
	_weave_phase.resize(count)
	_base_size.resize(count)
	_alt_bias.resize(count)
	_vertical_vel.resize(count)
	_colors.clear()
	_colors.resize(count)

	for i in count:
		# Evenly distribute ranks 0..1 so particles naturally unfurl into a dotted ribbon.
		var rank := float(i) / float(maxi(count - 1, 1))

		# Gentle slow radial puff around the lantern wick.
		var theta := rng.randf_range(0.0, TAU)
		var flat_dir := Vector3(cos(theta), 0.0, sin(theta)).normalized()
		var init_spd := rng.randf_range(1.45, 2.25)

		_pos[i] = Vector3(flat_dir.x * rng.randf_range(0.04, 0.14), rng.randf_range(-0.04, 0.14), flat_dir.z * rng.randf_range(0.04, 0.14))
		_burst_flat[i] = flat_dir
		_heading_flat[i] = flat_dir
		_burst_speed[i] = init_spd
		_speed[i] = init_spd
		# Slow serene turning speed (never drops to a hard stop, keeps velocity continuous).
		_turn_speed[i] = rng.randf_range(0.75, 1.05)
		# Gentle unhurried drift speed; front ranks slightly faster to stretch into a flowing line.
		_cruise_speed[i] = lerpf(4.75, 3.65, rank) + rng.randf_range(-0.22, 0.22)
		# Staggered departure creates the soft dotted-line formation while preserving Boids life.
		_stagger_delay[i] = rank * 1.05 + rng.randf_range(0.0, 0.12)
		_detour_sign[i] = 1.0 if rng.randf() < 0.5 else -1.0
		_weave_freq[i] = rng.randf_range(1.65, 2.45)
		_weave_phase[i] = rng.randf_range(0.0, TAU)
		_base_size[i] = rng.randf_range(0.24, 0.36)
		_alt_bias[i] = rng.randf_range(-0.15, 0.72)
		_vertical_vel[i] = rng.randf_range(0.35, 0.95)
		_vel[i] = Vector3(flat_dir.x * init_spd, _vertical_vel[i], flat_dir.z * init_spd)

		var warm_shift := rng.randf_range(-0.08, 0.14)
		var c := _accent_color.lightened(maxf(0.0, warm_shift)).darkened(maxf(0.0, -warm_shift))
		_colors[i] = c.srgb_to_linear()

	_build_multimesh(count)
	_upload_instances()
	set_process(true)


func launch_ambient(
		origin_world: Vector3,
		accent_color: Color = Color(1.0, 0.86, 0.44),
		seed_val: int = 0) -> void:
	_has_direction = false
	_duration = AMBIENT_DURATION
	_origin_world = origin_world
	_target_world = origin_world
	_target_dir = Vector3.UP
	_target_flat_dir = Vector3.FORWARD
	_target_slope = 0.0
	_target_distance = 0.0
	_accent_color = accent_color
	_elapsed = 0.0
	_launched = true

	if is_inside_tree():
		global_position = origin_world
	else:
		position = origin_world

	var rng := RandomNumberGenerator.new()
	if seed_val != 0:
		rng.seed = seed_val
	else:
		rng.randomize()

	var count := rng.randi_range(14, 18)
	_pos.resize(count)
	_heading_flat.resize(count)
	_burst_flat.resize(count)
	_vel.resize(count)
	_speed.resize(count)
	_burst_speed.resize(count)
	_turn_speed.resize(count)
	_cruise_speed.resize(count)
	_stagger_delay.resize(count)
	_detour_sign.resize(count)
	_weave_freq.resize(count)
	_weave_phase.resize(count)
	_base_size.resize(count)
	_alt_bias.resize(count)
	_vertical_vel.resize(count)
	_colors.clear()
	_colors.resize(count)

	for i in count:
		var theta := rng.randf_range(0.0, TAU)
		var flat_dir := Vector3(cos(theta), 0.0, sin(theta)).normalized()
		var init_spd := rng.randf_range(1.25, 2.15)
		_pos[i] = Vector3(flat_dir.x * rng.randf_range(0.04, 0.14), rng.randf_range(-0.04, 0.16), flat_dir.z * rng.randf_range(0.04, 0.14))
		_burst_flat[i] = flat_dir
		_heading_flat[i] = flat_dir
		_burst_speed[i] = init_spd
		_speed[i] = init_spd
		_turn_speed[i] = rng.randf_range(0.24, 0.48)
		_cruise_speed[i] = rng.randf_range(0.18, 0.36)
		_stagger_delay[i] = rng.randf_range(0.0, 0.65)
		_detour_sign[i] = 1.0 if rng.randf() < 0.5 else -1.0
		_weave_freq[i] = rng.randf_range(1.3, 2.2)
		_weave_phase[i] = rng.randf_range(0.0, TAU)
		_base_size[i] = rng.randf_range(0.22, 0.34)
		_alt_bias[i] = rng.randf_range(0.25, 1.35)
		_vertical_vel[i] = rng.randf_range(0.35, 0.85)
		_vel[i] = Vector3(flat_dir.x * init_spd, _vertical_vel[i], flat_dir.z * init_spd)

		var warm_shift := rng.randf_range(-0.08, 0.14)
		var c := _accent_color.lightened(maxf(0.0, warm_shift)).darkened(maxf(0.0, -warm_shift))
		_colors[i] = c.srgb_to_linear()

	_build_multimesh(count)
	_upload_instances()
	set_process(true)


func get_particle_count() -> int:
	return _pos.size()


func get_elapsed() -> float:
	return _elapsed


func _build_multimesh(count: int) -> void:
	if _multimesh_instance != null and is_instance_valid(_multimesh_instance):
		_multimesh_instance.queue_free()

	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	var mat := ShaderMaterial.new()
	mat.shader = _get_stream_shader()
	mat.render_priority = STREAM_RENDER_PRIORITY
	quad.material = mat

	_multimesh = MultiMesh.new()
	_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_multimesh.use_colors = true
	_multimesh.use_custom_data = true
	_multimesh.mesh = quad
	_multimesh.instance_count = count
	_multimesh.visible_instance_count = count

	for i in count:
		_multimesh.set_instance_color(i, _colors[i])

	_multimesh_instance = MultiMeshInstance3D.new()
	_multimesh_instance.name = "GuideStreamMultiMesh"
	_multimesh_instance.multimesh = _multimesh
	_multimesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_multimesh_instance.extra_cull_margin = 34.0
	add_child(_multimesh_instance)


func _process(delta: float) -> void:
	if not _launched:
		return
	step_stream(delta)


func step_stream(delta: float) -> void:
	if not _launched or delta <= 0.0:
		return
	var dt := minf(delta, 0.05)
	_elapsed += dt
	if _elapsed >= _duration:
		_launched = false
		if _multimesh != null:
			_multimesh.visible_instance_count = 0
		queue_free()
		return

	var count := _pos.size()
	if count == 0:
		return

	if not _has_direction:
		_step_ambient(dt)
		_upload_instances()
		return

	var sep_r_sq := SEPARATION_RADIUS * SEPARATION_RADIUS
	var neigh_r_sq := NEIGHBOR_RADIUS * NEIGHBOR_RADIUS
	var side_axis := Vector3(-_target_flat_dir.z, 0.0, _target_flat_dir.x)

	var new_pos := PackedVector3Array()
	var new_heading := PackedVector3Array()
	var new_vel := PackedVector3Array()
	new_pos.resize(count)
	new_heading.resize(count)
	new_vel.resize(count)

	for i in count:
		var pos := _pos[i]
		var heading := _heading_flat[i]
		var delay := _stagger_delay[i]

		# 1. Continuous speed profile:
		#    gentle initial burst -> smooth dip to turning speed -> serene cruise speed.
		var burst_decay := smoothstep(0.0, 0.58 + delay * 0.35, _elapsed)
		var cruise_ramp := smoothstep(0.45 + delay * 0.65, 1.55 + delay * 0.85, _elapsed)
		var target_spd := lerpf(_burst_speed[i], _turn_speed[i], burst_decay)
		target_spd = lerpf(target_spd, _cruise_speed[i], cruise_ramp)
		var spd_alpha := 1.0 - exp(-3.4 * dt)
		var spd := lerpf(_speed[i], target_spd, spd_alpha)
		_speed[i] = spd

		# 2. Smooth angular guide blend (adapted from guide_bug.gd):
		#    rotates cleanly from initial puff direction into target direction with a chosen arc side.
		var guide_blend := smoothstep(0.18 + delay * 0.42, 1.05 + delay * 0.65, _elapsed)
		var burst_dir := _burst_flat[i]
		var raw_angle := burst_dir.signed_angle_to(_target_flat_dir, Vector3.UP)
		if absf(raw_angle) > PI * 0.80:
			raw_angle = _detour_sign[i] * absf(raw_angle)
		var desired_dir := burst_dir.rotated(Vector3.UP, raw_angle * guide_blend).normalized()

		# Gentle organic perpendicular weave like guide_bug.gd.
		var weave_angle := sin(_elapsed * _weave_freq[i] + _weave_phase[i]) * 0.20 * guide_blend
		desired_dir = desired_dir.rotated(Vector3.UP, weave_angle).normalized()

		# 3. 3D Boids flocking (separation / alignment / cohesion) for natural firefly liveliness.
		var sep_force := Vector3.ZERO
		var align_sum := Vector3.ZERO
		var coh_sum := Vector3.ZERO
		var neigh_count := 0
		for j in count:
			if j == i:
				continue
			var diff := pos - _pos[j]
			var d_sq := diff.length_squared()
			if d_sq < neigh_r_sq and d_sq > 0.00001:
				neigh_count += 1
				align_sum += _heading_flat[j]
				coh_sum += _pos[j]
				if d_sq < sep_r_sq:
					var dist := sqrt(d_sq)
					var push := (1.0 - dist / SEPARATION_RADIUS) / dist
					sep_force += diff * push

		var boid_flat := Vector3(sep_force.x, 0.0, sep_force.z) * 0.34
		if neigh_count > 0:
			var inv_n := 1.0 / float(neigh_count)
			var avg_heading := align_sum * inv_n
			if avg_heading.length_squared() > 0.0004:
				boid_flat += (avg_heading.normalized() - heading) * 0.22
			var avg_pos := coh_sum * inv_n
			var to_center := Vector3(avg_pos.x - pos.x, 0.0, avg_pos.z - pos.z)
			var center_dist := to_center.length()
			if center_dist > 0.45:
				# Pull gently toward the flock's lateral centerline without collapsing the dotted ribbon length.
				var lateral_err := to_center.dot(side_axis)
				boid_flat += side_axis * clampf(lateral_err * 0.25, -0.45, 0.45)

		# Soft lateral centering toward the guide ray so the dotted ribbon stays legible yet airy.
		var lateral_from_ray := pos.dot(side_axis)
		var corridor_pull := -side_axis * clampf(lateral_from_ray * 0.26, -0.55, 0.55) * guide_blend

		var combined_dir := desired_dir + (boid_flat + corridor_pull) * guide_blend
		if combined_dir.length_squared() > 0.0001:
			desired_dir = Vector3(combined_dir.x, 0.0, combined_dir.z).normalized()

		# 4. Bounded smooth angular turn (identical pattern to guide_bug._steer_heading).
		var turn_rate := lerpf(2.8, 4.4, guide_blend)
		var diff_angle := heading.signed_angle_to(desired_dir, Vector3.UP)
		var max_step := turn_rate * dt
		var stepped_heading := heading.rotated(Vector3.UP, clampf(diff_angle, -max_step, max_step)).normalized()

		# 5. Gentle vertical drift following gentle terrain slope + firefly float bob (keep safely above water/ground).
		var forward_proj := maxf(0.0, pos.dot(_target_flat_dir))
		var desired_y := maxf(-0.35, forward_proj * _target_slope) + maxf(0.05, _alt_bias[i]) + sin(_elapsed * 1.9 + _weave_phase[i]) * 0.24
		var target_vy := clampf((desired_y - pos.y) * 1.85, -1.2, 1.4)
		var vy_alpha := 1.0 - exp(-2.8 * dt)
		var vy := lerpf(_vertical_vel[i], target_vy, vy_alpha)
		_vertical_vel[i] = vy

		var vel := Vector3(stepped_heading.x * spd, vy, stepped_heading.z * spd)
		new_heading[i] = stepped_heading
		new_vel[i] = vel
		new_pos[i] = pos + vel * dt

	_heading_flat = new_heading
	_vel = new_vel
	_pos = new_pos
	_upload_instances()


func _step_ambient(dt: float) -> void:
	var count := _pos.size()
	var sep_r_sq := SEPARATION_RADIUS * SEPARATION_RADIUS
	var neigh_r_sq := NEIGHBOR_RADIUS * NEIGHBOR_RADIUS
	var new_pos := PackedVector3Array()
	var new_heading := PackedVector3Array()
	var new_vel := PackedVector3Array()
	new_pos.resize(count)
	new_heading.resize(count)
	new_vel.resize(count)

	for i in count:
		var pos := _pos[i]
		var heading := _heading_flat[i]

		# Continuously damp from gentle radial puff down to serene ambient float.
		var decay := smoothstep(0.0, 1.25, _elapsed)
		var target_spd := lerpf(_burst_speed[i], _cruise_speed[i], decay)
		var spd := lerpf(_speed[i], target_spd, 1.0 - exp(-3.0 * dt))
		_speed[i] = spd

		# Soft Boids separation + gentle swirling firefly wander around the lantern.
		var sep_force := Vector3.ZERO
		var align_sum := Vector3.ZERO
		var neigh_count := 0
		for j in count:
			if j == i:
				continue
			var diff := pos - _pos[j]
			var d_sq := diff.length_squared()
			if d_sq < neigh_r_sq and d_sq > 0.00001:
				neigh_count += 1
				align_sum += _heading_flat[j]
				if d_sq < sep_r_sq:
					var dist := sqrt(d_sq)
					sep_force += diff * ((1.0 - dist / SEPARATION_RADIUS) / dist)

		var swirl := heading.rotated(Vector3.UP, _detour_sign[i] * 0.45 + sin(_elapsed * _weave_freq[i] + _weave_phase[i]) * 0.35)
		var flat_pos := Vector3(pos.x, 0.0, pos.z)
		var home_pull := -flat_pos.normalized() * clampf((flat_pos.length() - 2.4) * 0.55, 0.0, 0.75) if flat_pos.length() > 2.4 else Vector3.ZERO
		var steer_dir := swirl + Vector3(sep_force.x, 0.0, sep_force.z) * 0.35 + home_pull
		if neigh_count > 0:
			var avg_h := align_sum / float(neigh_count)
			if avg_h.length_squared() > 0.0004:
				steer_dir += avg_h.normalized() * 0.25
		var desired_dir := Vector3(steer_dir.x, 0.0, steer_dir.z).normalized() if steer_dir.length_squared() > 0.0001 else heading

		var diff_angle := heading.signed_angle_to(desired_dir, Vector3.UP)
		var max_step := 2.4 * dt
		var stepped_heading := heading.rotated(Vector3.UP, clampf(diff_angle, -max_step, max_step)).normalized()

		# Gentle upward drift + firefly bob before dissolving.
		var desired_y := _alt_bias[i] + _elapsed * 0.22 + sin(_elapsed * 1.8 + _weave_phase[i]) * 0.20
		var target_vy := clampf((desired_y - pos.y) * 1.6, -0.6, 0.9)
		var vy := lerpf(_vertical_vel[i], target_vy, 1.0 - exp(-2.6 * dt))
		_vertical_vel[i] = vy

		var vel := Vector3(stepped_heading.x * spd, vy, stepped_heading.z * spd)
		new_heading[i] = stepped_heading
		new_vel[i] = vel
		new_pos[i] = pos + vel * dt

	_heading_flat = new_heading
	_vel = new_vel
	_pos = new_pos


func _upload_instances() -> void:
	if _multimesh == null:
		return
	var count := _pos.size()
	var fade_in := smoothstep(0.0, 0.16, _elapsed)

	for i in count:
		var pos := _pos[i]
		# Stagger fade-out slightly so particles dissolve serenely.
		var stagger_fade := _stagger_delay[i] * 0.28
		var fade_start := _duration - (1.35 if not _has_direction else 1.25) - stagger_fade * 0.35
		var fade_end := _duration - stagger_fade * 0.12
		var fade_out := 1.0 - smoothstep(fade_start, fade_end, _elapsed)

		var sparkle := 0.5 + 0.5 * sin(_elapsed * 6.2 + _weave_phase[i] * 2.1)
		var sz := _base_size[i] * lerpf(0.88, 1.16, sparkle)
		var opacity := fade_in * fade_out * lerpf(0.82, 1.0, sparkle)

		var xform_basis := Basis.IDENTITY.scaled(Vector3.ONE * sz)
		_multimesh.set_instance_transform(i, Transform3D(xform_basis, pos))
		_multimesh.set_instance_custom_data(i, Color(opacity, sparkle, 0.0, 0.0))
	_multimesh.visible_instance_count = count
