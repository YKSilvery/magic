@tool
class_name TurfMap
extends Resource

# ==============================================================================
# Tilemap-Discretized Logical Turf System
# - Samples a continuous 2D Perlin field on a regular world-space tile grid.
# - Each tile (tx, tz) receives a single scalar `value` in [0, 1].
# - Ground cover and untrampled grass colour remain independent at dirt edges.
# - Baked into a nearest-filtered ImageTexture so GPU terrain chunks render
#   seamless, rotation-invariant tilemap turf with pixel-art breakup & 1-2px lip shadow.
# ==============================================================================

enum TurfType {
	GRASS = 0,
	DIRT = 1,
	WATER = 2,
}

const WORLD_SIZE: float = WorldDefinition.WORLD_DIAMETER
const HALF_WORLD: float = WorldDefinition.WORLD_RADIUS

const PondField = preload("res://scripts/world/pond_field.gd")
var ponds: PondField
var world_seed: int = 0
var is_world_a: bool = true
var tile_size: float = 1.25
var field_scale: float = 0.055
var dirt_threshold: float = 0.28
var grid_res: int = 102
var edge_noise_scale: float = 0.62
var edge_breakup_strength: float = 0.68
var hf_breakup_scale: float = 3.8
var hf_island_strength: float = 0.48
var grass_edge_fringe: float = 0.90

var _tile_values: PackedFloat32Array = PackedFloat32Array()
var _type_grid: PackedByteArray = PackedByteArray()
var _border_mask: PackedByteArray = PackedByteArray()
const MICRO_DIVISIONS := 6
var _fine_bed := PackedByteArray()
var _bank_noise := FastNoiseLite.new()
const DOOR_STEP := Vector2(0.0, 4.15)
var _wear_direction := Vector2.DOWN
var _wear_length := 2.0
var _wear_width := 1.5
var _wear_bend := 0.0
var _grass_values := PackedFloat32Array()
var _texture: ImageTexture
var _sand_values: ImageTexture

func generate(
		p_seed: int,
		p_is_world_a: bool = true,
		p_tile_size: float = 1.25,
		p_field_scale: float = 0.055,
		p_dirt_threshold: float = 0.28) -> void:
	world_seed = p_seed
	is_world_a = p_is_world_a
	tile_size = clampf(p_tile_size, 0.4, 4.0)
	field_scale = clampf(p_field_scale, 0.01, 0.25)
	dirt_threshold = clampf(p_dirt_threshold, 0.05, 0.75)
	grid_res = maxi(int(round(WORLD_SIZE / tile_size)), 16)
	if ponds != null:
		ponds.blocks.generate(ponds.basins, HALF_WORLD, grid_res, p_seed)
	_bank_noise.seed = p_seed ^ 0xBA9C5
	_bank_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_bank_noise.frequency = 0.145
	_bank_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_bank_noise.fractal_octaves = 3
	_bank_noise.fractal_gain = 0.42

	# Continuous 2D Perlin scalar field sampled at regular tile centers
	var field_noise := FastNoiseLite.new()
	field_noise.noise_type = FastNoiseLite.TYPE_PERLIN
	field_noise.seed = (world_seed ^ 0x3A7C1D) + 503
	field_noise.frequency = field_scale
	field_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	field_noise.fractal_octaves = 3
	field_noise.fractal_gain = 0.45

	var detail_noise := FastNoiseLite.new()
	detail_noise.noise_type = FastNoiseLite.TYPE_PERLIN
	detail_noise.seed = (world_seed ^ 0x6B29E5) + 1217
	detail_noise.frequency = field_scale * 2.15
	detail_noise.fractal_type = FastNoiseLite.FRACTAL_NONE

	_configure_door_wear(field_noise, detail_noise)
	_grass_values.resize(grid_res * grid_res)
	_tile_values.resize(grid_res * grid_res)
	_type_grid.resize(grid_res * grid_res)
	_fine_bed.resize(grid_res * grid_res)
	_fine_bed.fill(0)

	var img := Image.create(grid_res, grid_res, false, Image.FORMAT_RGBA8)
	var sand_field := Image.create(grid_res, grid_res, false, Image.FORMAT_R8)
	var step := WORLD_SIZE / float(grid_res)

	for tz in range(grid_res):
		var wz := -HALF_WORLD + (float(tz) + 0.5) * step
		for tx in range(grid_res):
			var wx := -HALF_WORLD + (float(tx) + 0.5) * step
			# Sample sediment at the same tile centres as turf, independently of
			# the shore mask (coverage) and the grass/dirt threshold.
			var deposit := _bank_noise.get_noise_2d(wx + 41.0, wz - 23.0)
			var detail := detail_noise.get_noise_2d(wx * 2.8 - 19.0, wz * 2.8 + 31.0)
			var sand_value := clampf(0.5 + deposit * 1.05 + detail * 0.38, 0.04, 0.96)
			sand_field.set_pixel(tx, tz, Color(sand_value, 0.0, 0.0))
			var meadow := _meadow_sample(wx, wz, field_noise, detail_noise)
			var tile_val := _worn_ground_sample(wx, wz, meadow, detail_noise)
			_grass_values[tz * grid_res + tx] = meadow
			var shore := 0.0
			var preserve_bed := 0.0
			var underwater := false
			if ponds != null:
				var fraction := ponds.fraction_at(wx, wz)
				underwater = ponds.blocks.levels.has(Vector2i(tx,tz))
				preserve_bed = 1.0 - smoothstep(1.48, 1.80, fraction)
				_fine_bed[tz * grid_res + tx] = int(fraction < 1.48)
				if fraction < 1.8:
					# The same turf threshold that separates meadow soil and grass
					# also cuts sandy coves and branching grass tongues into the bank.
					var erosion := _bank_noise.get_noise_2d(wx, wz)
					var local_detail := _bank_noise.get_noise_2d(wx * 2.7 + 57.0, wz * 2.7 - 39.0)
					var front := 0.82 + 0.73 * smoothstep(-0.44, 0.42, erosion + local_detail * 0.27)
					shore = 1.0 - smoothstep(front - 0.09, front + 0.10, fraction)
					shore = maxf(shore, 1.0 - smoothstep(0.89, 1.01, fraction))
				tile_val = lerpf(tile_val, dirt_threshold * (0.50 + 0.3 * tile_val), shore)
			var idx := tz * grid_res + tx
			_tile_values[idx] = tile_val
			var t_id := TurfType.DIRT if tile_val < dirt_threshold else TurfType.GRASS
			_type_grid[idx] = TurfType.WATER if underwater else t_id

			img.set_pixel(tx, tz, Color(tile_val, meadow, shore, preserve_bed))

	_extend_edge_colors(img, field_noise, detail_noise)
	_texture = ImageTexture.create_from_image(img)
	_sand_values = ImageTexture.create_from_image(sand_field)
	_build_border_mask()

