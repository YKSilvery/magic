extends Node3D

const EVENT_COUNT := 12
const LIFETIME := 2.0
const SPACING := 0.55
const IDLE_INTERVAL := 1.55

var material: ShaderMaterial
var depth_at: Callable
var surface_level: float

var _player: PlayerController
var _events := PackedVector4Array()
var _directions := PackedVector2Array()
var _next := 0
var _clock := 0.0
var _active_until := -1.0
var _previous := Vector3.ZERO
var _has_position := false
var _was_touching := false
var _distance := 0.0
var _idle_time := 0.0
var _dirty := false

func _ready() -> void:
	_events.resize(EVENT_COUNT)
	_directions.resize(EVENT_COUNT)
	_upload_events()
	# Read the player's completed move_and_slide for this physics tick.
	process_physics_priority = 1

func _physics_process(delta: float) -> void:
	_clock += delta
	if not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player") as PlayerController
		if _player != null:
			_player.position_reset.connect(_reset_trail)
		_reset_trail()
	if is_instance_valid(_player):
		_track_contact(delta)
	if _active_until >= 0.0:
		material.set_shader_parameter("wake_clock", _clock)
		if _clock >= _active_until:
			_clear_events()
	if _dirty:
		_upload_events()
		_dirty = false

func _track_contact(delta: float) -> void:
	var pos := _player.global_position
	var travel := pos - _previous
	# A discontinuous relocation has no continuous path through the water.
	if _has_position and travel.length() > maxf(1.0, delta * 16.0):
		_reset_trail()
	var local_feet := to_local(pos)
	var local_top := to_local(pos + Vector3.UP * _player.get_body_height())
	var touches := local_feet.y <= surface_level + 0.018 and local_top.y >= surface_level
	touches = touches and float(depth_at.call(local_feet.x, local_feet.z)) > 0.015
	if _player.slime_stats != null and _player.slime_stats.is_dead:
		touches = false

	if _has_position and touches:
		if not _was_touching:
			_add_event(pos, clampf(0.55 + absf(travel.y) / delta * 0.10, 0.55, 1.0))
		else:
			var horizontal := Vector2(travel.x, travel.z)
			var step := horizontal.length()
			if step > 0.001:
				_idle_time = 0.0
				var at := SPACING - _distance
				while at <= step:
					var amplitude := clampf(0.48 + step / delta * 0.085, 0.5, 0.82)
					_add_event(_previous.lerp(pos, at / step), amplitude, horizontal / step)
					at += SPACING
				_distance = fmod(_distance + step, SPACING)
			else:
				_idle_time += delta
				if _idle_time >= IDLE_INTERVAL:
					_add_event(pos, 0.18)
					_idle_time = 0.0
	else:
		_distance = 0.0
		_idle_time = 0.0
	_previous = pos
	_has_position = true
	_was_touching = touches

func _upload_events() -> void:
	material.set_shader_parameter("wake_events", _events)
	material.set_shader_parameter("wake_directions", _directions)

func _add_event(pos: Vector3, amplitude: float, heading := Vector2.ZERO) -> void:
	_directions[_next] = heading
	_events[_next] = Vector4(pos.x, pos.z, _clock, amplitude)
	_next = (_next + 1) % EVENT_COUNT
	_active_until = _clock + LIFETIME
	_dirty = true

func _clear_events() -> void:
	_events.fill(Vector4.ZERO)
	_directions.fill(Vector2.ZERO)
	_active_until = -1.0
	_next = 0
	_dirty = true

func _reset_trail() -> void:
	_has_position = false
	_was_touching = false
	_distance = 0.0
	_idle_time = 0.0
	if _active_until >= 0.0:
		_clear_events()
