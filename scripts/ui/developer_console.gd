extends CanvasLayer
const DayNightControllerScript = preload("res://scripts/core/day_night_controller.gd")
const _WandModuleCatalog := preload("res://scripts/systems/wand_module_catalog.gd")

const DebugSpawn := preload("res://scripts/world/debug_spawn.gd")
const SPAWN_RESOURCES := DebugSpawn.SPAWN_RESOURCES
const SPAWN_TYPES := DebugSpawn.SPAWN_TYPES

const LANDMARKS := {
	"ore": "金属矿带",
	"thicket": "魔法荆棘丛",
	"pond": "水池",
	"spring": "药液泉眼",
	"ruin": "古代庭院",
	"small_ruin": "小型遗迹",
	"tent": "旧帐篷",
	"old_tent": "旧帐篷",
	"tent_gold": "金箱帐篷",
	"tent_distiller": "蒸馏器帐篷",
	"tent_altar": "微型祭坛帐篷",
	"old_backpack": "挂有旧背包的树",
	"trap_pit": "失控机关坑",
	"portal": "传送门遗迹",
}
const LANDMARK_GROUPS := {
	"ruin": "ancient_courtyard",
	"small_ruin": "small_ruin_poi",
	"tent": "old_tents",
	"old_tent": "old_tents",
	"tent_gold": "gold_tents",
	"tent_distiller": "distiller_tents",
	"tent_altar": "altar_tents",
	"old_backpack": "backpack_trees",
	"trap_pit": "trap_pit_poi",
	"portal": "portal_ruins",
}
const RESOURCE_ALIASES := DebugSpawn.RESOURCE_ALIASES
const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")
# The console stays a dark slate strip so it reads as a terminal over paper and world alike.
const CONSOLE_BG := _UIPanelStyle.SLATE
const CONSOLE_WELL := Color("#2c3540")
const TARGET_EXAMPLES := "ore（矿带）、metal（金属矿）、crystal（晶簇）、thorns（可采荆棘）、thicket（荆棘丛）、pond（水池）、spring（药液泉眼）、ruin（大遗迹）、small_ruin（小型遗迹）、tent（旧帐篷）、trap_pit（失控机关坑）、portal（传送门）或物品 ID"

var game: GameRoot
var _output: RichTextLabel
var _entry: LineEdit
var _previous_focus: Control
var _history := PackedStringArray()
var _history_index := 0
var _history_draft := ""
var _choices := PackedStringArray()
var _choice := 0
var _last_completion := ""
var _completion_caret := -1

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 100
	var backdrop := ColorRect.new()
	backdrop.color = Color(_UIPanelStyle.SLATE.darkened(0.5), 0.48)
	add_child(backdrop)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_UIPanelStyle.apply_pixel_theme_overrides(backdrop)

	var panel := PanelContainer.new()
	_UIPanelStyle.apply_chamfer_panel(panel, 3, 2, CONSOLE_BG, CONSOLE_BG, 14, 12)
	backdrop.add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	panel.offset_left = 16
	panel.offset_right = -16
	panel.offset_top = 16
	panel.offset_bottom = 304

	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 8)
	panel.add_child(layout)
	var title := Label.new()
	title.text = "开发者控制台    ` / Esc 关闭"
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", _UIPanelStyle.TIP_SOFT)
	layout.add_child(title)
	_output = RichTextLabel.new()
	_output.add_theme_font_size_override("normal_font_size", 18)
	_output.add_theme_color_override("default_color", _UIPanelStyle.TIP_TEXT)
	_output.add_theme_color_override("selection_color", Color(_UIPanelStyle.MINT, 0.4))
	var scroll := _output.get_v_scroll_bar()
	scroll.add_theme_stylebox_override("scroll", _UIPanelStyle.make_chamfer_panel(1, 1, CONSOLE_WELL, CONSOLE_WELL, 3, 3))
	scroll.add_theme_stylebox_override("grabber", _UIPanelStyle.make_chamfer_panel(1, 1, _UIPanelStyle.SLATE_SOFT, _UIPanelStyle.SLATE_SOFT, 3, 3))
	for key in ["grabber_highlight", "grabber_pressed"]:
		scroll.add_theme_stylebox_override(key, _UIPanelStyle.make_chamfer_panel(1, 1, _UIPanelStyle.TIP_SOFT, _UIPanelStyle.TIP_SOFT, 3, 3))
	_output.focus_mode = Control.FOCUS_NONE
	_output.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_output.scroll_following = true
	layout.add_child(_output)
	_entry = LineEdit.new()
	_entry.add_theme_font_size_override("font_size", 18)
	_entry.add_theme_stylebox_override("normal", _UIPanelStyle.well_box(10, 6, CONSOLE_WELL))
	_entry.add_theme_stylebox_override("focus", _UIPanelStyle.make_chamfer_panel(2, 2, Color.TRANSPARENT, _UIPanelStyle.MINT, 0, 0))
	_entry.add_theme_color_override("font_color", _UIPanelStyle.TIP_TEXT)
	_entry.add_theme_color_override("font_placeholder_color", _UIPanelStyle.SLATE_LIGHT)
	_entry.add_theme_color_override("caret_color", _UIPanelStyle.MINT)
	_entry.add_theme_color_override("selection_color", Color(_UIPanelStyle.MINT, 0.4))
	_entry.add_theme_color_override("font_selected_color", _UIPanelStyle.TIP_TEXT)
	_entry.keep_editing_on_text_submit = true
	_entry.placeholder_text = "输入命令，Tab 补全，Enter 执行，↑ / ↓ 调取历史"
	_entry.text_changed.connect(func(_value: String): _choices.clear())
	_entry.text_submitted.connect(_submit)
	layout.add_child(_entry)
	_print("输入 help 查看命令。")
	hide()

