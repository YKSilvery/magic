extends Node3D

# Dust shares a single draw call. Recycle the oldest motes when many impacts overlap.
const FireFront := preload("res://scripts/visual/fire_front.gd")
const MAX_FIRE := 1024
const MAX_FIRE_LIGHTS := 8
const FLAMES_PER_METRE_PER_SECOND := 64.0
const MAX_FRONT_EMISSIONS_PER_FRAME := 64
const MAX_TERRAIN_SCORCH := 32
const MAX_DUST := 384
const MAX_WAVES := 4
const MAX_HARVEST_CHIPS := 144
const MAX_WATER_DROPS := 320
const MAX_WET_MARKS := 256
const MAX_AMBIENT_SPORES := 40
const MAX_AMBIENT_LEAVES := 28
const MAX_QUENCH_SMOKE := 96
const AMBIENT_RADIUS := 22.0
const AMBIENT_CULL_RADIUS := 25.0
const MARK_LIFE := 1.75
const WAVE_TIME := 1.35
const WAVE_RADIUS := 20.0

const SPORE_SHADER_CODE := """
shader_type spatial;
render_mode blend_add, unshaded, depth_draw_never, cull_disabled, shadows_disabled;

global uniform float world_daylight;

varying flat float opacity;
varying flat float glow_boost;

void vertex() {
	opacity = INSTANCE_CUSTOM.r;
	glow_boost = INSTANCE_CUSTOM.g;
	mat4 facing = mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	facing[0].xyz *= length(MODEL_MATRIX[0].xyz);
	facing[1].xyz *= length(MODEL_MATRIX[1].xyz);
	MODELVIEW_MATRIX = VIEW_MATRIX * facing;
}

void fragment() {
	float d = length(UV - vec2(0.5)) * 2.0;
	if (d > 1.0) { discard; }
	float night = 1.0 - smoothstep(0.18, 0.58, clamp(world_daylight, 0.0, 1.0));
	float fluor = clamp(max(night, glow_boost), 0.0, 1.0);
	// Daytime: compact soft sunlit pollen mote.
	float day_core = exp(-d * d * 10.0);
	float day_soft = pow(max(0.0, 1.0 - d), 2.4);
	vec3 day_rgb = COLOR.rgb * (day_core * 0.52 + day_soft * 0.16);
	// Nighttime: tiny crisp firefly center + subtle feathered fluorescent halo centered on the insect.
	float core = exp(-d * d * 42.0);
	float inner = exp(-d * d * 9.5);
	float outer_halo = pow(max(0.0, 1.0 - d), 3.4);
	vec3 core_col = vec3(0.92, 0.98, 0.58);
	vec3 halo_col = vec3(0.54, 0.84, 0.28);
	float blink_gain = mix(0.45, 1.0, glow_boost);
	vec3 night_rgb = (core_col * (core * 0.92) + halo_col * (inner * 0.24 + outer_halo * 0.09)) * blink_gain;
	ALBEDO = mix(day_rgb, night_rgb, fluor);
	ALPHA = clamp(opacity, 0.0, 1.0);
}
"""

const QUENCH_SMOKE_SHADER_CODE := """
shader_type spatial;
render_mode unshaded, depth_draw_never, cull_disabled, shadows_disabled;

global uniform vec4 world_env_tint : source_color;

varying flat float age_t;
varying flat float puff_seed;

void vertex() {
	age_t = INSTANCE_CUSTOM.r;
	puff_seed = INSTANCE_CUSTOM.g;
	mat4 facing = mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	facing[0].xyz *= length(MODEL_MATRIX[0].xyz);
	facing[1].xyz *= length(MODEL_MATRIX[1].xyz);
	MODELVIEW_MATRIX = VIEW_MATRIX * facing;
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	p.x *= puff_seed > 0.5 ? 1.0 : -1.0;
	float d0 = length(p - vec2(0.22, 0.08)) - 0.54;
	float d1 = length(p + vec2(0.20, -0.10)) - 0.58;
	float d2 = length(p + vec2(0.02, 0.24)) - 0.52;
	float d = min(d0, min(d1, d2));
	if (d > 0.0) { discard; }
	float soft_edge = smoothstep(0.0, -0.34, d);
	float fade_in = smoothstep(0.0, 0.14, age_t);
	float fade_out = 1.0 - smoothstep(0.32, 1.0, age_t);
	float shade = p.y > 0.12 ? 0.85 : 1.05;
	ALBEDO = COLOR.rgb * shade * mix(vec3(1.0), world_env_tint.rgb, 0.35);
	ALPHA = clamp(soft_edge * fade_in * fade_out * 0.86, 0.0, 1.0);
}
"""

var _fronts: Array[Dictionary] = []
var _height: Callable
var _turf: Callable
var _fire := MultiMesh.new()
var _embers: Array[Dictionary] = []
var _fire_light_pool: Array[OmniLight3D] = []
var _fire_lights: Array[Dictionary] = []
var _fire_light_clock: float = 0.0
var _scorch_stamps := PackedVector4Array()
var _scorch_times := PackedFloat32Array()
var _scorch_count := 0
var _next_scorch_stamp := 0
var _scorch_elapsed := 0.0
var _scorch_spread_remaining := 0.0
var _cloud := MultiMesh.new()
var _motes: Array[Dictionary] = []
var _waves: Array[Dictionary] = []
var _chip_mesh := MultiMesh.new()
var _chips: Array[Dictionary] = []
var _drop_mesh := MultiMesh.new()
var _mark_mesh := MultiMesh.new()
var _drops: Array[Dictionary] = []
var _marks: Array[Dictionary] = []
var _spore_mesh := MultiMesh.new()
var _leaf_mesh := MultiMesh.new()
var _quench_smoke_mesh := MultiMesh.new()
var _spores: Array[Dictionary] = []
var _leaves: Array[Dictionary] = []
var _quench_smokes: Array[Dictionary] = []
var _ambient_enabled := false
var _daylight_override := -1.0
var _spore_spawn_accum := 0.0
var _leaf_spawn_accum := 0.0
var _water_depth: Callable
var _water_level := 0.0
var _terrain: ShaderMaterial
var _rng := RandomNumberGenerator.new()

func setup(terrain: ShaderMaterial, water_depth := Callable(), water_level := 0.0, height := Callable(), turf := Callable()) -> void:
	_terrain = terrain
	if _terrain != null:
		_terrain.set_shader_parameter("scorch_duration", FireFront.DURATION)
	_water_depth = water_depth
	_water_level = water_level
	_height = height
	_turf = turf
	_scorch_stamps.resize(MAX_TERRAIN_SCORCH)
	_scorch_times.resize(MAX_TERRAIN_SCORCH)
	_ambient_enabled = true
	add_to_group("world_particles")
	if is_inside_tree():
		set_process(true)

