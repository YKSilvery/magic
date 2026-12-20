extends Node3D

const Dummy := preload("res://scenes/world/training_dummy.tscn")
const HALF_SIZE := 80.0
const SPAWN := Vector3(0, 0.25, 0)

var hits := 0
var last_damage := 0.0
var total_damage := 0.0

func _ready() -> void:
	name = "DeveloperRange"
	var floor_body := StaticBody3D.new()
	floor_body.collision_mask = 0
	add_child(floor_body)
	var box := BoxShape3D.new()
	box.size = Vector3(HALF_SIZE * 2, 0.4, HALF_SIZE * 2)
	var shape := CollisionShape3D.new()
	shape.shape = box
	shape.position.y = -0.2
	floor_body.add_child(shape)
	var surface := MeshInstance3D.new()
	var mesh := PlaneMesh.new()
	mesh.size = Vector2.ONE * HALF_SIZE * 2
	var material := ShaderMaterial.new()
	material.shader = preload("res://shaders/developer_range.gdshader")
	mesh.material = material
	surface.mesh = mesh
	floor_body.add_child(surface)
	var nav := NavigationRegion3D.new()
	var plane := NavigationMesh.new()
	var r := HALF_SIZE - 0.6
	plane.vertices = PackedVector3Array([Vector3(-r, 0, -r), Vector3(r, 0, -r), Vector3(r, 0, r), Vector3(-r, 0, r)])
	plane.add_polygon(PackedInt32Array([0, 1, 2, 3]))
	nav.navigation_mesh = plane
	add_child(nav)

# With no biome loaded, world items, enemies and projectiles share WorldContainer.
func clear_field(game: GameRoot) -> void:
	game.interaction_controller.clear_active()
	game.vial_aim.cancel()
	game._stop_wand_autofire()
	for child in game.world_container.get_children():
		if child != self:
			game.world_container.remove_child(child)
			child.queue_free()
	hits = 0
	last_damage = 0.0
	total_damage = 0.0

func reset_trial(game: GameRoot) -> void:
	clear_field(game)
	game.slime_stats.reset()
	game.player.reset_position(SPAWN)
	game.hud.reset_overlays()
	game.camera_rig.clear_camera_shakes()
	for i in range(3):
		var offset := Vector3((i - 1) * 4, 0, -5 - i * 2)
		add_dummy(game, offset.rotated(Vector3.UP, game.camera_rig.yaw_angle))

func contains_point(point: Vector2) -> bool:
	return point.is_finite() and maxf(absf(point.x), absf(point.y)) <= HALF_SIZE - 2

func add_dummy(game: GameRoot, point: Vector3) -> void:
	var dummy := Dummy.instantiate()
	dummy.position = point
	dummy.rotation.y = game.camera_rig.yaw_angle
	dummy.direct_hit.connect(func(damage: float):
		hits += 1
		last_damage = damage
		total_damage += damage
	)
	game.world_container.add_child(dummy, true)
