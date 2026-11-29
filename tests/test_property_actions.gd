extends SceneTree

class ContactTarget extends Node3D:
	var responses := {InteractionResolver.DAMAGE_STRENGTH: 0.5}
	var contacts: Array[Dictionary] = []

	func get_interaction_responses(_context: Dictionary) -> Dictionary:
		return responses

	func apply_interaction(properties: Dictionary, _context: Dictionary) -> Dictionary:
		contacts.append(properties)
		return properties

var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func _check(condition: bool, label: String) -> void:
	if condition:
		print("[PASS] ", label)
	else:
		failures += 1
		push_error(label)

func _run() -> void:
	ItemDatabase.ensure_init()
	ItemDatabase._register({"id": "fixture_blade", "display_name": "Fixture Blade", "actions": {"cut": 7.0},
			"channel_capacities": {"coating": 1.0}})
	var held := ItemInstance.new("fixture_blade", 1, 100.0)
	var stats := SlimeStats.new()
	var inventory := Inventory.new()
	inventory.setup(stats)
	inventory.main_hand_item = held
	var controller := InteractionController.new()
	root.add_child(controller)
	controller.inventory = inventory
	controller.slime_stats = stats
	var player := PlayerController.new()
	root.add_child(player)
	player.slime_stats = stats
	controller.player = player
	controller.warp_controller = WarpController.new()

	var tree := HarvestableProp.new()
	root.add_child(tree)
	tree.setup_prop("tree", 5.0)
	var initial_hp := tree.current_hp
	controller._on_interact_target_reached(tree)
	_check(is_equal_approx(tree.current_hp, initial_hp - 7.0) and is_equal_approx(held.durability, 95.0),
			"A tool with cut and no axe type cuts a tree through the player interaction and takes wear")
	held.durability = 0.0
	controller._harvest_cooldown = 0.0
	controller._on_interact_target_reached(tree)
	_check(is_equal_approx(tree.current_hp, initial_hp - 7.0) and controller.active_target == null,
			"A spent blade cannot cut again")
	var rock := HarvestableProp.new()
	root.add_child(rock)
	rock.setup_prop("rock", 1.0)
	_check(InteractionResolver.resolve(rock, {"cut": 20.0}) == null and is_equal_approx(rock.max_hp, rock.current_hp),
			"Rock declares no cutting response")
	var resource := ResourceNode.new()
	root.add_child(resource)
	resource.setup("mat_gel", 3)
	held.durability = 100.0
	controller._harvest_cooldown = 0.0
	controller._on_interact_target_reached(resource)
	_check(is_equal_approx(resource.current_hp, 40.0), "A cutting tool can still tap ordinary resources for 20 impact")
	ItemDatabase._register({"id": "fixture_impact_paste", "display_name": "Fixture Paste", "effects": {"impact": 4.0}})
	held.get_def().actions["impact"] = 12.0
	held.states["dull"] = {"action_multipliers": {"impact": 0.5}}
	held.add_mixture({"fixture_impact_paste": 0.5}, "coating")
	controller._harvest_cooldown = 0.0
	controller._on_interact_target_reached(resource)
	_check(is_equal_approx(resource.current_hp, 32.0) and held.get_channel_parts("coating").is_empty(),
			"Resource contact uses the tool's scaled 6 impact and the coating's 2 impact in one strike")

	var target := ContactTarget.new()
	root.add_child(target)
	target.position = Vector3.RIGHT * 0.8
	target.add_to_group("enemies")
	target.add_to_group("damageable_entities")
	var immune := ContactTarget.new()
	root.add_child(immune)
	immune.responses = {InteractionResolver.DAMAGE_STRENGTH: 0.0}
	immune.add_to_group("enemies")
	var initial_mass := stats.mass
	var hit := controller.apply_physical_rect_impact(Vector3.ZERO, Vector3.RIGHT, 4.0, 1.0, 12.0, "fixture")
	_check(hit.has(player) and is_equal_approx(stats.mass, initial_mass - 12.0),
			"Falling timber retains full player impact damage")
	_check(hit.has(target) and target.contacts.size() == 1 and is_equal_approx(InteractionResolver.damage_points(target.contacts[0][InteractionResolver.DAMAGE_STRENGTH]), 6.0),
			"A susceptible creature in two groups receives one scaled hit")
	_check(not hit.has(immune) and immune.contacts.is_empty(), "Zero response prevents both effects and reported hits")

	held.durability = 100.0
	target.responses = {"cut": 0.25}
	controller._harvest_cooldown = 0.0
	controller._on_interact_target_reached(target)
	_check(target.contacts.size() == 1, "Only explicitly interactable targets receive a player contact")
	target.add_to_group("interactables")
	controller._on_interact_target_reached(target)
	_check(target.contacts.size() == 2 and is_equal_approx(target.contacts[1].cut, 1.75),
			"A new interactable target can respond to cut without a controller branch for its type")
	controller._on_interact_target_reached(target)
	_check(target.contacts.size() == 2, "A second click waits for the swing cooldown")
	controller._process(InteractionController.HARVEST_ATTACK_INTERVAL)
	_check(target.contacts.size() == 3 and controller.active_target == null, "The queued contact executes exactly once")

	var drop := PhysicalItem.new()
	root.add_child(drop)
	var specimen := ItemInstance.new("mat_pebble", 1)
	specimen.states = {"soaked": {"remaining": 10.0}}
	drop.setup_from_instance(specimen)
	inventory.inventory_changed.connect(func(): controller._pickup_physical_item(drop), CONNECT_ONE_SHOT)
	controller._pickup_physical_item(drop)
	_check(inventory.get_item_count("mat_pebble") == 1 and inventory.stacks.back().states.has("soaked"),
			"Picking up a stateful stack retains its state and claims it once even if an observer retries")
	controller.warp_controller.free()
	controller.free()
	tree.free()
	rock.free()
	resource.free()
	target.free()
	immune.free()
	player.free()
	inventory.free()
	stats.free()
	ItemDatabase._items.erase("fixture_blade")
	ItemDatabase._items.erase("fixture_impact_paste")
	quit(1 if failures > 0 else 0)