func _ready() -> void:
	# Test drops against the pose displayed this frame, after actor animation.
	process_priority = 40
	var grain := QuadMesh.new()
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/impact_dust.gdshader")
	grain.material = mat
	_cloud.transform_format = MultiMesh.TRANSFORM_3D
	_cloud.use_colors = true
	_cloud.use_custom_data = true
	_cloud.mesh = grain
	_cloud.instance_count = MAX_DUST
	_cloud.visible_instance_count = 0
	var renderer := MultiMeshInstance3D.new()
	renderer.multimesh = _cloud
	renderer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(renderer)
	var chip := BoxMesh.new()
	chip.size = Vector3.ONE
	var chip_material := StandardMaterial3D.new()
	chip_material.vertex_color_use_as_albedo = true
	chip_material.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
	chip_material.roughness = 1.0
	chip.material = chip_material
	_chip_mesh.transform_format = MultiMesh.TRANSFORM_3D
	_chip_mesh.use_colors = true
	_chip_mesh.mesh = chip
	_chip_mesh.instance_count = MAX_HARVEST_CHIPS
	_chip_mesh.visible_instance_count = 0
	var chip_renderer := MultiMeshInstance3D.new()
	chip_renderer.multimesh = _chip_mesh
	chip_renderer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(chip_renderer)
	var drop := SphereMesh.new()
	drop.radius = 0.52
	drop.height = 1.60
	drop.radial_segments = 8
	drop.rings = 4
	var water := StandardMaterial3D.new()
	water.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	water.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	water.vertex_color_use_as_albedo = true
	water.roughness = 0.04
	water.metallic = 0.0
	water.emission_enabled = true
	water.emission = Color(0.84, 0.97, 1.0)
	water.emission_energy_multiplier = 0.24
	water.render_priority = 6
	drop.material = water
	_make_wet_batch(_drop_mesh, drop, MAX_WATER_DROPS, true)
	var mark := QuadMesh.new()
	mark.size = Vector2.ONE
	var mark_material := ShaderMaterial.new()
	mark_material.shader = preload("res://shaders/wet_mark.gdshader")
	mark.material = mark_material
	_make_wet_batch(_mark_mesh, mark, MAX_WET_MARKS, false)
	var spark := BoxMesh.new()
	spark.size = Vector3.ONE
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.vertex_color_use_as_albedo = true
	spark.material = glow
	_make_wet_batch(_fire, spark, MAX_FIRE, true)
	for i in MAX_FIRE_LIGHTS:
		var fl := OmniLight3D.new()
		fl.name = "FireLight_%d" % i
		fl.light_color = Color(1.0, 0.60, 0.22)
		fl.light_energy = 0.0
		fl.omni_range = 9.0
		fl.omni_attenuation = 1.20
		fl.shadow_enabled = false
		fl.visible = false
		add_child(fl)
		_fire_light_pool.append(fl)
	_setup_ambient_batches()
	set_process(_ambient_enabled)

func _setup_ambient_batches() -> void:
	var spore_quad := QuadMesh.new()
	spore_quad.size = Vector2.ONE
	var spore_shader := Shader.new()
	spore_shader.code = SPORE_SHADER_CODE
	var spore_mat := ShaderMaterial.new()
	spore_mat.shader = spore_shader
	spore_quad.material = spore_mat
	_spore_mesh.transform_format = MultiMesh.TRANSFORM_3D
	_spore_mesh.use_colors = true
	_spore_mesh.use_custom_data = true
	_spore_mesh.mesh = spore_quad
	_spore_mesh.instance_count = MAX_AMBIENT_SPORES
	_spore_mesh.visible_instance_count = 0
	var spore_renderer := MultiMeshInstance3D.new()
	spore_renderer.name = "AmbientSpores"
	spore_renderer.multimesh = _spore_mesh
	spore_renderer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(spore_renderer)

	var quench_quad := QuadMesh.new()
	quench_quad.size = Vector2.ONE
	var quench_shader := Shader.new()
	quench_shader.code = QUENCH_SMOKE_SHADER_CODE
	var quench_mat := ShaderMaterial.new()
	quench_mat.shader = quench_shader
	quench_quad.material = quench_mat
	_quench_smoke_mesh.transform_format = MultiMesh.TRANSFORM_3D
	_quench_smoke_mesh.use_colors = true
	_quench_smoke_mesh.use_custom_data = true
	_quench_smoke_mesh.mesh = quench_quad
	_quench_smoke_mesh.instance_count = MAX_QUENCH_SMOKE
	_quench_smoke_mesh.visible_instance_count = 0
	var quench_renderer := MultiMeshInstance3D.new()
	quench_renderer.name = "QuenchSmoke"
	quench_renderer.multimesh = _quench_smoke_mesh
	quench_renderer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(quench_renderer)

	var leaf_quad := QuadMesh.new()
	leaf_quad.size = Vector2(0.19, 0.11)
	var leaf_mat := StandardMaterial3D.new()
	leaf_mat.vertex_color_use_as_albedo = true
	leaf_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	leaf_mat.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
	leaf_mat.roughness = 0.95
	leaf_quad.material = leaf_mat
	_make_wet_batch(_leaf_mesh, leaf_quad, MAX_AMBIENT_LEAVES, true)

func _make_wet_batch(batch: MultiMesh, mesh: Mesh, capacity: int, is_drop: bool) -> void:
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = is_drop
	batch.use_custom_data = not is_drop
	batch.mesh = mesh
	batch.instance_count = capacity
	batch.visible_instance_count = 0
	var renderer := MultiMeshInstance3D.new()
	renderer.multimesh = batch
	renderer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(renderer)

func dust(at: Vector3, intensity: float, drift := Vector3.ZERO) -> void:
	var strength := clampf(intensity, 0.0, 2.0)
	if strength < 0.02:
		return
	var count := ceili(12 * strength)
	while _motes.size() + count > MAX_DUST:
		_motes.pop_front()
	for i in count:
		var radial := Vector3.FORWARD.rotated(Vector3.UP, _rng.randf_range(-PI, PI))
		var speed := _rng.randf_range(0.65, 2.25) * strength
		var spread := _rng.randf_range(0.12, 0.50) * strength + 0.32 * smoothstep(0.7, 1.4, strength)
		var tint := Color("#9d947b").lerp(Color("#e3d6b9"), _rng.randf())
		_motes.append({"pos": to_local(at) + Vector3.UP * 0.06 + radial * spread,
			"velocity": radial * speed + drift.limit_length(4.0) + Vector3.UP * _rng.randf_range(0.5, 1.1),
			"size": _rng.randf_range(0.19, 0.36) * (0.70 + 0.79 * strength),
			"tint": tint.srgb_to_linear(), "seed": _rng.randf(), "life": _rng.randf_range(0.34, 0.72), "age": 0.0})
	set_process(true)

func landing_dust_burst(origin: Vector3, ring_radius: float, intensity: float = 1.0) -> void:
	var s := clampf(intensity, 0.25, 2.5)
	var ring_count := ceili(48.0 * s)
	var plume_count := ceili(16.0 * s)
	var total := ring_count + plume_count
	while _motes.size() + total > MAX_DUST:
		_motes.pop_front()
	var local_origin := to_local(origin)
	var r := maxf(ring_radius, 0.35)
	for i in ring_count:
		var angle := (float(i) / float(ring_count)) * TAU + _rng.randf_range(-0.18, 0.18)
		var outward := Vector3(cos(angle), 0.0, sin(angle))
		var tangent := Vector3(-outward.z, 0.0, outward.x)
		var spawn_r := r * _rng.randf_range(0.84, 1.18)
		var tint := Color("#8f846b").lerp(Color("#efe2c6"), _rng.randf())
		_motes.append({
			"pos": local_origin + outward * spawn_r + Vector3.UP * _rng.randf_range(0.08, 0.48),
			"velocity": outward * _rng.randf_range(3.2, 7.2) * s + tangent * _rng.randf_range(-1.2, 1.2) + Vector3.UP * _rng.randf_range(1.4, 3.6) * s,
			"size": _rng.randf_range(0.45, 0.85) * (1.8 + 0.95 * s),
			"tint": tint.srgb_to_linear(),
			"seed": _rng.randf(),
			"life": _rng.randf_range(0.95, 1.85),
			"age": 0.0,
		})
	for i in plume_count:
		var angle := (float(i) / float(plume_count)) * TAU + _rng.randf_range(-0.25, 0.25)
		var outward := Vector3(cos(angle), 0.0, sin(angle))
		var spawn_r := r * _rng.randf_range(0.45, 0.85)
		var tint := Color("#9b9077").lerp(Color("#f3e7ce"), _rng.randf())
		_motes.append({
			"pos": local_origin + outward * spawn_r + Vector3.UP * _rng.randf_range(0.20, 0.70),
			"velocity": outward * _rng.randf_range(1.4, 3.4) * s + Vector3.UP * _rng.randf_range(2.2, 4.4) * s,
			"size": _rng.randf_range(0.50, 0.92) * (1.9 + 0.85 * s),
			"tint": tint.srgb_to_linear(),
			"seed": _rng.randf(),
			"life": _rng.randf_range(1.10, 2.05),
			"age": 0.0,
		})
	set_process(true)