func _input(event: InputEvent) -> void:
	if not event is InputEventKey:
		return
	var key := event as InputEventKey
	if key.keycode == KEY_QUOTELEFT or key.physical_keycode == KEY_QUOTELEFT:
		if key.pressed and not key.echo:
			if visible:
				close()
			elif not game.is_generating_world:
				_open()
		get_viewport().set_input_as_handled()
	elif visible and _entry.has_focus() and key.keycode in [KEY_UP, KEY_DOWN] and not _entry.has_ime_text():
		if key.pressed:
			_recall_history(-1 if key.keycode == KEY_UP else 1)
		get_viewport().set_input_as_handled()
	elif visible and key.keycode == KEY_TAB and _entry.has_focus():
		if key.pressed and not key.echo and not _entry.has_ime_text():
			_complete(-1 if key.shift_pressed else 1)
		get_viewport().set_input_as_handled()
	elif visible and key.keycode == KEY_ESCAPE:
		if key.pressed and not key.echo:
			close()
		get_viewport().set_input_as_handled()
	elif visible and (key.is_action("ui_focus_next") or key.is_action("ui_focus_prev")):
		get_viewport().set_input_as_handled()

func _complete(direction: int) -> void:
	var line := _entry.text
	var caret := _entry.caret_column
	var start := caret
	var end := caret
	while start > 0 and line[start - 1] not in [" ", "\t"]:
		start -= 1
	while end < line.length() and line[end] not in [" ", "\t"]:
		end += 1
	if line != _last_completion or caret != _completion_caret or _choices.is_empty():
		var args := line.left(start).replace("\t", " ").split(" ", false)
		var prefix := line.substr(start, caret - start).to_lower()
		_choices.clear()
		for candidate in _completion_candidates(args):
			if candidate.begins_with(prefix):
				_choices.append(candidate)
		if _choices.is_empty():
			return
		_choices.sort()
		_choice = 0 if direction > 0 else _choices.size() - 1
	else:
		_choice = posmod(_choice + direction, _choices.size())
	var word := _choices[_choice]
	_entry.text = line.left(start) + word + line.substr(end)
	_entry.caret_column = start + word.length()
	_last_completion = _entry.text
	_completion_caret = _entry.caret_column

