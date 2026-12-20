extends RefCounted

const IDS := ["mat_gel", "mat_moss", "mat_resin", "mat_crystal", "mat_wood", "mat_bubble_fruit", "mat_adhesive_fruit", "mat_extension_leaf", "mat_flame_petal", "mat_night_frost_fruit", "mat_ink_sac", "mat_reef_shell", "mat_gravity_stone", "mat_purification_leaf"]
const NIGHT_FROST_FRUIT_SCALE := 1.25
const OUTER_MODELS := {
	"mat_gravity_stone": preload("res://assets/models/nature/gravity_ore.glb"),
	"mat_purification_leaf": preload("res://assets/models/nature/purification_herb.glb"),
}
static var outer_materials := {}

static func build_outer(root: Node3D, id: String) -> Node3D:
	var model := (OUTER_MODELS[id] as PackedScene).instantiate() as Node3D
	for part: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if not outer_materials.has(id):
			var mat := ShaderMaterial.new()
			mat.shader = preload("res://shaders/collapse_world.gdshader")
			mat.set_shader_parameter("use_vertex_color", true)
			mat.set_shader_parameter("use_albedo_tex", true)
			mat.set_shader_parameter("albedo_tex", part.get_active_material(0).albedo_texture)
			outer_materials[id] = mat
		part.material_override = outer_materials[id]
	root.add_child(model)
	return model

static var meshes := {}
static var material: ShaderMaterial
var surface := SurfaceTool.new()

static func build(root: Node3D, id: String, picked := false, variant := "") -> MeshInstance3D:
	var key := id + "_" + str(picked) + "_" + variant
	if not meshes.has(key):
		var art = new()
		art.surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		art.shape(id, picked, variant)
		meshes[key] = art.surface.commit()
	if material == null:
		material = ShaderMaterial.new()
		material.shader = preload("res://shaders/collapse_world.gdshader")
		material.set_shader_parameter("use_vertex_color", true)
		material.set_shader_parameter("albedo_color", Color.WHITE)
	var part := MeshInstance3D.new()
	part.mesh = meshes[key]
	part.material_override = material
	root.add_child(part)
	if picked:
		part.scale = Vector3.ONE * 0.38
	if id == "mat_night_frost_fruit":
		part.scale *= NIGHT_FROST_FRUIT_SCALE
	return part

# Revolved polygon sections, with an optional lean and flattened cross-section.
func form(center: Vector3, height: float, profile: Array, color: Color, sides: int, lean := Vector3.ZERO, width := Vector2.ONE, angle := 0.0) -> void:
	var previous := PackedVector3Array()
	for row in profile:
		var ring := PackedVector3Array()
		for i in sides:
			var a := TAU * i / sides
			var offset := Vector3(cos(a)*width.x, 0, sin(a)*width.y).rotated(Vector3.UP, angle)
			ring.append(center + offset * float(row[1]) + (Vector3.UP * height + lean) * float(row[0]))
		if not previous.is_empty():
			for i in sides:
				var j := (i+1) % sides
				var tint := color.lightened(0.045 * ((i*3) % 4))
				triangle(previous[i], previous[j], ring[i], tint)
				triangle(ring[i], previous[j], ring[j], tint)
		previous = ring

func triangle(a: Vector3, b: Vector3, c: Vector3, tint: Color) -> void:
	var normal := (c-a).cross(b-a)
	if normal.length_squared() < 0.00000000001:
		return
	for p: Vector3 in [a,b,c]:
		surface.set_normal(normal.normalized())
		surface.set_color(tint)
		surface.add_vertex(p)

const ROUND := [[0, 0], [0.08, 0.56], [0.23, 0.87], [0.48, 1], [0.72, 0.88], [0.92, 0.56], [1, 0]]
const LEAF := [[0, 0], [0.33, 0.78], [0.53, 1], [0.83, 0.45], [1, 0]]
const TWIG := [[0, 1], [0.9, 0.82], [1, 0.55]]