func harvest_chips(at: Vector3, resource_color: Color, drop_count: int) -> void:
	if drop_count <= 0:
		return
	var count := 12 + mini(drop_count, 5) * 2
	while _chips.size() + count > MAX_HARVEST_CHIPS:
		_chips.pop_front()
	var origin := to_local(at) + Vector3.UP * 0.65
	var phase := _rng.randf_range(0.0, TAU)
	for i in count:
		var angle := phase + float(i) * TAU / count + _rng.randf_range(-0.24, 0.24)
		var radial := Vector3(cos(angle), 0.0, sin(angle))
		var size := _rng.randf_range(0.07, 0.16)
		var fleck := Color("#e4b586") if _rng.randf() < 0.5 else Color("#99aebd")
		var tint := resource_color.lerp(fleck, _rng.randf_range(0.14, 0.24) if i % 5 == 0 else 0.03)
		tint = tint.lightened(_rng.randf_range(0.02, 0.14)) if i % 3 == 0 else tint.darkened(_rng.randf_range(0.0, 0.14))
		_chips.append({
			"origin": origin + radial * _rng.randf_range(0.02, 0.28),
			"velocity": radial * _rng.randf_range(1.7, 4.1) + Vector3.UP * _rng.randf_range(2.4, 4.6),
			"shape": Vector3(1.0, _rng.randf_range(0.55, 1.2), _rng.randf_range(0.60, 1.05)) * size,
			"rotation": Vector3(_rng.randf_range(0.0, TAU), angle, _rng.randf_range(0.0, TAU)),
			"spin": Vector3(_rng.randf_range(-11.0, 11.0), _rng.randf_range(-11.0, 11.0), _rng.randf_range(-11.0, 11.0)),
			"tint": tint.srgb_to_linear(), "life": _rng.randf_range(0.42, 0.82), "age": 0.0,
		})
	set_process(true)

# Sharp, pale splinters on every break. Filled vessels also throw a low crown of coloured drops.
func vial_shatter(at: Vector3, liquid: Color, units: float) -> void:
	var drops := 0 if units <= 0.0 else 10 + ceili(minf(units, 3.0) * 6.0)
	var count := 7 + drops
	while _chips.size() + count > MAX_HARVEST_CHIPS:
		_chips.pop_front()
	var origin := to_local(at) + Vector3.UP * 0.06
	for i in count:
		var glass := i < 7
		var angle := i * 2.4 + _rng.randf_range(-0.15, 0.15)
		var outward := Vector3(cos(angle), 0, sin(angle))
		var tint := Color("#e5ffff") if glass else liquid.lerp(Color.WHITE, _rng.randf_range(0.12, 0.45))
		var size := Vector3(0.045, 0.13, 0.035) if glass else Vector3(0.095, 0.12, 0.095)
		_chips.append({"origin": origin + outward * 0.07,
			"velocity": outward * _rng.randf_range(1.4, 4.0) + Vector3.UP * _rng.randf_range(2.0, 3.4),
			"shape": size * _rng.randf_range(0.65, 1.3),
			"rotation": Vector3(0, angle, 0.4), "spin": Vector3(6, 2, -3) if glass else Vector3.ZERO,
			"tint": tint.srgb_to_linear(), "life": _rng.randf_range(0.29, 0.49), "age": 0.0})
	set_process(true)

func combustion_burst(at: Vector3, radius: float, explosive: bool) -> void:
	if _water_depth.is_valid() and float(_water_depth.call(at.x, at.z)) > 0.0 and at.y <= _water_level:
		return
	var count := 90 if explosive else 32
	for i in count:
		var direction := Vector3.FORWARD.rotated(Vector3.UP, _rng.randf_range(0.0, TAU))
		var start := at + direction * _rng.randf_range(0.03, radius * 0.35)
		var speed := radius * _rng.randf_range(0.75, 2.6)
		var lift := _rng.randf_range(1.5, 6.0) if explosive else _rng.randf_range(0.7, 2.2)
		_fire_mote(start, direction * speed + Vector3.UP * lift, _rng.randf_range(0.09, 0.29), _rng.randf_range(0.24, 0.73), 8.0)
	if radius <= 0.0:
		_emit_flash_light(at + Vector3.UP * 0.65, 4.6 if explosive else 3.4, 2.2 if explosive else 1.5, 0.48 if explosive else 0.34)
		return
	var can_burn_grass := _front_can_burn_grass(at, radius)
	if can_burn_grass:
		var ground_y := float(_height.call(at.x, at.z)) if _height.is_valid() else at.y
		var light_at := Vector3(at.x, ground_y + 1.15, at.z)
		_emit_front_light(light_at, radius, 2.9 if explosive else 2.2)
	else:
		_emit_flash_light(at + Vector3.UP * 0.55, clampf(radius * 1.5 + 2.0, 3.0, 5.2), 2.1 if explosive else 1.4, 0.45 if explosive else 0.30)
	if _fronts.size() >= MAX_TERRAIN_SCORCH:
		_fronts.pop_front()
	_fronts.append({"at": at, "radius": radius, "age": 0.0, "credit": 0.0, "phase": _rng.randf(),
		"lengths": FireFront.contour_lengths(at)})
	_stamp_terrain_scorch(at, radius)
	get_tree().call_group("burnable_grass", "scorch", at, radius)

func _front_can_burn_grass(at: Vector3, radius: float) -> bool:
	if radius <= 0.0:
		return false
	if _can_burn_point(at, at.y, radius):
		return true
	for ring in [0.45, 0.80]:
		var r := radius * float(ring)
		for k in 8:
			var ang := float(k) * TAU / 8.0
			var sample := Vector3(at.x + cos(ang) * r, at.y, at.z + sin(ang) * r)
			if _can_burn_point(sample, at.y, radius):
				return true
	return false

func _can_burn_point(sample: Vector3, center_y: float, radius: float) -> bool:
	var p := sample
	if _height.is_valid():
		p.y = float(_height.call(p.x, p.z))
		if absf(p.y - center_y) >= radius * 0.96:
			return false
	if _turf.is_valid() and int(_turf.call(p)) != TurfMap.TurfType.GRASS:
		return false
	return true

func _stamp_terrain_scorch(at: Vector3, radius: float) -> void:
	if _terrain == null or radius <= 0.0:
		return
	_scorch_stamps[_next_scorch_stamp] = Vector4(at.x, at.y, at.z, radius)
	_scorch_times[_next_scorch_stamp] = _scorch_elapsed
	_scorch_spread_remaining = maxf(_scorch_spread_remaining, FireFront.DURATION)
	_scorch_count = mini(_scorch_count + 1, MAX_TERRAIN_SCORCH)
	_next_scorch_stamp = (_next_scorch_stamp + 1) % MAX_TERRAIN_SCORCH
	_terrain.set_shader_parameter("scorch_stamps", _scorch_stamps)
	_terrain.set_shader_parameter("scorch_times", _scorch_times)
	_terrain.set_shader_parameter("scorch_count", _scorch_count)

