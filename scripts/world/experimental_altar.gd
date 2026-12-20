extends "res://scripts/world/cognition_altar.gd"

const RADIUS := 0.47
const Dissolve := preload("res://scripts/visual/loot_dissolve.gd")
static var _model: ArrayMesh
var spent := false
var reserved_by := ""
var _visual: MeshInstance3D

static func spawn(parent: Node3D, local_pos: Vector3, yaw: float) -> Node3D:
	var altar: Node3D = new()
	altar.name = "ExperimentalAltar"
	altar.position = local_pos
	altar.rotation.y = yaw
	parent.add_child(altar)
	return altar

func _build_altar() -> void:
	_add_body(RADIUS, 1.0)
	_visual = build_visual()
	add_child(_visual)
	add_to_group("experimental_altars")

func available_to(player: Node3D) -> bool:
	return not spent and super.available_to(player)

func site_id() -> String:
	var world := get_tree().get_first_node_in_group("world_controller") as WorldController
	var seed_value := world.get_world_seed() if world != null else 0
	return "altar:%d:%d:%s" % [RecipeUnlockManager.current_layer, seed_value, Vector3i((global_position * 100).round())]

static func find_site(tree: SceneTree, id: String) -> Node3D:
	for altar in tree.get_nodes_in_group("experimental_altars"):
		if not altar.spent and altar.site_id() == id:
			return altar
	return null

func consume(animate := true) -> void:
	if spent:
		return
	spent = true
	collision_layer = 0
	remove_from_group("interactables")
	remove_from_group("cognition_altars")
	var tent := get_parent()
	if tent.is_in_group("altar_tents"):
		tent.remove_from_group("altar_tents")
		tent.add_to_group("spent_altar_tents")
	notify_navigation_changed()
	if animate:
		Dissolve.play(_visual, tent, Color("#c4dfd2"), Prototype.COPPER)
	hide()
	queue_free()

static func build_visual() -> MeshInstance3D:
	if _model == null:
		_model = Prototype.new().build_model()
	var visual := MeshInstance3D.new()
	visual.mesh = _model
	return visual

func get_hover_info(detailed: bool = false) -> Dictionary:
	var info := super.get_hover_info(detailed)
	info.title = "微型实验认知祭坛"
	info.body += "\n实验装置仅能使用一次，领取后化为烟尘。"
	return info

# A single vertex-coloured surface shared by all tents.
class Prototype extends "res://scripts/world/magic_resource_art.gd":
	const IRON := Color("#565954")
	const COPPER := Color("#947962")
	const BRASS := Color("#b3a383")
	const JADE := Color("#adc8ba")

	# collapse_world reads vertex colours directly in linear space.
	func triangle(a: Vector3, b: Vector3, c: Vector3, tint: Color) -> void:
		super.triangle(a, b, c, tint.srgb_to_linear())

	func build_model() -> ArrayMesh:
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		var mat := ShaderMaterial.new()
		mat.shader = preload("res://shaders/collapse_world.gdshader")
		mat.set_shader_parameter("use_vertex_color", true)
		surface.set_material(mat)
		# Two worn octagonal stones sandwich the exposed copper windings.
		form(Vector3.ZERO, 0.14, [[0, 0], [0, 0.51], [0.7, 0.51], [1, 0.46], [1, 0]],
			Color("#88897e"), 8, Vector3.ZERO, Vector2.ONE, PI / 8)
		form(Vector3.UP * 0.14, 0.23, [[0, 0.39], [1, 0.35], [1, 0]], IRON, 8)
		for i in 3:
			form(Vector3.UP * (0.16 + i * 0.067), 0.04, [[0, 0.34], [0.5, 0.41], [1, 0.34]], COPPER, 12)
		form(Vector3.UP * 0.36, 0.09, [[0, 0.38], [0.3, 0.45], [1, 0.45], [1, 0]], Color("#aaa797"), 8)
		form(Vector3.UP * 0.45, 0.06, [[0, 0.27], [0.6, 0.27], [1, 0.19], [1, 0]], BRASS, 10)
		form(Vector3.UP * 0.51, 0.03, [[0, 0.19], [1, 0.17], [1, 0]], IRON, 10)
		for i in 12:
			var mark := radial(i * TAU / 12) * 0.34 + Vector3.UP * 0.45
			_rod(mark, mark + Vector3.UP * 0.012, 0.029 if i % 3 == 0 else 0.015, IRON, 4)
		# An unfinished armature: the right bow ends at a bare brass contact.
		for side: float in [-1.0, 1.0]:
			var foot := Vector3(side * 0.32, 0.43, -0.05)
			var elbow := Vector3(side * 0.41, 0.71, -0.09)
			var tip := Vector3(side * 0.24, 0.96, -0.09) if side < 0 else elbow
			_rod(foot, elbow, 0.065, IRON)
			_rod(elbow - Vector3.BACK * 0.066, elbow + Vector3.BACK * 0.066, 0.071, COPPER)
			_rod(elbow + Vector3.BACK * 0.065, elbow + Vector3.BACK * 0.082, 0.036, BRASS, 6)
			if side < 0:
				_rod(elbow, tip, 0.051, COPPER)
			_rod(tip, tip + Vector3.LEFT * side * 0.105, 0.06, BRASS)
			_rod(foot, foot.lerp(elbow, 0.28), 0.079, BRASS)
		form(Vector3.UP * 0.56, 0.52, [[0, 0], [0.31, 0.16], [0.64, 0.14], [1, 0]], JADE, 5, Vector3(0.04, 0, 0))
		# Front (+Z): three contact lamps echo the exchange board. A loose
		# insulated lead runs from the side of the panel to the short bow.
		var face := Vector3(0, 0.26, 0.39)
		_rod(face - Vector3.BACK * 0.08, face + Vector3.BACK * 0.05, 0.17, IRON, 6)
		for i in 3:
			var angle := TAU * i / 3
			var pin := face + Vector3(sin(angle) * 0.091, cos(angle) * 0.091, 0.05)
			_rod(pin, pin + Vector3.BACK * 0.025, 0.037, JADE if i == 0 else BRASS)
		var lead := [face + Vector3.RIGHT * 0.12, Vector3(0.31, 0.16, 0.36),
			Vector3(0.46, 0.33, 0.17), Vector3(0.4, 0.66, -0.06)]
		for i in lead.size() - 1:
			_rod(lead[i], lead[i + 1], 0.025, Color("#796057"))
		return surface.commit()

	func _rod(a: Vector3, b: Vector3, radius: float, tint: Color, sides := 8) -> void:
		var axis := (b - a).normalized()
		var edge := axis.cross(Vector3.RIGHT if absf(axis.x) < 0.9 else Vector3.UP).normalized() * radius
		for i in sides:
			var p := edge.rotated(axis, -TAU * i / sides)
			var q := edge.rotated(axis, -TAU * (i + 1) / sides)
			triangle(a + p, a + q, b + p, tint)
			triangle(b + p, a + q, b + q, tint)
			triangle(a, a + q, a + p, tint)
			triangle(b, b + p, b + q, tint)
