extends "res://scripts/world/world_fixture.gd"

const Art = preload("res://scripts/world/forest_resource_art.gd")

func _ready() -> void:
	add_to_group("interactables")
	add_to_group("cognition_altars")
	set_meta("interact_type", "cognition_altar")
	set_meta("interact_radius_bonus", 0.35)
	collision_layer = (1 << 1) | (1 << 4)
	collision_mask = 0
	_build_altar()

func _add_body(radius: float, height: float) -> void:
	var collider := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = radius
	shape.height = height
	collider.shape = shape
	collider.position.y = height * 0.5
	add_child(collider)

func _build_altar() -> void:
	_add_body(0.73, 1.45)
	var up := Vector3.UP
	Art.taper(self, Vector3.ZERO, up * 0.18, 0.96, 0.90, Color("#a39e8b"), 8)
	Art.taper(self, up * 0.18, up * 0.31, 0.75, 0.66, Color("#c2bca5"), 8)
	Art.taper(self, up * 0.31, up * 0.58, 0.58, 0.48, Color("#827e70"), 8)
	Art.taper(self, up * 0.58, up * 0.67, 0.57, 0.57, Color("#b6a378"), 8)
	Art.taper(self, up * 0.67, up * 1.05, 0.055, 0.20, Color("#8ea69b"), 5)
	Art.taper(self, up * 1.05, up * 1.66, 0.20, 0.0, Color("#d5e8c8"), 5)
	for i in 4:
		var dir := Vector3(cos(i*PI/2.0), 0, sin(i*PI/2.0))
		var base := dir * 0.46 + up * 0.63
		var bend := dir * 0.55 + up * 0.91
		Art.taper(self, base, bend, 0.118, 0.085, Color("#b5b098"), 5)
		Art.taper(self, bend, dir * 0.36 + up * 1.16, 0.085, 0.025, Color("#c7bc9a"), 5)

func available_to(player: Node3D) -> bool:
	if is_collapsed_disabled or not is_instance_valid(player) or not is_inside_tree() or not player.is_inside_tree():
		return false
	var delta := global_position - player.global_position
	return Vector2(delta.x, delta.z).length() <= GameConfig.INTERACT_DISTANCE + 0.75 and absf(delta.y) < 2.0

func get_hover_info(_detailed: bool = false) -> Dictionary:
	return {"title": "认知祭坛", "body": "投入一枚认知水晶和一个普通、罕见或稀有构件，从三个同级构件中选择一个。", "accent": Color("#c2dbc3")}