func _build_border_mask() -> void:
	_border_mask.resize(grid_res * grid_res)
	_border_mask.fill(0)
	for tz in range(grid_res):
		var z_min := maxi(tz - 1, 0)
		var z_max := mini(tz + 1, grid_res - 1)
		for tx in range(grid_res):
			var my_grass := _tile_values[tz * grid_res + tx] >= dirt_threshold
			var x_min := maxi(tx - 1, 0)
			var x_max := mini(tx + 1, grid_res - 1)
			var is_border := 0
			for nz in range(z_min, z_max + 1):
				var nrow := nz * grid_res
				for nx in range(x_min, x_max + 1):
					if (_tile_values[nrow + nx] >= dirt_threshold) != my_grass:
						is_border = 1
						break
				if is_border == 1:
					break
			_border_mask[tz * grid_res + tx] = is_border

func get_turf_texture() -> ImageTexture:
	return _texture

func get_tile_value_at(world_x: float, world_z: float) -> float:
	if _tile_values.is_empty():
		return 0.65
	var ix := clampi(int(floor(((world_x + HALF_WORLD) / WORLD_SIZE) * float(grid_res))), 0, grid_res - 1)
	var iz := clampi(int(floor(((world_z + HALF_WORLD) / WORLD_SIZE) * float(grid_res))), 0, grid_res - 1)
	return _tile_values[iz * grid_res + ix]

func get_turf_at(world_x: float, world_z: float) -> int:
	if _type_grid.is_empty():
		return TurfType.GRASS
	var point := Vector2(world_x, world_z)
	var logical := ponds.blocks.logical_at(point) if ponds != null else (point + Vector2.ONE * HALF_WORLD) * grid_res / WORLD_SIZE
	var key := Vector2i(logical.floor()).clamp(Vector2i.ZERO, Vector2i.ONE * (grid_res - 1))
	return int(_type_grid[key.y * grid_res + key.x])

func get_dirt_ratio() -> float:
	if _type_grid.is_empty():
		return 0.0
	var dirt_cnt := 0
	for v in _type_grid:
		if v == TurfType.DIRT:
			dirt_cnt += 1
	return float(dirt_cnt) / float(_type_grid.size())

func _sample_bilinear_tile_val(wx: float, wz: float) -> float:
	if _tile_values.is_empty():
		return 0.65
	var fx := ((wx + HALF_WORLD) / WORLD_SIZE) * float(grid_res) - 0.5
	var fz := ((wz + HALF_WORLD) / WORLD_SIZE) * float(grid_res) - 0.5
	var ix0 := clampi(int(floor(fx)), 0, grid_res - 1)
	var iz0 := clampi(int(floor(fz)), 0, grid_res - 1)
	var ix1 := mini(ix0 + 1, grid_res - 1)
	var iz1 := mini(iz0 + 1, grid_res - 1)
	var tx := clampf(fx - float(ix0), 0.0, 1.0)
	var tz := clampf(fz - float(iz0), 0.0, 1.0)
	var v00 := _tile_values[iz0 * grid_res + ix0]
	var v10 := _tile_values[iz0 * grid_res + ix1]
	var v01 := _tile_values[iz1 * grid_res + ix0]
	var v11 := _tile_values[iz1 * grid_res + ix1]
	return lerpf(lerpf(v00, v10, tx), lerpf(v01, v11, tx), tz)

static func _hash_edge(wx: float, wz: float, salt: int) -> float:
	var s := sin(wx * 127.1 + wz * 311.7 + float(salt) * 74.7) * 43758.5453
	return s - floor(s)

# Emits 1-2 tiny attached peninsula quads ("毛边面片") extending outward from an exposed grass edge
# over the recessed dirt. Each tuft is flush with the grass top height, has ground-parallel normal
# `n_parent`, and renders as ~1-2px organic grass fringe after pixelation.
func _emit_edge_fringe_tufts(
		verts: PackedVector3Array, norms: PackedVector3Array,
		cols: PackedColorArray, indices: PackedInt32Array,
		p_a: Vector3, p_b: Vector3, out_dir: Vector3,
		n_parent: Vector3, col: Color,
		world_x: float, world_z: float) -> void:
	if grass_edge_fringe <= 0.01 or (ponds != null and ponds.fraction_at(world_x, world_z) <= 0.99):
		return
	var edge_vec := p_b - p_a
	var edge_len := edge_vec.length()
	if edge_len < 0.01:
		return
	var f_scale := clampf(grass_edge_fringe, 0.0, 1.5)
	var h0 := _hash_edge(world_x, world_z, world_seed & 0xFFFF)
	if h0 > clampf(0.55 + 0.30 * f_scale, 0.0, 0.96):
		return

	# Primary tiny attached peninsula (1-2px overhang)
	var h1 := _hash_edge(world_x + 3.7, world_z - 5.1, (world_seed + 17) & 0xFFFF)
	var h2 := _hash_edge(world_x - 8.3, world_z + 2.9, (world_seed + 43) & 0xFFFF)
	var h3 := _hash_edge(world_x + 11.1, world_z + 6.7, (world_seed + 89) & 0xFFFF)

	var w1 := lerpf(0.28, 0.56, h1) # fraction of edge_len (~0.044..0.088m = ~1px wide)
	var t_start := lerpf(0.04, 0.96 - w1, h2)
	var t_end := t_start + w1
	var out_len := lerpf(0.055, 0.145, h3 * h3 * 0.45 + h3 * 0.55) * f_scale
	var skew := (h1 - 0.5) * 0.045
	var taper := lerpf(0.10, 0.24, h2) * w1

	var b0 := p_a.lerp(p_b, t_start)
	var b1 := p_a.lerp(p_b, t_end)
	var tan_dir := edge_vec / edge_len
	var tip0 := p_a.lerp(p_b, clampf(t_start + taper, 0.0, 1.0)) + out_dir * out_len + tan_dir * skew
	var tip1 := p_a.lerp(p_b, clampf(t_end - taper, 0.0, 1.0)) + out_dir * out_len + tan_dir * skew
	# Winding: (b0, b1, tip1, tip0) is guaranteed clockwise from +Y because (p_b - p_a) x out_dir = -Y
	_emit_quad(verts, norms, cols, indices, b0, b1, tip1, tip0, n_parent, col, col)

	# Secondary shorter 1px grass wisp on the remaining portion of the edge (~45% chance)
	var h4 := _hash_edge(world_x - 4.9, world_z - 9.3, (world_seed + 131) & 0xFFFF)
	if h4 < clampf(0.32 + 0.18 * f_scale, 0.0, 0.72):
		var w2 := lerpf(0.22, 0.36, h4)
		var t2_start := 0.04 if t_start > 0.42 else clampf(t_end + 0.05, 0.05, 0.96 - w2)
		var t2_end := minf(t2_start + w2, 0.98)
		if t2_end - t2_start > 0.15:
			var out_len2 := lerpf(0.042, 0.102, h2) * f_scale
			var skew2 := (h3 - 0.5) * 0.035
			var s0 := p_a.lerp(p_b, t2_start)
			var s1 := p_a.lerp(p_b, t2_end)
			var st0 := p_a.lerp(p_b, t2_start + 0.04) + out_dir * out_len2 + tan_dir * skew2
			var st1 := p_a.lerp(p_b, t2_end - 0.04) + out_dir * out_len2 + tan_dir * skew2
			_emit_quad(verts, norms, cols, indices, s0, s1, st1, st0, n_parent, col, col)

