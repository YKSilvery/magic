#!/usr/bin/env python3
"""
Cross-platform local Pixel Icon Studio server (pure Python 3 stdlib, zero pip deps).
Works out of the box on macOS, Linux, and Windows.

Pipeline:
  - AI baseline 32x32 PNGs:   assets/ui/icons/ai/<id>.png  (baked from SVG by tools/pixel_icons/build.gd)
  - Human-edited 32x32 PNGs:  assets/ui/icons/human/<id>.png (saved from this web studio)
  - Metadata & cursor hotspots: assets/ui/icons/meta.json
  - Packed Godot runtime atlas: assets/ui/pixel_icons.png + assets/ui/pixel_icons.tres
"""

from __future__ import annotations

import argparse
import datetime
import http.server
import json
import math
import mimetypes
import os
import re
import socketserver
import struct
import sys
import urllib.parse
import webbrowser
import zlib
from pathlib import Path
from typing import Dict, List, Optional, Tuple

ICON_SIZE = 32
ATLAS_COLUMNS = 8

SCRIPT_DIR = Path(__file__).resolve().parent
PROJECT_ROOT = SCRIPT_DIR.parent.parent
ICONS_ROOT = PROJECT_ROOT / "assets" / "ui" / "icons"
AI_DIR = ICONS_ROOT / "ai"
HUMAN_DIR = ICONS_ROOT / "human"
META_PATH = ICONS_ROOT / "meta.json"
ATLAS_PNG_PATH = PROJECT_ROOT / "assets" / "ui" / "pixel_icons.png"
ATLAS_TRES_PATH = PROJECT_ROOT / "assets" / "ui" / "pixel_icons.tres"
ITEM_DB_PATH = PROJECT_ROOT / "scripts" / "data" / "item_database.gd"
DIST_DIR = SCRIPT_DIR / "dist"

GAME_PALETTE = [
    "#152722", "#1b3029", "#263b32", "#3e5749", "#64796a",
    "#b3c0a7", "#c4cfb8", "#f1e8cc", "#f4eed8", "#ffffff",
    "#bde0a2", "#74dcd0", "#4da6ff", "#a98cbd", "#e8c282",
    "#ff9933", "#e05a47", "#a68e64", "#82999b", "#655f52",
]

UI_LABELS = {
    "cursor_arrow": "默认鼠标指针",
    "cursor_hand": "交互手型光标",
    "all": "全部",
    "audio": "音效",
    "back": "返回",
    "bag": "背包",
    "category_consumable": "分类·消耗品",
    "category_container": "分类·容器",
    "category_fuel": "分类·燃料",
    "category_material": "分类·材料",
    "category_station": "分类·工坊",
    "category_tool": "分类·工具",
    "category_weapon": "分类·武器",
    "buff_adhesion": "状态·黏附",
    "buff_agility": "状态·敏捷",
    "buff_burning": "状态·燃烧",
    "buff_wet": "状态·潮湿",
    "mortar": "研磨",
    "mystery": "未知",
}


# ---------------------------------------------------------------------------
# Pure-Python RGBA8 PNG Codec (no Pillow required)
# ---------------------------------------------------------------------------

