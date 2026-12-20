"""Refresh or verify the game-data blocks and inventory icons in the Chinese wiki."""
import argparse
import json
import os
import re
from pathlib import Path
from urllib.parse import unquote, urlsplit
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
WIKI = ROOT / "docs" / "wiki"
GROUPS = ("野外材料", "种子", "研究与知识", "液体", "近战工具", "法杖", "容器与研磨器具", "制作设施")
NAMES = {"cut": "切割", "pick": "镐力", "hammer": "锤力", "impact": "冲击", "damage_strength": "直接伤害",
         "heal_fraction": "恢复", "wet": "潮湿", "agility": "敏捷", "adhesion": "黏附",
         "extension": "延展", "contraction": "收缩", "burning": "燃烧", "flammable": "易燃",
         "gravity": "重力", "purify": "净化"}
KINDS = {"craft": "锻造", "alchemy": "精炼", "mortar": "研磨"}


def group(d):
    if d["is_liquid"]:
        return "液体"
    if d["plant_scene"]:
        return "种子"
    if d["weapon_type"]:
        return {"wand": "法杖", "melee": "近战工具"}[d["weapon_type"]]
    if d["id"] == "cognition_crystal" or d["category"] == "knowledge":
        return "研究与知识"
    if d["category"] == "station":
        return "制作设施"
    if d["is_container"] or d["is_mortar_tool"]:
        return "容器与研磨器具"
    return "野外材料"


def link(d, prefix=""):
    name = d["display_name"]
    return f"[{name}]({prefix}{name}.md)"


def inputs(r):
    rows = [(a["item_id"], a["count"]) for a in r["inputs"]]
    if a := r.get("liquid_input"):
        rows.insert(0, (a["item_id"], a["units"]))
    return rows


def tier(r):
    return r.get("station_tier", int(r.get("requires_workbench", False)))


def station(r):
    if r["kind"] == "craft":
        return ["徒手", "一阶或更高工作台", "高级合成平台"][tier(r)]
    return "便携研磨器具或炼药台" if r["kind"] == "mortar" else "炼药台"


def formula(r, items, prefix):
    def amount(i, n):
        return link(items[i], prefix) + (f" {n:g} 份" if items[i]["is_liquid"] else f" ×{n:g}")
    output = amount(r["output_id"], r.get("output_count", r.get("output_units", 1)))
    return " ＋ ".join(amount(i, n) for i, n in inputs(r)) + " → " + output


def prop(d):
    props = []
    for k, v in d["actions"].items():
        props.append(f"{NAMES[k]} {v * 100:g} 点" if k == "damage_strength" else f"{NAMES[k]} {v:g}")
    for k, v in d["effects"].items():
        props.append(f"{NAMES[k]} {100 * v:g}%")
    return "、".join(props) or "无固有作用"


def table(headers, rows):
    def line(cells):
        return "| " + " | ".join(cells) + " |"
    return "\n".join([line(headers), line(["---"] * len(headers)), *(line(row) for row in rows)])


def liquid_doses(d):
    if not d["effects"]:
        return "清水可占用份数并稀释其他成分，单独释放时没有性质剂量。"

    def delivered(properties, units):
        result = []
        for key, value in properties.items():
            if key == "extension":
                result.append(f"作用范围 ×{1 + value / units:g}")
            elif key == "damage_strength":
                result.append(f"基础伤害 {100 * value:g} 点")
            elif key == "heal_fraction":
                result.append(f"玩家累计恢复 {100 * value:g} kg")
            else:
                result.append(f"{NAMES[key]} {100 * value:g}%")
        return "、".join(result)

    return table(("释放纯液", "单个可响应目标的剂量或出手倍率"), [
        ("投瓶 1 份", delivered(d["effects"], 1.0)),
        ("简易法杖 0.1 份", delivered(d["wand_dose"], 0.1)),
        ("古老法杖 0.1 份", delivered(d["ancient_dose"], 0.1)),
    ])


