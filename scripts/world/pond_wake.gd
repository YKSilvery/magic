extends Node3D

const MAX_PATCHES := 4
const GRID_RES := 48
const PATCH_WORLD_SIZE := 10.0
const WAVE_SPEED := 2.6
const MAX_SUB_DT := 0.02
const DAMPING_PER_SEC := 0.32
const MAX_LIFE := 4.2
const RELEASE_THRESHOLD := 0.006
const GRAD_ENCODE_SCALE := 1.6
const HEIGHT_ENCODE_SCALE := 0.85

const SPACING := 0.55
const IDLE_INTERVAL := 1.55

var material: ShaderMaterial
var depth_at: Callable
var surface_level: float

var _player: PlayerController
var _patches: Array[WavePatch] = []
var _wave_bytes := PackedByteArray()
var _wave_img: Image = null
var _wave_tex: ImageTexture = null
var _bounds := PackedVector4Array()

var _previous := Vector3.ZERO
var _has_position := false
var _was_touching := false
var _distance := 0.0
var _idle_time := 0.0


class WavePatch extends RefCounted:
	var min_x := 0.0
	var min_z := 0.0
	var world_size := PATCH_WORLD_SIZE
	var inv_size := 1.0 / PATCH_WORLD_SIZE
	var dx := PATCH_WORLD_SIZE / float(GRID_RES)
	var center_xz := Vector2.ZERO

	var h_prev := PackedFloat32Array()
	var h_curr := PackedFloat32Array()
	var h_next := PackedFloat32Array()
	var mask := PackedByteArray()

	var age := 0.0
	var alpha := 1.0
	var peak_amplitude := 0.0
	var has_water := false

	func setup(p_center_xz: Vector2, p_world_size: float, depth_fn: Callable, to_local_fn: Callable) -> void:
		center_xz = p_center_xz
		world_size = p_world_size
		inv_size = 1.0 / world_size
		dx = world_size / float(GRID_RES)
		min_x = center_xz.x - world_size * 0.5
		min_z = center_xz.y - world_size * 0.5

		var total := GRID_RES * GRID_RES
		h_prev.resize(total)
		h_prev.fill(0.0)
		h_curr.resize(total)
		h_curr.fill(0.0)
		h_next.resize(total)
		h_next.fill(0.0)
		mask.resize(total)
		mask.fill(0)

		has_water = false
		for z in range(GRID_RES):
			var wz := min_z + (float(z) + 0.5) * dx
			var row := z * GRID_RES
			for x in range(GRID_RES):
				var wx := min_x + (float(x) + 0.5) * dx
				var d := _sample_depth(depth_fn, to_local_fn, wx, wz)
				if d > 0.015:
					mask[row + x] = 1
					has_water = true

		age = 0.0
		alpha = 1.0
		peak_amplitude = 0.0

	static func _sample_depth(depth_fn: Callable, to_local_fn: Callable, wx: float, wz: float) -> float:
		if not depth_fn.is_valid():
			return 1.0
		if to_local_fn.is_valid():
			var lp: Vector3 = to_local_fn.call(Vector3(wx, 0.0, wz))
			return float(depth_fn.call(lp.x, lp.z))
		return float(depth_fn.call(wx, wz))

	func contains_interior(world_xz: Vector2, margin_ratio: float = 0.32) -> bool:
		var limit := world_size * margin_ratio
		return absf(world_xz.x - center_xz.x) <= limit and absf(world_xz.y - center_xz.y) <= limit

	func inject(world_xz: Vector2, strength: float, radius: float) -> void:
		var r := maxf(radius, dx * 1.15)
		var sigma := maxf(r * 0.48, dx * 0.75)
		var inv_two_sigma2 := 1.0 / (2.0 * sigma * sigma)
		var gx_f := (world_xz.x - min_x) / dx - 0.5
		var gz_f := (world_xz.y - min_z) / dx - 0.5
		var cell_r := maxi(1, ceili(r / dx) + 1)
		var x0 := maxi(0, floori(gx_f) - cell_r)
		var x1 := mini(GRID_RES - 1, ceili(gx_f) + cell_r)
		var z0 := maxi(0, floori(gz_f) - cell_r)
		var z1 := mini(GRID_RES - 1, ceili(gz_f) + cell_r)

		var injected := false
		for z in range(z0, z1 + 1):
			var wz := min_z + (float(z) + 0.5) * dx
			var dz := wz - world_xz.y
			var row := z * GRID_RES
			for x in range(x0, x1 + 1):
				var idx := row + x
				if mask[idx] == 0:
					continue
				var wx := min_x + (float(x) + 0.5) * dx
				var ddx := wx - world_xz.x
				var dist2 := ddx * ddx + dz * dz
				if dist2 > r * r * 2.25:
					continue
				var imp := -strength * exp(-dist2 * inv_two_sigma2)
				var nc := clampf(h_curr[idx] + imp, -2.5, 2.5)
				var np := clampf(h_prev[idx] + imp * 0.65, -2.5, 2.5)
				h_curr[idx] = nc
				h_prev[idx] = np
				peak_amplitude = maxf(peak_amplitude, absf(nc))
				injected = true

		if injected:
			age = minf(age, MAX_LIFE * 0.25)
			alpha = 1.0

	func step(delta: float) -> bool:
		var remaining := maxf(0.0, delta)
		if remaining <= 0.0:
			return not is_dead()
		var cfl_dt := 0.60 * dx / WAVE_SPEED
		var max_dt := minf(MAX_SUB_DT, cfl_dt)

		while remaining > 0.00001:
			var sub_dt := minf(remaining, max_dt)
			remaining -= sub_dt
			age += sub_dt
			_step_sub(sub_dt)

		var life_alpha := 1.0 - _smoothstep(MAX_LIFE * 0.55, MAX_LIFE, age)
		var energy_alpha := _smoothstep(RELEASE_THRESHOLD, RELEASE_THRESHOLD * 4.5, peak_amplitude)
		alpha = clampf(life_alpha * energy_alpha, 0.0, 1.0)
		return not is_dead()

	func _step_sub(sub_dt: float) -> void:
		var c_ratio := WAVE_SPEED * sub_dt / dx
		var k := minf(c_ratio * c_ratio, 0.4225)
		var damp := pow(DAMPING_PER_SEC, sub_dt)
		var peak := 0.0

		for z in range(GRID_RES):
			var row := z * GRID_RES
			var edge_z := z == 0 or z == GRID_RES - 1
			var near_z := z <= 1 or z >= GRID_RES - 2
			for x in range(GRID_RES):
				var idx := row + x
				if mask[idx] == 0:
					h_next[idx] = 0.0
					continue

				var hc := h_curr[idx]

				# Neighbor lookup:
				# - In-bounds land cell (mask == 0): Neumann reflective boundary (h_n = h_c)
				#   so waves physically bounce off pond shores and islands.
				# - Out-of-bounds outer patch edge: open-water absorbing boundary (0.0 + sponge).
				var hl := 0.0
				if x > 0:
					hl = h_curr[idx - 1] if mask[idx - 1] == 1 else hc
				var hr := 0.0
				if x + 1 < GRID_RES:
					hr = h_curr[idx + 1] if mask[idx + 1] == 1 else hc
				var hu := 0.0
				if z > 0:
					hu = h_curr[idx - GRID_RES] if mask[idx - GRID_RES] == 1 else hc
				var hd := 0.0
				if z + 1 < GRID_RES:
					hd = h_curr[idx + GRID_RES] if mask[idx + GRID_RES] == 1 else hc

				var lap := (hl + hr + hu + hd) - 4.0 * hc
				var local_damp := damp
				if edge_z or x == 0 or x == GRID_RES - 1:
					local_damp *= 0.84
				elif near_z or x <= 1 or x >= GRID_RES - 2:
					local_damp *= 0.94

				var val := (2.0 * hc - h_prev[idx] + k * lap) * local_damp
				h_next[idx] = val
				var av := absf(val)
				if av > peak:
					peak = av

		peak_amplitude = peak
		var tmp := h_prev
		h_prev = h_curr
		h_curr = h_next
		h_next = tmp

	func is_dead() -> bool:
		return peak_amplitude < RELEASE_THRESHOLD or alpha <= 0.005 or age >= MAX_LIFE

	func sample_height(world_xz: Vector2) -> float:
		var u := (world_xz.x - min_x) * inv_size
		var v := (world_xz.y - min_z) * inv_size
		if u < 0.0 or u >= 1.0 or v < 0.0 or v >= 1.0:
			return 0.0
		var gx := clampi(floori(u * float(GRID_RES)), 0, GRID_RES - 1)
		var gz := clampi(floori(v * float(GRID_RES)), 0, GRID_RES - 1)
		var idx := gz * GRID_RES + gx
		if mask[idx] == 0:
			return 0.0
		return h_curr[idx] * alpha

	func pack_into(bytes: PackedByteArray, slot: int, atlas_width: int) -> void:
		var x_off := slot * GRID_RES
		var a_byte := clampi(roundi(alpha * 255.0), 0, 255)
		for z in range(GRID_RES):
			var row := z * GRID_RES
			var img_row := z * atlas_width + x_off
			for x in range(GRID_RES):
				var idx := row + x
				var b_idx := (img_row + x) * 4
				if mask[idx] == 0:
					bytes[b_idx] = 128
					bytes[b_idx + 1] = 128
					bytes[b_idx + 2] = 128
					bytes[b_idx + 3] = 0
					continue
				var hc := h_curr[idx]
				var hl := h_curr[idx - 1] if (x > 0 and mask[idx - 1] == 1) else hc
				var hr := h_curr[idx + 1] if (x + 1 < GRID_RES and mask[idx + 1] == 1) else hc
				var hu := h_curr[idx - GRID_RES] if (z > 0 and mask[idx - GRID_RES] == 1) else hc
				var hd := h_curr[idx + GRID_RES] if (z + 1 < GRID_RES and mask[idx + GRID_RES] == 1) else hc

				var gx := (hr - hl) * 0.5
				var gz := (hd - hu) * 0.5
				bytes[b_idx] = clampi(roundi((0.5 + gx * GRAD_ENCODE_SCALE) * 255.0), 0, 255)
				bytes[b_idx + 1] = clampi(roundi((0.5 + gz * GRAD_ENCODE_SCALE) * 255.0), 0, 255)
				bytes[b_idx + 2] = clampi(roundi((0.5 + hc * HEIGHT_ENCODE_SCALE) * 255.0), 0, 255)
				bytes[b_idx + 3] = a_byte

	static func _smoothstep(edge0: float, edge1: float, x: float) -> float:
		var t := clampf((x - edge0) / maxf(edge1 - edge0, 0.0001), 0.0, 1.0)
		return t * t * (3.0 - 2.0 * t)


