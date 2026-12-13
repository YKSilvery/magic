extends RefCounted

# 破损晶石药瓶 (cracked_glass_vial): a found glass vial whose cracks spread for a
# few minutes after it drops into the world, then shatters with whatever liquid
# it still holds. The timer is a regular timed state ({"remaining", "lifetime"})
# so save files and co-op payloads carry it unchanged, but expiry is handled
# here: advance_state_map() would silently erase the state and leave a
# permanent vial behind.

const ITEM_ID := "cracked_glass_vial"
const STATE_KEY := "cracking"
const LIFETIME_SEC := 300.0
# Progress (0 = just dropped, 1 = shatters) at which each crack stage begins.
const STAGE_THRESHOLDS: Array[float] = [0.0, 0.35, 0.65, 0.85]
const STAGE_NAMES: Array[String] = ["细微裂纹", "裂纹蔓延", "裂纹密布", "濒临碎裂"]
const STAGE_COUNT := 4
const GLASS_TINT := Color("#cfeefa")

enum { TICK_NONE, TICK_CHANGED, TICK_SHATTERED }

static func is_cracked_id(item_id: String) -> bool:
	return item_id == ITEM_ID

static func make_state(lifetime: float = LIFETIME_SEC) -> Dictionary:
	var life := lifetime if is_finite(lifetime) and lifetime > 0.0 else LIFETIME_SEC
	return {"remaining": life, "lifetime": life}

static func has_valid_state(states: Dictionary) -> bool:
	var state: Variant = states.get(STATE_KEY)
	if not state is Dictionary:
		return false
	var remaining: Variant = (state as Dictionary).get("remaining")
	return (remaining is float or remaining is int) and is_finite(float(remaining))

# Starts the countdown unless one is already running. Call when the vial drops
# into the world (chest, beetle). Returns true when a new timer was started.
static func start_timer(states: Dictionary, lifetime: float = LIFETIME_SEC) -> bool:
	if has_valid_state(states):
		return false
	states[STATE_KEY] = make_state(lifetime)
	return true

static func ensure_timer(item_id: String, states: Dictionary) -> bool:
	return is_cracked_id(item_id) and start_timer(states)

static func get_remaining(states: Dictionary) -> float:
	if not has_valid_state(states):
		return LIFETIME_SEC
	return maxf(0.0, float(states[STATE_KEY]["remaining"]))

static func get_lifetime(states: Dictionary) -> float:
	if not has_valid_state(states):
		return LIFETIME_SEC
	var life := float(states[STATE_KEY].get("lifetime", LIFETIME_SEC))
	if not is_finite(life) or life <= 0.0:
		life = LIFETIME_SEC
	return maxf(life, get_remaining(states))

static func get_progress(states: Dictionary) -> float:
	return clampf(1.0 - get_remaining(states) / get_lifetime(states), 0.0, 1.0)

static func get_stage(states: Dictionary) -> int:
	var progress := get_progress(states)
	var stage := 0
	for i in range(STAGE_THRESHOLDS.size()):
		if progress >= STAGE_THRESHOLDS[i]:
			stage = i
	return stage

static func format_remaining(seconds: float) -> String:
	var total := maxi(0, ceili(seconds))
	return "%d:%02d" % [total / 60, total % 60]

# Ticks one item's timed states. For cracked vials it handles expiry before the
# generic decrement so the caller can destroy the vial; for wands it also ticks
# cracked bottles loaded into the inlets (those bottles are removed in place and
# reported through `events`).
static func advance_item_states(item_id: String, states: Dictionary, dt: float, events: Array) -> int:
	if not is_finite(dt) or dt <= 0.0:
		return TICK_NONE
	var result := TICK_NONE
	if states.has(WandAssembly.STATE_KEY):
		result = advance_wand_bottles(states, dt, events)
	if is_cracked_id(item_id):
		var stage_before := 0
		if not has_valid_state(states):
			# Defensive: a cracked vial must never become a permanent one.
			states[STATE_KEY] = make_state()
			result = TICK_CHANGED
		else:
			if float(states[STATE_KEY]["remaining"]) <= dt:
				return TICK_SHATTERED
			stage_before = get_stage(states)
		if ItemInstance.advance_state_map(states, dt) or get_stage(states) != stage_before:
			result = TICK_CHANGED
		return result
	if ItemInstance.advance_state_map(states, dt):
		result = TICK_CHANGED
	return result