# Distribute samples around the entire moving perimeter even at a low frame rate.
func _advance_fire_fronts(delta: float) -> void:
	for i in range(_fronts.size() - 1, -1, -1):
		var front := _fronts[i]
		front.age += delta
		var radius: float = front.radius
		var t: float = front.age / FireFront.DURATION
		if t >= 1.0:
			_fronts.remove_at(i)
			continue
		var reach := radius * FireFront.spread(t)
		var lengths: PackedFloat32Array = front.lengths
		var perimeter := reach * lengths[-1]
		front.credit += delta * perimeter * FLAMES_PER_METRE_PER_SECOND * (1.0 - smoothstep(0.75, 1.0, t))
		var count := floori(front.credit)
		front.credit -= count
		var center: Vector3 = front.at
		for j in mini(count, MAX_FRONT_EMISSIONS_PER_FRAME):
			front.phase = fposmod(float(front.phase) + 0.618034, 1.0)
			var angle := FireFront.contour_angle(lengths, front.phase)
			var radial := Vector3(cos(angle), 0, sin(angle))
			var distance := reach * FireFront.edge(angle, center) * _rng.randf_range(0.92, 1.01)
			var point := center + radial * distance
			if _height.is_valid():
				point.y = _height.call(point.x, point.z)
				# Intersect this spherical burn with the local ground elevation.
				var dy := point.y - center.y
				if absf(dy) >= distance:
					continue
				point = center + radial * sqrt(distance * distance - dy * dy)
				point.y = _height.call(point.x, point.z)
				if absf(point.distance_to(center) - distance) > 0.24:
					continue
			if _turf.is_valid() and int(_turf.call(point)) != TurfMap.TurfType.GRASS:
				continue
			# Keep the flame foot inside the turf. Only embers break away and rise.
			var width := _rng.randf_range(0.16, 0.27)
			_fire_mote(point, Vector3.ZERO, width, _rng.randf_range(0.31, 0.50), 0.0, true)
			if _rng.randf() < 0.38:
				_fire_mote(point + Vector3.UP * width, radial * 0.12 + Vector3.UP * _rng.randf_range(0.7, 1.4),
					width * 0.7, _rng.randf_range(0.42, 0.70), 0.65)

func actor_flames(at: Vector3, width: float, strength: float, emit_light := true) -> void:
	if emit_light:
		_emit_actor_light(at + Vector3.UP * 0.95, clampf(3.2 + width * 2.0, 3.6, 6.0), clampf(1.5 + strength * 0.65, 1.6, 2.5), 0.72)
	for i in ceili(strength * 4.0):
		var radial := Vector3.FORWARD.rotated(Vector3.UP, _rng.randf_range(0.0, TAU))
		var start := at + radial * width * _rng.randf_range(0.4, 1.0)
		_fire_mote(start, radial * 0.24 + Vector3.UP * _rng.randf_range(0.8, 2.2),
			_rng.randf_range(0.08, 0.19), _rng.randf_range(0.20, 0.45), -0.8)

func _evict_weakest_fire_light() -> void:
	if _fire_lights.size() < MAX_FIRE_LIGHTS:
		return
	var weakest_idx := 0
	var weakest_score := INF
	for i in _fire_lights.size():
		var e := _fire_lights[i]
		var rem_ratio := clampf((float(e.life) - float(e.age)) / maxf(float(e.life), 0.01), 0.0, 1.0)
		var score := float(e.energy) * rem_ratio
		if String(e.get("kind", "")) == "front":
			score *= 1.5
		if score < weakest_score:
			weakest_score = score
			weakest_idx = i
	_fire_lights.remove_at(weakest_idx)

func _emit_front_light(at: Vector3, radius: float, energy: float) -> void:
	if not is_inside_tree():
		return
	var local_pos := to_local(at)
	_evict_weakest_fire_light()
	_fire_lights.append({
		"kind": "front",
		"pos": local_pos,
		"target_pos": local_pos,
		"range_start": clampf(radius * 0.65 + 1.8, 2.4, 4.4),
		"range_end": clampf(radius * 1.45 + 2.8, 4.0, 9.0),
		"range": clampf(radius * 0.65 + 1.8, 2.4, 4.4),
		"energy": energy,
		"spread_duration": FireFront.DURATION,
		"life": FireFront.DURATION + 0.65,
		"age": 0.0,
		"phase": _rng.randf_range(0.0, TAU),
	})
	set_process(true)

func _emit_flash_light(at: Vector3, light_range: float, energy: float, duration: float) -> void:
	if not is_inside_tree():
		return
	var local_pos := to_local(at)
	_evict_weakest_fire_light()
	_fire_lights.append({
		"kind": "flash",
		"pos": local_pos,
		"target_pos": local_pos,
		"range": light_range,
		"energy": energy,
		"life": maxf(duration, 0.16),
		"age": 0.0,
		"phase": _rng.randf_range(0.0, TAU),
	})
	set_process(true)

func _emit_actor_light(at: Vector3, light_range: float, energy: float, duration: float) -> void:
	if not is_inside_tree():
		return
	var local_pos := to_local(at)
	for entry in _fire_lights:
		if String(entry.get("kind", "")) != "actor":
			continue
		if (entry.target_pos as Vector3).distance_to(local_pos) < 3.0:
			entry.target_pos = local_pos
			entry.range = maxf(float(entry.range), light_range)
			entry.energy = maxf(float(entry.energy), energy)
			entry.life = maxf(float(entry.life), float(entry.age) + duration)
			set_process(true)
			return
	_evict_weakest_fire_light()
	_fire_lights.append({
		"kind": "actor",
		"pos": local_pos,
		"target_pos": local_pos,
		"range": light_range,
		"energy": energy,
		"life": maxf(duration, 0.25),
		"age": 0.0,
		"phase": _rng.randf_range(0.0, TAU),
	})
	set_process(true)

