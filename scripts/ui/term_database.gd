extends RefCounted

# Stable ids are shared with liquid channels and status effects. Only primary text
# is scanned: related ids describe interactions, never a second level of cards.
const Status = preload("res://scripts/core/actor_status_effects.gd")
const Style = preload("res://scripts/ui/ui_panel_style.gd")
const GOLD := Color("#ffe09c")
static var _terms := {}
static var _words := {}
static var _matcher: RegEx

static func _add(id: String, title: String, description: String, icon: String, related := [], aliases := []) -> void:
	var color := Style.property_bar_color(id) if Style.PROPERTY_BAR_COLORS.has(id) else GOLD
	_terms[id] = {"id": id, "title": title, "description": description, "icon": icon,
		"color": color, "related": related, "aliases": aliases}
	_words[title] = id
	for alias in aliases:
		_words[alias] = id

static func _init_terms() -> void:
	if _matcher != null:
		return
	var interactions := {"wet": ["burning", "frost"], "frost": ["wet", "burning"],
		"burning": ["wet", "flammable"], "flammable": ["burning"], "paralyze": ["shock"]}
	for id: String in Status.DISPLAY:
		var status: Array = Status.DISPLAY[id]
		if id == Status.RECOVERY:
			_add(id, status[0], "逐渐恢复生命。饮用 1 份时，每 1% 恢复可补回 1 kg 质量。敌人也能受益。", status[2], ["purify"])
		else:
			_add(id, status[0], status[1], status[2], interactions.get(id, []))
	_add("damage_strength", "伤害", "每份药液中，1% 伤害相当于 1 点基础伤害。带燃烧的飞弹在伤害浓度达到 50% 时会爆炸。", "mod_double_dmg", ["concentration", "burning"])
	_add("shock", "电击", "使目标麻痹，短时间内无法行动。", "buff_paralyze", ["paralyze"])
	_add("extension", "延展", "扩大药液的作用范围，延长驻留时间。与收缩相互抵消。", "extension_juice", ["contraction"])
	_add("contraction", "收缩", "缩小药液的作用范围，缩短驻留时间。与延展相互抵消。", "sling_pouch", ["extension"])
	_add("homing", "追踪", "飞弹会转向附近的敌人。浓度越高，转弯越快。", "mod_homing", ["concentration"])
	_add("gust", "疾风", "把目标推开。推力够大时，目标撞墙还会受伤。", "mod_heavy_hit")
	_add("purify", "净化", "按比例削弱目标身上的所有状态，包括增益和还没生效的恢复量。", "mat_purification_leaf", ["recovery"])
	_add("concentration", "浓度", "每份药液中某种性质的含量。各项单独计算，总和可以超过 100%。", "mod_concentrate", ["flow", "power"])
	_add("flow", "流量", "每发实际生效的药液份数。流量翻倍时，药效总量翻倍，浓度不变。", "mod_high_flow", ["concentration"])
	_add("power", "效力", "改变伤害、恢复量和施加的状态强度。提高效力不改变浓度，不能用来触发爆炸。", "mod_ambush", ["concentration"])
	_add("pierce", "穿透", "每多 1 次穿透，飞弹就能多击中 1 个目标。每次命中都能触发内封效果。", "mod_pierce", ["payload"])
	_add("payload", "内封", "把另一路药液装进主弹。封装腔决定何时释放这份药液。", "coupler_dual", ["pierce"], ["封装腔"])
	_add("split", "分流", "让药液走多条支路。接到不同出口时，会同时平行发射。", "pipe_tee", ["merge", "flow"])
	_add("merge", "合流", "两路从同一出口发射时，单束流量增加、效力提高 35%、穿透多 1 次。", "pipe_cross", ["flow", "power", "pierce"], ["合流聚能", "集束", "汇流"])
	_add("contact", "接触性质", "药液接触目标时生效的性质，如伤害、燃烧和护甲。延展、收缩和追踪不计入。", "bubble_water", ["extension", "contraction", "homing"])
	_add("mix", "自由混合", "一起研磨时，优先匹配多种原料的配方。产出的药液会混合，份数多的对浓度影响更大。", "stone_mortar", ["concentration"])
	_add("refine", "精炼", "在炼药台把已有药液和固体原料按配方制成新药液。", "alchemy_workbench", ["mix", "distill"])
	_add("distill", "蒸馏", "消耗纯跃迁燃料，让药液变少、浓度升高。除伤害和恢复外，浓度最高为 100%。", "distiller", ["concentration", "damage_strength", "recovery"])
	# Do not mistake ordinary verbs, resource names or received damage for properties.
	for phrase in ["恢复耐久", "恢复体力", "恢复正常", "恢复默认", "恢复至", "恢复到",
		"直接伤害", "直击伤害", "撞击伤害", "物理伤害", "基础伤害", "受到的伤害", "受到伤害", "造成伤害", "所受伤害", "额外伤害", "上次伤害", "持续伤害", "免疫伤害",
		"延展叶", "延展灌木", "净化草", "重力矿石", "重力石", "追踪目标",
		"恢复自身", "恢复自动", "恢复质量", "待恢复量", "恢复速度", "恢复时间"]:
		_words[phrase] = ""
	var words := _words.keys()
	words.sort_custom(func(a: String, b: String): return a.length() > b.length())
	_matcher = RegEx.create_from_string("\\Q" + "\\E|\\Q".join(words) + "\\E")

static func all() -> Dictionary:
	_init_terms()
	return _terms

static func lookup(id: String) -> Dictionary:
	_init_terms()
	if id in ["heal", "heal_fraction"]:
		id = "recovery"
	return _terms.get(id, {})

static func ink(term: Dictionary) -> Color:
	# Lift dark meter colours on slate, keeping each channel's original hue.
	var color: Color = term.color
	return color.lerp(Color.WHITE, clampf(0.64 - color.get_luminance(), 0.0, 0.54))

# The input is always plain text, including player-provided names and [内置].
static func highlight(source: String, ids: Array, paper := false) -> String:
	_init_terms()
	var result := ""
	var start := 0
	for hit in _matcher.search_all(source):
		var word := hit.get_string()
		var id: String = _words[word]
		if id.is_empty():
			continue
		if id not in ids:
			ids.append(id)
		var term: Dictionary = _terms[id]
		var color := ink(term)
		var style := "color"
		if paper:
			style = "bgcolor"
			color = term.color if term.color == GOLD else Color(term.color).lerp(Color.WHITE, 0.56)
		result += source.substr(start, hit.get_start() - start).replace("[", "[lb]")
		result += "[%s=#%s]%s[/%s]" % [style, color.to_html(false), word, style]
		start = hit.get_end()
	return result + source.substr(start).replace("[", "[lb]")