# Computes and caches the SUB x SUB micro-cell grass mask for a border tile (tx, tz).
# Uses strong 2-level domain warp + softened bilinear tile field + multi-octave jitter so the
# grass-dirt contour is highly irregular (barely hinting at the underlying tile grid).
func _get_tile_micro_grid(
		tx: int, tz: int, sub: int, step: float,
		warp_x: FastNoiseLite, warp_z: FastNoiseLite,
		hf_n: FastNoiseLite, hf_det: FastNoiseLite,
		cache: Dictionary) -> PackedByteArray:
	if tx < 0 or tx >= grid_res or tz < 0 or tz >= grid_res:
		return PackedByteArray()
	var idx := tz * grid_res + tx
	if _border_mask[idx] == 0:
		return PackedByteArray()
	if cache.has(idx):
		return cache[idx]

	var grid := PackedByteArray()
	grid.resize(sub * sub)
	var sub_step := step / float(sub)
	var base_wx := -HALF_WORLD + float(tx) * step
	var base_wz := -HALF_WORLD + float(tz) * step
	var amp := edge_breakup_strength * 1.48
	var do_warp := edge_breakup_strength > 0.001
	var do_hf := hf_island_strength > 0.01
	var thresh := lerpf(0.62, 0.20, clampf(hf_island_strength, 0.0, 1.0))

	for sz in range(sub):
		var wz := base_wz + (float(sz) + 0.5) * sub_step
		var row := sz * sub
		for sx in range(sub):
			var wx := base_wx + (float(sx) + 0.5) * sub_step
			if absf(wx) < 3.25 and absf(wz) < 3.05:
				grid[row + sx] = 1
				continue

			var ox := 0.0
			var oz := 0.0
			if do_warp:
				# 2-level organic domain warp: broad meandering + jagged mid-scale wiggle
				ox = warp_x.get_noise_2d(wx, wz) * amp + hf_det.get_noise_2d(wx + 19.3, wz - 7.1) * (0.28 * edge_breakup_strength)
				oz = warp_z.get_noise_2d(wx, wz) * amp + hf_det.get_noise_2d(wx - 11.7, wz + 23.4) * (0.28 * edge_breakup_strength)

			# Blend bilinear field (76%) with discrete tile value (24%) so straight tile edges
			# dissolve into organic curves while barely hinting at the underlying tile layout.
			var b_val := _sample_bilinear_tile_val(wx + ox, wz + oz)
			var d_val := get_tile_value_at(wx + ox, wz + oz)
			var field_val := lerpf(b_val, d_val, 0.06 if _fine_bed[idx] != 0 else 0.24)

			var ix := wx + ox * 0.42
			var iz := wz + oz * 0.42
			var hn := hf_n.get_noise_2d(ix, iz) * 0.72 + hf_det.get_noise_2d(wx, wz) * 0.38
			var edge_jit := hn * (0.14 * clampf(edge_breakup_strength, 0.0, 1.5))
			if _fine_bed[idx] != 0:
				# Local splits and islets use the existing edge noise samplers and
				# go through the same stepped top/side/fringe mesh as meadow soil.
				edge_jit += 0.24 * warp_x.get_noise_2d(wx * 1.65 + 13.0, wz * 1.65 + 29.0)
			var is_g := (field_val + edge_jit) >= dirt_threshold

			if do_hf:
				if not is_g and hn > thresh:
					is_g = true
				elif is_g and hn < -thresh:
					is_g = false

			if is_g and _fine_bed[idx] != 0 and ponds.fraction_at(wx, wz) < 0.91:
				is_g = false
			grid[row + sx] = 1 if is_g else 0

	cache[idx] = grid
	return grid

func _sample_cached_micro_grass(
		tx: int, tz: int, sx: int, sz: int, sub: int, step: float,
		warp_x: FastNoiseLite, warp_z: FastNoiseLite,
		hf_n: FastNoiseLite, hf_det: FastNoiseLite,
		cache: Dictionary) -> bool:
	if sx < 0:
		tx -= 1
		sx += sub
	elif sx >= sub:
		tx += 1
		sx -= sub
	if sz < 0:
		tz -= 1
		sz += sub
	elif sz >= sub:
		tz += 1
		sz -= sub
	tx = clampi(tx, 0, grid_res - 1)
	tz = clampi(tz, 0, grid_res - 1)
	var idx := tz * grid_res + tx
	if _border_mask[idx] == 0:
		return _tile_values[idx] >= dirt_threshold
	var grid := _get_tile_micro_grid(tx, tz, sub, step, warp_x, warp_z, hf_n, hf_det, cache)
	return grid[sz * sub + sx] == 1

