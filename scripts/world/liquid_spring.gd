extends "res://scripts/world/world_fixture.gd"
## The terrain owns the cell. The spring owns the shared stock and the marker.
const Mix := preload("res://scripts/data/mixture.gd")
const CAPACITY := 3.0
const SOAK_RATE := 0.375
const PULSE := 0.25
const EPS := 0.0001
const PROPERTIES := ["wet", "agility", "heal_fraction", "armor"]
# Relative weights at the camp and the edge. Even a rare roll is possible near camp.
const WEIGHTS := [Vector2(46, 20), Vector2(34, 26), Vector2(15, 28), Vector2(5, 26)]

var properties := {}
var volume := CAPACITY
var depleted := false
var refill_seconds := 0.0
var liquid_name := ""
var tint := Color.WHITE
var _surface: MeshInstance3D
var _stream: MeshInstance3D
var _charge: MeshInstance3D
var _drops: Array[MeshInstance3D] = []
var _ripple: MeshInstance3D
var _spout: Vector3
var _phase := 0.0
var _pulse_time := 0.0
var _blocks: RefCounted
var _cell: Vector2i
var _water_y: float


static func _property(rng: RandomNumberGenerator, depth: float, exclude := "") -> String:
	var best := INF
	var result := ""
	for i in PROPERTIES.size():
		if PROPERTIES[i] == exclude:
			continue
		var w: Vector2 = WEIGHTS[i]
		var key := -log(maxf(1e-8, rng.randf())) / lerpf(w.x, w.y, depth)
		if key < best:
			best = key
			result = PROPERTIES[i]
	return result


static func roll(rng: RandomNumberGenerator, depth: float) -> Dictionary:
	var primary := _property(rng, depth)
	# Integer percentages keep the two displayed strengths and the cap consistent.
	var strength := rng.randi_range(15, 50)
	if rng.randf() < lerpf(0.65, 0.28, depth):
		strength = rng.randi_range(12, 30)
	if rng.randf() >= lerpf(0.24, 0.58, depth):
		return {primary: strength / 100.0}
	var secondary := _property(rng, depth, primary)
	var part := rng.randi_range(5, strength / 2)
	return {primary: (strength - part) / 100.0, secondary: part / 100.0}


func setup(profile: Dictionary, water: MeshInstance3D, blocks: RefCounted, cell: Vector2i, level: float) -> void:
	properties = profile.duplicate()
	_blocks = blocks
	_cell = cell
	_water_y = level
	_surface = water
	var concentration := 0.0
	for value in properties.values():
		concentration += float(value)
	refill_seconds = 60.0 + 360.0 * concentration
	liquid_name = LiquidNamer.name_for_effects(properties)
	tint = LiquidNamer.get_visual_palette(properties).get("primary", Color.AQUAMARINE)
	var mat := water.material_override.duplicate() as ShaderMaterial
	mat.set_shader_parameter("shoal", tint.lightened(0.1))
	mat.set_shader_parameter("pool", tint.darkened(0.3))
	mat.set_shader_parameter("absorption", Vector3(5.0, 5.0, 5.0))
	mat.set_shader_parameter("glint", tint.lightened(0.65))
	mat.set_shader_parameter("caustic_color", tint * 0.30)
	water.material_override = mat
	collision_layer = 2
	collision_mask = 0
	add_to_group("liquid_springs")
	_build_beacon(blocks.spacing * blocks.SPRING_WIDTH_SCALE)
	_refresh()


func available() -> bool:
	return not depleted and not is_collapsed_disabled and volume > EPS


func seconds_to_full() -> float:
	return (1.0 - volume / CAPACITY) * refill_seconds


func _take(units: float) -> float:
	if not available() or not is_finite(units) or units <= EPS:
		return 0.0
	var amount := minf(units, volume)
	volume -= amount
	if volume <= EPS:
		volume = 0.0
		depleted = true
	_refresh()
	_publish()
	return amount


func draw(units: float) -> Dictionary:
	if is_inside_tree() and not multiplayer.is_server():
		return {}
	return Mix.solution(properties, _take(units), ItemDatabase.get_item("water").mass_kg)


