extends SceneTree

const Gate := preload("res://scenes/world/portal_ruin.tscn")
var failures := 0

class EntryRecorder extends Node:
	var entries: Array[Node3D] = []

	func on_portal_entered(portal: Node3D) -> void:
		entries.append(portal)

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	failures += int(not ok)

func tick(frames: int) -> void:
	for i in frames:
		await physics_frame

func run() -> void:
	var gate = Gate.instantiate()
	gate.rotation.y = 0.73
	root.add_child(gate)
	var log_node := EntryRecorder.new()
	root.add_child(log_node)
	log_node.add_to_group("portal_travel")
	var player := preload("res://scenes/player/player.tscn").instantiate() as PlayerController
	player.position = gate.get_arrival_position()
	root.add_child(player)
	player.set_physics_process(false)
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	var controller := InteractionController.new()
	controller.inventory = inv
	controller.player = player
	controller.slime_stats = stats
	controller.warp_controller = WarpController.new()
	var vessel := ItemInstance.new("glass_vial", 1, 100, {"fuel": 1.5})
	inv.add_instance(vessel)
	controller._on_interact_target_reached(gate)
	gate.repair(player, inv)
	check(not gate.is_repaired() and not gate.film.visible and vessel.contents.fuel == 1.5, "Missing metal keeps the gate broken and leaves fuel intact")
	inv.add_item("mat_metal", Inventory.PORTAL_METAL_COST)
	inv.equip_to_main_hand_from_stack(inv.stacks.size() - 1)
	controller._on_interact_target_reached(gate)
	check(not gate.is_repaired() and vessel.contents.fuel == 1.5, "Selecting the gate does not spend materials")
	player.position += Vector3.RIGHT * 8
	gate.repair(player, inv)
	check(not gate.is_repaired() and vessel.contents.fuel == 1.5, "Leaving repair range invalidates confirmation")
	player.position = gate.get_arrival_position()
	gate.repair(player, inv)
	gate.repair(player, inv)
	check(inv.main_hand_item == null and gate.is_operational() and gate.film.visible and inv.get_item_count("mat_metal") == 0 and vessel.contents.fuel == 0.5, "Click repair spends once and unfurls the membrane")
	await tick(48)
	check(gate.film.scale.is_equal_approx(Vector3.ONE), "Membrane grows to fit its arch")
	player.position = gate.to_global(Vector3(0.17, 0.31, -0.07))
	await tick(4)
	check(log_node.entries == [gate] and gate.contains_player(player), "A rotated gate detects physical entry once")
	await tick(5)
	check(log_node.entries.size() == 1, "Staying in the gate leaves a cancelled map closed")
	player.position = gate.get_arrival_position()
	check(not gate.contains_player(player), "The rotated arrival point is outside the trigger immediately")
	await tick(4)
	player.position = gate.to_global(Vector3(0.17, 0.31, -0.07))
	await tick(4)
	check(log_node.entries.size() == 2, "Re-entry opens the destination picker again")
	gate.set_collapsed_state(true)
	await tick(3)
	check(gate.is_repaired() and not gate.is_operational() and not gate.film.visible and not gate.entry_area.monitoring, "A faded gate deactivates without losing its repair")
	controller.warp_controller.free()
	controller.free()
	inv.free()
	stats.free()
	player.free()
	gate.free()
	log_node.free()
	quit(int(failures > 0))
