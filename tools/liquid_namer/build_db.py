"""Deterministic builder for data/liquid_archetypes.json (Round 1 + Round 2).

Constructs a handcrafted 200+ whole-name multi-anchor database covering:
  - All 19 canonical in-game liquid recipes (100% exact match)
  - 17-property single-channel concentration ladders (diluted / normal / high / distilled)
  - High-impact emergent pairwise combinations across all 17 properties
  - Evocative 3-to-6 property elemental, astral, curse, guardian, and wild archetypes

Run:
    python3 tools/liquid_namer/build_db.py
"""

from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from tools.liquid_namer.metric import DEFAULT_METRIC, PROPERTY_ORDER, ArchetypeIndex

OUTPUT_PATH = REPO_ROOT / "data" / "liquid_archetypes.json"

# Exact canonical in-game liquids extracted from scripts/data/item_database.gd
CANONICAL_RECIPES: dict[str, dict[str, Any]] = {
    "water": {
        "zh_CN": "清水",
        "en": "Pure Water",
        "effects": {"wet": 1.0},
    },
    "bubble_water": {
        "zh_CN": "泡泡水",
        "en": "Bubble Water",
        "effects": {"wet": 0.50, "damage_strength": 0.35, "adhesion": 0.20},
    },
    "crystal_slurry": {
        "zh_CN": "碎晶浆",
        "en": "Crystal Slurry",
        "effects": {"damage_strength": 0.45},
    },
    "gel_paste": {
        "zh_CN": "凝胶",
        "en": "Gel Paste",
        "effects": {"heal_fraction": 0.12},
    },
    "potion_heal": {
        "zh_CN": "精炼凝胶药剂",
        "en": "Refined Gel Potion",
        "effects": {"heal_fraction": 0.35},
    },
    "potion_jump": {
        "zh_CN": "轻跃药水",
        "en": "Leap Potion",
        "effects": {"agility": 0.50},
    },
    "fuel": {
        "zh_CN": "跃迁燃料",
        "en": "Warp Fuel",
        "effects": {"flammable": 1.0},
    },
    "magic_glycerin": {
        "zh_CN": "魔能甘油",
        "en": "Magic Glycerin",
        "effects": {"damage_strength": 1.0, "burning": 1.0},
    },
    "adhesion_juice": {
        "zh_CN": "魔黏液",
        "en": "Adhesion Sap",
        "effects": {"adhesion": 1.0},
    },
    "extension_juice": {
        "zh_CN": "延展液",
        "en": "Extension Sap",
        "effects": {"extension": 1.0},
    },
    "burning_juice": {
        "zh_CN": "燃烧汁液",
        "en": "Burning Sap",
        "effects": {"burning": 0.50},
    },
    "frost_juice": {
        "zh_CN": "夜霜汁",
        "en": "Nightfrost Sap",
        "effects": {"damage_strength": 0.20, "frost": 0.50},
    },
    "blind_juice": {
        "zh_CN": "暗影墨汁",
        "en": "Shadow Ink",
        "effects": {"blind": 0.65},
    },
    "armor_juice": {
        "zh_CN": "石甲药液",
        "en": "Stoneplate Draft",
        "effects": {"armor": 0.65},
    },
    "armor_elixir": {
        "zh_CN": "坚甲药剂",
        "en": "Aegis Elixir",
        "effects": {"armor": 1.0, "heal_fraction": 0.15},
    },
    "crystal_thorn_liquid": {
        "zh_CN": "晶刺液",
        "en": "Crystal Thorn Fluid",
        "effects": {"damage_strength": 0.65, "extension": 0.35},
    },
    "frost_shard_mixture": {
        "zh_CN": "霜刺合剂",
        "en": "Frost Shard Mixture",
        "effects": {"damage_strength": 0.55, "frost": 0.75},
    },
    "flame_oil": {
        "zh_CN": "烈焰油",
        "en": "Flame Oil",
        "effects": {"damage_strength": 0.35, "burning": 0.85, "flammable": 0.60},
    },
    "shadow_corrosion_liquid": {
        "zh_CN": "暗影蚀液",
        "en": "Shadow Corrosion Fluid",
        "effects": {"damage_strength": 0.65, "blind": 0.80},
    },
}


def _arch(
    arch_id: str,
    zh: str,
    en: str,
    tier: str,
    anchors: list[dict[str, float]],
    priority_bias: float = 0.0,
) -> dict[str, Any]:
    return {
        "id": arch_id,
        "names": {"zh_CN": zh, "en": en},
        "tier": tier,
        "priority_bias": priority_bias,
        "anchors": anchors,
    }


def _build_single_property_archetypes() -> list[dict[str, Any]]:
    """54 single-property concentration-ladder archetypes (incl. 11 canonical recipes)."""
    return [
        # 0. Near-empty / trace residue
        _arch(
            "faint_tracewater",
            "痕量清液",
            "Trace Water",
            "low",
            [
                {},
                {"wet": 0.03},
            ],
        ),
        # 1. damage_strength (unbounded: 4 tiers)
        _arch(
            "faint_stingdew",
            "微蚀试液",
            "Mild Etch Reagent",
            "low",
            [
                {"damage_strength": 0.16},
                {"damage_strength": 0.26},
            ],
        ),
        _arch(
            "crystal_slurry",
            "碎晶浆",
            "Crystal Slurry",
            "mid",
            [
                {"damage_strength": 0.45},
                {"damage_strength": 0.60},
            ],
        ),
        _arch(
            "soulshard_marrow",
            "高能蚀晶液",
            "High-Energy Etch Fluid",
            "high",
            [
                {"damage_strength": 0.90},
                {"damage_strength": 1.15},
            ],
        ),
        _arch(
            "starbreaker_essence",
            "过饱和裂解液",
            "Supersaturated Lysis Fluid",
            "ultra",
            [
                {"damage_strength": 1.60},
                {"damage_strength": 2.20},
            ],
        ),
        # 2. heal_fraction (unbounded: 4 tiers)
        _arch(
            "gel_paste",
            "凝胶",
            "Gel Paste",
            "low",
            [
                {"heal_fraction": 0.12},
                {"heal_fraction": 0.20},
            ],
        ),
        _arch(
            "potion_heal",
            "精炼凝胶药剂",
            "Refined Gel Potion",
            "mid",
            [
                {"heal_fraction": 0.35},
                {"heal_fraction": 0.55},
            ],
        ),
        _arch(
            "verdant_heartmarrow",
            "活性生肌液",
            "Active Regen Serum",
            "high",
            [
                {"heal_fraction": 0.88},
                {"heal_fraction": 1.15},
            ],
        ),
        _arch(
            "ambrosial_nectar",
            "高浓再生原液",
            "Hyper-Regen Serum",
            "ultra",
            [
                {"heal_fraction": 1.60},
                {"heal_fraction": 2.20},
            ],
        ),
        # 3. burning (bounded: 3 tiers)
        _arch(
            "warm_embertea",
            "微温热液",
            "Tepid Thermal Fluid",
            "low",
            [
                {"burning": 0.18},
                {"burning": 0.30},
            ],
        ),
        _arch(
            "burning_juice",
            "燃烧汁液",
            "Burning Sap",
            "mid",
            [
                {"burning": 0.50},
                {"burning": 0.65},
            ],
        ),
        _arch(
            "crimson_magma_oil",
            "高热熔炼油",
            "High-Heat Smelt Oil",
            "high",
            [
                {"burning": 0.88},
                {"burning": 1.00},
            ],
        ),
        # 4. frost (bounded: 3 tiers)
        _arch(
            "cool_rimewater",
            "低冷试水",
            "Chilled Test Water",
            "low",
            [
                {"frost": 0.18},
                {"frost": 0.30},
            ],
        ),
        _arch(
            "glacial_pooldew",
            "低温冷媒",
            "Cryo Coolant",
            "mid",
            [
                {"frost": 0.52},
                {"frost": 0.68},
            ],
        ),
        _arch(
            "everwinter_core",
            "超低温母液",
            "Deep-Freeze Mother Liquor",
            "high",
            [
                {"frost": 0.88},
                {"frost": 1.00},
            ],
        ),
        # 5. wet (bounded: 2 tiers)
        _arch(
            "springwater_dew",
            "蒸馏滤水",
            "Distilled Filtrate",
            "mid",
            [
                {"wet": 0.22},
                {"wet": 0.50},
                {"wet": 0.72},
            ],
        ),
        _arch(
            "water",
            "清水",
            "Pure Water",
            "high",
            [
                {"wet": 0.90},
                {"wet": 1.00},
            ],
        ),
        # 6. adhesion (bounded: 3 tiers)
        _arch(
            "light_tackgum",
            "稀胶水",
            "Dilute Tack Gum",
            "low",
            [
                {"adhesion": 0.18},
                {"adhesion": 0.32},
            ],
        ),
        _arch(
            "amber_pinepitch",
            "精制松脂胶",
            "Refined Pine Resin",
            "mid",
            [
                {"adhesion": 0.55},
                {"adhesion": 0.72},
            ],
        ),
        _arch(
            "adhesion_juice",
            "魔黏液",
            "Adhesion Sap",
            "high",
            [
                {"adhesion": 0.90},
                {"adhesion": 1.00},
            ],
        ),
        # 7. flammable (bounded: 2 tiers)
        _arch(
            "turpentine_oil",
            "松节轻油",
            "Turpentine Oil",
            "mid",
            [
                {"flammable": 0.22},
                {"flammable": 0.50},
                {"flammable": 0.72},
            ],
        ),
        _arch(
            "fuel",
            "跃迁燃料",
            "Warp Fuel",
            "high",
            [
                {"flammable": 0.90},
                {"flammable": 1.00},
            ],
        ),
        # 8. agility (bounded: 3 tiers)
        _arch(
            "breezelight_tea",
            "轻质振奋液",
            "Mild Stimulant Tonic",
            "low",
            [
                {"agility": 0.18},
                {"agility": 0.30},
            ],
        ),
        _arch(
            "potion_jump",
            "轻跃药水",
            "Leap Potion",
            "mid",
            [
                {"agility": 0.50},
                {"agility": 0.68},
            ],
        ),
        _arch(
            "quicksilver_stride",
            "高活性轻汞",
            "Hyper-Kinetic Mercury",
            "high",
            [
                {"agility": 0.90},
                {"agility": 1.00},
            ],
        ),
        # 9. extension (bounded: 2 tiers)
        _arch(
            "reachweave_sap",
            "稀延展溶胶",
            "Dilute Span Sol",
            "mid",
            [
                {"extension": 0.22},
                {"extension": 0.50},
                {"extension": 0.72},
            ],
        ),
        _arch(
            "extension_juice",
            "延展液",
            "Extension Sap",
            "high",
            [
                {"extension": 0.90},
                {"extension": 1.00},
            ],
        ),
        # 10. contraction (bounded: 2 tiers)
        _arch(
            "corebind_essence",
            "凝缩试液",
            "Condensing Reagent",
            "mid",
            [
                {"contraction": 0.22},
                {"contraction": 0.50},
                {"contraction": 0.72},
            ],
        ),
        _arch(
            "implosion_quicksilver",
            "高压缩重汞",
            "Implosion Mercury",
            "high",
            [
                {"contraction": 0.90},
                {"contraction": 1.00},
            ],
        ),
        # 11. homing (bounded: 2 tiers)
        _arch(
            "lodestar_fluid",
            "磁导示踪液",
            "Magnetic Tracer Fluid",
            "mid",
            [
                {"homing": 0.22},
                {"homing": 0.50},
                {"homing": 0.72},
            ],
        ),
        _arch(
            "astral_seeker_marrow",
            "精密制导原液",
            "Precision Guidance Fluid",
            "high",
            [
                {"homing": 0.90},
                {"homing": 1.00},
            ],
        ),
        # 12. gust (bounded: 2 tiers)
        _arch(
            "galeburst_draft",
            "加压气雾液",
            "Pressurized Mist Fluid",
            "mid",
            [
                {"gust": 0.22},
                {"gust": 0.50},
                {"gust": 0.72},
            ],
        ),
        _arch(
            "tempest_eye_elixir",
            "高压湍流液",
            "High-Pressure Vortex Fluid",
            "high",
            [
                {"gust": 0.90},
                {"gust": 1.00},
            ],
        ),
        # 13. gravity (bounded: 2 tiers)
        _arch(
            "starfall_mercury",
            "重质压载汞",
            "Ballast Mercury",
            "mid",
            [
                {"gravity": 0.22},
                {"gravity": 0.50},
                {"gravity": 0.72},
            ],
        ),
        _arch(
            "abyssal_gravity_marrow",
            "超重沉降原液",
            "Hyper-Dense Sink Fluid",
            "high",
            [
                {"gravity": 0.90},
                {"gravity": 1.00},
            ],
        ),
        # 14. brittle (bounded: 3 tiers)
        _arch(
            "mild_etchwater",
            "弱蚀碱水",
            "Mild Etch Alkali",
            "low",
            [
                {"brittle": 0.18},
                {"brittle": 0.32},
            ],
        ),
        _arch(
            "shellcrack_acid",
            "脆化蚀酸",
            "Embrittling Acid",
            "mid",
            [
                {"brittle": 0.55},
                {"brittle": 0.72},
            ],
        ),
        _arch(
            "bone_ruin_vitriol",
            "强效发烟硫酸",
            "Fuming Vitriol",
            "high",
            [
                {"brittle": 0.90},
                {"brittle": 1.00},
            ],
        ),
        # 15. shock (bounded: 3 tiers)
        _arch(
            "tingling_sparkdew",
            "微电试液",
            "Low-Charge Reagent",
            "low",
            [
                {"shock": 0.18},
                {"shock": 0.32},
            ],
        ),
        _arch(
            "arcbolt_sap",
            "高压电解汁",
            "High-Volt Electrolyte",
            "mid",
            [
                {"shock": 0.55},
                {"shock": 0.72},
            ],
        ),
        _arch(
            "fulmination_marrow",
            "高能放电原液",
            "Arc-Discharge Fluid",
            "high",
            [
                {"shock": 0.90},
                {"shock": 1.00},
            ],
        ),
        # 16. blind (bounded: 3 tiers)
        _arch(
            "duskmist_ink",
            "淡碳烟墨",
            "Dilute Soot Ink",
            "low",
            [
                {"blind": 0.18},
                {"blind": 0.34},
            ],
        ),
        _arch(
            "blind_juice",
            "暗影墨汁",
            "Shadow Ink",
            "mid",
            [
                {"blind": 0.55},
                {"blind": 0.65},
            ],
        ),
        _arch(
            "pitchvoid_marrow",
            "高浓碳黑母液",
            "Dense Carbon-Black Ink",
            "high",
            [
                {"blind": 0.90},
                {"blind": 1.00},
            ],
        ),
        # 17. armor (bounded: 3 tiers)
        _arch(
            "limecoat_slurry",
            "石灰覆膜浆",
            "Limecoat Slurry",
            "low",
            [
                {"armor": 0.18},
                {"armor": 0.34},
            ],
        ),
        _arch(
            "armor_juice",
            "石甲药液",
            "Stoneplate Draft",
            "mid",
            [
                {"armor": 0.55},
                {"armor": 0.65},
            ],
        ),
        _arch(
            "bastion_ironmarrow",
            "高强硬化原浆",
            "Reinforced Hardener Slurry",
            "high",
            [
                {"armor": 0.90},
                {"armor": 1.00},
            ],
        ),
    ]


