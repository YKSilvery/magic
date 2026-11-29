extends SceneTree

const BOLT = preload("res://scripts/world/wand_bolt.gd")
const MIXTURE = preload("res://scripts/data/mixture.gd")

var failed := false

class EffectProbe extends Node:
	var bursts := 0
	var shakes := 0

	func combustion_burst(_at: Vector3, _radius: float, _large: bool) -> void:
		bursts += 1

	func shake_impact_at(_at: Vector3, _strength: float) -> void:
		shakes += 1

class Receiver extends StaticBody3D:
	var effects := {}
	var hits := 0

	func get_interaction_responses(_context: Dictionary) -> Dictionary:
		return {"heal_fraction": 1.0, "damage_strength": 1.0, "burning": 1.0}

	func apply_interaction(dose: Dictionary, _context: Dictionary) -> Dictionary:
		hits += 1
		effects = dose
		return effects

func _initialize() -> void:
	run.call_deferred()

func check(condition: bool, description: String) -> void:
	print("PASS " if condition else "FAIL ", description)
	failed = failed or not condition

func test_wand_lifetime(id: String, rate: float) -> void:
	var inventory := Inventory.new()
	var wand := ItemInstance.new(id)
	inventory.main_hand_item = wand
	var source := ItemInstance.new("glass_vial")
	inventory.stacks.append(source)
	var emitted := 0.0
	var casts := 0
	while inventory.main_hand_item != null and casts < 210:
		if wand.get_contents_total_units() < 0.001:
			source.contents = {"fuel": source.get_container_capacity()}
			inventory.transfer_contents(source, wand, source.get_container_capacity())
		inventory._wand_ready_at_ms = 0
		var used := ItemInstance.Mixture.total(inventory.take_wand_dose())
		if used <= 0.0:
			break
		emitted += used
		casts += 1
	check(is_equal_approx(emitted, 100.0 / rate) and wand.durability == 0.0 and inventory.main_hand_item == null,
		"%s casts exactly its lifetime dose at %s durability per unit" % [id, rate])
	check(wand.contents.is_empty() and inventory.take_wand_dose().is_empty(), "A broken wand loses its remaining charge")
	inventory.free()

