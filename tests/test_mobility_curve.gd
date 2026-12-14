extends SceneTree

const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")
var failed := false

func _check(ok: bool) -> void:
	if not ok:
		failed = true
		print_stack()

func _initialize() -> void:
	_test_mobility_response()
	var flower := GiantSporeFlower.new()
	flower.effects.stack("frost", 0.075)
	_check(is_equal_approx(flower._attack_speed_multiplier(), 0.89125))
	flower.effects.stack("agility", 0.05)
	_check(is_equal_approx(flower._attack_speed_multiplier(), 0.89125 * 1.04375))
	flower.free()
	print("FAIL mobility curve" if failed else "PASS mobility curve and flower attack timing")
	quit(int(failed))

func _test_mobility_response() -> void:
	var effects := StatusEffects.new()
	_check(is_zero_approx(StatusEffects.mobility_response(0.0)))
	_check(is_equal_approx(StatusEffects.mobility_response(0.10), 0.25))
	_check(is_equal_approx(StatusEffects.mobility_response(1.0), 1.0))
	var last := 0.0
	for i in range(1, 1001):
		var value := StatusEffects.mobility_response(i / 1000.0)
		_check(value > last and value - last < 0.00251)
		last = value
	var threshold := StatusEffects.mobility_response(PlayerController.SHORE_JUMP_AGILITY)
	effects.stack("agility", 0.3499)
	_check(effects.get_effective_jump_ability() + 0.000001 < threshold)
	effects.stack("agility", 0.0001)
	_check(effects.get_effective_jump_ability() + 0.000001 >= threshold)
	effects.reset()
	effects.stack("agility", 0.05)
	_check(is_equal_approx(effects.get_movement_multiplier(), 1.075))
	_check(is_equal_approx(effects.get_jump_vertical_multiplier(), 1.0375))
	_check(is_equal_approx(effects.get_seconds_remaining("agility"), 15.0))
	effects.stack("frost", 0.075)
	_check(is_equal_approx(effects.get_movement_multiplier(), 1.075 * 0.89125))
	_check(is_equal_approx(effects.get_seconds_remaining("frost"), 1.05))
	_check(is_equal_approx(effects.get_burn_duration(1.0), 1.0 - 0.75 * 0.075))
	_check(is_equal_approx(effects.tick(1.05), 1.8 * 1.05 * 0.075 * 0.5))
	_check(is_zero_approx(effects.get_strength("frost")))
