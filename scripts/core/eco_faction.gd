extends RefCounted

# Lightweight ecosystem faction registry & relation helper.
# Keeps creature alliances and hostilities decoupled from hardcoded node-type checks.

const PLAYER := "player"
const FAUNA := "fauna"
const FLORA := "flora"
const ANCIENT := "ancient"

const META_KEY := &"eco_faction"


static func set_faction(node: Node, faction: String) -> void:
	if node == null or not is_instance_valid(node):
		return
	node.set_meta(META_KEY, faction)


static func get_faction(node: Node) -> String:
	if node == null or not is_instance_valid(node):
		return ""
	if node.has_meta(META_KEY):
		return String(node.get_meta(META_KEY))
	if node.is_in_group("player"):
		return PLAYER
	return ""


static func is_ally(a: Node, b: Node) -> bool:
	var fa := get_faction(a)
	var fb := get_faction(b)
	return not fa.is_empty() and fa == fb


static func is_hostile(a: Node, b: Node) -> bool:
	var fa := get_faction(a)
	var fb := get_faction(b)
	if fa.is_empty() or fb.is_empty() or fa == fb:
		return false
	# Ancient constructs repel all living things.
	if fa == ANCIENT or fb == ANCIENT:
		return true
	# Territorial flora (BubbleFlower, GiantFrog) harasses players & intruding fauna.
	if (fa == FLORA and (fb == PLAYER or fb == FAUNA)) or (fb == FLORA and (fa == PLAYER or fa == FAUNA)):
		return true
	return false