func _is_interior_grass_neighbor(tx: int, tz: int, sx: int, sz: int, sub: int) -> bool:
	if sx < 0:
		tx -= 1
	elif sx >= sub:
		tx += 1
	if sz < 0:
		tz -= 1
	elif sz >= sub:
		tz += 1
	if tx < 0 or tx >= grid_res or tz < 0 or tz >= grid_res:
		return false
	var idx := tz * grid_res + tx
	return _border_mask[idx] == 0 and _tile_values[idx] >= dirt_threshold

static func _emit_quad(
		verts: PackedVector3Array, norms: PackedVector3Array,
		cols: PackedColorArray, indices: PackedInt32Array,
		v0: Vector3, v1: Vector3, v2: Vector3, v3: Vector3,
		n: Vector3, c_top: Color, c_bot: Color) -> void:
	var base_v := verts.size()
	verts.append(v0); verts.append(v1); verts.append(v2); verts.append(v3)
	norms.append(n); norms.append(n); norms.append(n); norms.append(n)
	cols.append(c_top); cols.append(c_top); cols.append(c_bot); cols.append(c_bot)
	indices.append(base_v); indices.append(base_v + 1); indices.append(base_v + 2)
	indices.append(base_v); indices.append(base_v + 2); indices.append(base_v + 3)

