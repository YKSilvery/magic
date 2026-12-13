class_name PixelCursor
extends RefCounted

const Icons := preload("res://scripts/ui/pixel_icons.gd")
const META_PATH := "res://assets/ui/icons/meta.json"
const SIZE := 32
const SCALE := 2
const DEFAULT_ARROW_HOTSPOT := Vector2(2, 2)
const DEFAULT_HAND_HOTSPOT := Vector2(10, 2)

const PALETTE := {
	"K": Color("#152722"),
	"C": Color("#f4eed8"),
	"S": Color("#c4cfb8"),
	"M": Color("#bde0a2"),
}

const ARROW_GRID: PackedStringArray = [
	"K..........",
	"KK.........",
	"KCK........",
	"KCCK.......",
	"KCCCK......",
	"KCCCCK.....",
	"KCCCCCK....",
	"KCCCCCCK...",
	"KCCCCCCCK..",
	"KCCCSKKKK..",
	"KCCKKSK....",
	"KK..KCK....",
	"K...KCK....",
	"....KKK....",
]

const HAND_GRID: PackedStringArray = [
	"...KKK......",
	"...KCK......",
	"...KCK......",
	"...KCKKK....",
	"...KCKCKK...",
	".KKKCKCKCK..",
	"KCKKCCKCKCK.",
	"KCCKCCCCCCK.",
	".KCCCCCCCCK.",
	".KCCCCCCCCK.",
	"..KCCCCCCK..",
	"..KSMMMMSK..",
	"...KKKKKK...",
]

static var _arrow_tex: ImageTexture = null
static var _hand_tex: ImageTexture = null

static func build_fallback_arrow_image_32() -> Image:
	return _build_grid_image_32(ARROW_GRID, SCALE, Vector2i(2, 2))

static func build_fallback_hand_image_32() -> Image:
	return _build_grid_image_32(HAND_GRID, SCALE, Vector2i(2, 2))

static func build_arrow_texture() -> ImageTexture:
	if _arrow_tex == null:
		_arrow_tex = _load_cursor_texture("cursor_arrow", build_fallback_arrow_image_32())
	return _arrow_tex

static func build_hand_texture() -> ImageTexture:
	if _hand_tex == null:
		_hand_tex = _load_cursor_texture("cursor_hand", build_fallback_hand_image_32())
	return _hand_tex

static func get_hotspot(cursor_id: String, fallback: Vector2) -> Vector2:
	if FileAccess.file_exists(META_PATH):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(META_PATH))
		if parsed is Dictionary:
			var cursors: Variant = parsed.get("cursors", {})
			if cursors is Dictionary and cursors.has(cursor_id):
				var entry: Variant = cursors[cursor_id]
				if entry is Dictionary:
					return Vector2(float(entry.get("x", fallback.x)), float(entry.get("y", fallback.y)))
	return fallback

static func install() -> void:
	if DisplayServer.get_name() == "headless":
		return
	Input.set_custom_mouse_cursor(
		build_arrow_texture(),
		Input.CURSOR_ARROW,
		get_hotspot("cursor_arrow", DEFAULT_ARROW_HOTSPOT)
	)
	Input.set_custom_mouse_cursor(
		build_hand_texture(),
		Input.CURSOR_POINTING_HAND,
		get_hotspot("cursor_hand", DEFAULT_HAND_HOTSPOT)
	)

static func _load_cursor_texture(icon_id: String, fallback_img: Image) -> ImageTexture:
	var atlas_tex := Icons.get_icon(icon_id)
	if atlas_tex != null:
		var img := atlas_tex.get_image()
		if img != null and not img.is_empty():
			if img.get_format() != Image.FORMAT_RGBA8:
				img.convert(Image.FORMAT_RGBA8)
			if img.get_width() != SIZE or img.get_height() != SIZE:
				img.resize(SIZE, SIZE, Image.INTERPOLATE_NEAREST)
			return ImageTexture.create_from_image(img)
	return ImageTexture.create_from_image(fallback_img)

static func _build_grid_image_32(grid: PackedStringArray, scale: int, offset: Vector2i) -> Image:
	var out := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	out.fill(Color(0.0, 0.0, 0.0, 0.0))
	for y in grid.size():
		var row := grid[y]
		for x in row.length():
			var ch := row.substr(x, 1)
			if not PALETTE.has(ch):
				continue
			var col: Color = PALETTE[ch]
			for dy in scale:
				for dx in scale:
					var px := offset.x + x * scale + dx
					var py := offset.y + y * scale + dy
					if px >= 0 and px < SIZE and py >= 0 and py < SIZE:
						out.set_pixel(px, py, col)
	return out
