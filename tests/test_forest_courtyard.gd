extends SceneTree

const Court = preload("res://scripts/world/ancient_courtyard.gd")
const Chest = preload("res://scripts/world/treasure_chest.gd")

var failures := 0
var gen := BiomeWorldGenerator.new()
var court: Court
var map: RID
var player: PlayerController

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
	print("[PASS] " if ok else "[FAIL] ", label)

func _world(at: Vector2) -> Vector3:
	return court.root.to_global(court.local_ground(at, gen.sample_height))

func _flat(point: Vector3) -> Vector2:
	return Vector2(point.x, point.z)

func _frames(count: int) -> void:
	for i in count:
		await physics_frame

func _footprint(seed_value: int) -> void:
	var dry := true
	var stone := 0
	var open_ground := 0
	for x in range(-int(Court.RESERVE_HALF.x),int(Court.RESERVE_HALF.x)+1,2):
		for z in range(-int(Court.RESERVE_HALF.y),int(Court.RESERVE_HALF.y)+1,2):
			var local := Vector2(x,z)
			var p := court.frame*local
			if gen.get_turf_at(Vector3(p.x,0,p.y))==TurfMap.TurfType.STONE:
				stone+=1
			else:
				open_ground+=1
			if court.is_precinct(local):
				dry = dry and p.length()<WorldDefinition.WORLD_RADIUS-0.6 and gen.water_depth(p.x,p.y)==0
	_check(dry,"%s · generated precinct inside the world and above water"%seed_value)
	_check(stone>130 and open_ground>28,"%s · variable precinct leaves open grass within its outer bounds (%d stone, %d other probes)"%[seed_value,stone,open_ground])

func _module_point(label: String, offset := Vector3.ZERO) -> Vector2:
	var body: Node3D = court.root.get_node(label)
	return _flat(body.transform*offset)

func _gate_entry() -> Vector2:
	return _module_point("ApproachArch",Vector3.BACK*4.1)

func _layout_signature() -> String:
	var parts := PackedStringArray()
	for child in court.root.get_children():
		if child is StaticBody3D:
			parts.append("%s:%.3f,%.3f,%.3f"%[child.name,child.position.x,child.position.z,child.rotation.y])
	return "|".join(parts)

func _cross_module(label: String, approach: float, half_width: float) -> void:
	var center := _module_point(label)
	var direction := (_module_point(label,Vector3.FORWARD)-center).normalized()
	await _cross(label,center,direction,approach,half_width)

func _run() -> void:
	var level := Node3D.new()
	root.add_child(level)
	var previous := Vector2.INF
	var signatures := {}
	var furniture := {}
	var module_sets := {}
	var gate_positions := {}
	var flank_positions := {}
	var unique_layouts := {}
	for seed_value in [779340, 364798, 180301, 905217, 211157]:
		gen.configure(WorldDefinition.create_world_a(seed_value), seed_value)
		court = gen.courtyard
		_check(court.origin != previous and court.origin.length() > 34.0, "Seed %d picks a remote courtyard" % seed_value)
		previous = court.origin
		_footprint(seed_value)
		court.build(level,gen.sample_height)
		var names := PackedStringArray()
		for child in court.root.get_children():
			if not str(child.name).begins_with("Rubble"):
				names.append(str(child.name))
		module_sets["/".join(names)] = true
		gate_positions[_module_point("ApproachArch").round()] = true
		if court.root.has_node("SidePostern"):
			flank_positions[signf(_module_point("SidePostern").x)] = true
		var levels := gen.ruin_relief.levels.values()
		_check(levels.has(-2) and levels.has(1),"%s · fissure and raised banks contain genuine stepped cells"%seed_value)
		var stable := true
		for socket: Vector2 in [Court.CHEST,Court.ALTAR,Court.BACK,Court.GATE,Court.PLATE,Court.PATROLLER]:
			stable = stable and gen.ruin_relief.surface_level(court.frame*socket)==0
		_check(stable, "%s · functional sockets sit on level foundations"%seed_value)
		var chest_count := 1 + court.chest_sockets.size()
		var trap_count := 2 + court.trap_sockets.size()
		var extensions := 0
		for child in court.root.get_children():
			if child.name.begins_with("WaysideShelter") or child.name.begins_with("OuterWatchtower"):
				extensions += 1
		_check(chest_count in range(2, 5) and trap_count in range(5, 8) and extensions >= 2,
				"%d · %d chests, %d traps and %d extra buildings" % [seed_value, chest_count, trap_count, extensions])
		furniture[seed_value] = [court.chest_sockets.duplicate(), court.trap_sockets.duplicate()]
		var signature := _layout_signature()
		unique_layouts[signature] = true
		signatures[seed_value] = signature
		court.root.free()
	_check(module_sets.size()>=3 and gate_positions.size()>=3 and unique_layouts.size()==5,
			"Across five seeds the primary gates move and surviving architectural wings differ")
	_check(flank_positions.size()==2, "A roofed side precinct can survive on either side of the sanctuary")

	var args := OS.get_cmdline_user_args()
	var replay_seed := args[0].to_int() if not args.is_empty() else 779340
	gen.configure(WorldDefinition.create_world_a(replay_seed),replay_seed)
	var world := gen.build_world_sync(level, null, true)
	court = gen.courtyard
	map = court.root.get_world_3d().navigation_map
	var deadline := Time.get_ticks_msec() + 10000
	while NavigationServer3D.map_get_iteration_id(map) < 2 and Time.get_ticks_msec() < deadline:
		await physics_frame
	await _frames(4)
	if signatures.has(replay_seed):
		_check(_layout_signature().begins_with(signatures[replay_seed]), "Identical seed rebuilds the same architecture before adding gameplay sockets")
		_check(furniture[replay_seed] == [court.chest_sockets, court.trap_sockets], "Same seed rebuilds chest and trap locations")
	_landmarks()
	_relief_collision()
	_gameplay(world)
	# Measure architecture and landing clearance without a roaming enemy launching the player.
	for enemy in get_nodes_in_group("enemies"):
		enemy.set_physics_process(false)
	# Force separate traversals through the actual entrance planes, so a navmesh
	# detour around an impassable but visually open arch cannot satisfy the test.
	player = preload("res://scenes/player/player.tscn").instantiate()
	level.add_child(player)
	await _cross_module("ApproachArch",3.5,2.6)
	await _cross_module("GalleryArch",2.8,2.35)
	if court.root.has_node("SidePostern"):
		await _cross_module("SidePostern",3.1,1.65)
	await _reach_altar()
	await _jump_fissure()
	level.free()
	quit(1 if failures else 0)