func shape(id: String, picked: bool, variant: String = "") -> void:
	match id:
		"mat_gravity_stone":
			form(Vector3.ZERO, 0.74, [[0,0],[0.27,0.82],[0.68,1],[0.91,0.61],[1,0]], Color("#625b78"), 6, Vector3(0.09,0,0), Vector2(0.37,0.33))
			form(Vector3.ZERO, 0.74, [[0.38,0.88],[0.46,0.96],[0.51,0.93]], Color("#baaedf"), 6, Vector3(0.09,0,0), Vector2(0.37,0.33))
		"mat_purification_leaf":
			form(Vector3.ZERO, 0.48, LEAF, Color("#519e86"), 5, Vector3(0.48,0,0), Vector2(0.115,0.28))
			form(Vector3(0,0.03,0), 0.46, LEAF, Color("#badcc4"), 4, Vector3(0.46,0,0), Vector2(0.14,0.028))
			form(Vector3(0.22,0.37,0), 0.19, ROUND, Color("#b3e6da"), 6, Vector3.ZERO, Vector2(0.083,0.083))
		"mat_moss": moss(picked)
		"mat_gel": gel(picked)
		"mat_bubble_fruit": bubble_fruit(picked)
		"mat_adhesive_fruit": adhesive_grass(picked)
		"mat_extension_leaf": extension_shrub(picked)
		"mat_flame_petal": flame_flower(picked, variant == "closed")
		"mat_night_frost_fruit": night_frost_fruit(picked, variant != "closed")
		"mat_ink_sac": ink_sac(picked)
		"mat_reef_shell": reef_shell(picked)
		"mat_crystal": crystal(picked)
		"mat_resin": resin(picked)
		"mat_wood": deadwood(picked)

func radial(angle: float) -> Vector3:
	return Vector3(cos(angle), 0, sin(angle))

func moss(picked: bool) -> void:
	var pads := 3 if picked else 9
	for i in pads:
		var direction := radial(i * 2.4)
		var spread := 0.11 if picked else 0.32
		var at := direction * spread * sqrt(float(i) / pads)
		var height := 0.22 + 0.065 * cos(i * 2.0)
		form(at, height, ROUND, Color("#649341"), 9, direction * 0.04, Vector2(0.25, 0.21))
		for j in 4:
			var curl := radial(j * 1.57 + i)
			var start := at + curl * 0.095 + Vector3.UP * (height * 0.72)
			form(start, 0.07, LEAF, Color("#b2d26a"), 4, curl * 0.12, Vector2(0.05, 0.048))
	for i in (2 if picked else 5):
		var outward := radial(i * 2.4)
		var start := outward * (0.12 if picked else 0.26) + Vector3.UP * 0.16
		var bend := start + outward * 0.05 + Vector3.UP * (0.16 + 0.08 * sin(i))
		form(start, bend.y-start.y, TWIG, Color("#95a151"), 6, outward*0.05, Vector2(0.018, 0.018))
		form(bend, 0.065, TWIG, Color("#b9bc69"), 6, outward*0.068, Vector2(0.015, 0.015))
		form(bend+outward*0.057+Vector3.UP*0.055, 0.07, ROUND, Color("#e2bd72"), 8, outward*0.065, Vector2(0.044, 0.044))

func bubble_fruit(picked: bool) -> void:
	var count := 1 if picked else 4
	for i in count:
		var outward := radial(i * TAU / count + 0.3)
		var foot := outward * (0.13 if not picked else 0.0)
		var stem_height := 0.33 + 0.10 * sin(i * 1.9)
		var lean := outward * (0.14 if not picked else 0.0)
		if not picked:
			form(foot, stem_height, TWIG, Color("#296777"), 5, lean, Vector2(0.045, 0.045))
		var center := foot + lean + Vector3.UP * (stem_height if not picked else 0.025)
		form(center, 0.41, ROUND, Color("#51bad7"), 12, Vector3.ZERO, Vector2(0.205, 0.192))
		form(center + Vector3.UP * 0.22 - outward * 0.137, 0.12, ROUND,
			Color("#dcfaff"), 7, -outward * 0.035, Vector2(0.077, 0.072))
		form(center + Vector3.UP * 0.105, 0.15, ROUND, Color("#2d80aa"), 10, outward * 0.12, Vector2(0.116, 0.12))
		if not picked:
			var edge := radial(i * TAU / count + 1.0)
			form(foot, 0.24, LEAF, Color("#70ad80"), 5, edge * 0.35, Vector2(0.14, 0.06), edge.angle_to(Vector3.RIGHT))