# Builds a real 3D stepped terrain mesh for the world region [x0, x0 + size_x] x [z0, z0 + size_z].
# - Interior tiles emit 1 quad (fast); grass-dirt border tiles subdivide into finer micro-cells
#   with irregular organic edge breakup + asymmetric detached 3D grass islands & dirt pockets.
# - Grass sits at y = base_height; Dirt is recessed by `step_height` below grass.
# - Vertical side-wall quads with outward horizontal normals are emitted along every grass->dirt edge.
func build_stepped_terrain_mesh(
		x0: float,
		z0: float,
		size_x: float,
		size_z: float,
		step_height: float = 0.06,
		height_fn: Callable = Callable()) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	if _type_grid.is_empty() or grid_res <= 0:
		return mesh

	var step := WORLD_SIZE / float(grid_res)
	var tx_start := clampi(int(floor(((x0 + HALF_WORLD) / WORLD_SIZE) * float(grid_res))), 0, grid_res)
	var tx_end := clampi(int(floor(((x0 + size_x + HALF_WORLD) / WORLD_SIZE) * float(grid_res))), 0, grid_res)
	var tz_start := clampi(int(floor(((z0 + HALF_WORLD) / WORLD_SIZE) * float(grid_res))), 0, grid_res)
	var tz_end := clampi(int(floor(((z0 + size_z + HALF_WORLD) / WORLD_SIZE) * float(grid_res))), 0, grid_res)
	if tx_end <= tx_start or tz_end <= tz_start:
		return mesh

	var sh := maxf(step_height, 0.0)
	const SUB: int = MICRO_DIVISIONS
	var sub_step := step / float(SUB)

	# Deterministic border breakup & multi-octave irregular island noise samplers
	var warp_x := FastNoiseLite.new()
	warp_x.noise_type = FastNoiseLite.TYPE_PERLIN
	warp_x.seed = (world_seed ^ 0x51F2A3) + 19
	warp_x.frequency = maxf(edge_noise_scale * 0.92, 0.05)
	warp_x.fractal_type = FastNoiseLite.FRACTAL_FBM
	warp_x.fractal_octaves = 3

	var warp_z := FastNoiseLite.new()
	warp_z.noise_type = FastNoiseLite.TYPE_PERLIN
	warp_z.seed = (world_seed ^ 0x2C8B71) + 73
	warp_z.frequency = maxf(edge_noise_scale * 0.92, 0.05)
	warp_z.fractal_type = FastNoiseLite.FRACTAL_FBM
	warp_z.fractal_octaves = 3

	var hf_n := FastNoiseLite.new()
	hf_n.noise_type = FastNoiseLite.TYPE_PERLIN
	hf_n.seed = (world_seed ^ 0x7D41E9) + 157
	hf_n.frequency = maxf(hf_breakup_scale * 0.62, 0.5)
	hf_n.fractal_type = FastNoiseLite.FRACTAL_FBM
	hf_n.fractal_octaves = 3
	hf_n.fractal_gain = 0.55

	var hf_det := FastNoiseLite.new()
	hf_det.noise_type = FastNoiseLite.TYPE_PERLIN
	hf_det.seed = (world_seed ^ 0x1E93C5) + 311
	hf_det.frequency = maxf(hf_breakup_scale * 1.65, 1.0)
	hf_det.fractal_type = FastNoiseLite.FRACTAL_NONE

	var micro_cache: Dictionary = {}

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var indices := PackedInt32Array()

	for tz in range(tz_start, tz_end):
		var cz0 := -HALF_WORLD + float(tz) * step - z0
		var row_off := tz * grid_res
		for tx in range(tx_start, tx_end):
			var cx0 := -HALF_WORLD + float(tx) * step - x0

			var tile_center := Vector2(x0 + cx0 + step * 0.5, z0 + cz0 + step * 0.5)
			if tile_center.length() > HALF_WORLD + step:
				continue
			var idx := row_off + tx
			var tval := _tile_values[idx]
			if _type_grid[idx] == TurfType.WATER:
				continue
			if _border_mask[idx] == 0:
				var is_grass := _tile_values[idx] >= dirt_threshold
				var height := 0.0 if is_grass else -sh
				var color := Color(tval, 1.0 if is_grass else 0.0, 0.5, 1.0)
				if _fine_bed[idx] == 1:
					# Even a uniform sand tile needs enough vertices to follow the bank.
					for sz in range(SUB):
						for sx in range(SUB):
							var x := cx0 + sx * sub_step
							var z := cz0 + sz * sub_step
							_emit_quad(verts, norms, cols, indices,
								Vector3(x, height, z), Vector3(x + sub_step, height, z),
								Vector3(x + sub_step, height, z + sub_step), Vector3(x, height, z + sub_step),
								Vector3.UP, color, color)
				else:
					_emit_coarse_tile(verts, norms, cols, indices, tx, tz, cx0, cz0, step, height, color, SUB)
				continue

			# Keep the original grass/dirt micro-cell topology and colour encoding.
			var n_parent := Vector3.UP
			var my_grid := _get_tile_micro_grid(tx, tz, SUB, step, warp_x, warp_z, hf_n, hf_det, micro_cache)
			var wall_val := _grass_values[idx]
			var wt_col := Color(wall_val, 1.0, 0.5, 1.0)
			var wb_col := Color(wall_val, 1.0, 0.5, 0.0)

			for sz in range(SUB):
				var mz0 := cz0 + float(sz) * sub_step
				var mz1 := mz0 + sub_step
				var srow := sz * SUB
				for sx in range(SUB):
					var mx0 := cx0 + float(sx) * sub_step
					var mx1 := mx0 + sub_step


					var is_g := (my_grid[srow + sx] == 1)
					var my_val := wall_val if is_g else minf(tval, dirt_threshold * 0.65)
					var y_off := 0.0 if is_g else -sh

					var mp00 := Vector3(mx0, y_off, mz0)
					var mp10 := Vector3(mx1, y_off, mz0)
					var mp01 := Vector3(mx0, y_off, mz1)
					var mp11 := Vector3(mx1, y_off, mz1)
					var mcol := Color(my_val, 1.0 if is_g else 0.0, 0.5, 1.0)
					_emit_quad(verts, norms, cols, indices, mp00, mp10, mp11, mp01, n_parent, mcol, mcol)

					if sh <= 0.001:
						continue

					if is_g:
						var n_px := (my_grid[srow + sx + 1] == 1) if (sx + 1 < SUB) else _sample_cached_micro_grass(tx, tz, sx + 1, sz, SUB, step, warp_x, warp_z, hf_n, hf_det, micro_cache)
						var n_nx := (my_grid[srow + sx - 1] == 1) if (sx - 1 >= 0) else _sample_cached_micro_grass(tx, tz, sx - 1, sz, SUB, step, warp_x, warp_z, hf_n, hf_det, micro_cache)
						var n_pz := (my_grid[srow + SUB + sx] == 1) if (sz + 1 < SUB) else _sample_cached_micro_grass(tx, tz, sx, sz + 1, SUB, step, warp_x, warp_z, hf_n, hf_det, micro_cache)
						var n_nz := (my_grid[srow - SUB + sx] == 1) if (sz - 1 >= 0) else _sample_cached_micro_grass(tx, tz, sx, sz - 1, SUB, step, warp_x, warp_z, hf_n, hf_det, micro_cache)
						var w_mid_x := x0 + (mx0 + mx1) * 0.5
						var w_mid_z := z0 + (mz0 + mz1) * 0.5

						if not n_px:
							_emit_quad(verts, norms, cols, indices,
								mp11, mp10, Vector3(mx1, -sh, mz0), Vector3(mx1, -sh, mz1),
								Vector3(1.0, 0.0, 0.0), wt_col, wb_col)
							_emit_edge_fringe_tufts(verts, norms, cols, indices,
								mp11, mp10, Vector3(1.0, 0.0, 0.0), n_parent, mcol, x0 + mx1, w_mid_z)
						if not n_nx:
							_emit_quad(verts, norms, cols, indices,
								mp00, mp01, Vector3(mx0, -sh, mz1), Vector3(mx0, -sh, mz0),
								Vector3(-1.0, 0.0, 0.0), wt_col, wb_col)
							_emit_edge_fringe_tufts(verts, norms, cols, indices,
								mp00, mp01, Vector3(-1.0, 0.0, 0.0), n_parent, mcol, x0 + mx0, w_mid_z)
						if not n_pz:
							_emit_quad(verts, norms, cols, indices,
								mp01, mp11, Vector3(mx1, -sh, mz1), Vector3(mx0, -sh, mz1),
								Vector3(0.0, 0.0, 1.0), wt_col, wb_col)
							_emit_edge_fringe_tufts(verts, norms, cols, indices,
								mp01, mp11, Vector3(0.0, 0.0, 1.0), n_parent, mcol, w_mid_x, z0 + mz1)
						if not n_nz:
							_emit_quad(verts, norms, cols, indices,
								mp10, mp00, Vector3(mx0, -sh, mz0), Vector3(mx1, -sh, mz0),
								Vector3(0.0, 0.0, -1.0), wt_col, wb_col)
							_emit_edge_fringe_tufts(verts, norms, cols, indices,
								mp10, mp00, Vector3(0.0, 0.0, -1.0), n_parent, mcol, w_mid_x, z0 + mz0)
					else:
						var gcol := Color(wall_val, 1.0, 0.5, 1.0)
						var w_mid_x := x0 + (mx0 + mx1) * 0.5
						var w_mid_z := z0 + (mz0 + mz1) * 0.5
						if sx == SUB - 1 and _is_interior_grass_neighbor(tx, tz, sx + 1, sz, SUB):
							var gp0 := Vector3(mx1, 0.0, mz0)
							var gp1 := Vector3(mx1, 0.0, mz1)
							_emit_quad(verts, norms, cols, indices,
								gp0, gp1, mp11, mp10,
								Vector3(-1.0, 0.0, 0.0), wt_col, wb_col)
							_emit_edge_fringe_tufts(verts, norms, cols, indices,
								gp0, gp1, Vector3(-1.0, 0.0, 0.0), n_parent, gcol, x0 + mx1, w_mid_z)
						if sx == 0 and _is_interior_grass_neighbor(tx, tz, sx - 1, sz, SUB):
							var gp0 := Vector3(mx0, 0.0, mz1)
							var gp1 := Vector3(mx0, 0.0, mz0)
							_emit_quad(verts, norms, cols, indices,
								gp0, gp1, mp00, mp01,
								Vector3(1.0, 0.0, 0.0), wt_col, wb_col)
							_emit_edge_fringe_tufts(verts, norms, cols, indices,
								gp0, gp1, Vector3(1.0, 0.0, 0.0), n_parent, gcol, x0 + mx0, w_mid_z)
						if sz == SUB - 1 and _is_interior_grass_neighbor(tx, tz, sx, sz + 1, SUB):
							var gp0 := Vector3(mx1, 0.0, mz1)
							var gp1 := Vector3(mx0, 0.0, mz1)
							_emit_quad(verts, norms, cols, indices,
								gp0, gp1, mp01, mp11,
								Vector3(0.0, 0.0, -1.0), wt_col, wb_col)
							_emit_edge_fringe_tufts(verts, norms, cols, indices,
								gp0, gp1, Vector3(0.0, 0.0, -1.0), n_parent, gcol, w_mid_x, z0 + mz1)
						if sz == 0 and _is_interior_grass_neighbor(tx, tz, sx, sz - 1, SUB):
							var gp0 := Vector3(mx0, 0.0, mz0)
							var gp1 := Vector3(mx1, 0.0, mz0)
							_emit_quad(verts, norms, cols, indices,
								gp0, gp1, mp10, mp00,
								Vector3(0.0, 0.0, 1.0), wt_col, wb_col)
							_emit_edge_fringe_tufts(verts, norms, cols, indices,
								gp0, gp1, Vector3(0.0, 0.0, 1.0), n_parent, gcol, w_mid_x, z0 + mz0)

	if height_fn.is_valid():
		_conform_to_ground(verts, norms, x0, z0, height_fn, Rect2i(tx_start, tz_start, tx_end - tx_start, tz_end - tz_start))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _has_subdivisions(tx: int, tz: int) -> bool:
	if tx < 0 or tz < 0 or tx >= grid_res or tz >= grid_res:
		return false
	var idx := tz * grid_res + tx
	return _border_mask[idx] != 0 or _fine_bed[idx] != 0

