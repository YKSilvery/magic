extends RefCounted
## Measure gaps between enemies first, then include randomized rewards
## for lamp placement. Resource deposits have their own coverage field.
const Coverage = preload("res://scripts/world/route_coverage.gd")
const Chest = preload("res://scripts/world/treasure_chest.gd")
const Floatstone = preload("res://scripts/world/crystal_floatstone.gd")
const Patroller = preload("res://scripts/world/ancient_patroller.gd")

var _field: Coverage
var _radius: float
var _enemies := PackedVector2Array()
var _rewards := PackedVector2Array()


func _init(seed_value: int, radius: float, nodes: Array[Dictionary], edges: Array[Dictionary], props: Node3D) -> void:
	_radius = radius
	var ids: Array[int] = []
	for i in edges.size():
		if edges[i].to_id >= 0:
			ids.append(i)
	_field = Coverage.new(seed_value, radius, nodes, edges, ids, null, null)
	for obj in props.find_children("*", "Node3D", true, false):
		if obj is Chest and not obj.is_starter_chest:
			_rewards.append(Coverage.position_in(props, obj))
		elif obj is Floatstone or obj is Patroller or obj is GiantSporeFlower \
				or obj is AncientLaserPillar or obj is GiantFrog or obj is BubbleFlower:
			register(Coverage.position_in(props, obj))


func register_reward(p: Vector2) -> void:
	_rewards.append(p)


func register(p: Vector2) -> void:
	_enemies.append(p)
	_field.cover(p)


# Area-uniform candidates have E[(r/R)^2] = 1/2 on a disk. Increase
# odds toward the rim without changing the number of grassland slots.
static func depth_weight(r: float, radius: float) -> float:
	var d := clampf(r / radius, 0.0, 1.0)
	return 0.61 + 0.96 * d * d


func weight(p: Vector2) -> float:
	var nearest := INF
	for enemy in _enemies:
		nearest = minf(nearest, p.distance_squared_to(enemy))
	if nearest < 16.0 * 16.0:
		return 0.0
	var reward := INF
	for site in _rewards:
		reward = minf(reward, p.distance_squared_to(site))
	# Leave space to approach a chest without drawing a second guard.
	if reward < 13.0 * 13.0:
		return 0.0
	var distance := sqrt(minf(nearest, reward))
	var link := smoothstep(16.0, 23.0, distance) * (1.0 - smoothstep(35.0, 49.0, distance))
	var gain := _field.encounter_gain(p)
	return depth_weight(p.length(), _radius) * (0.14 + 0.40 * link + 7.5 * gain * (0.55 + link))


# Independent exponential keys sample valid habitat candidates without
# sorting them or turning a preferred distance into a hard ring.
func draw_key(p: Vector2, rng: RandomNumberGenerator) -> float:
	var w := weight(p)
	return -log(maxf(1e-8, rng.randf())) / w if w > 0.0 else INF


# Choose a point on the existing shoreline, never move an amphibian away
# from its own pond. Keep space between groups and avoid stacking attacks.
func shore_key(p: Vector2, rng: RandomNumberGenerator) -> float:
	var nearest := INF
	for enemy in _enemies:
		nearest = minf(nearest, p.distance_squared_to(enemy))
	if nearest < 6.0 * 6.0:
		return INF
	var space := 0.08 + smoothstep(36.0, 400.0, nearest)
	var gain := _field.encounter_gain(p)
	return -log(maxf(1e-8, rng.randf())) / (space * (0.18 + gain * gain * 4.0))


# Move only the cache variant among normal lamps. Preserve the number of
# random drops, the other variants and at least one opening special lamp.
func distribute_caches(nodes: Array[Dictionary], seed_value: int) -> void:
	# Chest clearance still applies to enemies, but only rewards count
	# chests as coverage of a stretch of road.
	for reward in _rewards:
		_field.cover(reward)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value ^ 0x43414348
	var pool: Array[int] = []
	var count := 0
	var opening := false
	for i in nodes.size():
		var lamp := nodes[i]
		if lamp.variant == "cache":
			count += 1
			lamp.variant = "normal"
		if lamp.variant == "normal":
			pool.append(i)
		elif lamp.depth <= 1:
			opening = true
	for slot in count:
		var best := -1
		var low := INF
		for i in pool:
			var lamp := nodes[i]
			if slot == 0 and not opening and lamp.depth > 1:
				continue
			var p: Vector2 = lamp.pos2d
			var gap := _field.encounter_gain(p)
			var fork := 0.35 + minf(3.0, lamp.children.size())
			var links := _field.lamp_links(nodes, i)
			var approach := 1.0 + 16.0 * exp(-p.length() / 65.0)
			var key := -log(maxf(1e-8, rng.randf())) / ((0.11 + gap + 4.6 * links) * fork * approach)
			if key < low:
				best = i
				low = key
		if best < 0:
			best = pool.front()
		nodes[best].variant = "cache"
		pool.erase(best)
		_field.cover(nodes[best].pos2d)
