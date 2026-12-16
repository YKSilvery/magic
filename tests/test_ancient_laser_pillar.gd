extends SceneTree

const Pillar := preload("res://scripts/world/ancient_laser_pillar.gd")
const EcoFaction := preload("res://scripts/core/eco_faction.gd")
const WorldStimulus := preload("res://scripts/core/world_stimulus.gd")


class DummyPlayer extends CharacterBody3D:
	var damage_taken := 0.0
	var burning_applied := 0.0
	var hits := 0
	var last_source := ""
	var last_launch := Vector3.ZERO

	func _ready() -> void:
		add_to_group("player")
		collision_layer = 4
		collision_mask = 1 | 2
		var col := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.38
		cap.height = 1.40
		col.shape = cap
		col.position.y = 0.70
		add_child(col)

	func get_interaction_responses(_context: Dictionary) -> Dictionary:
		return {
			InteractionResolver.DAMAGE_STRENGTH: 1.0,
			"burning": 1.0,
		}

	func apply_interaction(accepted: Dictionary, context: Dictionary) -> Dictionary:
		var out := {}
		var pts := InteractionResolver.damage_points(float(accepted.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)))
		if pts > 0.0:
			damage_taken += pts
			hits += 1
			last_source = String(context.get("source", ""))
			out["damaged"] = true
		var burn := float(accepted.get("burning", 0.0))
		if burn > 0.0:
			burning_applied += burn
			out["burning"] = burn
		return out

	func launch_from_trap(impulse: Vector3) -> void:
		last_launch = impulse


class DummyCreature extends CharacterBody3D:
	var hp := 100.0
	var damage_taken := 0.0
	var burning_applied := 0.0
	var hits := 0

	func _ready() -> void:
		EcoFaction.set_faction(self, EcoFaction.FAUNA)
		add_to_group("creatures")
		add_to_group("enemies")
		collision_layer = 4
		collision_mask = 1 | 2
		var col := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.42
		cap.height = 1.10
		col.shape = cap
		col.position.y = 0.55
		add_child(col)

	func get_interaction_responses(_context: Dictionary) -> Dictionary:
		return {
			InteractionResolver.DAMAGE_STRENGTH: 1.0,
			"burning": 1.0,
		}

	func apply_interaction(accepted: Dictionary, _context: Dictionary) -> Dictionary:
		var out := {}
		var pts := InteractionResolver.damage_points(float(accepted.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)))
		if pts > 0.0:
			hp = maxf(0.0, hp - pts)
			damage_taken += pts
			hits += 1
			out["damaged"] = true
		var burn := float(accepted.get("burning", 0.0))
		if burn > 0.0:
			burning_applied += burn
			out["burning"] = burn
		return out


class LootSpy extends Node:
	var drops: Array = []

	func spawn_burst_loot(item_id: String, count: int, pos: Vector3) -> void:
		drops.append({"item_id": item_id, "count": count, "pos": pos})


var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	if not ok:
		failures += 1


func frames(count: int) -> void:
	for _i in count:
		await physics_frame


func set_hour(hour: float) -> void:
	var dnc := DayNightController.new()
	var state := dnc.sample_state(hour)
	DayNightController.current_daylight = clampf(float(state["daylight"]), 0.0, 1.0)
	dnc.free()


func make_arena(hour: float) -> Dictionary:
	set_hour(hour)
	WorldStimulus.clear()
	var arena := Node3D.new()
	root.add_child(arena)

	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(120.0, 1.0, 120.0)
	col.shape = box
	floor_body.position.y = -0.5
	floor_body.add_child(col)
	arena.add_child(floor_body)

	var player := DummyPlayer.new()
	player.position = Vector3(6.5, 0.0, 0.0)
	arena.add_child(player)

	var pillar := Pillar.new()
	pillar.position = Vector3.ZERO
	arena.add_child(pillar)
	pillar.setup()

	return {"arena": arena, "player": player, "pillar": pillar}


