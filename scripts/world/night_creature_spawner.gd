class_name NightCreatureSpawner
extends Node3D

const FrostBatScript := preload("res://scripts/world/frost_bat.gd")
const NightBatScript := preload("res://scripts/world/night_bat.gd")

const NIGHT_DAYLIGHT_THRESHOLD := 0.36
const MAX_ACTIVE_BATS := 2
const NIGHT_BAT_CHANCE := 0.45
const SPAWN_INTERVAL_MIN := 22.0
const SPAWN_INTERVAL_MAX := 34.0
const SPAWN_MIN_DIST := 18.0
const SPAWN_MAX_DIST := 28.0
const SCREEN_MARGIN_PX := 48.0
const CANDIDATE_ATTEMPTS := 24

var _world_container: Node3D = null
var _height_cb: Callable = Callable()
var _water_depth_cb: Callable = Callable()
var _get_camera_cb: Callable = Callable()
var _exclusion_cb: Callable = Callable()
var _active_bats: Array[Node] = []
var _spawn_timer: float = 4.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	_spawn_timer = _rng.randf_range(SPAWN_INTERVAL_MIN * 0.5, SPAWN_INTERVAL_MAX * 0.75)


func setup(
	world_container: Node3D,
	height_cb: Callable = Callable(),
	water_depth_cb: Callable = Callable(),
	get_camera_cb: Callable = Callable(),
	exclusion_cb: Callable = Callable()
) -> void:
	_world_container = world_container
	_height_cb = height_cb
	_water_depth_cb = water_depth_cb
	_get_camera_cb = get_camera_cb
	_exclusion_cb = exclusion_cb
	_spawn_timer = _rng.randf_range(SPAWN_INTERVAL_MIN * 0.5, SPAWN_INTERVAL_MAX * 0.75)


func set_exclusion_callback(cb: Callable) -> void:
	_exclusion_cb = cb


func _process(delta: float) -> void:
	tick_spawner(delta)


func _is_replica() -> bool:
	var network := get_tree().get_first_node_in_group("shared_enemy_network") if is_inside_tree() else null
	return network != null and network.is_replica()


func tick_spawner(delta: float) -> void:
	if _is_replica():
		return
	if _world_container == null or not is_instance_valid(_world_container):
		return
	_prune_active_bats()
	if DayNightController.current_daylight >= NIGHT_DAYLIGHT_THRESHOLD:
		return
	if get_active_bat_count() >= MAX_ACTIVE_BATS:
		return
	_spawn_timer -= delta
	if _spawn_timer <= 0.0:
		var spawned := try_spawn_bat()
		if spawned != null:
			_spawn_timer = _rng.randf_range(SPAWN_INTERVAL_MIN, SPAWN_INTERVAL_MAX)
		else:
			_spawn_timer = 2.5


func get_active_bat_count() -> int:
	_prune_active_bats()
	return _active_bats.size()


func _prune_active_bats() -> void:
	for i in range(_active_bats.size() - 1, -1, -1):
		var bat := _active_bats[i]
		if not is_instance_valid(bat) or bat.is_queued_for_deletion():
			_active_bats.remove_at(i)


static func is_point_visible_to_camera(cam: Camera3D, world_pos: Vector3, margin_px: float = SCREEN_MARGIN_PX) -> bool:
	if cam == null or not is_instance_valid(cam):
		return false
	if cam.is_position_in_frustum(world_pos):
		return true
	if cam.is_position_behind(world_pos):
		return false
	var viewport := cam.get_viewport()
	if viewport == null:
		return false
	var rect := viewport.get_visible_rect()
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return false
	var expanded := rect.grow(margin_px)
	var screen_pos := cam.unproject_position(world_pos)
	return expanded.has_point(screen_pos)


