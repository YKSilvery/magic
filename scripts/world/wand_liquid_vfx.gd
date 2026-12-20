class_name WandLiquidVFX
extends RefCounted

const COMBUSTION := preload("res://scripts/interaction/combustion.gd")
const MIXTURE := preload("res://scripts/data/mixture.gd")


class _TimedAutoFree extends Node3D:
	var _lifetime: float = 0.5
	var _elapsed: float = 0.0
	var _light: OmniLight3D = null
	var _base_energy: float = 0.0
	var _light_fade_duration: float = 0.28

	func setup(p_lifetime: float, p_light: OmniLight3D = null, p_light_fade: float = 0.28) -> void:
		_lifetime = maxf(0.05, p_lifetime)
		_light = p_light
		_base_energy = p_light.light_energy if p_light != null else 0.0
		_light_fade_duration = maxf(0.05, p_light_fade)

	func _process(delta: float) -> void:
		_elapsed += delta
		if _light != null and is_instance_valid(_light):
			var lt := clampf(_elapsed / _light_fade_duration, 0.0, 1.0)
			_light.light_energy = _base_energy * (1.0 - lt)
		if _elapsed >= _lifetime:
			queue_free()


class _BeamFadeNode extends Node3D:
	var _fade_duration: float = 0.22
	var _total_lifetime: float = 0.40
	var _elapsed: float = 0.0
	var _meshes: Array[MeshInstance3D] = []
	var _materials: Array[StandardMaterial3D] = []
	var _base_alphas: Array[float] = []
	var _light: OmniLight3D = null
	var _base_energy: float = 0.0

	func setup(
		p_fade_duration: float,
		p_total_lifetime: float,
		p_meshes: Array[MeshInstance3D],
		p_materials: Array[StandardMaterial3D],
		p_light: OmniLight3D = null
	) -> void:
		_fade_duration = maxf(0.06, p_fade_duration)
		_total_lifetime = maxf(_fade_duration, p_total_lifetime)
		_meshes = p_meshes
		_materials = p_materials
		_base_alphas.clear()
		for mat in _materials:
			_base_alphas.append(mat.albedo_color.a)
		_light = p_light
		_base_energy = p_light.light_energy if p_light != null else 0.0

	func _process(delta: float) -> void:
		_elapsed += delta
		var t := clampf(_elapsed / _fade_duration, 0.0, 1.0)
		for m in _meshes:
			if is_instance_valid(m):
				# Only a straight cylinder has a local length axis. Scaling a swept
				# tube would pull its entire path back toward the muzzle.
				if m.mesh is CylinderMesh:
					var width_scale := lerpf(1.0, 0.12, t * t)
					m.scale = Vector3(width_scale, 1.0, width_scale)
				m.visible = t < 1.0
		for i in range(_materials.size()):
			var mat := _materials[i]
			if mat != null:
				var col := mat.albedo_color
				col.a = _base_alphas[i] * (1.0 - t)
				mat.albedo_color = col
		if _light != null and is_instance_valid(_light):
			_light.light_energy = _base_energy * (1.0 - t)
		if _elapsed >= _total_lifetime:
			queue_free()


class _NovaRingNode extends Node3D:
	var _duration: float = 0.35
	var _total_lifetime: float = 0.55
	var _elapsed: float = 0.0
	var _min_radius: float = 0.25
	var _max_radius: float = 3.0
	var _ring_root: Node3D = null
	var _materials: Array[StandardMaterial3D] = []
	var _base_alphas: Array[float] = []
	var _light: OmniLight3D = null
	var _base_energy: float = 0.0

	func setup(
		p_duration: float,
		p_total_lifetime: float,
		p_max_radius: float,
		p_ring_root: Node3D,
		p_materials: Array[StandardMaterial3D],
		p_light: OmniLight3D = null
	) -> void:
		_duration = maxf(0.10, p_duration)
		_total_lifetime = maxf(_duration, p_total_lifetime)
		_max_radius = maxf(0.5, p_max_radius)
		_ring_root = p_ring_root
		_materials = p_materials
		_base_alphas.clear()
		for mat in _materials:
			_base_alphas.append(mat.albedo_color.a)
		_light = p_light
		_base_energy = p_light.light_energy if p_light != null else 0.0

	func _process(delta: float) -> void:
		_elapsed += delta
		var t := clampf(_elapsed / _duration, 0.0, 1.0)
		var eased := 1.0 - pow(1.0 - t, 2.2)
		var r := lerpf(_min_radius, _max_radius, eased)
		if _ring_root != null and is_instance_valid(_ring_root):
			_ring_root.scale = Vector3(r, lerpf(1.15, 0.35, t), r)
			_ring_root.visible = t < 1.0
		var alpha_mult := 1.0 - smoothstep(0.25, 1.0, t)
		for i in range(_materials.size()):
			var mat := _materials[i]
			if mat != null:
				var col := mat.albedo_color
				col.a = _base_alphas[i] * alpha_mult
				mat.albedo_color = col
		if _light != null and is_instance_valid(_light):
			_light.light_energy = _base_energy * (1.0 - t)
		if _elapsed >= _total_lifetime:
			queue_free()


static func analyze(sample: Dictionary, profile: Dictionary) -> Dictionary:
	var total := MIXTURE.total(sample)
	var tint := Color(0.0, 0.0, 0.0)
	var has_color := false
	if total > 0.0:
		for id in sample:
			var definition := MIXTURE.substance(id)
			if definition != null:
				tint += definition.color * (float(sample[id]) / total)
				has_color = true
	if not has_color:
		tint = Color("#74c7ff")

	var raw_effects: Variant = profile.get("effects", {})
	var effects: Dictionary = raw_effects if raw_effects is Dictionary else {}
	var fire := bool(profile.get("fire", false)) or float(effects.get("burning", 0.0)) > 0.001
	var explosive := bool(profile.get("explosive", false))
	var wet := bool(profile.get("wet", false)) or (total > 0.0001 and float(effects.get("wet", 0.0)) >= 0.45 * total)
	var frost := float(effects.get("frost", 0.0)) > 0.001
	var adhesion := float(effects.get("adhesion", 0.0)) > 0.001
	var heal := float(effects.get("heal_fraction", 0.0)) > 0.001 or float(effects.get("recovery", 0.0)) > 0.001

	var tag := "arcane"
	if explosive:
		tag = "explosive"
	elif fire:
		tag = "fire"
	elif frost:
		tag = "frost"
	elif wet:
		tag = "wet"
	elif adhesion:
		tag = "adhesion"
	elif heal:
		tag = "heal"

	tint = Color("#ff883c") if fire else tint.lerp(Color.WHITE, 0.22)
	tint.a = 1.0

	return {
		"tint": tint,
		"fire": fire,
		"explosive": explosive,
		"wet": wet,
		"frost": frost,
		"adhesion": adhesion,
		"heal": heal,
		"tag": tag,
	}


