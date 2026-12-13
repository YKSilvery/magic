extends RefCounted

const BURNING := "burning"
const EXPLOSION_THRESHOLD := 0.5

static func profile(sample: Dictionary, vessel_radius: float, effects: Dictionary) -> Dictionary:
	var units := InteractionResolver.Mixture.total(sample)
	var burning := float(effects.get(BURNING, 0.0))
	var damage := float(effects.get(InteractionResolver.DAMAGE_STRENGTH, 0.0))
	damage += maxf(0.0, -float(effects.get("heal_fraction", 0.0)))
	damage += maxf(0.0, -float(effects.get("recovery", 0.0)))
	damage += maxf(0.0, -float(effects.get("heal", 0.0))) / GameConfig.DAMAGE_POINTS_PER_FULL_STRENGTH
	var fire_splash := units > 0.0 and burning / units >= EXPLOSION_THRESHOLD
	var explosive := fire_splash and damage / units >= EXPLOSION_THRESHOLD
	return {"radius": vessel_radius, "explosive": explosive, "burning": fire_splash}

static func burst(origin: Node3D, at: Vector3, effects: Dictionary, area_profile: Dictionary, excluded: Node3D = null) -> void:
	var radius: float = area_profile.radius
	var explosive: bool = area_profile.explosive
	var tree := origin.get_tree()
	if area_profile.burning:
		var event := {"at": at, "radius": radius, "explosive": explosive}
		play_vial_fx(tree, event)
		tree.call_group("shared_enemy_network", "publish_vial_fx", event)
	var area := SphereShape3D.new()
	area.radius = radius
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = area
	query.transform.origin = at
	query.collision_mask = 4 | 128
	var touched := {}
	if excluded != null:
		touched[excluded] = true
	var source := "药剂爆炸" if explosive else ("火焰溅射" if area_profile.burning else "药瓶溅射")
	for collision in origin.get_world_3d().direct_space_state.intersect_shape(query, 128):
		var actor: Object = collision.collider
		if touched.has(actor) or not actor.has_method("apply_interaction"):
			continue
		touched[actor] = true
		_apply_splash(actor, at, radius, effects, source, explosive)
	for actor in tree.get_nodes_in_group("network_players"):
		if touched.has(actor) or not actor.has_method("apply_interaction"):
			continue
		# Remote avatars can be interpolation-only proxies without a physics shape.
		var center: Vector3 = actor.global_position + Vector3.UP * 0.45
		if center.distance_squared_to(at) <= radius * radius:
			_apply_splash(actor, at, radius, effects, source, explosive)
	if explosive and excluded != null:
		launch(excluded, at, radius)

static func _apply_splash(actor: Node3D, at: Vector3, radius: float, effects: Dictionary, source: String, explosive: bool) -> void:
	InteractionResolver.resolve(actor, effects, {"source": source, "direct": true, "hit_from": at})
	if explosive:
		launch(actor, at, radius)

static func play_vial_fx(tree: SceneTree, event: Dictionary) -> void:
	if event.has("radius"):
		tree.call_group("world_particles", "combustion_burst", event.at, event.radius, event.explosive)
		if event.explosive:
			tree.call_group("impact_camera", "shake_impact_at", event.at, 1.2)
	else:
		if not bool(event.get("no_shatter", false)):
			tree.call_group("world_particles", "vial_shatter", event.at, event.tint, event.units)
		if event.has("wet_radius"):
			tree.call_group("world_particles", "wet_splash", event.at, event.wet_radius, event.units)

static func launch(actor: Node3D, at: Vector3, radius: float) -> void:
	if not actor.has_method("launch_from_explosion"):
		return
	var offset := actor.global_position - at
	var strength := 1.0 - 0.55 * clampf(offset.length() / radius, 0.0, 1.0)
	offset.y = 0.0
	actor.launch_from_explosion((offset.normalized() * 7.0 + Vector3.UP * 6.5) * strength)