# Wand inlet bottles live as serialized dictionaries inside the wand's assembly
# state. Only a shattering cracked bottle is removed; modules and the other
# inlets are untouched.
static func advance_wand_bottles(wand_states: Dictionary, dt: float, events: Array) -> int:
	var asm: Variant = wand_states.get(WandAssembly.STATE_KEY)
	if not asm is Dictionary:
		return TICK_NONE
	var inlets: Variant = (asm as Dictionary).get("inlets")
	if not inlets is Array:
		return TICK_NONE
	var result := TICK_NONE
	for i in range((inlets as Array).size()):
		var inlet: Variant = inlets[i]
		if not inlet is Dictionary:
			continue
		var bottle: Variant = (inlet as Dictionary).get("bottle")
		if not bottle is Dictionary or (bottle as Dictionary).is_empty():
			continue
		var bottle_id := String(bottle.get("item_id", ""))
		var bottle_states: Variant = bottle.get("states")
		if not bottle_states is Dictionary:
			if not is_cracked_id(bottle_id):
				continue
			bottle_states = {}
			bottle["states"] = bottle_states
		if (bottle_states as Dictionary).is_empty() and not is_cracked_id(bottle_id):
			continue
		var tick := advance_item_states(bottle_id, bottle_states, dt, events)
		if tick == TICK_SHATTERED:
			var contents: Variant = bottle.get("contents", {})
			events.append(make_event(bottle_id, contents if contents is Dictionary else {}, "wand"))
			inlet["bottle"] = null
			result = TICK_CHANGED
		elif tick == TICK_CHANGED:
			result = TICK_CHANGED
	return result

static func make_event(item_id: String, contents: Dictionary, location: String) -> Dictionary:
	var def := ItemDatabase.get_item(item_id)
	var probe := ItemInstance.new(item_id, 1, 100.0, contents)
	var units := probe.get_contents_total_units()
	var liquid_name := probe.get_liquid_name("zh_CN") if units > 0.0001 else ""
	if units > 0.0001 and liquid_name.is_empty():
		liquid_name = "炼金溶液"
	return {
		"item_id": item_id,
		"display_name": def.display_name if def != null else item_id,
		"units": units,
		"liquid_name": liquid_name,
		"liquid_color": liquid_color(probe),
		"location": location,
	}

static func liquid_color(inst: ItemInstance) -> Color:
	if inst == null or inst.get_contents_total_units() <= 0.0001:
		return GLASS_TINT
	var pal := LiquidNamer.get_visual_palette(inst.get_contents_unit_effects())
	var col: Color = pal.get("primary", GLASS_TINT)
	col.a = 1.0
	return col

static func describe_event(event: Dictionary) -> String:
	var where := ""
	match String(event.get("location", "")):
		"wand":
			where = "引液杖弹匣中的"
		"hand":
			where = "手中的"
		_:
			where = "背包里的"
	var line := "%s%s碎裂了" % [where, String(event.get("display_name", "破损晶石药瓶"))]
	var units := float(event.get("units", 0.0))
	if units > 0.0001:
		line += "，%s 份%s洒落殆尽" % [ItemInstance.format_units(units), String(event.get("liquid_name", "药液"))]
	return line + "。"

# Inspection lines shown in every tooltip that lists a cracked vial's contents.
static func describe_states(states: Dictionary) -> String:
	var stage := get_stage(states)
	var lines := PackedStringArray()
	lines.append("【%s】约 %s 后彻底碎裂" % [STAGE_NAMES[stage], format_remaining(get_remaining(states))])
	lines.append("碎裂时瓶中药液会全部流失；把药液倒进完好的药瓶即可保存下来。")
	return "\n".join(lines)

static func short_status(states: Dictionary) -> String:
	return "%s %s" % [STAGE_NAMES[get_stage(states)], format_remaining(get_remaining(states))]

# Small, pooled shatter burst (glass splinters + a crown of liquid drops).
static func play_shatter_fx(tree: SceneTree, at: Vector3, tint: Color, units: float) -> void:
	if tree == null or not at.is_finite():
		return
	tree.call_group("world_particles", "vial_shatter", at, tint, units)
