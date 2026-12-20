extends SceneTree

const RemoteSlime := preload("res://scripts/net/remote_slime.gd")
const CoopSession := preload("res://scripts/net/coop_session.gd")

var failures := 0

func check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	failures += int(not ok)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	await _check_tool_picking()
	var player: PlayerController = preload("res://scenes/player/player.tscn").instantiate()
	var stats := SlimeStats.new()
	var inventory := Inventory.new()
	for node in [stats, inventory, player]:
		root.add_child(node)
	inventory.setup(stats)
	player.setup(stats, inventory, null)
	var hand := player._held_item
	check(hand.get_child_count() == 0 and not hand.is_processing(), "Empty hand has no mesh or update cost")
	for id: String in ["mat_gel", "perfect_seed", "crude_axe", "refined_axe", "crude_pick", "refined_pick", "simple_wand", "ancient_wand"]:
		inventory.add_item(id, 1)
		inventory.equip_to_main_hand_from_stack(inventory.stacks.size() - 1)
		var drop := PhysicalItem.new()
		root.add_child(drop)
		drop.setup_raw(id, 1)
		var hand_size := ItemMeshBuilder.compute_local_aabb(hand._model).size
		var loose_size := ItemMeshBuilder.compute_local_aabb(drop._visual_root).size
		check(hand.item_id == id and hand_size.is_equal_approx(loose_size) and hand.get_child_count() == 1,
				"%s uses the dropped item's dimensions after equipping" % id)
		drop.free()
	player.play_attack_lunge(Vector3.RIGHT)
	var gather_pose := player._body_mesh.transform
	player._step_posterized_animation(PlayerController.ATTACK_ANIM_DURATION)
	player.state = PlayerController.MoveState.MOVING
	player.velocity = Vector3.FORWARD * 3.0
	player.animate_wand_cast(Vector3.RIGHT)
	player._update_movement_facing()
	check(player._body_mesh.transform.is_equal_approx(gather_pose)
		and is_equal_approx(player._visual_root.rotation.y, PI * 0.5),
		"Casting faces the shot and plays the same Slime pose as gathering")
	check(player.state == PlayerController.MoveState.MOVING and player.velocity == Vector3.FORWARD * 3.0,
		"Casting leaves navigation state and velocity intact")
	player._step_posterized_animation(PlayerController.ATTACK_ANIM_DURATION)
	check(not player._casting_wand and is_equal_approx(absf(player._visual_root.rotation.y), PI)
		and is_zero_approx(player._body_mesh.position.z) and player._body_mesh.rotation.x >= 0.09,
		"Cast recovery immediately restores walking pose and facing")
	stats.set_mass_direct(200.0)
	hand._process(0.0)
	check(hand.global_basis.get_scale().is_equal_approx(Vector3.ONE), "Growing the Slime moves the grip without enlarging the item")
	var old_pos := hand.global_position
	player._visual_root.rotate_y(PI)
	hand._process(0.0)
	check(hand.global_position.distance_to(old_pos) > 0.6, "Turning the Slime moves its grip with it")
	inventory.unequip_main_hand()
	check(hand.get_child_count() == 0 and not hand.is_processing(), "Unequipping immediately removes the held visual")
	var floor := StaticBody3D.new()
	var floor_collision := CollisionShape3D.new()
	var floor_shape := BoxShape3D.new()
	floor_shape.size = Vector3(40.0, 1.0, 40.0)
	floor_collision.shape = floor_shape
	floor_collision.position.y = -0.5
	floor.add_child(floor_collision)
	root.add_child(floor)
	player.reset_position(Vector3.UP * 0.02)
	await create_timer(0.2).timeout
	player.command_move_to(Vector3.FORWARD * 12.0)
	await physics_frame
	var cast_at := player.global_position
	player.animate_wand_cast(Vector3.RIGHT)
	await create_timer(0.13).timeout
	check(player.global_position.z < cast_at.z - 0.08 and player._casting_wand
		and is_equal_approx(player._visual_root.rotation.y, PI * 0.5),
		"On a flat floor, casting keeps the Slime moving along its click path while it faces the shot")
	await create_timer(0.2).timeout
	check(player.state == PlayerController.MoveState.MOVING and not player._casting_wand
		and is_equal_approx(absf(player._visual_root.rotation.y), PI),
		"The Slime keeps following the click path after the cast")
	floor.free()
	var session := CoopSession.new()
	check(session._accept_cast_arrival(2, 10_000), "The host accepts the first cast")
	check(not session._accept_cast_arrival(2, 10_100), "The host rejects a genuinely fast second cast")
	var next_cast := 10_000 + Inventory.WAND_CAST_COOLDOWN_MS
	check(session._accept_cast_arrival(2, next_cast - 50), "The host accepts a second cast that arrived 50 ms early")
	next_cast += Inventory.WAND_CAST_COOLDOWN_MS
	check(not session._accept_cast_arrival(2, next_cast - 150), "Repeated early packets cannot shorten the sustained cooldown")
	check(session._accept_cast_arrival(2, next_cast - 50), "The next cast on the same jittered schedule is accepted")
	check(session._accept_cast_arrival(3, 10_100), "Cast deadlines are independent for each peer")
	var game := GameRoot.new()
	var world := WorldController.new()
	world.world_container = Node3D.new()
	root.add_child(world.world_container)
	game.world_controller = world
	session.game = game
	var avatar := RemoteSlime.new()
	root.add_child(avatar)
	avatar.configure(session, 2, player)
	session.avatars[2] = avatar
	session._show_cast(2, Vector3.ZERO, Vector3.RIGHT, 3.0, Color.WHITE, false, 24.0, false, false, 0.75, 1.28)
	var bolt := world.world_container.get_child(0)
	check(bolt._gravity_strength == 0.75 and is_equal_approx(bolt._visual_scale, 1.28), "Remote bolt carries the cast's gravity strength and field scale")
	avatar.held_item.show_item("simple_wand")
	avatar.pose(Vector3.ZERO, GameConfig.SLIME_INITIAL_MASS, PI, 0.0)
	avatar.pose(Vector3.FORWARD * 3.0, GameConfig.SLIME_INITIAL_MASS, PI, 0.0)
	check(avatar._body_mesh.transform.is_equal_approx(gather_pose)
		and is_equal_approx(avatar.rotation.y, PI * 0.5)
		and world.world_container.get_child_count() == 1,
		"A remote cast reuses the gathering animation and holds aim across pose packets")
	avatar._process(PlayerController.ATTACK_ANIM_DURATION)
	check(is_equal_approx(absf(avatar.rotation.y), PI) and is_zero_approx(avatar._body_mesh.position.z)
		and avatar._body_mesh.rotation.x >= 0.09,
		"A moving remote Slime resumes its walk and movement facing after the cast")
	avatar.free()
	world.world_container.free()
	world.free()
	game.free()
	session.free()
	for node in [player, inventory, stats]:
		node.free()
	quit(int(failures > 0))