func run() -> void:
	test_wand_lifetime("simple_wand", 12.0)
	test_wand_lifetime("ancient_wand", 5.0)
	var inventory := Inventory.new()
	var stats := SlimeStats.new()
	inventory.setup(stats)
	var vessel := ItemInstance.new("wood_bowl", 1, 100.0, {"mat_gel": 1.0, "magic_glycerin": 0.25})
	var wand := ItemInstance.new("ancient_wand")
	check(wand.get_def().category == "weapon" and wand.get_def().is_wand(), "Wands are a weapon subtype")
	var blade := ItemDefinition.new()
	blade.category = "weapon"
	blade.weapon_type = "blade"
	blade.channel_capacities = {"contents": 1.0}
	check(blade.is_chargeable_weapon() and not blade.is_wand(), "Chargeability is independent of the weapon subtype")
	inventory.stacks.assign([vessel, wand])
	check(inventory.get_pour_targets(vessel).has(wand), "Backpack vessel lists an uncharged wand")
	var moved := inventory.transfer_contents(vessel, wand, 0.5)
	check(is_equal_approx(float(moved.get("mat_gel", 0.0)), 0.4) and is_equal_approx(float(moved.get("magic_glycerin", 0.0)), 0.1), "Charging transfers the original proportions")
	inventory.equip_to_main_hand_from_stack(1)
	check(inventory.get_pour_targets(vessel).has(wand), "Backpack vessel also lists the equipped wand")
	check(not inventory.get_containers(true).has(wand), "Wand charge is unavailable as ordinary vessel contents")
	var sample := inventory.take_wand_dose()
	check(is_equal_approx(MIXTURE.total(sample), 0.1) and is_equal_approx(wand.get_contents_total_units(), 0.4), "Casting removes exactly one small dose")
	check(inventory.take_wand_dose().is_empty() and is_equal_approx(wand.get_contents_total_units(), 0.4),
		"The one-second cooldown blocks immediate casts before consuming healing charge")
	check(is_equal_approx(wand.durability, 99.5), "A successful 0.1-unit ancient cast costs 0.5 durability and a blocked cast costs nothing")
	var ancient := BOLT.cast_effects(sample, true)
	var normal := BOLT.cast_effects(sample, false)
	check(is_equal_approx(float(ancient.get("heal_fraction", 0.0)), float(normal.get("heal_fraction", 0.0)) * 1.1), "Ancient wand multiplies healing potency")
	var concentrated := BOLT.cast_effects({"magic_glycerin": 0.1}, true)
	check(is_equal_approx(float(concentrated.get("burning", 0.0)), 0.1), "Ancient wand caps burning strength before applying the dose")

	var waterline := WorldController.WATER_LEVEL
	var sunken_feet := Vector3(5.0, waterline - 2.0, -4.0)
	var surface_feet := Vector3(sunken_feet.x, waterline - 0.48, sunken_feet.z)
	var raised := BOLT.cast_origin(surface_feet, true)
	check(raised.y - BOLT.CORE_RADIUS > waterline and raised.x == surface_feet.x and raised.z == surface_feet.z,
		"The entire core clears the local surface when the muzzle intersects the waterline")
	check(BOLT.cast_origin(sunken_feet, true).is_equal_approx(sunken_feet + Vector3.UP * 0.45),
		"A fully submerged cast still launches beside the player")
	check(BOLT.cast_origin(sunken_feet, false).is_equal_approx(sunken_feet + Vector3.UP * 0.45),
		"A low cast on dry ground uses the regular launch height")

	var probe := EffectProbe.new()
	root.add_child(probe)
	probe.add_to_group("world_particles")
	probe.add_to_group("impact_camera")
	var caster := StaticBody3D.new()
	root.add_child(caster)
	var target := create_receiver(2.0)
	var behind := create_receiver(3.0)
	await physics_frame
	var bolt := BOLT.new()
	root.add_child(bolt)
	bolt.launch(caster, sample, Vector3.ZERO, Vector3.RIGHT, 4.0, true)
	var core := bolt.get_child(0) as MeshInstance3D
	var trail := bolt.get_child(1) as CPUParticles3D
	check(core.mesh.material.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED
		and trail.mesh.material.render_priority > 2,
		"The opaque core enters the depth buffer and the fire trail draws after the pond")
	await create_timer(0.25).timeout
	check(target.effects.has("heal_fraction") and target.effects.has("burning"), "Projectile applies the real dose to an actor on the player layer")
	check(behind.effects.is_empty(), "Projectile stops at the first actor")
	check(probe.bursts == 0 and probe.shakes == 0, "A low-concentration fire bolt dissipates without a burst")
	var concentrated_bolt := BOLT.new()
	root.add_child(concentrated_bolt)
	concentrated_bolt.launch(caster, {"magic_glycerin": 0.05, "mat_gel": 0.05}, Vector3.UP * 6.0, Vector3.RIGHT, 2.0, false)
	await create_timer(0.25).timeout
	check(probe.bursts == 1 and probe.shakes == 1, "A fire bolt at the 50% threshold bursts and shakes at the end of its range")
	check(inventory.is_wand_cooling_down(), "The wand is still cooling down after two quarter-second waits")
	await create_timer(float(Inventory.WAND_CAST_COOLDOWN_MS) / 1000.0).timeout
	var next_sample := inventory.take_wand_dose()
	check(is_equal_approx(MIXTURE.total(next_sample), 0.1) and is_equal_approx(wand.get_contents_total_units(), 0.3),
		"Casting resumes after the cooldown and consumes exactly one more healing dose")
	inventory.free()
	stats.free()
	quit(int(failed))

func create_receiver(x: float) -> Receiver:
	var receiver := Receiver.new()
	receiver.collision_layer = 4
	var collision := CollisionShape3D.new()
	collision.shape = SphereShape3D.new()
	receiver.add_child(collision)
	root.add_child(receiver)
	receiver.position.x = x
	return receiver