func _update_fire_lights(delta: float) -> void:
	_fire_light_clock += delta
	var follow_t := 1.0 - exp(-10.0 * delta)
	for i in range(_fire_lights.size() - 1, -1, -1):
		var entry := _fire_lights[i]
		entry.age = float(entry.age) + delta
		if float(entry.age) >= float(entry.life):
			_fire_lights.remove_at(i)
	for i in _fire_light_pool.size():
		var fl := _fire_light_pool[i]
		if i < _fire_lights.size():
			var entry := _fire_lights[i]
			var kind := String(entry.get("kind", "actor"))
			var age := float(entry.age)
			var life := maxf(float(entry.life), 0.001)
			var phase := float(entry.phase)
			var flick := 1.0 + 0.055 * sin(_fire_light_clock * 5.7 + phase) + 0.025 * sin(_fire_light_clock * 12.3 + phase * 1.7)
			if kind == "front":
				var spread_dur := maxf(float(entry.spread_duration), 0.1)
				var spread_t := clampf(age / spread_dur, 0.0, 1.0)
				var spread_curve := FireFront.spread(spread_t)
				var fade_in := smoothstep(0.0, 0.14, age)
				var tail_start := spread_dur * 0.65
				var tail_t := clampf((age - tail_start) / maxf(life - tail_start, 0.1), 0.0, 1.0)
				var fade_out := pow(1.0 - smoothstep(0.0, 1.0, tail_t), 1.65)
				var cur_range := lerpf(float(entry.range_start), float(entry.range_end), spread_curve) * (0.72 + 0.28 * fade_out)
				var sway := Vector3(
					sin(_fire_light_clock * 3.1 + phase),
					0.35 * sin(_fire_light_clock * 4.7 + phase),
					cos(_fire_light_clock * 2.7 + phase)
				) * (0.10 * spread_curve)
				fl.position = (entry.pos as Vector3) + sway
				fl.omni_range = cur_range
				fl.light_energy = float(entry.energy) * fade_in * fade_out * flick
			elif kind == "flash":
				var t := clampf(age / life, 0.0, 1.0)
				var fade := pow(1.0 - t, 1.8)
				fl.position = entry.pos
				fl.omni_range = float(entry.range) * (0.65 + 0.35 * fade)
				fl.light_energy = float(entry.energy) * fade
			else:
				entry.pos = (entry.pos as Vector3).lerp(entry.target_pos as Vector3, follow_t)
				var rem := maxf(0.0, life - age)
				var fade := pow(clampf(rem / 0.55, 0.0, 1.0), 1.5)
				var fade_in := smoothstep(0.0, 0.10, age)
				fl.position = entry.pos
				fl.omni_range = float(entry.range) * (0.78 + 0.22 * fade)
				fl.light_energy = float(entry.energy) * fade_in * fade * flick
			fl.visible = fl.light_energy > 0.008
		else:
			fl.visible = false

func _fire_mote(at: Vector3, velocity: Vector3, size: float, duration: float, gravity: float, rooted := false) -> void:
	if _embers.size() >= MAX_FIRE:
		_embers.pop_front()
	_embers.append({"origin": to_local(at), "velocity": velocity, "size": size, "life": duration, "age": 0.0, "gravity": gravity, "rooted": rooted,
		"angle": _rng.randf_range(0.0, TAU)})
	set_process(true)

func _update_fire(delta: float) -> void:
	for i in range(_embers.size() - 1, -1, -1):
		var ember := _embers[i]
		ember.age += delta
		if ember.age >= ember.life:
			_embers.remove_at(i)
	for i in _embers.size():
		var ember := _embers[i]
		var age: float = ember.age
		var progress: float = age / ember.life
		var pose: Transform3D
		var tint: Color
		if ember.rooted:
			pose = _rooted_flame_pose(ember, progress)
			tint = Color("#ffb52d").lerp(Color("#c44c1d"), smoothstep(0.45, 1.0, progress))
		else:
			var position: Vector3 = ember.origin + ember.velocity * age - Vector3.UP * (0.5 * ember.gravity * age * age)
			var size: float = ember.size * (1.0 - 0.85 * progress)
			var basis := Basis(Vector3.FORWARD, ember.angle + age * 4.0).scaled(Vector3(size, size * 1.6, size))
			pose = Transform3D(basis, position)
			tint = Color("#ffff80").lerp(Color("#ff831a"), smoothstep(0.0, 0.65, progress))
			tint = tint.lerp(Color("#666263"), smoothstep(0.58, 0.98, progress))
		_fire.set_instance_transform(i, pose)
		_fire.set_instance_color(i, tint.srgb_to_linear())
	_fire.visible_instance_count = _embers.size()

static func _rooted_flame_pose(ember: Dictionary, progress: float) -> Transform3D:
	var flicker := 0.85 + 0.15 * sin(float(ember.age) * 26.0 + float(ember.angle))
	var height: float = ember.size * 2.2 * flicker * (1.0 - smoothstep(0.38, 1.0, progress))
	var width: float = ember.size * (1.0 - smoothstep(0.62, 1.0, progress))
	var basis := Basis(Vector3.UP, ember.angle).scaled_local(Vector3(width, height, width))
	return Transform3D(basis, ember.origin + Vector3.UP * (0.5 * height - 0.045))


func _update_harvest_chips(delta: float) -> void:
	for i in range(_chips.size() - 1, -1, -1):
		var chip := _chips[i]
		chip.age += delta
		if chip.age >= chip.life:
			_chips.remove_at(i)
	for i in _chips.size():
		var chip := _chips[i]
		var t: float = chip.age
		var pos: Vector3 = chip.origin + chip.velocity * t - Vector3.UP * (6.5 * t * t)
		var size: Vector3 = chip.shape * (1.0 - smoothstep(0.60, 1.0, t / chip.life))
		var rotation: Vector3 = chip.rotation + chip.spin * t
		_chip_mesh.set_instance_transform(i, Transform3D(Basis.from_euler(rotation).scaled_local(size), pos))
		_chip_mesh.set_instance_color(i, chip.tint)
	_chip_mesh.visible_instance_count = _chips.size()

# Launch a broken crown of droplets from the contact point. Pick real landing
# surfaces so the same particles leave marks on slopes and stop at pond level.
func wet_splash(at: Vector3, radius: float, units: float) -> void:
	if radius <= 0.0 or units <= 0.0:
		return
	var start := at + Vector3.UP * 0.07
	if _water_depth.is_valid() and float(_water_depth.call(at.x, at.z)) > 0.0 and start.y < _water_level + 0.08:
		start.y = _water_level + 0.08
	var count := 44 + ceili(12.0 * minf(units, 3.0))
	var phase := _rng.randf_range(0.0, TAU)
	for i in count:
		var angle := phase + i * 2.39996
		var reach := radius * sqrt(_rng.randf_range(0.01, 1.0))
		var point := start + Vector3(cos(angle), 0.0, sin(angle)) * reach
		var query := PhysicsRayQueryParameters3D.create(point + Vector3.UP * 0.6, point + Vector3.DOWN * 8.0, 1 | 2)
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		var ground: Vector3 = hit.get("position", query.to)
		var normal: Vector3 = hit.get("normal", Vector3.UP)
		var mark := not hit.is_empty() and normal.y > 0.3
		if _water_depth.is_valid() and float(_water_depth.call(point.x, point.z)) > 0.0 and ground.y <= _water_level:
			ground.y = _water_level
			mark = false
		var duration := _rng.randf_range(0.26, 0.46) + reach * 0.05
		var velocity := (ground - start) / duration + Vector3.UP * (0.5 * GameConfig.GRAVITY * duration)
		_add_water_drop(start, ground, normal, mark, _rng.randf_range(0.075, 0.145), velocity, duration)

func wet_drip_from(source: Node3D) -> void:
	if not is_instance_valid(source):
		return
	var side := Vector3.FORWARD.rotated(Vector3.UP, _rng.randf_range(0.0, TAU))
	var size := _rng.randf_range(0.068, 0.11)
	var origin: Vector3 = source.wet_drip_origin(side, size * 1.3) if source.has_method("wet_drip_origin") else (source.global_position + Vector3.UP * 0.35 + side * (0.35 + size * 1.3))
	if origin.is_finite():
		wet_drip(origin, size, source)

func wet_drip(start: Vector3, size: float, source: Node3D = null) -> void:
	var water_below := _water_depth.is_valid() and float(_water_depth.call(start.x, start.z)) > 0.0
	if water_below and start.y <= _water_level:
		return
	var exclude: Array[RID] = []
	if is_instance_valid(source) and source is CollisionObject3D:
		exclude.append(source.get_rid())
	var query := PhysicsRayQueryParameters3D.create(start, start + Vector3.DOWN * 8.0, 1 | 2, exclude)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	var splash := not hit.is_empty()
	var ground: Vector3 = hit.position if splash else query.to
	if water_below and ground.y <= _water_level:
		ground.y = _water_level
		splash = false
	var normal: Vector3 = hit.normal if splash else Vector3.UP
	var duration := sqrt(2.0 * maxf(0.0, start.y - ground.y) / GameConfig.GRAVITY)
	_add_water_drop(start, ground, normal, splash and normal.y > 0.30, size, Vector3.ZERO, duration, source)