func gel(picked: bool) -> void:
	var centers := [Vector3(-0.17, 0.19, 0.09), Vector3(0.18, 0.09, 0.13), Vector3(0.06, 0.32, -0.14)]
	if picked:
		centers = [Vector3.ZERO]
	var fork := Vector3(0.015, 0.41, -0.22)
	if not picked:
		var base := Vector3(0.025, 0.012, -0.08)
		for j in 7:
			var angle := j * TAU / 7
			var direction := radial(angle)
			form(base, 0.14, LEAF, Color("#527e51"), 6, direction * 0.46,
				Vector2(0.103, 0.035), PI / 2 - angle)
		form(base, fork.y - base.y, TWIG, Color("#537345"), 7,
			Vector3(fork.x-base.x, 0, fork.z-base.z), Vector2(0.052, 0.052))
	for i in centers.size():
		var start: Vector3 = centers[i]
		var radius := 0.36 if picked else 0.265 - i*0.012
		var height := radius * 1.73
		form(start, height, ROUND, Color("#64cd91"), 14, Vector3.ZERO, Vector2(radius, radius))
		var crown := start + Vector3.UP * (height - 0.045)
		if not picked:
			var joint := crown + Vector3(-0.065, 0.15, 0)
			var elbow := Vector3(joint.x, joint.y + 0.065, joint.z - radius * 0.72)
			form(fork, elbow.y - fork.y, TWIG, Color("#617744"), 7,
				Vector3(elbow.x-fork.x, 0, elbow.z-fork.z), Vector2(0.037, 0.037))
			form(joint, elbow.y - joint.y, TWIG, Color("#637b4a"), 7,
				Vector3(elbow.x-joint.x, 0, elbow.z-joint.z), Vector2(0.024, 0.024))
		form(crown-Vector3.UP*0.012, 0.072, ROUND, Color("#397c55"), 8, Vector3.ZERO, Vector2(radius*0.56,radius*0.55))
		for j in 5:
			var direction := radial(j * TAU / 5 + i)
			form(crown+direction*radius*0.85-Vector3.UP*0.07, 0.103, LEAF, Color("#286e59"), 4,
				-direction * radius * 0.73, Vector2(0.084, 0.042), -j*TAU/5-i+PI/2)
		form(crown, 0.15, TWIG, Color("#576d42"), 7, Vector3(-0.065,0,0), Vector2(0.033,0.033))
		for angle: float in [1.96, 4.7]:
			var normal := radial(angle)
			var spot := start + normal * radius * 0.91 + Vector3.UP * height * 0.57
			form(spot, radius * 0.31, ROUND, Color("#ccf7ba"), 8, -normal*0.04,
				Vector2(radius*0.22, radius*0.08), PI/2-angle)

func crystal(picked: bool) -> void:
	if not picked:
		form(Vector3.ZERO, 0.21, ROUND, Color("#4e707e"), 9, Vector3.ZERO, Vector2(0.41,0.32))
	for i in (2 if picked else 5):
		var axis := radial(i * 2.4)
		var at := axis * (0.035 if i==0 else 0.15)
		var height := 1.06 if i==0 else 0.82-i*0.10
		var width := 0.165 if i==0 else 0.125
		var lean := axis * (0.085 if i==0 else 0.20)
		# Build asymmetric planes so alternate faces retain a clear value difference at game scale.
		var faces := [Color("#77def2"),Color("#488fba"),Color("#96e9f1"),Color("#51abc9"),Color("#b9f1ef")]
		for j in 5:
			var a := radial(j * TAU/5) * width
			var b := radial((j+1) * TAU/5) * width
			var shoulder := at + Vector3.UP*height*0.75 + lean*0.75
			var left := shoulder+a+Vector3.UP*(0.045*cos(j*TAU/5))
			var right := shoulder+b+Vector3.UP*(0.045*cos((j+1)*TAU/5))
			triangle(at+a, at+b, left, faces[j])
			triangle(left, at+b, right, faces[j])
			triangle(left, right, at+lean+Vector3.UP*height+axis*0.026, faces[j].lightened(0.36))
			var mid := at.lerp(shoulder,0.55) + (a+b)*0.51
			triangle(mid, mid+(b-a)*0.14, mid+Vector3.UP*height*0.22+lean*0.22, Color("#c4eef1"))
			if picked:
				triangle(at,at+b,at+a,Color("#558b9a"))