func _completion_candidates(args: PackedStringArray) -> PackedStringArray:
	if args.is_empty():
		return PackedStringArray(["help", "items", "give", "drop", "spawn", "circle", "time", "locate", "tp", "teleport", "warp", "layer", "goto_layer", "reveal", "lab", "test_props", "test_modules", "clear", "list", "/list", "recipes", "/recipes"])
	var options := PackedStringArray()
	var command := args[0].to_lower()
	if args.size() == 1:
		match command:
			"lab":
				return PackedStringArray(["exit"])
			"give", "drop", "items":
				return PackedStringArray(ItemDatabase.get_all_item_ids())
			"locate", "tp", "teleport":
				options.append_array(PackedStringArray(LANDMARKS.keys()))
				options.append_array(PackedStringArray(RESOURCE_ALIASES.keys()))
				for item_id in ItemDatabase.get_all_item_ids():
					if not LANDMARKS.has(item_id):
						options.append(item_id)
			"spawn":
				return _spawn_candidates()
			"circle":
				return PackedStringArray(["auto"])
			"time":
				return PackedStringArray(["get", "set", "speed", "scale", "add", "pause", "resume"])
			"warp", "layer", "goto_layer":
				return PackedStringArray(["1", "2"])
			"test_modules":
				return PackedStringArray(["craftable", "common", "uncommon", "rare", "all"])
			"list", "/list":
				options.append("recipes")
	elif args.size() == 2 and command == "spawn" and DebugSpawn.is_target(args[1].to_lower()):
		return PackedStringArray(["1", "3", "5", "10", "20", "32", str(DebugSpawn.MAX_TARGETS)])
	elif args.size() == 2 and command == "time":
		match args[1].to_lower():
			"set":
				return PackedStringArray(["midnight", "predawn", "dawn", "morning", "noon", "afternoon", "golden", "dusk", "twilight", "night", "05:45", "12:00", "18:30", "00:00"])
			"speed", "scale":
				return PackedStringArray(["0", "1", "10", "60", "120"])
	if command in ["list", "/list", "recipes", "/recipes"] and (args.size() == 1 or (args.size() == 2 and args[1] == "recipes")):
		for recipe in ItemDatabase.get_all_recipes():
			options.append(recipe.id)
	return options

func _open() -> void:
	_previous_focus = get_viewport().gui_get_focus_owner()
	game.player.cancel_charge()
	game.player.stop_movement()
	game.player.input_locked_by_ui = true
	game.camera_rig.developer_console_open = true
	game.inventory_ui.cancel_active_drag()
	game.crafting_ui.set_console_input_blocked(true)
	show()
	_entry.grab_focus()

func close() -> void:
	_choices.clear()
	_entry.release_focus()
	game.camera_rig.developer_console_open = false
	game.crafting_ui.set_console_input_blocked(false)
	hide()
	if is_instance_valid(_previous_focus) and not _previous_focus.is_queued_for_deletion() and _previous_focus.is_visible_in_tree():
		_previous_focus.grab_focus()
	_previous_focus = null

func _print(line: String) -> void:
	_output.add_text(line + "\n")

func _recall_history(direction: int) -> void:
	_choices.clear()
	if _history.is_empty():
		return
	if _history_index == _history.size():
		_history_draft = _entry.text
	_history_index = clampi(_history_index + direction, 0, _history.size())
	_entry.text = _history_draft if _history_index == _history.size() else _history[_history_index]
	_entry.caret_column = _entry.text.length()

func _submit(line: String) -> void:
	_choices.clear()
	_history_index = _history.size()
	_history_draft = ""
	_entry.clear()
	var args := line.replace("\t", " ").split(" ", false)
	if args.is_empty():
		return
	var normalized := " ".join(args).to_lower()
	for index in range(_history.size() - 1, -1, -1):
		if " ".join(_history[index].replace("\t", " ").split(" ", false)).to_lower() == normalized:
			_history.remove_at(index)
			break
	if _history.size() >= 128:
		_history.remove_at(0)
	_history.append(line)
	_history_index = _history.size()
	_print("> " + line)
	var reply := execute(args)
	if not reply.is_empty():
		_print(reply)