static func attach_trail_particles(host: Node3D, vfx: Dictionary, scale: float = 1.0) -> void:
	if host == null or not is_instance_valid(host):
		return
	var s := maxf(0.3, scale)
	var tag := String(vfx.get("tag", "arcane"))
	var tint: Color = vfx.get("tint", Color("#74c7ff"))

	var trail := CPUParticles3D.new()
	trail.local_coords = false
	trail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	match tag:
		"explosive", "fire":
			var is_exp := tag == "explosive"
			trail.amount = 26 if is_exp else 20
			trail.lifetime = 0.26
			trail.gravity = Vector3(0.0, 1.5, 0.0)
			trail.initial_velocity_min = 0.2 * s
			trail.initial_velocity_max = 0.9 * s
			trail.spread = 40.0
			trail.scale_amount_min = 0.45 * s
			trail.scale_amount_max = 1.25 * s
			trail.mesh = _sphere_mesh(0.09 * s, Color("#ff6226"), true, true)
			trail.color_ramp = _gradient([
				Color(1.0, 0.95, 0.60, 0.95),
				Color(1.0, 0.45, 0.14, 0.85),
				Color(0.65, 0.14, 0.06, 0.0),
			])
			host.add_child(trail)
			host.add_child(_make_light(Color(1.0, 0.60, 0.22), (2.4 if is_exp else 1.9) * s, 4.2 * s))
		"frost":
			trail.amount = 20
			trail.lifetime = 0.30
			trail.gravity = Vector3(0.0, -1.2, 0.0)
			trail.initial_velocity_min = 0.2 * s
			trail.initial_velocity_max = 0.8 * s
			trail.spread = 55.0
			trail.scale_amount_min = 0.5 * s
			trail.scale_amount_max = 1.15 * s
			trail.mesh = _crystal_mesh(0.08 * s, Color("#a8f2ff"), true)
			trail.color_ramp = _gradient([
				Color(0.92, 0.99, 1.0, 0.95),
				Color(0.52, 0.88, 1.0, 0.72),
				Color(0.35, 0.75, 1.0, 0.0),
			])
			host.add_child(trail)
			host.add_child(_make_light(Color(0.55, 0.90, 1.0), 1.45 * s, 3.6 * s))
		"wet":
			trail.amount = 24
			trail.lifetime = 0.26
			trail.gravity = Vector3(0.0, -7.5, 0.0)
			trail.initial_velocity_min = 0.2 * s
			trail.initial_velocity_max = 0.8 * s
			trail.spread = 42.0
			trail.scale_amount_min = 0.45 * s
			trail.scale_amount_max = 0.95 * s
			trail.particle_flag_align_y = true
			trail.mesh = _clear_droplet_mesh(0.064 * s)
			trail.color_ramp = _gradient([
				Color(0.95, 0.995, 1.0, 0.68),
				Color(0.72, 0.94, 1.0, 0.36),
				Color(0.64, 0.90, 0.99, 0.0),
			])
			host.add_child(trail)

			var mist := CPUParticles3D.new()
			mist.local_coords = false
			mist.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mist.amount = 14
			mist.lifetime = 0.28
			mist.gravity = Vector3(0.0, -1.2, 0.0)
			mist.initial_velocity_min = 0.1 * s
			mist.initial_velocity_max = 0.45 * s
			mist.spread = 50.0
			mist.scale_amount_min = 0.55 * s
			mist.scale_amount_max = 1.15 * s
			mist.mesh = _clear_water_mist_mesh(0.105 * s)
			mist.color_ramp = _gradient([
				Color(0.94, 0.99, 1.0, 0.22),
				Color(0.76, 0.94, 0.99, 0.08),
				Color(0.68, 0.90, 0.98, 0.0),
			])
			host.add_child(mist)
		"adhesion":
			trail.amount = 16
			trail.lifetime = 0.32
			trail.gravity = Vector3(0.0, -4.2, 0.0)
			trail.initial_velocity_min = 0.15 * s
			trail.initial_velocity_max = 0.65 * s
			trail.spread = 42.0
			trail.scale_amount_min = 0.55 * s
			trail.scale_amount_max = 1.2 * s
			trail.mesh = _sphere_mesh(0.085 * s, Color("#a554e8"), true)
			trail.color_ramp = _gradient([
				Color(0.84, 0.52, 1.0, 0.92),
				Color(0.58, 0.22, 0.84, 0.72),
				Color(0.42, 0.14, 0.62, 0.0),
			])
			host.add_child(trail)
		"heal":
			trail.amount = 18
			trail.lifetime = 0.34
			trail.gravity = Vector3(0.0, 2.2, 0.0)
			trail.initial_velocity_min = 0.15 * s
			trail.initial_velocity_max = 0.7 * s
			trail.spread = 50.0
			trail.scale_amount_min = 0.45 * s
			trail.scale_amount_max = 1.1 * s
			trail.mesh = _sphere_mesh(0.08 * s, Color("#56f0a2"), true, true)
			trail.color_ramp = _gradient([
				Color(0.85, 1.0, 0.92, 0.95),
				Color(0.30, 0.94, 0.58, 0.75),
				Color(0.18, 0.78, 0.45, 0.0),
			])
			host.add_child(trail)
			host.add_child(_make_light(Color(0.35, 1.0, 0.62), 1.5 * s, 3.6 * s))
		_:
			trail.amount = 16
			trail.lifetime = 0.24
			trail.gravity = Vector3.ZERO
			trail.initial_velocity_min = 0.1 * s
			trail.initial_velocity_max = 0.5 * s
			trail.spread = 35.0
			trail.scale_amount_min = 0.4 * s
			trail.scale_amount_max = 1.0 * s
			trail.mesh = _sphere_mesh(0.075 * s, tint, true)
			trail.color_ramp = _gradient([
				tint.lerp(Color.WHITE, 0.35),
				Color(tint.r, tint.g, tint.b, 0.55),
				Color(tint.r, tint.g, tint.b, 0.0),
			])
			host.add_child(trail)