func resin(picked: bool) -> void:
	if picked:
		amber(Vector3.ZERO, 0.68, 0.28, 1.1)
		return
	var bark := Color("#775641")
	form(Vector3.ZERO, 0.99, [[0,0.34],[0.2,0.25],[0.7,0.225],[0.95,0.22],[1,0.14],[1.01,0]], bark, 9, Vector3(-0.045,0,0))
	for i in 8:
		var angle := i*TAU/8
		var direction := radial(angle)
		form(direction*0.232, 0.85+0.12*sin(i*4.0), [[0,0.09],[0.18,0.065],[0.63,0.047],[1,0.024]],
			Color("#5d4539"), 5, -direction*0.042+Vector3(-0.045,0,0))
	for i in 3:
		var angle := 1.45+i*TAU/3
		var at := radial(angle)*0.238 + Vector3.UP*(0.16+i*0.077)
		amber(at,0.53-i*0.068,0.131-i*0.01,angle)

func amber(at: Vector3, height: float, radius: float, angle: float) -> void:
	var outward := radial(angle)
	var profile := [[0,0],[0.06,0.52],[0.18,0.9],[0.32,1],[0.51,0.77],[0.73,0.47],[0.94,0.55],[1,0.33],[1.01,0]]
	form(at,height,profile,Color("#985324"),10,-outward*0.05,Vector2(radius,radius))
	var face := at+outward*radius*0.28+Vector3.UP*height*0.055
	form(face,height*0.87,profile,Color("#bf852e"),10,-outward*0.05,Vector2(radius*0.85,radius*0.85))
	var glint := at+outward*radius*0.99+Vector3.UP*height*0.19
	form(glint,height*0.21,ROUND,Color("#dbb678"),8,-outward*0.015,
		Vector2(radius*0.22,radius*0.13),PI/2-angle)

# A short hollow snag with a split lip and a worn patch along its crown.
func deadwood(picked: bool) -> void:
	var heel := Vector3(-0.59, 0.19, -0.16)
	var tip := Vector3(0.57, 0.24, 0.21)
	if picked:
		heel = Vector3(-0.49, 0.14, -0.09)
		tip = Vector3(0.46, 0.17, 0.12)
	var radius := 0.15 if picked else 0.225
	_broken_limb(heel, tip, radius, 0.7)
	if not picked:
		_broken_limb(Vector3(-0.43, 0.12, 0.30), Vector3(0.19, 0.15, -0.31), 0.115, 2.1)
	var joint := heel.lerp(tip, 0.38)
	_broken_limb(joint, joint + Vector3(-0.08, radius * 1.65, -radius * 0.86), radius * 0.37, 3.4)

func _broken_limb(heel: Vector3, tip: Vector3, radius: float, phase: float) -> void:
	var axis := (tip - heel).normalized()
	var side := axis.cross(Vector3.UP).normalized()
	var top := side.cross(axis)
	var bark := [Color("#58412f"), Color("#79563c"), Color("#674b38"), Color("#896950")]
	var foot := PackedVector3Array()
	var middle := PackedVector3Array()
	var lip := PackedVector3Array()
	var inside := PackedVector3Array()
	var back := PackedVector3Array()
	const SIDES := 11
	for i in SIDES:
		var a := i * TAU / SIDES
		var outward := (top * cos(a) + side * sin(a)) * radius
		outward *= 1.0 + 0.085 * sin(3.0 * a + phase)
		foot.append(heel + outward * 0.86)
		middle.append(heel.lerp(tip, 0.53) + outward + side * radius * 0.08)
		# One side has snapped away; a couple of narrow fibres project past it.
		lip.append(tip + outward * 0.91 + axis * radius * (0.43 * cos(2.0*a + phase) + 0.27 * sin(4.0*a)))
		inside.append(lip[i] - outward * (0.35 + 0.16 * cos(a + phase)) + side * radius * 0.07)
		back.append(tip + outward * 0.54 - axis * radius * 0.92)
	for i in SIDES:
		var j := (i + 1) % SIDES
		var tint: Color = bark[(i * 3 + floori(i / 3.0)) % bark.size()]
		tint = tint.lerp(tint.srgb_to_linear(), 0.58)
		triangle(foot[i], middle[i], foot[j], tint)
		triangle(foot[j], middle[i], middle[j], tint)
		triangle(middle[i], lip[i], middle[j], tint)
		triangle(middle[j], lip[i], lip[j], tint)
		triangle(heel, foot[i], foot[j], Color("#8c6e50"))
		var split := Color("#9e825f").darkened(0.09 * (i % 3))
		triangle(lip[i], inside[i], lip[j], split)
		triangle(lip[j], inside[i], inside[j], split)
		triangle(inside[i], back[i], inside[j], Color("#4c3324").srgb_to_linear())
		triangle(inside[j], back[i], back[j], Color("#4c3324").srgb_to_linear())
		triangle(tip - axis * radius, back[j], back[i], Color("#362b23").srgb_to_linear())
		if i == 0 or i == 9:
			# A tapering strip of exposed grain on the upper bark.
			var lift := (middle[i] - heel.lerp(tip, 0.53)).normalized() * radius * 0.025
			var ridge := middle[i].lerp(middle[j], 0.36) + lift
			triangle(foot[i].lerp(middle[i], 0.35) + lift, ridge.lerp(lip[i] + lift, 0.65), ridge, Color("#a08360"))