func execute(args: PackedStringArray) -> String:
	if not OS.is_debug_build() or args.is_empty():
		return ""
	match args[0].to_lower():
		"lab":
			if args.size() == 1:
				return game.enter_developer_lab()
			if args.size() == 2 and args[1] == "exit" and game.developer_lab != null:
				game.enter_prep_lab()
				return "已返回准备房间。"
			return "用法  lab（进入） / lab exit（返回）"
		"help":
			return "\n".join([
				"lab — 从单人准备房间进入开发者实验室，L 开关面板，lab exit 返回",
				"/list recipes [关键词] — 查询全部配方，可按名称、ID、材料或层级筛选；/list 显示全部",
				"items [关键词] — 列出物品 ID，支持按 ID 或名称筛选",
				"give <物品ID> [数量] — 放入背包，受负重限制",
				"drop <物品ID> [数量] — 生成在附近地面",
				"spawn list [关键词] — 查询敌人、资源、设施与陷阱",
				"spawn <类型> [X Z] — 生成目标，省略坐标则放在附近",
				"spawn <敌人或木偶> [数量] [X Z] — 例如 spawn beetle 10，数量 1–%d" % DebugSpawn.MAX_TARGETS,
				"circle [半径|auto] — 查看毒圈、固定半径或恢复自动收缩",
				"time [get|set <时间>|speed <倍率>|add <小时>|pause|resume] — 查看或控制昼夜时间（支持 HH:MM、小数或 dawn/noon/dusk/night 等预设）",
				"locate <目标> — 查看最近目标的坐标和距离",
				"tp <目标> — 传送到最近目标附近的安全地面",
				"目标可用 " + TARGET_EXAMPLES,
				"warp <层级> [种子] — 无视所有条件强制跃迁到指定层级（别名 layer、goto_layer）",
				"reveal — 一次揭开当前世界的全图迷雾",
				"test_props — 发放全部 7 种测试炼金药液及 1 瓶伤害+追踪混合药瓶",
				"test_modules [craftable|common|uncommon|rare|all] — 发放引液杖功能构件（默认 common；支持按稀有度筛选或 all 发放全部）",
				"clear — 清空输出",
			])
		"/list", "list", "/recipes", "recipes":
			var first := 2 if args.size() > 1 and args[1].to_lower() == "recipes" else 1
			return _list_recipes(" ".join(args.slice(first)))
		"items":
			return _list_items(" ".join(args.slice(1)))
		"give", "drop":
			return _item_command(args)
		"spawn":
			return _spawn_command(args)
		"circle":
			return _circle_command(args)
		"time":
			return _time_command(args)
		"locate", "tp", "teleport":
			return _locate_command(args)
		"warp", "layer", "goto_layer":
			return _warp_command(args)
		"reveal":
			if args.size() != 1:
				return "用法  reveal"
			return "当前世界的地图已全部揭开。按 M 查看。" if game.exploration_map.reveal_all_for_debug() else "当前地图还没有加载完成。"
		"test_props":
			return _test_props_command()
		"test_modules":
			return _test_modules_command(args)
		"clear":
			_output.clear()
			return ""
		_:
			return "未知命令。输入 help 查看命令。"

func _list_items(filter: String) -> String:
	var matches := PackedStringArray()
	for id in ItemDatabase.get_all_item_ids():
		var label := "%s  %s" % [id, ItemDatabase.get_item(id).display_name]
		if label.containsn(filter) or filter.is_empty():
			matches.append(label)
	return "没有匹配的物品。" if matches.is_empty() else "\n".join(matches)

func _list_recipes(filter: String) -> String:
	var matches := PackedStringArray()
	for recipe in ItemDatabase.get_all_recipes():
		var ingredients := PackedStringArray()
		var item_ids := PackedStringArray([recipe.output_id])
		for part in ItemDatabase.recipe_inputs(recipe):
			item_ids.append(part.item_id)
			ingredients.append("%s×%s" % [ItemDatabase.get_item(part.item_id).display_name, part.count])
		if recipe.has("core_fuel_cost"):
			ingredients.append("核心燃料×%s" % recipe.core_fuel_cost)
		var row := "%s  %s · 第%d层%s · %s · %s → %s×%s" % [
			recipe.id, recipe.name, recipe.layer, "普通" if recipe.grade == "normal" else "高级",
			"已学会" if RecipeUnlockManager.is_unlocked(recipe.id) else "未学会", " + ".join(ingredients),
			ItemDatabase.get_item(recipe.output_id).display_name, recipe.get("output_count", recipe.get("output_units", 1))]
		if filter.is_empty() or row.containsn(filter) or " ".join(item_ids).containsn(filter):
			matches.append(row)
	return "没有匹配的配方。" if matches.is_empty() else "共 %d 条配方\n%s" % [matches.size(), "\n".join(matches)]