static func spawn_cone_particles(
	host: Node3D,
	direction: Vector3,
	range_len: float,
	half_angle_deg: float,
	vfx: Dictionary,
	particle_scale: float = 1.0,
	spawn_light: bool = true
) -> void:
	if host == null or not is_instance_valid(host):
		return
	var world_dir := direction.normalized() if direction.length_squared() > 0.000001 else Vector3.FORWARD
	var local_dir := world_dir
	if host.is_inside_tree():
		local_dir = (host.global_basis.inverse() * world_dir).normalized()
	var spread := clampf(half_angle_deg, 5.0, 75.0)
	var dist := maxf(1.5, range_len)
	var p_scale := clampf(particle_scale, 0.2, 2.0)
	var tag := String(vfx.get("tag", "arcane"))
	var tint: Color = vfx.get("tint", Color("#74c7ff"))

	var main := CPUParticles3D.new()
	main.one_shot = true
	main.local_coords = false
	main.direction = local_dir
	main.spread = spread
	main.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	match tag:
		"explosive", "fire":
			var is_exp := tag == "explosive"
			main.amount = maxi(8, int(round((64.0 if is_exp else 52.0) * p_scale)))
			main.lifetime = 0.30
			main.explosiveness = 0.18
			main.initial_velocity_min = dist / 0.36
			main.initial_velocity_max = dist / 0.22
			main.gravity = Vector3(0.0, 2.4, 0.0)
			main.damping_min = 2.0
			main.damping_max = 4.2
			main.scale_amount_min = 0.65
			main.scale_amount_max = 1.65
			main.mesh = _sphere_mesh(0.15, Color("#ff6b1f"), true, true)
			main.color_ramp = _gradient([
				Color(1.0, 0.96, 0.64, 0.96),
				Color(1.0, 0.54, 0.12, 0.92),
				Color(0.88, 0.18, 0.06, 0.62),
				Color(0.24, 0.08, 0.05, 0.0),
			])
			host.add_child(main)

			var sparks := CPUParticles3D.new()
			sparks.one_shot = true
			sparks.local_coords = false
			sparks.direction = local_dir
			sparks.spread = spread * 1.05
			sparks.amount = maxi(4, int(round(26.0 * p_scale)))
			sparks.lifetime = 0.28
			sparks.explosiveness = 0.24
			sparks.initial_velocity_min = dist / 0.30
			sparks.initial_velocity_max = dist / 0.19
			sparks.gravity = Vector3(0.0, 1.2, 0.0)
			sparks.scale_amount_min = 0.45
			sparks.scale_amount_max = 0.95
			sparks.mesh = _sphere_mesh(0.055, Color("#ffe37d"), true, true)
			sparks.color_ramp = _gradient([
				Color(1.0, 0.98, 0.78, 1.0),
				Color(1.0, 0.60, 0.16, 0.75),
				Color(0.9, 0.2, 0.05, 0.0),
			])
			sparks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			host.add_child(sparks)

			if spawn_light:
				var light := _make_light(Color(1.0, 0.58, 0.18), 3.2 if is_exp else 2.5, maxf(4.5, dist * 0.95))
				light.position = local_dir * minf(1.4, dist * 0.35)
				host.add_child(light)
		"wet":
			main.amount = maxi(8, int(round(64.0 * p_scale)))
			main.lifetime = 0.34
			main.explosiveness = 0.18
			main.initial_velocity_min = dist / 0.40
			main.initial_velocity_max = dist / 0.26
			main.gravity = Vector3(0.0, -2.2, 0.0)
			main.damping_min = 3.4
			main.damping_max = 5.6
			main.scale_amount_min = 0.55
			main.scale_amount_max = 1.35
			main.mesh = _clear_water_mist_mesh(0.145)
			main.color_ramp = _gradient([
				Color(0.94, 0.99, 1.0, 0.26),
				Color(0.76, 0.94, 0.99, 0.14),
				Color(0.68, 0.90, 0.98, 0.0),
			])
			host.add_child(main)

			var drops := CPUParticles3D.new()
			drops.one_shot = true
			drops.local_coords = false
			drops.direction = local_dir
			drops.spread = spread * 0.92
			drops.amount = maxi(6, int(round(42.0 * p_scale)))
			drops.lifetime = 0.32
			drops.explosiveness = 0.24
			drops.initial_velocity_min = dist / 0.34
			drops.initial_velocity_max = dist / 0.21
			drops.gravity = Vector3(0.0, -8.5, 0.0)
			drops.scale_amount_min = 0.50
			drops.scale_amount_max = 1.05
			drops.particle_flag_align_y = true
			drops.mesh = _clear_droplet_mesh(0.056)
			drops.color_ramp = _gradient([
				Color(0.96, 0.995, 1.0, 0.72),
				Color(0.70, 0.93, 1.0, 0.42),
				Color(0.62, 0.89, 0.98, 0.0),
			])
			drops.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			host.add_child(drops)

			var glints := CPUParticles3D.new()
			glints.one_shot = true
			glints.local_coords = false
			glints.direction = local_dir
			glints.spread = spread * 0.98
			glints.amount = maxi(4, int(round(22.0 * p_scale)))
			glints.lifetime = 0.26
			glints.explosiveness = 0.28
			glints.initial_velocity_min = dist / 0.32
			glints.initial_velocity_max = dist / 0.20
			glints.gravity = Vector3(0.0, -4.5, 0.0)
			glints.scale_amount_min = 0.55
			glints.scale_amount_max = 1.10
			glints.mesh = _foam_glint_mesh(0.038)
			glints.color_ramp = _gradient([
				Color(1.0, 1.0, 1.0, 0.82),
				Color(0.85, 0.97, 1.0, 0.35),
				Color(0.78, 0.95, 1.0, 0.0),
			])
			glints.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			host.add_child(glints)
		"frost":
			main.amount = maxi(8, int(round(52.0 * p_scale)))
			main.lifetime = 0.34
			main.explosiveness = 0.20
			main.initial_velocity_min = dist / 0.40
			main.initial_velocity_max = dist / 0.26
			main.gravity = Vector3(0.0, -0.8, 0.0)
			main.damping_min = 3.0
			main.damping_max = 5.0
			main.scale_amount_min = 0.65
			main.scale_amount_max = 1.50
			main.mesh = _sphere_mesh(0.15, Color("#b8f5ff"), true)
			main.color_ramp = _gradient([
				Color(0.90, 0.99, 1.0, 0.84),
				Color(0.48, 0.88, 1.0, 0.56),
				Color(0.32, 0.74, 0.98, 0.0),
			])
			host.add_child(main)

			var shards := CPUParticles3D.new()
			shards.one_shot = true
			shards.local_coords = false
			shards.direction = local_dir
			shards.spread = spread * 1.02
			shards.amount = maxi(5, int(round(30.0 * p_scale)))
			shards.lifetime = 0.32
			shards.explosiveness = 0.24
			shards.initial_velocity_min = dist / 0.35
			shards.initial_velocity_max = dist / 0.22
			shards.gravity = Vector3(0.0, -1.6, 0.0)
			shards.scale_amount_min = 0.55
			shards.scale_amount_max = 1.25
			shards.mesh = _crystal_mesh(0.08, Color("#c8f8ff"), true, true)
			shards.color_ramp = _gradient([
				Color(0.95, 1.0, 1.0, 0.96),
				Color(0.54, 0.90, 1.0, 0.72),
				Color(0.36, 0.78, 1.0, 0.0),
			])
			shards.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			host.add_child(shards)

			if spawn_light:
				var light := _make_light(Color(0.55, 0.92, 1.0), 1.8, maxf(4.0, dist * 0.85))
				light.position = local_dir * minf(1.2, dist * 0.30)
				host.add_child(light)
		"adhesion":
			main.amount = maxi(8, int(round(44.0 * p_scale)))
			main.lifetime = 0.36
			main.explosiveness = 0.24
			main.initial_velocity_min = dist / 0.42
			main.initial_velocity_max = dist / 0.28
			main.gravity = Vector3(0.0, -6.5, 0.0)
			main.damping_min = 1.6
			main.damping_max = 3.2
			main.scale_amount_min = 0.60
			main.scale_amount_max = 1.35
			main.mesh = _sphere_mesh(0.115, Color("#a852ee"), true)
			main.color_ramp = _gradient([
				Color(0.84, 0.50, 1.0, 0.92),
				Color(0.54, 0.20, 0.80, 0.70),
				Color(0.36, 0.12, 0.58, 0.0),
			])
			host.add_child(main)
		"heal":
			main.amount = maxi(8, int(round(48.0 * p_scale)))
			main.lifetime = 0.36
			main.explosiveness = 0.20
			main.initial_velocity_min = dist / 0.42
			main.initial_velocity_max = dist / 0.28
			main.gravity = Vector3(0.0, 1.6, 0.0)
			main.damping_min = 2.6
			main.damping_max = 4.4
			main.scale_amount_min = 0.60
			main.scale_amount_max = 1.45
			main.mesh = _sphere_mesh(0.14, Color("#56f2a4"), true, true)
			main.color_ramp = _gradient([
				Color(0.80, 1.0, 0.88, 0.84),
				Color(0.24, 0.92, 0.56, 0.58),
				Color(0.14, 0.76, 0.44, 0.0),
			])
			host.add_child(main)

			if spawn_light:
				var light := _make_light(Color(0.35, 1.0, 0.62), 1.8, maxf(4.0, dist * 0.85))
				light.position = local_dir * minf(1.2, dist * 0.30)
				host.add_child(light)
		_:
			main.amount = maxi(8, int(round(44.0 * p_scale)))
			main.lifetime = 0.32
			main.explosiveness = 0.22
			main.initial_velocity_min = dist / 0.38
			main.initial_velocity_max = dist / 0.25
			main.gravity = Vector3(0.0, -1.0, 0.0)
			main.damping_min = 2.4
			main.damping_max = 4.0
			main.scale_amount_min = 0.55
			main.scale_amount_max = 1.30
			main.mesh = _sphere_mesh(0.12, tint, true)
			main.color_ramp = _gradient([
				Color(tint.r, tint.g, tint.b, 0.85).lerp(Color(1.0, 1.0, 1.0, 0.85), 0.35),
				Color(tint.r, tint.g, tint.b, 0.55),
				Color(tint.r, tint.g, tint.b, 0.0),
			])
			host.add_child(main)


