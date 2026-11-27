class_name ItemInstance
extends RefCounted

static var _next_uid: int = 1

var uid: int = 0
var item_id: String = ""
var count: int = 1
var durability: float = 100.0 # 0..100 (for materials: quality/integrity; for equipment: durability)

# Container contents: { item_id: float_units } — supports mixing multiple ground outputs!
var contents: Dictionary = {}

func _init(p_item_id: String = "", p_count: int = 1, p_durability: float = 100.0, p_contents: Dictionary = {}) -> void:
	uid = _next_uid
	_next_uid += 1
	item_id = p_item_id
	count = maxi(p_count, 0)
	durability = clampf(p_durability, 0.0, 100.0)
	contents = p_contents.duplicate(true)

func get_def() -> ItemDefinition:
	return ItemDatabase.get_item(item_id)

func get_contents_total_units() -> float:
	var total := 0.0
	for v in contents.values():
		total += float(v)
	return total

func get_container_capacity() -> float:
	var def := get_def()
	if def == null or not def.is_container:
		return 0.0
	return def.container_capacity

func get_contents_mass() -> float:
	var m := 0.0
	for cid in contents.keys():
		var cdef := ItemDatabase.get_item(String(cid))
		if cdef != null:
			m += cdef.mass_kg * float(contents[cid])
	return m

func get_total_mass() -> float:
	var def := get_def()
	if def == null:
		return 0.0
	return def.mass_kg * float(count) + get_contents_mass()

func get_total_volume() -> float:
	var def := get_def()
	if def == null:
		return 0.0
	return def.volume_units * float(count)

func is_mixed_contents() -> bool:
	var non_zero := 0
	for v in contents.values():
		if float(v) > 0.001:
			non_zero += 1
	return non_zero > 1

# Adds `amount` units of `content_id` into this container.
# Existing contents remain and mix permanently; excess beyond capacity overflows and is lost!
# Returns { "added": float, "overflow": float, "mixed": bool }.
func add_to_container(content_id: String, amount: float) -> Dictionary:
	var cap := get_container_capacity()
	if cap <= 0.0 or amount <= 0.0:
		return {"added": 0.0, "overflow": amount, "mixed": is_mixed_contents()}
	var used := get_contents_total_units()
	var space := maxf(0.0, cap - used)
	var added := minf(space, amount)
	var overflow := maxf(0.0, amount - added)
	if added > 0.0001:
		contents[content_id] = float(contents.get(content_id, 0.0)) + added
	return {"added": added, "overflow": overflow, "mixed": is_mixed_contents()}

func empty_container() -> void:
	contents.clear()

func get_contents_summary() -> String:
	if contents.is_empty():
		return "空"
	var parts: Array[String] = []
	for cid in contents.keys():
		var amt := float(contents[cid])
		if amt <= 0.001:
			continue
		var cid_str := String(cid)
		var cdef := ItemDatabase.get_item(cid_str)
		var nm := "未知药液" if not RecipeUnlockManager.is_product_known(cid_str) else (cdef.display_name if cdef != null else cid_str)
		parts.append("%s %.1f" % [nm, amt])
	if parts.is_empty():
		return "空"
	var prefix := "[混合] " if parts.size() > 1 else ""
	return prefix + " + ".join(parts)

func can_stack_with(other: ItemInstance) -> bool:
	if other == null or other.item_id != item_id:
		return false
	var def := get_def()
	if def != null and (def.is_container or def.is_mortar_tool or def.max_stack <= 1):
		return false
	if not contents.is_empty() or not other.contents.is_empty():
		return false
	return absf(other.durability - durability) < 0.01

func duplicate_split(split_count: int) -> ItemInstance:
	var actual := mini(split_count, count)
	if actual <= 0:
		return null
	count -= actual
	var copied_contents := {}
	if count == 0 and not contents.is_empty():
		copied_contents = contents.duplicate(true)
		contents.clear()
	return ItemInstance.new(item_id, actual, durability, copied_contents)