func _item_command(args: PackedStringArray) -> String:
	if args.size() < 2 or args.size() > 3:
		return "用法  %s <物品ID> [数量]" % args[0]
	var item_id := args[1].to_lower()
	var def := ItemDatabase.get_item(item_id)
	if def == null:
		return "未知物品 ID。输入 items 搜索。"
	var count := 1
	if args.size() == 3:
		if not args[2].is_valid_int() or int(args[2]) < 1 or int(args[2]) > 1000:
			return "数量必须是 1 至 1000 的整数。"
		count = int(args[2])
	var give := args[0].to_lower() == "give"
	if item_id == "old_electronic_record":
		if not multiplayer.is_server():
			return "联机时由房主分配记录。"
		var provided := 0
		var rng := RandomNumberGenerator.new()
		for i in count:
			if give and game.inventory.get_free_carry_mass() < def.mass_kg:
				break
			var record := game.world_controller.draw_tent_record(rng)
			if record == null:
				break
			if not give or not game.inventory.add_instance(record):
				game.interaction_controller.spawn_physical_item(record, game.player.global_position)
			provided += 1
		return "已分配旧电子记录 %d / %d（受本层剩余帐篷数和负重限制）。" % [provided, count]
	if give:
		if not def.can_pick_up:
			return "%s 只能放在地面，可用 drop %s 生成。" % [def.display_name, item_id]
		if def.requires_container:
			var bottled := _provide_bottled_liquid(def, count, true, Vector3.ZERO)
			return "背包已加入瓶装%s %d / %d 份（受负重限制）。" % [def.display_name, bottled, count]
		var added := game.inventory.add_item(item_id, count)
		return "背包已加入 %s × %d / %d（受负重限制）。" % [item_id, added, count]
	var point := _default_spawn_point()
	if not game.world_controller.contains_point(point):
		return "附近的生成位置超出地图范围。"
	var origin := Vector3(point.x, 0, point.y)
	origin.y = game.world_controller.get_ground_height_at(origin)
	if def.requires_container:
		var bottled := _provide_bottled_liquid(def, count, false, origin)
		return "已生成瓶装%s %d / %d 份。" % [def.display_name, bottled, count]
	var item := game.interaction_controller.spawn_physical_item(ItemInstance.new(item_id, count), origin)
	return "已生成 %s × %d。" % [item_id, count] if item != null else "无法生成物品。"

func _provide_bottled_liquid(liquid: ItemDefinition, count: int, give: bool, origin: Vector3) -> int:
	var vessel_def := ItemDatabase.get_item("glass_vial")
	var provided := 0
	while provided < count:
		var portion := mini(count - provided, floori(vessel_def.container_capacity))
		if give and liquid.mass_kg > 0.0:
			var available_mass := game.inventory.get_free_carry_mass() - vessel_def.mass_kg
			portion = mini(portion, floori((available_mass + 0.0001) / liquid.mass_kg))
		if portion <= 0:
			break
		var vessel := ItemInstance.new(vessel_def.id, 1, 100.0, {liquid.id: float(portion)})
		if give:
			if not game.inventory.add_instance(vessel):
				break
		elif game.interaction_controller.spawn_physical_item(vessel, origin) == null:
			break
		provided += portion
	return provided

func _test_props_command() -> String:
	var vessel_def := ItemDatabase.get_item("glass_vial")
	if vessel_def == null:
		return "未找到晶石药瓶定义。"
	var cap := float(vessel_def.container_capacity)
	var recipes: Array[Dictionary] = [
		{"test_liquid_gust": cap},
		{"test_liquid_brittle": cap},
		{"test_liquid_armor": cap},
		{"test_liquid_blind": cap},
		{"test_liquid_gravity": cap},
		{"test_liquid_homing": cap},
		{"test_liquid_shock": cap},
		{"magic_glycerin": cap * 0.5, "test_liquid_homing": cap * 0.5},
	]
	var in_bag := 0
	var dropped := 0
	var base_point := _default_spawn_point()
	for i in recipes.size():
		var vessel := ItemInstance.new(vessel_def.id, 1, 100.0, recipes[i])
		if game.inventory.add_instance(vessel):
			in_bag += 1
		else:
			var angle := float(i) * TAU / float(recipes.size())
			var pos := Vector3(base_point.x + cos(angle) * 0.9, 0.0, base_point.y + sin(angle) * 0.9)
			pos.y = game.world_controller.get_ground_height_at(pos)
			if game.interaction_controller.spawn_physical_item(vessel, pos) != null:
				dropped += 1
	return "已发放测试药瓶：背包 %d 瓶，地面 %d 瓶（共 7 种测试液 + 1 瓶伤害追踪混合液）。" % [in_bag, dropped]