def _png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(chunk_type + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + chunk_type + data + struct.pack(">I", crc)


def encode_png_rgba(width: int, height: int, rgba: bytes) -> bytes:
    if len(rgba) != width * height * 4:
        raise ValueError(f"RGBA buffer size mismatch: got {len(rgba)}, expected {width * height * 4}")
    raw = bytearray()
    stride = width * 4
    for y in range(height):
        raw.append(0)  # filter type 0 (None)
        start = y * stride
        raw.extend(rgba[start:start + stride])
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    idat = zlib.compress(bytes(raw), level=9)
    return (
        b"\x89PNG\r\n\x1a\n"
        + _png_chunk(b"IHDR", ihdr)
        + _png_chunk(b"IDAT", idat)
        + _png_chunk(b"IEND", b"")
    )


def _paeth(a: int, b: int, c: int) -> int:
    p = a + b - c
    pa = abs(p - a)
    pb = abs(p - b)
    pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def decode_png_rgba(data: bytes) -> Tuple[int, int, bytearray]:
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("Not a PNG file")
    pos = 8
    width = height = bit_depth = color_type = 0
    palette: List[Tuple[int, int, int]] = []
    trns: bytes = b""
    idat_parts: List[bytes] = []

    while pos < len(data):
        length = struct.unpack(">I", data[pos:pos + 4])[0]
        ctype = data[pos + 4:pos + 8]
        cdata = data[pos + 8:pos + 8 + length]
        pos += 12 + length
        if ctype == b"IHDR":
            width, height, bit_depth, color_type, _, _, interlace = struct.unpack(">IIBBBBB", cdata)
            if bit_depth != 8 or interlace != 0:
                raise ValueError(f"Unsupported PNG format (bit_depth={bit_depth}, interlace={interlace})")
        elif ctype == b"PLTE":
            palette = [(cdata[i], cdata[i + 1], cdata[i + 2]) for i in range(0, len(cdata), 3)]
        elif ctype == b"tRNS":
            trns = cdata
        elif ctype == b"IDAT":
            idat_parts.append(cdata)
        elif ctype == b"IEND":
            break

    bpp_map = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}
    if color_type not in bpp_map:
        raise ValueError(f"Unsupported PNG color_type={color_type}")
    bpp = bpp_map[color_type]
    raw = zlib.decompress(b"".join(idat_parts))
    stride = width * bpp

    recon = bytearray(height * stride)
    src = 0
    for y in range(height):
        flt = raw[src]
        src += 1
        row_out = y * stride
        prev_out = (y - 1) * stride
        for i in range(stride):
            x = raw[src]
            src += 1
            a = recon[row_out + i - bpp] if i >= bpp else 0
            b = recon[prev_out + i] if y > 0 else 0
            c = recon[prev_out + i - bpp] if (y > 0 and i >= bpp) else 0
            if flt == 0:
                val = x
            elif flt == 1:
                val = (x + a) & 0xFF
            elif flt == 2:
                val = (x + b) & 0xFF
            elif flt == 3:
                val = (x + ((a + b) >> 1)) & 0xFF
            elif flt == 4:
                val = (x + _paeth(a, b, c)) & 0xFF
            else:
                raise ValueError(f"Unsupported PNG filter {flt}")
            recon[row_out + i] = val

    out = bytearray(width * height * 4)
    if color_type == 6:
        out[:] = recon
    elif color_type == 2:
        for i in range(width * height):
            out[i * 4] = recon[i * 3]
            out[i * 4 + 1] = recon[i * 3 + 1]
            out[i * 4 + 2] = recon[i * 3 + 2]
            out[i * 4 + 3] = 255
    elif color_type == 3:
        for i in range(width * height):
            idx = recon[i]
            r, g, b = palette[idx] if idx < len(palette) else (0, 0, 0)
            a = trns[idx] if idx < len(trns) else 255
            out[i * 4:i * 4 + 4] = bytes((r, g, b, a))
    elif color_type == 4:
        for i in range(width * height):
            g = recon[i * 2]
            a = recon[i * 2 + 1]
            out[i * 4:i * 4 + 4] = bytes((g, g, g, a))
    elif color_type == 0:
        for i in range(width * height):
            g = recon[i]
            out[i * 4:i * 4 + 4] = bytes((g, g, g, 255))
    return width, height, out


def rgba_to_grid(rgba: bytes, width: int = ICON_SIZE, height: int = ICON_SIZE) -> List[List[str]]:
    grid: List[List[str]] = []
    for y in range(height):
        row: List[str] = []
        for x in range(width):
            i = (y * width + x) * 4
            r, g, b, a = rgba[i], rgba[i + 1], rgba[i + 2], rgba[i + 3]
            if a < 16:
                row.append("")
            elif a >= 250:
                row.append(f"#{r:02x}{g:02x}{b:02x}")
            else:
                row.append(f"#{r:02x}{g:02x}{b:02x}{a:02x}")
        grid.append(row)
    return grid