func _ready() -> void:
	add_to_group("pond_wake")
	_bounds.resize(MAX_PATCHES)
	_bounds.fill(Vector4.ZERO)
	_init_wave_texture()
	_sync_shader_uniforms(false)
	# Read the player's completed move_and_slide for this physics tick.
	process_physics_priority = 1


func _init_wave_texture() -> void:
	var atlas_w := GRID_RES * MAX_PATCHES
	var atlas_h := GRID_RES
	_wave_bytes.resize(atlas_w * atlas_h * 4)
	_clear_wave_bytes()
	_wave_img = Image.create_from_data(atlas_w, atlas_h, false, Image.FORMAT_RGBA8, _wave_bytes)
	_wave_tex = ImageTexture.create_from_image(_wave_img)
	if material != null:
		material.set_shader_parameter("wave_tex", _wave_tex)


func _clear_wave_bytes() -> void:
	var n := _wave_bytes.size()
	var i := 0
	while i < n:
		_wave_bytes[i] = 128
		_wave_bytes[i + 1] = 128
		_wave_bytes[i + 2] = 128
		_wave_bytes[i + 3] = 0
		i += 4


func add_splash(world_pos: Vector3, strength: float = 0.85, radius: float = 0.45) -> void:
	if strength <= 0.001:
		return
	var xz := Vector2(world_pos.x, world_pos.z)

	# Reuse an existing active patch if the splash falls well within its interior.
	for patch in _patches:
		if patch.contains_interior(xz):
			patch.inject(xz, strength, radius)
			_sync_shader_uniforms(true)
			return

	var local_fn := Callable(self, "to_local") if is_inside_tree() else Callable()
	var patch := WavePatch.new()
	patch.setup(xz, PATCH_WORLD_SIZE, depth_at, local_fn)
	if not patch.has_water:
		return
	patch.inject(xz, strength, radius)
	if patch.peak_amplitude <= 0.0:
		return

	if _patches.size() >= MAX_PATCHES:
		var evict_idx := 0
		var worst_score := 999.0
		for i in range(_patches.size()):
			var p := _patches[i]
			var score := p.alpha * 1.5 - p.age * 0.1
			if score < worst_score:
				worst_score = score
				evict_idx = i
		_patches.remove_at(evict_idx)

	_patches.append(patch)
	_sync_shader_uniforms(true)