def item_table(d):
    liquid = d["is_liquid"]
    mass = d["mass_kg"]
    rows = [("类别 · 开放层", f'{group(d)} · 第 {d["layer"]} 层'), ("物品 ID", f'\x60{d["id"]}\x60')]
    if liquid:
        rows += [("每份质量", f"{mass:g} kg"), ("携带与计量", "装在载体中，可分取小数份"),
                 ("饮用", "可饮用，效果按实际剂量" if d["is_consumable"] else "含此成分的混合液无法饮用")]
    else:
        rows += [("单件本体质量", f"{mass:g} kg"), ("堆叠上限", f'{d["max_stack"]} 件'),
                 ("外部排水体积", f'{d["displacement_liters"]:g} L / 件'),
                 ("携带方式", "可拾取入包" if d["can_pick_up"] else "落地部署，可推动及装船"),
                 (d["condition_label"], "0–100，默认 100")]
    rows.append(("固有性质" + ("（每份）" if liquid else ""), prop(d)))
    cap = d["channel_capacities"].get("contents", d["container_capacity"])
    if cap or d["weapon_type"]:
        label = "注能容量" if d["weapon_type"] else ("容器容量" if d["is_container"] else "研钵加工容量")
        rows.append((label, f"{cap:g} 份"))
    if d["is_mortar_tool"]:
        rows.append(("便携研磨效率", f'{d["mortar_efficiency"] * 100:g}%'))
    if d["station_tier"]:
        rows.append(("工作台阶级", str(d["station_tier"])))
    if d["shatter_radius"]:
        rows.append(("基础溅射半径", f'{d["shatter_radius"]:g} 米'))
    if d["wear_per_charge_unit"]:
        rows.append(("注能磨损", f'每发射 1 份扣 {d["wear_per_charge_unit"]:g} 点耐久'))
    if not liquid:
        density = mass / d["displacement_liters"]
        behavior = "上浮" if density < 0.99999 else ("下沉" if density > 1.00001 else "近中性浮力")
        rows.append(("本体落水", f"相对密度 {density:.3g}，{behavior}。装载后按总质量重算" if cap
                     else f"相对密度 {density:.3g}，{behavior}"))
        if d["is_consumable"] and not d["is_container"]:
            rows.append(("直接食用", "每次消耗 1 件"))
        if d["plant_scene"]:
            rows.append(("种植", "成功选地消耗 1 件，幼苗单独生长"))
        rows.append(("褪色", "地面或主手每秒损耗 5 点，背包内受保护" if d["can_pick_up"]
                     else "作为地面货物每秒损耗 5 点"))
    else:
        rows.append(("保存与褪色", "随载体保存，载体损毁时余液通常散失"))
    details = [("数据库类别", d["category"]), ("造型标识", d["shape_type"]),
               ("物品基色", "#" + d["color_html"].upper()),
               ("定义体量", f'{d["volume_units"]:g}')]
    if d["weapon_type"]:
        details.append(("武器子类", d["weapon_type"]))
    if d["plant_scene"]:
        path = d["plant_scene"].removeprefix("res://")
        details.append(("放置场景", f"[{path.rsplit('/', 1)[-1]}](../../../{path})"))
    doses = ("\n\n### 纯液按剂量释放\n\n" + liquid_doses(d)) if liquid else ""
    return (table(("属性", "数值或规则"), rows) + doses + "\n\n<details>\n<summary>查看模型与数据标识</summary>\n\n"
            + table(("定义字段", "值"), details) + "\n\n</details>")


def recipe_block(d, items, recipes):
    rows = []
    key = d["id"]
    for r in recipes:
        uses = []
        if r["output_id"] == key:
            uses.append("制作本物品")
        if key in {i for i, _ in inputs(r)}:
            uses.append("消耗本物品")
        if (d["is_mortar_tool"] or d["is_brewing_station"]) and r["kind"] == "mortar":
            uses.append("在此研磨")
        if d["is_brewing_station"] and r["kind"] == "alchemy":
            uses.append("在此精炼")
        if r["kind"] == "craft" and 0 < tier(r) <= d["station_tier"]:
            uses.append("在此制作")
        if uses:
            rows.append(("、".join(uses), formula(r, items, ""), station(r)))
    rows.sort(key=lambda row: 0 if "制作本物品" in row[0] else 1 if "消耗本物品" in row[0] else 2)
    return table(("关联", "原料与产物", "设施条件"), rows) if rows else "当前配方表没有把此物品列作原料或成品。"


def marked(path, key, body):
    start = f"<!-- wiki:{key} -->"
    end = f"<!-- /wiki:{key} -->"
    original = path.read_text()
    if original.count(start) != 1 or original.count(end) != 1:
        raise ValueError(f"{path}: 缺少唯一的数据区标记 {key}")
    before, rest = original.split(start)
    _, after = rest.split(end)
    return (before + start + "\n\n" + body + "\n\n" + end + after).encode()