func _emit_coarse_tile(verts: PackedVector3Array, norms: PackedVector3Array, cols: PackedColorArray,
		indices: PackedInt32Array, tx: int, tz: int, x: float, z: float,
		step: float, height: float, color: Color, sub: int) -> void:
	var corners := PackedVector3Array([Vector3(x, height, z), Vector3(x + step, height, z),
			Vector3(x + step, height, z + step), Vector3(x, height, z + step)])
	var fine_edges := [_has_subdivisions(tx, tz - 1), _has_subdivisions(tx + 1, tz),
			_has_subdivisions(tx, tz + 1), _has_subdivisions(tx - 1, tz)]
	if not fine_edges.has(true):
		_emit_quad(verts, norms, cols, indices, corners[0], corners[1], corners[2], corners[3], Vector3.UP, color, color)
		return
	# The fan perimeter includes exactly the vertices of the fine neighbour.
	# This stays watertight even when the shared edge bends over uneven ground.
	var center := verts.size()
	verts.append((corners[0] + corners[2]) * 0.5)
	norms.append(Vector3.UP)
	cols.append(color)
	for edge in range(4):
		var count := sub if fine_edges[edge] else 1
		for i in range(count):
			verts.append(corners[edge].lerp(corners[(edge + 1) % 4], float(i) / count))
			norms.append(Vector3.UP)
			cols.append(color)
	var end := verts.size()
	for v in range(center + 1, end):
		indices.append(center)
		indices.append(v)
		indices.append(v + 1 if v + 1 < end else center + 1)

# Round the staircase through the neighbours of each grass-wall endpoint.
# A convex turn moves inward, a concave turn outward. Straight runs retain
# their direction, with a small seeded deflection. The logical tiles stay put.
func _shore_corner_offsets(verts: PackedVector3Array, norms: PackedVector3Array,
		origin: Vector2, spacing: float, tiles: Rect2i) -> Dictionary:
	var offsets := {}
	var limits := Rect2i(tiles.position * MICRO_DIVISIONS, tiles.size * MICRO_DIVISIONS)
	var i := 0
	while i < verts.size():
		if norms[i].y > 0.5:
			i += 1
			continue
		var a := Vector2(verts[i].x, verts[i].z) + origin
		var b := Vector2(verts[i + 1].x, verts[i + 1].z) + origin
		i += 4 # vertical walls are always emitted as separate quads
		if ponds.fraction_at((a.x + b.x) * 0.5, (a.y + b.y) * 0.5) > 1.83:
			continue
		var ak := Vector2i(((a + Vector2.ONE * HALF_WORLD) / spacing).round())
		var bk := Vector2i(((b + Vector2.ONE * HALF_WORLD) / spacing).round())
		offsets[ak] = Vector2(offsets.get(ak, Vector2.ZERO)) + (b - a)
		offsets[bk] = Vector2(offsets.get(bk, Vector2.ZERO)) + (a - b)
	for key: Vector2i in offsets:
		var p := Vector2(key) * spacing - Vector2.ONE * HALF_WORLD
		var r := ponds.fraction_at(p.x, p.y)
		var weight := smoothstep(0.78, 0.9, r) * (1.0 - smoothstep(1.55, 1.78, r))
		var bend: Vector2 = offsets[key] * 0.36
		# At a chunk join only half the incident edges are in this mesh.
		if key.x == limits.position.x or key.x == limits.end.x or key.y == limits.position.y or key.y == limits.end.y:
			offsets[key] = Vector2.ZERO
			continue
		var grain := Vector2(_bank_noise.get_noise_2d(p.x * 12.0, p.y * 12.0),
				_bank_noise.get_noise_2d(p.x * 12.0 - 94.6, p.y * 12.0 + 57.1))
		offsets[key] = (bend + grain * spacing * 0.22) * weight
	return offsets