def _build_canonical_multi_archetypes() -> list[dict[str, Any]]:
    """Remaining 8 canonical multi-property in-game liquid recipes."""
    return [
        _arch(
            "bubble_water",
            "泡泡水",
            "Bubble Water",
            "mid",
            [
                {"wet": 0.50, "damage_strength": 0.35, "adhesion": 0.20},
                {"wet": 0.65, "damage_strength": 0.25, "adhesion": 0.30},
            ],
        ),
        _arch(
            "magic_glycerin",
            "魔能甘油",
            "Magic Glycerin",
            "high",
            [
                {"damage_strength": 1.0, "burning": 1.0},
                {"damage_strength": 0.75, "burning": 0.75},
            ],
        ),
        _arch(
            "frost_juice",
            "夜霜汁",
            "Nightfrost Sap",
            "mid",
            [
                {"damage_strength": 0.20, "frost": 0.50},
                {"damage_strength": 0.25, "frost": 0.38},
            ],
        ),
        _arch(
            "armor_elixir",
            "坚甲药剂",
            "Aegis Elixir",
            "high",
            [
                {"armor": 1.0, "heal_fraction": 0.15},
                {"armor": 0.80, "heal_fraction": 0.30},
            ],
        ),
        _arch(
            "crystal_thorn_liquid",
            "晶刺液",
            "Crystal Thorn Fluid",
            "mid",
            [
                {"damage_strength": 0.65, "extension": 0.35},
                {"damage_strength": 0.50, "extension": 0.60},
            ],
        ),
        _arch(
            "frost_shard_mixture",
            "霜刺合剂",
            "Frost Shard Mixture",
            "high",
            [
                {"damage_strength": 0.55, "frost": 0.75},
                {"damage_strength": 0.85, "frost": 0.90},
            ],
        ),
        _arch(
            "flame_oil",
            "烈焰油",
            "Flame Oil",
            "high",
            [
                {"damage_strength": 0.35, "burning": 0.85, "flammable": 0.60},
                {"damage_strength": 0.50, "burning": 0.70, "flammable": 0.75},
            ],
        ),
        _arch(
            "shadow_corrosion_liquid",
            "暗影蚀液",
            "Shadow Corrosion Fluid",
            "high",
            [
                {"damage_strength": 0.65, "blind": 0.80},
                {"damage_strength": 0.45, "blind": 0.55},
            ],
        ),
    ]