func adhesive_grass(picked: bool) -> void:
	var count := 1 if picked else 7
	for i in count:
		var outward := radial(float(i) * 2.4)
		var height := 0.46 + 0.15 * cos(i * 1.5)
		var foot := outward * 0.12
		var lean := outward * 0.38
		var tip := foot + lean + Vector3.UP * height
		if picked:
			tip = Vector3.ZERO
		else:
			form(foot, height, LEAF, Color("#648f40"), 5, lean, Vector2(0.082, 0.04), i)
		form(tip, 0.22, ROUND, Color("#b8bb43"), 8, Vector3.UP * 0.02, Vector2(0.11, 0.10))
		form(tip - outward * 0.08 + Vector3.UP * 0.12, 0.064, ROUND,
			Color("#edf38e"), 6, Vector3.ZERO, Vector2(0.038, 0.034))

func extension_shrub(picked: bool) -> void:
	if picked:
		const S := 1.55
		form(Vector3.ZERO, 0.24 * S, LEAF, Color("#a572d6"), 6, Vector3(0.34 * S, 0, 0),
			Vector2(0.12 * S, 0.12 * S))
		return
	const S := 1.5
	for i in 8:
		var angle := float(i) * 2.4
		var branch := radial(angle)
		var crown := (branch * (0.24 + 0.15 * sin(i)) + Vector3.UP * (0.56 + 0.18 * cos(i))) * S
		form(Vector3.ZERO, crown.y, TWIG, Color("#573c65"), 6, branch * crown.length() * 0.40, Vector2(0.055 * S, 0.055 * S))
		for j in 4:
			var spread := radial(angle + float(j) * 1.52)
			var tint := Color("#8b5fb5").lightened(float(j) * 0.09)
			form(crown + spread * (0.015 * S), (0.15 + 0.08 * j) * S, LEAF, tint, 5,
				spread * (0.28 * S), Vector2(0.14 * S, 0.065 * S), angle + j)

