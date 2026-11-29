extends Node3D

var anchor: Node3D
var item_id := ""
var _model: Node3D
var _bounds := AABB()

func attach(to: Node3D) -> void:
	anchor = to
	name = "HeldItem"
	top_level = true

func _ready() -> void:
	set_process(false)

func show_item(id: String) -> void:
	if item_id == id:
		return
	item_id = id
	if is_instance_valid(_model):
		remove_child(_model)
		_model.queue_free()
		_model = null
	set_process(not id.is_empty())
	if id.is_empty():
		return
	_model = ItemMeshBuilder.build_world_visual(id)
	_bounds = ItemMeshBuilder.compute_local_aabb(_model)
	var grip := _bounds.get_center()
	if ItemDatabase.get_item(id).category in ["tool", "weapon"]:
		grip.y = _bounds.position.y + _bounds.size.y * 0.26
	_model.position = -grip
	add_child(_model)
	_process(0.0)

func _process(_delta: float) -> void:
	# Only the grip follows body size. The item's meshes stay in world units.
	var frame := anchor.global_transform
	var basis := frame.basis.orthonormalized()
	var grip := frame * Vector3(0.36, 0.29, 0.23)
	grip += basis.x * _bounds.size.x * 0.24
	grip.y = maxf(grip.y, frame.origin.y - _model.position.y - _bounds.position.y + 0.04)
	global_transform = Transform3D(basis, grip)