func _conform_to_ground(verts: PackedVector3Array, norms: PackedVector3Array,
		x0: float, z0: float, height_fn: Callable, tiles: Rect2i) -> void:
	# Project the final geometry, including overhanging grass tips and wall feet.
	# Use a world-space key so equal vertices share their height and normal
	# across chunks and between the coarse and fine mesh patches.
	const PRECISION := 32768.0
	const DELTA := 0.46
	var cache := {}
	var positions := {}
	var micro_spacing := WORLD_SIZE / (MICRO_DIVISIONS * grid_res)
	var offsets := _shore_corner_offsets(verts, norms, Vector2(x0, z0), micro_spacing, tiles) if ponds != null else {}
	for i in range(verts.size()):
		var pos := verts[i]
		var key := Vector2i(roundi((pos.x + x0) * PRECISION), roundi((pos.z + z0) * PRECISION))
		var point: Vector2
		var field: Vector4
		if cache.has(key):
			point = positions[key]
			field = cache[key]
		else:
			point = Vector2(key) / PRECISION
			var lip := 1.0
			if ponds != null:
				var fraction := ponds.fraction_at(point.x, point.y)
				var bank_contact := smoothstep(0.0, 0.35, ponds.blocks.bank_distance(point)) if fraction < 1.6 else 1.0
				if fraction > 0.78 and fraction < 1.8:
					var lattice := (point + Vector2.ONE * HALF_WORLD) / micro_spacing
					var cell := Vector2i(lattice.floor())
					var f := lattice - Vector2(cell)
					# Interpolate the same corner offsets for grass tips attached
					# partway along a micro-edge. Top, wall and fringe stay joined.
					var nw: Vector2 = offsets.get(cell, Vector2.ZERO)
					var ne: Vector2 = offsets.get(cell + Vector2i.RIGHT, Vector2.ZERO)
					var sw: Vector2 = offsets.get(cell + Vector2i.DOWN, Vector2.ZERO)
					var se: Vector2 = offsets.get(cell + Vector2i.ONE, Vector2.ZERO)
					point += nw.lerp(ne, f.x).lerp(sw.lerp(se, f.x), f.y) * bank_contact
					fraction = ponds.fraction_at(point.x, point.y)
				lip = smoothstep(0.98, 1.27, fraction) * bank_contact
				point = ponds.blocks.map_point(point)
			var bed := float(height_fn.call(point.x, point.y))
			var dx := float(height_fn.call(point.x - DELTA, point.y)) - float(height_fn.call(point.x + DELTA, point.y))
			var dz := float(height_fn.call(point.x, point.y - DELTA)) - float(height_fn.call(point.x, point.y + DELTA))
			field = Vector4(bed, lip, dx, dz)
			positions[key] = point
			cache[key] = field
		verts[i] = Vector3(point.x - x0, field.x + pos.y * field.y, point.y - z0)
		if norms[i].y > 0.5:
			norms[i] = Vector3(field.z, 2.0 * DELTA, field.w).normalized()

func _meadow_sample(x: float, z: float, field: FastNoiseLite, detail: FastNoiseLite) -> float:
	var sample_value := 0.80 * field.get_noise_2d(x, z) + 0.20 * detail.get_noise_2d(x, z)
	return clampf(0.5 + 1.025 * sample_value, 0.02, 0.98)

func _configure_door_wear(field: FastNoiseLite, detail: FastNoiseLite) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0xD0057E9
	var best := INF
	# Wear can merge with naturally thin turf on either side of the landing.
	# In a dense meadow the marks stay confined to the doorstep.
	for i in range(7):
		var angle := lerpf(-1.1, 1.1, i / 6.0) + rng.randf_range(-0.09, 0.09)
		var direction := Vector2.DOWN.rotated(angle)
		var near := DOOR_STEP + direction * 2.8
		var far := DOOR_STEP + direction * 5.4
		var value := 0.4 * _meadow_sample(near.x, near.y, field, detail) + 0.6 * _meadow_sample(far.x, far.y, field, detail)
		if value < best:
			best = value
			_wear_direction = direction
	var joins_dirt := 1.0 - smoothstep(dirt_threshold - 0.03, dirt_threshold + 0.13, best)
	_wear_length = rng.randf_range(1.45, 2.2) + 4.7 * joins_dirt
	_wear_width = rng.randf_range(1.25, 1.85)
	_wear_bend = rng.randf_range(-0.90, 0.90) * joins_dirt

func _worn_ground_sample(x: float, z: float, meadow: float, detail: FastNoiseLite) -> float:
	if absf(x) < 3.1 and absf(z) < 2.8:
		return maxf(meadow, dirt_threshold + 0.28)
	var rel := Vector2(x, z) - DOOR_STEP
	if rel.length_squared() > 64.0:
		return meadow
	var along := rel.dot(_wear_direction)
	var progress := clampf(along / _wear_length, 0.0, 1.0)
	var across := rel.dot(_wear_direction.orthogonal()) - _wear_bend * sin(progress * PI)
	var width := _wear_width * (1.0 - 0.40 * progress)
	var radius := Vector2(across / width, along / (_wear_length if along > 0.0 else 1.45)).length()
	var broken_edge := detail.get_noise_2d(x * 3.2 + 19.0, z * 3.2 - 11.0) * 0.23
	var wear := 1.0 - smoothstep(0.43, 1.14, radius + broken_edge)
	var worn_value := dirt_threshold * (0.32 + 0.30 * meadow)
	return lerpf(meadow, minf(meadow, worn_value), wear)

# The cover field naturally falls toward the dirt threshold around *every*
# dirt patch. Extend colours from intact grass across this narrow band so
# that a cove doesn't acquire a second, dark green contour. The ordinary
# meadow keeps its original exact tile samples.
func _extend_edge_colors(img: Image, field: FastNoiseLite, detail: FastNoiseLite) -> void:
	const BAND := 5
	var distance := PackedByteArray()
	distance.resize(_type_grid.size())
	distance.fill(BAND)
	var queue := PackedInt32Array()
	for i in range(_type_grid.size()):
		if _type_grid[i] != TurfType.GRASS:
			distance[i] = 0
			queue.append(i)
	var read := 0
	while read < queue.size():
		var idx := queue[read]
		read += 1
		var d := int(distance[idx]) + 1
		if d >= BAND:
			continue
		var x := idx % grid_res
		@warning_ignore("integer_division")
		var z := idx / grid_res
		for nz in range(maxi(0, z - 1), mini(grid_res, z + 2)):
			for nx in range(maxi(0, x - 1), mini(grid_res, x + 2)):
				var n := nz * grid_res + nx
				if distance[n] > d:
					distance[n] = d
					queue.append(n)
	var meadow := _grass_values.duplicate()
	var step := WORLD_SIZE / grid_res
	for idx in queue:
		var x := idx % grid_res
		@warning_ignore("integer_division")
		var z := idx / grid_res
		var total := 0.0
		var weight_sum := 0.0
		for nz in range(maxi(0, z - 8), mini(grid_res, z + 9), 2):
			for nx in range(maxi(0, x - 8), mini(grid_res, x + 9), 2):
				var n := nz * grid_res + nx
				if distance[n] < BAND:
					continue
				var weight := 1.0 / (1.0 + (x - nx) * (x - nx) + (z - nz) * (z - nz))
				total += meadow[n] * weight
				weight_sum += weight
		var local_tone: float
		if weight_sum > 0.0:
			local_tone = total / weight_sum
		else:
			# Dense soil patches may have no intact meadow in sampling range.
			var wx := (x + 0.5) * step - HALF_WORLD
			var wz := (z + 0.5) * step - HALF_WORLD
			var vigour := _meadow_sample(wx + 137.9, wz - 83.7, field, detail)
			local_tone = lerpf(dirt_threshold, 1.0, 0.18 + vigour * 0.40)
		var strength := 1.0 - smoothstep(1.0, BAND, distance[idx])
		_grass_values[idx] = lerpf(meadow[idx], maxf(meadow[idx], local_tone), strength)
		var texel := img.get_pixel(x, z)
		texel.g = _grass_values[idx]
		img.set_pixel(x, z, texel)

