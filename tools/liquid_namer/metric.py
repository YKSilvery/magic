"""Exact distance metric and multi-anchor classifier for liquid_archetypes.json.

Pure Python 3.14 stdlib implementation matching the Godot runtime specification:
  mag_dist   = sqrt(sum((q_i - a_i)^2))
  cos_dist   = 1.0 - (dot(q, a) / (norm(q) * norm(a)))   [1.0 if either norm <= 1e-6]
  pres_dist  = len(active_q ^ active_a) / max(1, len(active_q | active_a))
  total_dist = abs(sum(q) - sum(a))
  dist       = w_mag * mag_dist + w_cos * cos_dist + w_pres * pres_dist
               + w_tot * total_dist + priority_bias
"""

from __future__ import annotations

import math
from typing import Any, Sequence

PROPERTY_ORDER: tuple[str, ...] = (
    "damage_strength",
    "heal_fraction",
    "burning",
    "frost",
    "wet",
    "adhesion",
    "flammable",
    "agility",
    "extension",
    "contraction",
    "homing",
    "gust",
    "gravity",
    "brittle",
    "shock",
    "blind",
    "armor",
)

DEFAULT_METRIC: dict[str, float] = {
    "magnitude_weight": 1.0,
    "cosine_weight": 0.65,
    "presence_weight": 0.45,
    "total_conc_weight": 0.35,
    "active_threshold": 0.04,
}


def dict_to_vec(
    effects: dict[str, float],
    property_order: Sequence[str] = PROPERTY_ORDER,
) -> tuple[float, ...]:
    """Convert an effects dict into an ordered float tuple."""
    return tuple(max(0.0, float(effects.get(prop, 0.0))) for prop in property_order)


def vec_to_dict(
    vec: Sequence[float],
    property_order: Sequence[str] = PROPERTY_ORDER,
    eps: float = 1e-4,
) -> dict[str, float]:
    """Convert an ordered vector back into a sparse rounded effects dict."""
    out: dict[str, float] = {}
    for prop, val in zip(property_order, vec):
        if val > eps:
            out[prop] = round(float(val), 4)
    return out


def distance(
    q: Sequence[float] | dict[str, float],
    a: Sequence[float] | dict[str, float],
    metric_cfg: dict[str, float] | None = None,
    priority_bias: float = 0.0,
    property_order: Sequence[str] = PROPERTY_ORDER,
) -> float:
    """Compute the exact multi-term distance between query vector q and anchor a."""
    cfg = metric_cfg if metric_cfg is not None else DEFAULT_METRIC
    qv = dict_to_vec(q, property_order) if isinstance(q, dict) else q
    av = dict_to_vec(a, property_order) if isinstance(a, dict) else a

    w_mag = float(cfg.get("magnitude_weight", 1.0))
    w_cos = float(cfg.get("cosine_weight", 0.65))
    w_pres = float(cfg.get("presence_weight", 0.45))
    w_tot = float(cfg.get("total_conc_weight", 0.35))
    thresh = float(cfg.get("active_threshold", 0.04))

    sq_diff = 0.0
    dot = 0.0
    q_sq = 0.0
    a_sq = 0.0
    q_sum = 0.0
    a_sum = 0.0
    xor_cnt = 0
    or_cnt = 0

    for qi, ai in zip(qv, av):
        d = qi - ai
        sq_diff += d * d
        dot += qi * ai
        q_sq += qi * qi
        a_sq += ai * ai
        q_sum += qi
        a_sum += ai
        qa = qi > thresh
        aa = ai > thresh
        if qa or aa:
            or_cnt += 1
            if qa != aa:
                xor_cnt += 1

    mag_dist = math.sqrt(sq_diff)
    q_norm = math.sqrt(q_sq)
    a_norm = math.sqrt(a_sq)
    if q_norm <= 1e-6 or a_norm <= 1e-6:
        cos_dist = 1.0
    else:
        cos_sim = dot / (q_norm * a_norm)
        if cos_sim > 1.0:
            cos_sim = 1.0
        elif cos_sim < -1.0:
            cos_sim = -1.0
        cos_dist = 1.0 - cos_sim

    pres_dist = xor_cnt / or_cnt if or_cnt > 0 else 0.0
    total_dist = abs(q_sum - a_sum)

    return (
        w_mag * mag_dist
        + w_cos * cos_dist
        + w_pres * pres_dist
        + w_tot * total_dist
        + priority_bias
    )