static func spawn_impact_burst(
	host: Node3D,
	pos: Vector3,
	radius: float,
	vfx: Dictionary,
	effects: Dictionary,
	hit_actor: Node3D = null
) -> void:
	if host == null or not is_instance_valid(host) or not host.is_inside_tree():
		return
	var r := maxf(0.35, radius)
	var fire := bool(vfx.get("fire", false)) or float(effects.get("burning", 0.0)) > 0.001
	var explosive := bool(vfx.get("explosive", false))
	var wet := bool(vfx.get("wet", false))
	var tag := String(vfx.get("tag", "arcane"))
	var tint: Color = vfx.get("tint", Color("#74c7ff"))
	var tree := host.get_tree()

	if fire or explosive:
		if not effects.is_empty() and host.get_world_3d() != null:
			COMBUSTION.burst(host, pos, effects, {"radius": r, "explosive": explosive, "burning": true}, hit_actor)
		else:
			tree.call_group("world_particles", "combustion_burst", pos, r, explosive)
			if explosive:
				tree.call_group("impact_camera", "shake_impact_at", pos, 0.7)
		if not explosive:
			tree.call_group("world_particles", "ember_ash", pos, r, 0.75)

	if wet:
		tree.call_group("world_particles", "wet_splash", pos, r * 0.85, clampf(r * 0.7, 0.4, 2.0))

	var parent := _vfx_parent(host)
	if parent == null:
		return

	var burst_root := _TimedAutoFree.new()
	parent.add_child(burst_root)
	burst_root.global_position = pos

	var burst := CPUParticles3D.new()
	burst.one_shot = true
	burst.explosiveness = 0.92
	burst.local_coords = false
	burst.direction = Vector3.UP
	burst.spread = 155.0
	burst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var speed_hi := clampf(r * 3.4, 2.4, 8.5)
	var speed_lo := speed_hi * 0.42
	var light: OmniLight3D = null

	match tag:
		"explosive", "fire":
			burst.amount = 28 if explosive else 20
			burst.lifetime = 0.34
			burst.initial_velocity_min = speed_lo
			burst.initial_velocity_max = speed_hi * 1.15
			burst.gravity = Vector3(0.0, -3.5, 0.0)
			burst.scale_amount_min = 0.55
			burst.scale_amount_max = 1.35
			burst.mesh = _sphere_mesh(0.095, Color("#ff7c24"), true, true)
			burst.color_ramp = _gradient([
				Color(1.0, 0.96, 0.65, 1.0),
				Color(1.0, 0.46, 0.12, 0.85),
				Color(0.55, 0.12, 0.04, 0.0),
			])
			light = _make_light(Color(1.0, 0.56, 0.18), 3.4 if explosive else 2.2, maxf(3.6, r * 2.4))
		"frost":
			burst.amount = 28
			burst.lifetime = 0.40
			burst.initial_velocity_min = speed_lo
			burst.initial_velocity_max = speed_hi
			burst.gravity = Vector3(0.0, -4.5, 0.0)
			burst.scale_amount_min = 0.60
			burst.scale_amount_max = 1.30
			burst.mesh = _crystal_mesh(0.09, Color("#b8f5ff"), true, true)
			burst.color_ramp = _gradient([
				Color(0.95, 1.0, 1.0, 0.96),
				Color(0.46, 0.88, 1.0, 0.78),
				Color(0.30, 0.72, 1.0, 0.0),
			])
			light = _make_light(Color(0.52, 0.90, 1.0), 2.2, maxf(3.5, r * 2.2))
		"wet":
			burst.amount = 34
			burst.lifetime = 0.38
			burst.initial_velocity_min = speed_lo * 0.95
			burst.initial_velocity_max = speed_hi * 1.05
			burst.gravity = Vector3(0.0, -11.0, 0.0)
			burst.scale_amount_min = 0.50
			burst.scale_amount_max = 1.05
			burst.particle_flag_align_y = true
			burst.mesh = _clear_droplet_mesh(0.062)
			burst.color_ramp = _gradient([
				Color(0.96, 0.995, 1.0, 0.74),
				Color(0.72, 0.94, 1.0, 0.42),
				Color(0.64, 0.90, 0.99, 0.0),
			])

			var foam := CPUParticles3D.new()
			foam.one_shot = true
			foam.explosiveness = 0.92
			foam.local_coords = false
			foam.direction = Vector3.UP
			foam.spread = 140.0
			foam.amount = 20
			foam.lifetime = 0.28
			foam.initial_velocity_min = speed_lo * 0.75
			foam.initial_velocity_max = speed_hi * 0.95
			foam.gravity = Vector3(0.0, -8.0, 0.0)
			foam.scale_amount_min = 0.55
			foam.scale_amount_max = 1.10
			foam.mesh = _foam_glint_mesh(0.042)
			foam.color_ramp = _gradient([
				Color(1.0, 1.0, 1.0, 0.84),
				Color(0.86, 0.97, 1.0, 0.36),
				Color(0.78, 0.95, 1.0, 0.0),
			])
			foam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			burst_root.add_child(foam)
		"adhesion":
			burst.amount = 24
			burst.lifetime = 0.42
			burst.initial_velocity_min = speed_lo * 0.8
			burst.initial_velocity_max = speed_hi * 0.85
			burst.gravity = Vector3(0.0, -8.5, 0.0)
			burst.scale_amount_min = 0.65
			burst.scale_amount_max = 1.40
			burst.mesh = _sphere_mesh(0.10, Color("#a550eb"), true)
			burst.color_ramp = _gradient([
				Color(0.84, 0.52, 1.0, 0.95),
				Color(0.54, 0.20, 0.82, 0.76),
				Color(0.38, 0.12, 0.60, 0.0),
			])
		"heal":
			burst.amount = 26
			burst.lifetime = 0.44
			burst.initial_velocity_min = speed_lo * 0.75
			burst.initial_velocity_max = speed_hi * 0.90
			burst.gravity = Vector3(0.0, 2.4, 0.0)
			burst.scale_amount_min = 0.55
			burst.scale_amount_max = 1.25
			burst.mesh = _sphere_mesh(0.095, Color("#56f2a4"), true, true)
			burst.color_ramp = _gradient([
				Color(0.86, 1.0, 0.92, 0.96),
				Color(0.26, 0.94, 0.56, 0.76),
				Color(0.16, 0.76, 0.44, 0.0),
			])
			light = _make_light(Color(0.35, 1.0, 0.62), 2.2, maxf(3.5, r * 2.2))
		_:
			burst.amount = 22
			burst.lifetime = 0.34
			burst.initial_velocity_min = speed_lo
			burst.initial_velocity_max = speed_hi
			burst.gravity = Vector3(0.0, -5.5, 0.0)
			burst.scale_amount_min = 0.50
			burst.scale_amount_max = 1.15
			burst.mesh = _sphere_mesh(0.085, tint, true)
			burst.color_ramp = _gradient([
				tint.lerp(Color.WHITE, 0.40),
				Color(tint.r, tint.g, tint.b, 0.75),
				Color(tint.r, tint.g, tint.b, 0.0),
			])

	burst_root.add_child(burst)
	if light != null:
		burst_root.add_child(light)
	burst_root.setup(burst.lifetime + 0.14, light, 0.26)


