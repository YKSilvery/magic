extends "res://scripts/world/world_fixture.gd"

signal opened

const LootFloat := preload("res://scripts/world/chest_loot_float.gd")
const GUARANTEED_REWARDS := ["mat_parts", "mat_metal"]
const SCROLL := "recipe_scroll"

const OPEN_ANGLE := -108.0
const SETTLE_TIME := 1.24

var is_open := false
@export var contains_forest_loot := true
var ground_tint := Color("#7aa86e")
var _elapsed := 0.0

@onready var _lid: Node3D = $Model/Lid
@onready var _lid_shape: CollisionShape3D = $LidCollision

func _ready() -> void:
	set_physics_process(false)
	_bind_chest_materials()

func _bind_chest_materials() -> void:
	var surfaces := {}
	for part: MeshInstance3D in [$Model/Case, _lid]:
		for index in part.mesh.get_surface_count():
			var original := part.mesh.surface_get_material(index) as BaseMaterial3D
			if not surfaces.has(original):
				var material := ShaderMaterial.new()
				material.shader = preload("res://shaders/chest_surface.gdshader")
				material.set_shader_parameter("albedo_tint", original.albedo_color)
				material.set_shader_parameter("albedo_map", original.albedo_texture)
				material.set_shader_parameter("ground_tint", ground_tint)
				material.set_shader_parameter("metallic", original.metallic)
				material.set_shader_parameter("roughness", original.roughness)
				material.set_shader_parameter("specular", original.metallic_specular)
				surfaces[original] = material
			part.set_surface_override_material(index, surfaces[original])

static func prewarm_loot_visuals(parent: Node3D) -> void:
	# Draw the actual reward surfaces, both outline passes and the instanced
	# sparkle mesh behind the loading screen, without spawning gameplay items.
	var preview := RigidBody3D.new()
	preview.freeze = true
	preview.collision_layer = 0
	preview.collision_mask = 0
	parent.add_child(preview)
	for item_id: String in GUARANTEED_REWARDS + [SCROLL]:
		var model := ItemMeshBuilder.build_item_visual(item_id)
		model.position.x = preview.get_child_count() * 0.45
		preview.add_child(model)
	preview.add_child(LootFloat.new())

func open_chest() -> bool:
	if is_open or is_collapsed_disabled:
		return false
	is_open = true
	set_physics_process(true)
	if contains_forest_loot:
		_release_loot()
	opened.emit()
	return true

func _release_loot() -> void:
	var spawner = get_tree().get_first_node_in_group("world_loot_spawners")
	if spawner == null or spawner.world_controller == null:
		return
	var rewards := GUARANTEED_REWARDS.duplicate()
	if randf() < 0.5:
		rewards.append(SCROLL)
	var start_angle := randf() * TAU
	for i in rewards.size():
		var angle := start_angle + TAU * i / rewards.size()
		var dir := Vector3(cos(angle), 0, sin(angle))
		var drop: RigidBody3D = spawner.spawn_physical_item(ItemInstance.new(rewards[i]), global_position + Vector3.UP * 0.42, dir)
		if drop != null:
			drop.linear_velocity = dir * 1.6 + Vector3.UP * 3.4
			drop.add_child(LootFloat.new())

func _physics_process(delta: float) -> void:
	_elapsed += delta
	var angle := OPEN_ANGLE
	if _elapsed < SETTLE_TIME:
		# The hinge snaps past its stop, then settles through progressively smaller rebounds.
		var spring := exp(-5.5 * _elapsed) * (cos(18.0 * _elapsed) + 0.12 * sin(18.0 * _elapsed))
		angle *= 1.0 - spring
	else:
		set_physics_process(false)
	_lid.rotation_degrees.x = angle
	_lid_shape.transform = _lid.transform

func get_hover_info(_detailed: bool = false) -> Dictionary:
	return {
		"title": "普通宝箱",
		"body": "已开启" if is_open else "点击靠近并打开",
		"accent": Color(0.90, 0.71, 0.40),
	}