func _add_water_drop(start: Vector3, ground: Vector3, normal: Vector3, mark: bool, size: float, velocity: Vector3, duration: float, source: Node3D = null) -> void:
	if _drops.size() >= MAX_WATER_DROPS:
		_drops.pop_front()
	var is_foam := _rng.randf() < 0.30
	var srgb_tint := Color(0.96, 0.995, 1.0, 0.78) if is_foam else Color(0.76, 0.95, 1.0, 0.56).lerp(Color(0.92, 0.985, 1.0, 0.68), _rng.randf())
	_drops.append({
		"origin": to_local(start), "landing": to_local(ground), "normal": (global_basis.inverse() * normal).normalized(),
		"mark": mark, "velocity": global_basis.inverse() * velocity, "duration": duration,
		"size": size * (0.80 if is_foam else 1.0), "age": 0.0, "source": weakref(source) if is_instance_valid(source) else null,
		"tint": srgb_tint.srgb_to_linear(),
	})
	set_process(true)

func _update_wet_particles(delta: float) -> void:
	for i in range(_marks.size() - 1, -1, -1):
		_marks[i].age += delta
		if _marks[i].age >= MARK_LIFE:
			_marks.remove_at(i)
	for i in range(_drops.size() - 1, -1, -1):
		var drop := _drops[i]
		drop.age += delta
		var pos: Vector3 = drop.origin + drop.velocity * drop.age + Vector3.DOWN * (0.5 * GameConfig.GRAVITY * drop.age * drop.age)
		var source: Object = drop.source.get_ref() if drop.source != null else null
		if is_instance_valid(source) and source.has_method("blocks_wet_drip") and source.blocks_wet_drip(to_global(pos), float(drop.size) * 0.75):
			_drops.remove_at(i)
			continue
		if drop.age >= drop.duration:
			if drop.mark:
				_place_wet_mark(drop.landing, drop.normal, drop.size)
			_drops.remove_at(i)
	for i in _drops.size():
		var drop := _drops[i]
		var age: float = drop.age
		var pos: Vector3 = drop.origin + drop.velocity * age + Vector3.DOWN * (0.5 * GameConfig.GRAVITY * age * age)
		var vel_now: Vector3 = drop.velocity + Vector3.DOWN * (GameConfig.GRAVITY * age)
		var drop_basis := Basis.IDENTITY
		if vel_now.length_squared() > 0.04:
			var up_axis := vel_now.normalized()
			var ref_axis := Vector3.FORWARD if absf(up_axis.dot(Vector3.FORWARD)) < 0.95 else Vector3.RIGHT
			var x_axis := ref_axis.cross(up_axis).normalized()
			var z_axis := up_axis.cross(x_axis).normalized()
			drop_basis = Basis(x_axis, up_axis, z_axis)
		var stretch := clampf(1.0 + vel_now.length() * 0.06, 1.0, 1.55)
		var drop_scale := Vector3(1.0, stretch, 1.0) * float(drop.size)
		_drop_mesh.set_instance_transform(i, Transform3D(drop_basis.scaled_local(drop_scale), pos))
		var progress := clampf(age / maxf(0.001, float(drop.duration)), 0.0, 1.0)
		var fade := 1.0 - smoothstep(0.70, 1.0, progress)
		var col: Color = drop.tint
		col.a *= fade
		_drop_mesh.set_instance_color(i, col)
	_drop_mesh.visible_instance_count = _drops.size()
	for i in _marks.size():
		var mark := _marks[i]
		var t: float = mark.age / MARK_LIFE
		var scale: float = lerpf(0.65, 1.0, smoothstep(0.0, 0.25, t))
		_mark_mesh.set_instance_transform(i, mark.transform.scaled_local(Vector3(scale, scale, 1.0)))
		_mark_mesh.set_instance_custom_data(i, Color(0.39 * (1.0 - smoothstep(0.15, 1.0, t)), 0.0, 0.0))
	_mark_mesh.visible_instance_count = _marks.size()

func _place_wet_mark(landing: Vector3, normal: Vector3, drop_size: float) -> void:
	if _marks.size() >= MAX_WET_MARKS:
		_marks.pop_front()
	var tangent := Vector3.BACK.cross(normal).normalized()
	var bitangent := normal.cross(tangent)
	var size := drop_size * 2.8
	var mark_basis := Basis(tangent * size, bitangent * size, normal)
	_marks.append({"transform": Transform3D(mark_basis, landing + normal * 0.018), "age": 0.0})

func wake_wave(at: Vector3) -> void:
	if _waves.size() >= MAX_WAVES:
		_waves.pop_front()
	_waves.append({"center": Vector2(at.x, at.z), "age": 0.0})
	set_process(true)

func ember_ash(at: Vector3, radius := 0.8, strength := 1.0) -> void:
	var s := clampf(strength, 0.2, 2.0)
	var ash_count := ceili(5.0 * s)
	while _motes.size() + ash_count > MAX_DUST:
		_motes.pop_front()
	for _i in ash_count:
		var radial := Vector3.FORWARD.rotated(Vector3.UP, _rng.randf_range(0.0, TAU))
		var offset := radial * _rng.randf_range(0.05, radius)
		var tint := Color("#4e4a49").lerp(Color("#8c8886"), _rng.randf())
		_motes.append({
			"pos": to_local(at + offset),
			"velocity": radial * _rng.randf_range(0.15, 0.65) + Vector3.UP * _rng.randf_range(0.8, 1.7),
			"size": _rng.randf_range(0.12, 0.24) * (0.75 + 0.35 * s),
			"tint": tint.srgb_to_linear(),
			"seed": _rng.randf(),
			"life": _rng.randf_range(0.55, 1.05),
			"age": 0.0,
		})
	var spark_count := ceili(4.0 * s)
	for _i in spark_count:
		var radial := Vector3.FORWARD.rotated(Vector3.UP, _rng.randf_range(0.0, TAU))
		var start := at + radial * _rng.randf_range(0.05, radius * 0.9)
		_fire_mote(
			start,
			radial * _rng.randf_range(0.15, 0.55) + Vector3.UP * _rng.randf_range(1.1, 2.4),
			_rng.randf_range(0.05, 0.11),
			_rng.randf_range(0.45, 0.85),
			-0.45
		)
	set_process(true)

func water_quench_smoke(at: Vector3, intensity: float = 1.0) -> void:
	var s := clampf(intensity, 0.25, 2.5)
	var count := clampi(roundi(10.0 * s), 5, 24)
	while _quench_smokes.size() + count > MAX_QUENCH_SMOKE:
		_quench_smokes.pop_front()
	var base_y := maxf(at.y, _water_level + 0.06) if _water_depth.is_valid() else at.y + 0.06
	var origin := Vector3(at.x, base_y, at.z)
	for _i in count:
		var ang := _rng.randf_range(0.0, TAU)
		var radial := Vector3(cos(ang), 0.0, sin(ang))
		var spread := _rng.randf_range(0.05, 0.34 * s)
		var start_pos := to_local(origin + radial * spread + Vector3.UP * _rng.randf_range(0.02, 0.22))
		var start_size := _rng.randf_range(0.24, 0.42) * (0.75 + 0.32 * s)
		var end_size := start_size * _rng.randf_range(2.2, 3.1)
		_quench_smokes.append({
			"pos": start_pos,
			"velocity": radial * _rng.randf_range(0.22, 0.72) * s + Vector3.UP * _rng.randf_range(1.15, 2.25) * (0.82 + 0.22 * s),
			"curl_phase": _rng.randf_range(0.0, TAU),
			"curl_freq": _rng.randf_range(2.2, 3.8),
			"curl_amp": _rng.randf_range(0.18, 0.42),
			"start_size": start_size,
			"end_size": end_size,
			"seed": _rng.randf(),
			"life": _rng.randf_range(0.95, 1.65),
			"age": 0.0,
		})
	set_process(true)

