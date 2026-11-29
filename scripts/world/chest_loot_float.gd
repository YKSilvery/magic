extends Node3D

const HOLD := 10.0
const FADE := 0.65

static var _sparkle_mesh: BoxMesh

var elapsed := 0.0
var _drop: RigidBody3D
var _particles: CPUParticles3D
var _glow: ShaderMaterial
var _outline: ShaderMaterial
var _overlaid: Array[MeshInstance3D] = []
var _previous_damp := 0.0
var _previous_gravity := 1.0
var _previous_damp_mode: RigidBody3D.DampMode

func _ready() -> void:
	_drop = get_parent() as RigidBody3D
	_previous_damp = _drop.linear_damp
	_previous_gravity = _drop.gravity_scale
	_previous_damp_mode = _drop.linear_damp_mode
	_drop.gravity_scale = 0.0
	_drop.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	_drop.linear_damp = 3.4
	_drop.angular_velocity *= 0.22
	_glow = ShaderMaterial.new()
	_glow.shader = preload("res://shaders/chest_loot_glow.gdshader")
	_outline = ShaderMaterial.new()
	_outline.shader = preload("res://shaders/chest_loot_outline.gdshader")
	_glow.next_pass = _outline
	_drop.sleeping = false
	for visual in _drop.find_children("*", "MeshInstance3D", true, false):
		var mesh := visual as MeshInstance3D
		if mesh.mesh != null and mesh.material_overlay == null:
			mesh.material_overlay = _glow
			_overlaid.append(mesh)
	_particles = CPUParticles3D.new()
	_particles.amount = 9
	_particles.lifetime = 0.85
	_particles.mesh = _get_sparkle_mesh()
	_particles.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	_particles.emission_sphere_radius = 0.22
	_particles.gravity = Vector3.ZERO
	_particles.direction = Vector3.UP
	_particles.initial_velocity_min = 0.15
	_particles.initial_velocity_max = 0.39
	_particles.spread = 27.0
	_particles.scale_amount_min = 0.44
	_particles.scale_amount_max = 1.0
	_particles.local_coords = false
	add_child(_particles)

static func _get_sparkle_mesh() -> BoxMesh:
	if _sparkle_mesh != null:
		return _sparkle_mesh
	_sparkle_mesh = BoxMesh.new()
	_sparkle_mesh.size = Vector3.ONE * 0.029
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	_sparkle_mesh.material = mat
	return _sparkle_mesh

func _physics_process(delta: float) -> void:
	elapsed += delta
	if elapsed < HOLD:
		return
	var strength := clampf(1.0 - (elapsed - HOLD) / FADE, 0.0, 1.0)
	_glow.set_shader_parameter("strength", strength)
	_outline.set_shader_parameter("strength", strength)
	_particles.color = Color(1.0, 1.0, 1.0, strength)
	if strength > 0.0:
		return
	for mesh in _overlaid:
		if is_instance_valid(mesh) and mesh.material_overlay == _glow:
			mesh.material_overlay = null
	_drop.gravity_scale = _previous_gravity
	_drop.linear_damp = _previous_damp
	_drop.linear_damp_mode = _previous_damp_mode
	_drop.sleeping = false
	queue_free()