func run() -> void:
	await test_daytime_sealed_invulnerable_and_hover()
	await test_nighttime_unfold_aim_fire_cooldown_and_retract()
	await test_laser_blocked_by_cover()
	await test_long_range_shot_hits_ground_and_burns()
	await test_sustained_tracking_sweep_and_ground_burn_line()
	await test_firing_pivots_to_closer_living_creature()
	await test_inertial_overshoot_and_blind_breaks_tracking()
	await test_ground_vs_flying_aim_point()
	await test_nighttime_destructible_loot_and_collapse()

	# Restore daytime static default cleanly
	DayNightController.current_daylight = 1.0
	WorldStimulus.clear()
	quit(1 if failures > 0 else 0)


func test_daytime_sealed_invulnerable_and_hover() -> void:
	var env := make_arena(12.0)
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var pillar: Pillar = env["pillar"]

	await frames(10)
	check(pillar.mode == Pillar.Mode.SEALED, "Daytime (12.0h): pillar starts in Mode.SEALED")
	check(is_equal_approx(pillar._unfold_t, 0.0), "Daytime: _unfold_t is 0.0 (closed Z-seam)")
	check(not pillar._core_light.visible and pillar._core_light.light_energy <= 0.001,
		"Daytime: red core OmniLight3D is off")
	check(not pillar._hp_bar_mesh.visible, "Daytime: HP bar stays hidden")
	check(EcoFaction.get_faction(pillar) == EcoFaction.ANCIENT,
		"Pillar belongs to EcoFaction.ANCIENT")
	check(
		pillar.is_in_group("ancient_laser_pillars")
		and pillar.is_in_group("enemies")
		and pillar.is_in_group("collapse_enemies")
		and pillar.is_in_group("interactables"),
		"Pillar is registered in all required groups"
	)

	# Invulnerability checks
	check(pillar.get_interaction_responses({}).is_empty(),
		"Daytime: get_interaction_responses returns empty dict")
	var hp_before := pillar.hp
	pillar.take_damage(80.0, {"source": "test_pick", "direct": true})
	var res := pillar.apply_interaction({"pick": 90.0, "impact": 50.0}, {"source": "test_pick", "direct": true})
	check(is_equal_approx(pillar.hp, hp_before) and res.is_empty(),
		"Daytime: invulnerable to take_damage and apply_interaction")
	check(pillar._clank_shake > 0.0, "Daytime: hitting sealed pillar triggers clank feedback")

	# Hover info checks
	var short_info := pillar.get_hover_info(false)
	var detail_info := pillar.get_hover_info(true)
	check(String(short_info.get("title", "")) == "古代机关石柱" and "白昼休眠中" in String(short_info.get("body", "")),
		"Daytime short hover info shows title and sealed invulnerability")
	check("Z" in String(detail_info.get("body", "")) or "缝隙" in String(detail_info.get("body", "")),
		"Daytime detailed hover info describes Z-seam nighttime unfolding")

	# Ensure it never aims or fires at nearby player in daytime
	await frames(40)
	check(pillar.mode == Pillar.Mode.SEALED and player.hits == 0 and not pillar._aim_beam.visible,
		"Daytime: pillar does not aim or fire at nearby player")

	arena.free()
	await frames(2)


