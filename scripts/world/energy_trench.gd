extends Node3D

# 古代导能沟槽: a carved stone groove laid along the map grid from a guarded chest's base
# to the foot of its ancient laser pillar. Purely visual (no collision), so it never blocks
# walking or the pillar's beam. Idle: slow faint flowing glow. When the chest is disturbed the
# pillar calls start_pulse(): a bright pulse runs chest -> pillar and pulse_arrived fires.

signal pulse_started(trench: Node3D)
signal pulse_arrived(trench: Node3D)

const TRENCH_SHADER := preload("res://shaders/energy_trench.gdshader")

const FLOOR_HALF_WIDTH := 0.21
const GLOW_HALF_WIDTH := 0.085
const CURB_OUTER := 0.31
const FLOOR_HEIGHT := 0.024
const GLOW_HEIGHT := 0.036
const CURB_HEIGHT := 0.078
const CURB_FOOT := -0.04
const PULSE_BASE := 1.15
const PULSE_PER_METRE := 0.2
const PULSE_MIN := 1.5
const PULSE_MAX := 2.5
const PULSE_AFTERGLOW := 0.7
const DENSIFY_STEP := 0.4

var total_length := 0.0
var runs: Array[PackedVector3Array] = []

var _glow_mat: ShaderMaterial = null
var _pulse_t := -1.0
var _arrived := false
var _energized := false
var _energy := 0.0


# Splits grid corner points (chest end first, pillar end last) into dense collinear runs whose
# heights follow height_fn(Vector2) -> float, in the trench parent's space.
static func build_runs(corners: PackedVector2Array, height_fn: Callable, step := DENSIFY_STEP) -> Array[PackedVector3Array]:
	var out: Array[PackedVector3Array] = []
	for i in range(corners.size() - 1):
		var a := corners[i]
		var b := corners[i + 1]
		var length := a.distance_to(b)
		if length < 0.01:
			continue
		var n := maxi(1, ceili(length / step))
		var run := PackedVector3Array()
		for k in range(n + 1):
			var p := a.lerp(b, float(k) / float(n))
			run.append(Vector3(p.x, float(height_fn.call(p)), p.y))
		out.append(run)
	return out


func setup(p_runs: Array[PackedVector3Array]) -> void:
	runs = p_runs
	add_to_group("energy_trenches")
	total_length = 0.0
	for run in runs:
		for i in range(run.size() - 1):
			total_length += _flat(run[i]).distance_to(_flat(run[i + 1]))
	_build_meshes()
	set_process(false)


func get_total_length() -> float:
	return total_length


func get_pulse_duration() -> float:
	return clampf(PULSE_BASE + PULSE_PER_METRE * total_length, PULSE_MIN, PULSE_MAX)


func get_world_points() -> PackedVector3Array:
	var out := PackedVector3Array()
	for run in runs:
		for p in run:
			var w := to_global(p) if is_inside_tree() else transform * p
			if out.is_empty() or out[out.size() - 1].distance_to(w) > 0.001:
				out.append(w)
	return out


func is_pulsing() -> bool:
	return _pulse_t >= 0.0 and not _arrived


func start_pulse() -> void:
	if is_pulsing():
		return
	_pulse_t = 0.0
	_arrived = false
	set_process(true)
	pulse_started.emit(self)


# Pillar keeps the groove lit while it is awake by day.
func set_energized(on: bool) -> void:
	_energized = on
	set_process(true)


func _process(delta: float) -> void:
	var busy := false
	if _pulse_t >= 0.0:
		busy = true
		_pulse_t += delta
		var duration := get_pulse_duration()
		var k := clampf(_pulse_t / duration, 0.0, 1.0)
		# Starts slow at the chest, accelerates toward the pillar.
		var head := total_length * (k * k * 0.35 + k * 0.65)
		var strength := 1.0
		if _pulse_t > duration:
			strength = 1.0 - clampf((_pulse_t - duration) / PULSE_AFTERGLOW, 0.0, 1.0)
			head = total_length + 0.4
		_set_glow("pulse_head", head)
		_set_glow("pulse_strength", strength)
		if not _arrived and k >= 1.0:
			_arrived = true
			pulse_arrived.emit(self)
		if _pulse_t > duration + PULSE_AFTERGLOW:
			_pulse_t = -1.0
			_set_glow("pulse_strength", 0.0)
	var target := 1.0 if _energized else 0.0
	_energy = move_toward(_energy, target, delta * 1.5)
	_set_glow("energized", _energy)
	if not busy and is_equal_approx(_energy, target):
		set_process(false)


