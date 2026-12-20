extends SceneTree

const WorldParticles := preload("res://scripts/visual/world_particles.gd")
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	if not ok:
		failures += 1

func run() -> void:
	var rig := CameraRig.new()
	var listener := Node3D.new()
	root.add_child(rig)
	root.add_child(listener)
	rig.target = listener
	rig.shake_impact_at(Vector3.ZERO, 1.5)
	var near: Dictionary = rig._shake_fx._impulses.back()
	rig.shake_impact_at(Vector3.RIGHT * 18, 1.5)
	var far: Dictionary = rig._shake_fx._impulses.back()
	check(near.intensity > far.intensity and near.duration > far.duration, "Nearby impacts have a larger amplitude and a longer decay")
	listener.position = Vector3.RIGHT * 80
	rig.shake_impact_at(Vector3.ZERO, 1.5)
	check(rig._shake_fx._impulses.size() == 2, "Out-of-range impacts add no camera impulse")

	var fx := WorldParticles.new()
	var material := ShaderMaterial.new()
	material.shader = preload("res://shaders/terrain_turf.gdshader")
	fx.setup(material)
	# Isolate transient effects: ambient spores and leaves keep the process loop alive.
	fx._ambient_enabled = false
	root.add_child(fx)
	fx.dust(Vector3.ZERO, 0.25)
	var small := fx._motes.size()
	fx.dust(Vector3.ZERO, 1.5)
	check(small > 0 and fx._motes.size() > small * 3, "Larger drops produce a larger dust burst")
	for i in 100:
		fx.dust(Vector3.RIGHT * i, 1.5, Vector3.BACK)
	fx._process(0.016)
	check(fx._cloud.visible_instance_count == WorldParticles.MAX_DUST, "Simultaneous trails and slams stay inside one bounded batch")
	fx.wake_wave(Vector3(2, 3, 4))
	fx._process(0.12)
	var first: Vector4 = material.get_shader_parameter("wake_bands")[0]
	fx._process(0.9)
	var later: Vector4 = material.get_shader_parameter("wake_bands")[0]
	check(first.x == 2 and first.y == 4 and later.z > first.z and later.w < first.w, "The wake front expands and fades around its original position")
	fx._process(1.5)
	check(not material.get_shader_parameter("wake_active") and fx._cloud.visible_instance_count == 0 and not fx.is_processing(), "Finished effects stop updating and leave no marks")
	check_harvest_chips(fx)
	fx._water_depth = func(x: float, _z: float): return 0.5 if x < 0.0 else 0.0
	fx.combustion_burst(Vector3(-3.0, -0.25, 4.0), 2.5, false)
	check(fx._scorch_count == 0, "A splash on the pond does not stamp its terrain")
	fx.combustion_burst(Vector3(3.0, 0.25, 4.0), 2.5, false)
	var stamps: PackedVector4Array = material.get_shader_parameter("scorch_stamps")
	check(material.get_shader_parameter("scorch_count") == 1 and stamps[0] == Vector4(3.0, 0.25, 4.0, 2.5), "A dry splash stamps the terrain material without requiring grass tufts")
	const Front := WorldParticles.FireFront
	var duration := float(material.get_shader_parameter("scorch_duration"))
	check(is_equal_approx(duration, 2.0) and Front.spread(0.5) - Front.spread(0.25) > Front.spread(0.75) - Front.spread(0.5),
			"A grass fire spreads for two seconds and slows as its perimeter grows")
	for frame in 65:
		fx._process(1.0 / 60.0)
	var rooted_count := 0
	for i in fx._embers.size():
		if fx._embers[i].rooted:
			var ember: Dictionary = fx._embers[i]
			var transform := WorldParticles._rooted_flame_pose(ember, ember.age / ember.life)
			var foot_y := transform.origin.y - transform.basis.y.length() * 0.5
			if foot_y <= fx._embers[i].origin.y and foot_y >= fx._embers[i].origin.y - 0.05:
				rooted_count += 1
	check(rooted_count >= 10, "Flames keep a foot embedded in the grass while the embers rise")
	var sectors := {}
	for ember in fx._embers:
		var offset: Vector3 = ember.origin - Vector3(3.0, 0.25, 4.0)
		sectors[floori(wrapf(atan2(offset.z, offset.x), 0.0, TAU) * 8.0 / TAU)] = true
	check(fx._fire.visible_instance_count >= 35 and sectors.size() == 8, "After the initial flash, visible flames cover all sides of the spreading edge")
	for frame in 240:
		fx._process(1.0 / 60.0)
	var spent := fx._embers.is_empty() and fx._fronts.is_empty() and not fx.is_processing()
	check(spent, "Perimeter emission and smoke end when the fire runs out")
	check(material.get_shader_parameter("scorch_count") == 1, "Terrain scorch remains after embers expire")
	fx._water_depth = Callable()
	check_fire_density(fx)
	# Drop the actual player onto a floor, from a step and from a ledge.
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var slab := BoxShape3D.new()
	slab.size = Vector3(8, 1, 8)
	shape.shape = slab
	shape.position.y = -0.5
	floor_body.add_child(shape)
	root.add_child(floor_body)
	var player: PlayerController = preload("res://scenes/player/player.tscn").instantiate()
	root.add_child(player)
	var counts: Array[int] = []
	for height: float in [1.0, 4.0]:
		player.reset_position(Vector3.UP * height)
		await physics_frame
		for i in 180:
			await physics_frame
			if not fx._motes.is_empty():
				break
		counts.append(fx._motes.size())
		fx._process(2.0)
	check(counts[0] > 0 and counts[1] > counts[0], "Player landing dispatches height-scaled dust on real floor contact")
	check_wet_body(fx, player)
	player.free()
	await check_wet_particles(fx)
	floor_body.free()
	fx.free()
	listener.free()
	rig.free()
	quit(1 if failures else 0)