func test_nighttime_unfold_aim_fire_cooldown_and_retract() -> void:
	var env := make_arena(0.0)
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var pillar: Pillar = env["pillar"]

	# Step enough physics frames for waking + unfolding (~0.8s @ 60Hz = 48 frames)
	await frames(60)
	check(pillar._unfold_t > 0.9, "Nighttime (0.0h): pillar unfolds along clamped-ramp seam (_unfold_t > 0.9)")
	check(pillar._shell_upper.position.y > 0.55 and absf(pillar._shell_upper.position.x) < 0.01 and absf(pillar._shell_upper.position.z) < 0.01,
		"Nighttime: upper lid lifts straight vertically along Y")
	check(pillar._shell_lower.position.length() < 0.01,
		"Nighttime: lower shell stays anchored to plinth")
	check(pillar._core_light.visible and pillar._core_light.light_energy > 0.2,
		"Nighttime: faint red OmniLight3D glow is active")
	check(float(pillar._core_mat.get_shader_parameter("emission_strength")) > 0.5,
		"Nighttime: red core material emission is active")

	# Hover info at night
	var night_hover := pillar.get_hover_info(true)
	check(String(night_hover.get("title", "")) == "古代机关石柱" and "240 / 240" in String(night_hover.get("body", "")),
		"Nighttime detailed hover info reflects awakened state and HP")

	check(pillar._aim_beam_mat.render_priority > 2 and pillar._laser_inner_mat.render_priority > 2 and pillar._flare_mat.render_priority > 2,
		"Laser beams & flares render above pond water (render_priority > 2)")

	# Track state machine transitions: AIMING -> FIRING -> COOLDOWN
	var saw_aiming := false
	var aim_beam_hidden_while_tracking := true
	var saw_aim_locked := false
	var aim_beam_visible_when_locked := false
	var aim_flicker_toggles := 0
	var last_aim_vis := false
	var has_last_aim_vis := false
	var saw_firing := false
	var saw_cooldown := false
	var cooldown_frames := 0
	var fade_flicker_toggles := 0
	var last_fade_vis := true
	var aim_beam_stopped_at_player := false
	for _i in 380:
		await physics_frame
		if pillar.mode == Pillar.Mode.AIMING:
			saw_aiming = true
			if pillar._aim_locked:
				saw_aim_locked = true
				var cur_vis := pillar._aim_beam.visible
				if cur_vis:
					aim_beam_visible_when_locked = true
				if has_last_aim_vis and cur_vis != last_aim_vis:
					aim_flicker_toggles += 1
				last_aim_vis = cur_vis
				has_last_aim_vis = true
				# Player is at x=6.5; aiming beam must stop at player (not penetrate to LASER_RANGE=18.5)
				if pillar._beam_length < 7.2:
					aim_beam_stopped_at_player = true
			else:
				if pillar._aim_beam.visible:
					aim_beam_hidden_while_tracking = false
		elif pillar.mode == Pillar.Mode.FIRING:
			saw_firing = true
			last_fade_vis = pillar._laser_inner.visible
		elif pillar.mode == Pillar.Mode.COOLDOWN:
			saw_cooldown = true
			cooldown_frames += 1
			var cur_fade := pillar._laser_inner.visible
			if cur_fade != last_fade_vis:
				fade_flicker_toggles += 1
			last_fade_vis = cur_fade
			if cooldown_frames >= 22:
				break

	check(saw_aiming, "Nighttime: pillar enters AIMING against nearby player")
	check(aim_beam_hidden_while_tracking, "Nighttime: aiming beam stays hidden while turret is tracking")
	check(saw_aim_locked and aim_beam_visible_when_locked, "Nighttime: aiming beam appears once aim locks before firing")
	check(aim_flicker_toggles >= 2, "Nighttime: aiming beam flickers in with rapid toggles (toggles=%d)" % aim_flicker_toggles)
	check(aim_beam_stopped_at_player, "Nighttime: aiming beam stops at player instead of penetrating")
	check(saw_firing, "Nighttime: pillar enters FIRING phase")
	check(saw_cooldown, "Nighttime: pillar transitions to COOLDOWN after firing")
	check(fade_flicker_toggles >= 2 and not pillar._laser_inner.visible,
		"Nighttime: firing laser flickers out with rapid toggles then hides (toggles=%d)" % fade_flicker_toggles)
	check(player.hits >= 3 and player.damage_taken >= 40.0 and player.burning_applied > 0.0,
		"Nighttime: sustained laser deals multi-tick damage + burning to stationary target (hits=%d, dmg=%.1f, burn=%.2f)" % [player.hits, player.damage_taken, player.burning_applied])
	check(player.last_launch.length() > 1.0, "Nighttime: laser applies knockback impulse on hit")

	var sound_stim := WorldStimulus.nearest(pillar.global_position, 20.0, [WorldStimulus.SOUND])
	var hazard_stim := WorldStimulus.nearest(pillar.global_position, 20.0, [WorldStimulus.HAZARD])
	check(not sound_stim.is_empty() and not hazard_stim.is_empty(),
		"Nighttime: laser firing emits WorldStimulus.SOUND and WorldStimulus.HAZARD")

	# Return to daytime -> should smoothly seal back to 0.0 and turn off red glow
	set_hour(12.0)
	await frames(60)
	check(pillar.mode == Pillar.Mode.SEALED and pillar._unfold_t < 0.05,
		"Dawn/Day return: pillar retracts back into SEALED state")
	check(not pillar._core_light.visible and pillar._core_light.light_energy <= 0.001,
		"Dawn/Day return: red glow turns off")

	arena.free()
	await frames(2)