func flame_flower(picked: bool, closed: bool = false) -> void:
	if picked:
		# Fiery layered flame petals with a warm glowing ember heart.
		form(Vector3(0.0, 0.02, 0.0), 0.14, TWIG, Color("#3a2724"), 5, Vector3(0.02, 0.0, 0.0), Vector2(0.045, 0.045))
		for i in 3:
			var ang := float(i) * TAU / 3.0 + 0.35
			var out := radial(ang)
			var tint := Color("#e8421e") if i == 0 else (Color("#ff6b2b") if i == 1 else Color("#ff9c38"))
			form(Vector3(0.0, 0.09, 0.0) + out * 0.04, 0.44 - float(i) * 0.04, LEAF, tint, 6,
				out * 0.24, Vector2(0.18, 0.08), -ang + PI * 0.5)
		form(Vector3(0.0, 0.13, 0.0), 0.28, LEAF, Color("#ffe37a"), 6, Vector3(0.03, 0.0, 0.0), Vector2(0.10, 0.07))
		return

	# Wild 火焰花: charred dark-green basal rosette + sturdy dark stem.
	for i in 6:
		var ang := float(i) * TAU / 6.0 + 0.2
		var dir := radial(ang)
		var leaf_lean := 0.24 if closed else 0.36
		form(dir * 0.06, 0.20, LEAF, Color("#2b3429") if closed else Color("#323d30"), 5, dir * leaf_lean, Vector2(0.11, 0.045), -ang + PI * 0.5)

	# Primary tall dark stem
	var crown := Vector3(0.02, 0.58 if closed else 0.62, -0.01)
	form(Vector3.ZERO, crown.y, TWIG, Color("#3b2824"), 7, Vector3(crown.x, 0.0, crown.z), Vector2(0.055, 0.055))
	# Calyx cup
	form(crown - Vector3.UP * 0.04, 0.12, ROUND, Color("#4d2c24"), 7, Vector3.ZERO, Vector2(0.14, 0.14))

	if closed:
		# Nighttime closed bud: petals folded tightly inward into a dark charred crimson bud enclosing the ember core.
		for i in 6:
			var ang := float(i) * TAU / 6.0
			var dir := radial(ang)
			form(crown + dir * 0.055, 0.34, LEAF, Color("#5a1d19"), 6, -dir * 0.055, Vector2(0.115, 0.055), -ang + PI * 0.5)
		for i in 4:
			var ang := float(i) * TAU / 4.0 + 0.35
			var dir := radial(ang)
			form(crown + Vector3.UP * 0.05 + dir * 0.03, 0.30, LEAF, Color("#7c271d"), 5, -dir * 0.03, Vector2(0.08, 0.045), -ang + PI * 0.5)
		form(crown + Vector3.UP * 0.03, 0.30, ROUND, Color("#451816"), 7, Vector3.ZERO, Vector2(0.095, 0.095))
		# Secondary smaller closed side bud
		var cbud_base := Vector3(-0.08, 0.02, 0.06)
		var cbud_top := Vector3(-0.24, 0.39, 0.16)
		form(cbud_base, cbud_top.y - cbud_base.y, TWIG, Color("#3b2824"), 6, Vector3(cbud_top.x - cbud_base.x, 0.0, cbud_top.z - cbud_base.z), Vector2(0.036, 0.036))
		for i in 4:
			var ang := float(i) * TAU / 4.0 + 0.25
			var dir := radial(ang)
			form(cbud_top + dir * 0.03, 0.21, LEAF, Color("#63201a"), 5, -dir * 0.03, Vector2(0.068, 0.038), -ang + PI * 0.5)
		return

	# Outer blazing crimson-orange petals (6)
	for i in 6:
		var ang := float(i) * TAU / 6.0
		var dir := radial(ang)
		form(crown + dir * 0.04, 0.36, LEAF, Color("#d9361c"), 6, dir * 0.34, Vector2(0.145, 0.055), -ang + PI * 0.5)

	# Middle bright fiery-orange petals (6, offset)
	for i in 6:
		var ang := float(i) * TAU / 6.0 + PI / 6.0
		var dir := radial(ang)
		form(crown + Vector3.UP * 0.04 + dir * 0.03, 0.40, LEAF, Color("#ff6826"), 6, dir * 0.22, Vector2(0.12, 0.05), -ang + PI * 0.5)

	# Inner golden-yellow flame tongue petals (4) + ember core
	for i in 4:
		var ang := float(i) * TAU / 4.0 + 0.4
		var dir := radial(ang)
		form(crown + Vector3.UP * 0.08 + dir * 0.02, 0.34, LEAF, Color("#ffb636"), 5, dir * 0.11, Vector2(0.085, 0.045), -ang + PI * 0.5)
	form(crown + Vector3.UP * 0.12, 0.24, ROUND, Color("#fff099"), 8, Vector3.ZERO, Vector2(0.085, 0.085))

	# Secondary smaller side flame bud
	var bud_base := Vector3(-0.08, 0.02, 0.06)
	var bud_top := Vector3(-0.26, 0.42, 0.18)
	form(bud_base, bud_top.y - bud_base.y, TWIG, Color("#3b2824"), 6, Vector3(bud_top.x - bud_base.x, 0.0, bud_top.z - bud_base.z), Vector2(0.036, 0.036))
	for i in 4:
		var ang := float(i) * TAU / 4.0 + 0.3
		var dir := radial(ang)
		form(bud_top + dir * 0.02, 0.24, LEAF, Color("#ff5e24"), 5, dir * 0.14, Vector2(0.085, 0.04), -ang + PI * 0.5)
	form(bud_top + Vector3.UP * 0.06, 0.16, ROUND, Color("#ffd966"), 7, Vector3.ZERO, Vector2(0.055, 0.055))