func _test_modules_command(args: PackedStringArray) -> String:
	if args.size() > 2:
		return "用法  test_modules [craftable|common|uncommon|rare|all]"
	var filter := "common" if args.size() == 1 else args[1].to_lower()
	var valid_filters := ["craftable", "common", "uncommon", "rare", "all"]
	if not (filter in valid_filters):
		return "用法  test_modules [craftable|common|uncommon|rare|all]"

	var module_ids: Array[String] = _WandModuleCatalog.get_all_module_ids_by_rarity(filter)

	var in_bag := 0
	var dropped := 0
	var base_point := _default_spawn_point()
	var per_ring := 16
	for i in module_ids.size():
		var module_id := module_ids[i]
		if ItemDatabase.get_item(module_id) == null:
			continue
		var inst := ItemInstance.new(module_id, 1)
		if game.inventory.add_instance(inst):
			in_bag += 1
		else:
			var ring := i / per_ring
			var ring_count := mini(module_ids.size() - ring * per_ring, per_ring)
			var angle := float(i % per_ring) * TAU / float(maxi(ring_count, 1)) + float(ring) * 0.2
			var radius := 0.9 + float(ring) * 0.55
			var pos := Vector3(base_point.x + cos(angle) * radius, 0.0, base_point.y + sin(angle) * radius)
			pos.y = game.world_controller.get_ground_height_at(pos)
			if game.interaction_controller.spawn_physical_item(inst, pos) != null:
				dropped += 1

	var filter_label := "全部" if filter == "all" else String(_WandModuleCatalog.RARITY_LABELS.get(filter, filter))
	return "已发放引液杖构件（%s，共 %d 件）：背包 %d 件，地面 %d 件。" % [filter_label, module_ids.size(), in_bag, dropped]

func _spawn_candidates() -> PackedStringArray:
	var choices := PackedStringArray(["list"])
	choices.append_array(PackedStringArray(SPAWN_TYPES.keys()))
	choices.append_array(PackedStringArray(SPAWN_RESOURCES))
	choices.append_array(PackedStringArray(RESOURCE_ALIASES.keys()))
	choices.sort()
	return choices

func _list_spawn_types(filter: String) -> String:
	var matches := PackedStringArray()
	for kind in _spawn_candidates():
		if kind == "list":
			continue
		var item_id: String = RESOURCE_ALIASES.get(kind, kind)
		var label: String = SPAWN_TYPES.get(kind, "")
		if label.is_empty():
			label = ResourceNode.DEPOSITS.get(item_id, {}).get("name", ItemDatabase.get_item(item_id).display_name)
		var row := "%s  %s" % [kind, label]
		if filter.is_empty() or row.containsn(filter):
			matches.append(row)
	return "没有匹配的生成类型。" if matches.is_empty() else "\n".join(matches)

func _spawn_command(args: PackedStringArray) -> String:
	if args.size() == 1 or args[1].to_lower() == "list":
		return _list_spawn_types(" ".join(args.slice(2)))
	var kind := args[1].to_lower()
	var target := DebugSpawn.is_target(kind)
	var has_count := target and args.size() in [3, 5]
	if not has_count and args.size() not in [2, 4]:
		return "用法  spawn <类型> [X Z]，敌人或木偶可用 spawn <类型> [数量] [X Z]。"
	var count := 1
	if has_count:
		if not args[2].is_valid_int() or int(args[2]) < 1 or int(args[2]) > DebugSpawn.MAX_TARGETS:
			return "数量必须是 1 至 %d 的整数。" % DebugSpawn.MAX_TARGETS
		count = int(args[2])
	var has_coords := args.size() >= 4
	var point := Vector2.INF
	if has_coords:
		if not args[-2].is_valid_float() or not args[-1].is_valid_float():
			return "X 和 Z 必须是数字。"
		point = Vector2(float(args[-2]), float(args[-1]))
		if not point.is_finite():
			return "生成位置超出地图范围。"
	var item_id: String = RESOURCE_ALIASES.get(kind, kind)
	if not SPAWN_TYPES.has(kind) and not item_id in SPAWN_RESOURCES:
		return "未知类型。输入 spawn list 查看类型。"
	var session := game.get_node_or_null("CoopSession")
	if session != null and session.active() and not session.multiplayer.is_server():
		return "联机时由房主执行生成命令。"
	if target:
		var total := DebugSpawn.spawn_targets(game, kind, count, point)
		if total == 0:
			return "生成位置超出地图范围或空间不足。"
		var where := "（X %.1f，Z %.1f）" % [point.x, point.y] if has_coords else ""
		var amount := " ×%d" % total if count > 1 else ""
		return "已生成 %s%s%s。" % [kind, amount, where] + ("空间不足，未全部生成。" if total < count else "")
	if not has_coords:
		point = _default_spawn_point()
		if kind in ["tent", "old_tent"]:
			point.y += OldTent.CLEARANCE
	if not game.world_controller.contains_point(point):
		return "生成位置超出地图范围。"
	var position := Vector3(point.x, 0.0, point.y)
	position.y = game.world_controller.get_ground_height_at(position)
	var created: bool
	if session != null and session.active():
		created = session.get_node("Fixtures").spawn_debug(kind, position)
	else:
		created = DebugSpawn.create(game, kind, position)
	if not created:
		return "无法生成 %s。" % kind
	return "已生成 %s（X %.1f，Z %.1f）。" % [kind, point.x, point.y]

