extends RefCounted

# Faceted field props use the same sunlight and collapse pass as the forest.
static var materials := {}

static func piece(root: Node3D, mesh: Mesh, at: Vector3, tint: Color) -> MeshInstance3D:
	if not materials.has(tint):
		var mat := ShaderMaterial.new()
		mat.shader = preload("res://shaders/collapse_world.gdshader")
		mat.set_shader_parameter("albedo_color", tint)
		materials[tint] = mat
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.position = at
	part.material_override = materials[tint]
	root.add_child(part)
	return part

static func stone(root: Node3D, at: Vector3, size: Vector3, tint: Color) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = size
	return piece(root, box, at, tint)

static func taper(root: Node3D, start: Vector3, end: Vector3, base: float, tip: float, tint: Color, facets := 6) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.radial_segments = facets
	mesh.rings = 0
	mesh.bottom_radius = base
	mesh.top_radius = tip
	mesh.height = start.distance_to(end)
	var part := piece(root, mesh, (start + end) * 0.5, tint)
	part.quaternion = Quaternion(Vector3.UP, (end - start).normalized())
	return part

static func build(root: Node3D, id: String) -> void:
	match id:
		"mat_metal", "mat_pebble":
			for i in 4:
				var pos := Vector3(cos(i * 2.2) * 0.29, 0.0, sin(i * 2.2) * 0.24)
				var height := (0.65 if id == "mat_metal" else 0.3) * (1.0 - i * 0.12)
				var top := pos + Vector3(0.07, height, -0.04)
				taper(root, pos, top, 0.37 - i * 0.025, 0.22, Color("#818578").lightened(i * 0.03), 5)
				if id == "mat_metal":
					var seam := stone(root, top, Vector3(0.30, 0.07, 0.085), Color("#c6986c"))
					seam.rotation.y = i * 1.15
		"mat_fiber":
			for i in 5:
				var dir := Vector3(cos(i * 2.45), 0, sin(i * 2.45))
				var bend := dir * 0.30 + Vector3.UP * (0.43 + 0.04 * i)
				var tip := bend + dir * 0.17 + Vector3.UP * 0.38
				taper(root, dir * 0.09, bend, 0.10, 0.07, Color("#556448"))
				taper(root, bend, tip, 0.077, 0.022, Color("#79825c"))
				taper(root, bend * 0.75, bend * 0.75 + dir * 0.20 + Vector3.UP * 0.04, 0.06, 0.0, Color("#b58ba6"))
				taper(root, bend.lerp(tip, 0.3), bend.lerp(tip, 0.3) - dir * 0.16 + Vector3.UP * 0.08, 0.05, 0.0, Color("#cba8bb"))
				taper(root, tip - Vector3.UP * 0.11, tip + Vector3.UP * 0.06, 0.085, 0.0, Color("#c7b2d3"))
		"mat_parts":
			var shell := stone(root, Vector3(0, 0.25, 0), Vector3(0.86, 0.41, 0.65), Color("#787d70"))
			shell.rotation_degrees.z = -12.0
			var rotor := Vector3(0.11, 0.52, 0.03)
			taper(root, rotor, rotor + Vector3.UP * 0.09, 0.24, 0.24, Color("#b4976c"), 10)
			taper(root, rotor + Vector3.UP * 0.08, rotor + Vector3.UP * 0.15, 0.10, 0.08, Color("#656e68"))
			for i in 8:
				var angle := i * TAU / 8.0
				var tooth := stone(root, rotor + Vector3(cos(angle)*0.25, 0.05, sin(angle)*0.25),
					Vector3(0.12, 0.09, 0.095), Color("#a68a60"))
				tooth.rotation.y = -angle
			for i in 3:
				var a := Vector3(-0.36 + i*0.14, 0.12, 0.36)
				taper(root, a, a + Vector3(-0.14, 0.27, 0.04), 0.045, 0.04, Color("#8a7361"))
