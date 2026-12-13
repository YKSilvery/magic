extends StaticBody3D

const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")
const ActorStatusVisuals := preload("res://scripts/visual/actor_status_visuals.gd")
const ALCHEMICAL_FORCES := preload("res://scripts/interaction/alchemical_forces.gd")
const CONTACT_RESPONSES := {"impact": 1.0, "cut": 1.0, "pick": 1.0, InteractionResolver.DAMAGE_STRENGTH: 1.0}

var effects := StatusEffects.new()
var hits := 0
var last_damage := 0.0
var _recoil: Tween
var _frost_materials: Array[ShaderMaterial] = []
var _frost_visual := 0.0
var _flame_interval := 0.0

func _ready() -> void:
	_frost_materials = ActorStatusVisuals.collect_toon_materials(self, true)

func _process(delta: float) -> void:
	_frost_visual = ActorStatusVisuals.step_frost(_frost_visual, effects, _frost_materials, delta)

func _physics_process(delta: float) -> void:
	if is_inside_tree():
		var grav_strength := effects.get_strength("gravity")
		if grav_strength > 0.01:
			ALCHEMICAL_FORCES.pull_nearby(get_tree(), global_position + Vector3.UP * 0.5, 4.8, 0.9 * grav_strength, delta, self, true)

func get_interaction_responses(_context: Dictionary) -> Dictionary:
	return effects.get_responses().merged(InteractionResolver.RESTORATION_RESPONSES).merged(CONTACT_RESPONSES)

func apply_interaction(properties: Dictionary, context: Dictionary) -> Dictionary:
	var network := get_tree().get_first_node_in_group("shared_enemy_network")
	if network != null and network.is_replica():
		if context.get("source") != "古代穿刺机关":
			network.forward_hit(self, properties, context)
		return properties
	var result := effects.apply_properties(properties)
	var damage := InteractionResolver.damage_points(properties.get(InteractionResolver.DAMAGE_STRENGTH, 0.0))
	for action in ItemDefinition.ACTION_NAMES:
		damage += float(properties.get(action, 0.0))
	for channel in InteractionResolver.SIGNED_RESTORATION:
		if not properties.has(channel):
			continue
		var amount := InteractionResolver.restoration_amount(channel, properties.get(channel, 0.0), GameConfig.SLIME_INITIAL_MASS)
		if amount < 0.0:
			damage -= amount
		elif amount > 0.0:
			var queued := effects.queue_recovery(amount / GameConfig.SLIME_INITIAL_MASS)
			result[channel] = queued * GameConfig.SLIME_INITIAL_MASS
	damage *= effects.get_damage_taken_multiplier()
	if damage > 0.0:
		last_damage = damage
		hits += 1
		result["damaged"] = true
		_show_contact()
	return result

func tick_status_effects(seconds: float) -> void:
	_flame_interval = ActorStatusVisuals.step_burning_flames(_flame_interval, self, effects, seconds, 0.95, 0.42, true)
	effects.advance_recovery(seconds)
	effects.tick(seconds)

func _show_contact() -> void:
	if _recoil != null:
		_recoil.kill()
	var padding := $Padding as Node3D
	padding.rotation.z = -0.075 if hits % 2 else 0.075
	_recoil = create_tween()
	_recoil.tween_property(padding, "rotation:z", 0.0, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

func get_hover_info(detailed: bool) -> Dictionary:
	var body := "生命 ∞"
	if detailed:
		if hits > 0:
			var amount := str(roundi(last_damage)) if is_equal_approx(last_damage, roundf(last_damage)) else String.num(last_damage, 2)
			body += "\n上次伤害 %s · 命中 %d 次" % [amount, hits]
		var status := effects.describe()
		if not status.is_empty():
			body += "\n" + status
	return {"title": "打击木偶", "body": body, "accent": Color("#d6aa72")}

func enemy_network_id() -> String:
	return "dummy:%s" % name

func enemy_network_state() -> Array:
	return [hits, last_damage, effects.snapshot_strengths()]

func apply_enemy_network_state(state: Array) -> void:
	var previous := hits
	hits = state[0]
	last_damage = state[1]
	effects.load_strengths(state[2])
	if hits > previous:
		_show_contact()
