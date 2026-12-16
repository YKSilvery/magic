extends SceneTree

const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")
const MagicResourceArt := preload("res://scripts/world/magic_resource_art.gd")
const PixelIcons := preload("res://scripts/ui/pixel_icons.gd")

var _failed := false

func _check(ok: bool, msg: String = "") -> void:
	if not ok:
		_failed = true
		if not msg.is_empty():
			push_error("FAIL: " + msg)
		print_stack()

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	ItemDatabase.ensure_init()
	_test_frost_status_effects()
	_test_items_and_recipes()
	_test_visuals_and_icons()
	_test_day_night_resource_nodes()
	print("Frost and day/night resources test FAILED" if _failed else "Frost and day/night resources test PASSED")
	quit(1 if _failed else 0)

func _test_frost_status_effects() -> void:
	# 1. Slow multipliers and frostbite DPS < burn DPS
	var frost_only := StatusEffects.new()
	_check(is_equal_approx(frost_only.stack(StatusEffects.FROST, 1.0), 1.0), "stack frost")
	_check(is_equal_approx(frost_only.get_movement_multiplier(), StatusEffects.FROST_MOBILITY_MULT), "frost move mult")
	_check(is_equal_approx(frost_only.get_jump_horizontal_multiplier(), 0.55), "frost jump h mult")
	_check(is_equal_approx(frost_only.get_jump_vertical_multiplier(), 0.65), "frost jump v mult")
	_check(is_equal_approx(frost_only.get_seconds_remaining(StatusEffects.FROST), StatusEffects.FROST_DECAY_SECONDS), "frost base remaining")
	_check(StatusEffects.FROST_DAMAGE_PER_SECOND < StatusEffects.BURN_DAMAGE_PER_SECOND, "frost DPS < burn DPS")

	var burn_only := StatusEffects.new()
	burn_only.stack(StatusEffects.BURNING, 1.0)
	var frost_dmg := frost_only.tick(1.0)
	var burn_dmg := burn_only.tick(1.0)
	_check(frost_dmg > 0.0 and frost_dmg < burn_dmg, "frost tick dmg positive and lower than burn")

	# 2. WET extends frost duration / slows decay
	var dry_frost := StatusEffects.new()
	dry_frost.stack(StatusEffects.FROST, 1.0)
	var wet_frost := StatusEffects.new()
	wet_frost.stack(StatusEffects.FROST, 1.0)
	wet_frost.stack(StatusEffects.WET, 1.0)
	_check(is_equal_approx(wet_frost.get_frost_duration(StatusEffects.FROST_DECAY_SECONDS), StatusEffects.FROST_DECAY_SECONDS * 1.8), "wet extends frost duration")
	_check(wet_frost.get_seconds_remaining(StatusEffects.FROST) > dry_frost.get_seconds_remaining(StatusEffects.FROST), "wet frost remaining > dry frost")
	dry_frost.tick(2.0)
	wet_frost.tick(2.0)
	_check(wet_frost.get_strength(StatusEffects.FROST) > dry_frost.get_strength(StatusEffects.FROST), "wet frost decays slower")

	# 3. BURNING + FROST mutually accelerate decay (~4x faster)
	var both := StatusEffects.new()
	both.stack(StatusEffects.BURNING, 1.0)
	both.stack(StatusEffects.FROST, 1.0)
	_check(is_equal_approx(both.get_frost_duration(StatusEffects.FROST_DECAY_SECONDS), StatusEffects.FROST_DECAY_SECONDS * 0.25), "burning accelerates frost decay 4x")
	_check(is_equal_approx(both.get_burn_duration(10.0), 10.0 * 0.25), "frost accelerates burn decay 4x")
	var solo_burn := StatusEffects.new()
	solo_burn.stack(StatusEffects.BURNING, 1.0)
	var solo_frost := StatusEffects.new()
	solo_frost.stack(StatusEffects.FROST, 1.0)
	both.tick(1.0)
	solo_burn.tick(1.0)
	solo_frost.tick(1.0)
	_check(both.get_strength(StatusEffects.BURNING) < solo_burn.get_strength(StatusEffects.BURNING), "burn decays faster with frost")
	_check(both.get_strength(StatusEffects.FROST) < solo_frost.get_strength(StatusEffects.FROST), "frost decays faster with burn")

	# 4. SlimeStats integration via frost_juice sample
	var stats := SlimeStats.new()
	var applied := InteractionResolver.apply_sample(stats, {"frost_juice": 1.0})
	_check(is_equal_approx(float(applied.get("frost", 0.0)), 0.5), "frost_juice applies 50% frost")
	_check(is_equal_approx(stats.effects.get_strength(StatusEffects.FROST), 0.5), "slime_stats frost strength is 0.5")
	_check(stats.get_total_move_mult(0.0) < 0.8, "slime_stats slowed by frost")
	var mass_before := stats.mass
	stats.tick(1.0)
	_check(stats.mass < mass_before, "slime_stats takes frostbite DoT")
	stats.free()

