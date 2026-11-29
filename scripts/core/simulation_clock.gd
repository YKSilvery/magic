class_name SimulationClock
extends Node

signal time_updated(world_time: float, total_time: float)
signal preset_changed(is_fast_preset: bool)

var world_time: float = 0.0
var total_time: float = 0.0
var is_fast_preset: bool = false # true = 180s/90s MVP playtest, false = 3600s/1200s author pacing
var time_scale: float = 1.0
var is_running: bool = true # only stops on player death

func _ready() -> void:
	RenderingServer.global_shader_parameter_set("sim_time", 0.0)

func _process(delta: float) -> void:
	if not is_running:
		return
	var dt := delta * time_scale
	world_time += dt
	total_time += dt
	RenderingServer.global_shader_parameter_set("sim_time", total_time)
	time_updated.emit(world_time, total_time)

func get_stable_duration() -> float:
	return GameConfig.FAST_STABLE_SEC if is_fast_preset else GameConfig.AUTHOR_STABLE_SEC

func get_collapse_duration() -> float:
	return GameConfig.FAST_COLLAPSE_SEC if is_fast_preset else GameConfig.AUTHOR_COLLAPSE_SEC

func set_preset(fast: bool) -> void:
	if is_fast_preset == fast:
		return
	is_fast_preset = fast
	preset_changed.emit(is_fast_preset)

func advance_time(seconds: float) -> void:
	if seconds <= 0.0:
		return
	world_time += seconds
	total_time += seconds
	RenderingServer.global_shader_parameter_set("sim_time", total_time)
	time_updated.emit(world_time, total_time)

func reset_world_clock() -> void:
	world_time = 0.0
	time_updated.emit(world_time, total_time)

func reset_all() -> void:
	world_time = 0.0
	total_time = 0.0
	is_running = true
	time_scale = 1.0
	RenderingServer.global_shader_parameter_set("sim_time", 0.0)
	time_updated.emit(world_time, total_time)
