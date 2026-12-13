extends RefCounted

# Only renewable, ordinary materials. First wins, unique drops and bonus rolls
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

static var use_control := OS.get_cmdline_user_args().has("--hunt-baseline")

static func trial_enabled() -> bool:
	return RecipeUnlockManager.current_layer == 1 and not use_control

static func roll(kind: String, rng: RandomNumberGenerator, trial: bool) -> Dictionary:
	var drops := {}
	var ranges: Dictionary = TRIAL[kind] if trial else CONTROL[kind]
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
	var ranges: Dictionary = TRIAL[kind] if trial_enabled() else CONTROL[kind]
	var items := PackedStringArray()
	for id in ranges:
		var bounds: Vector2i = ranges[id]
		var quantity := str(bounds.x) if bounds.x == bounds.y else "%d–%d" % [bounds.x, bounds.y]
		items.append("%s ×%s" % [ItemDatabase.get_item(id).display_name, quantity])
	return "、".join(items)
