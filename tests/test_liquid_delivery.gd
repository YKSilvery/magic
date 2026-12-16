extends SceneTree

const Bolt := preload("res://scripts/world/wand_bolt.gd")
const Vial := preload("res://scripts/world/thrown_vial.gd")
const Particles := preload("res://scripts/visual/world_particles.gd")
var failures := 0

class Shore extends WorldController:
	func get_water_depth_at(at: Vector3) -> float:
		return 2.0 if at.x >= 0.0 else 0.0

class SplashWitness extends StaticBody3D:
	var wet := 0.0

	func get_interaction_responses(_context: Dictionary) -> Dictionary:
		return {"wet": 1.0}

	func apply_interaction(effects: Dictionary, _context: Dictionary) -> Dictionary:
		wet += float(effects.get("wet", 0.0))
		return effects

func witness(x: float) -> SplashWitness:
	var target := SplashWitness.new()
	target.collision_layer = 4
	var collision := CollisionShape3D.new()
	var shape := SphereShape3D.new()
	shape.radius = 0.03
	collision.shape = shape
	target.add_child(collision)
	root.add_child(target)
	target.position = Vector3(x, 0.12, 0)
	return target

func check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	failures += int(not ok)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var world := Shore.new()
	var level := WorldController.WATER_LEVEL
	check(world.can_draw_pond_water(Vector3(0.5, level - 2.0, 0)) and world.can_draw_pond_water(Vector3(-1, level + 0.2, 0)), "Pond floor and nearby shore supply water")
	check(not world.can_draw_pond_water(Vector3(-2, level, 0)) and not world.can_draw_pond_water(Vector3(1, level + 4.0, 0)), "Dry land and high ledges cannot supply water")
	world.free()
	var inventory := Inventory.new()
	var bottle := ItemInstance.new("glass_vial", 1, 100.0, {"extension_juice": 0.5})
	inventory.main_hand_item = bottle
	check(is_equal_approx(inventory.draw_water(bottle, 0.5), 0.5), "Fractional water fills container up to requested amount")
	check(bottle.get_contents_unit_effects() == {"wet": 0.5, "extension": 0.5} and is_equal_approx(Vial.splash_radius(bottle), 3.75), "Fractional water dilutes 100% extension to 50% and expands splash to 3.75 metres")
	check(is_equal_approx(inventory.draw_water(bottle, 8.0), 2.0) and inventory.draw_water(bottle, 1.0) == 0.0, "Only free bottle capacity is filled")
	inventory.main_hand_item = ItemInstance.new("simple_wand")
	check(inventory.draw_water(inventory.main_hand_item, 1.0) == 0.0, "A weapon cannot scoop pond water")
	check(is_equal_approx(float(InteractionResolver.dose_effects({"water": 2.0}, {}).get("wet", 0.0)), 2.0) and InteractionResolver.actor_effects({"extension": 0.5}).is_empty(), "Pure water provides 100% wet and operation properties have no biological effect")
	inventory.free()
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(20, 0.2, 20)
	shape.shape = box
	floor_body.add_child(shape)
	root.add_child(floor_body)
	var fx := Particles.new()
	root.add_child(fx)
	fx.setup(null)
	await physics_frame
	await physics_frame
	# Trace a charged throw against a floor and compare its ring to actual hit targets.
	var shore := Shore.new()
	root.add_child(shore)
	var player := PlayerController.new()
	root.add_child(player)
	player.set_physics_process(false)
	player.position = Vector3(-4, 0.11, 0)
	var aim := preload("res://scripts/interaction/vial_aim.gd").new()
	root.add_child(aim)
	var mix := ItemInstance.new("glass_vial", 1, 100.0, {"extension_juice": 0.5, "bubble_water": 0.25, "water": 0.25})
	aim.begin(mix)
	aim.refresh(0.1, player, player.position + Vector3.BACK, shore)
	check(aim.landing.visible and is_equal_approx(aim.landing.global_basis.x.length(), 3.75), "Aimed landing ring uses the diluted extension radius")
	var inner := witness(3.68)
	var outer := witness(3.82)
	await physics_frame
	await physics_frame
	var extended := Vial.new()
	root.add_child(extended)
	extended.launch(mix, Vector3.UP, Vector3.RIGHT, shore)
	extended._shatter(Vector3.UP * 0.12)
	check(is_equal_approx(inner.wet, 0.375) and outer.wet == 0.0, "Shattered mixture affects precisely the previewed area")
	var thrown := Vial.new()
	root.add_child(thrown)
	var splash := ItemInstance.new("glass_vial", 1, 100.0, {"potion_jump": 0.49, "water": 0.51})
	thrown.launch(splash, Vector3.UP, Vector3.ZERO, null)
	thrown._shatter(Vector3.UP * 0.11)
	check(fx._drops.size() >= 36, "A bottle just above 50% wet throws a crown of water droplets")
	fx._process(1.0)
	check(fx._marks.size() >= 36, "Splash droplets land and leave independent ground marks")
	var dry := Vial.new()
	root.add_child(dry)
	dry.launch(ItemInstance.new("glass_vial", 1, 100.0, {"potion_jump": 0.5, "water": 0.5}), Vector3.UP, Vector3.ZERO, null)
	dry._shatter(Vector3.UP * 0.11)
	check(fx._drops.is_empty(), "Exactly 50% wet causes an ordinary bottle splash")
	var caster := StaticBody3D.new()
	root.add_child(caster)
	var bolt := Bolt.new()
	root.add_child(bolt)
	bolt.launch(caster, {"water": 0.06, "extension_juice": 0.04}, Vector3.UP, Vector3.RIGHT, 4.0, false)
	check(is_equal_approx(bolt._remaining, 5.6) and not bolt._effects.has("extension"), "A 40% extension bolt gains 40% reach and delivers only biological effects")
	bolt._physics_process(0.08)
	check(fx._drops.size() > 3, "Wet flight leaves droplets along the travelled path")
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 12
	root.add_child(camera)
	camera.position.z = 8
	var rect := Rect2(Vector2.ZERO, Vector2(root.size))
	var center := camera.unproject_position(Vector3.ZERO)
	var per_metre := camera.unproject_position(Vector3.RIGHT).x - center.x
	var old_reach := clampf((rect.end.x - center.x) / per_metre, 2.0, 40.0)
	check(is_equal_approx(Bolt.edge_distance(camera, rect, Vector3.ZERO, Vector3.RIGHT), old_reach * 0.4), "Unmodified wand reach is 40% of the former screen-edge range")
	quit(int(failures > 0))