func _default_spawn_point() -> Vector2:
	var position := game.player.global_position
	return Vector2(position.x, position.z + 4.0)

func _circle_command(args: PackedStringArray) -> String:
	var circle := game.collapse_controller
	if args.size() > 2:
		return "用法  circle [半径|auto]"
	if args.size() == 2:
		if args[1].to_lower() == "auto":
			circle.clear_debug_radius()
			return "毒圈已恢复自动收缩。"
		if not args[1].is_valid_float() or not circle.set_debug_radius(float(args[1])):
			return "半径必须为 0 至 %.1f 米。" % circle.r0
		return "毒圈半径已固定为 %.1f 米。" % circle.current_radius
	var mode := "固定" if circle.has_debug_radius() else ("收缩中" if circle.is_collapsing else "等待收缩")
	return "毒圈半径 %.1f 米，圆心（X %.1f，Z %.1f），%s。" % [
		circle.current_radius, circle.center.x, circle.center.z, mode,
	]

func _format_time_scale(scale: float) -> String:
	if is_equal_approx(scale, roundf(scale)):
		return str(roundi(scale))
	return String.num(scale, 2).rstrip("0").rstrip(".")

func _time_command(args: PackedStringArray) -> String:
	if game == null or game.day_night_controller == null:
		return "昼夜控制器未就绪。"
	var dnc := game.day_night_controller
	if args.size() == 1 or (args.size() == 2 and args[1].to_lower() == "get"):
		var state_label := "已暂停" if dnc.paused else ("已静止" if dnc.time_scale <= 0.0 else "运行中")
		return "当前时间 %s（%s），流速 %sx，%s。" % [
			dnc.format_clock(), dnc.get_phase_name(), _format_time_scale(dnc.time_scale), state_label,
		]
	var session := game.get_node_or_null("CoopSession")
	if session != null and session.is_client():
		return "联机时由房主调整昼夜时间。"
	var sub := args[1].to_lower()
	match sub:
		"set":
			if args.size() != 3:
				return "用法  time set <小时|HH:MM|预设>"
			var parsed := dnc.parse_time_spec(args[2])
			if parsed < 0.0:
				return "无效时间“%s”。支持 0~24 小数、HH:MM 或预设（dawn/morning/noon/afternoon/golden/dusk/twilight/night/midnight 及对应中文）。" % args[2]
			dnc.set_time_hours(parsed)
			return "时间已设为 %s（%s）。" % [dnc.format_clock(), dnc.get_phase_name()]
		"speed", "scale":
			if args.size() != 3 or not args[2].is_valid_float():
				return "用法  time %s <倍率(0~600)>" % sub
			var val := float(args[2])
			if not is_finite(val) or val < DayNightControllerScript.MIN_TIME_SCALE or val > DayNightControllerScript.MAX_TIME_SCALE:
				return "倍率必须为 %.0f 至 %.0f 之间的数字。" % [DayNightControllerScript.MIN_TIME_SCALE, DayNightControllerScript.MAX_TIME_SCALE]
			dnc.set_time_scale(val)
			if dnc.time_scale <= 0.0:
				return "昼夜流速已设为 0x（已静止）。"
			var scale_str := _format_time_scale(dnc.time_scale)
			return "昼夜流速已设为 %sx（1 真实分钟 = %s 游戏小时）。" % [scale_str, scale_str]
		"add":
			if args.size() != 3 or not args[2].is_valid_float():
				return "用法  time add <小时数>"
			var delta_h := float(args[2])
			if not is_finite(delta_h):
				return "小时数必须是有效数字。"
			dnc.add_time_hours(delta_h)
			return "时间已推移 %+.2f 小时，当前 %s（%s）。" % [delta_h, dnc.format_clock(), dnc.get_phase_name()]
		"pause":
			if args.size() != 2:
				return "用法  time pause"
			dnc.set_paused(true)
			return "昼夜循环已暂停（%s %s）。" % [dnc.format_clock(), dnc.get_phase_name()]
		"resume":
			if args.size() != 2:
				return "用法  time resume"
			dnc.set_paused(false)
			return "昼夜循环已恢复（%s %s）。" % [dnc.format_clock(), dnc.get_phase_name()]
		_:
			return "用法  time [get|set <小时|HH:MM|预设>|speed <倍率>|add <小时数>|pause|resume]"