func check_fire_density(fx: Node3D) -> void:
	const Front := WorldParticles.FireFront
	var center := Vector3(9.0, 0.0, 13.0)
	var densities: Array[float] = []
	for radius: float in [2.0, 4.0]:
		for age: float in [0.32, 1.35]:
			fx._embers.clear()
			fx._fronts.clear()
			fx.combustion_burst(center, radius, false)
			fx._embers.clear()
			fx._fronts[0].age = age
			var delta := 1.0 / 30.0
			fx._advance_fire_fronts(delta)
			var count := 0
			for ember in fx._embers:
				if ember.rooted:
					count += 1
			var perimeter := radius * Front.spread((age + delta) / Front.DURATION) * Front.contour_lengths(center)[-1]
			densities.append(float(count) / perimeter / delta)
	check(densities.min() >= 53.0 and densities.max() <= WorldParticles.FLAMES_PER_METRE_PER_SECOND + 0.01,
		"Short and long edges maintain the same emission rate per metre as they expand")
	fx._embers.clear()
	fx._fronts.clear()
	fx._process(2.0)


func check_harvest_chips(fx: Node3D) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var controller := WorldController.new()
	controller.world_container = world
	world.add_child(controller)
	var interaction := InteractionController.new()
	interaction.world_controller = controller
	world.add_child(interaction)
	var origin := Vector3(18.0, 0.5, 3.0)
	interaction.spawn_harvest_loot("mat_crystal", 0, origin)
	interaction.spawn_physical_item(ItemInstance.new("mat_crystal"), origin)
	interaction.spawn_burst_loot("mat_parts", 1, origin)
	check(fx._chips.is_empty(), "Zero harvest and generic item drops leave the harvest batch empty")
	var palette_ok := true
	for item_id in ["mat_crystal", "mat_pebble", "mat_wood"]:
		var drops := interaction.spawn_harvest_loot(item_id, 2, origin)
		var palette := ItemDatabase.get_item(item_id).color.srgb_to_linear()
		for chip: Dictionary in fx._chips:
			var tone: Color = chip.tint
			var difference := Vector3(tone.r - palette.r, tone.g - palette.g, tone.b - palette.b).length()
			palette_ok = palette_ok and difference < 0.48
		check(drops.size() == 2 and fx._chips.size() == 16, "%s keeps its real drops and adds one group of visual fragments" % item_id)
		fx._process(1.0)
	check(palette_ok, "Crystal, rock, and wood fragments retain their material palette with small variations")
	for i in 24:
		fx.harvest_chips(origin, Color.SADDLE_BROWN, 4)
	fx._process(0.05)
	check(fx._chip_mesh.visible_instance_count == WorldParticles.MAX_HARVEST_CHIPS, "Overlapping harvest bursts stay within one bounded chip batch")
	fx._process(1.0)
	check(fx._chip_mesh.visible_instance_count == 0 and not fx.is_processing(), "Harvest fragments expire and stop updating")
	world.free()