def _build_pairwise_archetypes() -> list[dict[str, Any]]:
    """114 emergent pairwise archetypes covering high-impact 2-property synergies."""
    return [
        # --- damage_strength + X (incl. distilled ultra variants) ---
        _arch(
            "nitroburst_oil",
            "爆裂硝油",
            "Nitroburst Oil",
            "ultra",
            [
                {"damage_strength": 1.75, "burning": 1.0},
                {"damage_strength": 1.45, "burning": 0.90},
            ],
        ),
        _arch(
            "glacier_lance_marrow",
            "超冷蚀晶原液",
            "Cryo-Lysis Concentrate",
            "ultra",
            [
                {"damage_strength": 1.65, "frost": 0.95},
                {"damage_strength": 1.35, "frost": 0.85},
            ],
        ),
        _arch(
            "bloodthorn_tonic",
            "双效刺激液",
            "Biphasic Bio-Reagent",
            "mid",
            [
                {"damage_strength": 0.55, "heal_fraction": 0.45},
                {"damage_strength": 0.35, "heal_fraction": 0.25},
                {"damage_strength": 1.10, "heal_fraction": 0.90},
            ],
        ),
        _arch(
            "razor_tidewater",
            "微晶磨蚀水",
            "Abrasive Grit Water",
            "mid",
            [
                {"damage_strength": 0.55, "wet": 0.65},
                {"damage_strength": 0.30, "wet": 0.80},
                {"damage_strength": 1.15, "wet": 0.75},
            ],
        ),
        _arch(
            "barbed_resin",
            "蚀晶黏合浆",
            "Abrasive Adhesive Paste",
            "mid",
            [
                {"damage_strength": 0.55, "adhesion": 0.65},
                {"damage_strength": 0.30, "adhesion": 0.80},
                {"damage_strength": 1.15, "adhesion": 0.80},
            ],
        ),
        _arch(
            "volatile_blasting_oil",
            "爆燃硝晶油",
            "Volatile Blasting Oil",
            "high",
            [
                {"damage_strength": 0.60, "flammable": 0.75},
                {"damage_strength": 0.35, "flammable": 0.85},
                {"damage_strength": 1.30, "flammable": 0.95},
            ],
        ),
        _arch(
            "phantom_blade_dew",
            "速效蚀切液",
            "Rapid-Etch Fluid",
            "mid",
            [
                {"damage_strength": 0.60, "agility": 0.60},
                {"damage_strength": 0.35, "agility": 0.45},
                {"damage_strength": 1.25, "agility": 0.85},
            ],
        ),
        _arch(
            "piercing_needle_mercury",
            "聚束穿蚀汞",
            "Focused-Etch Mercury",
            "mid",
            [
                {"damage_strength": 0.60, "contraction": 0.65},
                {"damage_strength": 0.30, "contraction": 0.55},
                {"damage_strength": 1.30, "contraction": 0.90},
            ],
        ),
        _arch(
            "seeker_boltfluid",
            "制导蚀液",
            "Guided Corrosive Fluid",
            "high",
            [
                {"damage_strength": 0.65, "homing": 0.65},
                {"damage_strength": 0.35, "homing": 0.55},
                {"damage_strength": 1.35, "homing": 0.90},
            ],
        ),
        _arch(
            "windshear_slurry",
            "气动磨蚀浆",
            "Pneumatic Abrasive Slurry",
            "mid",
            [
                {"damage_strength": 0.60, "gust": 0.65},
                {"damage_strength": 0.35, "gust": 0.55},
                {"damage_strength": 1.30, "gust": 0.90},
            ],
        ),
        _arch(
            "crushing_anvil_fluid",
            "重压破碎浆",
            "High-Load Crusher Slurry",
            "high",
            [
                {"damage_strength": 0.65, "gravity": 0.65},
                {"damage_strength": 0.35, "gravity": 0.55},
                {"damage_strength": 1.35, "gravity": 0.90},
            ],
        ),
        _arch(
            "bone_etch_acid",
            "强蚀脱钙酸",
            "Decalcifying Etch Acid",
            "high",
            [
                {"damage_strength": 0.65, "brittle": 0.65},
                {"damage_strength": 0.35, "brittle": 0.55},
                {"damage_strength": 1.35, "brittle": 0.95},
            ],
        ),
        _arch(
            "thunder_lance_elixir",
            "电蚀穿击液",
            "Electro-Etch Fluid",
            "high",
            [
                {"damage_strength": 0.65, "shock": 0.65},
                {"damage_strength": 0.35, "shock": 0.55},
                {"damage_strength": 1.40, "shock": 0.95},
            ],
        ),
        _arch(
            "thornguard_slurry",
            "硬晶覆甲浆",
            "Grit-Armor Slurry",
            "mid",
            [
                {"damage_strength": 0.55, "armor": 0.65},
                {"damage_strength": 0.30, "armor": 0.55},
                {"damage_strength": 1.20, "armor": 0.90},
            ],
        ),
        _arch(
            "abyss_eclipse_venom",
            "高浓暗蚀母液",
            "Concentrated Dark-Etch Fluid",
            "ultra",
            [
                {"damage_strength": 1.55, "blind": 0.95},
                {"damage_strength": 1.25, "blind": 0.85},
            ],
        ),
        # --- heal_fraction + X ---
        _arch(
            "hearthwarm_broth",
            "温热敷疗液",
            "Thermal Poultice Broth",
            "mid",
            [
                {"heal_fraction": 0.45, "burning": 0.50},
                {"heal_fraction": 0.25, "burning": 0.35},
                {"heal_fraction": 1.00, "burning": 0.80},
            ],
        ),
        _arch(
            "snowlotus_balm",
            "冷敷镇静膏",
            "Cryo-Soothing Balm",
            "mid",
            [
                {"heal_fraction": 0.45, "frost": 0.55},
                {"heal_fraction": 0.25, "frost": 0.35},
                {"heal_fraction": 1.00, "frost": 0.85},
            ],
        ),
        _arch(
            "lifespring_water",
            "等渗生理液",
            "Isotonic Saline",
            "mid",
            [
                {"heal_fraction": 0.35, "wet": 0.65},
                {"heal_fraction": 0.18, "wet": 0.80},
                {"heal_fraction": 0.95, "wet": 0.75},
            ],
        ),
        _arch(
            "woundseal_salve",
            "医用封创胶",
            "Wound-Seal Gel",
            "mid",
            [
                {"heal_fraction": 0.40, "adhesion": 0.60},
                {"heal_fraction": 0.20, "adhesion": 0.75},
                {"heal_fraction": 0.95, "adhesion": 0.85},
            ],
        ),
        _arch(
            "phoenix_oil_balm",
            "挥发再生油",
            "Volatile Regen Oil",
            "mid",
            [
                {"heal_fraction": 0.45, "flammable": 0.60},
                {"heal_fraction": 0.25, "flammable": 0.80},
                {"heal_fraction": 1.00, "flammable": 0.85},
            ],
        ),
        _arch(
            "swallow_wind_nectar",
            "速效代谢液",
            "Metabolic Boost Tonic",
            "mid",
            [
                {"heal_fraction": 0.40, "agility": 0.55},
                {"heal_fraction": 0.20, "agility": 0.40},
                {"heal_fraction": 1.00, "agility": 0.85},
            ],
        ),
        _arch(
            "evergreen_tendril_sap",
            "广谱修护溶胶",
            "Broad-Spectrum Repair Sol",
            "mid",
            [
                {"heal_fraction": 0.45, "extension": 0.60},
                {"heal_fraction": 0.25, "extension": 0.45},
                {"heal_fraction": 1.00, "extension": 0.85},
            ],
        ),
        _arch(
            "condensed_marrow_drop",
            "浓缩活性滴液",
            "Condensed Bio-Extract",
            "mid",
            [
                {"heal_fraction": 0.45, "contraction": 0.60},
                {"heal_fraction": 0.25, "contraction": 0.45},
                {"heal_fraction": 1.05, "contraction": 0.85},
            ],
        ),
        _arch(
            "mercy_beacon_dew",
            "靶向修护液",
            "Targeted Repair Serum",
            "mid",
            [
                {"heal_fraction": 0.45, "homing": 0.60},
                {"heal_fraction": 0.25, "homing": 0.45},
                {"heal_fraction": 1.00, "homing": 0.85},
            ],
        ),
        _arch(
            "springbreeze_tonic",
            "雾化舒缓剂",
            "Aerosol Soothing Mist",
            "mid",
            [
                {"heal_fraction": 0.45, "gust": 0.60},
                {"heal_fraction": 0.25, "gust": 0.45},
                {"heal_fraction": 1.00, "gust": 0.85},
            ],
        ),
        _arch(
            "earthroot_poultice",
            "重质敷料膏",
            "Heavy Poultice Paste",
            "mid",
            [
                {"heal_fraction": 0.45, "gravity": 0.60},
                {"heal_fraction": 0.25, "gravity": 0.45},
                {"heal_fraction": 1.00, "gravity": 0.85},
            ],
        ),
        _arch(
            "shedding_molt_elixir",
            "脱壳焕新液",
            "Exfoliant Regen Fluid",
            "mid",
            [
                {"heal_fraction": 0.45, "brittle": 0.60},
                {"heal_fraction": 0.25, "brittle": 0.45},
                {"heal_fraction": 1.00, "brittle": 0.85},
            ],
        ),
        _arch(
            "reviving_pulse_serum",
            "电刺激复苏液",
            "Electro-Pulse Revival Serum",
            "mid",
            [
                {"heal_fraction": 0.45, "shock": 0.60},
                {"heal_fraction": 0.25, "shock": 0.45},
                {"heal_fraction": 1.00, "shock": 0.85},
            ],
        ),
        _arch(
            "nightshade_sleep_balm",
            "遮光镇静膏",
            "Opaque Sedative Balm",
            "mid",
            [
                {"heal_fraction": 0.45, "blind": 0.60},
                {"heal_fraction": 0.25, "blind": 0.45},
                {"heal_fraction": 1.00, "blind": 0.85},
            ],
        ),
        # --- burning + X ---
        _arch(
            "quench_mist",
            "淬火白雾",
            "Quench Vapor",
            "mid",
            [
                {"burning": 0.50, "frost": 0.50},
                {"burning": 0.30, "frost": 0.30},
            ],
        ),
        _arch(
            "thermal_riftwater",
            "温差凝露",
            "Thermal-Shock Condensate",
            "high",
            [
                {"burning": 0.85, "frost": 0.85},
                {"burning": 0.90, "frost": 0.60},
                {"burning": 0.60, "frost": 0.90},
            ],
        ),
        _arch(
            "scalding_geyser_broth",
            "过热蒸汽水",
            "Superheated Steam Water",
            "mid",
            [
                {"burning": 0.55, "wet": 0.65},
                {"burning": 0.35, "wet": 0.80},
                {"burning": 0.85, "wet": 0.85},
            ],
        ),
        _arch(
            "napalm_pitch",
            "黏燃沥青",
            "Napalm Pitch",
            "high",
            [
                {"burning": 0.65, "adhesion": 0.70},
                {"burning": 0.40, "adhesion": 0.55},
                {"burning": 0.90, "adhesion": 0.90},
            ],
        ),
        _arch(
            "solar_flare_marrow",
            "高热助燃油",
            "Pyro-Catalyst Fuel",
            "high",
            [
                {"burning": 0.85, "flammable": 0.85},
                {"burning": 0.50, "flammable": 0.65},
                {"burning": 1.00, "flammable": 1.00},
            ],
        ),
        _arch(
            "cinder_sprint_tonic",
            "热激助燃液",
            "Thermal-Drive Tonic",
            "mid",
            [
                {"burning": 0.55, "agility": 0.55},
                {"burning": 0.35, "agility": 0.40},
                {"burning": 0.85, "agility": 0.85},
            ],
        ),
        _arch(
            "wildfire_tongue_sap",
            "漫燃延展油",
            "Spreading Igniter Oil",
            "mid",
            [
                {"burning": 0.60, "extension": 0.65},
                {"burning": 0.35, "extension": 0.50},
                {"burning": 0.88, "extension": 0.88},
            ],
        ),
        _arch(
            "whitehot_core_slurry",
            "白炽浓缩浆",
            "Incandescent Core Slurry",
            "high",
            [
                {"burning": 0.65, "contraction": 0.65},
                {"burning": 0.35, "contraction": 0.50},
                {"burning": 0.90, "contraction": 0.90},
            ],
        ),
        _arch(
            "will_o_wisp_oil",
            "示踪磷火油",
            "Phosphor Tracer Oil",
            "mid",
            [
                {"burning": 0.60, "homing": 0.60},
                {"burning": 0.35, "homing": 0.45},
                {"burning": 0.88, "homing": 0.88},
            ],
        ),
        _arch(
            "firestorm_draft",
            "助燃热风剂",
            "Thermal-Draft Aerosol",
            "high",
            [
                {"burning": 0.65, "gust": 0.65},
                {"burning": 0.35, "gust": 0.50},
                {"burning": 0.90, "gust": 0.90},
            ],
        ),
        _arch(
            "meteor_slag_mercury",
            "熔渣重汞",
            "Molten Slag Mercury",
            "high",
            [
                {"burning": 0.65, "gravity": 0.65},
                {"burning": 0.35, "gravity": 0.50},
                {"burning": 0.90, "gravity": 0.90},
            ],
        ),
        _arch(
            "char_crack_vitriol",
            "热解脆裂酸",
            "Pyrolysis Crack Acid",
            "high",
            [
                {"burning": 0.65, "brittle": 0.65},
                {"burning": 0.35, "brittle": 0.50},
                {"burning": 0.90, "brittle": 0.90},
            ],
        ),
        _arch(
            "plasma_arc_oil",
            "电弧热解油",
            "Arc-Pyrolysis Oil",
            "high",
            [
                {"burning": 0.65, "shock": 0.65},
                {"burning": 0.35, "shock": 0.50},
                {"burning": 0.90, "shock": 0.90},
            ],
        ),
        _arch(
            "soot_ash_ink",
            "焦灰碳烟墨",
            "Char-Ash Soot Ink",
            "mid",
            [
                {"burning": 0.55, "blind": 0.65},
                {"burning": 0.35, "blind": 0.45},
                {"burning": 0.88, "blind": 0.88},
            ],
        ),
        _arch(
            "forge_temper_oil",
            "锻炉淬火油",
            "Forge-Quench Oil",
            "mid",
            [
                {"burning": 0.55, "armor": 0.65},
                {"burning": 0.35, "armor": 0.45},
                {"burning": 0.88, "armor": 0.88},
            ],
        ),
        # --- frost + X ---
        _arch(
            "slushmelt_brine",
            "冰盐融水",
            "Slushmelt Brine",
            "mid",
            [
                {"frost": 0.55, "wet": 0.65},
                {"frost": 0.30, "wet": 0.80},
                {"frost": 0.88, "wet": 0.88},
            ],
        ),
        _arch(
            "hoarfrost_glue",
            "低温凝固胶",
            "Cryo-Set Adhesive",
            "mid",
            [
                {"frost": 0.60, "adhesion": 0.65},
                {"frost": 0.35, "adhesion": 0.50},
                {"frost": 0.88, "adhesion": 0.88},
            ],
        ),
        _arch(
            "frostfire_kerosene",
            "冷点煤油",
            "Subzero Kerosene",
            "mid",
            [
                {"frost": 0.55, "flammable": 0.65},
                {"frost": 0.35, "flammable": 0.50},
                {"frost": 0.88, "flammable": 0.88},
            ],
        ),
        _arch(
            "iceskate_glaze",
            "低阻冰滑液",
            "Low-Friction Ice Glaze",
            "mid",
            [
                {"frost": 0.55, "agility": 0.55},
                {"frost": 0.35, "agility": 0.40},
                {"frost": 0.88, "agility": 0.88},
            ],
        ),
        _arch(
            "rime_veil_sap",
            "广域冷媒溶胶",
            "Wide-Field Cryo Sol",
            "mid",
            [
                {"frost": 0.60, "extension": 0.65},
                {"frost": 0.35, "extension": 0.50},
                {"frost": 0.88, "extension": 0.88},
            ],
        ),
        _arch(
            "permafrost_crystal_drop",
            "过冷结晶液",
            "Supercooled Crystal Fluid",
            "high",
            [
                {"frost": 0.65, "contraction": 0.65},
                {"frost": 0.35, "contraction": 0.50},
                {"frost": 0.90, "contraction": 0.90},
            ],
        ),
        _arch(
            "winter_hound_dew",
            "低温示踪液",
            "Cryo-Tracer Fluid",
            "mid",
            [
                {"frost": 0.60, "homing": 0.60},
                {"frost": 0.35, "homing": 0.45},
                {"frost": 0.88, "homing": 0.88},
            ],
        ),
        _arch(
            "blizzard_draft",
            "高压冰雾剂",
            "High-Pressure Frost Aerosol",
            "high",
            [
                {"frost": 0.65, "gust": 0.65},
                {"frost": 0.35, "gust": 0.50},
                {"frost": 0.90, "gust": 0.90},
            ],
        ),
        _arch(
            "glacier_sink_mercury",
            "冷沉重汞",
            "Cryo-Sink Mercury",
            "high",
            [
                {"frost": 0.65, "gravity": 0.65},
                {"frost": 0.35, "gravity": 0.50},
                {"frost": 0.90, "gravity": 0.90},
            ],
        ),
        _arch(
            "shatterfrost_brine",
            "冷脆盐卤",
            "Cryo-Brittle Brine",
            "high",
            [
                {"frost": 0.65, "brittle": 0.65},
                {"frost": 0.35, "brittle": 0.50},
                {"frost": 0.90, "brittle": 0.90},
            ],
        ),
        _arch(
            "cryo_static_serum",
            "超导冷电液",
            "Cryo-Static Electrolyte",
            "high",
            [
                {"frost": 0.65, "shock": 0.65},
                {"frost": 0.35, "shock": 0.50},
                {"frost": 0.90, "shock": 0.90},
            ],
        ),
        _arch(
            "whiteout_ink",
            "白雾遮蔽液",
            "Whiteout Obscurant",
            "mid",
            [
                {"frost": 0.60, "blind": 0.65},
                {"frost": 0.35, "blind": 0.45},
                {"frost": 0.88, "blind": 0.88},
            ],
        ),
        _arch(
            "iceplate_glaze",
            "冻壳覆膜釉",
            "Iceplate Glaze",
            "mid",
            [
                {"frost": 0.60, "armor": 0.65},
                {"frost": 0.35, "armor": 0.45},
                {"frost": 0.88, "armor": 0.88},
            ],
        ),
        # --- wet + X ---
        _arch(
            "river_mucilage",
            "水合黏胶液",
            "Hydro-Mucilage",
            "mid",
            [
                {"wet": 0.60, "adhesion": 0.60},
                {"wet": 0.35, "adhesion": 0.45},
                {"wet": 0.88, "adhesion": 0.88},
            ],
        ),
        _arch(
            "oil_slick_emulsion",
            "油水乳浊液",
            "Oil-Slick Emulsion",
            "mid",
            [
                {"wet": 0.60, "flammable": 0.65},
                {"wet": 0.35, "flammable": 0.45},
                {"wet": 0.88, "flammable": 0.88},
            ],
        ),
        _arch(
            "waterstrider_dew",
            "低张力滑水液",
            "Surfactant Glide Water",
            "mid",
            [
                {"wet": 0.60, "agility": 0.55},
                {"wet": 0.35, "agility": 0.40},
                {"wet": 0.88, "agility": 0.88},
            ],
        ),
        _arch(
            "tidal_spread_water",
            "漫渗稀释液",
            "Diffusive Rinse Fluid",
            "mid",
            [
                {"wet": 0.60, "extension": 0.65},
                {"wet": 0.35, "extension": 0.45},
                {"wet": 0.88, "extension": 0.88},
            ],
        ),
        _arch(
            "pressurized_jetwater",
            "高压水刀液",
            "Pressurized Jetwater",
            "mid",
            [
                {"wet": 0.60, "contraction": 0.65},
                {"wet": 0.35, "contraction": 0.45},
                {"wet": 0.88, "contraction": 0.88},
            ],
        ),
        _arch(
            "dowsing_spring_fluid",
            "水文示踪剂",
            "Hydro-Tracer Dye",
            "mid",
            [
                {"wet": 0.60, "homing": 0.60},
                {"wet": 0.35, "homing": 0.45},
                {"wet": 0.88, "homing": 0.88},
            ],
        ),
        _arch(
            "monsoon_spray",
            "高压水雾剂",
            "High-Pressure Water Mist",
            "mid",
            [
                {"wet": 0.60, "gust": 0.65},
                {"wet": 0.35, "gust": 0.45},
                {"wet": 0.88, "gust": 0.88},
            ],
        ),
        _arch(
            "abyssal_trench_brine",
            "高密重盐卤",
            "Heavy-Density Brine",
            "mid",
            [
                {"wet": 0.60, "gravity": 0.65},
                {"wet": 0.35, "gravity": 0.45},
                {"wet": 0.88, "gravity": 0.88},
            ],
        ),
        _arch(
            "rust_saltwater",
            "锈蚀苦卤",
            "Rust Saltwater",
            "mid",
            [
                {"wet": 0.60, "brittle": 0.65},
                {"wet": 0.35, "brittle": 0.45},
                {"wet": 0.88, "brittle": 0.88},
            ],
        ),
        _arch(
            "thundercascade",
            "电弧电解液",
            "Arc Electrolyte",
            "high",
            [
                {"wet": 0.85, "shock": 0.85},
                {"wet": 0.90, "shock": 0.65},
            ],
        ),
        _arch(
            "arcfont_water",
            "高导电盐水",
            "Conductive Brine",
            "mid",
            [
                {"wet": 0.50, "shock": 0.50},
                {"wet": 0.35, "shock": 0.35},
            ],
        ),
        _arch(
            "murky_squid_brine",
            "浑浊墨卤",
            "Turbid Ink Brine",
            "mid",
            [
                {"wet": 0.60, "blind": 0.65},
                {"wet": 0.35, "blind": 0.45},
                {"wet": 0.88, "blind": 0.88},
            ],
        ),
        _arch(
            "coral_shell_brine",
            "钙化护膜卤",
            "Calcifying Coat Brine",
            "mid",
            [
                {"wet": 0.60, "armor": 0.65},
                {"wet": 0.35, "armor": 0.45},
                {"wet": 0.88, "armor": 0.88},
            ],
        ),
        # --- adhesion + X ---
        _arch(
            "tar_pitch_fuel",
            "焦油燃料膏",
            "Tar Pitch Fuel",
            "mid",
            [
                {"adhesion": 0.60, "flammable": 0.65},
                {"adhesion": 0.35, "flammable": 0.50},
                {"adhesion": 0.88, "flammable": 0.88},
            ],
        ),
        _arch(
            "gecko_grip_tonic",
            "高抓附润液",
            "Traction-Grip Fluid",
            "mid",
            [
                {"adhesion": 0.60, "agility": 0.55},
                {"adhesion": 0.35, "agility": 0.40},
                {"adhesion": 0.88, "agility": 0.88},
            ],
        ),
        _arch(
            "cobweb_silk_sap",
            "拉丝聚合物胶",
            "Filament Polymer Glue",
            "mid",
            [
                {"adhesion": 0.60, "extension": 0.65},
                {"adhesion": 0.35, "extension": 0.50},
                {"adhesion": 0.88, "extension": 0.88},
            ],
        ),
        _arch(
            "clamp_resin_bead",
            "快固收缩脂",
            "Shrink-Lock Resin",
            "mid",
            [
                {"adhesion": 0.60, "contraction": 0.65},
                {"adhesion": 0.35, "contraction": 0.50},
                {"adhesion": 0.88, "contraction": 0.88},
            ],
        ),
        _arch(
            "burr_latch_sap",
            "靶向黏附胶",
            "Targeted Latch Adhesive",
            "mid",
            [
                {"adhesion": 0.60, "homing": 0.60},
                {"adhesion": 0.35, "homing": 0.45},
                {"adhesion": 0.88, "homing": 0.88},
            ],
        ),
        _arch(
            "pollen_drift_glue",
            "悬浮喷涂胶",
            "Aerosol Drift Adhesive",
            "mid",
            [
                {"adhesion": 0.60, "gust": 0.60},
                {"adhesion": 0.35, "gust": 0.45},
                {"adhesion": 0.88, "gust": 0.88},
            ],
        ),
        _arch(
            "quicksand_bog_tar",
            "重质沉黏膏",
            "Heavy Quicksand Tar",
            "high",
            [
                {"adhesion": 0.65, "gravity": 0.65},
                {"adhesion": 0.35, "gravity": 0.50},
                {"adhesion": 0.90, "gravity": 0.90},
            ],
        ),
        _arch(
            "blister_sap_acid",
            "黏附蚀酸膏",
            "Adhesive Etch Paste",
            "mid",
            [
                {"adhesion": 0.60, "brittle": 0.65},
                {"adhesion": 0.35, "brittle": 0.50},
                {"adhesion": 0.88, "brittle": 0.88},
            ],
        ),
        _arch(
            "static_amber_gum",
            "静电树脂胶",
            "Static Amber Gum",
            "mid",
            [
                {"adhesion": 0.60, "shock": 0.65},
                {"adhesion": 0.35, "shock": 0.50},
                {"adhesion": 0.88, "shock": 0.88},
            ],
        ),
        _arch(
            "blindfold_pitch",
            "遮光黑沥青",
            "Blackout Pitch",
            "mid",
            [
                {"adhesion": 0.60, "blind": 0.65},
                {"adhesion": 0.35, "blind": 0.50},
                {"adhesion": 0.88, "blind": 0.88},
            ],
        ),
        _arch(
            "mortar_carapace_paste",
            "砂浆封固膏",
            "Mortar Seal Paste",
            "mid",
            [
                {"adhesion": 0.60, "armor": 0.65},
                {"adhesion": 0.35, "armor": 0.50},
                {"adhesion": 0.88, "armor": 0.88},
            ],
        ),
        # --- flammable + X ---
        _arch(
            "afterburner_spirit",
            "高辛烷助推液",
            "Afterburner Spirit",
            "mid",
            [
                {"flammable": 0.65, "agility": 0.55},
                {"flammable": 0.40, "agility": 0.40},
                {"flammable": 0.88, "agility": 0.88},
            ],
        ),
        _arch(
            "oil_mist_naphtha",
            "漫雾石脑油",
            "Oil-Mist Naphtha",
            "mid",
            [
                {"flammable": 0.65, "extension": 0.65},
                {"flammable": 0.40, "extension": 0.45},
                {"flammable": 0.88, "extension": 0.88},
            ],
        ),
        _arch(
            "compressed_ether_fuel",
            "压缩乙醚燃料",
            "Compressed Ether Fuel",
            "high",
            [
                {"flammable": 0.65, "contraction": 0.65},
                {"flammable": 0.40, "contraction": 0.45},
                {"flammable": 0.90, "contraction": 0.90},
            ],
        ),
        _arch(
            "beacon_lamp_oil",
            "信标引燃油",
            "Beacon Lamp Oil",
            "mid",
            [
                {"flammable": 0.65, "homing": 0.60},
                {"flammable": 0.40, "homing": 0.45},
                {"flammable": 0.88, "homing": 0.88},
            ],
        ),
        _arch(
            "aerosol_blast_fuel",
            "气溶爆燃油",
            "Aerosol Blast Fuel",
            "high",
            [
                {"flammable": 0.65, "gust": 0.65},
                {"flammable": 0.40, "gust": 0.45},
                {"flammable": 0.90, "gust": 0.90},
            ],
        ),
        _arch(
            "heavy_crude_oil",
            "重质原油",
            "Heavy Crude Oil",
            "mid",
            [
                {"flammable": 0.65, "gravity": 0.65},
                {"flammable": 0.40, "gravity": 0.45},
                {"flammable": 0.88, "gravity": 0.88},
            ],
        ),
        _arch(
            "sulfur_corrosive_oil",
            "硫蚀燃酸油",
            "Sulfur Corrosive Oil",
            "mid",
            [
                {"flammable": 0.65, "brittle": 0.65},
                {"flammable": 0.40, "brittle": 0.45},
                {"flammable": 0.88, "brittle": 0.88},
            ],
        ),
        _arch(
            "spark_ignition_oil",
            "电火引燃油",
            "Spark-Ignition Oil",
            "high",
            [
                {"flammable": 0.65, "shock": 0.65},
                {"flammable": 0.40, "shock": 0.45},
                {"flammable": 0.90, "shock": 0.90},
            ],
        ),
        _arch(
            "smokescreen_oil",
            "发烟遮蔽油",
            "Smokescreen Oil",
            "mid",
            [
                {"flammable": 0.65, "blind": 0.65},
                {"flammable": 0.40, "blind": 0.45},
                {"flammable": 0.88, "blind": 0.88},
            ],
        ),
        _arch(
            "reactive_plate_oil",
            "反应护甲油",
            "Reactive Plate Oil",
            "mid",
            [
                {"flammable": 0.65, "armor": 0.65},
                {"flammable": 0.40, "armor": 0.45},
                {"flammable": 0.88, "armor": 0.88},
            ],
        ),
        # --- agility + remaining ---
        _arch(
            "strider_reach_dew",
            "广域助动液",
            "Extended-Stride Fluid",
            "mid",
            [
                {"agility": 0.60, "extension": 0.60},
                {"agility": 0.35, "extension": 0.45},
                {"agility": 0.88, "extension": 0.88},
            ],
        ),
        _arch(
            "blink_step_mercury",
            "瞬缩轻汞",
            "Phase-Shift Mercury",
            "high",
            [
                {"agility": 0.60, "contraction": 0.65},
                {"agility": 0.35, "contraction": 0.45},
                {"agility": 0.88, "contraction": 0.88},
            ],
        ),
        _arch(
            "falcon_pursuit_dew",
            "高速追踪液",
            "High-Speed Tracer Fluid",
            "mid",
            [
                {"agility": 0.60, "homing": 0.65},
                {"agility": 0.35, "homing": 0.45},
                {"agility": 0.88, "homing": 0.88},
            ],
        ),
        _arch(
            "zephyr_dew",
            "气动减阻露",
            "Aerodynamic Slip Dew",
            "high",
            [
                {"agility": 0.65, "gust": 0.65},
                {"agility": 0.35, "gust": 0.45},
                {"agility": 0.90, "gust": 0.90},
            ],
        ),
        _arch(
            "orbit_dancer_fluid",
            "离心平衡液",
            "Centrifugal Balance Fluid",
            "mid",
            [
                {"agility": 0.60, "gravity": 0.60},
                {"agility": 0.35, "gravity": 0.45},
                {"agility": 0.88, "gravity": 0.88},
            ],
        ),
        _arch(
            "glass_runner_tonic",
            "高脆速动液",
            "High-Stress Kinetic Fluid",
            "mid",
            [
                {"agility": 0.60, "brittle": 0.60},
                {"agility": 0.35, "brittle": 0.45},
                {"agility": 0.88, "brittle": 0.88},
            ],
        ),
        _arch(
            "volt_sprint_elixir",
            "电激加速液",
            "Electro-Kinetic Boost",
            "high",
            [
                {"agility": 0.65, "shock": 0.65},
                {"agility": 0.35, "shock": 0.45},
                {"agility": 0.90, "shock": 0.90},
            ],
        ),
        _arch(
            "shadowstep_ink",
            "隐蔽速行墨",
            "Stealth-Slip Ink",
            "mid",
            [
                {"agility": 0.60, "blind": 0.65},
                {"agility": 0.35, "blind": 0.45},
                {"agility": 0.88, "blind": 0.88},
            ],
        ),
        _arch(
            "skirmisher_scale_tonic",
            "轻甲缓冲液",
            "Light-Plate Buffer Fluid",
            "mid",
            [
                {"agility": 0.60, "armor": 0.65},
                {"agility": 0.35, "armor": 0.45},
                {"agility": 0.88, "armor": 0.88},
            ],
        ),
        # --- extension / contraction / homing / gust / gravity / brittle / shock / blind / armor ---
        _arch(
            "accordion_prism_fluid",
            "双向伸缩液",
            "Biaxial Elastic Fluid",
            "mid",
            [
                {"extension": 0.60, "contraction": 0.60},
                {"extension": 0.35, "contraction": 0.35},
                {"extension": 0.88, "contraction": 0.88},
            ],
        ),
        _arch(
            "horizon_seeker_sap",
            "远程探测液",
            "Long-Range Sensor Fluid",
            "mid",
            [
                {"extension": 0.60, "homing": 0.65},
                {"extension": 0.35, "homing": 0.45},
                {"extension": 0.88, "homing": 0.88},
            ],
        ),
        _arch(
            "skyline_squall_sap",
            "广域气溶胶",
            "Wide-Field Aerosol",
            "mid",
            [
                {"extension": 0.60, "gust": 0.65},
                {"extension": 0.35, "gust": 0.45},
                {"extension": 0.88, "gust": 0.88},
            ],
        ),
        _arch(
            "tidal_field_mercury",
            "广域压载汞",
            "Wide-Field Ballast Mercury",
            "mid",
            [
                {"extension": 0.60, "gravity": 0.65},
                {"extension": 0.35, "gravity": 0.45},
                {"extension": 0.88, "gravity": 0.88},
            ],
        ),
        _arch(
            "splinter_mist_acid",
            "漫雾蚀脆酸",
            "Dispersed Etch Mist",
            "mid",
            [
                {"extension": 0.60, "brittle": 0.65},
                {"extension": 0.35, "brittle": 0.45},
                {"extension": 0.88, "brittle": 0.88},
            ],
        ),
        _arch(
            "chain_arc_sap",
            "链式导电液",
            "Chain-Arc Electrolyte",
            "high",
            [
                {"extension": 0.65, "shock": 0.65},
                {"extension": 0.35, "shock": 0.45},
                {"extension": 0.90, "shock": 0.90},
            ],
        ),
        _arch(
            "shroud_curtain_ink",
            "广域烟幕墨",
            "Curtain-Smoke Ink",
            "mid",
            [
                {"extension": 0.60, "blind": 0.65},
                {"extension": 0.35, "blind": 0.45},
                {"extension": 0.88, "blind": 0.88},
            ],
        ),
        _arch(
            "bulwark_canopy_draft",
            "广域覆膜浆",
            "Canopy-Coat Slurry",
            "mid",
            [
                {"extension": 0.60, "armor": 0.65},
                {"extension": 0.35, "armor": 0.45},
                {"extension": 0.88, "armor": 0.88},
            ],
        ),
        _arch(
            "pinpoint_lock_mercury",
            "定点校准汞",
            "Pinpoint-Lock Mercury",
            "high",
            [
                {"contraction": 0.65, "homing": 0.65},
                {"contraction": 0.35, "homing": 0.45},
                {"contraction": 0.90, "homing": 0.90},
            ],
        ),
        _arch(
            "vacuum_implosion_draft",
            "真空负压液",
            "Vacuum Implosion Fluid",
            "high",
            [
                {"contraction": 0.65, "gust": 0.65},
                {"contraction": 0.35, "gust": 0.45},
                {"contraction": 0.90, "gust": 0.90},
            ],
        ),
        _arch(
            "singularity_mercury",
            "高密坍缩汞",
            "Singularity Mercury",
            "high",
            [
                {"gravity": 0.65, "contraction": 0.65},
                {"gravity": 0.35, "contraction": 0.45},
                {"gravity": 0.92, "contraction": 0.92},
            ],
        ),
        _arch(
            "microfracture_vitriol",
            "聚点微裂酸",
            "Microfracture Vitriol",
            "high",
            [
                {"contraction": 0.65, "brittle": 0.65},
                {"contraction": 0.35, "brittle": 0.45},
                {"contraction": 0.90, "brittle": 0.90},
            ],
        ),
        _arch(
            "capacitor_spark_mercury",
            "蓄能电容汞",
            "Capacitor Mercury",
            "high",
            [
                {"contraction": 0.65, "shock": 0.65},
                {"contraction": 0.35, "shock": 0.45},
                {"contraction": 0.90, "shock": 0.90},
            ],
        ),
        _arch(
            "blackhole_ink",
            "浓缩吸光墨",
            "Condensed Blackout Ink",
            "high",
            [
                {"contraction": 0.65, "blind": 0.65},
                {"contraction": 0.35, "blind": 0.45},
                {"contraction": 0.90, "blind": 0.90},
            ],
        ),
        _arch(
            "dense_obsidian_slurry",
            "致密硬化浆",
            "Dense Hardener Slurry",
            "high",
            [
                {"contraction": 0.65, "armor": 0.65},
                {"contraction": 0.35, "armor": 0.45},
                {"contraction": 0.90, "armor": 0.90},
            ],
        ),
        _arch(
            "hawkwind_arrow_fluid",
            "气流制导液",
            "Airflow-Guided Fluid",
            "mid",
            [
                {"homing": 0.60, "gust": 0.65},
                {"homing": 0.35, "gust": 0.45},
                {"homing": 0.88, "gust": 0.88},
            ],
        ),
        _arch(
            "orbital_lock_mercury",
            "重力锁定汞",
            "Gravity-Lock Mercury",
            "high",
            [
                {"homing": 0.65, "gravity": 0.65},
                {"homing": 0.35, "gravity": 0.45},
                {"homing": 0.90, "gravity": 0.90},
            ],
        ),
        _arch(
            "weakpoint_etch_fluid",
            "寻隙蚀酸液",
            "Weakpoint Etch Fluid",
            "high",
            [
                {"homing": 0.65, "brittle": 0.65},
                {"homing": 0.35, "brittle": 0.45},
                {"homing": 0.90, "brittle": 0.90},
            ],
        ),
        _arch(
            "homing_arc_elixir",
            "示踪电导液",
            "Guided-Arc Electrolyte",
            "high",
            [
                {"homing": 0.65, "shock": 0.65},
                {"homing": 0.35, "shock": 0.45},
                {"homing": 0.90, "shock": 0.90},
            ],
        ),
        _arch(
            "nightstalker_ink",
            "暗场示踪墨",
            "Dark-Field Tracer Ink",
            "mid",
            [
                {"homing": 0.60, "blind": 0.65},
                {"homing": 0.35, "blind": 0.45},
                {"homing": 0.88, "blind": 0.88},
            ],
        ),
        _arch(
            "aegis_orbit_draft",
            "自寻防护液",
            "Auto-Shielding Fluid",
            "mid",
            [
                {"homing": 0.60, "armor": 0.65},
                {"homing": 0.35, "armor": 0.45},
                {"homing": 0.88, "armor": 0.88},
            ],
        ),
        _arch(
            "cyclone_vortex_mercury",
            "旋流压载汞",
            "Vortex Ballast Mercury",
            "high",
            [
                {"gust": 0.65, "gravity": 0.65},
                {"gust": 0.35, "gravity": 0.45},
                {"gust": 0.90, "gravity": 0.90},
            ],
        ),
        _arch(
            "sandblast_scour_draft",
            "喷砂磨蚀液",
            "Sandblast Scour Fluid",
            "mid",
            [
                {"gust": 0.60, "brittle": 0.65},
                {"gust": 0.35, "brittle": 0.45},
                {"gust": 0.88, "brittle": 0.88},
            ],
        ),
        _arch(
            "thunderhead_gale_elixir",
            "高压电离气溶胶",
            "Ionized Storm Aerosol",
            "high",
            [
                {"gust": 0.65, "shock": 0.65},
                {"gust": 0.35, "shock": 0.45},
                {"gust": 0.90, "shock": 0.90},
            ],
        ),
        _arch(
            "duststorm_ink",
            "扬尘遮蔽墨",
            "Dust-Cloud Obscurant",
            "mid",
            [
                {"gust": 0.60, "blind": 0.65},
                {"gust": 0.35, "blind": 0.45},
                {"gust": 0.88, "blind": 0.88},
            ],
        ),
        _arch(
            "windwall_ward_draft",
            "气幕阻尼液",
            "Air-Curtain Buffer",
            "mid",
            [
                {"gust": 0.60, "armor": 0.65},
                {"gust": 0.35, "armor": 0.45},
                {"gust": 0.88, "armor": 0.88},
            ],
        ),
        _arch(
            "crush_shatter_acid",
            "重压脆化酸",
            "High-Load Brittle Acid",
            "high",
            [
                {"gravity": 0.65, "brittle": 0.65},
                {"gravity": 0.35, "brittle": 0.45},
                {"gravity": 0.90, "brittle": 0.90},
            ],
        ),
        _arch(
            "magnetar_pulse_mercury",
            "强磁脉冲汞",
            "Magneto-Pulse Mercury",
            "high",
            [
                {"gravity": 0.65, "shock": 0.65},
                {"gravity": 0.35, "shock": 0.45},
                {"gravity": 0.90, "shock": 0.90},
            ],
        ),
        _arch(
            "event_horizon_ink",
            "重沉遮光墨",
            "Heavy-Sink Blackout Ink",
            "high",
            [
                {"gravity": 0.65, "blind": 0.65},
                {"gravity": 0.35, "blind": 0.45},
                {"gravity": 0.90, "blind": 0.90},
            ],
        ),
        _arch(
            "juggernaut_lead_draft",
            "重铅硬化浆",
            "Lead-Ballast Hardener",
            "high",
            [
                {"gravity": 0.65, "armor": 0.65},
                {"gravity": 0.35, "armor": 0.45},
                {"gravity": 0.90, "armor": 0.90},
            ],
        ),
        _arch(
            "shortcircuit_vitriol",
            "击穿脆蚀酸",
            "Shortcircuit Vitriol",
            "high",
            [
                {"brittle": 0.65, "shock": 0.65},
                {"brittle": 0.35, "shock": 0.45},
                {"brittle": 0.90, "shock": 0.90},
            ],
        ),
        _arch(
            "blight_rot_ink",
            "暗蚀腐化墨",
            "Corrosive Soot Ink",
            "mid",
            [
                {"brittle": 0.60, "blind": 0.65},
                {"brittle": 0.35, "blind": 0.45},
                {"brittle": 0.88, "blind": 0.88},
            ],
        ),
        _arch(
            "paradox_shellfluid",
            "脆壳硬化液",
            "Brittle-Shell Hardener",
            "high",
            [
                {"armor": 0.65, "brittle": 0.65},
                {"armor": 0.35, "brittle": 0.45},
                {"armor": 0.90, "brittle": 0.90},
            ],
        ),
        _arch(
            "flashbang_ink",
            "闪光致盲液",
            "Flashbang Reagent",
            "high",
            [
                {"shock": 0.65, "blind": 0.65},
                {"shock": 0.35, "blind": 0.45},
                {"shock": 0.90, "blind": 0.90},
            ],
        ),
        _arch(
            "faraday_plate_elixir",
            "法拉第屏蔽液",
            "Faraday Shield Fluid",
            "high",
            [
                {"shock": 0.65, "armor": 0.65},
                {"shock": 0.35, "armor": 0.45},
                {"shock": 0.90, "armor": 0.90},
            ],
        ),
        _arch(
            "obsidian_veil_draft",
            "黑曜遮蔽浆",
            "Obsidian Coat Slurry",
            "mid",
            [
                {"blind": 0.60, "armor": 0.65},
                {"blind": 0.35, "armor": 0.45},
                {"blind": 0.88, "armor": 0.88},
            ],
        ),
    ]