func _roof_height(at: Vector2) -> float:
	var base := _world(at)
	var query := PhysicsRayQueryParameters3D.create(base + Vector3.UP * 18.0, base + Vector3.UP * 2.0, 2)
	var hit := court.root.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty() or not hit.collider is StaticBody3D or hit.collider.get_collision_layer_value(5):
		return 0.0
	return hit.position.y - base.y

func _landmarks() -> void:
	var arch := _roof_height(_module_point("ApproachArch"))
	var nave := _roof_height(_module_point("GalleryArch"))
	_check(arch>6.5 and nave>11.0,"Generated gatehouse and principal nave are physical landmarks")
	for tower in ["WestGateTower","EastGateTower","EastArchiveTower","WestArchiveTower"]:
		if court.root.has_node(tower):
			_check(_roof_height(_module_point(tower))>8,"%s is a full-height tower in this layout"%tower)
	var roof := "SanctumBarrelRoof"
	_check(_roof_height(_module_point(roof,Vector3(0.25,0,-2.20)))>8.0 and _roof_height(_module_point(roof,Vector3(0.25,0,2.6)))<1.0,
			"The surviving stone vault has a covered interior and actual collapse")
	if court.root.has_node("WestWalkBrokenRoof"):
		_check(_roof_height(_module_point("WestWalkBrokenRoof",Vector3(0.3,0,-1.85)))>4.0,
				"Side precinct has a roof over the generated aisle")

