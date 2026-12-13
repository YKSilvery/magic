extends RefCounted

# Lightweight global stimulus broadcast bus (SOUND / SCENT / LIGHT / HAZARD).
# Zero per-frame idle cost: expired stimuli are pruned lazily on emit/query.

const SOUND := "sound"
const SCENT := "scent"
const LIGHT := "light"
const HAZARD := "hazard"

const MAX_ACTIVE := 64

static var _entries: Array[Dictionary] = []
static var _sim_clock: float = -1.0


static func _now_sec() -> float:
	if _sim_clock >= 0.0:
		return _sim_clock
	return float(Time.get_ticks_msec()) * 0.001


# Optional deterministic clock override for headless unit tests (pass < 0 to restore real time).
static func set_test_clock(seconds: float) -> void:
	_sim_clock = seconds


static func clear() -> void:
	_entries.clear()


static func emit(
	kind: String,
	world_pos: Vector3,
	radius: float = 10.0,
	strength: float = 1.0,
	duration: float = 1.5,
	source: Node = null
) -> void:
	if kind.is_empty() or radius <= 0.0 or duration <= 0.0:
		return
	var now := _now_sec()
	_prune(now)
	if _entries.size() >= MAX_ACTIVE:
		_entries.pop_front()
	_entries.append({
		"kind": kind,
		"position": world_pos,
		"radius": radius,
		"strength": maxf(0.05, strength),
		"born": now,
		"expires": now + duration,
		"source": source if is_instance_valid(source) else null,
	})


static func query(world_pos: Vector3, max_radius: float = 20.0, kinds: Array = []) -> Array[Dictionary]:
	var now := _now_sec()
	_prune(now)
	var out: Array[Dictionary] = []
	for e in _entries:
		if not kinds.is_empty() and not (String(e["kind"]) in kinds):
			continue
		var dist := world_pos.distance_to(e["position"] as Vector3)
		var eff_radius := minf(float(e["radius"]), max_radius) if max_radius > 0.0 else float(e["radius"])
		if dist <= eff_radius:
			var raw_src: Variant = e.get("source", null)
			if raw_src != null and not is_instance_valid(raw_src):
				e["source"] = null
			var copy := e.duplicate()
			copy["distance"] = dist
			out.append(copy)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["distance"]) < float(b["distance"])
	)
	return out


static func nearest(world_pos: Vector3, max_radius: float = 20.0, kinds: Array = []) -> Dictionary:
	var hits := query(world_pos, max_radius, kinds)
	return hits[0] if not hits.is_empty() else {}


static func _prune(now: float) -> void:
	for i in range(_entries.size() - 1, -1, -1):
		if float(_entries[i]["expires"]) <= now:
			_entries.remove_at(i)