func _resolve_camera() -> Camera3D:
	if _get_camera_cb.is_valid():
		var res: Variant = _get_camera_cb.call()
		if res is Camera3D and is_instance_valid(res):
			return res as Camera3D
	if is_inside_tree():
		var vp := get_viewport()
		if vp != null:
			return vp.get_camera_3d()
	return null


func _resolve_player_pos() -> Vector3:
	if not is_inside_tree():
		return Vector3.INF
	var player := get_tree().get_first_node_in_group("player") as Node3D
	if is_instance_valid(player):
		return player.global_position
	return Vector3.INF


func _sample_height(world_pos: Vector3) -> float:
	if _height_cb.is_valid():
		return float(_height_cb.call(world_pos))
	if is_inside_tree():
		var world := get_tree().get_first_node_in_group("world_controller")
		if is_instance_valid(world) and world.has_method("get_ground_height_at"):
			return float(world.get_ground_height_at(world_pos))
	return 0.0


func _sample_water_depth(world_pos: Vector3) -> float:
	if _water_depth_cb.is_valid():
		return float(_water_depth_cb.call(world_pos))
	if is_inside_tree():
		var world := get_tree().get_first_node_in_group("world_controller")
		if is_instance_valid(world) and world.has_method("get_water_depth_at"):
			return float(world.get_water_depth_at(world_pos))
	return 0.0


func _is_excluded(world_pos: Vector3) -> bool:
	if _exclusion_cb.is_valid() and bool(_exclusion_cb.call(world_pos)):
		return true
	if is_inside_tree():
		var world := get_tree().get_first_node_in_group("world_controller")
		if is_instance_valid(world) and world.has_method("contains_point"):
			if not bool(world.contains_point(Vector2(world_pos.x, world_pos.z))):
				return true
	return false


func try_spawn_bat(player_pos_override: Vector3 = Vector3.INF, species: String = "") -> FrostBatScript:
	if _is_replica():
		return null
	if _world_container == null or not is_instance_valid(_world_container):
		return null
	if DayNightController.current_daylight >= NIGHT_DAYLIGHT_THRESHOLD:
		return null
	if get_active_bat_count() >= MAX_ACTIVE_BATS:
		return null

	var center := player_pos_override if player_pos_override.is_finite() else _resolve_player_pos()
	if not center.is_finite():
		return null

	var cam := _resolve_camera()
	var base_angle := _rng.randf_range(0.0, TAU)
	for attempt in CANDIDATE_ATTEMPTS:
		var angle := base_angle + (float(attempt) / float(CANDIDATE_ATTEMPTS)) * TAU + _rng.randf_range(-0.18, 0.18)
		var dist := _rng.randf_range(SPAWN_MIN_DIST, SPAWN_MAX_DIST)
		var candidate_xz := Vector3(center.x + cos(angle) * dist, 0.0, center.z + sin(angle) * dist)
		if _sample_water_depth(candidate_xz) > 0.0:
			continue
		var ground_y := _sample_height(candidate_xz)
		var ground_pos := Vector3(candidate_xz.x, ground_y, candidate_xz.z)
		var hover_pos := Vector3(candidate_xz.x, ground_y + FrostBatScript.HOVER_HEIGHT, candidate_xz.z)
		if _is_excluded(ground_pos):
			continue
		if cam != null:
			if is_point_visible_to_camera(cam, ground_pos) or is_point_visible_to_camera(cam, hover_pos):
				continue

		var use_night_bat := false
		if species == "night_bat":
			use_night_bat = true
		elif species == "frost_bat":
			use_night_bat = false
		else:
			use_night_bat = _rng.randf() < NIGHT_BAT_CHANCE
		var bat: FrostBatScript = NightBatScript.new() if use_night_bat else FrostBatScript.new()
		if _world_container.is_inside_tree():
			bat.position = _world_container.to_local(hover_pos)
		else:
			bat.position = hover_pos
		_world_container.add_child(bat)
		bat.setup()
		_active_bats.append(bat)
		return bat

	return null