func test_laser_blocked_by_cover() -> void:
	var env := make_arena(0.0)
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var pillar: Pillar = env["pillar"]

	# Place a solid wall directly between pillar (0,0,0) and player (6.5,0,0)
	var wall := StaticBody3D.new()
	wall.collision_layer = 2
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.6, 3.0, 4.0)
	col.shape = box
	wall.position = Vector3(3.2, 1.5, 0.0)
	wall.add_child(col)
	arena.add_child(wall)

	var fired := false
	var aim_blocked_by_wall := false
	for _i in 360:
		await physics_frame
		if pillar.mode == Pillar.Mode.AIMING and pillar._beam_length < 3.5:
			aim_blocked_by_wall = true
		if pillar.mode == Pillar.Mode.FIRING:
			fired = true
		if fired and pillar.mode == Pillar.Mode.COOLDOWN:
			break

	check(aim_blocked_by_wall, "Cover test: aiming beam is blocked by solid wall")
	check(fired, "Cover test: pillar completes firing cycle")
	check(player.hits == 0 and pillar._beam_length < 3.5,
		"Cover test: solid wall blocks laser raycast (beam_len=%.2f, player_hits=%d)" % [pillar._beam_length, player.hits])

	arena.free()
	await frames(2)


class ParticleSpy extends Node:
	var combustion_positions: Array[Vector3] = []
	var flame_positions: Array[Vector3] = []

	func combustion_burst(at: Vector3, _radius: float, _explosive: bool) -> void:
		combustion_positions.append(at)

	func actor_flames(at: Vector3, _radius: float, _strength: float, _grounded: bool = true) -> void:
		flame_positions.append(at)

	func harvest_chips(_at: Vector3, _color: Color, _count: int) -> void:
		pass

	func dust(_at: Vector3, _scale: float) -> void:
		pass


func test_long_range_shot_hits_ground_and_burns() -> void:
	var env := make_arena(0.0)
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var pillar: Pillar = env["pillar"]

	var spy := ParticleSpy.new()
	spy.add_to_group("world_particles")
	arena.add_child(spy)

	# Place player near max detect range (14.5m); once locked, dodge aside so the beam continues to ground.
	player.position = Vector3(14.5, 0.0, 0.0)

	var dodged := false
	var saw_firing := false
	var max_fired_beam_len := 0.0
	for _i in 380:
		await physics_frame
		if pillar.mode == Pillar.Mode.AIMING and pillar._aim_locked and not dodged:
			dodged = true
			player.position = Vector3(14.5, 0.0, 6.0)
		elif pillar.mode == Pillar.Mode.FIRING:
			saw_firing = true
			max_fired_beam_len = maxf(max_fired_beam_len, pillar._beam_length)
		elif saw_firing and pillar.mode == Pillar.Mode.COOLDOWN:
			break

	check(saw_firing, "Long-range shot: pillar fires at 14.5m target")
	check(max_fired_beam_len > 14.8 and max_fired_beam_len < Pillar.LASER_RANGE,
		"Long-range shot: beam reaches ground past 14.5m target instead of stopping in mid-air (max_len=%.2f)" % max_fired_beam_len)
	check(not spy.combustion_positions.is_empty(),
		"Long-range shot: ground impact triggers combustion_burst burning (count=%d)" % spy.combustion_positions.size())
	check(not spy.flame_positions.is_empty(),
		"Long-range shot: ground impact emits burning flames (count=%d)" % spy.flame_positions.size())

	arena.free()
	await frames(2)