func get_active_patch_count() -> int:
	return _patches.size()


func get_wave_height_at(world_pos: Vector3) -> float:
	var xz := Vector2(world_pos.x, world_pos.z)
	var total := 0.0
	for patch in _patches:
		total += patch.sample_height(xz)
	return total


func _physics_process(delta: float) -> void:
	if is_inside_tree():
		if not is_instance_valid(_player):
			_player = get_tree().get_first_node_in_group("player") as PlayerController
			if _player != null:
				_player.position_reset.connect(_reset_trail)
				_reset_trail()
			elif _has_position:
				_reset_trail()
		if is_instance_valid(_player):
			_track_contact(delta)

	if _patches.is_empty():
		return

	var i := _patches.size() - 1
	while i >= 0:
		if not _patches[i].step(delta):
			_patches.remove_at(i)
		i -= 1

	_sync_shader_uniforms(not _patches.is_empty())


func _sync_shader_uniforms(upload_texture: bool) -> void:
	var count := _patches.size()
	for i in range(MAX_PATCHES):
		if i < count:
			var p := _patches[i]
			_bounds[i] = Vector4(p.min_x, p.min_z, p.inv_size, p.alpha)
		else:
			_bounds[i] = Vector4.ZERO

	if upload_texture and _wave_img != null and _wave_tex != null:
		var atlas_w := GRID_RES * MAX_PATCHES
		for i in range(count):
			_patches[i].pack_into(_wave_bytes, i, atlas_w)
		_wave_img.set_data(atlas_w, GRID_RES, false, Image.FORMAT_RGBA8, _wave_bytes)
		_wave_tex.update(_wave_img)

	if material != null:
		material.set_shader_parameter("wave_bounds", _bounds)
		material.set_shader_parameter("wave_active_count", count)


