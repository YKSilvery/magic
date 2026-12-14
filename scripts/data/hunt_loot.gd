extends RefCounted

# Only ordinary materials. First wins, unique drops and bonus rolls
# remain on their existing paths. Use -- --hunt-baseline for a control run.
const CONTROL := {
	"pillar": {"mat_parts": Vector2i(1, 2), "mat_crystal": Vector2i(1, 1)},
	"frost_bat": {"mat_night_frost_fruit": Vector2i(1, 1)},
	"frog": {"mat_moss": Vector2i(1, 2), "mat_bubble_fruit": Vector2i(1, 1)},
}
const TRIAL := {
	"pillar": {"mat_parts": Vector2i(3, 5), "mat_crystal": Vector2i(1, 2)},
	"frost_bat": {"mat_night_frost_fruit": Vector2i(2, 3)},
	"frog": {"mat_moss": Vector2i(3, 5), "mat_bubble_fruit": Vector2i(2, 3)},
}

# Ancient enemies used to roll just one of these materials.
const ANCIENT_CHOICES := {
	"crystal_floatstone": ["mat_parts", "mat_crystal"],
	"ancient_patroller": ["mat_metal", "mat_parts", "mat_crystal"],
}
const ANCIENT_TRIAL := {
	"crystal_floatstone": {"mat_parts": Vector2i(1, 2), "mat_crystal": Vector2i(2, 3)},
	"ancient_patroller": {"mat_parts": Vector2i(3, 5), "mat_metal": Vector2i(2, 4)},
}

static var use_control := OS.get_cmdline_user_args().has("--hunt-baseline")

static func trial_enabled() -> bool:
	return RecipeUnlockManager.current_layer == 1 and not use_control

static func _ranges(kind: String, trial: bool) -> Dictionary:
	if ANCIENT_TRIAL.has(kind):
		return ANCIENT_TRIAL[kind]
	return TRIAL[kind] if trial else CONTROL[kind]

static func roll(kind: String, rng: RandomNumberGenerator, trial: bool) -> Dictionary:
	var drops := {}
	if not trial and ANCIENT_CHOICES.has(kind):
		var choices: Array = ANCIENT_CHOICES[kind]
		drops[choices[rng.randi_range(0, choices.size() - 1)]] = 1
		return drops
	var ranges := _ranges(kind, trial)
	for id in ranges:
		var bounds: Vector2i = ranges[id]
		drops[id] = bounds.x if bounds.x == bounds.y else rng.randi_range(bounds.x, bounds.y)
	return drops

static func spawn(actor: Node3D, kind: String, rng: RandomNumberGenerator) -> void:
	# Advance the actor RNG exactly as in the control, including fixed drops.
	# Extra trial draws must not change the next core, module or leaf roll.
	var previous_state := rng.state
	var drops := roll(kind, rng, false)
	if trial_enabled():
		var trial_rng := RandomNumberGenerator.new()
		trial_rng.seed = previous_state
		drops = roll(kind, trial_rng, true)
	for id in drops:
		actor.get_tree().call_group("world_loot_spawners", "spawn_burst_loot", id, drops[id], actor.global_position)

static func describe(kind: String) -> String:
	var items := PackedStringArray()
	if not trial_enabled() and ANCIENT_CHOICES.has(kind):
		for id in ANCIENT_CHOICES[kind]:
			items.append(ItemDatabase.get_item(id).display_name)
		return "、".join(items) + "中的随机一种 ×1"
	var ranges := _ranges(kind, trial_enabled())
	for id in ranges:
		var bounds: Vector2i = ranges[id]
		var quantity := str(bounds.x) if bounds.x == bounds.y else "%d–%d" % [bounds.x, bounds.y]
		items.append("%s ×%s" % [ItemDatabase.get_item(id).display_name, quantity])
	return "、".join(items)
