extends RefCounted

const Combustion := preload("res://scripts/interaction/combustion.gd")
const INTERVAL := GameConfig.HAND_STRIKE_INTERVAL
const REACH := 1.75
const BASIC_MELEE_DAMAGE := 5.0
const HALF_ANGLE := PI / 3.0
const HEIGHT := 1.15
const HEIGHT_UP := 2.25
const EXPLOSION_DAMAGE_POINTS := 20.0
const EXPLOSION_RADIUS := 1.45
const FLAME_RADIUS := 0.85
const SWING_WEAR := 1.0
const CHARGE_PER_SWING := 0.1
const VISUAL_FRAME_TIME := 0.057
const VISUAL_FRAMES := 3

static func make_profile(weapon: ItemInstance) -> Dictionary:
	var definition := weapon.get_def() if weapon != null else null
	var uses_weapon_profile := definition != null and definition.is_melee()
	var sample := {}
	var effects := {}
	var strength := BASIC_MELEE_DAMAGE / GameConfig.DAMAGE_POINTS_PER_FULL_STRENGTH
	if uses_weapon_profile:
		if weapon.get_channel_capacity() > 0.0:
			sample = InteractionResolver.Mixture.sample(weapon.contents, CHARGE_PER_SWING)
			effects = InteractionResolver.dose_effects(sample, weapon.get_effect_context())
		strength = float(InteractionResolver.item_actions(weapon).get(InteractionResolver.DAMAGE_STRENGTH, 0.0))
	var units := InteractionResolver.Mixture.total(sample)
	var concentrated := InteractionResolver.concentration(effects, units, "burning") >= Combustion.EXPLOSION_THRESHOLD
	var damage := strength + float(effects.get(InteractionResolver.DAMAGE_STRENGTH, 0.0))
	damage += maxf(0.0, -float(effects.get("heal_fraction", 0.0)))
	damage += maxf(0.0, -float(effects.get("recovery", 0.0)))
	damage += maxf(0.0, -float(effects.get("heal", 0.0))) / GameConfig.DAMAGE_POINTS_PER_FULL_STRENGTH
	return {
		"reach": REACH * InteractionResolver.reach_multiplier(effects, units),
		"effects": InteractionResolver.actor_effects(effects),
		"strength": strength,
		"contact": weapon == null or (definition != null and definition.category == "tool"),
		"units": units,
		"blade_fire": float(effects.get("burning", 0.0)) > 0.0,
		"fire": concentrated,
		"explosive": concentrated and InteractionResolver.damage_points(damage) >= EXPLOSION_DAMAGE_POINTS,
	}

static func within_vertical_reach(offset_y: float) -> bool:
	return offset_y >= -HEIGHT and offset_y <= HEIGHT_UP

static func contains(offset: Vector3, direction: Vector3, reach: float) -> bool:
	if not within_vertical_reach(offset.y):
		return false
	offset.y = 0.0
	var distance := offset.length()
	return distance <= reach and (distance <= 0.001 or offset.dot(direction) >= distance * cos(HALF_ANGLE))

static func perform(player: PlayerController, target: Node3D, profile: Dictionary) -> int:
	var tree := player.get_tree()
	var start := player.global_position
	var direction := target.global_position - start
	direction.y = 0.0
	direction = Vector3.FORWARD if direction.is_zero_approx() else direction.normalized()
	var reach: float = profile.reach
	player.animate_melee_sweep(direction)
	play_visual(player.get_parent(), start, direction, reach, profile.blade_fire)
	tree.call_group("network_melee", "send_melee_sweep", start, direction, reach, profile.blade_fire)
	var actor_effects: Dictionary = profile.effects.duplicate()
	var direct_effects := actor_effects.duplicate()
	direct_effects[InteractionResolver.DAMAGE_STRENGTH] = float(direct_effects.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)) + float(profile.strength)
	var at := target.global_position + Vector3.UP * 0.4
	var radius := (EXPLOSION_RADIUS if profile.explosive else FLAME_RADIUS) * reach / REACH
	if profile.fire:
		var event := {"at": at, "radius": radius, "explosive": profile.explosive}
		Combustion.play_vial_fx(tree, event)
		tree.call_group("shared_enemy_network", "publish_vial_fx", event)
	var actors: Dictionary = {player: true}
	for group in ["enemies", "damageable_entities", "network_players"]:
		for actor in tree.get_nodes_in_group(group):
			actors[actor] = true
	var hit_count := 0
	for candidate in actors:
		var actor := candidate as Node3D
		if not is_instance_valid(actor) or actor.is_queued_for_deletion() or not actor.visible:
			continue
		var direct := actor != player and contains(actor.global_position - start, direction, reach)
		var splash: bool = bool(profile.fire) and (actor != player or profile.explosive) and (actor.global_position + Vector3.UP * 0.4).distance_squared_to(at) <= radius * radius
		if not direct and not splash:
			continue
		var harmful_contact := direct or bool(profile.explosive)
		var context := {
			"source": "近战横扫" if direct else ("近战爆炸" if profile.explosive else "火焰溅射"),
			"direct": harmful_contact,
			"melee_attack": harmful_contact,
			"melee_contact": direct and profile.get("contact", false),
			"hit_from": start,
		}
		if splash and profile.explosive:
			Combustion.launch(actor, at, radius)
		var applied := direct_effects if direct else actor_effects
		if splash and profile.explosive and not direct:
			applied = direct_effects
		var result: Variant = InteractionResolver.resolve(actor, applied, context)
		if result != null and actor != player:
			hit_count += 1
			if direct and result is Dictionary and result.has("contact_effects"):
				InteractionResolver.resolve(player, result.contact_effects, {"source": "近战接触"})
	return hit_count

static func play_visual(parent: Node, start: Vector3, direction: Vector3, reach: float, fire: bool) -> void:
	var slash := MeshInstance3D.new()
	var mesh := ImmediateMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color("#ffc07cba") if fire else Color("#cefcf0b0")
	slash.mesh = mesh
	slash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(slash)
	slash.global_position = start + Vector3.UP * 0.46
	_draw_visual_frame(mesh, material, direction, reach, 0)
	if fire:
		parent.get_tree().call_group("world_particles", "actor_flames", slash.global_position + direction * (reach * 0.62), 0.27, 0.65)
	var tween := slash.create_tween()
	for frame in range(1, VISUAL_FRAMES):
		tween.tween_interval(VISUAL_FRAME_TIME)
		tween.tween_callback(_draw_visual_frame.bind(mesh, material, direction, reach, frame))
	tween.tween_property(material, "albedo_color:a", 0.0, VISUAL_FRAME_TIME)
	tween.tween_callback(slash.queue_free)

static func _draw_visual_frame(mesh: ImmediateMesh, material: StandardMaterial3D, direction: Vector3, reach: float, frame: int) -> void:
	mesh.clear_surfaces()
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP, material)
	var sweep_progress := float(frame) / (VISUAL_FRAMES - 1)
	var left := lerpf(-HALF_ANGLE, -HALF_ANGLE * 0.18, sweep_progress)
	var right := lerpf(-HALF_ANGLE * 0.18, HALF_ANGLE, sweep_progress)
	for i in 13:
		var progress := i / 12.0
		var spoke := direction.rotated(Vector3.UP, lerpf(left, right, progress))
		mesh.surface_add_vertex(spoke * reach * (1.0 - sin(progress * PI) * 0.2))
		mesh.surface_add_vertex(spoke * reach)
	mesh.surface_end()
