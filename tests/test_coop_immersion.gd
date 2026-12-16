extends SceneTree

const PORT := 29463
const Mix := preload("res://scripts/data/mixture.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var host := OS.get_cmdline_user_args().has("host")
	var game: GameRoot = preload("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	game.audio_synth.set_muted(true)
	game._start_new_run(false, 905217)
	while game.is_generating_world:
		await process_frame
	var session := game.get_node("CoopSession")
	var deadline := Time.get_ticks_msec() + 90000
	if host:
		if session.host_game(PORT) != OK:
			quit(1)
			return
		print("HOST LISTENING")
		var spring = get_first_node_in_group("liquid_springs")
		while Time.get_ticks_msec() < deadline and not spring.depleted:
			await process_frame
		print("Host depleted: ", spring.depleted)
		await create_timer(1.0).timeout
		quit(int(not spring.depleted))
		return
	session.join_game("127.0.0.1", PORT)
	while not session.avatars.has(1) or game.is_generating_world:
		if Time.get_ticks_msec() > deadline:
			quit(1)
			return
		await process_frame
	var spring = get_first_node_in_group("liquid_springs")
	var vial := ItemInstance.new("glass_vial")
	game.inventory.main_hand_item = vial
	game.player.reset_position(spring.global_position + Vector3.UP * 0.05)
	for i in 360:
		await physics_frame
		if spring.depleted:
			break
	await create_timer(0.25).timeout
	var ok: bool = spring.depleted and vial.get_contents_total_units() > 0.0 and vial.get_contents_total_units() < 3.0 and Mix.same_properties(vial.get_contents_unit_effects(), spring.properties)
	print("PASS" if ok else "FAIL", " client vessel and bathing share finite stock: ", vial.contents, " remaining ", spring.volume)
	quit(int(not ok))