func _update_quench_smoke(delta: float) -> void:
	var dark_start := Color(0.08, 0.08, 0.10).srgb_to_linear()
	var dark_end := Color(0.16, 0.16, 0.18).srgb_to_linear()
	for i in range(_quench_smokes.size() - 1, -1, -1):
		var q := _quench_smokes[i]
		q.age = float(q.age) + delta
		if float(q.age) >= float(q.life):
			_quench_smokes.remove_at(i)
			continue
		var age: float = q.age
		var curl := Vector3(
			sin(age * float(q.curl_freq) + float(q.curl_phase)),
			0.0,
			cos(age * float(q.curl_freq) * 0.85 + float(q.curl_phase))
		) * float(q.curl_amp)
		q.pos = (q.pos as Vector3) + ((q.velocity as Vector3) + curl) * delta
		var vel: Vector3 = q.velocity
		q.velocity = Vector3(
			vel.x * exp(-2.1 * delta),
			maxf(0.45, vel.y * exp(-0.85 * delta)),
			vel.z * exp(-2.1 * delta)
		)
	for i in _quench_smokes.size():
		var q := _quench_smokes[i]
		var t: float = clampf(float(q.age) / maxf(float(q.life), 0.001), 0.0, 1.0)
		var sz: float = lerpf(float(q.start_size), float(q.end_size), 1.0 - pow(1.0 - t, 1.5))
		var tint := dark_start.lerp(dark_end, t)
		q["scale"] = sz
		q["tint"] = tint
		_quench_smoke_mesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3(1.12, 0.96, 1.0) * sz), q.pos))
		_quench_smoke_mesh.set_instance_color(i, tint)
		_quench_smoke_mesh.set_instance_custom_data(i, Color(t, float(q.seed), 0.0, 0.0))
	_quench_smoke_mesh.visible_instance_count = _quench_smokes.size()

func _get_world_daylight() -> float:
	if _daylight_override >= 0.0:
		return clampf(_daylight_override, 0.0, 1.0)
	return clampf(DayNightController.current_daylight, 0.0, 1.0)

func _get_night_factor() -> float:
	var daylight := _get_world_daylight()
	return 1.0 - smoothstep(0.18, 0.58, daylight)

func _resolve_ambient_anchor() -> Variant:
	if not is_inside_tree():
		return null
	var tree := get_tree()
	if tree == null:
		return null
	var player := tree.get_first_node_in_group("player") as Node3D
	if player != null and is_instance_valid(player) and player.is_inside_tree():
		return player.global_position
	var vp := get_viewport()
	if vp != null:
		var cam := vp.get_camera_3d()
		if cam != null and is_instance_valid(cam):
			return cam.global_position
	return null

func _update_ambient_particles(delta: float) -> void:
	var anchor_val: Variant = _resolve_ambient_anchor()
	var has_anchor := anchor_val is Vector3
	var anchor: Vector3 = anchor_val if has_anchor else Vector3.ZERO
	_update_ambient_spores(delta, has_anchor, anchor)
	_update_ambient_leaves(delta, has_anchor, anchor)

func _update_ambient_spores(delta: float, has_anchor: bool, anchor: Vector3) -> void:
	var night_factor := _get_night_factor()
	if has_anchor and _spores.size() < MAX_AMBIENT_SPORES:
		_spore_spawn_accum += delta * lerpf(5.0, 6.8, night_factor)
		var spawns := mini(floori(_spore_spawn_accum), 3)
		_spore_spawn_accum -= float(spawns)
		for _i in spawns:
			if _spores.size() >= MAX_AMBIENT_SPORES:
				break
			var ang := _rng.randf_range(0.0, TAU)
			var dist := sqrt(_rng.randf()) * AMBIENT_RADIUS
			var wx := anchor.x + cos(ang) * dist
			var wz := anchor.z + sin(ang) * dist
			if _water_depth.is_valid() and float(_water_depth.call(wx, wz)) > 0.02:
				continue
			var wy := float(_height.call(wx, wz)) if _height.is_valid() else anchor.y
			var world_pt := Vector3(wx, wy, wz)
			if _turf.is_valid() and int(_turf.call(world_pt)) != TurfMap.TurfType.GRASS and _rng.randf() < 0.72:
				continue
			var tint := Color("#e5f688").lerp(Color("#a8f5cc"), _rng.randf())
			var firefly_tint := Color("#e8ff70").lerp(Color("#b4ff66"), _rng.randf())
			_spores.append({
				"base": to_local(world_pt + Vector3.UP * _rng.randf_range(0.35, 2.25)),
				"drift": Vector3(_rng.randf_range(-0.22, 0.22), _rng.randf_range(-0.04, 0.08), _rng.randf_range(-0.22, 0.22)),
				"phase": _rng.randf_range(0.0, TAU),
				"bob_freq": _rng.randf_range(1.3, 2.4),
				"bob_amp": _rng.randf_range(0.10, 0.24),
				"blink_period": _rng.randf_range(2.2, 4.4),
				"blink_phase": _rng.randf_range(0.0, TAU),
				"size": _rng.randf_range(0.075, 0.145),
				"tint": tint.srgb_to_linear(),
				"firefly_tint": firefly_tint.srgb_to_linear(),
				"life": _rng.randf_range(4.2, 7.6),
				"age": 0.0,
			})
	var cull_sq := AMBIENT_CULL_RADIUS * AMBIENT_CULL_RADIUS
	var anchor_local := to_local(anchor) if has_anchor else Vector3.ZERO
	for i in range(_spores.size() - 1, -1, -1):
		var s := _spores[i]
		s.age += delta
		s.base += s.drift * delta
		if s.age >= s.life or (has_anchor and Vector2(s.base.x - anchor_local.x, s.base.z - anchor_local.z).length_squared() > cull_sq):
			_spores.remove_at(i)
	for i in _spores.size():
		var s := _spores[i]
		var age: float = s.age
		var t: float = age / s.life
		var fade := smoothstep(0.0, 0.22, t) * (1.0 - smoothstep(0.72, 1.0, t))
		var pulse := 0.72 + 0.28 * sin(age * 3.1 + float(s.phase))
		var blink_period: float = float(s.get("blink_period", 3.0))
		var blink_phase: float = float(s.get("blink_phase", s.phase))
		var blink_wave := 0.5 + 0.5 * sin(age * (TAU / maxf(blink_period, 0.5)) + blink_phase)
		var firefly_blink := pow(smoothstep(0.28, 0.92, blink_wave), 1.35)
		var active_pulse := lerpf(pulse, 0.14 + 0.86 * firefly_blink, night_factor)
		var bob := Vector3(
			sin(age * 0.9 + float(s.phase)) * 0.12,
			sin(age * float(s.bob_freq) + float(s.phase)) * float(s.bob_amp),
			cos(age * 0.8 + float(s.phase)) * 0.12
		)
		var pos: Vector3 = s.base + bob
		# Expand billboard gently at night so the soft fluorescent halo surrounds the tiny firefly core in mid-air.
		var sz: float = float(s.size) * lerpf(0.85 + 0.25 * pulse, 2.2 + 1.15 * firefly_blink, night_factor)
		var day_tint: Color = s.tint
		var night_tint: Color = s.get("firefly_tint", Color("#d4ff68").srgb_to_linear())
		var final_tint := day_tint.lerp(night_tint, night_factor)
		var opacity := fade * active_pulse * lerpf(0.72, 0.95, night_factor)
		var glow := night_factor * (0.28 + 0.72 * firefly_blink)
		s["glow"] = glow
		s["scale"] = sz
		_spore_mesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ONE * sz), pos))
		_spore_mesh.set_instance_color(i, final_tint)
		_spore_mesh.set_instance_custom_data(i, Color(opacity, glow, 0.0, 0.0))
	_spore_mesh.visible_instance_count = _spores.size()

