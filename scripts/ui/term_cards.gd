extends Node2D

# A non-Control parent keeps notes out of the main PanelContainer's minimum size.
const Terms = preload("res://scripts/ui/term_database.gd")
const Style = preload("res://scripts/ui/ui_panel_style.gd")
const GAP := 6.0
const WIDTH := 294.0
var ids: Array = []
var cards: Array[Panel] = []
var extent := Vector2.ZERO
var vertical := false

func _make_card() -> Panel:
	var card := Panel.new()
	card.theme = Style.get_pixel_theme()
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_theme_stylebox_override("panel", Style.make_chamfer_panel(2, 2, Style.TIP_BG, Style.TIP_BG, 0, 0))
	add_child(card)
	var icon := TextureRect.new()
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.position = Vector2(10, 6)
	icon.size = Vector2(20, 20)
	card.add_child(icon)
	for title in [true, false]:
		var label := Label.new()
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.add_theme_font_size_override("font_size", 16 if title else 15)
		label.add_theme_color_override("font_color", Style.TIP_TEXT)
		label.position = Vector2(36, 5) if title else Vector2(10, 29)
		if not title:
			label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		card.add_child(label)
	cards.append(card)
	return card

func set_terms(keys: Array, area: Vector2, main: Vector2) -> float:
	ids = keys
	visible = not ids.is_empty()
	extent = Vector2.ZERO
	vertical = false
	for i in range(ids.size(), cards.size()):
		cards[i].hide()
	if ids.is_empty():
		return minf(1.0, minf(area.x / main.x, area.y / main.y))
	var width := minf(WIDTH, maxf(240, area.x - main.x - GAP))
	var tallest := 0.0
	for i in ids.size():
		var term := Terms.lookup(ids[i])
		var card := cards[i] if i < cards.size() else _make_card()
		card.show()
		var icon := card.get_child(0) as TextureRect
		var title := card.get_child(1) as Label
		var body := card.get_child(2) as Label
		icon.texture = Style.Icons.get_icon(term.icon)
		title.text = term.title
		title.add_theme_color_override("font_color", Terms.ink(term))
		body.text = term.description
		body.size = Vector2(width - 20, 0)
		card.size = Vector2(width, body.position.y + body.get_minimum_size().y + 7)
		tallest = maxf(tallest, card.size.y)
	# Prefer a single adjacent column. For unusually many properties, choose the
	# column count and orientation that retain the largest readable font size.
	var best := 0.0
	var best_positions: Array[Vector2] = []
	for columns in range(1, ids.size() + 1):
		var positions: Array[Vector2] = []
		var heights: Array[float] = []
		heights.resize(columns)
		for i in ids.size():
			var col := heights.find(heights.min())
			positions.append(Vector2(col * (width + GAP), heights[col]))
			heights[col] += cards[i].size.y + GAP
		var block := Vector2(columns * (width + GAP) - GAP, heights.max() - GAP)
		for below in [false, true]:
			var total := Vector2(main.x + GAP + block.x, maxf(main.y, block.y))
			if below:
				total = Vector2(maxf(main.x, block.x), main.y + GAP + block.y)
			# A full-height grid needs room to slide one row past the pointer.
			# Reserve it once so moving between rows doesn't change the zoom.
			if below or (columns > 1 and block.y > area.y * 0.6):
				total.y += tallest + GAP
			var ratio := minf(1.0, minf(area.x / total.x, area.y / total.y))
			if ratio > best:
				best = ratio
				best_positions = positions
				vertical = below
				extent = block
		if best >= 1.0:
			break
	for i in ids.size():
		cards[i].position = best_positions[i]
	return best

# Return the main card origin. Align the notes independently on the other
# axis so a tall column can move up without displacing a short main card.
func place(origin: Vector2, main: Vector2, area: Rect2, cursor: Vector2) -> Vector2:
	origin = origin.clamp(area.position, area.end - main)
	if not visible:
		return origin
	var axis := 1 if vertical else 0
	var other := 1 - axis
	var note := origin
	var after := area.end[axis] - origin[axis] - main[axis]
	var before := origin[axis] - area.position[axis]
	var needed := extent[axis] + GAP
	var forward := after >= needed or (before < needed and after >= before)
	if forward:
		origin[axis] = minf(origin[axis], area.end[axis] - needed - main[axis])
		note[axis] = origin[axis] + main[axis] + GAP
	else:
		origin[axis] = maxf(origin[axis], area.position[axis] + needed)
		note[axis] = origin[axis] - needed
	note[other] = clampf(origin[other], area.position[other], area.end[other] - extent[other])
	# Keep the primary card next to the hovered object whenever the group fits.
	var clearance := 14.0
	if area.has_point(cursor) and cursor[axis] + clearance + main[axis] + needed <= area.end[axis]:
		origin[axis] = cursor[axis] + clearance
		note[axis] = origin[axis] + main[axis] + GAP
	elif area.has_point(cursor) and cursor[axis] - clearance - main[axis] - needed >= area.position[axis]:
		origin[axis] = cursor[axis] - clearance - main[axis]
		note[axis] = origin[axis] - needed
	# When neither side fits, straddle the pointer. Try both orders before
	# moving a tall column to put a gap between its cards under the pointer.
	if Rect2(origin, main).has_point(cursor) or Rect2(note, extent).has_point(cursor):
		var seam := cursor[axis] - GAP * 0.5
		for first_main in [forward, not forward]:
			var first := main if first_main else extent
			var last := extent if first_main else main
			if seam >= area.position[axis] + first[axis] and seam + GAP + last[axis] <= area.end[axis]:
				origin[axis] = seam - first[axis] if first_main else seam + GAP
				note[axis] = seam + GAP if first_main else seam - first[axis]
				break
	if Rect2(origin, main).has_point(cursor):
		# Move the main card along the free axis, or put it on the opposite end.
		if cursor[other] + GAP + main[other] <= area.end[other]:
			origin[other] = cursor[other] + GAP
		elif cursor[other] - GAP - main[other] >= area.position[other]:
			origin[other] = cursor[other] - GAP - main[other]
		elif origin[axis] < note[axis]:
			origin[axis] = area.end[axis] - main[axis]
			note[axis] = origin[axis] - needed
		else:
			origin[axis] = area.position[axis]
			note[axis] = origin[axis] + main[axis] + GAP
	if vertical and Rect2(note, extent).has_point(cursor):
		if cursor.x + GAP + extent.x <= area.end.x:
			note.x = cursor.x + GAP
		elif cursor.x - GAP - extent.x >= area.position.x:
			note.x = cursor.x - GAP - extent.x
	if Rect2(note, extent).has_point(cursor):
		var local := cursor - note
		for i in ids.size():
			var rect := cards[i].get_rect()
			if not rect.has_point(local):
				continue
			for edge in [rect.position.y - GAP * 0.5, rect.end.y + GAP * 0.5]:
				var y: float = cursor.y - edge
				if y < area.position.y or y + extent.y > area.end.y:
					continue
				# In a vertical stack the main card can move with the column.
				if vertical:
					var above := origin.y < note.y
					var top := minf(origin.y, y - main.y - GAP) if above else maxf(origin.y, y + extent.y + GAP)
					if top < area.position.y or top + main.y > area.end.y:
						continue
					origin.y = top
				note.y = y
				break
			break
	position = note - origin
	return origin