def _build_multi_property_archetypes() -> list[dict[str, Any]]:
    """36 evocative 3-to-6 property multi-synergy and wild-mix archetypes."""
    return [
        # --- Signature 3-property tactical & emergent brews ---
        _arch(
            "light_eater_tar",
            "吸光焦油膏",
            "Light-Absorbing Tar",
            "high",
            [
                {"blind": 0.70, "adhesion": 0.65, "damage_strength": 0.60},
                {"blind": 0.50, "adhesion": 0.45, "damage_strength": 0.40},
            ],
        ),
        _arch(
            "hellfire_napalm",
            "高粘爆燃膏",
            "High-Tack Napalm",
            "high",
            [
                {"burning": 0.75, "flammable": 0.70, "adhesion": 0.65},
                {"burning": 0.65, "flammable": 0.55, "adhesion": 0.55, "damage_strength": 0.50},
            ],
        ),
        _arch(
            "steam_shatter_soup",
            "热震裂解液",
            "Thermal-Shock Lysis Fluid",
            "high",
            [
                {"burning": 0.60, "frost": 0.60, "wet": 0.60},
                {"burning": 0.45, "frost": 0.45, "wet": 0.55, "damage_strength": 0.30},
            ],
        ),
        _arch(
            "tempest_squall_elixir",
            "高压电雾水",
            "Pressurized Arc Spray",
            "high",
            [
                {"wet": 0.65, "shock": 0.70, "gust": 0.65},
                {"wet": 0.50, "shock": 0.55, "gust": 0.50, "damage_strength": 0.45},
            ],
        ),
        _arch(
            "glacial_gale_slurry",
            "极冷气雾浆",
            "Cryo-Gale Slurry",
            "high",
            [
                {"frost": 0.70, "gust": 0.65, "damage_strength": 0.60},
                {"frost": 0.55, "gust": 0.55, "wet": 0.55},
            ],
        ),
        _arch(
            "sunder_bolt_vitriol",
            "电蚀碎甲酸",
            "Electro-Sunder Acid",
            "high",
            [
                {"damage_strength": 0.70, "brittle": 0.65, "shock": 0.65},
                {"damage_strength": 0.50, "brittle": 0.50, "shock": 0.50},
            ],
        ),
        _arch(
            "astral_lance_serum",
            "长距聚束制导液",
            "Long-Beam Guidance Fluid",
            "high",
            [
                {"damage_strength": 0.70, "homing": 0.65, "extension": 0.60},
                {"damage_strength": 0.50, "homing": 0.50, "contraction": 0.55},
            ],
        ),
        _arch(
            "void_crusher_mercury",
            "负压沉蚀汞",
            "Implosion Crusher Mercury",
            "high",
            [
                {"gravity": 0.70, "contraction": 0.65, "damage_strength": 0.65},
                {"gravity": 0.60, "contraction": 0.60, "blind": 0.60},
            ],
        ),
        _arch(
            "frostbite_mire",
            "冻泥阻尼浆",
            "Frostbite Mire Slurry",
            "mid",
            [
                {"frost": 0.55, "adhesion": 0.55, "wet": 0.55},
                {"frost": 0.50, "adhesion": 0.55, "damage_strength": 0.45},
            ],
        ),
        _arch(
            "ember_vortex_oil",
            "旋流爆燃油",
            "Vortex Ignition Oil",
            "high",
            [
                {"burning": 0.65, "gust": 0.65, "flammable": 0.60},
                {"burning": 0.60, "gust": 0.55, "damage_strength": 0.60},
            ],
        ),
        _arch(
            "phantom_hunter_dew",
            "隐蔽追踪试剂",
            "Stealth-Tracker Reagent",
            "high",
            [
                {"agility": 0.65, "homing": 0.60, "blind": 0.60},
                {"agility": 0.55, "homing": 0.55, "gust": 0.55},
            ],
        ),
        _arch(
            "paladin_bastion_nectar",
            "广域护生原液",
            "Shield-Regen Serum",
            "high",
            [
                {"heal_fraction": 0.55, "armor": 0.75, "wet": 0.50},
                {"heal_fraction": 0.45, "armor": 0.65, "extension": 0.50},
                {"heal_fraction": 0.50, "armor": 0.70, "frost": 0.50},
            ],
        ),
        _arch(
            "windrunner_vital_dew",
            "气动复苏露",
            "Aero-Vitality Tonic",
            "mid",
            [
                {"heal_fraction": 0.45, "agility": 0.60, "gust": 0.55},
                {"heal_fraction": 0.40, "agility": 0.55, "wet": 0.55},
            ],
        ),
        _arch(
            "shadow_curse_acid",
            "重沉暗蚀酸",
            "Heavy Shadow-Etch Acid",
            "high",
            [
                {"blind": 0.65, "brittle": 0.65, "damage_strength": 0.65},
                {"blind": 0.55, "brittle": 0.55, "gravity": 0.55},
            ],
        ),
        _arch(
            "magnet_storm_mercury",
            "磁暴电导汞",
            "Magneto-Arc Mercury",
            "high",
            [
                {"gravity": 0.65, "shock": 0.65, "homing": 0.60},
                {"gravity": 0.55, "shock": 0.60, "damage_strength": 0.60},
            ],
        ),
        _arch(
            "prism_flare_elixir",
            "强光闪爆液",
            "Prism-Flare Reagent",
            "high",
            [
                {"burning": 0.60, "shock": 0.60, "blind": 0.60},
                {"burning": 0.55, "shock": 0.55, "damage_strength": 0.60},
            ],
        ),
        _arch(
            "iron_thorn_balm",
            "硬甲修护膏",
            "Armored Repair Balm",
            "mid",
            [
                {"armor": 0.65, "damage_strength": 0.50, "heal_fraction": 0.40},
                {"armor": 0.60, "adhesion": 0.55, "heal_fraction": 0.40},
            ],
        ),
        _arch(
            "razor_web_slurry",
            "蚀晶拉丝浆",
            "Abrasive Web Slurry",
            "mid",
            [
                {"damage_strength": 0.55, "adhesion": 0.55, "extension": 0.55},
                {"damage_strength": 0.50, "adhesion": 0.50, "brittle": 0.55},
            ],
        ),
        _arch(
            "shatter_ice_spike",
            "聚冷脆裂液",
            "Cryo-Fracture Fluid",
            "high",
            [
                {"frost": 0.65, "brittle": 0.65, "damage_strength": 0.65},
                {"frost": 0.55, "contraction": 0.60, "damage_strength": 0.60},
            ],
        ),
        _arch(
            "cinder_shroud_pitch",
            "燃灰遮蔽膏",
            "Cinder-Shroud Pitch",
            "mid",
            [
                {"burning": 0.55, "blind": 0.60, "flammable": 0.55},
                {"burning": 0.50, "blind": 0.55, "adhesion": 0.55},
            ],
        ),
        # --- Wild 4-to-6 property mixes partitioned by dominant alchemical vibe ---
        _arch(
            "elemental_maelstrom_brew",
            "多相失稳混液",
            "Polyphase Unstable Mix",
            "high",
            [
                {"burning": 0.55, "frost": 0.55, "shock": 0.55, "gust": 0.55},
                {"burning": 0.45, "frost": 0.45, "wet": 0.45, "shock": 0.45, "gust": 0.45},
            ],
        ),
        _arch(
            "volcanic_caldera_slag",
            "高温熔渣浆",
            "Caldera Slag Slurry",
            "high",
            [
                {"burning": 0.65, "flammable": 0.60, "damage_strength": 0.60, "gravity": 0.50},
                {"burning": 0.55, "flammable": 0.50, "adhesion": 0.50, "brittle": 0.45, "damage_strength": 0.50},
            ],
        ),
        _arch(
            "polar_aurora_elixir",
            "极冷电离液",
            "Polar Ionization Fluid",
            "high",
            [
                {"frost": 0.65, "wet": 0.55, "shock": 0.55, "blind": 0.45},
                {"frost": 0.55, "gust": 0.50, "brittle": 0.50, "damage_strength": 0.50},
            ],
        ),
        _arch(
            "abyssal_mire_ichor",
            "深层腐殖淤浆",
            "Deep-Mire Corrosive Sludge",
            "high",
            [
                {"blind": 0.60, "adhesion": 0.55, "gravity": 0.55, "brittle": 0.55},
                {"blind": 0.50, "wet": 0.50, "adhesion": 0.50, "brittle": 0.50, "damage_strength": 0.45},
            ],
        ),
        _arch(
            "astral_prism_nectar",
            "多维折射试液",
            "Multiaxial Prism Fluid",
            "high",
            [
                {"homing": 0.60, "extension": 0.55, "contraction": 0.55, "agility": 0.55},
                {"homing": 0.50, "gravity": 0.50, "gust": 0.50, "extension": 0.45, "agility": 0.45},
                {"agility": 0.55, "gust": 0.55, "contraction": 0.55, "extension": 0.55},
            ],
        ),
        _arch(
            "cataclysm_catalyst",
            "临界反应催化剂",
            "Critical-Phase Catalyst",
            "ultra",
            [
                {"damage_strength": 1.15, "burning": 0.65, "shock": 0.65, "brittle": 0.60},
                {"damage_strength": 0.95, "frost": 0.55, "gravity": 0.55, "brittle": 0.55, "contraction": 0.50},
                {"armor": 0.60, "damage_strength": 0.60, "brittle": 0.55, "burning": 0.55},
            ],
        ),
        _arch(
            "panacea_garden_broth",
            "广谱复合营养液",
            "Broad-Spectrum Bio-Broth",
            "high",
            [
                {"heal_fraction": 0.65, "armor": 0.55, "agility": 0.50, "wet": 0.50},
                {"heal_fraction": 0.50, "armor": 0.45, "extension": 0.45, "gust": 0.45, "wet": 0.45},
                {"heal_fraction": 1.05, "armor": 0.70, "shock": 0.60, "gust": 0.60},
            ],
        ),
        _arch(
            "storm_cauldron_soup",
            "沸腾电离混液",
            "Boiling Ionized Soup",
            "high",
            [
                {"shock": 0.65, "gust": 0.60, "wet": 0.55, "agility": 0.50},
                {"shock": 0.55, "gust": 0.50, "homing": 0.50, "extension": 0.45, "damage_strength": 0.45},
            ],
        ),
        _arch(
            "primordial_ooze_broth",
            "原生复合原浆",
            "Primordial Composite Ooze",
            "mid",
            [
                {"damage_strength": 0.50, "heal_fraction": 0.45, "adhesion": 0.50, "wet": 0.50, "gravity": 0.45},
                {"damage_strength": 0.35, "heal_fraction": 0.35, "burning": 0.35, "frost": 0.35, "wet": 0.35},
                {"wet": 0.25, "heal_fraction": 0.20, "adhesion": 0.25, "agility": 0.25, "armor": 0.25},
            ],
        ),
    ]


