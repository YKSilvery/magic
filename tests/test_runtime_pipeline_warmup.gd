# Run with a graphical Forward+ renderer: godot -s tests/test_runtime_pipeline_warmup.gd
extends SceneTree

const Warmup := preload("res://scripts/visual/runtime_pipeline_warmup.gd")
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1

func pipelines() -> Vector2i:
	return Vector2i(int(Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_SURFACE)),
			int(Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_DRAW)))

func settle() -> void:
	for frame in 6:
		await RenderingServer.frame_post_draw

func run() -> void:
	if DisplayServer.get_name() == "headless" or RenderingServer.get_current_rendering_method() != "forward_plus":
		print("SKIP requires a graphical Forward+ viewport")
		quit()
		return
	var stage := Node3D.new()
	root.add_child(stage)
	var camera := Camera3D.new()
	stage.add_child(camera)
	camera.position = Vector3(0, 2, 6)
	camera.make_current()
	var marks := LootBeaconController.new()
	stage.add_child(marks)
	var item := PhysicalItem.new()
	stage.add_child(item)
	item.setup_raw("mat_pebble", 1)
	item.freeze = true
	item.position = Vector3(-1, 0, 0)
	var lamp := WaystoneLantern.new()
	var targets: Array[Vector3] = [Vector3(3, 1, 0)]
	lamp.setup_lantern(targets)
	stage.add_child(lamp)
	await Warmup.prepare(stage, Vector3.ZERO, marks, null)
	await settle()
	check(not lamp.is_lit() and get_nodes_in_group("waystone_lanterns").size() == 1, "no preview lantern or ignition")
	check(stage.get_node_or_null("ShaderPrewarmRig") == null, "preview rig released")
	var before := pipelines()
	marks.set_beacons_active(true)
	await settle()
	check(marks.get_active_arrow_count() == 1, "pickup marker visible")
	check(pipelines() == before, "first marker uses prewarmed pipelines")
	var arrow := marks.get_arrow_for_item(item)
	marks.set_beacons_active(false)
	check(not arrow.visible and marks.get_active_arrow_count() == 0, "release hides markers")
	marks.set_beacons_active(true)
	check(marks.get_arrow_for_item(item) == arrow, "reuses the arrow and shadow")
	marks.set_beacons_active(false)
	before = pipelines()
	lamp.light_lantern()
	await settle()
	check(lamp.is_lit() and pipelines() == before, "first ignition and guide stream reuse pipelines")
	stage.queue_free()
	await process_frame
	quit(1 if failures else 0)