func _relief_collision() -> void:
	var relief := gen.ruin_relief
	var space := court.root.get_world_3d().direct_space_state
	var probes := 0
	var wall_edges := 0
	var floors_ok := true
	var walls_ok := true
	for cell: Vector2i in relief.levels:
		var level := int(relief.levels[cell])
		var low := INF
		var high := -INF
		var patches := relief.pieces(cell)
		for patch: PackedVector2Array in patches:
			# Probe all four quarters away from triangulation seams.
			var p := patch[0]*0.21+patch[1]*0.28+patch[2]*0.24+patch[3]*0.27
			var h := gen.sample_height(p.x,p.y)
			var ray := PhysicsRayQueryParameters3D.create(Vector3(p.x,h+4.5,p.y),Vector3(p.x,h-4.5,p.y),1)
			var hit := space.intersect_ray(ray)
			floors_ok = floors_ok and not hit.is_empty() and absf(hit.position.y-h)<0.002 and hit.normal.y>0.99998
			if not hit.is_empty():
				low = minf(low,hit.position.y)
				high = maxf(high,hit.position.y)
			probes+=1
		floors_ok = floors_ok and high-low<0.002
		for side in 4:
			var other_level := int(relief.levels.get(cell+relief.NEIGHBORS[side],0))
			if other_level==level or (other_level!=0 and level>other_level):
				continue
			var piece: PackedVector2Array = patches[[0,1,3,2][side]]
			var a := piece[side]
			var b := piece[(side+1)%4]
			var mid := a.lerp(b,0.42)
			# Piece winding is clockwise in the world XZ plane. Orthogonal
			# probes sample the actual two decks on this deformed shared edge.
			var outside := Vector2((b-a).y,-(b-a).x).normalized()
			var inner := mid-outside*0.14
			var outer := mid+outside*0.14
			var bottom := Vector3(inner.x,gen.sample_height(inner.x,inner.y),inner.y)
			var top := Vector3(outer.x,gen.sample_height(outer.x,outer.y),outer.y)
			if other_level<level:
				var swap := top
				top=bottom
				bottom=swap
			walls_ok = walls_ok and absf(top.y-bottom.y-1.0)<0.004
			# All three rays must encounter the same vertical wall, including
			# one near the floor and another just below the upper deck.
			for fraction: float in [0.14,0.51,0.85]:
				var height := lerpf(bottom.y,top.y,fraction)
				var ray := PhysicsRayQueryParameters3D.create(Vector3(bottom.x,height,bottom.z),Vector3(top.x,height,top.z),1)
				var hit := space.intersect_ray(ray)
				walls_ok = walls_ok and not hit.is_empty() and absf(hit.normal.y)<0.015 and _flat(hit.position).distance_to(mid)<0.025
			wall_edges+=1
	_check(probes==relief.levels.size()*4 and probes>0 and floors_ok,
			"Layer-one collision agrees with height sampling at all %d floor probes; each block top is flat"%probes)
	_check(wall_edges>0 and walls_ok,"%d tier edges each rise exactly 1 m and have vertical collision at three heights"%wall_edges)