static func spawn_beam_vfx(
	host: Node3D,
	start: Vector3,
	end: Vector3,
	width: float,
	vfx: Dictionary
) -> void:
	if host == null or not is_instance_valid(host):
		return
	var parent := _vfx_parent(host)
	if parent == null:
		return
	var vec := end - start
	var length := vec.length()
	if length < 0.05:
		return

	var w := maxf(0.06, width)
	var tag := String(vfx.get("tag", "arcane"))
	var tint: Color = vfx.get("tint", Color("#74c7ff"))
	var accent := _accent_color(tag, tint)

	var node := _BeamFadeNode.new()
	parent.add_child(node)
	node.global_position = start.lerp(end, 0.5)
	var forward := vec / length
	var up := Vector3.UP if absf(forward.dot(Vector3.UP)) < 0.98 else Vector3.FORWARD
	node.basis = Basis.looking_at(forward, up)

	var core_mat: StandardMaterial3D
	var glow_mat: StandardMaterial3D
	if tag == "wet":
		core_mat = _unshaded_mat(Color(0.96, 0.995, 1.0), 0.82, false)
		core_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		glow_mat = _unshaded_mat(Color(0.68, 0.93, 1.0), 0.34, false)
		glow_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	else:
		core_mat = _unshaded_mat(accent.lerp(Color.WHITE, 0.65), 0.96, true)
		glow_mat = _unshaded_mat(accent, 0.48, true)

	var core_cyl := CylinderMesh.new()
	core_cyl.top_radius = w * 0.32
	core_cyl.bottom_radius = w * 0.48
	core_cyl.height = length
	core_cyl.radial_segments = 10
	core_cyl.rings = 1
	core_cyl.material = core_mat

	var core_inst := MeshInstance3D.new()
	core_inst.mesh = core_cyl
	core_inst.rotation.x = PI * 0.5
	core_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(core_inst)

	var glow_cyl := CylinderMesh.new()
	glow_cyl.top_radius = w * 0.72
	glow_cyl.bottom_radius = w * 1.05
	glow_cyl.height = length
	glow_cyl.radial_segments = 10
	glow_cyl.rings = 1
	glow_cyl.material = glow_mat

	var glow_inst := MeshInstance3D.new()
	glow_inst.mesh = glow_cyl
	glow_inst.rotation.x = PI * 0.5
	glow_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(glow_inst)

	var along := CPUParticles3D.new()
	along.one_shot = true
	along.explosiveness = 0.85
	along.local_coords = false
	along.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	along.emission_box_extents = Vector3(w * 0.75, w * 0.75, length * 0.5)
	along.amount = clampi(int(length * 4.5), 16, 64)
	along.lifetime = 0.26
	along.direction = Vector3.UP
	along.spread = 180.0
	along.initial_velocity_min = 0.6
	along.initial_velocity_max = 2.4
	along.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	match tag:
		"explosive", "fire":
			along.gravity = Vector3(0.0, 2.0, 0.0)
			along.mesh = _sphere_mesh(0.07, Color("#ff8826"), true, true)
			along.color_ramp = _gradient([
				Color(1.0, 0.96, 0.65, 1.0),
				Color(1.0, 0.46, 0.12, 0.8),
				Color(0.6, 0.14, 0.04, 0.0),
			])
		"frost":
			along.gravity = Vector3(0.0, -1.2, 0.0)
			along.mesh = _crystal_mesh(0.075, Color("#b8f6ff"), true, true)
			along.color_ramp = _gradient([
				Color(0.95, 1.0, 1.0, 0.95),
				Color(0.50, 0.88, 1.0, 0.72),
				Color(0.32, 0.74, 1.0, 0.0),
			])
		"wet":
			along.amount = clampi(int(length * 6.5), 24, 84)
			along.gravity = Vector3(0.0, -7.5, 0.0)
			along.scale_amount_min = 0.50
			along.scale_amount_max = 1.0
			along.particle_flag_align_y = true
			along.mesh = _clear_droplet_mesh(0.054)
			along.color_ramp = _gradient([
				Color(0.96, 0.995, 1.0, 0.72),
				Color(0.72, 0.94, 1.0, 0.38),
				Color(0.64, 0.90, 0.99, 0.0),
			])

			var beam_mist := CPUParticles3D.new()
			beam_mist.one_shot = true
			beam_mist.explosiveness = 0.80
			beam_mist.local_coords = false
			beam_mist.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
			beam_mist.emission_box_extents = Vector3(w * 0.9, w * 0.9, length * 0.5)
			beam_mist.amount = clampi(int(length * 4.0), 16, 48)
			beam_mist.lifetime = 0.28
			beam_mist.direction = Vector3.UP
			beam_mist.spread = 180.0
			beam_mist.initial_velocity_min = 0.3
			beam_mist.initial_velocity_max = 1.3
			beam_mist.gravity = Vector3(0.0, -1.8, 0.0)
			beam_mist.scale_amount_min = 0.55
			beam_mist.scale_amount_max = 1.25
			beam_mist.mesh = _clear_water_mist_mesh(0.115)
			beam_mist.color_ramp = _gradient([
				Color(0.94, 0.99, 1.0, 0.24),
				Color(0.76, 0.94, 0.99, 0.12),
				Color(0.68, 0.90, 0.98, 0.0),
			])
			beam_mist.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.add_child(beam_mist)
		"adhesion":
			along.gravity = Vector3(0.0, -4.0, 0.0)
			along.mesh = _sphere_mesh(0.08, Color("#aa58ee"), true)
			along.color_ramp = _gradient([
				Color(0.84, 0.54, 1.0, 0.92),
				Color(0.54, 0.22, 0.84, 0.68),
				Color(0.38, 0.12, 0.60, 0.0),
			])
		"heal":
			along.gravity = Vector3(0.0, 2.2, 0.0)
			along.mesh = _sphere_mesh(0.075, Color("#56f2a4"), true, true)
			along.color_ramp = _gradient([
				Color(0.86, 1.0, 0.92, 0.95),
				Color(0.28, 0.94, 0.58, 0.72),
				Color(0.16, 0.76, 0.44, 0.0),
			])
		_:
			along.gravity = Vector3.ZERO
			along.mesh = _sphere_mesh(0.065, tint, true, true)
			along.color_ramp = _gradient([
				tint.lerp(Color.WHITE, 0.45),
				Color(tint.r, tint.g, tint.b, 0.65),
				Color(tint.r, tint.g, tint.b, 0.0),
			])
	node.add_child(along)

	var light: OmniLight3D = null
	if tag in ["explosive", "fire", "frost", "heal"]:
		light = _make_light(accent, 2.2, clampf(length * 0.6, 3.5, 7.5))
		node.add_child(light)

	node.setup(
		0.22,
		0.36,
		[core_inst, glow_inst] as Array[MeshInstance3D],
		[core_mat, glow_mat] as Array[StandardMaterial3D],
		light
	)