def render(catalog, dest):
    items, recipes = catalog["items"], catalog["recipes"]
    pages = WIKI / "物品"
    expected = {d["display_name"] for d in items.values()}
    actual = {p.stem for p in pages.glob("*.md")}
    if len(expected) != len(items) or actual != expected:
        raise ValueError(f"物品词条与数据库不一致。缺少 {expected - actual}，多出 {actual - expected}")
    for d in items.values():
        p = pages / (d["display_name"] + ".md")
        yield p, marked(p, "data", item_table(d))
        yield p, marked(p, "recipes", recipe_block(d, items, recipes))
        yield WIKI / "图标" / (d["id"] + ".png"), (dest / (d["id"] + ".png")).read_bytes()
    sections = []
    for g in GROUPS:
        members = sorted((d for d in items.values() if group(d) == g), key=lambda d: d["id"])
        if members:
            sections.append(f"## {g}\n\n" + table(("物品", "本体质量（kg）" if g != "液体" else "每份质量（kg）", "固有性质"),
                [(link(d, "物品/"), f'{d["mass_kg"]:g}', prop(d)) for d in members]))
    p = WIKI / "物品索引.md"
    yield p, marked(p, "index", "\n\n".join(sections))
    p = WIKI / "制作与研究.md"
    sections = []
    for kind, label in KINDS.items():
        rows = []
        for r in recipes:
            if r["kind"] == kind:
                grade = {"normal": "普通", "advanced": "高级"}[r["grade"]]
                fee = f' · 工作量 {r["work_required"]:g} · 满批磨损 {r["bowl_wear"]:g} 点' if "bowl_wear" in r else ""
                rows.append((formula(r, items, "物品/"), station(r) + fee, f'{r["layer"]} 层 · {grade}'))
        sections.append(f"## {label}配方\n\n" + table(("原料与产物", "条件", "知识"), rows))
    yield p, marked(p, "catalog", "\n\n".join(sections))
    p = WIKI / "性质.md"
    rows = []
    for key, label in NAMES.items():
        sources = []
        for d in items.values():
            if key in d["effects"] or key in d["actions"]:
                value = (d["actions"] | d["effects"])[key]
                strength = f"{value:g}" if key in ("cut", "pick", "hammer", "impact") else f"{value * 100:g}%"
                sources.append(f'{link(d, "物品/")} {strength}')
        rows.append((label, f"\x60{key}\x60", "、".join(sources) or "来自徒手采集或物理接触"))
    yield p, marked(p, "properties", table(("性质", "内部名称", "固有来源与强度"), rows))


def check_links():
    broken = []
    pages = sorted(WIKI.rglob("*.md"))
    # GitHub-style internal headings used here contain Chinese text and optional punctuation.
    def headings(path):
        titles = re.findall(r"^#{1,6} (.+)$", path.read_text(), re.M)
        return {re.sub(r"[^\w -]", "", title.lower()).replace(" ", "-") for title in titles}

    count = 0
    for page in pages:
        for ref in re.findall(r"\]\(([^()\s]+)\)", page.read_text()):
            url = urlsplit(ref)
            if url.scheme or url.netloc:
                continue
            target = page.parent / unquote(url.path) if url.path else page
            if not target.is_file() or (url.fragment and unquote(url.fragment) not in headings(target)):
                broken.append(f"{page.relative_to(WIKI)} → {ref}")
            count += 1
    if broken:
        raise SystemExit("链接失效\n" + "\n".join(broken))
    print(f"{len(pages)} 篇 Wiki 页面，{count} 个本地链接和图片引用检查通过。")


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--check", action="store_true")
    cli.add_argument("--godot", default=os.getenv("GODOT") or shutil.which("godot") or "/Applications/Godot.app/Contents/MacOS/Godot")
    args = cli.parse_args()
    dirty = set()
    with tempfile.TemporaryDirectory() as tmp:
        dest = Path(tmp)
        subprocess.run([args.godot, "--headless", "--path", str(ROOT), "--script",
                        "res://tools/wiki/catalog.gd", "--", tmp], check=True)
        catalog = json.loads((dest / "catalog.json").read_text())
        for path, blob in render(catalog, dest):
            if path.exists() and path.read_bytes() == blob:
                continue
            dirty.add(path.relative_to(ROOT))
            if not args.check:
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(blob)
    check_links()
    if dirty and args.check:
        raise SystemExit("需刷新\n" + "\n".join(map(str, sorted(dirty))))
    print(f'{len(catalog["items"])} 种物品，{len(catalog["recipes"])} 张配方。变更文件 {len(dirty)}。')


if __name__ == "__main__":
    main()
