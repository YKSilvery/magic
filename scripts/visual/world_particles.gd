extends Node3D

# Dust shares a single draw call. Recycle the oldest motes when many impacts overlap.
const FireFront := preload("res://scripts/visual/fire_front.gd")
const MAX_FIRE := 1024
const FLAMES_PER_METRE_PER_SECOND := 64.0
const MAX_FRONT_EMISSIONS_PER_FRAME := 64
const MAX_TERRAIN_SCORCH := 32
const MAX_DUST := 192
const MAX_WAVES := 4
const MAX_HARVEST_CHIPS := 144
const MAX_WATER_DROPS := 48
const MAX_WET_MARKS := 96
const MARK_LIFE := 1.75
const WAVE_TIME := 1.35
const WAVE_RADIUS := 20.0
var _fronts: Array[Dictionary] = []
var _height: Callable
var _turf: Callable
var _fire := MultiMesh.new()
var _embers: Array[Dictionary] = []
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
	add_to_group("world_particles")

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
	var drop := BoxMesh.new()
	drop.size = Vector3.ONE
	var water := StandardMaterial3D.new()
	water.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	water.vertex_color_use_as_albedo = true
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
	set_process(false)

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
		return
	if _fronts.size() >= MAX_TERRAIN_SCORCH:
		_fronts.pop_front()
	_fronts.append({"at": at, "radius": radius, "age": 0.0, "credit": 0.0, "phase": _rng.randf(),
		"lengths": FireFront.contour_lengths(at)})
	_stamp_terrain_scorch(at, radius)
	get_tree().call_group("burnable_grass", "scorch", at, radius)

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

func actor_flames(at: Vector3, width: float, strength: float) -> void:
	for i in ceili(strength * 4.0):
		var radial := Vector3.FORWARD.rotated(Vector3.UP, _rng.randf_range(0.0, TAU))
		var start := at + radial * width * _rng.randf_range(0.4, 1.0)
		_fire_mote(start, radial * 0.24 + Vector3.UP * _rng.randf_range(0.8, 2.2),
			_rng.randf_range(0.08, 0.19), _rng.randf_range(0.20, 0.45), -0.8)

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

func wet_drip_from(source: CharacterBody3D) -> void:
	var side := Vector3.FORWARD.rotated(Vector3.UP, _rng.randf_range(0.0, TAU))
	var size := _rng.randf_range(0.046, 0.077)
	var origin: Vector3 = source.wet_drip_origin(side, size * 1.3)
	if origin.is_finite():
		wet_drip(origin, size, source)

func wet_drip(start: Vector3, size: float, source: CharacterBody3D = null) -> void:
	var water_below := _water_depth.is_valid() and float(_water_depth.call(start.x, start.z)) > 0.0
	if water_below and start.y <= _water_level:
		return
	var query := PhysicsRayQueryParameters3D.create(start, start + Vector3.DOWN * 8.0, 1 | 2, [source.get_rid()] if is_instance_valid(source) else [])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	var splash := not hit.is_empty()
	var ground: Vector3 = hit.position if splash else query.to
	if water_below and ground.y <= _water_level:
		ground.y = _water_level
		splash = false
	if _drops.size() >= MAX_WATER_DROPS:
		_drops.pop_front()
	var origin := to_local(start)
	var landing := to_local(ground)
	var normal: Vector3 = (global_basis.inverse() * Vector3(hit.normal)).normalized() if splash else Vector3.UP
	_drops.append({
		"origin": origin, "landing": landing, "normal": normal, "mark": splash and normal.y > 0.30,
		"size": size, "age": 0.0, "source": weakref(source) if is_instance_valid(source) else null,
		"tint": Color("#4188e2").lerp(Color("#8fd5ff"), _rng.randf()).srgb_to_linear(),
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
		var pos: Vector3 = drop.origin + Vector3.DOWN * (0.5 * GameConfig.GRAVITY * drop.age * drop.age)
		var source: Object = drop.source.get_ref() if drop.source != null else null
		if is_instance_valid(source) and source.blocks_wet_drip(to_global(pos), float(drop.size) * 0.75):
			_drops.remove_at(i)
			continue
		if pos.y <= drop.landing.y:
			if drop.mark:
				_place_wet_mark(drop.landing, drop.normal, drop.size)
			_drops.remove_at(i)
	for i in _drops.size():
		var drop := _drops[i]
		var pos: Vector3 = drop.origin + Vector3.DOWN * (0.5 * GameConfig.GRAVITY * drop.age * drop.age)
		_drop_mesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3(1.0, 1.28, 1.0) * drop.size), pos))
		_drop_mesh.set_instance_color(i, drop.tint)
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
	if not _chips.is_empty():
		_update_harvest_chips(delta)
	if not _drops.is_empty() or not _marks.is_empty():
		_update_wet_particles(delta)
	set_process(not _fronts.is_empty() or _scorch_spread_remaining > 0.0 or not _embers.is_empty() or not _motes.is_empty() or not _waves.is_empty() or not _chips.is_empty()
		or not _drops.is_empty() or not _marks.is_empty())