static func create_default_grass_gradient(p_is_world_a: bool = true) -> Gradient:
	var grad := Gradient.new()
	grad.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_LINEAR
	while grad.get_point_count() > 1:
		grad.remove_point(grad.get_point_count() - 1)

	# Bright, natural low-saturation meadow palette:
	# cool blue-green shade -> calm sage-meadow midtone -> gentle warm yellow-green highlight
	var colors: Array[Color]
	if p_is_world_a:
		colors = [
			Color(0.35, 0.54, 0.44), # Cool blue-green shade
			Color(0.41, 0.60, 0.43), # Soft meadow green
			Color(0.48, 0.66, 0.43), # Calm bright dominant grass
			Color(0.56, 0.72, 0.43), # Sunlit meadow green
			Color(0.65, 0.78, 0.45), # Gentle warm yellow-green highlight
		]
	else:
		colors = [
			Color(0.28, 0.48, 0.58),
			Color(0.34, 0.56, 0.62),
			Color(0.42, 0.64, 0.66),
			Color(0.52, 0.72, 0.68),
			Color(0.64, 0.80, 0.70),
		]
	grad.set_offset(0, 0.0)
	grad.set_color(0, colors[0])
	var denom := float(maxi(colors.size() - 1, 1))
	for i in range(1, colors.size()):
		grad.add_point(float(i) / denom, colors[i])
	return grad

static func create_default_dirt_gradient(p_is_world_a: bool = true) -> Gradient:
	var grad := Gradient.new()
	grad.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_LINEAR
	while grad.get_point_count() > 1:
		grad.remove_point(grad.get_point_count() - 1)

	# Warm, inviting light-medium earthy brown-tan matching reference
	var colors: Array[Color]
	if p_is_world_a:
		colors = [
			Color(0.56, 0.47, 0.38),
			Color(0.62, 0.53, 0.43),
			Color(0.68, 0.59, 0.48),
			Color(0.73, 0.64, 0.53),
		]
	else:
		colors = [
			Color(0.52, 0.50, 0.58),
			Color(0.58, 0.56, 0.64),
			Color(0.64, 0.62, 0.70),
			Color(0.70, 0.68, 0.76),
		]
	grad.set_offset(0, 0.0)
	grad.set_color(0, colors[0])
	var denom := float(maxi(colors.size() - 1, 1))
	for i in range(1, colors.size()):
		grad.add_point(float(i) / denom, colors[i])
	return grad

static func wrap_gradient_texture(grad: Gradient) -> GradientTexture1D:
	var tex := GradientTexture1D.new()
	tex.gradient = grad
	tex.width = 64
	return tex

static func build_terrain_material(turf_map: TurfMap, p_is_world_a: bool = true) -> ShaderMaterial:
	var preset_path := "res://assets/materials/terrain_turf_world_a.tres" if p_is_world_a else "res://assets/materials/terrain_turf_world_b.tres"
	var mat: ShaderMaterial = null
	if ResourceLoader.exists(preset_path):
		var loaded := load(preset_path)
		if loaded is ShaderMaterial:
			mat = (loaded as ShaderMaterial).duplicate() as ShaderMaterial

	if mat == null:
		mat = create_default_material_preset(p_is_world_a)

	apply_turf_map_to_material(mat, turf_map)
	return mat

static func apply_turf_map_to_material(mat: ShaderMaterial, turf_map: TurfMap) -> void:
	if mat == null or turf_map == null:
		return
	if turf_map.get_turf_texture() != null:
		mat.set_shader_parameter("tile_value_tex", turf_map.get_turf_texture())
		mat.set_shader_parameter("sand_value_tex", turf_map._sand_values)
	mat.set_shader_parameter("world_size", WORLD_SIZE)
	mat.set_shader_parameter("tile_size", turf_map.tile_size)
	mat.set_shader_parameter("dirt_threshold", turf_map.dirt_threshold)
	var sx := float(posmod(turf_map.world_seed * 17 + 13, 1000)) * 0.13
	var sz := float(posmod(turf_map.world_seed * 31 + 29, 1000)) * 0.17
	mat.set_shader_parameter("noise_seed_offset", Vector2(sx, sz))

static func create_default_material_preset(p_is_world_a: bool = true) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/terrain_turf.gdshader") as Shader
	mat.set_shader_parameter("world_size", WORLD_SIZE)
	mat.set_shader_parameter("tile_size", 1.25)
	mat.set_shader_parameter("dirt_threshold", 0.28)
	mat.set_shader_parameter("world_pixel_density", 8.0)
	mat.set_shader_parameter("edge_noise_scale", 0.62)
	mat.set_shader_parameter("edge_breakup_strength", 0.68)
	mat.set_shader_parameter("hf_breakup_scale", 3.8)
	mat.set_shader_parameter("hf_island_strength", 0.48)
	mat.set_shader_parameter("micro_noise_scale", 8.0)
	mat.set_shader_parameter("micro_noise_strength", 0.032)
	mat.set_shader_parameter("micro_mask_scale", 0.16)
	mat.set_shader_parameter("micro_mask_threshold", 0.48)
	mat.set_shader_parameter("side_wall_shade", 0.84)
	mat.set_shader_parameter("side_wall_tint", Color(0.88, 0.90, 0.80, 1.0) if p_is_world_a else Color(0.76, 0.82, 0.90, 1.0))
	mat.set_shader_parameter("side_wall_dirt_blend", 0.52)
	mat.set_shader_parameter("side_wall_light_wrap", 0.68)
	mat.set_shader_parameter("grass_color_ramp", wrap_gradient_texture(create_default_grass_gradient(p_is_world_a)))
	mat.set_shader_parameter("dirt_color_ramp", wrap_gradient_texture(create_default_dirt_gradient(p_is_world_a)))
	return mat