def _build_round1_emergent_archetypes() -> list[dict[str, Any]]:
    """22 Round-1 Teacher Review emergent & split archetypes (220 -> 242)."""
    return [
        # --- In-game magic_glycerin / flame_oil 3-prop emergent teams ---
        _arch(
            "slag_bulwark_oil",
            "耐压燃渣油",
            "Pressurized Slag Oil",
            "high",
            [
                {"damage_strength": 0.45, "burning": 0.45, "armor": 0.55},
                {"damage_strength": 0.30, "burning": 0.30, "armor": 0.72},
                {"damage_strength": 0.65, "burning": 0.65, "armor": 0.75},
                {"damage_strength": 0.35, "burning": 0.55, "flammable": 0.35, "armor": 0.65},
                {"damage_strength": 0.25, "burning": 0.45, "flammable": 0.30, "armor": 0.65, "heal_fraction": 0.12},
            ],
        ),
        _arch(
            "scalding_cinder_broth",
            "高温沸灰液",
            "Scalding Ash Broth",
            "mid",
            [
                {"damage_strength": 0.40, "burning": 0.40, "wet": 0.55},
                {"damage_strength": 0.28, "burning": 0.28, "wet": 0.72},
                {"damage_strength": 0.55, "burning": 0.55, "wet": 0.35},
                {"damage_strength": 0.30, "burning": 0.55, "flammable": 0.35, "wet": 0.50},
                {"damage_strength": 0.35, "burning": 0.45, "wet": 0.45, "adhesion": 0.20},
                {"damage_strength": 0.30, "burning": 0.50, "flammable": 0.30, "wet": 0.40, "adhesion": 0.20},
            ],
        ),
        _arch(
            "phoenix_blood_draft",
            "热激再生血浆",
            "Thermo-Regen Bio-Fluid",
            "mid",
            [
                {"damage_strength": 0.40, "burning": 0.40, "heal_fraction": 0.25},
                {"damage_strength": 0.65, "burning": 0.65, "heal_fraction": 0.15},
                {"damage_strength": 0.30, "burning": 0.30, "heal_fraction": 0.50},
                {"damage_strength": 0.25, "burning": 0.55, "flammable": 0.35, "heal_fraction": 0.25},
                {"damage_strength": 0.65, "burning": 0.65, "heal_fraction": 0.65},
            ],
        ),
        _arch(
            "ember_lance_sap",
            "延展燃蚀液",
            "Extended Pyro-Etch Fluid",
            "high",
            [
                {"damage_strength": 0.45, "burning": 0.45, "extension": 0.55},
                {"damage_strength": 0.30, "burning": 0.30, "extension": 0.75},
                {"damage_strength": 0.70, "burning": 0.70, "extension": 0.65},
                {"damage_strength": 0.35, "burning": 0.55, "flammable": 0.35, "extension": 0.55},
                {"damage_strength": 0.45, "burning": 0.55, "flammable": 0.35, "extension": 0.30},
            ],
        ),
        _arch(
            "charred_eclipse_ink",
            "碳烟焦油墨",
            "Carbon-Soot Tar",
            "high",
            [
                {"damage_strength": 0.45, "burning": 0.45, "blind": 0.45},
                {"damage_strength": 0.65, "burning": 0.65, "blind": 0.55},
                {"damage_strength": 0.35, "burning": 0.60, "flammable": 0.40, "blind": 0.45},
                {"damage_strength": 0.55, "burning": 0.55, "flammable": 0.35, "blind": 0.65},
                {"damage_strength": 0.90, "burning": 0.80, "blind": 0.70},
            ],
        ),
        # --- In-game frost / bubble_water 3-prop emergent teams ---
        _arch(
            "hoarfrost_spear_sap",
            "延展冷蚀液",
            "Extended Cryo-Etch Fluid",
            "high",
            [
                {"damage_strength": 0.45, "frost": 0.50, "extension": 0.50},
                {"damage_strength": 0.30, "frost": 0.38, "extension": 0.70},
                {"damage_strength": 0.75, "frost": 0.75, "extension": 0.65},
                {"damage_strength": 0.40, "frost": 0.45, "extension": 0.40, "blind": 0.35},
            ],
        ),
        _arch(
            "abyssal_frost_ink",
            "冷暗蚀刻墨",
            "Cryo-Shadow Etch Ink",
            "high",
            [
                {"damage_strength": 0.45, "frost": 0.50, "blind": 0.50},
                {"damage_strength": 0.30, "frost": 0.38, "blind": 0.65},
                {"damage_strength": 0.75, "frost": 0.75, "blind": 0.75},
                {"damage_strength": 0.45, "frost": 0.45, "burning": 0.40, "blind": 0.45},
            ],
        ),
        _arch(
            "glacier_foam_brine",
            "冰沫冷盐水",
            "Frosted Foam Brine",
            "mid",
            [
                {"wet": 0.45, "frost": 0.45, "damage_strength": 0.35, "adhesion": 0.20},
                {"wet": 0.35, "frost": 0.55, "damage_strength": 0.40, "adhesion": 0.15},
                {"wet": 0.45, "frost": 0.35, "damage_strength": 0.25, "armor": 0.35},
                {"wet": 0.65, "frost": 0.65, "damage_strength": 0.55, "adhesion": 0.45},
            ],
        ),
        _arch(
            "frosted_ember_tonic",
            "冷热交替淬液",
            "Thermal-Cycle Quench Fluid",
            "high",
            [
                {"damage_strength": 0.50, "burning": 0.50, "frost": 0.45},
                {"damage_strength": 0.35, "burning": 0.55, "flammable": 0.35, "frost": 0.40},
                {"damage_strength": 0.75, "burning": 0.75, "frost": 0.70},
                {"damage_strength": 0.45, "burning": 0.50, "flammable": 0.30, "frost": 0.40, "blind": 0.35},
            ],
        ),
        # --- Over-broad splits & high-density far cluster teams ---
        _arch(
            "tempest_sanctuary_balm",
            "气电护生膏",
            "Electro-Aero Shield Balm",
            "high",
            [
                {"heal_fraction": 0.85, "shock": 0.70, "gust": 0.65, "armor": 0.65},
                {"heal_fraction": 0.55, "shock": 0.55, "gust": 0.55, "armor": 0.55},
                {"heal_fraction": 1.10, "blind": 0.70, "shock": 0.55, "gust": 0.50},
                {"heal_fraction": 0.80, "shock": 0.75, "gust": 0.75},
                {"heal_fraction": 1.35, "shock": 0.80, "gust": 0.75, "armor": 0.75},
            ],
        ),
        _arch(
            "phoenix_hearth_elixir",
            "热固化再生液",
            "Thermoset Regen Fluid",
            "high",
            [
                {"heal_fraction": 0.90, "armor": 0.75, "flammable": 0.75},
                {"heal_fraction": 1.55, "armor": 0.85, "flammable": 0.85},
                {"heal_fraction": 0.65, "burning": 0.65, "contraction": 0.60, "armor": 0.45},
                {"heal_fraction": 0.75, "armor": 0.70, "flammable": 0.65, "extension": 0.55},
                {"heal_fraction": 0.55, "burning": 0.55, "armor": 0.60},
            ],
        ),
        _arch(
            "meteor_impact_slurry",
            "高冲量压载浆",
            "High-Impulse Ballast Slurry",
            "high",
            [
                {"damage_strength": 0.90, "gravity": 0.75, "extension": 0.65},
                {"damage_strength": 0.90, "gravity": 0.75, "gust": 0.65},
                {"damage_strength": 0.90, "gravity": 0.75, "flammable": 0.65},
                {"damage_strength": 0.90, "gravity": 0.75, "adhesion": 0.65},
                {"damage_strength": 1.75, "gravity": 0.90, "extension": 0.60},
                {"damage_strength": 1.75, "gravity": 0.90, "wet": 0.65},
            ],
        ),
        _arch(
            "crimson_vital_ichor",
            "双向活性血浆",
            "Dual-Active Bio-Plasma",
            "ultra",
            [
                {"damage_strength": 1.85, "heal_fraction": 1.85},
                {"damage_strength": 1.65, "heal_fraction": 1.65, "armor": 0.70},
                {"damage_strength": 1.75, "heal_fraction": 1.75, "blind": 0.65},
                {"damage_strength": 1.75, "heal_fraction": 1.75, "burning": 0.65},
                {"damage_strength": 2.10, "heal_fraction": 2.10},
            ],
        ),
        _arch(
            "thunder_singularity_serum",
            "聚束磁电原液",
            "Focused Magneto-Arc Fluid",
            "high",
            [
                {"damage_strength": 0.95, "shock": 0.85, "gust": 0.70},
                {"damage_strength": 0.95, "shock": 0.85, "extension": 0.65},
                {"damage_strength": 1.15, "homing": 0.80, "contraction": 0.75, "gravity": 0.70},
                {"damage_strength": 1.75, "shock": 0.90, "gust": 0.75},
            ],
        ),
        _arch(
            "woven_horizon_elixir",
            "广域织网溶胶",
            "Wide-Mesh Polymer Sol",
            "mid",
            [
                {"extension": 0.78, "agility": 0.65, "armor": 0.60},
                {"extension": 0.75, "damage_strength": 0.50, "armor": 0.55},
                {"extension": 0.75, "adhesion": 0.60, "wet": 0.55},
                {"extension": 0.75, "gravity": 0.60, "agility": 0.55},
                {"extension": 0.55, "damage_strength": 0.30, "armor": 0.40},
            ],
        ),
        _arch(
            "quagmire_skitter_gel",
            "高阻滑移凝胶",
            "Shear-Thinning Mire Gel",
            "mid",
            [
                {"adhesion": 0.80, "agility": 0.70, "wet": 0.65},
                {"adhesion": 0.80, "agility": 0.65, "brittle": 0.60},
                {"adhesion": 0.80, "wet": 0.60, "armor": 0.60},
                {"adhesion": 0.75, "agility": 0.55, "damage_strength": 0.45, "blind": 0.40},
                {"adhesion": 0.85, "agility": 0.75, "heal_fraction": 0.60},
            ],
        ),
        _arch(
            "dark_well_sludge",
            "暗沉重质淤泥",
            "Dark-Well Corrosive Sludge",
            "high",
            [
                {"gravity": 0.80, "blind": 0.75, "flammable": 0.65},
                {"gravity": 0.80, "blind": 0.75, "wet": 0.65},
                {"gravity": 0.80, "blind": 0.75, "shock": 0.65},
                {"gravity": 0.75, "flammable": 0.65, "wet": 0.65},
                {"gravity": 0.75, "brittle": 0.65, "agility": 0.60},
            ],
        ),
        _arch(
            "iron_snare_resin",
            "高粘锁紧树脂",
            "Snare-Lock Resin",
            "high",
            [
                {"adhesion": 0.80, "contraction": 0.78, "flammable": 0.65},
                {"adhesion": 0.80, "contraction": 0.78, "agility": 0.65},
                {"adhesion": 0.80, "contraction": 0.78, "gravity": 0.65},
                {"adhesion": 0.80, "contraction": 0.78, "homing": 0.65},
                {"adhesion": 0.80, "contraction": 0.78, "blind": 0.65},
            ],
        ),
        _arch(
            "frostbolt_arc_serum",
            "冷导示踪电液",
            "Cryo-Tracer Electrolyte",
            "high",
            [
                {"homing": 0.80, "frost": 0.80, "shock": 0.70},
                {"homing": 0.80, "frost": 0.80, "brittle": 0.70},
                {"homing": 0.80, "frost": 0.80, "extension": 0.70},
                {"homing": 0.80, "frost": 0.80, "flammable": 0.65},
                {"homing": 0.70, "frost": 0.70, "agility": 0.65},
            ],
        ),
        _arch(
            "implosion_volt_mercury",
            "缩压电爆液",
            "Implosion Arc Fluid",
            "high",
            [
                {"contraction": 0.80, "shock": 0.75, "gust": 0.75},
                {"contraction": 0.80, "shock": 0.75, "homing": 0.65},
                {"contraction": 0.80, "gust": 0.75, "gravity": 0.65},
                {"contraction": 0.80, "shock": 0.75, "burning": 0.65},
                {"contraction": 0.75, "gust": 0.70, "armor": 0.65},
            ],
        ),
        _arch(
            "eclipse_canopy_ink",
            "广域遮光烟墨",
            "Wide-Field Blackout Ink",
            "high",
            [
                {"extension": 0.80, "blind": 0.78, "gravity": 0.70},
                {"extension": 0.80, "blind": 0.78, "contraction": 0.65},
                {"extension": 0.80, "blind": 0.78, "homing": 0.65},
                {"extension": 0.80, "blind": 0.78, "frost": 0.65},
                {"extension": 0.80, "blind": 0.78, "gust": 0.65},
            ],
        ),
        _arch(
            "shatterplate_vanguard",
            "脆甲复合浆",
            "Shatterplate Composite",
            "high",
            [
                {"armor": 0.78, "brittle": 0.78, "damage_strength": 0.65},
                {"armor": 0.78, "brittle": 0.78, "frost": 0.65},
                {"armor": 0.78, "brittle": 0.78, "extension": 0.65},
                {"armor": 0.78, "brittle": 0.78, "shock": 0.65},
                {"armor": 0.78, "brittle": 0.78, "contraction": 0.65},
            ],
        ),
    ]


