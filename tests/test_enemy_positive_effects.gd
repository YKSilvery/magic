extends SceneTree

const GiantBeetleScript := preload("res://scripts/world/giant_beetle.gd")
const GiantFrogScript := preload("res://scripts/world/giant_frog.gd")
const FrostBatScript := preload("res://scripts/world/frost_bat.gd")
const NightBatScript := preload("res://scripts/world/night_bat.gd")
const AncientPatrollerScript := preload("res://scripts/world/ancient_patroller.gd")
const AncientLaserPillarScript := preload("res://scripts/world/ancient_laser_pillar.gd")
const BubbleFlowerScript := preload("res://scripts/world/bubble_flower.gd")
const CrystalFloatstoneScript := preload("res://scripts/world/crystal_floatstone.gd")
const GuideBugScript := preload("res://scripts/world/guide_bug.gd")
const TrainingDummyScene := preload("res://scenes/world/training_dummy.tscn")
const SlimeStatsScript := preload("res://scripts/player/slime_stats.gd")
const WandBoltScript := preload("res://scripts/world/wand_bolt.gd")
const WandModuleCatalogScript := preload("res://scripts/systems/wand_module_catalog.gd")

var _passed := 0
var _failed := 0

func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		push_error("FAIL: %s" % msg)
		print("FAIL: %s" % msg)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	ItemDatabase.ensure_init()

	var enemies: Array[Dictionary] = [
		{"name": "GiantBeetle", "node": GiantBeetleScript.new()},
		{"name": "GiantFrog", "node": GiantFrogScript.new()},
		{"name": "FrostBat", "node": FrostBatScript.new()},
		{"name": "NightBat", "node": NightBatScript.new()},
		{"name": "AncientPatroller", "node": AncientPatrollerScript.new()},
		{"name": "AncientLaserPillar", "node": AncientLaserPillarScript.new()},
		{"name": "BubbleFlower", "node": BubbleFlowerScript.new()},
		{"name": "CrystalFloatstone", "node": CrystalFloatstoneScript.new()},
		{"name": "GuideBug", "node": GuideBugScript.new()},
	]

	var arena := Node3D.new()
	root.add_child(arena)
	for entry in enemies:
		var ename: String = entry["name"]
		var enemy: Node3D = entry["node"]
		enemy.set_physics_process(false)
		enemy.set_process(false)
		arena.add_child(enemy)
		# Unseal AncientLaserPillar if sealed by default
		if ename == "AncientLaserPillar" and enemy.has_method("unseal"):
			enemy.call("unseal")
		elif ename == "AncientLaserPillar":
			enemy.set("mode", 1)

		var max_hp: float = float(enemy.get("MAX_HP"))
		enemy.set("hp", max_hp * 0.5)

		# 1. Agility applies to enemy
		InteractionResolver.resolve(enemy, {"agility": 0.8}, {"source": "测试", "direct": true})
		var move_mult: float = float(enemy.get("effects").call("get_movement_multiplier"))
		var jump_v_mult: float = float(enemy.get("effects").call("get_jump_vertical_multiplier"))
		_check(move_mult > 1.15, "%s: agility increases movement multiplier (got %.2f)" % [ename, move_mult])
		_check(jump_v_mult > 1.15, "%s: agility increases jump vertical multiplier (got %.2f)" % [ename, jump_v_mult])

		# 2. Armor reduces incoming damage on enemy (including GuideBug)
		var hp_before_plain: float = float(enemy.get("hp"))
		InteractionResolver.apply_damage_points(enemy, 10.0, {"source": "测试", "direct": true})
		var plain_loss: float = hp_before_plain - float(enemy.get("hp"))
		InteractionResolver.resolve(enemy, {"armor": 1.0}, {"source": "测试", "direct": true})
		var hp_before_armor: float = float(enemy.get("hp"))
		InteractionResolver.apply_damage_points(enemy, 10.0, {"source": "测试", "direct": true})
		var armor_loss: float = hp_before_armor - float(enemy.get("hp"))
		_check(armor_loss < plain_loss * 0.75 and armor_loss > 0.0,
			"%s: armor reduces damage taken (plain=%.2f, armored=%.2f)" % [ename, plain_loss, armor_loss])

		# 3. heal_fraction heals damaged enemy over time, capped at MAX_HP
		enemy.get("effects").call("reset")
		enemy.set("hp", max_hp * 0.5)
		InteractionResolver.resolve(enemy, {"heal_fraction": 0.25}, {"source": "测试", "direct": true})
		var queued_rec: float = float(enemy.get("effects").call("get_strength", "recovery"))
		_check(queued_rec >= 0.24, "%s: heal_fraction queues recovery (got %.3f)" % [ename, queued_rec])
		for _t in range(15):
			enemy.call("tick_status_effects", 1.0)
		var healed_hp: float = float(enemy.get("hp"))
		_check(healed_hp > max_hp * 0.70 and healed_hp <= max_hp + 0.01,
			"%s: tick_status_effects heals HP from heal_fraction (%.2f -> %.2f / %.2f)" % [ename, max_hp * 0.5, healed_hp, max_hp])

		# 4. recovery channel (from mod_loan / mod_conv_heal_dmg) also heals enemy
		enemy.get("effects").call("reset")
		enemy.set("hp", max_hp * 0.4)
		InteractionResolver.resolve(enemy, {"recovery": 0.30}, {"source": "测试", "direct": true})
		for _t in range(20):
			enemy.call("tick_status_effects", 1.0)
		var rec_hp: float = float(enemy.get("hp"))
		_check(rec_hp > max_hp * 0.65 and rec_hp <= max_hp + 0.01,
			"%s: recovery channel heals enemy (%.2f -> %.2f / %.2f)" % [ename, max_hp * 0.4, rec_hp, max_hp])

		# 5. Overheal caps at MAX_HP
		enemy.get("effects").call("reset")
		enemy.set("hp", max_hp * 0.95)
		InteractionResolver.resolve(enemy, {"heal_fraction": 0.50}, {"source": "测试", "direct": true})
		for _t in range(30):
			enemy.call("tick_status_effects", 1.0)
		_check(float(enemy.get("hp")) <= max_hp + 0.001, "%s: healing caps at MAX_HP" % ename)

		enemy.queue_free()

	# 6. mod_loan end-to-end on GiantBeetle: non-lethal burst damages then heals back; lethal burst kills cleanly
	var loan_spec: Dictionary = WandModuleCatalogScript.get_module_spec("mod_loan")
	var loan_prof: Dictionary = WandBoltScript.cast_profile({"water": 0.10}, false, {}, {"effect_ops": loan_spec.get("effect_ops", [])})
	var loan_effects: Dictionary = loan_prof["effects"]
	var beetle := GiantBeetleScript.new()
	beetle.set_physics_process(false)
	beetle.set_process(false)
	root.add_child(beetle)
	var bmax: float = float(beetle.get("MAX_HP"))
	beetle.set("hp", bmax)
	InteractionResolver.resolve(beetle, loan_effects, {"source": "法杖借贷", "direct": true})
	var hp_after_loan_hit: float = float(beetle.get("hp"))
	var loan_queued: float = float(beetle.effects.get_strength("recovery"))
	_check(hp_after_loan_hit < bmax, "mod_loan deals instant damage on hit (%.2f < %.2f)" % [hp_after_loan_hit, bmax])
	_check(loan_queued > 0.05, "mod_loan queues recovery on surviving enemy (%.3f)" % loan_queued)
	for _t in range(10):
		beetle.tick_status_effects(1.0)
	_check(float(beetle.get("hp")) > hp_after_loan_hit,
		"mod_loan surviving enemy regenerates HP back up over time (%.2f -> %.2f)" % [hp_after_loan_hit, float(beetle.get("hp"))])

	# Lethal mod_loan shot kills cleanly without queueing recovery
	beetle.effects.reset()
	beetle.set("hp", 0.5)
	InteractionResolver.resolve(beetle, loan_effects, {"source": "法杖借贷", "direct": true})
	_check(float(beetle.get("hp")) <= 0.0 and beetle.effects.get_strength("recovery") <= 0.0,
		"mod_loan lethal burst kills enemy without reviving or queueing recovery")
	beetle.queue_free()

	# 7. Player SlimeStats also accepts recovery channel (so mod_loan / mod_conv_heal_dmg can heal allies/self)
	var stats := SlimeStatsScript.new()
	stats.mass = 60.0
	InteractionResolver.resolve(stats, {"recovery": 0.20}, {"source": "法杖奶枪", "direct": true})
	_check(stats.effects.get_strength("recovery") >= 0.19, "SlimeStats accepts recovery channel (got %.3f)" % stats.effects.get_strength("recovery"))
	for _t in range(12):
		stats.tick(1.0)
	_check(stats.mass > 78.0, "SlimeStats heals mass from recovery channel (60.0 -> %.2f)" % stats.mass)

	# 8. TrainingDummy accepts positive recovery
	var dummy: Node3D = TrainingDummyScene.instantiate()
	root.add_child(dummy)
	InteractionResolver.resolve(dummy, {"recovery": 0.25}, {"source": "测试", "direct": true})
	_check(float(dummy.get("effects").call("get_strength", "recovery")) >= 0.24, "TrainingDummy accepts recovery channel")
	dummy.queue_free()
	arena.queue_free()

	await process_frame
	print("Enemy positive effects tests: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