func _update_ambient_leaves(delta: float, has_anchor: bool, anchor: Vector3) -> void:
	if has_anchor and _leaves.size() < MAX_AMBIENT_LEAVES:
		_leaf_spawn_accum += delta * 2.4
		var spawns := mini(floori(_leaf_spawn_accum), 2)
		_leaf_spawn_accum -= float(spawns)
		for _i in spawns:
			if _leaves.size() >= MAX_AMBIENT_LEAVES:
				break
			var ang := _rng.randf_range(0.0, TAU)
			var dist := 1.8 + sqrt(_rng.randf()) * (AMBIENT_RADIUS - 1.8)
			var wx := anchor.x + cos(ang) * dist
			var wz := anchor.z + sin(ang) * dist
			var ground_y := float(_height.call(wx, wz)) if _height.is_valid() else anchor.y
			if _water_depth.is_valid() and float(_water_depth.call(wx, wz)) > 0.05:
				ground_y = maxf(ground_y, _water_level)
			var palette := [Color("#5c9342"), Color("#7da64b"), Color("#9cb64c"), Color("#c5a44d")]
			var tint: Color = palette[_rng.randi_range(0, palette.size() - 1)]
			var start_local := to_local(Vector3(wx, ground_y + _rng.randf_range(3.2, 6.2), wz))
			var floor_local_y := to_local(Vector3(wx, ground_y + 0.03, wz)).y
			_leaves.append({
				"pos": start_local,
				"floor_y": floor_local_y,
				"drift": Vector3(_rng.randf_range(-0.38, 0.38), -_rng.randf_range(0.55, 0.98), _rng.randf_range(-0.38, 0.38)),
				"sway_phase": _rng.randf_range(0.0, TAU),
				"sway_freq": _rng.randf_range(1.6, 2.8),
				"rot": Vector3(_rng.randf_range(0.0, TAU), _rng.randf_range(0.0, TAU), _rng.randf_range(0.0, TAU)),
				"spin": Vector3(_rng.randf_range(-2.6, 2.6), _rng.randf_range(-2.2, 2.2), _rng.randf_range(-2.8, 2.8)),
				"scale": _rng.randf_range(0.75, 1.3),
				"tint": tint.srgb_to_linear(),
				"age": 0.0,
				"landed_age": 0.0,
				"life": _rng.randf_range(6.5, 10.0),
			})
	for i in range(_leaves.size() - 1, -1, -1):
		var lf := _leaves[i]
		lf.age += delta
		if lf.pos.y > lf.floor_y:
			var sway := sin(float(lf.age) * float(lf.sway_freq) + float(lf.sway_phase)) * 0.45
			lf.pos += (lf.drift + Vector3(sway, 0.0, sway * 0.6)) * delta
			lf.rot += lf.spin * delta
			if lf.pos.y <= lf.floor_y:
				lf.pos.y = lf.floor_y
		else:
			lf.landed_age += delta
		if lf.age >= lf.life or lf.landed_age >= 1.1:
			_leaves.remove_at(i)
	for i in _leaves.size():
		var lf := _leaves[i]
		var shrink := 1.0 - smoothstep(0.4, 1.1, float(lf.landed_age))
		var sc: float = lf.scale * shrink
		_leaf_mesh.set_instance_transform(i, Transform3D(Basis.from_euler(lf.rot).scaled_local(Vector3.ONE * sc), lf.pos))
		_leaf_mesh.set_instance_color(i, lf.tint)
	_leaf_mesh.visible_instance_count = _leaves.size()

func _process(delta: float) -> void:
	if _scorch_spread_remaining > 0.0:
		_scorch_elapsed += delta
		_scorch_spread_remaining = maxf(0.0, _scorch_spread_remaining - delta)
		_terrain.set_shader_parameter("scorch_elapsed", _scorch_elapsed)
	for i in range(_motes.size() - 1, -1, -1):
		var m := _motes[i]
		m.age += delta
		if m.age >= m.life:
			_motes.remove_at(i)
			continue
		m.pos += m.velocity * delta
		m.velocity *= exp(-2.8 * delta)
	for i in _motes.size():
		var m := _motes[i]
		var t: float = m.age / m.life
		var size: float = m.size * (0.55 + 0.45 * smoothstep(0, 0.2, t)) * (1.0 - smoothstep(0.4, 1.0, t))
		_cloud.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3(1.26, 0.82, 1.0) * size), m.pos))
		_cloud.set_instance_color(i, m.tint)
		_cloud.set_instance_custom_data(i, Color(t, m.seed, 0, 0))
	_cloud.visible_instance_count = _motes.size()
	if not _waves.is_empty():
		var bands := PackedVector4Array()
		bands.resize(MAX_WAVES)
		for i in range(_waves.size()-1, -1, -1):
			var wave := _waves[i]
			wave.age += delta
			var t := clampf(float(wave.age) / WAVE_TIME, 0.0, 1.0)
			if t >= 1.0:
				_waves.remove_at(i)
				continue
			var center: Vector2 = wave.center
			bands[i] = Vector4(center.x, center.y, WAVE_RADIUS * (1.0 - pow(1.0 - t, 1.35)), 1.0 - smoothstep(0.25, 1.0, t))
		if _terrain != null:
			_terrain.set_shader_parameter("wake_bands", bands)
			_terrain.set_shader_parameter("wake_active", not _waves.is_empty())
	if not _fronts.is_empty():
		_advance_fire_fronts(delta)
	if not _embers.is_empty():
		_update_fire(delta)
	if not _fire_lights.is_empty():
		_update_fire_lights(delta)
	elif not _fire_light_pool.is_empty():
		for fl in _fire_light_pool:
			fl.visible = false
	if not _chips.is_empty():
		_update_harvest_chips(delta)
	if not _drops.is_empty() or not _marks.is_empty():
		_update_wet_particles(delta)
	if not _quench_smokes.is_empty():
		_update_quench_smoke(delta)
	elif _quench_smoke_mesh.visible_instance_count != 0:
		_quench_smoke_mesh.visible_instance_count = 0
	if _ambient_enabled:
		_update_ambient_particles(delta)
	set_process(_ambient_enabled or not _fronts.is_empty() or _scorch_spread_remaining > 0.0 or not _embers.is_empty() or not _fire_lights.is_empty() or not _motes.is_empty() or not _waves.is_empty() or not _chips.is_empty()
		or not _drops.is_empty() or not _marks.is_empty() or not _quench_smokes.is_empty())
