extends Node3D

var anchor: Node3D
var item_id := ""
var _model: Node3D
var _bounds := AABB()
var _sweep_elapsed := INF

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
	var handle := _model.get_node_or_null("Grip") as Marker3D
	if handle != null:
		grip = _model.transform * handle.position
	elif ItemDatabase.get_item(id).category in ["tool", "weapon"]:
		grip.y = _bounds.position.y + _bounds.size.y * 0.26
	_model.position = -grip
	add_child(_model)
	_process(0.0)

func begin_sweep() -> void:
	_sweep_elapsed = 0.0

func _process(delta: float) -> void:
	# Only the grip follows body size. The item's meshes stay in world units.
	var frame := anchor.global_transform
	var basis := frame.basis.orthonormalized()
	var grip := frame * Vector3(0.36, 0.29, 0.23)
	grip += basis.x * _bounds.size.x * 0.24
	grip.y = maxf(grip.y, frame.origin.y - _model.position.y - _bounds.position.y + 0.04)
	if _sweep_elapsed < PlayerController.ATTACK_ANIM_DURATION:
		var progress := _sweep_elapsed / PlayerController.ATTACK_ANIM_DURATION
		var angle := lerpf(-1.25, 1.25, smoothstep(0.0, 0.7, progress))
		var lift := sin(progress * PI)
		grip += basis * Vector3(sin(angle), 0.14, cos(angle)) * (lift * 0.39)
		basis = basis * Basis(Vector3.UP, angle * lift) * Basis(Vector3.RIGHT, 1.18 * lift)
		_sweep_elapsed += delta
	global_transform = Transform3D(basis, grip)
