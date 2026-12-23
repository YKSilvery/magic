extends SceneTree

const _WandModuleCatalog := preload("res://scripts/systems/wand_module_catalog.gd")
const _PixelIcons := preload("res://scripts/ui/pixel_icons.gd")
const _WandAssemblyUI := preload("res://scripts/ui/wand_assembly_ui.gd")
const _DeveloperConsole := preload("res://scripts/ui/developer_console.gd")
const _SaveManager := preload("res://scripts/persistence/save_manager.gd")

const STARTER_IDS: Array[String] = [
	"pipe_straight",
	"pipe_elbow",
	"pipe_tee",
	"nozzle_lob",
	"nozzle_spray",
	"nozzle_jet",
	"nozzle_nova",
	"nozzle_orb",
]

var _failures: int = 0
var _checks: int = 0


func _check(cond: bool, label: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		printerr("FAIL: ", label)


func _approx(a: float, b: float, eps: float = 0.001) -> bool:
	return absf(a - b) <= eps


func _all_module_ids() -> Array[String]:
	var ids: Array[String] = []
	ids.append_array(STARTER_IDS)
	ids.append_array(_WandModuleCatalog.get_module_ids_by_rarity("all"))
	return ids


func _make_bottle(liquid_id: String, units: float = 10.0) -> ItemInstance:
	var bottle := ItemInstance.new("glass_vial", 1, 100.0)
	bottle.contents[liquid_id] = units
	return bottle


func _clear_unlocked(wand: ItemInstance) -> void:
	var asm := WandAssembly.ensure_assembly(wand)
	var kept: Array = []
	for m in asm.get("modules", []):
		if m is Dictionary and bool(m.get("locked", false)):
			kept.append(m)
	asm["modules"] = kept


func _initialize() -> void:
	ItemDatabase.ensure_init()
	_run_all.call_deferred()


func _run_all() -> void:
	_test_item_database_and_recipes()
	_test_pixel_icons_all_modules()
	_test_save_roundtrip_modules_and_complex_wand()
	await _test_wand_assembly_ui_audit()
	_test_developer_console_test_modules()

	print("test_wand_ui_and_save_audit: checks=%d failures=%d" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


# =============================================================================
# 1. ItemDatabase & Recipe Integrity
# =============================================================================
func _test_item_database_and_recipes() -> void:
	var all_ids := _all_module_ids()
	_check(all_ids.size() == _WandModuleCatalog.get_all_module_specs().size(), "wand module count matches catalog (got %d)" % all_ids.size())

	# Check uniqueness of all module IDs
	var seen_mod := {}
	for id in all_ids:
		_check(not seen_mod.has(id), "no duplicate module id: %s" % id)
		seen_mod[id] = true

	# Check every item in ItemDatabase
	var all_item_ids := ItemDatabase.get_all_item_ids()
	var seen_items := {}
	for iid in all_item_ids:
		_check(not seen_items.has(iid), "no duplicate item id in ItemDatabase: %s" % iid)
		seen_items[iid] = true
		var def := ItemDatabase.get_item(iid)
		_check(def != null, "ItemDatabase.get_item(%s) != null" % iid)
		if def != null:
			_check(not def.display_name.is_empty(), "item %s has display_name" % iid)
			_check(def.mass_kg >= 0.0, "item %s has non-negative mass_kg" % iid)

	# Check all wand modules specifically
	for id in all_ids:
		var def := ItemDatabase.get_item(id)
		_check(def != null, "module %s registered in ItemDatabase" % id)
		if def == null:
			continue
		_check(def.category == "wand_module" and def.is_wand_module(), "module %s is_wand_module()" % id)
		_check(not def.display_name.is_empty(), "module %s has display_name" % id)
		_check(not def.description.is_empty(), "module %s has description" % id)
		_check(def.mass_kg > 0.0, "module %s mass_kg > 0" % id)
		_check(def.max_stack >= 1, "module %s max_stack >= 1" % id)
		_check(def.color.a > 0.5, "module %s has opaque color" % id)

	# Check all recipes in ItemDatabase
	var recipes := ItemDatabase.get_all_recipes()
	var seen_recipes := {}
	for r in recipes:
		var rid := String(r.get("id", ""))
		_check(not rid.is_empty(), "recipe has non-empty id")
		_check(not seen_recipes.has(rid), "no duplicate recipe id: %s" % rid)
		seen_recipes[rid] = true
		var out_id := String(r.get("output_id", ""))
		_check(ItemDatabase.get_item(out_id) != null, "recipe %s output_id %s exists" % [rid, out_id])
		for part in ItemDatabase.recipe_inputs(r):
			var in_id := String(part.get("item_id", ""))
			_check(ItemDatabase.get_item(in_id) != null, "recipe %s input %s exists" % [rid, in_id])
			var cnt := float(part.get("count", part.get("units", 0)))
			_check(cnt > 0.0, "recipe %s input %s has positive count" % [rid, in_id])

	# Specifically verify craft_pipe_cross and craft_coupler_dual
	var r_cross := ItemDatabase.get_recipe("craft_pipe_cross")
	_check(not r_cross.is_empty(), "craft_pipe_cross recipe exists")
	_check(String(r_cross.get("output_id", "")) == "pipe_cross", "craft_pipe_cross outputs pipe_cross")
	_check(int(r_cross.get("output_count", 0)) == 1, "craft_pipe_cross outputs 1")
	_check(bool(r_cross.get("requires_workbench", false)), "craft_pipe_cross requires workbench")

	var r_dual := ItemDatabase.get_recipe("craft_coupler_dual")
	_check(not r_dual.is_empty(), "craft_coupler_dual recipe exists")
	_check(String(r_dual.get("output_id", "")) == "coupler_dual", "craft_coupler_dual outputs coupler_dual")
	_check(int(r_dual.get("output_count", 0)) == 1, "craft_coupler_dual outputs 1")
	_check(bool(r_dual.get("requires_workbench", false)), "craft_coupler_dual requires workbench")


# =============================================================================
# 2. PixelIcons Audit (all modules + cache collision check)
# =============================================================================
func _test_pixel_icons_all_modules() -> void:
	var all_ids := _all_module_ids()
	var catalog_specs := _WandModuleCatalog.get_module_specs()

	# Verify no cache collision with any other ItemDatabase item
	var pre_icons := {}
	for iid in ItemDatabase.get_all_item_ids():
		if not (iid in all_ids):
			pre_icons[iid] = _PixelIcons.get_icon(iid)

	for id in all_ids:
		var tex := _PixelIcons.get_icon(id)
		_check(tex != null, "PixelIcons.get_icon(%s) != null" % id)
		if tex == null:
			continue
		var img := tex.get_image()
		_check(img != null, "PixelIcons image for %s != null" % id)
		if img == null:
			continue
		if catalog_specs.has(id) or id.begins_with("nozzle_"):
			_check(img.get_width() == 16 and img.get_height() == 16,
				"procedural icon %s is 16x16 (got %dx%d)" % [id, img.get_width(), img.get_height()])
		else:
			_check(img.get_width() > 0 and img.get_width() == img.get_height(),
				"atlas icon %s is valid square texture (got %dx%d)" % [id, img.get_width(), img.get_height()])

		# Ensure texture has visible non-transparent pixels
		var non_empty := 0
		for y in range(img.get_height()):
			for x in range(img.get_width()):
				if img.get_pixel(x, y).a > 0.01:
					non_empty += 1
		_check(non_empty >= 16, "icon %s has >= 16 visible pixels (got %d)" % [id, non_empty])

		# Cache stability
		var tex2 := _PixelIcons.get_icon(id)
		_check(tex2 == tex, "PixelIcons.get_icon(%s) is cached" % id)

	# Verify no cache collision with any other ItemDatabase item
	for iid in pre_icons:
		var after_t := _PixelIcons.get_icon(iid)
		_check(after_t == pre_icons[iid], "ItemDatabase item %s icon unchanged after loading all modules" % iid)
		if not String(iid).begins_with("test_liquid_"):
			_check(after_t != null, "ItemDatabase item %s has non-null icon" % iid)


# =============================================================================
# 3. ItemInstance & Complex Wand Save/Load JSON Round-Trip
# =============================================================================
func _test_save_roundtrip_modules_and_complex_wand() -> void:
	# Every one of the modules round-trips as an inventory ItemInstance via JSON
	for id in _all_module_ids():
		var inst := ItemInstance.new(id, 3, 87.5)
		var raw := _SaveManager.serialize_item_instance(inst)
		var json_str := JSON.stringify(raw)
		var parsed = JSON.parse_string(json_str)
		_check(parsed is Dictionary, "module %s JSON parse ok" % id)
		var restored := _SaveManager.deserialize_item_instance(parsed as Dictionary)
		_check(restored != null, "module %s deserialized != null" % id)
		if restored != null:
			_check(restored.item_id == id, "module %s item_id preserved" % id)
			_check(restored.count == 3, "module %s count preserved" % id)
			_check(_approx(restored.durability, 87.5), "module %s durability preserved" % id)

	# Complex multi-module ancient_wand with couplers, stateful modules, rotations, and loaded bottle
	var wand := ItemInstance.new("ancient_wand", 1, 72.5)
	WandAssembly.ensure_assembly(wand)
	# Clear unlocked modules and build a rich circuit on 4x3 grid
	_clear_unlocked(wand)
	var bottle := _make_bottle("burning_juice", 6.5)
	bottle.contents["frost_juice"] = 3.5
	WandAssembly.set_inlet_bottle(wand, bottle, 0)

	# Note: ancient_wand may have a locked module; place around any locked cell
	var placed_specs: Array[Dictionary] = [
		{"id": "pipe_cross", "col": 0, "row": 1, "rot": 0},
		{"id": "mod_alternator", "col": 1, "row": 0, "rot": 2},
		{"id": "coupler_dual", "col": 2, "row": 1, "rot": 1},
		{"id": "coupler_triple", "col": 2, "row": 2, "rot": 3},
		{"id": "mod_flame_core", "col": 3, "row": 1, "rot": 0},
		{"id": "mod_accumulator", "col": 3, "row": 0, "rot": 0},
		{"id": "mod_pierce", "col": 0, "row": 0, "rot": 1},
		{"id": "nozzle_lob", "col": 3, "row": 2, "rot": 2},
	]
	var actually_placed := 0
	for p in placed_specs:
		if WandAssembly.can_place_module(wand, String(p["id"]), int(p["col"]), int(p["row"]), int(p["rot"])):
			var m := WandAssembly.place_module(wand, String(p["id"]), int(p["col"]), int(p["row"]), int(p["rot"]), false)
			if not m.is_empty():
				actually_placed += 1
	_check(actually_placed >= 6, "placed >= 6 diverse modules in complex ancient_wand (placed=%d)" % actually_placed)

	WandAssembly.advance_cast_counter(wand)
	WandAssembly.advance_cast_counter(wand)
	var eval_before := WandAssembly.evaluate_circuit(wand)

	# Full JSON round-trip
	var serialized := _SaveManager.serialize_item_instance(wand)
	var json_text := JSON.stringify(serialized)
	var parsed_wand = JSON.parse_string(json_text)
	_check(parsed_wand is Dictionary, "complex wand JSON parse ok")
	var restored_wand := _SaveManager.deserialize_item_instance(parsed_wand as Dictionary)
	_check(restored_wand != null, "complex wand deserialized != null")
	if restored_wand == null:
		return

	_check(restored_wand.item_id == "ancient_wand", "restored wand item_id == ancient_wand")
	_check(_approx(restored_wand.durability, 72.5), "restored wand durability preserved")
	_check(WandAssembly.get_cast_counter(restored_wand) == 2, "restored wand cast_counter == 2")

	var rbottle := WandAssembly.get_inlet_bottle(restored_wand, 0)
	_check(rbottle != null, "restored wand inlet 0 bottle != null")
	if rbottle != null:
		_check(_approx(rbottle.get_contents_total_units(), 10.0), "restored bottle volume == 10")
		_check(ItemInstance.Mixture.same_properties(rbottle.get_contents_unit_effects(), bottle.get_contents_unit_effects()), "restored bottle retains all properties")

	var asm_before := WandAssembly.ensure_assembly(wand)
	var asm_after := WandAssembly.ensure_assembly(restored_wand)
	_check((asm_before["modules"] as Array).size() == (asm_after["modules"] as Array).size(),
		"restored wand module count matches")

	for m in asm_before["modules"]:
		var col := int(m["col"])
		var row := int(m["row"])
		var rm := WandAssembly.get_module_at(restored_wand, col, row)
		_check(not rm.is_empty(), "restored module exists at (%d,%d)" % [col, row])
		if not rm.is_empty():
			_check(String(rm["item_id"]) == String(m["item_id"]), "restored module id at (%d,%d)" % [col, row])
			_check(int(rm["rot"]) == int(m["rot"]), "restored module rot at (%d,%d)" % [col, row])
			_check(bool(rm.get("locked", false)) == bool(m.get("locked", false)), "restored module locked at (%d,%d)" % [col, row])

	var eval_after := WandAssembly.evaluate_circuit(restored_wand)
	_check(bool(eval_after["is_ready"]) == bool(eval_before["is_ready"]), "restored wand eval is_ready matches")
	_check(String(eval_after["status_reason"]) == String(eval_before["status_reason"]), "restored wand eval status_reason matches")
	_check((eval_after["streams"] as Array).size() == (eval_before["streams"] as Array).size(), "restored wand eval streams count matches")
	_check(_approx(float(eval_after["total_dose_per_shot"]), float(eval_before["total_dose_per_shot"])), "restored wand eval dose matches")


# =============================================================================
# 4. WandAssemblyUI Audit (ports, couplers, emblems, telemetry, tooltips)
# =============================================================================
func _test_wand_assembly_ui_audit() -> void:
	var all_ids := _all_module_ids()
	var catalog_specs := _WandModuleCatalog.get_module_specs()

	# 4a. Rotated ports match WandAssembly.get_rotated_ports for all modules x 4 rotations
	for id in all_ids:
		for rot in range(4):
			var ui_ports := _WandAssemblyUI._get_ui_rotated_ports(id, rot)
			var wa_ports := WandAssembly.get_rotated_ports(id, rot)
			_check(ui_ports == wa_ports, "UI rotated ports match WandAssembly for %s rot=%d" % [id, rot])

	# 4b. Rarity colors for all modules (starter + catalog)
	for id in all_ids:
		var expected_rarity := _WandModuleCatalog.get_rarity(id)
		var expected_col: Color = _WandModuleCatalog.RARITY_COLORS[expected_rarity]
		var ui_col := _WandAssemblyUI._get_ui_rarity_color(id, Color.MAGENTA)
		_check(ui_col == expected_col, "UI rarity color matches catalog for %s (%s)" % [id, expected_rarity])

	# 4c. Coupler port formatting across all 4 rotations
	for cid in ["coupler_dual", "coupler_splash", "coupler_drip"]:
		var spec := _WandAssemblyUI._get_ui_module_spec(cid)
		var expected_dirs := ["上", "右", "下", "左"]
		for rot in range(4):
			var txt := _WandAssemblyUI._format_coupler_ports(spec, rot)
			_check(txt.contains(expected_dirs[rot]), "%s rot=%d coupler tooltip contains %s (got %s)" % [cid, rot, expected_dirs[rot], txt])

	var triple_spec := _WandAssemblyUI._get_ui_module_spec("coupler_triple")
	for rot in range(4):
		var txt := _WandAssemblyUI._format_coupler_ports(triple_spec, rot)
		var up_rot := String(_WandAssemblyUI.PORT_DIR_NAMES[WandAssembly.rotate_dir(WandAssembly.DIR_UP, rot)])
		var down_rot := String(_WandAssemblyUI.PORT_DIR_NAMES[WandAssembly.rotate_dir(WandAssembly.DIR_DOWN, rot)])
		_check(txt.contains("%s（命中）" % up_rot) and txt.contains("%s（消散）" % down_rot),
			"coupler_triple rot=%d tooltip has %s(on_hit) & %s(on_expire) (got %s)" % [rot, up_rot, down_rot, txt])

	var fc_spec := _WandAssemblyUI._get_ui_module_spec("mod_flame_core")
	_check(_WandAssemblyUI._format_coupler_ports(fc_spec, 0).contains("内置触发"),
		"mod_flame_core coupler tooltip contains 内置触发")

	# 4d. Every catalog module has non-empty emblem and valid color
	for cid in catalog_specs:
		var spec: Dictionary = catalog_specs[cid]
		var emb := String(spec.get("emblem", ""))
		_check(not emb.is_empty(), "catalog module %s has non-empty emblem" % cid)
		_check(emb.length() <= 4, "catalog module %s emblem length <= 4 (%s)" % [cid, emb])

	# 4e. Instantiate WandAssemblyUI and test telemetry + tooltips + live draw on 88px and 48px cells
	var inv := Inventory.new()
	var ui := _WandAssemblyUI.new()
	root.add_child(ui)
	ui.setup(inv)

	# Test tooltips for all modules (bag + placed)
	for id in all_ids:
		var inst := ItemInstance.new(id, 2)
		var bag_tip := ui._build_bag_item_tooltip(inst, "module")
		_check(not String(bag_tip.get("title", "")).is_empty(), "bag tooltip title non-empty for %s" % id)
		_check(not String(bag_tip.get("body", "")).is_empty(), "bag tooltip body non-empty for %s" % id)
		var placed_tip := ui._build_placed_module_tooltip({"item_id": id, "rot": 1, "locked": false})
		_check(not String(placed_tip.get("title", "")).is_empty(), "placed tooltip title non-empty for %s" % id)
		_check(not String(placed_tip.get("body", "")).is_empty(), "placed tooltip body non-empty for %s" % id)

	# Test telemetry: mod_accumulator (accumulator_skipped on cast 0 & 1, ready burst on cast 2)
	var acc_wand := ItemInstance.new("simple_wand", 1, 100.0)
	WandAssembly.ensure_assembly(acc_wand)
	_clear_unlocked(acc_wand)
	WandAssembly.set_inlet_bottle(acc_wand, _make_bottle("burning_juice", 10.0), 0)
	WandAssembly.place_module(acc_wand, "pipe_straight", 0, 1, 0, false)
	WandAssembly.place_module(acc_wand, "mod_accumulator", 1, 1, 0, false)
	WandAssembly.place_module(acc_wand, "pipe_straight", 2, 1, 0, false)
	inv.add_instance(acc_wand)

	ui.open_panel(acc_wand)
	_check(ui._status_lbl.text == "蓄压充能中", "accumulator cast 0 status == 蓄压充能中 (got %s)" % ui._status_lbl.text)
	_check(ui._val_pattern_lbl.text == "蓄压充能中", "accumulator cast 0 pattern == 蓄压充能中 (got %s)" % ui._val_pattern_lbl.text)
	_check(ui._val_shots_lbl.text == "充能中", "accumulator cast 0 shots == 充能中 (got %s)" % ui._val_shots_lbl.text)

	WandAssembly.advance_cast_counter(acc_wand)
	ui.refresh()
	_check(ui._val_pattern_lbl.text == "蓄压充能中", "accumulator cast 1 pattern == 蓄压充能中 (got %s)" % ui._val_pattern_lbl.text)

	WandAssembly.advance_cast_counter(acc_wand)
	ui.refresh()
	_check(ui._status_lbl.text == "液路畅通", "accumulator cast 2 status == 液路畅通 (got %s)" % ui._status_lbl.text)
	_check(ui._val_pattern_lbl.text.contains("单束"), "accumulator cast 2 pattern contains 单束 (got %s)" % ui._val_pattern_lbl.text)
	_check(ui._val_shots_lbl.text != "0 发" and ui._val_shots_lbl.text.ends_with("发"),
		"accumulator cast 2 shots > 0 (got %s)" % ui._val_shots_lbl.text)

	# Test telemetry: mod_alternator alternates lit_cells between cast 0 and cast 1
	var alt_wand := ItemInstance.new("simple_wand", 1, 100.0)
	WandAssembly.ensure_assembly(alt_wand)
	_clear_unlocked(alt_wand)
	WandAssembly.set_inlet_bottle(alt_wand, _make_bottle("water", 10.0), 0)
	# (0,1) alternator (TEE_PORTS = LEFT, RIGHT, UP) -> branch 1: (1,1)->(2,1); branch 2: (0,0) elbow rot=2 (RIGHT,DOWN) -> (1,0) -> (2,0)
	WandAssembly.place_module(alt_wand, "mod_alternator", 0, 1, 0, false)
	WandAssembly.place_module(alt_wand, "pipe_straight", 1, 1, 0, false)
	WandAssembly.place_module(alt_wand, "pipe_straight", 2, 1, 0, false)
	WandAssembly.place_module(alt_wand, "pipe_elbow", 0, 0, 2, false) # base LEFT,UP -> rot2 RIGHT,DOWN
	WandAssembly.place_module(alt_wand, "pipe_straight", 1, 0, 0, false)
	WandAssembly.place_module(alt_wand, "pipe_straight", 2, 0, 0, false)
	inv.add_instance(alt_wand)

	ui.open_panel(alt_wand)
	var lit_0: Dictionary = (ui._eval.get("lit_cells", {}) as Dictionary).duplicate()
	_check(bool(ui._eval.get("is_ready", false)), "mod_alternator cast 0 is_ready")
	_check(ui._status_lbl.text == "液路畅通", "mod_alternator cast 0 status == 液路畅通")
	WandAssembly.advance_cast_counter(alt_wand)
	ui.refresh()
	var lit_1: Dictionary = (ui._eval.get("lit_cells", {}) as Dictionary).duplicate()
	_check(bool(ui._eval.get("is_ready", false)), "mod_alternator cast 1 is_ready")
	_check(lit_0.has("2,0") != lit_1.has("2,0") and lit_0.has("2,1") != lit_1.has("2,1"),
		"mod_alternator alternates lit outlet branch between cast 0 and cast 1")

	# Test telemetry: mod_flame_core
	var fc_wand := ItemInstance.new("simple_wand", 1, 100.0)
	WandAssembly.ensure_assembly(fc_wand)
	_clear_unlocked(fc_wand)
	WandAssembly.set_inlet_bottle(fc_wand, _make_bottle("water", 10.0), 0)
	WandAssembly.place_module(fc_wand, "pipe_straight", 0, 1, 0, false)
	WandAssembly.place_module(fc_wand, "mod_flame_core", 1, 1, 0, false)
	WandAssembly.place_module(fc_wand, "pipe_straight", 2, 1, 0, false)
	inv.add_instance(fc_wand)

	ui.open_panel(fc_wand)
	_check(bool(ui._eval.get("is_ready", false)), "mod_flame_core wand is_ready")
	_check(ui._status_lbl.text == "液路畅通", "mod_flame_core status == 液路畅通")
	_check(ui._val_pattern_lbl.text.contains("单束"), "mod_flame_core pattern contains 单束")

	# 4f. Render test: draw all modules at 88x88 and 48x48 across all 4 rotations on a Control canvas
	var draw_probe := _DrawProbe.new(all_ids)
	root.add_child(draw_probe)
	draw_probe.queue_redraw()
	await process_frame
	await process_frame
	_check(draw_probe.drawn_calls == all_ids.size() * 4 * 2,
		"draw_pipe_module rendered all modules x 4 rots x 2 sizes (got %d)" % draw_probe.drawn_calls)

	draw_probe.queue_free()
	ui.queue_free()
	inv.free()


class _DrawProbe extends Control:
	var _ids: Array[String]
	var drawn_calls: int = 0

	func _init(ids: Array[String]) -> void:
		_ids = ids
		size = Vector2(256, 256)

	func _draw() -> void:
		drawn_calls = 0
		for id in _ids:
			for rot in range(4):
				_WandAssemblyUI.draw_pipe_module(self, Rect2(0, 0, 88, 88), id, rot, true, true, Color(0.2, 0.8, 0.9), 0.5, false, 1.0)
				drawn_calls += 1
				_WandAssemblyUI.draw_pipe_module(self, Rect2(100, 0, 48, 48), id, rot, false, true, Color(0.9, 0.4, 0.2), 0.2, true, 1.0)
				drawn_calls += 1


# =============================================================================
# 5. DeveloperConsole `test_modules` Audit
# =============================================================================
class _MockWorldController extends RefCounted:
	func get_ground_height_at(_pos: Vector3) -> float:
		return 0.0

class _MockInteractionController extends RefCounted:
	var spawned: Array[ItemInstance] = []
	func spawn_physical_item(inst: ItemInstance, _pos: Vector3) -> Variant:
		spawned.append(inst)
		return inst

class _MockGame extends RefCounted:
	var inventory: Inventory
	var player: Node3D
	var world_controller: _MockWorldController
	var interaction_controller: _MockInteractionController

	func _init() -> void:
		inventory = Inventory.new()
		player = Node3D.new()
		world_controller = _MockWorldController.new()
		interaction_controller = _MockInteractionController.new()


func _test_developer_console_test_modules() -> void:
	var console := _DeveloperConsole.new()
	var mock := _MockGame.new()
	# Assign mock via untyped set() because console.game is typed GameRoot? Wait: check if set works
	# Actually test completion candidates and argument validation directly, plus _test_modules_command
	var cands := console._completion_candidates(PackedStringArray(["test_modules"]))
	for expected in ["craftable", "common", "uncommon", "rare", "all"]:
		_check(expected in cands, "console completion for test_modules includes %s" % expected)

	# Invalid arguments (does not touch game)
	var bad1 := console.execute(PackedStringArray(["test_modules", "bogus_rarity"]))
	_check(bad1.begins_with("用法"), "test_modules bogus_rarity returns usage (got %s)" % bad1)
	var bad2 := console.execute(PackedStringArray(["test_modules", "common", "extra"]))
	_check(bad2.begins_with("用法"), "test_modules with extra arg returns usage (got %s)" % bad2)

	# Verify exact rarity counts from WandModuleCatalog + STARTER_IDS (matching _test_modules_command logic)
	var expected_counts := {
		"craftable": 6,
		"common": 17,
		"uncommon": 22,
		"rare": 13,
		"all": 58,
	}
	for rarity in expected_counts:
		var ids: Array[String] = []
		for sid in STARTER_IDS:
			if rarity == "all" or _WandModuleCatalog.get_rarity(sid) == rarity:
				ids.append(sid)
		ids.append_array(_WandModuleCatalog.get_module_ids_by_rarity(rarity))
		_check(ids.size() == int(expected_counts[rarity]),
			"test_modules %s resolves %d modules (got %d)" % [rarity, int(expected_counts[rarity]), ids.size()])

	# Full end-to-end test_modules execution with real GameRoot (lightweight)
	var g := GameRoot.new()
	g.inventory = mock.inventory
	g.player = PlayerController.new()
	root.add_child(g.player)
	var wc := WorldController.new()
	var ic := InteractionController.new()
	g.world_controller = wc
	g.interaction_controller = ic
	console.game = g

	for rarity in ["craftable", "common", "uncommon", "rare", "all"]:
		g.inventory.reset()
		var out := console.execute(PackedStringArray(["test_modules", rarity]))
		var exp_n := int(expected_counts[rarity])
		_check(out.contains("共 %d 件" % exp_n) and out.contains("背包 %d 件" % exp_n),
			"console.execute(test_modules %s) reports 共 %d 件 & 背包 %d 件 (got %s)" % [rarity, exp_n, exp_n, out])

	# Default (no arg) -> common (17)
	g.inventory.reset()
	var out_def := console.execute(PackedStringArray(["test_modules"]))
	_check(out_def.contains("共 17 件") and out_def.contains("背包 17 件"),
		"console.execute(test_modules) defaults to common 17 (got %s)" % out_def)

	# Case-insensitive
	g.inventory.reset()
	var out_upper := console.execute(PackedStringArray(["test_modules", "ALL"]))
	_check(out_upper.contains("共 58 件") and out_upper.contains("背包 58 件"),
		"console.execute(test_modules ALL) works case-insensitively (got %s)" % out_upper)

	root.remove_child(g.player)
	mock.inventory.free()
	mock.player.free()
	g.player.free()
	wc.free()
	ic.free()
	g.free()
	console.free()
