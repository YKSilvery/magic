extends StaticBody3D

# Interactable scenery remains solid after the frontier disables its use.
const GROUP := &"world_fixtures"
var is_collapsed_disabled := false

func _enter_tree() -> void:
	add_to_group(GROUP)
	# Procedural fixtures finish constructing their model during ready/setup.
	_bind_fixture_model.call_deferred()

func notify_navigation_changed() -> void:
	if is_inside_tree():
		get_tree().call_group(&"harvest_navigation", &"obstacle_changed", self)

func _bind_fixture_model() -> void:
	bind_toon_surfaces(self)

func set_collapsed_state(collapsed: bool) -> void:
	if is_collapsed_disabled == collapsed:
		return
	is_collapsed_disabled = collapsed
	_on_collapse_changed()

func _on_collapse_changed() -> void:
	pass

static func disabled(target: Node) -> bool:
	return target.is_in_group(GROUP) and target.get("is_collapsed_disabled") == true

# Item-toon is shared with the inventory. Enable the world frontier only on
# deployed geometry. Instance parameters also survive camera material swaps.
static func bind_toon_surfaces(model: Node3D) -> void:
	for part: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		var mat := part.material_override as ShaderMaterial
		if mat != null and mat.shader == preload("res://shaders/item_toon.gdshader"):
			part.set_instance_shader_parameter("world_fixture", true)