def _apply_round1_anchor_expansions(archetypes: list[dict[str, Any]]) -> None:
    """Expand multi-anchors on existing archetypes to absorb concentration tiers & far clusters."""
    by_id: dict[str, dict[str, Any]] = {a["id"]: a for a in archetypes}

    # 1. Distilled-tier anchors for damage_strength / heal_fraction 2-prop pairwise archetypes
    skip_auto_distill = {
        "bloodthorn_tonic",  # ultra tail split to crimson_vital_ichor
        "frost_juice",
        "crystal_slurry",
        "gel_paste",
        "potion_heal",
        "armor_elixir",
        "magic_glycerin",
        "frost_shard_mixture",
        "crystal_thorn_liquid",
        "shadow_corrosion_liquid",
    }
    for arch in archetypes:
        aid = arch["id"]
        if aid in skip_auto_distill:
            continue
        first_keys = list(arch["anchors"][0].keys())
        if len(first_keys) != 2:
            continue
        p0, p1 = first_keys[0], first_keys[1]
        for unb, bnd in ((p0, p1), (p1, p0)):
            if unb in ("damage_strength", "heal_fraction") and bnd not in (
                "damage_strength",
                "heal_fraction",
            ):
                max_unb = max(a.get(unb, 0.0) for a in arch["anchors"])
                if max_unb < 1.45:
                    arch["anchors"].append({unb: 1.75, bnd: 0.90})
                elif max_unb < 1.95:
                    arch["anchors"].append({unb: 2.10, bnd: 0.95})

    # 2. Targeted semantic absorption & boundary-resolution anchors
    extra_anchors: dict[str, list[dict[str, float]]] = {
        # Canonical multi-prop concentration & in-game mix absorption
        "bubble_water": [
            {"wet": 0.32, "damage_strength": 0.22, "adhesion": 0.14},
            {"wet": 0.45, "damage_strength": 0.30, "adhesion": 0.18, "heal_fraction": 0.12},
            {"wet": 0.45, "damage_strength": 0.30, "adhesion": 0.18, "blind": 0.30},
            {"wet": 0.45, "damage_strength": 0.30, "adhesion": 0.18, "armor": 0.35},
            {"wet": 0.45, "damage_strength": 0.30, "adhesion": 0.18, "extension": 0.35},
        ],
        "magic_glycerin": [
            {"damage_strength": 0.45, "burning": 0.45},
            {"damage_strength": 0.28, "burning": 0.28},
            {"damage_strength": 1.25, "burning": 0.95},
        ],
        "flame_oil": [
            {"damage_strength": 0.20, "burning": 0.50, "flammable": 0.35},
            {"damage_strength": 0.65, "burning": 0.95, "flammable": 0.85},
            {"damage_strength": 1.15, "burning": 1.00, "flammable": 0.95},
            {"damage_strength": 0.30, "burning": 0.65, "flammable": 0.45, "agility": 0.35},
        ],
        "frost_shard_mixture": [
            {"damage_strength": 1.15, "frost": 0.95},
        ],
        "crystal_thorn_liquid": [
            {"damage_strength": 0.35, "extension": 0.22},
            {"damage_strength": 1.35, "extension": 0.85},
            {"damage_strength": 0.85, "extension": 0.85},
        ],
        "shadow_corrosion_liquid": [
            {"damage_strength": 0.28, "blind": 0.35},
            {"damage_strength": 0.90, "blind": 0.95},
            {"damage_strength": 0.40, "blind": 0.45, "extension": 0.45},
            {"damage_strength": 0.40, "blind": 0.45, "flammable": 0.45},
        ],
        "armor_elixir": [
            {"armor": 0.65, "heal_fraction": 0.12},
            {"armor": 1.00, "heal_fraction": 0.45},
            {"armor": 0.85, "heal_fraction": 0.85},
        ],
        # Rich multi-prop primordial soups (ultra-dilute washes moved to alchemical_wash_water)
        "primordial_ooze_broth": [
            {"damage_strength": 0.26, "burning": 0.26, "frost": 0.26, "wet": 0.26, "armor": 0.26},
            {"damage_strength": 0.30, "heal_fraction": 0.28, "wet": 0.30, "adhesion": 0.28, "blind": 0.28},
            {"damage_strength": 0.32, "wet": 0.32, "armor": 0.32, "extension": 0.30, "agility": 0.30},
        ],
        # Single-channel distilled tails with minor dopants (Far Clusters #14, #25, #39, #40)
        "ambrosial_nectar": [
            {"heal_fraction": 1.85, "wet": 0.65},
            {"heal_fraction": 1.85, "contraction": 0.65},
            {"heal_fraction": 1.85, "burning": 0.60},
            {"heal_fraction": 1.85, "adhesion": 0.60},
            {"heal_fraction": 1.85, "frost": 0.60},
            {"heal_fraction": 1.85, "wet": 0.55, "contraction": 0.55},
        ],
        "starbreaker_essence": [
            {"damage_strength": 2.00, "wet": 0.80, "gravity": 0.60},
            {"damage_strength": 2.00, "extension": 0.70, "agility": 0.65},
            {"damage_strength": 2.00, "adhesion": 0.70, "brittle": 0.65},
            {"damage_strength": 2.00, "armor": 0.70, "frost": 0.65},
        ],
        "nitroburst_oil": [
            {"damage_strength": 2.05, "burning": 0.85},
            {"damage_strength": 1.95, "burning": 0.60, "extension": 0.55},
            {"damage_strength": 1.95, "burning": 0.60, "agility": 0.55},
            {"damage_strength": 1.95, "burning": 0.60, "homing": 0.55},
            {"damage_strength": 1.95, "burning": 0.60, "brittle": 0.55},
        ],
        "abyss_eclipse_venom": [
            {"damage_strength": 2.05, "blind": 0.90},
            {"damage_strength": 1.85, "blind": 0.75, "flammable": 0.70},
            {"damage_strength": 1.85, "blind": 0.75, "gust": 0.65, "shock": 0.65},
        ],
        # Pairwise & 3-prop far-cluster absorption
        "evergreen_tendril_sap": [
            {"heal_fraction": 0.15, "extension": 0.55},
            {"heal_fraction": 0.25, "extension": 0.75},
        ],
        "razor_tidewater": [
            {"damage_strength": 0.80, "wet": 0.80},
            {"damage_strength": 0.75, "wet": 0.80, "adhesion": 0.55},
            {"damage_strength": 0.75, "wet": 0.80, "blind": 0.55},
            {"damage_strength": 0.75, "wet": 0.80, "homing": 0.55},
        ],
        "volatile_blasting_oil": [
            {"flammable": 0.78, "wet": 0.65, "adhesion": 0.55},
            {"flammable": 0.78, "wet": 0.65, "damage_strength": 0.55},
            {"flammable": 0.78, "shock": 0.65, "armor": 0.60},
            {"flammable": 0.78, "homing": 0.65, "damage_strength": 0.55},
        ],
        "afterburner_spirit": [
            {"flammable": 0.82, "agility": 0.82, "homing": 0.65},
            {"flammable": 0.82, "agility": 0.82, "contraction": 0.65},
            {"flammable": 0.82, "agility": 0.82, "gust": 0.65},
            {"flammable": 0.82, "agility": 0.82, "adhesion": 0.65},
            {"flammable": 0.82, "agility": 0.82, "blind": 0.65},
        ],
        "chain_arc_sap": [
            {"shock": 0.80, "extension": 0.72, "adhesion": 0.65},
            {"shock": 0.80, "extension": 0.72, "wet": 0.65},
            {"shock": 0.80, "extension": 0.72, "brittle": 0.65},
            {"shock": 0.80, "extension": 0.72, "heal_fraction": 0.65},
            {"shock": 0.80, "extension": 0.72, "burning": 0.65},
        ],
        "will_o_wisp_oil": [
            {"homing": 0.80, "burning": 0.80, "frost": 0.65},
            {"homing": 0.80, "burning": 0.80, "gravity": 0.65},
            {"homing": 0.80, "burning": 0.80, "extension": 0.65},
            {"homing": 0.80, "burning": 0.80, "adhesion": 0.65},
            {"homing": 0.80, "burning": 0.80, "gust": 0.65},
        ],
        "hawkwind_arrow_fluid": [
            {"gust": 0.78, "homing": 0.75, "brittle": 0.65},
            {"gust": 0.78, "homing": 0.75, "armor": 0.65},
            {"gust": 0.78, "homing": 0.75, "flammable": 0.65},
            {"gust": 0.78, "homing": 0.75, "wet": 0.65},
            {"gust": 0.78, "homing": 0.75, "adhesion": 0.65},
        ],
        "obsidian_veil_draft": [
            {"armor": 0.80, "blind": 0.80, "frost": 0.70},
            {"armor": 0.80, "blind": 0.80, "gust": 0.70},
            {"armor": 0.80, "blind": 0.80, "gravity": 0.65},
            {"armor": 0.80, "blind": 0.80, "adhesion": 0.65},
            {"armor": 0.80, "blind": 0.80, "shock": 0.65},
        ],
        "scalding_geyser_broth": [
            {"wet": 0.85, "burning": 0.75, "gust": 0.68},
            {"wet": 0.85, "burning": 0.75, "blind": 0.65},
            {"wet": 0.85, "burning": 0.75, "extension": 0.65},
            {"wet": 0.85, "burning": 0.75, "brittle": 0.65},
            {"wet": 0.85, "burning": 0.75, "armor": 0.65},
        ],
        "mercy_beacon_dew": [
            {"heal_fraction": 1.15, "homing": 0.85, "gravity": 0.68},
            {"heal_fraction": 1.15, "homing": 0.85, "brittle": 0.65},
            {"heal_fraction": 1.15, "homing": 0.85, "extension": 0.65},
            {"heal_fraction": 1.15, "homing": 0.85, "burning": 0.65},
            {"heal_fraction": 1.15, "homing": 0.85, "blind": 0.65},
        ],
        "aerosol_blast_fuel": [
            {"gust": 0.82, "flammable": 0.75, "adhesion": 0.70},
            {"gust": 0.82, "flammable": 0.75, "armor": 0.70},
            {"gust": 0.82, "flammable": 0.75, "gravity": 0.65},
            {"gust": 0.82, "flammable": 0.75, "blind": 0.65},
            {"gust": 0.82, "flammable": 0.75, "shock": 0.65},
        ],
        "splinter_mist_acid": [
            {"brittle": 0.82, "extension": 0.80, "gust": 0.68},
            {"brittle": 0.82, "extension": 0.80, "flammable": 0.68},
            {"brittle": 0.82, "extension": 0.80, "gravity": 0.68},
            {"brittle": 0.82, "extension": 0.80, "adhesion": 0.65},
            {"brittle": 0.82, "extension": 0.80, "burning": 0.65},
        ],
        "pressurized_jetwater": [
            {"wet": 0.85, "contraction": 0.85, "flammable": 0.70},
            {"wet": 0.85, "contraction": 0.85, "extension": 0.68},
            {"wet": 0.85, "contraction": 0.85, "frost": 0.68},
            {"wet": 0.85, "contraction": 0.85, "shock": 0.68},
            {"wet": 0.85, "contraction": 0.85, "agility": 0.65},
        ],
        # Multi-property team expansions (high concentration + 3/4-prop neighbors)
        "iron_thorn_balm": [
            {"armor": 0.80, "damage_strength": 0.60, "shock": 0.60},
            {"armor": 0.80, "damage_strength": 0.60, "homing": 0.55},
            {"armor": 0.80, "damage_strength": 0.60, "agility": 0.55},
            {"armor": 0.80, "damage_strength": 0.60, "contraction": 0.55},
            {"armor": 0.80, "damage_strength": 0.75, "heal_fraction": 0.65},
        ],
        "phantom_hunter_dew": [
            {"agility": 0.80, "homing": 0.72, "brittle": 0.70},
            {"agility": 0.80, "homing": 0.75, "blind": 0.75},
            {"agility": 0.80, "brittle": 0.70, "contraction": 0.65},
            {"agility": 0.80, "homing": 0.70, "damage_strength": 0.65},
            {"agility": 0.80, "homing": 0.70, "gravity": 0.65},
        ],
        "cinder_shroud_pitch": [
            {"blind": 0.78, "flammable": 0.70, "brittle": 0.65},
            {"blind": 0.78, "flammable": 0.70, "frost": 0.65},
            {"blind": 0.78, "flammable": 0.70, "wet": 0.65},
            {"blind": 0.78, "flammable": 0.70, "contraction": 0.65},
            {"burning": 0.78, "blind": 0.80, "flammable": 0.78},
        ],
        "storm_cauldron_soup": [
            {"agility": 0.80, "shock": 0.75, "burning": 0.70},
            {"agility": 0.80, "shock": 0.75, "frost": 0.70},
            {"agility": 0.80, "shock": 0.75, "gust": 0.75},
            {"shock": 0.85, "gust": 0.85, "wet": 0.80, "agility": 0.75},
        ],
        "elemental_maelstrom_brew": [
            {"frost": 0.80, "gust": 0.70, "adhesion": 0.65},
            {"frost": 0.80, "gust": 0.70, "brittle": 0.65},
            {"frost": 0.80, "gust": 0.70, "gravity": 0.65},
            {"frost": 0.80, "gust": 0.70, "contraction": 0.65},
            {"burning": 0.80, "frost": 0.80, "shock": 0.80, "gust": 0.80},
        ],
        "panacea_garden_broth": [
            {"heal_fraction": 0.90, "wet": 0.75, "extension": 0.75, "armor": 0.70},
            {"heal_fraction": 0.85, "wet": 0.70, "agility": 0.70, "extension": 0.70},
            {"heal_fraction": 1.35, "armor": 0.80, "wet": 0.75, "agility": 0.75},
        ],
        "cataclysm_catalyst": [
            {"damage_strength": 1.35, "burning": 0.85, "shock": 0.85, "brittle": 0.85},
            {"damage_strength": 1.15, "burning": 0.80, "flammable": 0.75, "shock": 0.75},
            {"damage_strength": 1.65, "burning": 0.85, "brittle": 0.85, "shock": 0.85},
        ],
        "volcanic_caldera_slag": [
            {"burning": 0.85, "flammable": 0.85, "damage_strength": 0.85, "gravity": 0.75},
            {"burning": 0.80, "flammable": 0.75, "gravity": 0.75, "brittle": 0.70},
        ],
        "abyssal_mire_ichor": [
            {"blind": 0.85, "adhesion": 0.80, "gravity": 0.80, "brittle": 0.80},
            {"blind": 0.80, "adhesion": 0.75, "wet": 0.70, "gravity": 0.70},
        ],
        "polar_aurora_elixir": [
            {"frost": 0.85, "wet": 0.80, "shock": 0.80, "blind": 0.75},
            {"frost": 0.85, "blind": 0.80, "gust": 0.75, "armor": 0.75},
        ],
        "astral_prism_nectar": [
            {"homing": 0.85, "extension": 0.80, "contraction": 0.80, "agility": 0.80},
            {"homing": 0.80, "extension": 0.75, "agility": 0.75, "gust": 0.70},
            {"contraction": 0.80, "extension": 0.75, "gravity": 0.75, "homing": 0.75},
        ],
        "hellfire_napalm": [
            {"burning": 0.90, "flammable": 0.90, "adhesion": 0.90},
            {"burning": 0.50, "flammable": 0.40, "adhesion": 0.45, "damage_strength": 0.30},
            {"burning": 0.55, "adhesion": 0.55, "damage_strength": 0.55},
        ],
        "shatter_ice_spike": [
            {"frost": 0.85, "brittle": 0.85, "damage_strength": 0.85},
            {"frost": 0.85, "brittle": 0.85, "shock": 0.85},
        ],
        "sunder_bolt_vitriol": [
            {"damage_strength": 0.95, "brittle": 0.85, "shock": 0.85},
            {"damage_strength": 1.60, "brittle": 0.85, "shock": 0.85},
        ],
        "astral_lance_serum": [
            {"damage_strength": 0.95, "homing": 0.85, "extension": 0.85},
            {"damage_strength": 0.95, "homing": 0.85, "contraction": 0.85},
            {"damage_strength": 1.65, "homing": 0.85, "extension": 0.85},
        ],
        "void_crusher_mercury": [
            {"gravity": 0.88, "contraction": 0.85, "damage_strength": 0.90},
            {"gravity": 0.88, "contraction": 0.85, "blind": 0.85},
            {"gravity": 0.85, "contraction": 0.85, "brittle": 0.80},
        ],
        "tempest_squall_elixir": [
            {"wet": 0.85, "shock": 0.85, "gust": 0.85},
            {"wet": 0.85, "shock": 0.85, "gust": 0.85, "damage_strength": 0.75},
        ],
        "glacial_gale_slurry": [
            {"frost": 0.85, "gust": 0.85, "damage_strength": 0.85},
            {"frost": 0.85, "gust": 0.85, "wet": 0.85},
        ],
        "ember_vortex_oil": [
            {"burning": 0.85, "gust": 0.85, "flammable": 0.85},
            {"burning": 0.85, "gust": 0.85, "damage_strength": 0.80},
        ],
        "prism_flare_elixir": [
            {"burning": 0.85, "shock": 0.85, "blind": 0.85},
            {"burning": 0.85, "shock": 0.85, "extension": 0.80},
        ],
        "shadow_curse_acid": [
            {"blind": 0.85, "brittle": 0.85, "damage_strength": 0.85},
            {"blind": 0.85, "brittle": 0.85, "gravity": 0.85},
        ],
        "light_eater_tar": [
            {"blind": 0.88, "adhesion": 0.85, "damage_strength": 0.85},
            {"blind": 0.85, "adhesion": 0.85, "wet": 0.80},
        ],
        "magnet_storm_mercury": [
            {"gravity": 0.85, "shock": 0.85, "homing": 0.85},
            {"gravity": 0.85, "shock": 0.85, "adhesion": 0.85},
        ],
        "razor_web_slurry": [
            {"damage_strength": 0.85, "adhesion": 0.85, "extension": 0.85},
            {"damage_strength": 0.90, "adhesion": 0.85, "agility": 0.85},
        ],
        "paladin_bastion_nectar": [
            {"heal_fraction": 0.85, "armor": 0.88, "wet": 0.75},
            {"heal_fraction": 0.85, "armor": 0.88, "frost": 0.75},
            {"heal_fraction": 0.85, "armor": 0.88, "brittle": 0.75},
        ],
        "windrunner_vital_dew": [
            {"heal_fraction": 0.85, "agility": 0.85, "gust": 0.85},
            {"heal_fraction": 0.85, "agility": 0.85, "contraction": 0.80},
        ],
        "frostbite_mire": [
            {"frost": 0.85, "adhesion": 0.85, "wet": 0.85},
            {"frost": 0.85, "adhesion": 0.85, "gravity": 0.80},
        ],
        "steam_shatter_soup": [
            {"burning": 0.85, "frost": 0.85, "wet": 0.85},
            {"burning": 0.85, "frost": 0.85, "brittle": 0.80},
        ],
    }

    for aid, anchors in extra_anchors.items():
        if aid not in by_id:
            raise KeyError(f"Unknown archetype id in Round 1 expansion: {aid}")
        by_id[aid]["anchors"].extend(anchors)