func _test_items_and_recipes() -> void:
	var fruit := ItemDatabase.get_item("mat_night_frost_fruit")
	_check(fruit != null, "mat_night_frost_fruit registered")
	if fruit != null:
		_check(fruit.display_name == "夜霜果", "fruit display_name")
		_check(fruit.category == "material", "fruit category")
		_check(fruit.layer == 1, "fruit layer")
		_check(is_equal_approx(fruit.mass_kg, 0.28), "fruit mass_kg")
		_check(is_equal_approx(fruit.volume_units, 0.4), "fruit volume_units")
		_check(fruit.max_stack == 20, "fruit max_stack")
		_check(fruit.color == Color("#7ce2ff"), "fruit color")
		_check(fruit.shape_type == "sphere", "fruit shape_type")

	var juice := ItemDatabase.get_item("frost_juice")
	_check(juice != null, "frost_juice registered")
	if juice != null:
		_check(juice.display_name == "夜霜汁", "juice display_name")
		_check(juice.category == "consumable", "juice category")
		_check(juice.layer == 1, "juice layer")
		_check(juice.is_liquid and juice.is_consumable, "juice liquid & consumable")
		_check(is_equal_approx(float(juice.effects.get("frost", 0.0)), 0.5), "juice 50% frost concentration")
		_check(juice.color == Color("#8ce8ff"), "juice color")

	var recipe := ItemDatabase.get_recipe("mortar_frost_juice")
	_check(not recipe.is_empty(), "mortar_frost_juice registered")
	if not recipe.is_empty():
		_check(recipe.output_id == "frost_juice", "recipe output_id")
		_check(is_equal_approx(float(recipe.output_units), 1.0), "recipe output_units")
		_check(int(recipe.layer) == 1, "recipe layer")
		_check(String(recipe.grade) == "normal", "recipe grade")
		_check(recipe.inputs.size() == 1 and recipe.inputs[0].item_id == "mat_night_frost_fruit" and int(recipe.inputs[0].count) == 1, "recipe inputs")

func _test_visuals_and_icons() -> void:
	_check("mat_night_frost_fruit" in MagicResourceArt.IDS, "mat_night_frost_fruit in MagicResourceArt.IDS")
	var holder := Node3D.new()
	var m1 := MagicResourceArt.build(holder, "mat_flame_petal", false, "open")
	var m2 := MagicResourceArt.build(holder, "mat_flame_petal", false, "closed")
	var m3 := MagicResourceArt.build(holder, "mat_night_frost_fruit", false, "open")
	var m4 := MagicResourceArt.build(holder, "mat_night_frost_fruit", false, "closed")
	var m5 := MagicResourceArt.build(holder, "mat_night_frost_fruit", true)
	_check(m1.mesh != null and m2.mesh != null and m1.mesh != m2.mesh, "flame_flower open vs closed meshes distinct")
	_check(m3.mesh != null and m4.mesh != null and m3.mesh != m4.mesh, "night_frost_fruit open vs closed meshes distinct")
	_check(m5.mesh != null, "night_frost_fruit picked mesh built")
	_check(m3.scale.is_equal_approx(Vector3.ONE * 1.25) and m4.scale.is_equal_approx(m3.scale), "Both wild frost fruit models are 25% larger")
	_check(m5.scale.is_equal_approx(Vector3.ONE * 0.475) and m1.scale.is_equal_approx(Vector3.ONE), "Picked frost fruit is 25% larger without scaling the flame flower")
	holder.free()

	var v_fruit := ItemMeshBuilder.build_item_visual("mat_night_frost_fruit")
	var v_juice := ItemMeshBuilder.build_item_visual("frost_juice")
	_check(v_fruit != null and v_fruit.get_child_count() > 0, "item_mesh_builder mat_night_frost_fruit")
	_check(v_juice != null and v_juice.get_child_count() > 0, "item_mesh_builder frost_juice")
	var world_fruit := ItemMeshBuilder.build_world_visual("mat_night_frost_fruit")
	var world_mesh := world_fruit.get_child(0) as MeshInstance3D
	_check(world_mesh.scale.is_equal_approx(Vector3.ONE * 0.475), "Dropped and held frost fruit use the enlarged model")
	world_fruit.free()
	v_fruit.free()
	v_juice.free()

	_check(PixelIcons.get_icon("buff_frost") != null, "buff_frost icon available")
	_check(PixelIcons.get_icon("mat_night_frost_fruit") != null, "mat_night_frost_fruit icon available")
	_check(PixelIcons.get_icon("frost_juice") != null, "frost_juice icon available")