static func _build_swept_tube_mesh(
	points: PackedVector3Array,
	start_radius: float,
	end_radius: float,
	radial_segments: int,
	mat: Material
) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := points.size()
	if count < 2:
		return st.commit()
	var rings: Array[PackedVector3Array] = []
	var prev_tangent := (points[1] - points[0]).normalized()
	if prev_tangent.length_squared() < 0.0001:
		prev_tangent = Vector3.FORWARD
	var ref_up := Vector3.UP if absf(prev_tangent.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
	var normal := prev_tangent.cross(ref_up).normalized()
	var binormal := prev_tangent.cross(normal).normalized()

	for i in range(count):
		var tangent: Vector3
		if i == 0:
			tangent = (points[1] - points[0]).normalized()
		elif i == count - 1:
			tangent = (points[count - 1] - points[count - 2]).normalized()
		else:
			tangent = (points[i + 1] - points[i - 1]).normalized()
		if tangent.length_squared() < 0.0001:
			tangent = prev_tangent
		# Parallel-transport frame to avoid twisting along curved paths.
		var rot_axis := prev_tangent.cross(tangent)
		if rot_axis.length_squared() > 0.000001:
			var angle := prev_tangent.angle_to(tangent)
			normal = normal.rotated(rot_axis.normalized(), angle).normalized()
		binormal = tangent.cross(normal).normalized()
		normal = binormal.cross(tangent).normalized()
		prev_tangent = tangent

		var t := float(i) / float(count - 1)
		var r := lerpf(start_radius, end_radius, t)
		var ring := PackedVector3Array()
		ring.resize(radial_segments)
		for s in range(radial_segments):
			var a := TAU * float(s) / float(radial_segments)
			ring[s] = points[i] + (normal * cos(a) + binormal * sin(a)) * r
		rings.append(ring)

	for i in range(count - 1):
		var r0 := rings[i]
		var r1 := rings[i + 1]
		for s in range(radial_segments):
			var sn := (s + 1) % radial_segments
			var p00 := r0[s]
			var p01 := r0[sn]
			var p10 := r1[s]
			var p11 := r1[sn]
			st.add_vertex(p00)
			st.add_vertex(p10)
			st.add_vertex(p11)
			st.add_vertex(p00)
			st.add_vertex(p11)
			st.add_vertex(p01)
	var mesh := st.commit()
	if mesh != null and mesh.get_surface_count() > 0:
		mesh.surface_set_material(0, mat)
	return mesh


static func spawn_curved_beam_vfx(
	host: Node3D,
	points: PackedVector3Array,
	width: float,
	vfx: Dictionary
) -> void:
	if host == null or not is_instance_valid(host) or points.size() < 2:
		return
	if points.size() == 2:
		spawn_beam_vfx(host, points[0], points[1], width, vfx)
		return
	var parent := _vfx_parent(host)
	if parent == null:
		return
	var origin := points[0]
	var local_pts := PackedVector3Array()
	local_pts.resize(points.size())
	var total_len := 0.0
	for i in range(points.size()):
		local_pts[i] = points[i] - origin
		if i > 0:
			total_len += points[i].distance_to(points[i - 1])
	if total_len < 0.05:
		return

	var w := maxf(0.06, width)
	var tag := String(vfx.get("tag", "arcane"))
	var tint: Color = vfx.get("tint", Color("#74c7ff"))
	var accent := _accent_color(tag, tint)

	var node := _BeamFadeNode.new()
	parent.add_child(node)
	node.global_position = origin

	var core_mat: StandardMaterial3D
	var glow_mat: StandardMaterial3D
	if tag == "wet":
		core_mat = _unshaded_mat(Color(0.96, 0.995, 1.0), 0.82, false)
		core_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		glow_mat = _unshaded_mat(Color(0.68, 0.93, 1.0), 0.34, false)
		glow_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	else:
		core_mat = _unshaded_mat(accent.lerp(Color.WHITE, 0.65), 0.96, true)
		glow_mat = _unshaded_mat(accent, 0.48, true)

	var core_inst := MeshInstance3D.new()
	core_inst.mesh = _build_swept_tube_mesh(local_pts, w * 0.48, w * 0.32, 8, core_mat)
	core_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(core_inst)

	var glow_inst := MeshInstance3D.new()
	glow_inst.mesh = _build_swept_tube_mesh(local_pts, w * 1.05, w * 0.72, 8, glow_mat)
	glow_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(glow_inst)

	var light: OmniLight3D = null
	if tag in ["explosive", "fire", "frost", "heal"]:
		light = _make_light(accent, 2.2, clampf(total_len * 0.6, 3.5, 7.5))
		light.position = local_pts[local_pts.size() / 2]
		node.add_child(light)

	node.setup(
		0.22,
		0.36,
		[core_inst, glow_inst] as Array[MeshInstance3D],
		[core_mat, glow_mat] as Array[StandardMaterial3D],
		light
	)


static func spawn_nova_ring_vfx(
	host: Node3D,
	center: Vector3,
	max_radius: float,
	duration: float,
	vfx: Dictionary
) -> void:
	if host == null or not is_instance_valid(host):
		return
	var parent := _vfx_parent(host)
	if parent == null:
		return

	var r_max := maxf(0.6, max_radius)
	var dur := maxf(0.14, duration)
	var tag := String(vfx.get("tag", "arcane"))
	var tint: Color = vfx.get("tint", Color("#74c7ff"))
	var accent := _accent_color(tag, tint)
	var additive := tag in ["explosive", "fire", "frost", "heal", "arcane"]

	var node := _NovaRingNode.new()
	parent.add_child(node)
	node.global_position = center + Vector3.UP * 0.12

	var ring_root := Node3D.new()
	node.add_child(ring_root)

	var torus_mat: StandardMaterial3D
	var band_mat: StandardMaterial3D
	if tag == "wet":
		torus_mat = _unshaded_mat(Color(0.95, 0.99, 1.0), 0.68, false)
		torus_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		band_mat = _unshaded_mat(Color(0.66, 0.92, 1.0), 0.28, false)
		band_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	else:
		torus_mat = _unshaded_mat(accent.lerp(Color.WHITE, 0.45), 0.90, additive)
		band_mat = _unshaded_mat(accent, 0.42, additive)

	var torus := TorusMesh.new()
	torus.inner_radius = 0.84
	torus.outer_radius = 1.0
	torus.rings = 28
	torus.ring_segments = 8
	torus.material = torus_mat

	var torus_inst := MeshInstance3D.new()
	torus_inst.mesh = torus
	torus_inst.scale = Vector3(1.0, 0.45, 1.0)
	torus_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring_root.add_child(torus_inst)

	band_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var band := CylinderMesh.new()
	band.top_radius = 1.0
	band.bottom_radius = 0.92
	band.height = 0.22
	band.radial_segments = 28
	band.rings = 1
	band.cap_top = false
	band.cap_bottom = false
	band.material = band_mat

	var band_inst := MeshInstance3D.new()
	band_inst.mesh = band
	band_inst.position.y = 0.08
	band_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring_root.add_child(band_inst)

	var radial := CPUParticles3D.new()
	radial.one_shot = true
	radial.explosiveness = 0.90
	radial.local_coords = false
	radial.direction = Vector3(1.0, 0.0, 0.0)
	radial.spread = 180.0
	radial.flatness = 0.94
	radial.amount = clampi(int(r_max * 12.0), 28, 72)
	radial.lifetime = clampf(dur * 1.15, 0.28, 0.65)
	radial.initial_velocity_min = (r_max / radial.lifetime) * 0.72
	radial.initial_velocity_max = (r_max / radial.lifetime) * 1.15
	radial.damping_min = 1.2
	radial.damping_max = 2.6
	radial.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	match tag:
		"explosive", "fire":
			radial.gravity = Vector3(0.0, 2.2, 0.0)
			radial.scale_amount_min = 0.65
			radial.scale_amount_max = 1.45
			radial.mesh = _sphere_mesh(0.11, Color("#ff6e1f"), true, true)
			radial.color_ramp = _gradient([
				Color(1.0, 0.96, 0.64, 0.96),
				Color(1.0, 0.46, 0.12, 0.85),
				Color(0.55, 0.12, 0.04, 0.0),
			])
		"frost":
			radial.gravity = Vector3(0.0, -1.0, 0.0)
			radial.scale_amount_min = 0.65
			radial.scale_amount_max = 1.35
			radial.mesh = _crystal_mesh(0.10, Color("#bcf6ff"), true, true)
			radial.color_ramp = _gradient([
				Color(0.95, 1.0, 1.0, 0.95),
				Color(0.48, 0.88, 1.0, 0.75),
				Color(0.30, 0.72, 1.0, 0.0),
			])
		"wet":
			radial.gravity = Vector3(0.0, -7.5, 0.0)
			radial.scale_amount_min = 0.50
			radial.scale_amount_max = 1.05
			radial.particle_flag_align_y = true
			radial.mesh = _clear_droplet_mesh(0.060)
			radial.color_ramp = _gradient([
				Color(0.96, 0.995, 1.0, 0.74),
				Color(0.72, 0.94, 1.0, 0.40),
				Color(0.64, 0.90, 0.99, 0.0),
			])

			var nova_mist := CPUParticles3D.new()
			nova_mist.one_shot = true
			nova_mist.explosiveness = 0.88
			nova_mist.local_coords = false
			nova_mist.direction = Vector3(1.0, 0.0, 0.0)
			nova_mist.spread = 180.0
			nova_mist.flatness = 0.92
			nova_mist.amount = clampi(int(r_max * 10.0), 22, 56)
			nova_mist.lifetime = radial.lifetime
			nova_mist.initial_velocity_min = (r_max / radial.lifetime) * 0.62
			nova_mist.initial_velocity_max = (r_max / radial.lifetime) * 1.05
			nova_mist.damping_min = 1.6
			nova_mist.damping_max = 3.2
			nova_mist.gravity = Vector3(0.0, -1.5, 0.0)
			nova_mist.scale_amount_min = 0.55
			nova_mist.scale_amount_max = 1.30
			nova_mist.mesh = _clear_water_mist_mesh(0.130)
			nova_mist.color_ramp = _gradient([
				Color(0.94, 0.99, 1.0, 0.26),
				Color(0.76, 0.94, 0.99, 0.13),
				Color(0.68, 0.90, 0.98, 0.0),
			])
			nova_mist.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.add_child(nova_mist)
		"adhesion":
			radial.gravity = Vector3(0.0, -4.5, 0.0)
			radial.scale_amount_min = 0.65
			radial.scale_amount_max = 1.35
			radial.mesh = _sphere_mesh(0.105, Color("#a550eb"), true)
			radial.color_ramp = _gradient([
				Color(0.84, 0.52, 1.0, 0.94),
				Color(0.54, 0.20, 0.82, 0.72),
				Color(0.36, 0.12, 0.58, 0.0),
			])
		"heal":
			radial.gravity = Vector3(0.0, 2.6, 0.0)
			radial.scale_amount_min = 0.60
			radial.scale_amount_max = 1.35
			radial.mesh = _sphere_mesh(0.10, Color("#56f2a4"), true, true)
			radial.color_ramp = _gradient([
				Color(0.86, 1.0, 0.92, 0.96),
				Color(0.26, 0.94, 0.56, 0.74),
				Color(0.16, 0.76, 0.44, 0.0),
			])
		_:
			radial.gravity = Vector3.ZERO
			radial.scale_amount_min = 0.55
			radial.scale_amount_max = 1.25
			radial.mesh = _sphere_mesh(0.09, tint, true, true)
			radial.color_ramp = _gradient([
				tint.lerp(Color.WHITE, 0.40),
				Color(tint.r, tint.g, tint.b, 0.70),
				Color(tint.r, tint.g, tint.b, 0.0),
			])
	node.add_child(radial)

	var light: OmniLight3D = null
	if tag in ["explosive", "fire", "frost", "heal"]:
		light = _make_light(accent, 2.8, maxf(4.0, r_max * 1.6))
		light.position.y = 0.35
		node.add_child(light)

	node.setup(
		dur,
		maxf(dur, radial.lifetime) + 0.10,
		r_max,
		ring_root,
		[torus_mat, band_mat] as Array[StandardMaterial3D],
		light
	)


static func _vfx_parent(host: Node3D) -> Node:
	if host == null or not is_instance_valid(host):
		return null
	if host.get_parent() != null and is_instance_valid(host.get_parent()):
		return host.get_parent()
	if host.is_inside_tree() and host.get_tree().current_scene != null:
		return host.get_tree().current_scene
	return host


static func _accent_color(tag: String, tint: Color) -> Color:
	match tag:
		"explosive":
			return Color("#ff6220")
		"fire":
			return Color("#ff8830")
		"frost":
			return Color("#6ee4ff")
		"wet":
			return Color("#9ce4ff")
		"adhesion":
			return Color("#a854ee")
		"heal":
			return Color("#42f096")
		_:
			return tint


static func _unshaded_mat(tint: Color, alpha: float = 1.0, additive: bool = false) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(tint.r, tint.g, tint.b, alpha)
	mat.vertex_color_use_as_albedo = true
	if alpha < 0.999 or additive:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		# The pond composites an opaque screen copy in the transparent pass.
		mat.render_priority = 3
	if additive:
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	return mat


static func _sphere_mesh(radius: float, tint: Color, fading: bool = true, additive: bool = false) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 8
	mesh.rings = 4
	mesh.material = _unshaded_mat(tint, 0.95 if fading else 1.0, additive)
	return mesh


static func _crystal_mesh(size: float, tint: Color, fading: bool = true, additive: bool = false) -> BoxMesh:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(size, size, size * 1.65)
	mesh.material = _unshaded_mat(tint, 0.95 if fading else 1.0, additive)
	return mesh


static func _clear_water_mist_mesh(radius: float) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 8
	mesh.rings = 4
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.albedo_color = Color(0.92, 0.985, 1.0, 0.45)
	mat.vertex_color_use_as_albedo = true
	mat.render_priority = 3
	mesh.material = mat
	return mesh


static func _clear_droplet_mesh(radius: float) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = radius * 0.85
	mesh.height = radius * 2.8
	mesh.radial_segments = 8
	mesh.rings = 4
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.roughness = 0.05
	mat.metallic = 0.0
	mat.albedo_color = Color(0.88, 0.97, 1.0, 0.62)
	mat.vertex_color_use_as_albedo = true
	mat.emission_enabled = true
	mat.emission = Color(0.82, 0.96, 1.0)
	mat.emission_energy_multiplier = 0.25
	mat.render_priority = 3
	mesh.material = mat
	return mesh


static func _foam_glint_mesh(radius: float) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 6
	mesh.rings = 3
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.albedo_color = Color(0.97, 0.995, 1.0, 0.82)
	mat.vertex_color_use_as_albedo = true
	mat.render_priority = 3
	mesh.material = mat
	return mesh


static func _make_light(col: Color, energy: float, range_val: float) -> OmniLight3D:
	var light := OmniLight3D.new()
	light.light_color = col
	light.light_energy = energy
	light.omni_range = range_val
	light.omni_attenuation = 1.2
	light.shadow_enabled = false
	return light


static func _gradient(colors: Array[Color]) -> Gradient:
	var grad := Gradient.new()
	var packed := PackedColorArray()
	var offsets := PackedFloat32Array()
	var n := colors.size()
	for i in range(n):
		packed.append(colors[i])
		offsets.append(float(i) / float(maxi(1, n - 1)))
	grad.colors = packed
	grad.offsets = offsets
	return grad
