extends RefCounted

const IDS := ["mat_gel", "mat_moss", "mat_resin", "mat_crystal", "mat_wood", "mat_bubble_fruit"]
static var meshes := {}
static var material: ShaderMaterial
var surface := SurfaceTool.new()

static func build(root: Node3D, id: String, picked := false) -> MeshInstance3D:
	var key := id + str(picked)
	if not meshes.has(key):
		var art = new()
		art.surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		art.shape(id, picked)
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

func shape(id: String, picked: bool) -> void:
	match id:
		"mat_moss": moss(picked)
		"mat_gel": gel(picked)
		"mat_bubble_fruit": bubble_fruit(picked)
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