func _set_glow(param: StringName, value: float) -> void:
	if _glow_mat != null:
		_glow_mat.set_shader_parameter(param, value)


static func _flat(p: Vector3) -> Vector2:
	return Vector2(p.x, p.z)


func _build_meshes() -> void:
	for child in get_children():
		if child is MeshInstance3D:
			child.queue_free()
	if runs.is_empty():
		return
	var floor_st := SurfaceTool.new()
	floor_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var glow_st := SurfaceTool.new()
	glow_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var curb_st := SurfaceTool.new()
	curb_st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var dist := 0.0
	for r in runs.size():
		var run := runs[r]
		if run.size() < 2:
			continue
		var d2 := (_flat(run[run.size() - 1]) - _flat(run[0])).normalized()
		var dir := Vector3(d2.x, 0.0, d2.y)
		var side := Vector3(-dir.z, 0.0, dir.x)
		# Turn directions at the run's start/end (away from the shared corner).
		var turn_start := Vector3.ZERO
		var turn_end := Vector3.ZERO
		if r > 0 and runs[r - 1].size() >= 2:
			var prev := runs[r - 1]
			var pd := (_flat(prev[prev.size() - 1]) - _flat(prev[0])).normalized()
			turn_start = -Vector3(pd.x, 0.0, pd.y)
		if r < runs.size() - 1 and runs[r + 1].size() >= 2:
			var nxt := runs[r + 1]
			var nd := (_flat(nxt[nxt.size() - 1]) - _flat(nxt[0])).normalized()
			turn_end = Vector3(nd.x, 0.0, nd.y)
		var has_start := turn_start != Vector3.ZERO
		var has_end := turn_end != Vector3.ZERO
		var dists := PackedFloat32Array()
		var acc := dist
		for i in run.size():
			if i > 0:
				acc += _flat(run[i - 1]).distance_to(_flat(run[i]))
			dists.append(acc)
		_strip(floor_st, run, dists, dir, side, -FLOOR_HALF_WIDTH, FLOOR_HALF_WIDTH, FLOOR_HEIGHT,
			FLOOR_HALF_WIDTH if has_start else 0.0, FLOOR_HALF_WIDTH if has_end else 0.0)
		_strip(glow_st, run, dists, dir, side, -GLOW_HALF_WIDTH, GLOW_HALF_WIDTH, GLOW_HEIGHT + 0.002 * float(r % 2),
			GLOW_HALF_WIDTH if has_start else 0.0, GLOW_HALF_WIDTH if has_end else 0.0)
		for s in [-1.0, 1.0]:
			var lat_side: Vector3 = side * s
			var e0 := 0.0
			var e1 := 0.0
			if has_start:
				e0 = -FLOOR_HALF_WIDTH if lat_side.dot(turn_start) > 0.0 else CURB_OUTER
			if has_end:
				e1 = -FLOOR_HALF_WIDTH if lat_side.dot(turn_end) > 0.0 else CURB_OUTER
			_curb(curb_st, run, dists, dir, lat_side, e0, e1)
		dist = acc

	var stone := ItemMeshBuilder.make_toon_material(Color("#8d8673"), Color.BLACK, 0.0, 0.10, 0.14)
	var groove := ItemMeshBuilder.make_toon_material(Color("#3d3731"), Color.BLACK, 0.0, 0.04, 0.06)
	_glow_mat = ShaderMaterial.new()
	_glow_mat.shader = TRENCH_SHADER
	_glow_mat.set_shader_parameter("pulse_strength", 0.0)
	_glow_mat.set_shader_parameter("energized", _energy)
	_add_mesh("TrenchFloor", floor_st, groove, true)
	_add_mesh("TrenchGlow", glow_st, _glow_mat, false)
	_add_mesh("TrenchCurbs", curb_st, stone, true)