func _track_contact(delta: float) -> void:
	var pos := _player.global_position
	var travel := pos - _previous
	# A discontinuous relocation has no continuous path through the water.
	if _has_position and travel.length() > maxf(1.0, delta * 16.0):
		_reset_trail()
	var local_feet := to_local(pos)
	var local_top := to_local(pos + Vector3.UP * _player.get_body_height())
	var touches := local_feet.y <= surface_level + 0.018 and local_top.y >= surface_level
	touches = touches and depth_at.is_valid() and float(depth_at.call(local_feet.x, local_feet.z)) > 0.015
	if _player.slime_stats != null and _player.slime_stats.is_dead:
		touches = false

	if _has_position and touches:
		if not _was_touching:
			var entry_strength := clampf(0.65 + absf(travel.y) / maxf(delta, 0.001) * 0.10, 0.65, 1.15)
			add_splash(pos, entry_strength, 0.50)
		else:
			var horizontal := Vector2(travel.x, travel.z)
			var step := horizontal.length()
			if step > 0.001:
				_idle_time = 0.0
				var at := SPACING - _distance
				while at <= step:
					var amplitude := clampf(0.42 + step / maxf(delta, 0.001) * 0.075, 0.42, 0.78)
					add_splash(_previous.lerp(pos, at / step), amplitude, 0.38)
					at += SPACING
				_distance = fmod(_distance + step, SPACING)
			else:
				_idle_time += delta
				if _idle_time >= IDLE_INTERVAL:
					add_splash(pos, 0.25, 0.36)
					_idle_time = 0.0
	else:
		_distance = 0.0
		_idle_time = 0.0
	_previous = pos
	_has_position = true
	_was_touching = touches


func _reset_trail() -> void:
	_has_position = false
	_was_touching = false
	_distance = 0.0
	_idle_time = 0.0