func _soak(actors: Array, dt: float) -> void:
	if actors.is_empty() or not available():
		return
	# Share the last dose equally. Apply only the quantity actually consumed.
	var dose := _take(SOAK_RATE * dt * actors.size()) / actors.size()
	if dose <= 0.0:
		return
	var effects := {}
	for id in properties:
		effects[id] = properties[id] * dose
	for actor in actors:
		actor.apply_interaction(effects, {"direct": false, "source": liquid_name + "泉眼"})


func _recover(dt: float) -> void:
	if volume >= CAPACITY or is_collapsed_disabled:
		return
	volume = minf(CAPACITY, volume + dt * CAPACITY / refill_seconds)
	if volume >= CAPACITY - EPS:
		volume = CAPACITY
		depleted = false
		_publish()
	_refresh()


func _physics_process(delta: float) -> void:
	_pulse_time += delta
	if _pulse_time < PULSE:
		return
	var dt := _pulse_time
	_pulse_time = 0.0
	var bathers := []
	if available() and multiplayer.is_server():
		for group in [&"player", &"network_players"]:
			for actor in get_tree().get_nodes_in_group(group):
				if not actor is Node3D or not actor.has_method("apply_interaction") or not actor.is_visible_in_tree():
					continue
				var feet: Vector3 = actor.global_position
				if feet.y > _water_y or feet.y < _water_y - 0.65 or feet.distance_squared_to(global_position) > 16.0:
					continue
				if actor is PlayerController and (actor.slime_stats == null or actor.slime_stats.is_dead or actor.physics_frozen):
					continue
				if Vector2i(_blocks.logical_at(Vector2(feet.x, feet.z)).floor()) == _cell:
					bathers.append(actor)
	if bathers.is_empty():
		_recover(dt)
	else:
		_soak(bathers, dt)


func _publish() -> void:
	if is_inside_tree() and multiplayer.is_server():
		get_tree().call_group("shared_fixtures", "on_spring_changed", self)


static func capture_all(tree: SceneTree) -> Dictionary:
	var records := {}
	for node in tree.get_nodes_in_group("liquid_springs"):
		if not node.is_queued_for_deletion() and node.volume < CAPACITY:
			records[String(node.name)] = node.snapshot()
	return records


static func restore_all(tree: SceneTree, records: Dictionary, complete := true) -> void:
	for node in tree.get_nodes_in_group("liquid_springs"):
		var id := String(node.name)
		if complete or records.has(id):
			node.restore(records.get(id, {}))


func snapshot() -> Dictionary:
	return {"volume": volume, "depleted": depleted}


func restore(data: Dictionary) -> void:
	var remaining := float(data.get("volume", CAPACITY))
	if not is_finite(remaining):
		return
	volume = clampf(remaining, 0.0, CAPACITY)
	depleted = volume <= EPS or (volume < CAPACITY and bool(data.get("depleted", false)))
	_refresh()


func get_hover_info(detailed: bool) -> Dictionary:
	var lines := PackedStringArray()
	if depleted:
		lines.append("已干涸")
	else:
		lines.append("%s/3 份" % ItemInstance.format_units(volume))
	if detailed:
		var eta := ceili(seconds_to_full())
		var seconds := eta if eta > 0 else roundi(refill_seconds)
		var countdown := "%d:%02d" % [seconds / 60, seconds % 60]
		if eta > 0:
			lines[0] += (" · %s 后重新充满" if depleted else " · 停用后 %s 满") % countdown
		else:
			lines[0] += " · 蓄满用时 " + countdown
	return {"title": liquid_name + "泉眼", "body": "\n".join(lines), "accent": tint,
		"property_entries": ItemInstance.describe_component_entries(properties) if detailed else []}


func _on_collapse_changed() -> void:
	_refresh()


func _refresh() -> void:
	if not is_instance_valid(_surface):
		return
	# The stepped bed and collisions are children of the surface. Only hide its draw layer.
	_surface.layers = 1 if available() else 0
	_stream.visible = available()
	_ripple.visible = available()
	for drop in _drops:
		drop.visible = available()
	set_process(available())
	_charge.scale.y = maxf(0.001, volume / CAPACITY)
	_charge.position.y = 0.59 + 0.17 * _charge.scale.y