func test_sustained_tracking_sweep_and_ground_burn_line() -> void:
	check(Pillar.FIRE_DURATION >= 1.8,
		"Sustained beam: FIRE_DURATION >= 1.8s (actual=%.2fs)" % Pillar.FIRE_DURATION)

	var env := make_arena(0.0)
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var pillar: Pillar = env["pillar"]

	var spy := ParticleSpy.new()
	spy.add_to_group("world_particles")
	arena.add_child(spy)

	# Place player at (10, 0, -4). Once firing starts, move player laterally so beam sweeps across ground.
	player.position = Vector3(10.0, 0.0, -4.0)

	var saw_firing := false
	var initial_fire_dir := Vector3.ZERO
	var final_fire_dir := Vector3.ZERO
	var firing_frames := 0
	for _i in 380:
		await physics_frame
		if pillar.mode == Pillar.Mode.FIRING:
			if not saw_firing:
				saw_firing = true
				initial_fire_dir = pillar._aim_dir
				# Dodge sideways out of the initial beam line so beam sweeps across ground toward +Z
				player.position = Vector3(10.0, 0.0, 6.0)
			else:
				# Keep moving slightly ahead so the beam continues sweeping along the ground
				player.position.z = minf(10.0, player.position.z + 0.03)
			final_fire_dir = pillar._aim_dir
			firing_frames += 1
		elif saw_firing and pillar.mode == Pillar.Mode.COOLDOWN:
			break

	var yaw_change := Vector2(initial_fire_dir.x, initial_fire_dir.z).normalized().angle_to(
		Vector2(final_fire_dir.x, final_fire_dir.z).normalized()
	)
	check(saw_firing and firing_frames >= 100,
		"Sustained sweep: pillar fires continuously for >= 1.8s (frames=%d)" % firing_frames)
	check(absf(yaw_change) > 0.35 and final_fire_dir.z > initial_fire_dir.z + 0.25,
		"Sustained sweep: beam continuously tracks moving target during FIRING (yaw_delta=%.2f rad, dz=%.2f)" % [yaw_change, final_fire_dir.z - initial_fire_dir.z])
	check(spy.combustion_positions.size() >= 4,
		"Ground burn line: sweeping beam deposits multiple combustion_burst trail points (count=%d)" % spy.combustion_positions.size())
	check(pillar._burn_patches.size() >= 3,
		"Ground burn line: pillar tracks active ground burn patches along swept line (patches=%d)" % pillar._burn_patches.size())

	# Measure spatial spread of ground burn points to verify they form a line rather than one spot
	var line_span := 0.0
	if spy.combustion_positions.size() >= 2:
		line_span = spy.combustion_positions[0].distance_to(spy.combustion_positions[-1])
	check(line_span >= 2.0,
		"Ground burn line: scorched trail spans >= 2.0m across the ground (span=%.2fm)" % line_span)

	# Verify stepping onto a lingering ground burn patch ignites a creature
	var walker := DummyCreature.new()
	walker.position = pillar._burn_patches[0]["pos"] if not pillar._burn_patches.is_empty() else Vector3(10.0, 0.0, 0.0)
	arena.add_child(walker)
	await frames(25)
	check(walker.burning_applied > 0.0,
		"Ground burn line: creature stepping onto blazing trail patch is ignited (burn=%.2f)" % walker.burning_applied)

	arena.free()
	await frames(2)