def _build_round2_emergent_archetypes() -> list[dict[str, Any]]:
    """8 Round-2 Teacher Review final split & emergent archetypes (242 -> 250)."""
    return [
        # 1. Dilute multi-prop trace brews (Round 2 Far Cluster #1: sz=396)
        _arch(
            "alchemical_wash_water",
            "炼金漂洗水",
            "Alchemical Wash Water",
            "low",
            [
                {"damage_strength": 0.12, "heal_fraction": 0.08, "wet": 0.14, "adhesion": 0.08},
                {"damage_strength": 0.10, "heal_fraction": 0.08, "wet": 0.12, "adhesion": 0.07, "agility": 0.10},
                {"damage_strength": 0.12, "burning": 0.12, "frost": 0.10, "heal_fraction": 0.08},
                {"damage_strength": 0.14, "armor": 0.15, "blind": 0.14, "wet": 0.12},
                {"damage_strength": 0.14, "armor": 0.15, "burning": 0.14, "adhesion": 0.10},
                {"damage_strength": 0.14, "frost": 0.12, "extension": 0.14, "blind": 0.12},
                {"damage_strength": 0.14, "agility": 0.14, "adhesion": 0.12, "blind": 0.12},
                {"armor": 0.15, "blind": 0.14, "adhesion": 0.12, "agility": 0.12, "burning": 0.12},
                {"heal_fraction": 0.10, "armor": 0.15, "extension": 0.14, "wet": 0.14, "adhesion": 0.10},
                {"damage_strength": 0.12, "burning": 0.12, "flammable": 0.12, "agility": 0.12},
                {"damage_strength": 0.15, "heal_fraction": 0.10, "extension": 0.15, "blind": 0.15},
                {"damage_strength": 0.14, "armor": 0.14, "extension": 0.14, "blind": 0.14},
            ],
        ),
        # 2. Burning + Contraction/Gravity + Armor/Shock (Far Clusters #3 & #12)
        _arch(
            "forgecore_slag_oil",
            "炉心缩燃渣油",
            "Forgecore Slag Oil",
            "high",
            [
                {"burning": 0.80, "contraction": 0.72, "armor": 0.70},
                {"burning": 0.80, "contraction": 0.72, "adhesion": 0.65},
                {"burning": 0.80, "contraction": 0.72, "shock": 0.65},
                {"burning": 0.80, "contraction": 0.72, "gust": 0.65},
                {"burning": 0.78, "gravity": 0.78, "extension": 0.68},
                {"burning": 0.78, "gravity": 0.78, "frost": 0.68},
                {"burning": 0.78, "gravity": 0.78, "adhesion": 0.68},
            ],
        ),
        # 3. Extension + Armor + Gravity/Brittle/Gust (Far Cluster #6)
        _arch(
            "bastion_horizon_gel",
            "广域重压护浆",
            "Wide-Field Ballast Gel",
            "high",
            [
                {"extension": 0.80, "armor": 0.75, "gravity": 0.70},
                {"extension": 0.80, "armor": 0.75, "brittle": 0.70},
                {"extension": 0.80, "armor": 0.75, "gust": 0.70},
                {"extension": 0.80, "armor": 0.75, "adhesion": 0.70},
                {"extension": 0.80, "armor": 0.75, "wet": 0.68},
            ],
        ),
        # 4. Homing + Blind + Gust/Contraction/Gravity (Far Cluster #9)
        _arch(
            "nighthawk_prism_ink",
            "暗场制导烟墨",
            "Dark-Field Guidance Ink",
            "high",
            [
                {"homing": 0.80, "blind": 0.75, "gust": 0.70},
                {"homing": 0.80, "blind": 0.75, "contraction": 0.70},
                {"homing": 0.80, "blind": 0.75, "gravity": 0.70},
                {"homing": 0.80, "blind": 0.75, "extension": 0.70},
                {"homing": 0.80, "blind": 0.75, "shock": 0.68},
            ],
        ),
        # 5. Shock + Flammable + Wet/Contraction/Armor (Far Cluster #13)
        _arch(
            "arc_naphtha_elixir",
            "电弧石脑油",
            "Arc-Naphtha Fuel",
            "high",
            [
                {"shock": 0.82, "flammable": 0.78, "wet": 0.70},
                {"shock": 0.82, "flammable": 0.78, "contraction": 0.70},
                {"shock": 0.82, "flammable": 0.78, "armor": 0.70},
                {"shock": 0.82, "flammable": 0.78, "brittle": 0.68},
                {"shock": 0.82, "flammable": 0.78, "adhesion": 0.68},
            ],
        ),
        # 6. Agility + Frost + Brittle/Contraction/Shock (Far Cluster #14)
        _arch(
            "rime_dancer_tonic",
            "低温速导试液",
            "Cryo-Kinetic Reagent",
            "high",
            [
                {"agility": 0.80, "frost": 0.78, "brittle": 0.70},
                {"agility": 0.80, "frost": 0.78, "contraction": 0.70},
                {"agility": 0.80, "frost": 0.78, "shock": 0.70},
                {"agility": 0.80, "frost": 0.78, "extension": 0.70},
                {"agility": 0.80, "frost": 0.78, "blind": 0.68},
            ],
        ),
        # 7. Brittle + Blind + Homing/Agility/Adhesion (Far Cluster #15)
        _arch(
            "wither_seeker_venom",
            "靶向脆蚀试剂",
            "Targeted Brittle Reagent",
            "high",
            [
                {"brittle": 0.80, "blind": 0.75, "homing": 0.72},
                {"brittle": 0.80, "blind": 0.75, "agility": 0.70},
                {"brittle": 0.80, "blind": 0.75, "adhesion": 0.70},
                {"brittle": 0.80, "blind": 0.75, "burning": 0.70},
                {"brittle": 0.80, "blind": 0.75, "contraction": 0.68},
            ],
        ),
        # 8. Wet + Brittle/Armor + Adhesion/Contraction/Shock (Far Clusters #18 & #19)
        _arch(
            "tidal_rust_brine",
            "潮蚀铁锈卤",
            "Tidal-Rust Brine",
            "high",
            [
                {"wet": 0.78, "brittle": 0.78, "adhesion": 0.70},
                {"wet": 0.78, "brittle": 0.78, "contraction": 0.70},
                {"wet": 0.78, "brittle": 0.78, "flammable": 0.70},
                {"wet": 0.78, "brittle": 0.78, "gust": 0.70},
                {"wet": 0.80, "armor": 0.82, "adhesion": 0.70},
                {"wet": 0.80, "armor": 0.82, "shock": 0.70},
                {"wet": 0.80, "armor": 0.82, "frost": 0.70},
                {"wet": 0.80, "armor": 0.82, "flammable": 0.68},
            ],
        ),
    ]