func _process(delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null or not camera.is_position_in_frustum(global_position + Vector3.UP):
		return
	_phase = fmod(_phase + delta * 1.75, 1.0)
	# Constant horizontal speed, increasing vertical speed on the way down.
	for i in _drops.size():
		var t := (_phase + i) / _drops.size()
		_drops[i].position = _spout + Vector3(0, (_water_y - _spout.y) * t * t, -_spout.z * t)
	var wave := fmod(_phase * _drops.size(), 1.0)
	_ripple.scale = Vector3.ONE * (0.55 + 0.55 * wave)


func _stone(size: Vector3, at: Vector3, mat: Material) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	part.mesh = mesh
	part.position = at
	part.material_override = mat
	add_child(part)
	return part


func _worn_slab(z: float, bank: float) -> void:
	# Uneven octagonal courses: broad face, chipped shoulders and a sloping crown.
	var outline := PackedVector2Array([
		Vector2(-1, -0.52), Vector2(-0.72, -1), Vector2(0.8, -1), Vector2(1, -0.63),
		Vector2(1, 0.53), Vector2(0.69, 1), Vector2(-0.8, 1), Vector2(-1, 0.61)])
	var rings := [Vector3(0.43, -0.17, 0.245), Vector3(0.37, 1.15, 0.18), Vector3(0.315, 1.39, 0.145)]
	var chips := [0.07, 0.1, -0.08, -0.25, -0.32, -0.19, 0.02, 0.06]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)
	for layer in rings.size():
		var extent: Vector3 = rings[layer]
		for i in outline.size():
			var p := outline[i]
			var y := extent.y + float(chips[i]) * layer * 0.5
			st.set_color([Color("#939584"), Color("#b9b6a1"), Color("#d1c9ad")][layer])
			st.add_vertex(Vector3(p.x * extent.x - layer * 0.045, y, z + p.y * extent.z))
			if layer > 0:
				var a := (layer - 1) * 8 + i
				var b := (layer - 1) * 8 + (i + 1) % 8
				for index in [a, b, b + 8, a, b + 8, a + 8]:
					st.add_index(index)
	for i in range(1, 7):
		for index in [16, 16 + i, 17 + i]:
			st.add_index(index)
	# Batch the whole bank into the slab mesh. A local seed keeps each site stable.
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(_cell)
	var moss := Color("#849e49")
	var rock := Color("#a5a48b")
	var next := 24
	for i in 9:
		var x := rng.randf_range(-0.37, -0.05)
		var top := Vector3(x, 1.32 - x * 0.37, z + rng.randf_range(-0.08, 0.14))
		next = _outcrop(st, next, top, Vector3(0.115, 0.066, 0.09), moss.lightened(rng.randf() * 0.22), rng)
	for i in 7:
		var foot := Vector3(rng.randf_range(-0.42, 0.42), 0.04, z + 0.2)
		next = _outcrop(st, next, foot, Vector3(0.21, rng.randf_range(0.15, 0.32), 0.17), rock, rng)
	# Broken groups rather than a paved rim; leave the near edge open.
	for anchor in [Vector2(-0.72, -0.68), Vector2(0.76, -0.48), Vector2(0.64, 0.66), Vector2(-0.68, 0.61)]:
		var center := Vector3(anchor.x * bank, -0.025, anchor.y * bank)
		for i in 6:
			var r := rng.randf_range(0.14, 0.23) if i < 2 else rng.randf_range(0.05, 0.11)
			var pos := center + Vector3(rng.randf_range(-0.09, 0.09), 0, rng.randf_range(-0.16, 0.16))
			var height := r * rng.randf_range(0.62, 1.1)
			next = _outcrop(st, next, pos, Vector3(r, height, r * 0.86), rock.darkened(rng.randf() * 0.3), rng)
			if i == 0:
				next = _outcrop(st, next, pos + Vector3.UP * height * 0.82, Vector3(r * 0.84, 0.06, r * 0.62), moss, rng)
		for i in 5:
			var root := center + Vector3(anchor.x * 0.16, 0, 0)
			var tip := Vector3(rng.randf_range(-0.19, 0.19), rng.randf_range(0.17, 0.37), rng.randf_range(-0.17, 0.17))
			next = _outcrop(st, next, root + tip * 0.45, Vector3(0.04, 0.5, 0.027), moss.lightened(rng.randf() * 0.33), rng, tip)
	st.generate_normals()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	var slab := MeshInstance3D.new()
	slab.mesh = st.commit()
	slab.material_override = mat
	add_child(slab)