func test_firing_pivots_to_closer_living_creature() -> void:
	var env := make_arena(0.0)
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var pillar: Pillar = env["pillar"]

	# Start with player at +X (12m away)
	player.position = Vector3(12.0, 0.0, 0.0)

	var closer: DummyCreature = null
	var saw_firing := false
	var initial_dir := Vector3.ZERO
	var pivoted_dir := Vector3.ZERO
	var target_switched := false
	for _i in 380:
		await physics_frame
		if pillar.mode == Pillar.Mode.FIRING:
			if not saw_firing:
				saw_firing = true
				initial_dir = pillar._aim_dir
				# Spawn a much closer living creature at -Z (5.5m away)
				closer = DummyCreature.new()
				closer.position = Vector3(0.0, 0.0, -5.5)
				arena.add_child(closer)
			else:
				if pillar._target == closer:
					target_switched = true
				pivoted_dir = pillar._aim_dir
		elif saw_firing and pillar.mode == Pillar.Mode.COOLDOWN:
			break

	check(target_switched,
		"Nearest-creature switch: firing pillar switches _target to closer living creature")
	check(pivoted_dir.z < initial_dir.z - 0.35,
		"Nearest-creature switch: beam pivots toward closer creature at -Z (init_z=%.2f, end_z=%.2f)" % [initial_dir.z, pivoted_dir.z])

	arena.free()
	await frames(2)


func test_nighttime_destructible_loot_and_collapse() -> void:
	var env := make_arena(0.0)
	var arena: Node3D = env["arena"]
	var pillar: Pillar = env["pillar"]

	var loot_spy := LootSpy.new()
	loot_spy.add_to_group("world_loot_spawners")
	arena.add_child(loot_spy)

	await frames(60)
	check(not pillar.get_interaction_responses({}).is_empty(),
		"Nighttime: pillar accepts combat interaction responses")

	# Partial damage shows HP bar and reduces HP
	pillar.take_damage(50.0, {"source": "test_hammer", "direct": true})
	check(pillar.hp < Pillar.MAX_HP and pillar.hp > 0.0,
		"Nighttime: pillar takes damage (hp=%.1f)" % pillar.hp)
	check(pillar._hp_bar_mesh.visible, "Nighttime: WorldHPBar becomes visible when damaged")

	# Lethal damage pays the active first-layer material table once.
	pillar.take_damage(200.0, {"source": "test_hammer", "direct": true})
	check(pillar.hp <= 0.0 and pillar.is_queued_for_deletion(),
		"Nighttime: lethal damage destroys pillar")

	var parts_total := 0
	var crystal_total := 0
	for drop in loot_spy.drops:
		if String(drop["item_id"]) == "mat_parts":
			parts_total += int(drop["count"])
		elif String(drop["item_id"]) == "mat_crystal":
			crystal_total += int(drop["count"])
	var trial := not OS.get_cmdline_user_args().has("--hunt-baseline")
	var valid := (parts_total >= 3 and parts_total <= 5 and crystal_total in [1, 2]) if trial else (parts_total in [1, 2] and crystal_total == 1)
	check(valid,
		"Nighttime destruction drops mat_parts (%d) and mat_crystal (%d)" % [parts_total, crystal_total])

	arena.free()
	await frames(2)

	# Collapse petrification test
	var env2 := make_arena(0.0)
	var arena2: Node3D = env2["arena"]
	var pillar2: Pillar = env2["pillar"]
	await frames(20)
	pillar2.advance_collapse(8.0, true)
	check(pillar2.mode == Pillar.Mode.STONE and not pillar2.is_in_group("enemies") and not pillar2.is_physics_processing(),
		"Collapse: advance_collapse petrifies pillar into Mode.STONE and disables it")

	arena2.free()
	await frames(2)