func night_frost_fruit(picked: bool, blooming: bool = true) -> void:
	if picked:
		# Faceted icy cyan berry cluster with frosty white crystal flecks and dark indigo calyx.
		form(Vector3(0.0, 0.02, 0.0), 0.12, ROUND, Color("#24314f"), 6, Vector3.ZERO, Vector2(0.14, 0.14))
		for i in 3:
			var ang := float(i) * TAU / 3.0 + 0.25
			var out := radial(ang)
			var berry_col := Color("#7ce2ff") if i == 0 else (Color("#9cf0ff") if i == 1 else Color("#5bc6f0"))
			form(Vector3(0.0, 0.10, 0.0) + out * 0.095, 0.26 + float(i % 2) * 0.04, ROUND, berry_col, 6, out * 0.02, Vector2(0.125, 0.12))
			form(Vector3(0.0, 0.24, 0.0) + out * 0.12, 0.13, LEAF, Color("#eefaff"), 4, out * 0.08, Vector2(0.04, 0.03), -ang + PI * 0.5)
		form(Vector3(0.0, 0.18, 0.0), 0.24, ROUND, Color("#c8f7ff"), 6, Vector3.ZERO, Vector2(0.11, 0.11))
		return

	# Wild 夜霜果: frost-blue crystalline basal rosette + slender dark frost-rimmed stem.
	for i in 6:
		var ang := float(i) * TAU / 6.0 + 0.15
		var dir := radial(ang)
		var leaf_col := Color("#467094") if blooming else Color("#3a4e63")
		var lean_len := 0.34 if blooming else 0.22
		form(dir * 0.05, 0.22, LEAF, leaf_col, 5, dir * lean_len, Vector2(0.105, 0.042), -ang + PI * 0.5)

	var crown := Vector3(-0.02, 0.60 if blooming else 0.54, 0.02)
	form(Vector3.ZERO, crown.y, TWIG, Color("#26354d"), 6, Vector3(crown.x, 0.0, crown.z), Vector2(0.046, 0.046))
	form(crown - Vector3.UP * 0.04, 0.12, ROUND, Color("#345070"), 6, Vector3.ZERO, Vector2(0.13, 0.13))

	if not blooming:
		# Daytime closed state: tightly closed pale-slate/frost-blue bud without exposed berries.
		for i in 5:
			var ang := float(i) * TAU / 5.0
			var dir := radial(ang)
			form(crown + dir * 0.05, 0.30, LEAF, Color("#5b7691"), 5, -dir * 0.05, Vector2(0.10, 0.048), -ang + PI * 0.5)
		form(crown + Vector3.UP * 0.04, 0.26, ROUND, Color("#7d9cb8"), 6, Vector3.ZERO, Vector2(0.085, 0.085))
		var sbud_base := Vector3(0.07, 0.02, -0.05)
		var sbud_top := Vector3(0.22, 0.36, -0.14)
		form(sbud_base, sbud_top.y - sbud_base.y, TWIG, Color("#26354d"), 5, Vector3(sbud_top.x - sbud_base.x, 0.0, sbud_top.z - sbud_base.z), Vector2(0.032, 0.032))
		for i in 4:
			var ang := float(i) * TAU / 4.0 + 0.2
			var dir := radial(ang)
			form(sbud_top + dir * 0.028, 0.18, LEAF, Color("#56708a"), 5, -dir * 0.028, Vector2(0.06, 0.035), -ang + PI * 0.5)
		return

	# Nighttime blooming state: crystalline calyx bracts + 4 glowing pale-cyan/ice-white frost berries.
	for i in 5:
		var ang := float(i) * TAU / 5.0
		var dir := radial(ang)
		form(crown + dir * 0.04, 0.30, LEAF, Color("#68bee8"), 5, dir * 0.28, Vector2(0.115, 0.045), -ang + PI * 0.5)
	for i in 4:
		var ang := float(i) * TAU / 4.0 + 0.35
		var dir := radial(ang)
		var berry_pos := crown + Vector3.UP * (0.06 + float(i % 2) * 0.05) + dir * 0.115
		var bcol := Color("#8ce8ff") if i % 2 == 0 else Color("#d2f8ff")
		form(berry_pos, 0.21, ROUND, bcol, 6, Vector3.ZERO, Vector2(0.095, 0.092))
		form(berry_pos + Vector3.UP * 0.16, 0.10, LEAF, Color("#f2fcff"), 4, dir * 0.04, Vector2(0.035, 0.028), -ang + PI * 0.5)
	# Central ice-white crystal crown berry
	form(crown + Vector3.UP * 0.14, 0.22, ROUND, Color("#e4fbff"), 6, Vector3.ZERO, Vector2(0.085, 0.085))

	# Secondary slender side sprig with a suspended frost berry
	var sprig_base := Vector3(0.08, 0.02, -0.05)
	var sprig_top := Vector3(0.25, 0.42, -0.16)
	form(sprig_base, sprig_top.y - sprig_base.y, TWIG, Color("#26354d"), 5, Vector3(sprig_top.x - sprig_base.x, 0.0, sprig_top.z - sprig_base.z), Vector2(0.032, 0.032))
	for i in 3:
		var ang := float(i) * TAU / 3.0 + 0.4
		var dir := radial(ang)
		form(sprig_top + dir * 0.02, 0.18, LEAF, Color("#70c8f0"), 4, dir * 0.13, Vector2(0.065, 0.032), -ang + PI * 0.5)
	form(sprig_top + Vector3.UP * 0.05, 0.18, ROUND, Color("#b8f3ff"), 6, Vector3.ZERO, Vector2(0.08, 0.08))