func check_wet_particles(fx: Node3D) -> void:
	var platform := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var top := BoxShape3D.new()
	top.size = Vector3(3, 0.4, 3)
	shape.shape = top
	platform.add_child(shape)
	platform.position.y = 1.7
	platform.rotation.z = 0.17
	root.add_child(platform)
	await physics_frame
	await physics_frame
	fx.wet_drip(Vector3(0.55, 2.8, 0.0), 0.06)
	check(fx._drops.size() == 1, "Wet actors release a visible droplet")
	if not fx._drops.is_empty():
		var drop: Dictionary = fx._drops[0]
		check(Vector2(drop.origin.x, drop.origin.z).distance_to(Vector2(drop.landing.x, drop.landing.z)) < 0.001
				and absf(drop.landing.y - 1.9) < 0.16 and absf(drop.normal.x) > 0.1,
				"A drip keeps its vertical column and finds a raised sloping surface")
	fx._process(0.65)
	check(fx._drops.is_empty() and fx._marks.size() == 1, "Ground contact turns the drop into a surface mark")
	if not fx._marks.is_empty():
		var mark: Transform3D = fx._marks[0].transform
		check(absf(mark.basis.z.x) > 0.1 and absf(mark.origin.y - 1.9) < 0.16,
				"The mark sits on the raised surface with the ground normal")
	fx._process(2.0)
	check(fx._mark_mesh.visible_instance_count == 0 and not fx.is_processing(), "Old water marks fade and stop updating")
	fx._water_depth = func(_x: float, _z: float) -> float: return 2.0
	fx._water_level = 2.4
	fx.wet_drip(Vector3(0.55, 2.8, 0.0), 0.06)
	fx._process(1.0)
	check(fx._drops.is_empty() and fx._marks.is_empty(), "Droplets entering water leave no mark on the submerged floor")
	fx._water_depth = Callable()
	platform.free()


func check_wet_body(fx: Node3D, slime: PlayerController) -> void:
	var stats := SlimeStats.new()
	root.add_child(stats)
	slime.setup(stats, null, null)
	stats.set_mass_direct(158.0)
	slime.velocity = Vector3.ZERO
	slime.global_position = Vector3.UP
	slime.state = PlayerController.MoveState.CHARGING
	slime._charge_time = GameConfig.JUMP_CHARGE_MAX
	slime._apply_posterized_pose(0.0)
	var pose := slime._body_mesh.global_transform
	var origin := slime.wet_drip_origin(Vector3.RIGHT, 0.075)
	var maximum_x := -INF
	var top_y := -INF
	var vertices: PackedVector3Array = slime._body_mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	for point in vertices:
		var v := pose * point
		maximum_x = maxf(maximum_x, v.x)
		top_y = maxf(top_y, v.y)
	check(is_equal_approx(origin.x, maximum_x + 0.075) and origin.y < top_y - 0.1,
			"A grown, squashed Slime emits from its real side silhouette below the crown")
	slime.velocity = Vector3.LEFT * 2.0
	fx._rng.seed = 411361
	var sectors := {}
	for i in 120:
		fx.wet_drip_from(slime)
		var offset: Vector3 = fx.to_global(fx._drops[-1].origin) - pose.origin
		sectors[floori(wrapf(atan2(offset.z, offset.x), 0.0, TAU) * 12.0 / TAU)] = true
	check(sectors.size() == 12, "Drips cover the full circumference in twelve angular sectors")
	fx._drops.clear()
	fx.wet_drip(origin, 0.06, slime)
	slime.global_position.x += origin.x
	fx._process(0.03)
	check(fx._drops.is_empty() and fx._marks.is_empty(), "A moving Slime clears a droplet before its body can cross it")
	stats.free()