func test_inertial_overshoot_and_blind_breaks_tracking() -> void:
	check(Pillar.FIRE_TRACK_MAX_SPEED > GameConfig.BASE_GROUND_SPEED,
		"Tracking max speed (%.2f) exceeds player BASE_GROUND_SPEED (%.2f)" % [Pillar.FIRE_TRACK_MAX_SPEED, GameConfig.BASE_GROUND_SPEED])

	var env := make_arena(0.0)
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var pillar: Pillar = env["pillar"]

	player.position = Vector3(8.0, 0.0, 0.0)
	var reached_firing := false
	for _i in 260:
		await physics_frame
		if pillar.mode == Pillar.Mode.FIRING:
			reached_firing = true
			break
	check(reached_firing, "Inertial test: pillar enters Mode.FIRING")

	# Sprint laterally (+Z) for ~0.55s so beam builds +Z momentum
	for _i in 33:
		player.position.z += 0.10
		await physics_frame
	var z_at_reversal := pillar._beam_focus_pos.z
	var vz_at_reversal := pillar._beam_focus_vel.z
	check(vz_at_reversal > 2.0,
		"Inertial test: beam focus builds strong lateral velocity (+Z=%.2f m/s)" % vz_at_reversal)

	# Player jukes sharply back to -Z; beam must overshoot in +Z first due to inertia, then curve back toward -Z
	player.position.z = -3.0
	var max_z_after_reversal := z_at_reversal
	var curved_back := false
	for _i in 50:
		await physics_frame
		if pillar._beam_focus_pos.z > max_z_after_reversal:
			max_z_after_reversal = pillar._beam_focus_pos.z
		if pillar._beam_focus_vel.z < -1.0:
			curved_back = true
	check(max_z_after_reversal > z_at_reversal + 0.35,
		"Inertial test: beam overshoots past reversal point (+%.2f m)" % (max_z_after_reversal - z_at_reversal))
	check(curved_back,
		"Inertial test: beam curves back toward player after overshooting (vz=%.2f)" % pillar._beam_focus_vel.z)

	# Now apply BLIND to the pillar: it must lose target lock and stop snapping toward a repositioned player
	pillar.effects.stack(Pillar.StatusEffects.BLIND, 0.85)
	player.position = Vector3(8.0, 0.0, 7.5)
	for _i in 25:
		await physics_frame
	var aim_dot_to_player := pillar._aim_dir.dot((player.global_position + Vector3.UP * 0.7 - pillar._get_muzzle_world_pos()).normalized())
	check(pillar._target == null, "Blind test: blinded pillar clears _target lock during FIRING")
	check(aim_dot_to_player < 0.92,
		"Blind test: blinded beam drifts off-target instead of locking onto player (dot=%.3f)" % aim_dot_to_player)

	arena.free()
	await frames(2)

	# Also verify BLIND during AIMING (while charging/tracking) breaks lock and prevents snapping onto a moved player
	var env_aim := make_arena(0.0)
	var arena_aim: Node3D = env_aim["arena"]
	var player_aim: DummyPlayer = env_aim["player"]
	var pillar_aim: Pillar = env_aim["pillar"]

	player_aim.position = Vector3(8.0, 0.0, 0.0)
	var reached_aiming := false
	for _i in 200:
		await physics_frame
		if pillar_aim.mode == Pillar.Mode.AIMING:
			reached_aiming = true
			break
	check(reached_aiming, "Blind test (AIMING): pillar enters Mode.AIMING")

	var aim_dir_before_blind := pillar_aim._aim_dir
	pillar_aim.effects.stack(Pillar.StatusEffects.BLIND, 0.85)
	player_aim.position = Vector3(8.0, 0.0, 7.5)
	for _i in 30:
		await physics_frame
	var aim_dot_to_moved := pillar_aim._aim_dir.dot((player_aim.global_position + Vector3.UP * 0.7 - pillar_aim._get_muzzle_world_pos()).normalized())
	check(pillar_aim._target == null, "Blind test (AIMING): blinded pillar clears _target lock during AIMING")
	check(pillar_aim._aim_dir.dot(aim_dir_before_blind) > 0.99 and aim_dot_to_moved < 0.85,
		"Blind test (AIMING): blinded pillar does not snap onto moved player during AIMING (moved_dot=%.3f)" % aim_dot_to_moved)

	arena_aim.free()
	await frames(2)


