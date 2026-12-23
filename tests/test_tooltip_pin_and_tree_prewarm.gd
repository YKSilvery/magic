extends SceneTree

const WorldStimulus := preload("res://scripts/core/world_stimulus.gd")

var passed: int = 0
var failed: int = 0
var _ran: bool = false

func _assert(cond: bool, msg: String) -> void:
	if cond:
		passed += 1
		print("[PASS] ", msg)
	else:
		failed += 1
		printerr("[FAIL] ", msg)

func _process(_delta: float) -> bool:
	if _ran:
		return true
	_ran = true

	_test_hover_tooltip_pin()
	_test_harvestable_prop_leaf_cache_and_sound()
	_test_game_root_prewarm_references()

	print("=== Summary: %d passed, %d failed ===" % [passed, failed])
	quit(0 if failed == 0 else 1)
	return true

func _test_hover_tooltip_pin() -> void:
	var tip := HoverTooltip.new()
	root.add_child(tip)

	var dummy_target := Node3D.new()
	root.add_child(dummy_target)

	# 1. Normal hover (concise)
	tip.show_info({"title": "引路虫", "body": "会循着声响探索林间。"}, false, Vector2(200, 150), dummy_target)
	_assert(tip.visible and not tip.is_pinned(), "HoverTooltip shows normally and starts unpinned")
	_assert(not tip._body_lbl.visible, "HoverTooltip hides body when not detailed")
	var pos_before_pin := tip.position

	# 2. Pin current tooltip (simulating Shift held)
	tip.pin_current()
	_assert(tip.is_pinned(), "HoverTooltip enters pinned state on pin_current()")
	_assert(tip._body_lbl.visible and tip._body_lbl.text == "会循着声响探索林间。", "Pinning expands detailed body text")
	_assert(tip._hint_lbl.visible and tip._hint_lbl.text.contains("已固定"), "Pinned tooltip shows pinned hint text")
	_assert(tip.get_pinned_target() == dummy_target, "Pinned tooltip retains weakref to target")
	var pinned_pos := tip.position
	_assert(pinned_pos.distance_to(pos_before_pin) < 1.0 or pinned_pos.y <= pos_before_pin.y, "Pinned tooltip anchors at current screen position")

	# 3. Moving mouse elsewhere and calling show_info with another object keeps position & info frozen
	tip.show_info({"title": "岩石", "body": "其他物体"}, true, Vector2(640, 420))
	_assert(tip.visible and tip.is_pinned(), "HoverTooltip stays visible and pinned when show_info is called for another object")
	_assert(tip.position.is_equal_approx(pinned_pos), "Pinned tooltip position stays frozen on show_info")
	_assert(tip._title_lbl.text == "引路虫", "Pinned tooltip preserves pinned title when cursor hovers elsewhere")

	# 4. update_pinned_info refreshes text in-place without moving box
	tip.update_pinned_info({"title": "引路虫", "body": "正在朝树声方向移动。"})
	_assert(tip._body_lbl.text == "正在朝树声方向移动。", "update_pinned_info updates body text in-place")
	_assert(tip.position.is_equal_approx(pinned_pos), "update_pinned_info keeps tooltip position frozen")

	# 5. Non-forced hide_tooltip is resisted while pinned
	tip.hide_tooltip()
	_assert(tip.visible and tip.is_pinned(), "Non-forced hide_tooltip() does not dismiss pinned tooltip")

	# 6. Forced hide_tooltip(true) dismisses and unpins cleanly
	tip.hide_tooltip(true)
	_assert(not tip.visible and not tip.is_pinned(), "Forced hide_tooltip(true) unpins and hides tooltip")
	_assert(tip.get_pinned_target() == null, "Unpinned tooltip clears target reference")

	# 7. Unpin on Shift release resumes normal tracking
	tip.show_info({"title": "树木", "body": "林地乔木。"}, false, Vector2(180, 140))
	tip.pin_current()
	_assert(tip.is_pinned(), "Tooltip re-pins cleanly")
	tip.unpin()
	_assert(not tip.is_pinned(), "unpin() releases pin state")
	tip.hide_tooltip()
	_assert(not tip.visible, "After unpin(), normal hide_tooltip() hides tooltip immediately")

	dummy_target.queue_free()
	tip.queue_free()

func _test_harvestable_prop_leaf_cache_and_sound() -> void:
	WorldStimulus.clear()
	WorldStimulus.set_test_clock(10.0)

	var q1 := HarvestableProp.get_leaf_quad_mesh()
	var q2 := HarvestableProp.get_leaf_quad_mesh()
	var m1 := HarvestableProp.get_shared_leaf_material()
	var m2 := HarvestableProp.get_shared_leaf_material()
	_assert(q1 != null and q1 == q2, "HarvestableProp caches shared leaf QuadMesh")
	_assert(m1 != null and m1 == m2, "HarvestableProp caches shared leaf ShaderMaterial")

	var tree := HarvestableProp.new()
	tree.setup_prop("tree", 5.0)
	root.add_child(tree)
	tree.global_position = Vector3(4.0, 0.0, -3.0)

	tree.play_harvest_contact(Vector3(2.0, 0.0, -3.0))
	_assert(tree.get_active_leaf_count() >= 12, "play_harvest_contact spawns falling leaves (%d)" % tree.get_active_leaf_count())

	var all_shared := true
	for leaf in tree._active_leaves:
		var mi := leaf["node"] as MeshInstance3D
		if mi == null or mi.mesh != q1 or mi.material_override != m1:
			all_shared = false
			break
	_assert(all_shared, "All spawned falling leaves reuse cached mesh and shared ShaderMaterial")

	var sounds := WorldStimulus.query(Vector3(4.0, 0.0, -3.0), 12.0, [WorldStimulus.SOUND])
	_assert(sounds.size() == 1 and sounds[0].get("source") == tree, "play_harvest_contact emits WorldStimulus.SOUND from tree")

	WorldStimulus.set_test_clock(-1.0)
	WorldStimulus.clear()
	tree.queue_free()

func _test_game_root_prewarm_references() -> void:
	var game := FileAccess.get_file_as_string("res://scripts/main/game_root.gd")
	_assert(game.contains("PipelineWarmup.prepare("), "GameRoot invokes the runtime prewarm pass")
	var src := FileAccess.get_file_as_string("res://scripts/visual/runtime_pipeline_warmup.gd")
	_assert(src.contains("HarvestableProp.get_shared_leaf_material()"), "GameRoot prewarms HarvestableProp shared leaf material")
	_assert(src.contains("HarvestableProp.get_leaf_quad_mesh()"), "GameRoot prewarms HarvestableProp shared leaf mesh")
	_assert(src.contains("impact_dust.gdshader"), "GameRoot prewarms WorldParticles impact_dust MultiMesh shader")
	_assert(src.contains("chip_mm.use_colors = true"), "GameRoot prewarms WorldParticles harvest_chips MultiMesh pipeline")
	_assert(src.contains("WorldHPBar.create_material()"), "GameRoot prewarms WorldHPBar shader")