func _locate_command(args: PackedStringArray) -> String:
	if args.size() != 2:
		return "用法  %s <目标>。可用目标为 %s。" % [args[0], TARGET_EXAMPLES]
	var kind := args[1].to_lower()
	var resource_id: String = RESOURCE_ALIASES.get(kind, kind)
	var label: String = LANDMARKS.get(kind, "")
	var candidates := PackedVector2Array()
	if LANDMARK_GROUPS.has(kind):
		for node: Node3D in get_tree().get_nodes_in_group(LANDMARK_GROUPS[kind]):
			if kind == "old_backpack" and node.hanging_backpack == null:
				continue
			if game.world_container.is_ancestor_of(node) and not node.is_queued_for_deletion():
				candidates.append(Vector2(node.global_position.x, node.global_position.z))
	elif LANDMARKS.has(kind):
		candidates = game.world_controller.get_debug_landmarks(kind)
	else:
		var definition := ItemDatabase.get_item(resource_id)
		if definition == null:
			return "未知目标。可用目标为 %s。" % TARGET_EXAMPLES
		label = "魔法荆棘" if resource_id == "mat_fiber" else definition.display_name
		for node: ResourceNode in get_tree().get_nodes_in_group("resource_nodes"):
			if node.item_id == resource_id and node.is_harvestable() and not node.is_queued_for_deletion() and game.world_container.is_ancestor_of(node):
				candidates.append(Vector2(node.global_position.x, node.global_position.z))

	var origin := Vector2(game.player.global_position.x, game.player.global_position.z)
	var nearest := Vector2.INF
	var nearest_distance := INF
	for point in candidates:
		var distance := origin.distance_squared_to(point)
		if distance < nearest_distance:
			nearest = point
			nearest_distance = distance
	if not nearest.is_finite():
		return "当前世界找不到可用的%s。" % label
	var result := "最近的%s在 X %.1f，Z %.1f，距离 %.1f 米。" % [label, nearest.x, nearest.y, sqrt(nearest_distance)]
	if args[0].to_lower() == "locate":
		return result
	if game.slime_stats.is_dead or game.is_generating_world or game.warp_controller.is_warping:
		return result + " 当前状态无法传送。"
	var landing := game.find_safe_landing(nearest, origin)
	if not landing.is_finite():
		return result + " 附近没有找到安全落点。"
	game.interaction_controller.clear_active()
	game.player.reset_position(landing)
	return result + " 已传送到 X %.1f，Z %.1f。" % [landing.x, landing.z]

func _warp_command(args: PackedStringArray) -> String:
	if args.size() < 2 or args.size() > 3:
		return "用法  %s <层级(>=1)> [种子]" % args[0]
	if not args[1].is_valid_int() or int(args[1]) < 1:
		return "层级必须是大于等于 1 的整数。"
	var target_layer := int(args[1])
	var custom_seed := 0
	if args.size() == 3:
		if not args[2].is_valid_int() or int(args[2]) <= 0:
			return "种子必须是正整数。"
		custom_seed = int(args[2])
	if game == null or game.world_controller == null:
		return "世界控制器未就绪。"
	if game.is_generating_world:
		return "当前正在生成世界，请稍后再试。"
	var session := game.get_node_or_null("CoopSession")
	if session != null and session.has_method("active") and session.call("active") and session.has_method("is_client") and session.call("is_client"):
		return "联机时由房主执行跃迁命令。"

	var seed_val := custom_seed if custom_seed > 0 else game.world_controller.pick_random_seed()
	var world_def: WorldDefinition = game.build_world_definition_for_layer(target_layer, seed_val)
	game.warp_to_layer_async(target_layer, seed_val, true)
	return "正在前往第 %d 层：%s（%s，种子 #%d）..." % [target_layer, world_def.display_name, world_def.id, seed_val]