def grid_to_rgba(grid: List[List[str]], width: int = ICON_SIZE, height: int = ICON_SIZE) -> bytearray:
    out = bytearray(width * height * 4)
    for y in range(min(height, len(grid))):
        row = grid[y]
        for x in range(min(width, len(row))):
            col = (row[x] or "").strip()
            if not col:
                continue
            r = g = b = 0
            a = 255
            if col.startswith("#"):
                h = col[1:]
                if len(h) == 6:
                    r, g, b = int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)
                elif len(h) == 8:
                    r, g, b, a = int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), int(h[6:8], 16)
                elif len(h) == 3:
                    r, g, b = int(h[0] * 2, 16), int(h[1] * 2, 16), int(h[2] * 2, 16)
                else:
                    continue
            elif col.startswith("rgba") or col.startswith("rgb"):
                nums = re.findall(r"[0-9.]+", col)
                if len(nums) >= 3:
                    r, g, b = int(float(nums[0])), int(float(nums[1])), int(float(nums[2]))
                    if len(nums) >= 4:
                        av = float(nums[3])
                        a = int(round(av * 255)) if av <= 1.0 else int(round(av))
                else:
                    continue
            else:
                continue
            i = (y * width + x) * 4
            out[i] = max(0, min(255, r))
            out[i + 1] = max(0, min(255, g))
            out[i + 2] = max(0, min(255, b))
            out[i + 3] = max(0, min(255, a))
    return out


# ---------------------------------------------------------------------------
# Project Icon Store, ItemDatabase Scanner & Atlas Packer
# ---------------------------------------------------------------------------

def ensure_dirs() -> None:
    AI_DIR.mkdir(parents=True, exist_ok=True)
    HUMAN_DIR.mkdir(parents=True, exist_ok=True)


def load_meta() -> dict:
    ensure_dirs()
    if META_PATH.exists():
        try:
            data = json.loads(META_PATH.read_text(encoding="utf-8"))
            if isinstance(data, dict):
                data.setdefault("size", ICON_SIZE)
                data.setdefault("columns", ATLAS_COLUMNS)
                data.setdefault("cursors", {})
                data.setdefault("custom", {})
                return data
        except Exception:
            pass
    return {
        "size": ICON_SIZE,
        "columns": ATLAS_COLUMNS,
        "cursors": {
            "cursor_arrow": {"x": 2, "y": 2},
            "cursor_hand": {"x": 10, "y": 2},
        },
        "custom": {},
    }