func _test_day_night_resource_nodes() -> void:
	var prev_daylight := DayNightController.current_daylight

	# --- Flame flower: open at noon (1.0), closed at midnight (0.0) ---
	DayNightController.current_daylight = 1.0
	var flame := ResourceNode.new()
	flame.item_id = ResourceNode.FLAME_PETAL
	flame.max_yield = 2
	root.add_child(flame)

	_check(flame.is_time_window_open(), "flame open at noon")
	_check(flame.is_harvestable(), "flame harvestable at noon")
	_check(flame._open_visual != null and flame._open_visual.visible, "flame open visual visible at noon")
	_check(flame._closed_visual != null and not flame._closed_visual.visible, "flame closed visual hidden at noon")
	_check(flame._flame_light != null and flame._flame_light.visible, "flame light on at noon")
	var flame_hover_day := flame.get_hover_info(false)
	_check(String(flame_hover_day.body).contains("白昼绽放"), "flame hover shows open at noon")

	var hp_before := flame.current_hp
	var day_hit := flame.apply_harvest_attack(10.0, Vector3.ZERO)
	_check(bool(day_hit.get("hit", false)), "flame hit succeeds at noon")
	_check(flame.current_hp < hp_before, "flame takes damage at noon")

	# Switch to midnight -> closed & protected
	DayNightController.current_daylight = 0.0
	flame._process(0.016)
	_check(not flame.is_time_window_open(), "flame closed at midnight")
	_check(not flame.is_harvestable(), "flame not harvestable at midnight")
	_check(not flame._open_visual.visible and flame._closed_visual.visible, "flame switches to closed visual at midnight")
	_check(not flame._flame_light.visible, "flame light off at midnight")
	var hp_night := flame.current_hp
	var night_hit := flame.apply_harvest_attack(50.0, Vector3.ZERO)
	_check(not bool(night_hit.get("hit", false)) and bool(night_hit.get("blocked", false)), "flame harvest attack blocked at midnight")
	_check(is_equal_approx(flame.current_hp, hp_night) and flame.remaining_yield > 0, "flame undamaged and not depleted at midnight")
	_check(String(night_hit.get("message", "")).contains("火焰花夜间花瓣闭合"), "flame closed message returned")
	var direct_inter := flame.apply_interaction({"impact": 50.0}, {"hit_from": Vector3.ZERO})
	_check(not bool(direct_inter.get("hit", false)) and is_equal_approx(flame.current_hp, hp_night), "flame apply_interaction blocked at midnight")
	var flame_hover_night := flame.get_hover_info(false)
	_check(String(flame_hover_night.body).contains("火焰花夜间花瓣闭合"), "flame hover shows closed at midnight")

	# --- Night frost fruit: closed at noon (1.0), open at midnight (0.0) ---
	DayNightController.current_daylight = 1.0
	var frost := ResourceNode.new()
	frost.item_id = ResourceNode.NIGHT_FROST_FRUIT
	frost.max_yield = 2
	root.add_child(frost)

	_check(not frost.is_time_window_open(), "frost fruit closed at noon")
	_check(not frost.is_harvestable(), "frost fruit not harvestable at noon")
	_check(frost._open_visual != null and not frost._open_visual.visible, "frost open visual hidden at noon")
	_check(frost._closed_visual != null and frost._closed_visual.visible, "frost closed visual visible at noon")
	_check(frost._flame_light != null and not frost._flame_light.visible, "frost night light off at noon")
	var frost_hp_day := frost.current_hp
	var frost_day_hit := frost.apply_harvest_attack(50.0, Vector3.ZERO)
	_check(not bool(frost_day_hit.get("hit", false)) and bool(frost_day_hit.get("blocked", false)), "frost fruit blocked at noon")
	_check(is_equal_approx(frost.current_hp, frost_hp_day) and frost.remaining_yield > 0, "frost fruit undamaged at noon")
	_check(String(frost_day_hit.get("message", "")).contains("夜霜果白昼尚未凝霜"), "frost fruit closed message returned")
	var frost_hover_day := frost.get_hover_info(false)
	_check(String(frost_hover_day.body).contains("夜霜果白昼尚未凝霜"), "frost hover shows closed at noon")

	# Switch to midnight -> open & harvestable
	DayNightController.current_daylight = 0.0
	frost._process(0.016)
	_check(frost.is_time_window_open(), "frost fruit open at midnight")
	_check(frost.is_harvestable(), "frost fruit harvestable at midnight")
	_check(frost._open_visual.visible and not frost._closed_visual.visible, "frost switches to open visual at midnight")
	_check(frost._flame_light.visible, "frost night light on at midnight")
	var frost_hover_night := frost.get_hover_info(false)
	_check(String(frost_hover_night.body).contains("夜间凝霜"), "frost hover shows open at midnight")
	var frost_night_hit := frost.apply_harvest_attack(10.0, Vector3.ZERO)
	_check(bool(frost_night_hit.get("hit", false)), "frost fruit hit succeeds at midnight")
	_check(frost.current_hp < frost_hp_day, "frost fruit takes damage at midnight")

	flame.queue_free()
	frost.queue_free()
	DayNightController.current_daylight = prev_daylight
