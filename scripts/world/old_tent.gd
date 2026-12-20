class_name OldTent
extends Node3D

const FLOOR := Rect2(-2.2, -2.3, 4.4, 5.2)
const CLEARANCE := 4.2 # Includes the stakes and an open approach to the entrance.
const MODEL := preload("res://assets/models/buildings/old_tent.glb")
const ExperimentalAltar := preload("res://scripts/world/experimental_altar.gd")

var record_issued := false

func _ready() -> void:
	_bind_canvas($Model)
	# CameraRig fades only the part crossed by the sight line, keeping its shadow.
	$Model/Canopy.set_meta("occluder_alpha", 0.0)
	$Canopy.set_meta("cutaway_roof", true)
	for body: StaticBody3D in [$West, $East, $Rear, $Entry, $Canopy]:
		var panel := $Model.get_node(NodePath(body.name)) as MeshInstance3D
		body.add_to_group("occluders")
		body.set_meta("occluder_mesh", panel)
		body.collision_layer |= CameraRig.WALK_SURFACE_MASK
		body.set_meta("walk_surface", _floor_below_panel)


static func _bind_canvas(model: Node3D) -> void:
	var canvas := ShaderMaterial.new()
	canvas.shader = preload("res://shaders/tent_canvas.gdshader")
	var original := model.get_node("Canopy").get_active_material(0) as BaseMaterial3D
	canvas.set_shader_parameter("albedo_map", original.albedo_texture)
	for part in model.get_children():
		if part is MeshInstance3D and part.get_active_material(0) == original:
			part.material_override = canvas


static func prewarm_visuals(parent: Node3D) -> void:
	var model := MODEL.instantiate() as Node3D
	_bind_canvas(model)
	model.scale = Vector3.ONE * 0.02
	parent.add_child(model)


func _floor_below_panel(hit: Dictionary, radius: float) -> Vector3:
	var p := to_local(hit.position)
	p.y = 0.0
	var normal := global_basis.inverse() * (hit.normal as Vector3)
	normal.y = 0.0
	# An exterior wall click stays outside. Roof hits and interior faces project
	# down within the walls, leaving room for the slime and both rear work areas.
	if hit.collider != $Canopy and normal.dot(p) > 0.0:
		return to_global(p + normal.normalized() * radius)
	var interior := Rect2($West/Wall.position.x, $Rear/Wall.position.z,
		$East/Wall.position.x - $West/Wall.position.x, $Entry/Left.position.z - $Rear/Wall.position.z)
	var inset := interior.grow(-radius - 0.1)
	var foot := Vector2(p.x, p.z).clamp(inset.position, inset.end)
	var bench := $Equipment/Bench as CollisionShape3D
	var half_size := (bench.shape as BoxShape3D).size * 0.5
	var left := bench.position.x - half_size.x - radius
	var front := bench.position.z + half_size.z + radius
	var station := _station_bounds()
	if station.has_area():
		var right := station.end.x + radius
		var edge := station.end.y + radius
		if foot.x < right and foot.y < edge:
			if right <= left and right - foot.x < edge - foot.y:
				foot.x = right
			else:
				foot.y = edge
	if foot.x > left and foot.y < front:
		if foot.x - left < front - foot.y:
			foot.x = left
		else:
			foot.y = front
	return to_global(Vector3(foot.x, 0.0, foot.y))


func _station_bounds() -> Rect2:
	var altar := get_node_or_null("ExperimentalAltar") as ExperimentalAltar
	if altar != null and not altar.spent:
		return Rect2(Vector2(altar.position.x, altar.position.z), Vector2.ZERO).grow(ExperimentalAltar.RADIUS)
	if is_in_group("distiller_tents"):
		# On guests this is a nearby item replica, not a child of the tent.
		for station: PhysicalItem in get_tree().get_nodes_in_group("derelict_distillers"):
			var local := to_local(station.global_position)
			var center := Vector2(local.x, local.z)
			if FLOOR.has_point(center) and not station.is_queued_for_deletion():
				var half := Vector2(station._base_half_extents.x, station._base_half_extents.z)
				return Rect2(center - half, half * 2.0)
	return Rect2()


func notify_navigation_changed() -> void:
	for body in get_children():
		if body is StaticBody3D:
			get_tree().call_group(&"harvest_navigation", &"obstacle_changed", body)