func _gameplay(world: Node3D) -> void:
	var counts := {}
	for node in get_nodes_in_group("resource_nodes"):
		# Sector scatter can supply the same ores and thorns outside districts.
		if node.item_id != "mat_parts" and not node.name.begins_with("ForestPatch"):
			continue
		counts[node.item_id] = int(counts.get(node.item_id, 0)) + 1
	_check(counts.get("mat_parts", 0) >= gen.courtyards.size()
			and counts.get("mat_metal", 0) == 3 * gen.world_def.field_count(gen.stats.field_area_m2, WorldDefinition.ORE_DISTRICTS_PER_HA)
			and counts.get("mat_fiber", 0) == 2 * gen.world_def.field_count(gen.stats.field_area_m2, WorldDefinition.THORN_DISTRICTS_PER_HA),
			"Wrecks, ore districts and rare thorns spawn")
	_check(not world.has_node("GroundPickups/StarterPebble0") and world.has_node("Resources/StarterMatWood"),
			"Starter wood remains available and the base has no guaranteed pebbles")
	_check(gen.stats.get("unstable_trees", 0) > 0, "Trap trees remain outside the landing clearing")
	_check(not get_nodes_in_group("enemies").is_empty(), "A patroller inhabits the ruins")
	var entry := _world(_gate_entry())
	for at: Vector2 in [Court.ALTAR, Court.CHEST, Court.BACK, Court.PLATE]:
		var dest := _world(at)
		var interact := at != Court.PLATE
		var target: Vector3 = dest + court.root.global_basis.z * (1.25 if interact else 0.0)
		target.y = gen.sample_height(target.x, target.z)
		var nav_point := NavigationServer3D.map_get_closest_point(map, target)
		var path := NavigationServer3D.map_get_path(map, entry, nav_point, true)
		var reachable := path.size() >= 2 and nav_point.distance_to(target) < 0.75 and path[-1].distance_to(nav_point) < 0.35
		if interact:
			var ray := PhysicsRayQueryParameters3D.create(dest + Vector3.UP * 3.5, dest + Vector3.DOWN * 0.15, 16)
			var hit := court.root.get_world_3d().direct_space_state.intersect_ray(ray)
			var actor: Node3D = hit.get("collider")
			if at == Court.ALTAR:
				reachable = reachable and actor != null and actor.is_in_group("cognition_altars")
			elif at == Court.CHEST:
				reachable = reachable and actor is Chest
			else:
				reachable = reachable and actor is ResourceNode and actor.item_id == "mat_parts"
			if reachable:
				var reach := GameConfig.INTERACT_DISTANCE + float(actor.get_meta("interact_radius_bonus", 0.0))
				reachable = _flat(path[-1] - actor.global_position).length() <= reach
		_check(reachable, "From outside the gate, walkable terrain reaches the gameplay socket at %s%s" % [at, " within interaction range" if interact else ""])

	for at: Vector2 in court.chest_sockets + court.trap_sockets:
		var socket := _world(at)
		var reachable := false
		for direction: Vector2 in [Vector2.ZERO, Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
			var approach := _world(at + direction * 1.0)
			var nav_point := NavigationServer3D.map_get_closest_point(map, approach)
			var path := NavigationServer3D.map_get_path(map, entry, nav_point, true)
			if path.size() >= 2 and nav_point.distance_to(approach) < 0.6 and path[-1].distance_to(socket) < 1.6:
				reachable = true
				break
		_check(reachable, "A route from the gate reaches the added socket at %s" % at)

func _cross(label: String, opening: Vector2, direction: Vector2, approach: float, half_width: float) -> void:
	var start := _world(opening - direction * approach)
	var goal := _world(opening + direction * approach)
	player.reset_position(start + Vector3.UP * 0.08)
	await _frames(30)
	player.command_move_to(goal)
	var traversed := false
	var grounded := true
	var previous := _flat(court.root.to_local(player.global_position)) - opening
	for i in 300:
		await physics_frame
		var p := _flat(court.root.to_local(player.global_position)) - opening
		if previous.dot(direction) <= 0 and p.dot(direction) >= 0 and absf(p.dot(direction.orthogonal())) < half_width:
			traversed = true
			grounded = absf(player.global_position.y - gen.sample_height(player.global_position.x, player.global_position.z)) < 0.25
		if _flat(player.global_position - goal).length() < 0.32:
			break
		previous = p
	var error := _flat(player.global_position - goal).length()
	_check(traversed and grounded and error < 0.35, "Slime walks through %s on one click (destination error %.2f m)" % [label, error])

func _reach_altar() -> void:
	var altar := court.root.get_node_or_null("CognitionAltar") as Node3D
	if altar == null:
		_check(false, "Functional altar present for interaction walk")
		return
	var reached: Array[Node3D] = []
	var collect := func(target: Node3D): reached.append(target)
	player.interact_target_reached.connect(collect)
	player.reset_position(_world(_gate_entry()) + Vector3.UP * 0.08)
	await _frames(25)
	player.command_interact_with(altar)
	for i in 750:
		await physics_frame
		if not reached.is_empty():
			break
	player.interact_target_reached.disconnect(collect)
	var distance := _flat(player.global_position - altar.global_position).length()
	_check(reached.size() == 1 and reached[0] == altar and distance <= GameConfig.INTERACT_DISTANCE + 0.36,
			"A single altar command walks the Slime all the way from outside the gate to interaction range (%.2f m)" % distance)

func _jump_fissure() -> void:
	# Find actual opposite lips of a generated narrow section. The southern
	# nose changes with the underlying world-oriented block grid and seed.
	var launch := Vector2.INF
	var far_lip := Vector2.ZERO
	for z: float in [0.4,0.8,1.2,1.6,2.0,2.4,2.8,-0.2]:
		var left := INF
		var right := -INF
		for i in 42:
			var x := -11.0+i*0.2
			if gen.ruin_relief.surface_level(court.frame*Vector2(x,z))<0:
				left = minf(left,x)
				right = maxf(right,x)
		var candidate := Vector2(left-0.95,z)
		if right-left>0.65 and right-left<3.45 and candidate.distance_to(Court.SPRING)>1.9:
			launch = candidate
			far_lip = Vector2(right+0.65,z)
			break
	if launch==Vector2.INF:
		_check(false,"At least one charged-jump crossing exists across a real depression")
		return
	var start := _world(launch)
	player.reset_position(start+Vector3.UP*0.08)
	await _frames(35)
	player.handle_space_pressed(_world(far_lip))
	await _frames(68)
	player.handle_space_released()
	var peak := player.global_position.y
	var passed_over_pit := false
	var landed := false
	for i in 150:
		await physics_frame
		peak = maxf(peak,player.global_position.y)
		var xy := _flat(player.global_position)
		if gen.ruin_relief.surface_level(xy)<0 and player.global_position.y>start.y+0.25:
			passed_over_pit = true
		elif passed_over_pit and player.is_on_floor() and court.root.to_local(player.global_position).x>far_lip.x-0.5 and gen.ruin_relief.surface_level(xy)==0:
			landed = true
			break
	var end := _flat(court.root.to_local(player.global_position))
	var level := gen.ruin_relief.surface_level(_flat(player.global_position))
	_check(passed_over_pit and peak>start.y+1.0 and landed,
			"Charged jump travels above real pit to the opposite lip (%s → %s, landed %s, Δy %.2f, above pit %s, level %d, on floor %s)"%[launch,far_lip,end,peak-start.y,passed_over_pit,level,player.is_on_floor()])
