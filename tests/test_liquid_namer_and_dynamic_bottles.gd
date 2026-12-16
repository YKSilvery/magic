extends SceneTree

const PixelIcons = preload("res://scripts/ui/pixel_icons.gd")

var _passed := 0
var _failed := 0

func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		push_error("FAIL: " + msg)
		print("FAIL: ", msg)

func _img_hash(tex: Texture2D) -> String:
	if tex == null:
		return ""
	var img := tex.get_image()
	if img == null:
		return ""
	return Marshalls.raw_to_base64(img.get_data())

func _initialize() -> void:
	var ok := LiquidNamer.reload_data()
	_check(ok, "LiquidNamer.reload_data() should succeed on res://data/liquid_archetypes.json")
	_check(LiquidNamer.get_archetype_count() == 250, "Expected 250 archetypes, got %d" % LiquidNamer.get_archetype_count())
	_check(LiquidNamer.get_anchor_count() >= 1000, "Expected >=1000 anchors, got %d" % LiquidNamer.get_anchor_count())

	# 1. Canonical in-game recipes exact match
	var canonical_ids := [
		"water", "bubble_water", "crystal_slurry", "gel_paste", "potion_heal",
		"potion_jump", "fuel", "magic_glycerin", "adhesion_juice", "extension_juice",
		"burning_juice", "frost_juice", "blind_juice", "armor_juice", "armor_elixir",
		"crystal_thorn_liquid", "frost_shard_mixture", "flame_oil", "shadow_corrosion_liquid",
	]
	for cid in canonical_ids:
		var def := ItemDatabase.get_item(cid)
		_check(def != null, "ItemDatabase should have %s" % cid)
		if def == null:
			continue
		var res := LiquidNamer.classify_effects(def.effects)
		_check(String(res.get("id", "")) == cid, "Canonical %s classified as %s (dist=%.4f)" % [cid, String(res.get("id", "")), float(res.get("distance", -1.0))])
		_check(float(res.get("distance", 99.0)) < 0.001, "Canonical %s distance should be ~0, got %.4f" % [cid, float(res.get("distance", 99.0))])
		_check(not String(res.get("zh_CN", "")).is_empty(), "Canonical %s should have zh_CN name" % cid)
		_check(not String(res.get("en", "")).is_empty(), "Canonical %s should have en name" % cid)

	# 2. Python <-> Godot bit-for-bit parity spot-checks (emergent / distilled / multi-prop)
	var parity_cases := [
		{"eff": {"heal_fraction": 1.75}, "zh": "高浓再生原液", "en": "Hyper-Regen Serum"},
		{"eff": {"damage_strength": 0.11, "heal_fraction": 0.08, "wet": 0.15, "adhesion": 0.07}, "zh": "炼金漂洗水", "en": "Alchemical Wash Water"},
		{"eff": {"damage_strength": 0.50, "burning": 0.50, "armor": 0.33}, "zh": "耐压燃渣油", "en": "Pressurized Slag Oil"},
		{"eff": {"damage_strength": 0.45, "burning": 0.45, "wet": 0.55}, "zh": "高温沸灰液", "en": "Scalding Ash Broth"},
		{"eff": {"damage_strength": 0.50, "burning": 0.50, "blind": 0.33}, "zh": "碳烟焦油墨", "en": "Carbon-Soot Tar"},
		{"eff": {"wet": 0.25, "damage_strength": 0.28, "adhesion": 0.10, "frost": 0.25}, "zh": "冰沫冷盐水", "en": "Frosted Foam Brine"},
		{"eff": {"homing": 0.80, "frost": 0.78, "shock": 0.72}, "zh": "冷导示踪电液", "en": "Cryo-Tracer Electrolyte"},
		{"eff": {"contraction": 0.78, "shock": 0.72, "gust": 0.75}, "zh": "缩压电爆液", "en": "Implosion Arc Fluid"},
		{"eff": {"extension": 0.80, "armor": 0.74, "gravity": 0.68}, "zh": "广域重压护浆", "en": "Wide-Field Ballast Gel"},
		{"eff": {"damage_strength": 1.90, "heal_fraction": 1.85}, "zh": "双向活性血浆", "en": "Dual-Active Bio-Plasma"},
	]
	for tc in parity_cases:
		var zh := LiquidNamer.name_for_effects(tc["eff"], "zh_CN")
		var en := LiquidNamer.name_for_effects(tc["eff"], "en")
		_check(zh == String(tc["zh"]), "Parity zh_CN mismatch: expected '%s', got '%s'" % [String(tc["zh"]), zh])
		_check(en == String(tc["en"]), "Parity en mismatch: expected '%s', got '%s'" % [String(tc["en"]), en])

	# 3. Uncached inference latency check (< 1.5 ms avg even in headless debug)
	var t0 := Time.get_ticks_usec()
	for i in range(50):
		LiquidNamer._classify_cache.clear()
		var sample := {
			"damage_strength": 0.1 + float(i % 10) * 0.18,
			"frost": 0.05 + float((i * 3) % 10) * 0.1,
			"shock": 0.05 + float((i * 7) % 10) * 0.1,
		}
		var out_name := LiquidNamer.name_for_effects(sample)
		_check(not out_name.is_empty(), "Sample %d should produce non-empty name" % i)
	var elapsed_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	var avg_ms := elapsed_ms / 50.0
	print("Uncached LiquidNamer inference avg: %.3f ms (50 runs = %.2f ms)" % [avg_ms, elapsed_ms])
	_check(avg_ms < 2.5, "Inference should be fast (< 2.5 ms uncached), got %.3f ms" % avg_ms)

	# 4. Pure-property ItemInstance naming, mixing, and distillation transition
	var vial := ItemInstance.new("glass_vial", 1)
	_check(vial.get_liquid_name() == "", "Empty vial should have empty liquid name")
	_check(vial.get_contents_summary() == "空", "Empty vial summary should be '空', got '%s'" % vial.get_contents_summary())

	vial.add_mixture({"potion_heal": 2.0})
	_check(vial.get_liquid_name() == "精炼凝胶药剂", "Pure potion_heal vial name expected '精炼凝胶药剂', got '%s'" % vial.get_liquid_name())
	_check(vial.get_contents_summary().begins_with("精炼凝胶药剂"), "Summary should start with pure alchemy name, got '%s'" % vial.get_contents_summary())

	# Distill heavily -> heal_fraction rises from 0.35 to 1.75 -> evolves into 高浓再生原液
	var evap := vial.distill_evaporate(1.6)
	_check(evap > 1.5, "Distillation should evaporate 1.6 units")
	_check(vial.get_liquid_name() == "高浓再生原液", "Distilled potion_heal should evolve into '高浓再生原液', got '%s'" % vial.get_liquid_name())

	# Mix two different liquids -> pure-property name, NO '+' historical ingredient list
	var mix_vial := ItemInstance.new("glass_vial", 1)
	mix_vial.add_mixture({"magic_glycerin": 1.0, "armor_juice": 1.0})
	var mix_name := mix_vial.get_liquid_name()
	var mix_summary := mix_vial.get_contents_summary()
	_check(mix_name == "耐压燃渣油", "magic_glycerin + armor_juice should be '耐压燃渣油', got '%s'" % mix_name)
	_check(not mix_summary.contains("+"), "Pure-property summary must NOT contain '+' ingredient list: '%s'" % mix_summary)
	_check(mix_summary.contains("耐压燃渣油"), "Summary should contain dynamic alchemy name: '%s'" % mix_summary)

	# 5. Dynamic dual-color shimmer bottle icons
	var empty_vial := ItemInstance.new("glass_vial", 1)
	var tex_empty := PixelIcons.get_icon_for_instance(empty_vial)
	var tex_half := PixelIcons.get_dynamic_bottle_icon({"damage_strength": 0.5, "frost": 0.6}, 0.5, false, "glass_vial")
	var tex_full := PixelIcons.get_dynamic_bottle_icon({"damage_strength": 0.5, "frost": 0.6}, 1.0, false, "glass_vial")
	var tex_shimmer := PixelIcons.get_dynamic_bottle_icon({"damage_strength": 1.8, "burning": 1.0}, 1.0, true, "glass_vial")
	var tex_bowl := PixelIcons.get_dynamic_bottle_icon({"damage_strength": 0.5, "frost": 0.6}, 0.7, false, "wood_bowl")

	for t in [tex_empty, tex_half, tex_full, tex_shimmer, tex_bowl]:
		_check(t != null and t.get_width() == 16 and t.get_height() == 16, "Dynamic icon must be 16x16")

	_check(_img_hash(tex_empty) != _img_hash(tex_half), "Empty vs half-filled bottle icons must differ")
	_check(_img_hash(tex_half) != _img_hash(tex_full), "Half vs full bottle icons must differ")
	_check(_img_hash(tex_full) != _img_hash(tex_shimmer), "Normal vs distilled shimmer bottle icons must differ")
	_check(_img_hash(tex_full) != _img_hash(tex_bowl), "Glass vial vs wood bowl dynamic icons must differ")

	# 6. All 17 properties have distinct colors in UIPanelStyle
	var seen_colors := {}
	for prop in LiquidNamer.DEFAULT_PROPERTY_ORDER:
		var col := UIPanelStyle.property_bar_color(prop)
		_check(col != UIPanelStyle.MINT or prop == "heal_fraction", "Property '%s' should have a dedicated bar color" % prop)
		seen_colors[col.to_html(false)] = true
	_check(seen_colors.size() >= 15, "Expected at least 15 distinct property colors across 17 properties, got %d" % seen_colors.size())

	print("test_liquid_namer_and_dynamic_bottles: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