# A skewed six-sided stone, or a pointed blade when stretched along an axis.
func _outcrop(st: SurfaceTool, start: int, center: Vector3, radii: Vector3, color: Color, rng: RandomNumberGenerator, axis := Vector3.UP) -> int:
	var angle := rng.randf() * TAU
	st.set_color(color.darkened(0.28))
	st.add_vertex(center - axis * radii.y)
	st.set_color(color.lightened(0.12))
	st.add_vertex(center + axis * radii.y)
	for i in 6:
		var a := angle + i * TAU / 6.0
		st.set_color(color)
		st.add_vertex(center + Vector3(cos(a) * radii.x, 0, sin(a) * radii.z) + axis * radii.y * rng.randf_range(-0.25, 0.46))
		var a_idx := start + 2 + i
		var b_idx := start + 2 + (i + 1) % 6
		for index in [start, b_idx, a_idx, start + 1, a_idx, b_idx]:
			st.add_index(index)
	return start + 8


func _build_beacon(step: float) -> void:
	var stone := ItemMeshBuilder.make_toon_material(Color("#a9a994"))
	var shade := ItemMeshBuilder.make_toon_material(Color("#777b69"))
	var glow := StandardMaterial3D.new()
	glow.albedo_color = tint.lightened(0.18)
	glow.emission_enabled = true
	glow.emission = tint
	glow.emission_energy_multiplier = 0.65
	var z := -step * 0.5 - 0.34
	_worn_slab(z, step * 0.5)
	_stone(Vector3(0.19, 0.19, 0.04), Vector3(0, 1.04, z + 0.18), shade).rotation.z = PI / 4
	_stone(Vector3(0.1, 0.1, 0.04), Vector3(0, 1.04, z + 0.19), stone).rotation.z = PI / 4
	_stone(Vector3(0.09, 0.36, 0.04), Vector3(0, 0.76, z + 0.205), shade)
	_charge = _stone(Vector3(0.045, 0.34, 0.025), Vector3(0, 0, z + 0.22), glow)
	for side in [-1.0, 1.0]:
		_stone(Vector3(0.15, 0.035, 0.03), Vector3(side * 0.11, 0.82, z + 0.2), shade).rotation.z = side * PI / 4
		_stone(Vector3(0.07, 0.12, 0.4), Vector3(side * 0.115, 0.56, z + 0.36), stone)
	_stone(Vector3(0.30, 0.1, 0.4), Vector3(0, 0.47, z + 0.36), shade)
	_spout = Vector3(0, 0.55, z + 0.57)
	_stream = _stone(Vector3(0.16, 0.06, 0.4), Vector3(0, 0.55, z + 0.38), glow)
	for i in 6:
		var drop := _stone(Vector3(0.07, 0.09, 0.08), _spout, glow)
		drop.rotation.z = PI / 4
		_drops.append(drop)
	_ripple = MeshInstance3D.new()
	var ring := TorusMesh.new()
	ring.inner_radius = 0.186
	ring.outer_radius = 0.215
	ring.rings = 12
	ring.ring_segments = 5
	_ripple.mesh = ring
	_ripple.material_override = glow
	_ripple.position = Vector3(0, _water_y + 0.024, 0)
	_ripple.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ripple)
	var collider := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.75, 1.49, 0.43)
	collider.shape = box
	collider.position = Vector3(-0.04, 0.67, z)
	add_child(collider)
