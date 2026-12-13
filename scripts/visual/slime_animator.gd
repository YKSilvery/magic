extends RefCounted

enum AnimMode {
	IDLE = 0,
	MOVING = 1,
	CHARGING = 2,
	AIRBORNE = 3,
	SURFACE_FLOAT = 4,
}

const ATTACK_ANIM_DURATION := 0.24
const EYE_L_BASE_POS := Vector3(-0.115, 0.34, 0.44)
const EYE_R_BASE_POS := Vector3(0.115, 0.34, 0.44)
const DEFAULT_POSTERIZE_FPS := 8.0
const DEFAULT_BREATH_SPEED := 2.4
const DEFAULT_BREATH_AMP := 0.055

var body_mesh: Node3D = null
var shadow_caster: Node3D = null
var eye_l: Node3D = null
var eye_r: Node3D = null

var posterize_fps: float = DEFAULT_POSTERIZE_FPS
var idle_breath_speed: float = DEFAULT_BREATH_SPEED
var idle_breath_amp: float = DEFAULT_BREATH_AMP

var anim_clock: float = 0.0
var last_anim_step: int = -1
var force_snap: bool = true

var jelly_squash: float = 0.0
var walk_phase: float = 0.0
var attack_active: bool = false
var attack_time: float = 0.0

var mode: int = AnimMode.IDLE
var horiz_speed: float = 0.0
var vertical_speed: float = 0.0
var charge_ratio: float = 0.0


func bind(p_body: Node3D, p_shadow: Node3D, p_eye_l: Node3D, p_eye_r: Node3D) -> void:
	body_mesh = p_body
	shadow_caster = p_shadow
	eye_l = p_eye_l
	eye_r = p_eye_r
	force_snap = true


func reset() -> void:
	jelly_squash = 0.0
	walk_phase = 0.0
	attack_active = false
	attack_time = 0.0
	mode = AnimMode.IDLE
	horiz_speed = 0.0
	vertical_speed = 0.0
	charge_ratio = 0.0
	force_snap = true


func set_motion_state(p_mode: int, p_horiz_speed: float, p_vertical_speed: float = 0.0, p_charge_ratio: float = 0.0) -> void:
	var prev_mode := mode
	mode = clampi(p_mode, AnimMode.IDLE, AnimMode.SURFACE_FLOAT)
	horiz_speed = maxf(p_horiz_speed, 0.0)
	vertical_speed = p_vertical_speed if is_finite(p_vertical_speed) else 0.0
	charge_ratio = clampf(p_charge_ratio, 0.0, 1.0)
	if prev_mode != mode:
		force_snap = true


func trigger_squash(amount: float) -> void:
	jelly_squash = amount
	force_snap = true


func trigger_attack() -> void:
	if attack_active and attack_time < 0.02:
		return
	attack_active = true
	attack_time = 0.0
	jelly_squash = 0.0
	force_snap = false
	var fps := maxf(posterize_fps, 1.0)
	last_anim_step = int(floor(anim_clock * fps))
	_apply_posterized_pose(float(last_anim_step) / fps)


func pack_network_anim_state() -> int:
	return (mode & 0x7) | (roundi(clampf(charge_ratio, 0.0, 1.0) * 100.0) << 3)


static func unpack_network_anim_mode(packed: int) -> int:
	return clampi(packed & 0x7, AnimMode.IDLE, AnimMode.SURFACE_FLOAT)


static func unpack_network_charge_ratio(packed: int) -> float:
	return clampf(float((packed >> 3) & 0x7F) * 0.01, 0.0, 1.0)


# Advances the posterized clock and updates visual nodes.
# Returns true on the exact frame an attack animation finishes.
func step(delta: float, auto_advance_walk: bool = false) -> bool:
	if body_mesh == null:
		return false
	var dt := maxf(delta, 0.0)
	anim_clock += dt
	jelly_squash = move_toward(jelly_squash, 0.0, dt * 2.2)

	if auto_advance_walk and mode == AnimMode.MOVING and horiz_speed > 0.08:
		walk_phase += dt * maxf(horiz_speed * 2.4, 3.0)

	var attack_finished := false
	if attack_active:
		attack_time += dt
		if attack_time >= ATTACK_ANIM_DURATION:
			attack_active = false
			attack_time = 0.0
			force_snap = true
			attack_finished = true

	var fps := maxf(posterize_fps, 1.0)
	var step_idx := int(floor(anim_clock * fps))
	if step_idx != last_anim_step or force_snap:
		last_anim_step = step_idx
		force_snap = false
		var q_time := float(step_idx) / fps
		_apply_posterized_pose(q_time)

	return attack_finished