def save_meta(meta: dict) -> None:
    ensure_dirs()
    META_PATH.write_text(json.dumps(meta, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def scan_item_database() -> Dict[str, dict]:
    """Scan scripts/data/item_database.gd to discover all registered items (including newly added ones)."""
    items: Dict[str, dict] = {}
    if not ITEM_DB_PATH.exists():
        return items
    text = ITEM_DB_PATH.read_text(encoding="utf-8", errors="ignore")
    # Match each _register({ ... }) block
    pos = 0
    while True:
        idx = text.find("_register({", pos)
        if idx < 0:
            break
        start = idx + len("_register(")
        depth = 0
        end = start
        for i in range(start, len(text)):
            ch = text[i]
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    end = i + 1
                    break
        block = text[start:end]
        pos = max(end, idx + 1)
        m_id = re.search(r'"id"\s*:\s*"([^"]+)"', block)
        if not m_id:
            continue
        item_id = m_id.group(1)
        m_name = re.search(r'"display_name"\s*:\s*"([^"]+)"', block)
        m_cat = re.search(r'"category"\s*:\s*"([^"]+)"', block)
        items[item_id] = {
            "label": m_name.group(1) if m_name else item_id,
            "category": m_cat.group(1) if m_cat else "item",
        }
    return items


def infer_category(icon_id: str, item_info: Optional[dict], meta: dict) -> str:
    custom = meta.get("custom", {}).get(icon_id, {})
    if custom.get("category"):
        return str(custom["category"])
    if icon_id.startswith("cursor_") or icon_id in meta.get("cursors", {}):
        return "cursor"
    if icon_id.startswith("buff_"):
        return "buff"
    if item_info is not None:
        return "item"
    return "ui"


def infer_label(icon_id: str, item_info: Optional[dict], meta: dict) -> str:
    custom = meta.get("custom", {}).get(icon_id, {})
    if custom.get("label"):
        return str(custom["label"])
    if item_info is not None and item_info.get("label"):
        return str(item_info["label"])
    if icon_id in UI_LABELS:
        return UI_LABELS[icon_id]
    return icon_id


def sanitize_icon_id(raw: str) -> str:
    cleaned = re.sub(r"[^a-zA-Z0-9_-]", "", raw.strip().lower())
    return cleaned


def load_png_32(path: Path) -> Optional[bytearray]:
    if not path.exists():
        return None
    w, h, rgba = decode_png_rgba(path.read_bytes())
    if w == ICON_SIZE and h == ICON_SIZE:
        return rgba
    # Nearest-neighbor resize to 32x32
    out = bytearray(ICON_SIZE * ICON_SIZE * 4)
    for y in range(ICON_SIZE):
        sy = min(h - 1, int(y * h / ICON_SIZE))
        for x in range(ICON_SIZE):
            sx = min(w - 1, int(x * w / ICON_SIZE))
            si = (sy * w + sx) * 4
            di = (y * ICON_SIZE + x) * 4
            out[di:di + 4] = rgba[si:si + 4]
    return out


def list_all_icons() -> Tuple[List[dict], dict]:
    ensure_dirs()
    meta = load_meta()
    items_db = scan_item_database()

    ai_ids = {p.stem for p in AI_DIR.glob("*.png")}
    human_ids = {p.stem for p in HUMAN_DIR.glob("*.png")}
    custom_ids = set(meta.get("custom", {}).keys())
    all_ids = sorted(ai_ids | human_ids | set(items_db.keys()) | custom_ids)

    icons: List[dict] = []
    counts = {"total": 0, "human": 0, "ai": 0, "missing": 0, "cursor": 0}
    for icon_id in all_ids:
        has_ai = icon_id in ai_ids
        has_human = icon_id in human_ids
        if has_human:
            status = "human"
        elif has_ai:
            status = "ai"
        else:
            status = "missing"
        item_info = items_db.get(icon_id)
        category = infer_category(icon_id, item_info, meta)
        is_cursor = category == "cursor" or icon_id.startswith("cursor_") or icon_id in meta.get("cursors", {})
        hotspot = meta.get("cursors", {}).get(icon_id)
        if is_cursor and hotspot is None:
            hotspot = {"x": 2, "y": 2}
        updated_at = meta.get("custom", {}).get(icon_id, {}).get("updatedAt", "")
        counts["total"] += 1
        counts[status] += 1
        if is_cursor:
            counts["cursor"] += 1
        icons.append({
            "id": icon_id,
            "label": infer_label(icon_id, item_info, meta),
            "category": category,
            "itemCategory": item_info.get("category", "") if item_info else "",
            "status": status,
            "hasAi": has_ai,
            "hasHuman": has_human,
            "isCursor": is_cursor,
            "hotspot": hotspot,
            "updatedAt": updated_at,
        })
    return icons, counts


def rebuild_atlas() -> int:
    """Pack human-preferred + AI fallback 32x32 PNGs into assets/ui/pixel_icons.png and pixel_icons.tres."""
    ensure_dirs()
    tiles: Dict[str, bytearray] = {}
    for p in sorted(AI_DIR.glob("*.png")):
        rgba = load_png_32(p)
        if rgba is not None:
            tiles[p.stem] = rgba
    for p in sorted(HUMAN_DIR.glob("*.png")):
        rgba = load_png_32(p)
        if rgba is not None:
            tiles[p.stem] = rgba

    ids = sorted(tiles.keys())
    rows = max(1, math.ceil(len(ids) / ATLAS_COLUMNS))
    atlas_w = ATLAS_COLUMNS * ICON_SIZE
    atlas_h = rows * ICON_SIZE
    atlas = bytearray(atlas_w * atlas_h * 4)

    for idx, icon_id in enumerate(ids):
        ox = (idx % ATLAS_COLUMNS) * ICON_SIZE
        oy = (idx // ATLAS_COLUMNS) * ICON_SIZE
        tile = tiles[icon_id]
        for y in range(ICON_SIZE):
            src_start = y * ICON_SIZE * 4
            dst_start = ((oy + y) * atlas_w + ox) * 4
            atlas[dst_start:dst_start + ICON_SIZE * 4] = tile[src_start:src_start + ICON_SIZE * 4]

    ATLAS_PNG_PATH.parent.mkdir(parents=True, exist_ok=True)
    ATLAS_PNG_PATH.write_bytes(encode_png_rgba(atlas_w, atlas_h, bytes(atlas)))

    # Write Godot 4 SpriteFrames .tres matching tools/pixel_icons/build.gd
    lines: List[str] = [
        '[gd_resource type="SpriteFrames" format=3]',
        "",
        '[ext_resource type="Texture2D" path="res://assets/ui/pixel_icons.png" id="1_x7jfq"]',
        "",
    ]
    for idx, icon_id in enumerate(ids):
        ox = (idx % ATLAS_COLUMNS) * ICON_SIZE
        oy = (idx // ATLAS_COLUMNS) * ICON_SIZE
        lines.extend([
            f'[sub_resource type="AtlasTexture" id="{icon_id}"]',
            f'resource_name = "{icon_id}"',
            'atlas = ExtResource("1_x7jfq")',
            f"region = Rect2({ox}, {oy}, {ICON_SIZE}, {ICON_SIZE})",
            "filter_clip = true",
            "",
        ])

    anim_blocks: List[str] = []
    for icon_id in ids:
        anim_blocks.append(
            '{\n'
            '"frames": [{\n'
            '"duration": 1.0,\n'
            f'"texture": SubResource("{icon_id}")\n'
            '}],\n'
            '"loop": 1,\n'
            f'"name": &"{icon_id}",\n'
            '"speed": 5.0\n'
            '}'
        )
    lines.append("[resource]")
    lines.append("animations = [" + ", ".join(anim_blocks) + "]")
    lines.append("")
    ATLAS_TRES_PATH.write_text("\n".join(lines), encoding="utf-8")
    return len(ids)


# ---------------------------------------------------------------------------
# HTTP Request Handler
# ---------------------------------------------------------------------------

class IconStudioHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, fmt: str, *args) -> None:
        pass

    def _send_json(self, obj: dict, status: int = 200) -> None:
        raw = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        self.wfile.write(raw)

    def _send_bytes(self, data: bytes, content_type: str, status: int = 200, no_cache: bool = False) -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        if no_cache:
            self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def _read_json_body(self) -> dict:
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length) if length > 0 else b"{}"
        return json.loads(raw.decode("utf-8"))

    def do_OPTIONS(self) -> None:
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, DELETE, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")
        self.end_headers()

    def do_GET(self) -> None:
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path

        if path == "/api/icons":
            icons, stats = list_all_icons()
            self._send_json({
                "size": ICON_SIZE,
                "columns": ATLAS_COLUMNS,
                "stats": stats,
                "palette": GAME_PALETTE,
                "icons": icons,
            })
            return

        if path.startswith("/api/icon/"):
            icon_id = sanitize_icon_id(urllib.parse.unquote(path[len("/api/icon/"):]))
            if not icon_id:
                self._send_json({"error": "Invalid icon id"}, 400)
                return
            icons, _ = list_all_icons()
            info = next((x for x in icons if x["id"] == icon_id), None)
            if info is None:
                self._send_json({"error": f"Icon not found: {icon_id}"}, 404)
                return
            ai_rgba = load_png_32(AI_DIR / f"{icon_id}.png")
            human_rgba = load_png_32(HUMAN_DIR / f"{icon_id}.png")
            empty_grid = [[""] * ICON_SIZE for _ in range(ICON_SIZE)]
            ai_grid = rgba_to_grid(ai_rgba) if ai_rgba is not None else None
            human_grid = rgba_to_grid(human_rgba) if human_rgba is not None else None
            active_grid = human_grid if human_grid is not None else (ai_grid if ai_grid is not None else empty_grid)
            self._send_json({
                **info,
                "aiPixels": ai_grid,
                "humanPixels": human_grid,
                "activePixels": active_grid,
            })
            return

        if path.startswith("/api/png/"):
            # /api/png/<source>/<id>.png
            parts = path[len("/api/png/"):].split("/", 1)
            if len(parts) != 2 or not parts[1].endswith(".png"):
                self._send_json({"error": "Bad png path"}, 400)
                return
            source, fname = parts[0], parts[1]
            icon_id = sanitize_icon_id(fname[:-4])
            target: Optional[Path] = None
            if source == "human":
                target = HUMAN_DIR / f"{icon_id}.png"
            elif source == "ai":
                target = AI_DIR / f"{icon_id}.png"
            elif source == "active":
                hpath = HUMAN_DIR / f"{icon_id}.png"
                apath = AI_DIR / f"{icon_id}.png"
                target = hpath if hpath.exists() else apath
            if target is not None and target.exists():
                self._send_bytes(target.read_bytes(), "image/png", 200, no_cache=True)
            else:
                blank = encode_png_rgba(ICON_SIZE, ICON_SIZE, bytes(ICON_SIZE * ICON_SIZE * 4))
                self._send_bytes(blank, "image/png", 200, no_cache=True)
            return

        # Serve static frontend from tools/icon_studio/dist
        rel = path.lstrip("/") or "index.html"
        file_path = (DIST_DIR / rel).resolve()
        if not str(file_path).startswith(str(DIST_DIR.resolve())) or not file_path.is_file():
            file_path = DIST_DIR / "index.html"
        if not file_path.is_file():
            self._send_json({"error": "Frontend dist not built yet. Run npm run build in tools/icon_studio/web."}, 404)
            return
        mime, _ = mimetypes.guess_type(str(file_path))
        self._send_bytes(file_path.read_bytes(), mime or "application/octet-stream", 200)

    def do_POST(self) -> None:
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path

        if path == "/api/icons/create":
            body = self._read_json_body()
            icon_id = sanitize_icon_id(str(body.get("id", "")))
            if not icon_id:
                self._send_json({"error": "请输入合法的英文/数字/下划线图标 ID"}, 400)
                return
            label = str(body.get("label", "")).strip() or icon_id
            category = str(body.get("category", "item")).strip() or "item"
            is_cursor = bool(body.get("isCursor", False)) or category == "cursor" or icon_id.startswith("cursor_")
            if is_cursor:
                category = "cursor"

            meta = load_meta()
            meta.setdefault("custom", {})[icon_id] = {
                "label": label,
                "category": category,
                "updatedAt": datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
            }
            if is_cursor:
                meta.setdefault("cursors", {}).setdefault(icon_id, {"x": 2, "y": 2})
            save_meta(meta)

            hpath = HUMAN_DIR / f"{icon_id}.png"
            if not hpath.exists() and not (AI_DIR / f"{icon_id}.png").exists():
                blank = encode_png_rgba(ICON_SIZE, ICON_SIZE, bytes(ICON_SIZE * ICON_SIZE * 4))
                hpath.write_bytes(blank)
            atlas_count = rebuild_atlas()
            icons, stats = list_all_icons()
            self._send_json({"ok": True, "id": icon_id, "atlasCount": atlas_count, "stats": stats, "icons": icons})
            return

        m_save = re.match(r"^/api/icon/([^/]+)/save$", path)
        if m_save:
            icon_id = sanitize_icon_id(urllib.parse.unquote(m_save.group(1)))
            if not icon_id:
                self._send_json({"error": "Invalid icon id"}, 400)
                return
            body = self._read_json_body()
            pixels = body.get("pixels")
            if not isinstance(pixels, list) or len(pixels) != ICON_SIZE:
                self._send_json({"error": f"Expected {ICON_SIZE}x{ICON_SIZE} pixel grid"}, 400)
                return
            rgba = grid_to_rgba(pixels, ICON_SIZE, ICON_SIZE)
            ensure_dirs()
            (HUMAN_DIR / f"{icon_id}.png").write_bytes(encode_png_rgba(ICON_SIZE, ICON_SIZE, bytes(rgba)))

            meta = load_meta()
            entry = meta.setdefault("custom", {}).get(icon_id, {})
            if body.get("label"):
                entry["label"] = str(body["label"]).strip()
            if body.get("category"):
                entry["category"] = str(body["category"]).strip()
            entry["updatedAt"] = datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
            meta["custom"][icon_id] = entry

            hotspot = body.get("hotspot")
            if isinstance(hotspot, dict) and "x" in hotspot and "y" in hotspot:
                meta.setdefault("cursors", {})[icon_id] = {
                    "x": max(0, min(ICON_SIZE - 1, int(hotspot["x"]))),
                    "y": max(0, min(ICON_SIZE - 1, int(hotspot["y"]))),
                }
            save_meta(meta)
            atlas_count = rebuild_atlas()
            icons, stats = list_all_icons()
            self._send_json({"ok": True, "id": icon_id, "atlasCount": atlas_count, "stats": stats, "icons": icons})
            return

        m_revert = re.match(r"^/api/icon/([^/]+)/revert$", path)
        if m_revert:
            icon_id = sanitize_icon_id(urllib.parse.unquote(m_revert.group(1)))
            hpath = HUMAN_DIR / f"{icon_id}.png"
            if hpath.exists():
                hpath.unlink()
            atlas_count = rebuild_atlas()
            icons, stats = list_all_icons()
            self._send_json({"ok": True, "id": icon_id, "atlasCount": atlas_count, "stats": stats, "icons": icons})
            return

        self._send_json({"error": "Not found"}, 404)


class ReusableTCPServer(socketserver.ThreadingTCPServer):
    allow_reuse_address = True


def main() -> None:
    parser = argparse.ArgumentParser(description="Local 32x32 Pixel Icon Studio server")
    parser.add_argument("--port", type=int, default=4173, help="Port to listen on (default: 4173)")
    parser.add_argument("--host", default="127.0.0.1", help="Host interface (default: 127.0.0.1)")
    parser.add_argument("--no-browser", action="store_true", help="Do not auto-open browser")
    parser.add_argument("--pack-only", action="store_true", help="Only rebuild pixel_icons.png and .tres then exit")
    args = parser.parse_args()

    ensure_dirs()
    if args.pack_only:
        count = rebuild_atlas()
        print(f"Packed {count} icons into {ATLAS_PNG_PATH} and {ATLAS_TRES_PATH}")
        return

    url = f"http://{args.host}:{args.port}"
    with ReusableTCPServer((args.host, args.port), IconStudioHandler) as httpd:
        print(f"Pixel Icon Studio running at {url}")
        print(f"Project root: {PROJECT_ROOT}")
        print("Press Ctrl+C to stop.")
        if not args.no_browser:
            try:
                webbrowser.open(url)
            except Exception:
                pass
        try:
            httpd.serve_forever()
        except KeyboardInterrupt:
            print("\nStopped.")


if __name__ == "__main__":
    main()