def _apply_round2_anchor_expansions(archetypes: list[dict[str, Any]]) -> None:
    """Round-2 targeted multi-anchors for remaining far clusters, over-broad tails, and boundary ties."""
    by_id: dict[str, dict[str, Any]] = {a["id"]: a for a in archetypes}

    extra_anchors: dict[str, list[dict[str, float]]] = {
        # Boundary tie fixes (double_mix / triple_mix)
        "bubble_water": [
            {"wet": 0.72, "damage_strength": 0.18, "adhesion": 0.12},
        ],
        "razor_tidewater": [
            {"damage_strength": 0.22, "wet": 0.50},
            {"damage_strength": 0.82, "wet": 0.78, "gravity": 0.65},
            {"damage_strength": 0.82, "wet": 0.78, "frost": 0.65},
            {"damage_strength": 0.82, "wet": 0.78, "extension": 0.65},
        ],
        "glacier_foam_brine": [
            {"wet": 0.32, "frost": 0.28, "damage_strength": 0.28, "adhesion": 0.12},
        ],
        # Over-broad #1 (crimson_vital_ichor): 4-prop distilled high-damage + high-heal mixes
        "crimson_vital_ichor": [
            {"damage_strength": 1.80, "heal_fraction": 1.80, "armor": 0.75, "blind": 0.75},
            {"damage_strength": 1.80, "heal_fraction": 1.80, "burning": 0.75, "frost": 0.75},
            {"damage_strength": 1.80, "heal_fraction": 1.80, "agility": 0.75, "gust": 0.75},
            {"damage_strength": 1.80, "heal_fraction": 1.80, "adhesion": 0.75, "brittle": 0.75},
            {"damage_strength": 1.80, "heal_fraction": 1.80, "shock": 0.75, "gravity": 0.75},
        ],
        # Remaining Round-2 Far Clusters (#2, #4, #5, #7, #8, #10, #11, #16, #17, #20-#30)
        "frostbite_mire": [
            {"frost": 0.78, "adhesion": 0.70, "contraction": 0.65},
            {"frost": 0.78, "adhesion": 0.70, "blind": 0.65},
            {"frost": 0.78, "adhesion": 0.70, "heal_fraction": 0.65},
            {"frost": 0.78, "contraction": 0.70, "heal_fraction": 0.65},
        ],
        "volatile_blasting_oil": [
            {"flammable": 0.80, "adhesion": 0.72, "extension": 0.68},
            {"flammable": 0.80, "adhesion": 0.72, "homing": 0.68},
            {"flammable": 0.80, "adhesion": 0.72, "gravity": 0.68},
            {"flammable": 0.80, "extension": 0.70, "homing": 0.68},
        ],
        "windrunner_vital_dew": [
            {"heal_fraction": 0.80, "gust": 0.72, "blind": 0.65},
            {"heal_fraction": 0.80, "gust": 0.72, "homing": 0.65},
            {"heal_fraction": 0.80, "gust": 0.72, "damage_strength": 0.65},
            {"heal_fraction": 1.35, "agility": 0.80, "gust": 0.80},
        ],
        "starbreaker_essence": [
            {"damage_strength": 2.00, "gravity": 0.75, "adhesion": 0.70},
            {"damage_strength": 2.00, "homing": 0.75, "agility": 0.70},
            {"damage_strength": 2.00, "gravity": 0.75, "brittle": 0.70},
            {"damage_strength": 2.00, "homing": 0.75, "brittle": 0.70},
        ],
        "iron_thorn_balm": [
            {"armor": 0.78, "damage_strength": 0.65, "agility": 0.68},
            {"armor": 0.78, "damage_strength": 0.65, "gravity": 0.65},
            {"armor": 0.78, "damage_strength": 0.65, "flammable": 0.65},
        ],
        "frosted_ember_tonic": [
            {"damage_strength": 1.15, "burning": 0.85, "frost": 0.75},
            {"damage_strength": 1.15, "burning": 0.85, "brittle": 0.70},
            {"damage_strength": 1.15, "burning": 0.85, "flammable": 0.75},
        ],
        "quagmire_skitter_gel": [
            {"adhesion": 0.80, "agility": 0.72, "homing": 0.68},
            {"adhesion": 0.80, "agility": 0.72, "extension": 0.68},
            {"adhesion": 0.80, "agility": 0.72, "gravity": 0.68},
            {"adhesion": 0.80, "homing": 0.70, "extension": 0.68},
        ],
        "barbed_resin": [
            {"adhesion": 0.82, "damage_strength": 0.85, "burning": 0.68},
            {"adhesion": 0.82, "damage_strength": 0.85, "flammable": 0.68},
            {"adhesion": 0.82, "damage_strength": 0.85, "wet": 0.68},
        ],
        "astral_prism_nectar": [
            {"agility": 0.80, "gust": 0.75, "extension": 0.72},
            {"agility": 0.80, "gust": 0.75, "flammable": 0.70},
            {"agility": 0.80, "gust": 0.75, "burning": 0.70},
            {"agility": 0.80, "gust": 0.75, "brittle": 0.70},
        ],
        "tidal_spread_water": [
            {"extension": 0.80, "wet": 0.75, "frost": 0.68},
            {"extension": 0.80, "wet": 0.75, "flammable": 0.68},
            {"extension": 0.80, "wet": 0.75, "heal_fraction": 0.68},
            {"extension": 0.80, "wet": 0.75, "blind": 0.68},
        ],
        "waterstrider_dew": [
            {"wet": 0.78, "agility": 0.70, "blind": 0.68},
            {"wet": 0.78, "agility": 0.70, "burning": 0.68},
            {"wet": 0.78, "agility": 0.70, "flammable": 0.68},
            {"wet": 0.78, "agility": 0.70, "gravity": 0.68},
        ],
        "magnet_storm_mercury": [
            {"shock": 0.80, "homing": 0.80, "brittle": 0.70},
            {"shock": 0.80, "homing": 0.80, "contraction": 0.70},
            {"shock": 0.80, "homing": 0.80, "extension": 0.70},
        ],
        "shadow_corrosion_liquid": [
            {"blind": 0.78, "damage_strength": 0.75, "contraction": 0.68},
            {"blind": 0.78, "damage_strength": 0.75, "wet": 0.68},
            {"blind": 0.78, "damage_strength": 0.75, "shock": 0.68},
        ],
        "condensed_marrow_drop": [
            {"heal_fraction": 1.40, "contraction": 0.90, "wet": 0.70},
            {"heal_fraction": 1.40, "contraction": 0.90, "adhesion": 0.70},
            {"heal_fraction": 1.40, "contraction": 0.90, "brittle": 0.70},
            {"heal_fraction": 1.40, "contraction": 0.90, "burning": 0.70},
        ],
        "astral_lance_serum": [
            {"damage_strength": 0.95, "homing": 0.78, "frost": 0.70},
            {"damage_strength": 0.95, "homing": 0.78, "gravity": 0.70},
            {"damage_strength": 0.95, "homing": 0.78, "armor": 0.70},
            {"damage_strength": 0.95, "homing": 0.78, "blind": 0.70},
        ],
        "storm_cauldron_soup": [
            {"extension": 0.78, "shock": 0.72, "gust": 0.70, "blind": 0.65},
            {"extension": 0.78, "shock": 0.72, "gust": 0.70, "burning": 0.65},
        ],
        "ambrosial_nectar": [
            {"heal_fraction": 1.90, "flammable": 0.70, "wet": 0.65},
            {"heal_fraction": 1.90, "blind": 0.70, "gravity": 0.65},
            {"heal_fraction": 1.90, "frost": 0.70, "armor": 0.65},
        ],
        "glacial_gale_slurry": [
            {"gust": 0.80, "frost": 0.75, "blind": 0.72},
            {"gust": 0.80, "frost": 0.75, "armor": 0.70},
            {"gust": 0.80, "frost": 0.75, "shock": 0.70},
        ],
        "phoenix_blood_draft": [
            {"heal_fraction": 1.15, "burning": 0.75, "damage_strength": 0.75, "agility": 0.65},
            {"heal_fraction": 1.15, "burning": 0.75, "damage_strength": 0.75, "wet": 0.65},
            {"heal_fraction": 1.15, "burning": 0.75, "damage_strength": 0.75, "gravity": 0.65},
        ],
    }

    for aid, anchors in extra_anchors.items():
        if aid not in by_id:
            raise KeyError(f"Unknown archetype id in Round 2 expansion: {aid}")
        by_id[aid]["anchors"].extend(anchors)


def build_database() -> dict[str, Any]:
    archetypes: list[dict[str, Any]] = []
    archetypes.extend(_build_single_property_archetypes())
    archetypes.extend(_build_canonical_multi_archetypes())
    archetypes.extend(_build_pairwise_archetypes())
    archetypes.extend(_build_multi_property_archetypes())
    archetypes.extend(_build_round1_emergent_archetypes())
    _apply_round1_anchor_expansions(archetypes)
    archetypes.extend(_build_round2_emergent_archetypes())
    _apply_round2_anchor_expansions(archetypes)

    db: dict[str, Any] = {
        "version": 1,
        "property_order": list(PROPERTY_ORDER),
        "metric": dict(DEFAULT_METRIC),
        "archetypes": archetypes,
    }
    validate_database(db)
    return db


def validate_database(db: dict[str, Any]) -> None:
    """Assert schema integrity, uniqueness of id/zh_CN/en, and 100% canonical recipe match."""
    valid_props = set(db["property_order"])
    seen_ids: set[str] = set()
    seen_zh: set[str] = set()
    seen_en: set[str] = set()

    for arch in db["archetypes"]:
        aid = arch["id"]
        zh = arch["names"]["zh_CN"]
        en = arch["names"]["en"]
        assert aid not in seen_ids, f"Duplicate archetype id: {aid}"
        assert zh not in seen_zh, f"Duplicate zh_CN name: {zh} ({aid})"
        assert en not in seen_en, f"Duplicate en name: {en} ({aid})"
        seen_ids.add(aid)
        seen_zh.add(zh)
        seen_en.add(en)
        assert arch["anchors"], f"Archetype {aid} has no anchors"
        for anchor in arch["anchors"]:
            for prop, val in anchor.items():
                assert prop in valid_props, f"Unknown property '{prop}' in {aid}"
                assert val >= 0.0, f"Negative property value in {aid}: {prop}={val}"

    index = ArchetypeIndex(db)
    failures: list[str] = []
    for recipe_id, spec in CANONICAL_RECIPES.items():
        best, dist, second, sdist, margin = index.classify_vec(
            tuple(spec["effects"].get(p, 0.0) for p in db["property_order"])
        )
        if best["id"] != recipe_id or best["names"]["zh_CN"] != spec["zh_CN"]:
            failures.append(
                f"{recipe_id} ({spec['zh_CN']}) -> got {best['id']} ({best['names']['zh_CN']}) "
                f"d={dist:.4f}, 2nd={second['id'] if second else None} d2={sdist:.4f}"
            )
    if failures:
        raise AssertionError("Canonical recipe match failures:\n" + "\n".join(failures))


def main() -> None:
    db = build_database()
    OUTPUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    with OUTPUT_PATH.open("w", encoding="utf-8") as f:
        json.dump(db, f, ensure_ascii=False, indent=2)
        f.write("\n")

    total_arch = len(db["archetypes"])
    total_anchors = sum(len(a["anchors"]) for a in db["archetypes"])
    print(
        f"Wrote {OUTPUT_PATH.relative_to(REPO_ROOT)}: "
        f"{total_arch} archetypes, {total_anchors} anchors, "
        f"{len(CANONICAL_RECIPES)}/{len(CANONICAL_RECIPES)} canonical recipes exact-matched."
    )


if __name__ == "__main__":
    main()