func _apply_posterized_pose(q_time: float) -> void:
	if body_mesh == null:
		return

	if attack_active:
		apply_attack_pose(body_mesh, shadow_caster, eye_l, eye_r, attack_time)
		return

	var sy := 1.0
	var sxz := 1.0
	var tilt_x := 0.0
	var tilt_z := 0.0
	var local_offset := Vector3.ZERO
	var eye_squint_y := 1.0

	match mode:
		AnimMode.CHARGING:
			var q := clampf(charge_ratio, 0.0, 1.0)
			var wobble := sin(q_time * 14.0) * 0.03 * q
			sy = 1.0 - q * 0.34 + wobble
			sxz = 1.0 + q * 0.26 - wobble * 0.55
			eye_squint_y = lerpf(1.0, 0.74, q)
		AnimMode.AIRBORNE:
			var air_stretch := clampf(vertical_speed * 0.045, -0.14, 0.24)
			sy = 1.0 + air_stretch - jelly_squash * 0.6
			sxz = 1.0 - air_stretch * 0.52 + jelly_squash * 0.35
			tilt_x = clampf(-vertical_speed * 0.035, -0.18, 0.18)
		AnimMode.SURFACE_FLOAT:
			var wave := sin(q_time * 3.1)
			sy = 1.0 - 0.055 * wave - jelly_squash
			sxz = 1.0 + 0.035 * wave + 0.55 * jelly_squash
			local_offset.y = 0.045 * wave
			tilt_z = 0.052 * cos(q_time * 2.4)
			tilt_x = 0.03 * wave + 0.028 * horiz_speed
		AnimMode.MOVING:
			apply_walk_pose(body_mesh, shadow_caster, eye_l, eye_r, walk_phase, jelly_squash)
			return
		_:
			# Idle breathing: volume-preserving bun pulse with flat bottom flush at y = 0.0
			var breath := sin(q_time * idle_breath_speed)
			sy = 1.0 + breath * idle_breath_amp - jelly_squash
			sxz = 1.0 - breath * idle_breath_amp * 0.55 + jelly_squash * 0.55
			local_offset = Vector3.ZERO
			eye_squint_y = 1.0 + breath * 0.06

	sy = clampf(sy, 0.55, 1.45)
	sxz = clampf(sxz, 0.65, 1.45)
	apply_slime_pose(body_mesh, shadow_caster, eye_l, eye_r, Vector3(sxz, sy, sxz), Vector3(tilt_x, 0.0, tilt_z), local_offset, eye_squint_y)


static func apply_attack_pose(body: Node3D, shadow: Node3D, left_eye: Node3D, right_eye: Node3D, elapsed: float) -> void:
	var sy: float
	var sxz: float
	var tilt_x: float
	var local_offset := Vector3.ZERO
	var eye_squint_y: float
	var p := clampf(elapsed / ATTACK_ANIM_DURATION, 0.0, 1.0)
	if p < 0.35:
		var t := p / 0.35
		local_offset.z = lerpf(0.18, 0.36, t)
		sy = lerpf(1.16, 0.80, t)
		sxz = lerpf(0.90, 1.18, t)
		tilt_x = lerpf(0.18, 0.26, t)
		eye_squint_y = 0.78
	else:
		var t := (p - 0.35) / 0.65
		var rebound := sin(t * PI) * 0.14
		local_offset.z = lerpf(0.36, 0.0, t)
		sy = lerpf(0.80, 1.0, t) + rebound
		sxz = lerpf(1.18, 1.0, t) - rebound * 0.55
		tilt_x = lerpf(0.26, 0.0, t)
		eye_squint_y = lerpf(0.82, 1.0, t)

	apply_slime_pose(body, shadow, left_eye, right_eye, Vector3(sxz, sy, sxz), Vector3(tilt_x, 0.0, 0.0), local_offset, eye_squint_y)


static func apply_walk_pose(body: Node3D, shadow: Node3D, left_eye: Node3D, right_eye: Node3D, phase: float, squash: float = 0.0) -> void:
	var wave := sin(phase)
	var hop := maxf(0.0, wave)
	var height := clampf(1.0 + wave * 0.10 - squash, 0.55, 1.45)
	var width := clampf(1.0 - wave * 0.055 + squash * 0.55, 0.65, 1.45)
	var tilt := Vector3(0.09 + hop * 0.05, 0.0, cos(phase * 0.5) * 0.055)
	apply_slime_pose(body, shadow, left_eye, right_eye, Vector3(width, height, width), tilt, Vector3.UP * hop * 0.055, 1.0)


static func apply_slime_pose(body: Node3D, shadow: Node3D, left_eye: Node3D, right_eye: Node3D, body_scale: Vector3, body_rot: Vector3, local_offset: Vector3, eye_squint_y: float) -> void:
	body.scale = body_scale
	body.position = local_offset
	body.rotation = body_rot

	if shadow != null:
		shadow.scale = body_scale
		shadow.position = local_offset
		shadow.rotation = body_rot

	var eye_sy := clampf(eye_squint_y, 0.65, 1.15)
	if left_eye != null:
		left_eye.position = local_offset + Vector3(EYE_L_BASE_POS.x * body_scale.x, EYE_L_BASE_POS.y * body_scale.y, EYE_L_BASE_POS.z * body_scale.x)
		left_eye.scale = Vector3(1.0, eye_sy, 1.0)
	if right_eye != null:
		right_eye.position = local_offset + Vector3(EYE_R_BASE_POS.x * body_scale.x, EYE_R_BASE_POS.y * body_scale.y, EYE_R_BASE_POS.z * body_scale.x)
		right_eye.scale = Vector3(1.0, eye_sy, 1.0)