class ArchetypeIndex:
    """Precomputed index for fast batch classification against a liquid database."""

    def __init__(self, db: dict[str, Any]) -> None:
        self.db = db
        self.property_order: tuple[str, ...] = tuple(db["property_order"])
        self.metric: dict[str, float] = dict(db["metric"])
        self.w_mag = float(self.metric.get("magnitude_weight", 1.0))
        self.w_cos = float(self.metric.get("cosine_weight", 0.65))
        self.w_pres = float(self.metric.get("presence_weight", 0.45))
        self.w_tot = float(self.metric.get("total_conc_weight", 0.35))
        self.thresh = float(self.metric.get("active_threshold", 0.04))

        self.archetypes: list[dict[str, Any]] = list(db["archetypes"])
        # Flattened precomputed anchor tuples:
        # (arch_idx, vec, norm, active_mask, total_sum, priority_bias)
        self._anchors: list[tuple[int, tuple[float, ...], float, int, float, float]] = []
        for idx, arch in enumerate(self.archetypes):
            bias = float(arch.get("priority_bias", 0.0))
            for anchor_dict in arch["anchors"]:
                vec = dict_to_vec(anchor_dict, self.property_order)
                norm = math.sqrt(sum(v * v for v in vec))
                mask = 0
                for bit, v in enumerate(vec):
                    if v > self.thresh:
                        mask |= 1 << bit
                total = sum(vec)
                self._anchors.append((idx, vec, norm, mask, total, bias))

    def classify_vec(
        self, qv: Sequence[float]
    ) -> tuple[dict[str, Any], float, dict[str, Any] | None, float, float]:
        """Classify an ordered query vector, returning (best, best_d, second, second_d, margin)."""
        thresh = self.thresh
        q_norm = math.sqrt(sum(v * v for v in qv))
        q_mask = 0
        for bit, v in enumerate(qv):
            if v > thresh:
                q_mask |= 1 << bit
        q_sum = sum(qv)

        w_mag = self.w_mag
        w_cos = self.w_cos
        w_pres = self.w_pres
        w_tot = self.w_tot
        q_zero = q_norm <= 1e-6

        # Track best distance per archetype
        num_arch = len(self.archetypes)
        arch_best = [math.inf] * num_arch

        for arch_idx, av, a_norm, a_mask, a_sum, bias in self._anchors:
            sq_diff = 0.0
            dot = 0.0
            for qi, ai in zip(qv, av):
                d = qi - ai
                sq_diff += d * d
                dot += qi * ai

            mag_dist = math.sqrt(sq_diff)
            if q_zero or a_norm <= 1e-6:
                cos_dist = 1.0
            else:
                cos_sim = dot / (q_norm * a_norm)
                if cos_sim > 1.0:
                    cos_sim = 1.0
                elif cos_sim < -1.0:
                    cos_sim = -1.0
                cos_dist = 1.0 - cos_sim

            union_cnt = (q_mask | a_mask).bit_count()
            pres_dist = (q_mask ^ a_mask).bit_count() / union_cnt if union_cnt else 0.0
            total_dist = abs(q_sum - a_sum)

            dist = (
                w_mag * mag_dist
                + w_cos * cos_dist
                + w_pres * pres_dist
                + w_tot * total_dist
                + bias
            )
            if dist < arch_best[arch_idx]:
                arch_best[arch_idx] = dist

        best_idx = -1
        best_dist = math.inf
        second_idx = -1
        second_dist = math.inf

        for idx, d in enumerate(arch_best):
            if d < best_dist:
                second_idx = best_idx
                second_dist = best_dist
                best_idx = idx
                best_dist = d
            elif d < second_dist:
                second_idx = idx
                second_dist = d

        best_arch = self.archetypes[best_idx]
        second_arch = self.archetypes[second_idx] if second_idx >= 0 else None
        margin = (second_dist - best_dist) if second_arch is not None else math.inf
        return best_arch, best_dist, second_arch, second_dist, margin


def classify(
    q: Sequence[float] | dict[str, float],
    db: dict[str, Any] | ArchetypeIndex,
) -> tuple[dict[str, Any], float, dict[str, Any] | None, float, float]:
    """Classify query vector or effects dict against a database or ArchetypeIndex.

    Returns (best_arch, best_dist, second_arch, second_dist, margin).
    """
    index = db if isinstance(db, ArchetypeIndex) else ArchetypeIndex(db)
    qv = dict_to_vec(q, index.property_order) if isinstance(q, dict) else q
    return index.classify_vec(qv)