func _add_mesh(mesh_name: String, st: SurfaceTool, mat: Material, fixture: bool) -> void:
	var mi := MeshInstance3D.new()
	mi.name = mesh_name
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	if fixture:
		mi.set_instance_shader_parameter("world_fixture", true)


static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, n: Vector3, ua: Vector2, ub: Vector2, uc: Vector2) -> void:
	# Godot front faces wind clockwise seen from outside: cross(b-a, c-a) points away from n.
	if (b - a).cross(c - a).dot(n) > 0.0:
		var t := b
		b = c
		c = t
		var tu := ub
		ub = uc
		uc = tu
	st.set_normal(n)
	st.set_uv(ua)
	st.add_vertex(a)
	st.set_normal(n)
	st.set_uv(ub)
	st.add_vertex(b)
	st.set_normal(n)
	st.set_uv(uc)
	st.add_vertex(c)


static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, ua: Vector2, ub: Vector2, uc: Vector2, ud: Vector2) -> void:
	_tri(st, a, b, c, n, ua, ub, uc)
	_tri(st, a, c, d, n, ua, uc, ud)


static func _extended(run: PackedVector3Array, dists: PackedFloat32Array, dir: Vector3, e0: float, e1: float) -> Array:
	var pts: Array[Vector3] = []
	var ds: Array[float] = []
	for i in run.size():
		pts.append(run[i])
		ds.append(dists[i])
	pts[0] = pts[0] - dir * e0
	ds[0] = ds[0] - e0
	pts[pts.size() - 1] = pts[pts.size() - 1] + dir * e1
	ds[ds.size() - 1] = ds[ds.size() - 1] + e1
	return [pts, ds]


static func _strip(st: SurfaceTool, run: PackedVector3Array, dists: PackedFloat32Array, dir: Vector3, side: Vector3,
		a: float, b: float, h: float, e0: float, e1: float) -> void:
	var ext := _extended(run, dists, dir, e0, e1)
	var pts: Array = ext[0]
	var ds: Array = ext[1]
	var up := Vector3.UP * h
	for i in range(pts.size() - 1):
		var p0: Vector3 = pts[i]
		var p1: Vector3 = pts[i + 1]
		var d0: float = ds[i]
		var d1: float = ds[i + 1]
		_quad(st,
			p0 + side * a + up, p1 + side * a + up, p1 + side * b + up, p0 + side * b + up,
			Vector3.UP,
			Vector2(d0, 0.0), Vector2(d1, 0.0), Vector2(d1, 1.0), Vector2(d0, 1.0))


static func _curb(st: SurfaceTool, run: PackedVector3Array, dists: PackedFloat32Array, dir: Vector3, lat: Vector3, e0: float, e1: float) -> void:
	var ext := _extended(run, dists, dir, e0, e1)
	var pts: Array = ext[0]
	var top := Vector3.UP * CURB_HEIGHT
	var inner_foot := Vector3.UP * FLOOR_HEIGHT
	var outer_foot := Vector3.UP * CURB_FOOT
	var uv := Vector2.ZERO
	for i in range(pts.size() - 1):
		var p0: Vector3 = pts[i]
		var p1: Vector3 = pts[i + 1]
		var i0 := p0 + lat * FLOOR_HALF_WIDTH
		var i1 := p1 + lat * FLOOR_HALF_WIDTH
		var o0 := p0 + lat * CURB_OUTER
		var o1 := p1 + lat * CURB_OUTER
		_quad(st, i0 + top, i1 + top, o1 + top, o0 + top, Vector3.UP, uv, uv, uv, uv)
		_quad(st, i0 + top, i1 + top, i1 + inner_foot, i0 + inner_foot, -lat, uv, uv, uv, uv)
		_quad(st, o0 + top, o1 + top, o1 + outer_foot, o0 + outer_foot, lat, uv, uv, uv, uv)
	# End faces so the curb reads as cut stone blocks.
	for idx in [0, pts.size() - 1]:
		var p: Vector3 = pts[idx]
		var n := -dir if idx == 0 else dir
		var i_pt := p + lat * FLOOR_HALF_WIDTH
		var o_pt := p + lat * CURB_OUTER
		_quad(st, i_pt + top, o_pt + top, o_pt + outer_foot, i_pt + inner_foot, n, uv, uv, uv, uv)