func test_ground_vs_flying_aim_point() -> void:
	var env := make_arena(0.0)
	var arena: Node3D = env["arena"]
	var player: DummyPlayer = env["player"]
	var pillar: Pillar = env["pillar"]

	await frames(2)

	# Ground player standing on floor (y = 0.0, capsule center y = 0.70)
	player.position = Vector3(6.5, 0.0, 0.0)
	await frames(1)
	var aim_standing := pillar._get_target_aim_point(player)
	check(not pillar._is_flying_target(player),
		"Ground vs flying: DummyPlayer is classified as ground target")
	check(aim_standing.y >= 0.0 and aim_standing.y <= 0.15,
		"Ground vs flying: standing player aim targets ground/foot height (y=%.3f <= 0.15, not torso 0.70)" % aim_standing.y)

	# Ground player jumping in mid-air (y = 1.8) -> still targets ground directly beneath them
	player.position = Vector3(6.5, 1.8, 0.0)
	await frames(1)
	var aim_jumping := pillar._get_target_aim_point(player)
	check(aim_jumping.y >= 0.0 and aim_jumping.y <= 0.15,
		"Ground vs flying: jumping player (y=1.8) still targets ground beneath them (y=%.3f <= 0.15)" % aim_jumping.y)

	# Ground creature (DummyCreature) -> targets ground/foot height
	var crawler := DummyCreature.new()
	crawler.position = Vector3(7.0, 0.0, 2.0)
	arena.add_child(crawler)
	await frames(1)
	var aim_crawler := pillar._get_target_aim_point(crawler)
	check(not pillar._is_flying_target(crawler) and aim_crawler.y >= 0.0 and aim_crawler.y <= 0.15,
		"Ground vs flying: ground creature aim targets ground/foot height (y=%.3f <= 0.15)" % aim_crawler.y)

	# Flying creature in frost_bats / flying_enemies at y = 3.0 -> targets aerial body center
	var flyer := CharacterBody3D.new()
	flyer.add_to_group("frost_bats")
	flyer.add_to_group("flying_enemies")
	flyer.motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	var fcol := CollisionShape3D.new()
	var fsph := SphereShape3D.new()
	fsph.radius = 0.35
	fcol.shape = fsph
	flyer.add_child(fcol)
	flyer.position = Vector3(6.5, 3.0, -2.0)
	arena.add_child(flyer)
	await frames(1)
	var aim_flyer := pillar._get_target_aim_point(flyer)
	check(pillar._is_flying_target(flyer),
		"Ground vs flying: frost_bats flyer is classified as flying target")
	check(aim_flyer.y >= 2.8,
		"Ground vs flying: flying creature aim targets aerial body center (y=%.3f >= 2.8)" % aim_flyer.y)

	# Hovering crystal_floatstones mock at y = 3.0 without MOTION_MODE_FLOATING -> also aims at aerial center
	var floatstone := Node3D.new()
	floatstone.add_to_group("crystal_floatstones")
	floatstone.position = Vector3(5.0, 3.0, 3.0)
	arena.add_child(floatstone)
	await frames(1)
	var aim_floatstone := pillar._get_target_aim_point(floatstone)
	check(pillar._is_flying_target(floatstone) and aim_floatstone.y >= 2.8,
		"Ground vs flying: crystal_floatstones target aims at aerial center (y=%.3f >= 2.8)" % aim_floatstone.y)

	arena.free()
	await frames(2)