func ink_sac(picked: bool) -> void:
	if picked:
		form(Vector3(0.0, 0.04, 0.0), 0.34, ROUND, Color("#3a1f58"), 10, Vector3.ZERO, Vector2(0.18, 0.17))
		form(Vector3(0.06, 0.19, -0.05), 0.10, ROUND, Color("#9a6cd4"), 6, Vector3.ZERO, Vector2(0.06, 0.055))
		form(Vector3(-0.07, 0.10, 0.06), 0.18, ROUND, Color("#241138"), 8, Vector3.ZERO, Vector2(0.10, 0.095))
		return
	# Wild 幽墨囊簇: dark violet-black underwater sacs anchored by swaying fronds.
	for i in 5:
		var ang := float(i) * TAU / 5.0 + 0.25
		var outward := radial(ang)
		var foot := outward * 0.15
		var stem_h := 0.26 + 0.10 * sin(float(i) * 1.7)
		var lean := outward * 0.16
		form(foot, stem_h, TWIG, Color("#231433"), 5, lean, Vector2(0.042, 0.042))
		var pod_center := foot + lean + Vector3.UP * stem_h
		var pod_col := Color("#3a1f58") if i % 2 == 0 else Color("#29143f")
		form(pod_center, 0.34, ROUND, pod_col, 10, Vector3.ZERO, Vector2(0.165, 0.155))
		form(pod_center + Vector3.UP * 0.19 - outward * 0.09, 0.09, ROUND, Color("#a57ae0"), 6, Vector3.ZERO, Vector2(0.055, 0.05))
		form(foot + outward * 0.06, 0.22, LEAF, Color("#32204a"), 4, outward * 0.22, Vector2(0.07, 0.03), -ang + PI * 0.5)
	form(Vector3(0.0, 0.14, 0.0), 0.38, ROUND, Color("#1f0f30"), 10, Vector3.ZERO, Vector2(0.19, 0.18))

func reef_shell(picked: bool) -> void:
	if picked:
		form(Vector3(0.0, 0.02, 0.0), 0.22, ROUND, Color("#567f94"), 8, Vector3(0.04, 0.0, 0.0), Vector2(0.22, 0.16))
		form(Vector3(-0.04, 0.12, 0.02), 0.18, LEAF, Color("#88b5c9"), 6, Vector3(0.12, 0.0, -0.05), Vector2(0.14, 0.08), 0.3)
		form(Vector3(0.05, 0.09, -0.04), 0.14, LEAF, Color("#3b5d70"), 5, Vector3(-0.08, 0.0, 0.08), Vector2(0.11, 0.07), -0.6)
		return
	# Wild 礁甲珊瑚: layered calcified blue-slate armor plates rising from a rocky coral base.
	form(Vector3.ZERO, 0.28, ROUND, Color("#385666"), 8, Vector3.ZERO, Vector2(0.46, 0.42))
	for i in 7:
		var ang := float(i) * TAU / 7.0 + 0.2
		var dir := radial(ang)
		var plate_h := 0.46 + 0.14 * cos(float(i) * 1.9)
		var plate_col := Color("#5c879c") if i % 2 == 0 else Color("#7aa9bd")
		form(dir * 0.14 + Vector3.UP * 0.08, plate_h, LEAF, plate_col, 6, dir * 0.26, Vector2(0.22, 0.075), -ang + PI * 0.5)
		form(dir * 0.22 + Vector3.UP * 0.04, plate_h * 0.55, LEAF, Color("#a7d1e0"), 5, dir * 0.32, Vector2(0.12, 0.05), -ang + PI * 0.5)
	form(Vector3(0.0, 0.24, 0.0), 0.44, LEAF, Color("#8dbacc"), 6, Vector3(0.05, 0.0, -0.04), Vector2(0.20, 0.09), 0.4)