func _check_tool_picking() -> void:
	var world := WorldController.new()
	world.world_container = Node3D.new()
	root.add_child(world.world_container)
	world.world_container.add_child(world)
	var interaction := InteractionController.new()
	interaction.world_controller = world
	world.add_child(interaction)
	var rig := CameraRig.new()
	world.add_child(rig)
	for id: String in ["crude_axe", "refined_axe", "crude_pick", "refined_pick", "simple_wand", "ancient_wand"]:
		var drop := interaction.spawn_physical_item(ItemInstance.new(id), Vector3.ZERO)
		check(drop.get_world_aabb().position.y >= 0.0, "%s drops above the floor" % id)
		drop.freeze = true
		drop.rotation.x = PI * 0.5
		drop.position.y = drop.get_world_aabb().size.y * 0.5
		await physics_frame
		await physics_frame
		# Points 35 cm either side of the centre used to miss the ends of these tools.
		var head := rig.camera.unproject_position(drop.to_global(Vector3.UP * 0.35))
		var grip := rig.camera.unproject_position(drop.to_global(Vector3.DOWN * 0.35))
		check(rig.raycast_interactable(head).get("collider") == drop and rig.raycast_hover_frontmost(grip).get("collider") == drop,
			"%s lying flat can be clicked at the head and hovered at the grip" % id)
		drop.free()
	world.world_container.free()
